extends SceneTree
# Превью рельефа без запуска игры:
#   godot --path . --windowed --resolution 240x135 --script res://terrain_erosion_preview.gd -- out=/tmp/terrain_preview
# Аргументы: spots=40,150,300 (км)  modes=before,erosion,tiers,both  beds=0|1  rim=0|1  gemrecess=0|1  stack=<путь>  eros=0.2:1,0.2:0.5 (сила:нелинейность — эрозия без ярусов)  tiers=2:41:28,3:20:28 (ступени:ширина:полка)
# Строит трассу, генерирует тайлы вокруг точек маршрута и снимает их с материалом terrain.
const MAIN := preload("res://main.gd")
const MAT_FACTORY := preload("res://terrain/terrain_material_factory.gd")
const LAYER_STACK := preload("res://terrain/canyon_terrain_stack.tres")
const SEED := 11
const LENGTH_KM := 650.0
const HALF0 := 4                                    # (2*HALF0+1)^2 тайлов LOD0 вокруг точки — виды анфас и с кромки
const HALF1 := 12                                   # (2*HALF1+1)^2 тайлов LOD1 — вид вдоль долины
const MODES := {"before": [false, false], "erosion": [true, false], "tiers": [false, true], "both": [true, true]}

var _root: SubViewport

func _initialize() -> void:
	call_deferred("_run")

func _arg(name: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(name + "="): return a.substr(name.length() + 1)
	return fallback

func _build_scene() -> void:
	_root = SubViewport.new()
	_root.size = Vector2i(1280, 720)
	_root.own_world_3d = true
	_root.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_root)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.42, 0.29)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.7, 0.95)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.62, 0.42, 0.29)
	env.fog_density = 0.00012
	we.environment = env
	_root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 35, 0)
	sun.light_color = Color(1.0, 0.9, 0.75)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 30000.0
	_root.add_child(sun)

# тайлы lod в квадрате вокруг точки; возвращает список ключей (данные лежат в chunk_data)
func _gen_block(track: Node3D, p: Vector2, half: int, lod: int) -> Array:
	var keys := []
	var cx := int(floor(p.x / 1000.0))
	var cz := int(floor(p.y / 1000.0))
	for dz in range(-half, half + 1):
		for dx in range(-half, half + 1):
			var k := Vector3i(cx + dx, cz + dz, lod)
			track.call("_gen_tile", k)
			keys.append(k)
	return keys

func _mesh_from(track: Node3D, keys: Array, mat: Material) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	var data: Dictionary = track.get("chunk_data")
	for k in keys:
		var d: Array = data.get(k, [])
		if d.is_empty(): continue
		var base := verts.size()
		verts.append_array(d[0]); norms.append_array(d[1])
		var src: PackedInt32Array = d[2]
		var off := PackedInt32Array(); off.resize(src.size())
		for i in src.size(): off[i] = src[i] + base
		idx.append_array(off)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = mat
	return mi

# расстояние от оси, на котором стенка достигает высоты y (по прямой поперёк трассы)
func _wall_offset(track: Node3D, p: Vector2, n: Vector2, side: float, y: float) -> float:
	var off := 100.0
	while off < 4500.0:
		var q := p + n * side * off
		if float(track.call("height", q.x, q.y)) >= y: return off
		off += 50.0
	return 3000.0

func _shot(path: String) -> void:
	for i in 10:
		await process_frame
	var img := _root.get_texture().get_image()
	img.save_png(path)
	print("saved ", path)

func _cam(p3: Vector3, t3: Vector3, n3: Vector3, from: Vector3, to: Vector3) -> void:
	var cam: Camera3D = _root.get_camera_3d()
	cam.global_transform = Transform3D(Basis.IDENTITY, from).looking_at(to, Vector3.UP)

