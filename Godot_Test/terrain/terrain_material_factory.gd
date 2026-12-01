extends RefCounted
class_name TerrainMaterialFactory

const TERRAIN_SHADER := preload("res://terrain/terrain_layers.gdshader")
const TERRAIN_NOISE := preload("res://terrain_noise.gd")
const FALLBACK_TEXTURE_SIZE := Vector2i(1024, 1024)
const MAX_TEXTURE_DIMENSION := 2048
const BED_LUT_SIZE := 4096            # samples over the stack height: recess and its slope per height
const BED_SLOPE_MAX := 4.0            # slope stored in the table is clamped to +/- this (the scale of the green channel)
const BED_SEED := 20261201
const BED_SHADOW_SPAN := 400.0   # metres: the bed table stores the distance to an overhanging edge on this scale

static func create_material(stack: TerrainLayerStack) -> ShaderMaterial:
	var result := ShaderMaterial.new()
	result.shader = TERRAIN_SHADER

	if stack == null:
		push_error("TerrainLayerStack resource is missing")
		return result

	var count := stack.strata.size()
	if count <= 0:
		push_error("TerrainLayerStack must contain at least one stratum")
		return result

	var albedo_sources: Array[Texture2D] = []
	var height_sources: Array[Texture2D] = []
	var params_image := Image.create_empty(5, count, false, Image.FORMAT_RGBAF)

	var albedo_size := Vector2i.ZERO
	var height_size := Vector2i.ZERO

	for i in count:
		var stratum: TerrainStratum = stack.strata[i]
		var material: StandardMaterial3D = stratum.material if stratum != null else null
		var albedo: Texture2D = material.albedo_texture if material != null else null
		var height: Texture2D = material.heightmap_texture if material != null and material.heightmap_enabled else null
		var height_on := stratum != null and stratum.height_enabled and height != null

		albedo_sources.append(albedo)
		height_sources.append(height if height_on else null)

		if albedo != null:
			var size := Vector2i(albedo.get_width(), albedo.get_height())
			albedo_size.x = maxi(albedo_size.x, size.x)
			albedo_size.y = maxi(albedo_size.y, size.y)
		if height_on:
			var size := Vector2i(height.get_width(), height.get_height())
			height_size.x = maxi(height_size.x, size.x)
			height_size.y = maxi(height_size.y, size.y)

		var tint := material.albedo_color if material != null else Color.WHITE
		var uv_scale := stratum.texture_uv_scale if stratum != null else 0.05
		# 0 = defer tiling to the material: one knob per material, however many
		# strata reference it (red rock is four separate strata).
		if uv_scale <= 0.0:
			uv_scale = material.uv1_scale.x if albedo != null else 0.05
		var roughness := material.roughness if material != null else 0.95
		var metallic := material.metallic if material != null else 0.0
		var specular := clampf(material.metallic_specular if material != null else 0.5, 0.0, 1.0)
		var iridescence := clampf(stratum.iridescence if stratum != null else 0.0, 0.0, 1.0)
		# Untextured layers are flat gem/vein materials: keep their color on flat ground
		# instead of washing it out with the desert slope tint.
		var slope_factor := 1.0 if albedo != null else 0.15
		var thickness := maxf(stratum.thickness_m, 0.01) if stratum != null else 700.0
		var transition := maxf(stratum.transition_width_m, 0.0) if stratum != null else 90.0
		var depth := stratum.height_depth_m if height_on else 0.0
		var normal_strength := stratum.height_normal_strength if height_on else 0.0
		var steps := stratum.parallax_steps if stratum != null else 6

		params_image.set_pixel(0, i, tint)
		params_image.set_pixel(1, i, Color(uv_scale, roughness, metallic, thickness))
		params_image.set_pixel(2, i, Color(transition, depth, normal_strength, float(steps)))
		params_image.set_pixel(3, i, Color(1.0 if albedo != null else 0.0, 1.0 if height_on else 0.0, iridescence, specular))
		params_image.set_pixel(4, i, Color(slope_factor, clampf(stratum.erosion_softness if stratum != null else 0.5, 0.0, 1.0), 0.0, 0.0))

	albedo_size = _normalized_size(albedo_size)
	height_size = _normalized_size(height_size)

	var albedo_images: Array[Image] = []
	var height_images: Array[Image] = []
	for i in count:
		albedo_images.append(_prepare_layer_image(albedo_sources[i], albedo_size, Color.WHITE, Image.COMPRESS_SOURCE_SRGB))
		height_images.append(_prepare_layer_image(height_sources[i], height_size, Color(0.5, 0.5, 0.5, 1.0), Image.COMPRESS_SOURCE_GENERIC))

	var albedo_array := Texture2DArray.new()
	var albedo_error := albedo_array.create_from_images(albedo_images)
	if albedo_error != OK:
		push_error("Could not create terrain albedo Texture2DArray. Error: %s" % albedo_error)
		return result

	var height_array := Texture2DArray.new()
	var height_error := height_array.create_from_images(height_images)
	if height_error != OK:
		push_error("Could not create terrain height Texture2DArray. Error: %s" % height_error)
		return result

	var params_texture := ImageTexture.create_from_image(params_image)
	result.set_shader_parameter("layer_count", count)
	result.set_shader_parameter("base_height_m", stack.base_height_m)
	result.set_shader_parameter("slope_tint", stack.slope_tint)
	result.set_shader_parameter("slope_tint_strength", stack.slope_tint_strength)
	result.set_shader_parameter("steep_slope_darkening", stack.steep_slope_darkening)
	result.set_shader_parameter("layer_albedo_array", albedo_array)
	result.set_shader_parameter("layer_height_array", height_array)
	result.set_shader_parameter("layer_params", params_texture)
	result.set_shader_parameter("normal_scale", stack.rock_relief)
	result.set_shader_parameter("albedo_contrast", stack.rock_contrast)
	result.set_shader_parameter("detail_normal_weight", stack.rock_grain)
	result.set_shader_parameter("macro_variation", stack.color_variation)
	var beds := _build_bed_lut(stack)
	result.set_shader_parameter("bed_lut", beds["texture"])
	result.set_shader_parameter("bed_lut_y0", beds["y0"])
	result.set_shader_parameter("bed_lut_y1", beds["y1"])
	result.set_shader_parameter("bed_slope_max", BED_SLOPE_MAX)
	result.set_shader_parameter("bed_bevel", stack.bed_edge_strength)
	result.set_shader_parameter("bed_darkening", stack.bed_darkening)
	result.set_shader_parameter("bed_shadow", stack.bed_shadow)
	result.set_shader_parameter("bed_recess_m", stack.bed_recess_m)
	result.set_shader_parameter("bed_shadow_span", BED_SHADOW_SPAN)
	# Same direction as the sun main.gd creates; main.gd sets it again from the real light.
	result.set_shader_parameter("sun_direction_world", Basis.from_euler(Vector3(deg_to_rad(-40.0), deg_to_rad(35.0), 0.0)).z.normalized())
	return result


