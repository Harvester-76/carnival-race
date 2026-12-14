shader_type spatial;
render_mode cull_disabled;

// Runtime-sized geological stack.
// Albedo and height maps are stored in Texture2DArray resources.
// Per-stratum parameters are packed into a 5xN RGBAF texture:
// x0=tint, x1=(uv_scale, roughness, metallic, thickness),
// x2=(transition, height_depth, normal_strength, parallax_steps),
// x3=(has_albedo, has_height, iridescence, specular),
// x4=(slope_tint_factor, reserved, reserved, reserved).

uniform int layer_count = 1;
uniform float base_height_m = 0.0;
uniform vec3 slope_tint : source_color = vec3(0.66, 0.50, 0.36);
uniform float slope_tint_strength = 0.48;
uniform float steep_slope_darkening = 0.30;
uniform float triplanar_sharpness = 4.0;

// Textured layers (red rock): the map is stretched over kilometres, so the raw
// sample is blurry and tiles visibly. These knobs add fine grain from the same
// map at a smaller scale, fade the relief with distance and drift the colour
// over tens and hundreds of metres to hide the repeat. rock_relief, rock_contrast,
// rock_grain and color_variation of TerrainLayerStack override them at runtime.
uniform float albedo_contrast = 1.0;         // 1 = raw map, 0 = flat average colour
uniform float normal_scale = 0.75;            // relief multiplier on top of the stratum strength
uniform float normal_fade_start = 600.0;     // metres: relief fades out with distance (no far shimmer)
uniform float normal_fade_end = 3000.0;
uniform float detail_scale_factor = 8.0;     // grain = macro uv * this
uniform float detail_albedo_strength = 0.35;
uniform float detail_normal_weight = 0.25;   // relative to the macro relief
uniform float detail_fade_end = 400.0;       // metres: grain is gone beyond this
uniform float macro_variation = 0.22;        // +/- colour drift over 50 m-3 km
uniform float vein_contrast = 0.35;         // gem bands: height map darkens the hollows (stone, not paint)
uniform float gloss_transition_m = 2.0;      // shine stops here at layer boundaries; colour keeps its own width

// Beds: horizontal erosion bands without geometry. The factory builds a table (height -> recess and its
// slope) from the stack's layers; at a bed edge the normal tilts up (lit ledge) or down (shadowed
// overhang), and a recessed bed is a little darker. Cliffs and slopes only.
uniform sampler2D bed_lut : filter_linear, repeat_disable;
uniform float bed_lut_y0 = 0.0;            // height range covered by the table, metres
uniform float bed_lut_y1 = 5120.0;
uniform float bed_slope_max = 4.0;         // slope stored at the ends of the table's scale
uniform float bed_bevel = 1.0;             // strength of the normal tilt at bed edges
uniform float bed_darkening = 0.5;         // darkening of the most recessed bed
uniform float bed_shadow = 0.7;            // shadow of a hard bed on the softer bed below it
uniform float bed_recess_m = 55.0;         // recess of the softest bed, metres (scale of the table)
uniform float bed_shadow_span = 400.0;     // metres: distance to an overhanging edge is stored on this scale
uniform vec3 sun_direction_world = vec3(0.4394, 0.6428, 0.6275);   // towards the sun; main.gd sets it from its DirectionalLight3D

uniform sampler2DArray layer_albedo_array : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray layer_height_array : filter_linear_mipmap, repeat_enable;
uniform sampler2D layer_params : filter_nearest;
uniform float flat_colors = 0.0;               // «Графика»: однотонный рельеф — цвет пласта из колонки 0 параметров, без текстур, параллакса и затенения кромок
uniform float terrain_lite = 0.0;              // «Графика»: облегчённый шейдер рельефа (0 = полный вид, 1 = быстрый расчёт без лишних проходов)

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec4 layer_param(int layer, int column) {
	return texelFetch(layer_params, ivec2(column, layer), 0);
}

vec4 layer_info(int layer) {
	return layer_param(layer, 1);
}

vec4 layer_height_info(int layer) {
	return layer_param(layer, 2);
}

bool has_layer_albedo(int layer) {
	return layer_param(layer, 3).r > 0.5;
}

bool has_layer_height(int layer) {
	return layer_param(layer, 3).g > 0.5;
}

float sample_height(int layer, vec2 uv) {
	if (!has_layer_height(layer)) {
		return 0.5;
	}
	return texture(layer_height_array, vec3(uv, float(layer))).r;
}