func _run() -> void:
	var out := _arg("out", "/tmp/terrain_preview")
	DirAccess.make_dir_recursive_absolute(out)
	_build_scene()
	var cam := Camera3D.new()
	cam.far = 80000.0
	cam.fov = 70.0
	_root.add_child(cam)
	var stack_res: Resource = load(_arg("stack", "res://terrain/canyon_terrain_stack.tres"))     # stack=<path>: другой стек слоёв (для «до»)
	var stack: TerrainLayerStack = stack_res.duplicate(true)
	if _arg("beds", "1") == "0":                                             # beds=0: пласты (полосы эрозии в шейдере) выключены
		stack.bed_edge_strength = 0.0; stack.bed_darkening = 0.0; stack.bed_shadow = 0.0
	var mat: ShaderMaterial = MAT_FACTORY.create_material(stack)
	var track := MAIN.new() as Node3D
	track.set("track_seed", SEED)
	track.set("gen_len_km", LENGTH_KM)
	if _arg("gemrecess", "1") == "0": track.set("gem_recess_m", 0.0)        # gemrecess=0: радужные жилы не утоплены (для «до»); читается при сборке трассы
	track.call("_build_track")
	if _arg("rim", "1") == "0": track.set("rim_round", 0.0)                 # rim=0: кромка верхнего обрыва без скругления (для «до»)
	print("track built, ero_seed=", track.get("ero_seed"))

	# варианты: (метка, эрозия, ярусы, steps, cliff, bench); -1 = брать из main.gd
	var variants := []
	for m in _arg("modes", "before,both").split(","):
		var fl: Array = MODES.get(m, [true, true])
		variants.append([m, fl[0], fl[1], -1, -1.0, -1.0, 0.0, -1.0])
	for spec in _arg("tiers", "").split(",", false):
		var v := spec.split(":")
		if v.size() == 3: variants.append(["t" + spec.replace(":", "_"), true, true, int(v[0]), float(v[1]), float(v[2]), 0.0, -1.0])
	for spec in _arg("eros", "").split(",", false):                         # сила:нелинейность — эрозия без ярусов
		var v := spec.split(":")
		if v.size() == 2: variants.append(["e" + spec.replace(":", "_").replace(".", "p"), true, false, -1, -1.0, -1.0, float(v[0]), float(v[1])])

	for s_km_s in _arg("spots", "40,150,300").split(","):
		var s_km := float(s_km_s)
		var at: Array = track.call("_track_at", s_km * 1000.0)
		var p: Vector2 = at[0]
		var tg: Vector2 = at[1]
		var nrm := Vector2(-tg.y, tg.x)
		var floor_y := float(track.call("height", p.x, p.y))
		var p3 := Vector3(p.x, floor_y, p.y)
		var t3 := Vector3(tg.x, 0.0, tg.y)
		var n3 := Vector3(nrm.x, 0.0, nrm.y)
		var side := 1.0 if int(s_km / 10.0) % 2 == 0 else -1.0
		var keys0: Array = []
		var keys1: Array = []
		var mi0: MeshInstance3D = null
		var mi1: MeshInstance3D = null
		for v in variants:
			track.set("erosion_on", v[1]); track.set("tiers_on", v[2])
			if v[6] > 0.0: track.set("erosion_gain", v[6])
			if v[7] > 0.0: track.set("erosion_shape", v[7])
			if v[3] > 0:
				track.set("tier_steps", v[3]); track.set("tier_cliff_w", v[4]); track.set("tier_bench_w", v[5])
				track.call("_ero_init")
			(track.get("chunk_data") as Dictionary).clear()
			if is_instance_valid(mi0): mi0.queue_free()
			if is_instance_valid(mi1): mi1.queue_free()
			keys0 = _gen_block(track, p, HALF0, 0)
			mi0 = _mesh_from(track, keys0, mat)
			_root.add_child(mi0)
			var dw := _wall_offset(track, p, nrm, side, 3400.0)
			var wall := p3 + n3 * side * dw
			var tag := "s%03d_%s" % [int(s_km), v[0]]
			mi0.visible = true
			_cam(p3, t3, n3, p3 - n3 * side * 150.0 + Vector3.UP * 2900.0, wall + Vector3.UP * 3400.0)                 # анфас
			await _shot("%s/%s_wall.png" % [out, tag])
			var dw_top := _wall_offset(track, p, nrm, side, 4600.0)                                           # верхний обрыв и кромка
			var wall_top := p3 + n3 * side * dw_top
			_cam(p3, t3, n3, p3 + n3 * side * (dw_top - 2600.0) + Vector3.UP * 5350.0, wall_top + n3 * side * 250.0 + Vector3.UP * 5480.0)
			await _shot("%s/%s_top.png" % [out, tag])
			_cam(p3, t3, n3, wall_top - n3 * side * 1900.0 + Vector3.UP * 2500.0, wall_top + n3 * side * 500.0 + Vector3.UP * 5300.0)   # сверху на кромку
			await _shot("%s/%s_above.png" % [out, tag])
			_cam(p3, t3, n3, p3 + n3 * side * maxf(dw_top - 3000.0, 300.0) + Vector3.UP * 2600.0, wall_top - n3 * side * 400.0 + Vector3.UP * 4600.0)   # как игрок: снизу, из каньона
			await _shot("%s/%s_player.png" % [out, tag])
			_cam(p3, t3, n3, wall + n3 * side * 1500.0 - t3 * 5200.0 + Vector3.UP * 8600.0, wall + t3 * 1200.0 + Vector3.UP * 3500.0)   # с кромки
			await _shot("%s/%s_rim.png" % [out, tag])
			mi0.visible = false
			if mi1 == null or v[3] <= 0 and v[0] != "before":
				keys1 = _gen_block(track, p, HALF1, 1)
				if is_instance_valid(mi1): mi1.queue_free()
				mi1 = _mesh_from(track, keys1, mat)
				_root.add_child(mi1)
			mi1.visible = true
			_cam(p3, t3, n3, p3 - t3 * 7500.0 + Vector3.UP * 5200.0, p3 + t3 * 2600.0 + Vector3.UP * 900.0)           # вдоль долины (LOD1)
			await _shot("%s/%s_along.png" % [out, tag])
			mi1.visible = false
			(track.get("chunk_data") as Dictionary).clear()
	print("DONE")
	quit(0)