# Beds for the shader: every thick stratum is split by height into beds whose thickness and
# recess come from an integer hash (same on every machine). The table maps height to
#   R recess / bed_recess_m, G slope on a +/- BED_SLOPE_MAX scale around 0.5,
#   B distance up to the nearest overhanging edge (bed_shadow_span_m scale),
#   A how far that edge protrudes over the face below (bed_recess_m scale).
# Only 8-bit channels with linear filtering, so it also works where float textures cannot be filtered.
static func _build_bed_lut(stack: TerrainLayerStack) -> Dictionary:
	var y0 := stack.base_height_m
	var total := 0.0
	for stratum in stack.strata:
		total += maxf(stratum.thickness_m, 0.01) if stratum != null else 0.01
	var y1 := y0 + total
	var lo := minf(stack.bed_min_m, stack.bed_max_m)
	var hi := maxf(stack.bed_min_m, stack.bed_max_m)
	var starts := PackedFloat64Array()   # start height of each bed
	var recess := PackedFloat64Array()
	var halves := PackedFloat64Array()   # half-width of the transition at the start edge of each bed
	var index := 0
	var cursor := y0
	for stratum in stack.strata:
		var thick := maxf(stratum.thickness_m, 0.01) if stratum != null else 0.01
		var softness := clampf(stratum.erosion_softness if stratum != null else 0.5, 0.0, 1.0)
		var end := cursor + thick
		while cursor < end - 0.01:
			var remaining := end - cursor
			var t := lerpf(lo, hi, TERRAIN_NOISE.hash1(index, BED_SEED)) if remaining > hi else remaining
			if remaining - t < lo * 0.5: t = remaining   # the last bed of a layer absorbs the sliver
			starts.append(cursor)
			recess.append(stack.bed_recess_m * softness * (0.3 + 1.4 * TERRAIN_NOISE.hash1(index + 7919, BED_SEED)))
			halves.append(0.0)
			index += 1
			cursor += t
		cursor = end
	var count := starts.size()
	var n := BED_LUT_SIZE
	var dy := (y1 - y0) / float(n - 1)
	for i in range(1, count):
		var below := starts[i] - starts[i - 1]
		var above := (starts[i + 1] if i + 1 < count else y1) - starts[i]
		halves[i] = maxf(minf(stack.bed_transition_m, 0.3 * minf(below, above)), 2.0 * dy)
	var raw := PackedFloat32Array()
	raw.resize(n)
	var bed := 0
	for i in n:
		var y := y0 + float(i) * dy
		while bed + 1 < count and y >= starts[bed + 1]:
			bed += 1
		var o := recess[bed]
		if bed + 1 < count and y > starts[bed + 1] - halves[bed + 1]:
			o = lerpf(recess[bed], recess[bed + 1], smoothstep(starts[bed + 1] - halves[bed + 1], starts[bed + 1] + halves[bed + 1], y))
		elif bed > 0 and y < starts[bed] + halves[bed]:
			o = lerpf(recess[bed - 1], recess[bed], smoothstep(starts[bed] - halves[bed], starts[bed] + halves[bed], y))
		raw[i] = o
	var image := Image.create_empty(n, 1, false, Image.FORMAT_RGBA8)
	var recess_scale := 1.0 / maxf(stack.bed_recess_m, 0.001)
	bed = 0
	for i in n:
		var y := y0 + float(i) * dy
		while bed + 1 < count and y >= starts[bed + 1]:
			bed += 1
		var over_dist := 1.0e9       # up to the nearest edge that overhangs this bed's face
		var over_step := 0.0
		for j in range(bed + 1, count):
			if recess[j] < recess[j - 1] - 0.5 and recess[j] < recess[bed] - 0.5:
				over_dist = starts[j] - y
				over_step = recess[bed] - recess[j]
				break
		var slope := clampf((raw[mini(i + 1, n - 1)] - raw[maxi(i - 1, 0)]) / (2.0 * dy), -BED_SLOPE_MAX, BED_SLOPE_MAX)
		image.set_pixel(i, 0, Color(clampf(raw[i] * recess_scale, 0.0, 1.0), 0.5 + 0.5 * slope / BED_SLOPE_MAX, clampf(over_dist / BED_SHADOW_SPAN, 0.0, 1.0), clampf(over_step * recess_scale, 0.0, 1.0)))
	return {"texture": ImageTexture.create_from_image(image), "y0": y0, "y1": y1, "beds": starts.size()}