vec3 sample_albedo(int layer, vec2 uv) {
	if (!has_layer_albedo(layer)) {
		return vec3(1.0);
	}
	return texture(layer_albedo_array, vec3(uv, float(layer))).rgb;
}

float sample_layer_thickness(int layer) {
	return max(layer_info(layer).a, 0.01);
}

float sample_layer_transition(int layer) {
	return max(layer_height_info(layer).r, 0.0);
}

float sample_layer_metallic(int layer) {
	return layer_info(layer).b;
}

float sample_layer_roughness(int layer) {
	return layer_info(layer).g;
}

float sample_layer_specular(int layer) {
	return layer_param(layer, 3).a;
}

float sample_layer_iridescence(int layer) {
	return layer_param(layer, 3).b;
}

float sample_layer_slope_factor(int layer) {
	return layer_param(layer, 4).r;
}

float sample_layer_textured(int layer) {
	return layer_param(layer, 3).r;
}

// Rotates hue around the gray axis (Rodrigues); keeps overall luminance roughly stable.
vec3 hue_shift(vec3 color, float angle) {
	const vec3 k = vec3(0.57735027);
	float c = cos(angle);
	float s = sin(angle);
	return color * c + cross(k, color) * s + k * dot(k, color) * (1.0 - c);
}

// Integer hash: exact for the whole 650 km track, unlike fract(sin(...)) floats.
uint hash_u32(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

float hash_cell(ivec3 p) {
	uint v = (uint(p.x) * 73856093u) ^ (uint(p.y) * 19349663u) ^ (uint(p.z) * 83492791u);
	return float(hash_u32(v) & 0x00FFFFFFu) / 16777215.0;
}

float vnoise(vec3 p) {
	ivec3 i = ivec3(floor(p));
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash_cell(i), hash_cell(i + ivec3(1, 0, 0)), f.x),
			mix(hash_cell(i + ivec3(0, 1, 0)), hash_cell(i + ivec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(hash_cell(i + ivec3(0, 0, 1)), hash_cell(i + ivec3(1, 0, 1)), f.x),
			mix(hash_cell(i + ivec3(0, 1, 1)), hash_cell(i + ivec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

// 0..1 with mean ~0.5: patches (~50 m, ~200 m), local (~800 m), regional (~3 km).
float macro_noise(vec3 p) {
	return vnoise(p * 0.02) * 0.2 + vnoise(p * 0.005) * 0.35 + vnoise(p * 0.00125) * 0.3 + vnoise(p * 0.0003) * 0.15;
}

// Parallax ray march in one planar projection. The ray travels away from the camera.
vec2 parallax_uv(int layer, vec2 uv, vec2 view_plane, float view_normal, float scale, float depth, int requested_steps) {
	if (!has_layer_height(layer) || depth <= 0.0001) {
		return uv;
	}
	int steps = clamp(requested_steps, 1, 8);
	float safe_normal = max(abs(view_normal), 0.20);
	vec2 total_offset = -view_plane * (depth * scale / safe_normal);
	vec2 step_uv = total_offset / float(steps);
	vec2 current_uv = uv;
	float ray_depth = 0.0;
	float sampled_height = 1.0 - sample_height(layer, current_uv);
	for (int j = 0; j < 8; j++) {
		if (j >= steps || ray_depth >= sampled_height) {
			break;
		}
		current_uv += step_uv;
		ray_depth += 1.0 / float(steps);
		sampled_height = 1.0 - sample_height(layer, current_uv);
	}
	return current_uv;
}

// Texture-space height gradient of one projection.
void height_gradient(int layer, vec2 uv, float eps, out float gx, out float gy) {
	float hx0 = sample_height(layer, uv - vec2(eps, 0.0));
	float hx1 = sample_height(layer, uv + vec2(eps, 0.0));
	float hy0 = sample_height(layer, uv - vec2(0.0, eps));
	float hy1 = sample_height(layer, uv + vec2(0.0, eps));
	gx = (hx1 - hx0) / (2.0 * eps);
	gy = (hy1 - hy0) / (2.0 * eps);
}

vec4 sample_layer(int layer, vec3 p, vec3 n, vec3 view_world, float cam_dist, out vec3 mapped_normal) {
	vec3 weights = pow(abs(n), vec3(max(triplanar_sharpness, 1.0)));
	weights /= max(weights.x + weights.y + weights.z, 0.0001);

	vec2 uv_x = p.zy;
	vec2 uv_y = p.xz;
	vec2 uv_z = p.xy;
	if (n.x < 0.0) uv_x.x = -uv_x.x;
	if (n.y < 0.0) uv_y.x = -uv_y.x;
	if (n.z > 0.0) uv_z.x = -uv_z.x;

	vec4 tint = layer_param(layer, 0);
	vec4 info = layer_info(layer);
	if (flat_colors > 0.5) {                                             // однотонный рельеф: цвет страта и всё
		mapped_normal = n;
		// tint — множитель поверх текстуры, поэтому однотонный цвет = tint × средний цвет карты
		// (textureLod на последнем мипе — это 1x1, то есть среднее). У текстур без карты среднее = белый.
		vec3 avg = textureLod(layer_albedo_array, vec3(0.5, 0.5, float(layer)), 20.0).rgb;
		return vec4(tint.rgb * avg, info.g);
	}
	vec4 height_info = layer_height_info(layer);
	float scale = max(info.r, 0.000001);
	float roughness = info.g;
	float depth = height_info.g;
	float normal_strength = height_info.b;
	int steps = int(round(height_info.a));
	bool height_on = has_layer_height(layer);
	bool textured = has_layer_albedo(layer);

	// Облегчённый режим: вдали параллакс меньше пикселя, а рельеф уже затух — не тратим 3 прохода по карте высот.
	bool parallax_on = terrain_lite < 0.5 || cam_dist < normal_fade_end;
	vec2 uvx = parallax_on ? parallax_uv(layer, uv_x * scale, view_world.zy, view_world.x, scale, depth, steps) : uv_x * scale;
	vec2 uvy = parallax_on ? parallax_uv(layer, uv_y * scale, view_world.xz, view_world.y, scale, depth, steps) : uv_y * scale;
	vec2 uvz = parallax_on ? parallax_uv(layer, uv_z * scale, view_world.xy, view_world.z, scale, depth, steps) : uv_z * scale;

	// Detail scale: the same map tiled finer, for grain the macro sample cannot carry.
	vec2 dux = uvx * detail_scale_factor;
	vec2 duy = uvy * detail_scale_factor;
	vec2 duz = uvz * detail_scale_factor;

	vec3 tex_x = sample_albedo(layer, uvx);
	vec3 tex_y = sample_albedo(layer, uvy);
	vec3 tex_z = sample_albedo(layer, uvz);
	vec3 albedo_tex = tex_x * weights.x + tex_y * weights.y + tex_z * weights.z;

	float gx = 0.0;
	float gy = 0.0;
	float gxy = 0.0;
	float gyy = 0.0;
	float gxz = 0.0;
	float gyz = 0.0;

	// The grain is sub-pixel (and only shimmer) beyond detail_fade_end: skip its
	// samples entirely there instead of paying for an invisible result.
	float detail_vis = 0.0;
	if (textured) {
		detail_vis = 1.0 - smoothstep(normal_fade_start * 0.13, detail_fade_end, cam_dist);
	}
	bool detail_on = textured && detail_vis > 0.002;
	if (textured) {
		vec3 avg = textureLod(layer_albedo_array, vec3(0.5, 0.5, float(layer)), 20.0).rgb;
		albedo_tex = mix(avg, albedo_tex, albedo_contrast);
		if (detail_on) {
			vec3 d_x = sample_albedo(layer, dux);
			vec3 d_y = sample_albedo(layer, duy);
			vec3 d_z = sample_albedo(layer, duz);
			vec3 detail = d_x * weights.x + d_y * weights.y + d_z * weights.z;
			albedo_tex *= mix(vec3(1.0), detail / max(avg, vec3(0.02)), detail_albedo_strength);
		}
	}
	vec3 albedo = tint.rgb * albedo_tex;

	// Untextured layers (gem bands): the height map shades the flat tint so the
	// band shows veins like agate instead of reading as paint.
	if (!textured && height_on && vein_contrast > 0.0) {
		float hx = sample_height(layer, uvx);
		float hy = sample_height(layer, uvy);
		float hz = sample_height(layer, uvz);
		float h = hx * weights.x + hy * weights.y + hz * weights.z;
		albedo *= mix(1.0 - vein_contrast, 1.0, smoothstep(0.2, 0.8, h));
	}

	// Iridescent gem layers: hue drifts with the viewing angle (thin-film look).
	float iridescence = sample_layer_iridescence(layer);
	if (iridescence > 0.001) {
		float ndv = clamp(dot(n, view_world), 0.0, 1.0);
		float fresnel = pow(1.0 - ndv, 3.0);
		float phase = fract(float(layer) * 0.618034) * 2.0 - 1.0;
		float angle = phase * 1.1 + (1.0 - ndv) * 1.5;
		albedo = mix(albedo, hue_shift(albedo, angle), iridescence * (0.30 + 0.70 * fresnel));
	}

	mapped_normal = n;
	if (height_on && normal_strength > 0.0) {
		vec2 texel_size = 1.0 / vec2(textureSize(layer_height_array, 0).xy);
		float eps = max(max(texel_size.x, texel_size.y) * 2.0, 0.0005);

		// Height gradient converted to world scale so the relief follows uv_scale:
		// x25 reproduces the original fixed 0.025 look at uv_scale 0.001.
		float world_factor = normal_strength * normal_scale * scale * 25.0;
		// Relief fades with distance: beyond it the map is sub-pixel and only shimmers.
		float dist = cam_dist;
		float macro_w = world_factor * (1.0 - smoothstep(normal_fade_start, normal_fade_end, dist));
		float detail_w = world_factor * detail_scale_factor * detail_normal_weight * detail_vis;

		// Облегчённый режим: нулевой вес — нулевой вклад, за normal_fade_end макро-градиенты не считаем совсем.
		// Полный вид: градиенты считаются всегда, как раньше (результат тот же, лишняя работа при нулевом весе).
		bool need_macro = terrain_lite < 0.5 || macro_w > 0.0;
		if (need_macro) {
			height_gradient(layer, uvx, eps, gx, gy);
			height_gradient(layer, uvy, eps, gxy, gyy);
			height_gradient(layer, uvz, eps, gxz, gyz);
		}
		if (detail_on) {
			float dgx = 0.0;
			float dgy = 0.0;
			height_gradient(layer, dux, eps, dgx, dgy);
			gx = gx * macro_w + dgx * detail_w;
			gy = gy * macro_w + dgy * detail_w;
			height_gradient(layer, duy, eps, dgx, dgy);
			gxy = gxy * macro_w + dgx * detail_w;
			gyy = gyy * macro_w + dgy * detail_w;
			height_gradient(layer, duz, eps, dgx, dgy);
			gxz = gxz * macro_w + dgx * detail_w;
			gyz = gyz * macro_w + dgy * detail_w;
		} else if (need_macro) {
			gx *= macro_w;
			gy *= macro_w;
			gxy *= macro_w;
			gyy *= macro_w;
			gxz *= macro_w;
			gyz *= macro_w;
		}

		vec3 nx = normalize(vec3(sign(n.x), -gy, -gx));
		vec3 ny = normalize(vec3(-gxy, sign(n.y), -gyy));
		vec3 nz = normalize(vec3(-gxz, -gyz, sign(n.z)));

		mapped_normal = normalize(nx * weights.x + ny * weights.y + nz * weights.z);
	}
	return vec4(albedo, roughness);
}

// Bed table at this fragment's height: r = recess, g = slope, b = distance up to an
// overhanging edge, a = how far that edge protrudes over the face below.
vec4 bed_lookup() {
	float u = clamp((world_position.y - bed_lut_y0) / max(bed_lut_y1 - bed_lut_y0, 1.0), 0.0, 1.0);
	return texture(bed_lut, vec2(u, 0.5));
}

// Cliffs and slopes only: 1 on a vertical wall, 0 on flat ground.
float bed_steep() {
	return 1.0 - smoothstep(0.55, 0.95, clamp(normalize(world_normal).y, 0.0, 1.0));
}

vec4 sample_stack(float height_m, vec3 p, vec3 n, vec3 view_world, float cam_dist, out float metallic, out float specular, out float slope_factor, out float textured, out vec3 mapped_normal) {
	int count = max(layer_count, 1);
	float cursor = base_height_m;

	for (int i = 0; i < layer_count - 1; i++) {
		if (i >= count - 1) {
			break;
		}
		float boundary = cursor + sample_layer_thickness(i);
		float width = sample_layer_transition(i);
		if (height_m < boundary + width * 0.5) {
			float blend = width <= 0.0
				? step(boundary, height_m)
				: smoothstep(boundary - width * 0.5, boundary + width * 0.5, height_m);
			// Only the colour uses the full transition width. Shine must not bleed
			// from polished gem bands into the neighbouring matte rock.
			float gloss_blend = smoothstep(boundary - gloss_transition_m, boundary + gloss_transition_m, height_m);
			vec3 lower_normal;
			vec4 lower = sample_layer(i, p, n, view_world, cam_dist, lower_normal);
			vec3 upper_normal = lower_normal;
			vec4 upper = lower;
			if (terrain_lite < 0.5 || blend > 0.0) {                         // облегчённый режим: при blend == 0 вклад верхнего пласта ровно нулевой
				upper = sample_layer(i + 1, p, n, view_world, cam_dist, upper_normal);
			}
			metallic = mix(sample_layer_metallic(i), sample_layer_metallic(i + 1), gloss_blend);
			specular = mix(sample_layer_specular(i), sample_layer_specular(i + 1), gloss_blend);
			slope_factor = mix(sample_layer_slope_factor(i), sample_layer_slope_factor(i + 1), blend);
			textured = mix(sample_layer_textured(i), sample_layer_textured(i + 1), blend);
			mapped_normal = normalize(mix(lower_normal, upper_normal, blend));
			vec4 surface = mix(lower, upper, blend);
			surface.a = mix(sample_layer_roughness(i), sample_layer_roughness(i + 1), gloss_blend);
			return surface;
		}
		cursor = boundary;
	}
	int last_layer = count - 1;
	metallic = sample_layer_metallic(last_layer);
	specular = sample_layer_specular(last_layer);
	slope_factor = sample_layer_slope_factor(last_layer);
	textured = sample_layer_textured(last_layer);
	return sample_layer(last_layer, p, n, view_world, cam_dist, mapped_normal);
}

void fragment() {
	vec3 n = normalize(world_normal);
	vec3 view_world = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float metallic;
	float specular;
	float slope_factor;
	float textured;
	vec3 mapped_normal;
	vec4 surface = sample_stack(world_position.y, world_position, n, view_world, length(VERTEX), metallic, specular, slope_factor, textured, mapped_normal);

	// Macro colour drift on textured layers only: hides the repeat and gives the
	// rock regions instead of one flat tint everywhere.
	if (flat_colors < 0.5 && textured > 0.001 && macro_variation > 0.0) {
		float mn = macro_noise(world_position);
		vec3 drift = mix(vec3(1.10, 0.88, 0.80), vec3(0.94, 1.06, 0.98), smoothstep(0.25, 0.75, mn));
		float value = mix(1.0 - macro_variation, 1.0 + macro_variation, mn);
		surface.rgb *= mix(vec3(1.0), drift * value, textured);
	}

	float flat_surface = smoothstep(0.55, 0.95, clamp(mapped_normal.y, 0.0, 1.0));
	ALBEDO = mix(surface.rgb, slope_tint, flat_surface * slope_tint_strength * slope_factor);

	// Beds: horizontal erosion bands on cliffs and slopes only (flat ground keeps its tint).
	float steep = 1.0 - flat_surface;
	if (flat_colors < 0.5 && steep > 0.001 && (bed_bevel > 0.0 || bed_darkening > 0.0 || bed_shadow > 0.0)) {
		vec4 bed = bed_lookup();
		// Positive slope = the wall steps back going up: the connecting face looks up (lit ledge).
		// Negative = it steps out going up: the face looks down (shadowed overhang).
		mapped_normal = normalize(vec3(mapped_normal.x, mapped_normal.y + (bed.g * 2.0 - 1.0) * bed_slope_max * bed_bevel * steep, mapped_normal.z));
		ALBEDO *= 1.0 - bed_darkening * bed.r * steep;
		// Shadow of the lip: a harder bed above sticks out over this face. On a wall the sun
		// reaches, the shadow extends recess * a * sun.y / sun.h metres down from that edge.
		// (Written into the albedo: Godot 4.7's light() cannot scale the engine's own lighting.)
		vec2 n_h = normalize(n.xz);
		float sun_h = dot(sun_direction_world.xz, n_h);
		if (bed.a > 0.001 && sun_h > 0.001 && sun_direction_world.y > 0.001) {
			float reach = bed.a * bed_recess_m * sun_direction_world.y / sun_h;
			float shadow = 1.0 - smoothstep(reach * 0.6, reach, bed.b * bed_shadow_span);
			ALBEDO *= 1.0 - bed_shadow * shadow * steep;
		}
	}
	ALBEDO *= mix(1.0 - steep_slope_darkening, 1.0, clamp(mapped_normal.y, 0.0, 1.0));
	NORMAL = normalize((VIEW_MATRIX * vec4(mapped_normal, 0.0)).xyz);
	ROUGHNESS = surface.a;
	METALLIC = metallic;
	SPECULAR = specular;
}