static func _normalized_size(source_size: Vector2i) -> Vector2i:
	if source_size == Vector2i.ZERO:
		return FALLBACK_TEXTURE_SIZE
	var largest := maxi(source_size.x, source_size.y)
	if largest > MAX_TEXTURE_DIMENSION:
		var factor := float(MAX_TEXTURE_DIMENSION) / float(largest)
		return Vector2i(maxi(1, roundi(source_size.x * factor)), maxi(1, roundi(source_size.y * factor)))
	return source_size


static func _create_fallback_image(target_size: Vector2i, fallback: Color) -> Image:
	var image := Image.create_empty(target_size.x, target_size.y, false, Image.FORMAT_RGBA8)
	image.fill(fallback)
	var mip_error := image.generate_mipmaps()
	if mip_error != OK:
		push_error("Could not generate mipmaps for fallback terrain image. Error: %s" % mip_error)
	return image


static func _prepare_layer_image(source: Texture2D, target_size: Vector2i, fallback: Color, compress_source: int = Image.COMPRESS_SOURCE_GENERIC) -> Image:
	var image: Image = source.get_image() if source != null else null

	if image == null or image.is_empty():
		image = _create_fallback_image(target_size, fallback)
	else:
		image = image.duplicate()

		# Imported textures may be stored in VRAM-compressed formats (BC/ETC/ASTC).
		# Decompress before convert(), resize(), or generate_mipmaps().
		if image.is_compressed():
			var decompress_error := image.decompress()
			if decompress_error != OK:
				push_error(
					"Could not decompress terrain texture '%s'. Error: %s. Using fallback color."
					% [source.resource_path, decompress_error]
				)
				image = _create_fallback_image(target_size, fallback)

	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)

	if image.get_width() != target_size.x or image.get_height() != target_size.y:
		image.resize(target_size.x, target_size.y, Image.INTERPOLATE_LANCZOS)

	# Texture2DArray requires every layer to have identical mipmap usage.
	# Normalize all source images to the same state, then generate mipmaps.
	if image.has_mipmaps():
		image.clear_mipmaps()

	var mip_error := image.generate_mipmaps()
	if mip_error != OK:
		push_error(
			"Could not generate mipmaps for terrain texture '%s'. Error: %s. Using fallback color."
			% [source.resource_path, mip_error]
		)
		return _create_fallback_image(target_size, fallback)

	# VRAM-compress the layer: the rainbow profile has 40+ layers, and an
	# uncompressed RGBA8 array would cost ~1 GB of texture memory.
	var compress_error := image.compress(Image.COMPRESS_S3TC, compress_source)
	if compress_error != OK:
		push_warning(
			"Could not VRAM-compress terrain texture (layer %s). Error: %s. Keeping uncompressed."
			% [source.resource_path if source != null else "fallback", compress_error]
		)

	return image
