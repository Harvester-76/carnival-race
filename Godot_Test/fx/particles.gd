class_name ParticlesFX
extends RefCounted
## Искры, дым и эмиттеры повреждений. Пишет/читает поля главного узла m.*

const C := preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _fx_tex() -> Texture2D:
	if m.fx_tex_res == null:
		var g = Gradient.new(); g.set_color(0, Color(1, 1, 1, 1)); g.set_color(1, Color(1, 1, 1, 0))
		var t = GradientTexture2D.new(); t.gradient = g; t.fill = GradientTexture2D.FILL_RADIAL; t.fill_from = Vector2(0.5, 0.5); t.fill_to = Vector2(1.0, 0.5); t.width = 64; t.height = 64
		m.fx_tex_res = t
	return m.fx_tex_res

func _smoke_tex_realistic() -> Texture2D:
	if m.smoke_tex_realistic_res == null:
		# Асимметричное облако: вытянутая форма, domain-warped FBM и рваный край вместо круглого radial sprite.
		var w = 256
		var h = 192
		var broad = FastNoiseLite.new()
		broad.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		broad.fractal_type = FastNoiseLite.FRACTAL_FBM
		broad.fractal_octaves = 5
		broad.frequency = 0.018
		broad.seed = 47
		var detail = FastNoiseLite.new()
		detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		detail.fractal_type = FastNoiseLite.FRACTAL_FBM
		detail.fractal_octaves = 3
		detail.frequency = 0.052
		detail.seed = 113
		var img = Image.create(w, h, false, Image.FORMAT_RGBA8)
		for y in h:
			for x in w:
				var nx = (float(x) + 0.5 - float(w) * 0.5) / (float(w) * 0.5)
				var ny = (float(y) + 0.5 - float(h) * 0.5) / (float(h) * 0.5)
				var warp = broad.get_noise_2d(float(x) * 0.7, float(y) * 0.7)
				var wx = nx + warp * 0.13
				var wy = ny + broad.get_noise_2d(float(x) * 0.7 + 91.0, float(y) * 0.7 - 37.0) * 0.16
				var radius = sqrt(wx * wx * 0.78 + wy * wy * 1.18)
				var n = broad.get_noise_2d(float(x), float(y)) * 0.5 + detail.get_noise_2d(float(x), float(y)) * 0.5
				var edge = clampf((1.12 - radius + n * 0.24) * 2.2, 0.0, 1.0)
				var core = clampf(0.62 + n * 0.5, 0.0, 1.0)
				var alpha = pow(edge, 0.72) * core
				var shade = 0.72 + core * 0.22
				img.set_pixel(x, y, Color(shade, shade, shade, alpha))
		m.smoke_tex_realistic_res = ImageTexture.create_from_image(img)
	return m.smoke_tex_realistic_res

func _smoke_tex() -> Texture2D:                              # мягкое облако: радиальный спад × фрактальный шум
	if m.smoke_tex_res == null:
		var N = 128
		var nz = FastNoiseLite.new(); nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH; nz.fractal_type = FastNoiseLite.FRACTAL_FBM; nz.fractal_octaves = 4; nz.frequency = 0.04; nz.seed = 11
		var img = Image.create(N, N, false, Image.FORMAT_RGBA8)
		for y in N:
			for x in N:
				var d = Vector2(x - N * 0.5 + 0.5, y - N * 0.5 + 0.5).length() / (N * 0.5)
				var fall = pow(clampf(1.0 - d, 0.0, 1.0), 1.15)
				var v = clampf(0.55 + 0.75 * nz.get_noise_2d(x, y), 0.0, 1.0)
				var a = clampf(fall * v * 1.5, 0.0, 1.0)
				var c = 0.75 + 0.25 * v
				img.set_pixel(x, y, Color(c, c, c, a))
		m.smoke_tex_res = ImageTexture.create_from_image(img)
	return m.smoke_tex_res

func _realistic_smoke_emitter_count(player_source: bool = true) -> int:
	var count = 0
	for i in range(m.smoke_emitters.size() - 1, -1, -1):
		var entry: Dictionary = m.smoke_emitters[i]
		var particles = entry.get("particles")
		if not is_instance_valid(particles):
			m.smoke_emitters.remove_at(i)
			continue
		if bool(entry.get("player_source", false)) == player_source:
			count += 1
	return count

func _retire_realistic_smoke_emitter(entry: Dictionary) -> void:
	var particles = entry.get("particles")
	if not is_instance_valid(particles): return
	particles.emitting = false
	var old_particles = particles as GPUParticles3D
	m.get_tree().create_timer(5.5).timeout.connect(func():
		if is_instance_valid(old_particles): old_particles.queue_free())

func _realistic_smoke_candidate_wins(player_source: bool, parent: Node3D, pos: Vector3) -> bool:
	var budget = C.REALISTIC_SMOKE_MAX_PLAYER_EMITTERS if player_source else C.REALISTIC_SMOKE_MAX_DEBRIS_EMITTERS
	if _realistic_smoke_emitter_count(player_source) < budget: return true
	var candidate_time = Time.get_ticks_msec()
	var candidate_position = parent.to_global(pos)
	var worst_index = -1
	var worst_score = -INF
	for i in range(m.smoke_emitters.size()):
		var entry: Dictionary = m.smoke_emitters[i]
		if bool(entry.get("player_source", false)) != player_source: continue
		var score = 0.0
		if player_source:
			# Чем старее повреждение, тем раньше оно уступает слот новому.
			score = -float(entry.get("created_ms", 0))
			if score > worst_score:
				worst_score = score
				worst_index = i
		else:
			var source_position: Vector3 = entry.get("source_position", Vector3.ZERO)
			var source_node = entry.get("source_node")
			if is_instance_valid(source_node):
				source_position = source_node.to_global(entry.get("source_local_position", Vector3.ZERO))
			var camera_position = m.cam.global_position if is_instance_valid(m.cam) else (m.ship.global_position if is_instance_valid(m.ship) else Vector3.ZERO)
			score = source_position.distance_squared_to(camera_position)
			if score > worst_score:
				worst_score = score
				worst_index = i
	if worst_index < 0: return false
	var candidate_score = -float(candidate_time) if player_source else candidate_position.distance_squared_to(m.cam.global_position if is_instance_valid(m.cam) else m.ship.global_position)
	if candidate_score >= worst_score: return false
	_retire_realistic_smoke_emitter(m.smoke_emitters[worst_index])
	m.smoke_emitters.remove_at(worst_index)
	return true

func _spark_fx(parent: Node3D, pos: Vector3, dir: Vector3, life_s: float, k: float = 1.0, with_sparks: bool = true) -> GPUParticles3D:
	if m.evo_mode: return
	var aabb = AABB(Vector3(-400, -400, -400), Vector3(800, 800, 800))
	var smoke: GPUParticles3D = null
	var smoke_quality = clampi(int(m.cfg.get("smoke_quality", m.SMOKE_QUALITY_SIMPLE)), m.SMOKE_QUALITY_OFF, m.SMOKE_QUALITY_REALISTIC)
	var is_player_smoke = parent == m.ship
	var allow_realistic_smoke = smoke_quality != m.SMOKE_QUALITY_REALISTIC or _realistic_smoke_candidate_wins(is_player_smoke, parent, pos)
	if smoke_quality != m.SMOKE_QUALITY_OFF and allow_realistic_smoke:
		# --- дым: клубы расширяются, закручиваются и постепенно рассеиваются ---
		smoke = GPUParticles3D.new()
		var pm = ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		if smoke_quality == m.SMOKE_QUALITY_SIMPLE:
			pm.emission_sphere_radius = 1.2
		else:
			# Старт эмиссии почти в точке сопла: не оставляем пустую зону рядом с камерой.
			pm.emission_sphere_radius = 0.28
		pm.direction = dir
		pm.spread = 20.0
		pm.gravity = Vector3(0, 2.5, 0)
		pm.angle_min = -180.0
		pm.angle_max = 180.0
		pm.angular_velocity_min = -22.0 if smoke_quality == m.SMOKE_QUALITY_SIMPLE else -13.0
		pm.angular_velocity_max = 22.0 if smoke_quality == m.SMOKE_QUALITY_SIMPLE else 13.0
		var sm = StandardMaterial3D.new()
		sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		sm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		sm.billboard_keep_scale = true
		sm.albedo_texture = _smoke_tex() if smoke_quality == m.SMOKE_QUALITY_SIMPLE else _smoke_tex_realistic()
		sm.vertex_color_use_as_albedo = true
		sm.proximity_fade_enabled = true
		sm.proximity_fade_distance = 4.0
		sm.no_depth_test = false
		var qs = QuadMesh.new()
		# Более крупный билборд помогает видеть дым от передних моторов, которые дальше от chase-камеры.
		qs.size = Vector2(1, 1) if smoke_quality == m.SMOKE_QUALITY_SIMPLE else Vector2(3.2, 2.3)
		qs.material = sm
		if smoke_quality == m.SMOKE_QUALITY_SIMPLE:
			# Исходный режим: параметры оставлены без изменений для прямого сравнения.
			pm.initial_velocity_min = 7.0
			pm.initial_velocity_max = 17.0
			pm.damping_min = 0.9
			pm.damping_max = 1.8
			pm.scale_min = 5.0
			pm.scale_max = 10.0
			pm.scale_curve = m._curve_tex([[0.0, 0.3], [0.35, 1.0], [1.0, 2.0]])
			pm.color_ramp = m._grad_tex([0.0, 0.1, 0.55, 1.0], [Color(0.04, 0.04, 0.04, 0.0), Color(0.05, 0.05, 0.05, 0.95), Color(0.18, 0.17, 0.16, 0.75), Color(0.38, 0.36, 0.34, 0.0)])
			pm.turbulence_enabled = true
			pm.turbulence_noise_strength = 2.2
			pm.turbulence_noise_scale = 2.4
			pm.turbulence_noise_speed = Vector3(0.0, 0.4, 0.0)
			pm.turbulence_influence_min = 0.04
			pm.turbulence_influence_max = 0.14
			smoke.amount = maxi(12, int(100.0 * k))
			smoke.lifetime = 5.4
		else:
			# Реалистичный режим: тяжёлый дым почти не уносится от сопла, расширяется и распадается на неровные клубы.
			pm.initial_velocity_min = 0.6
			pm.initial_velocity_max = 2.8
			pm.damping_min = 0.8
			pm.damping_max = 1.5
			pm.scale_min = 22.0
			pm.scale_max = 32.0
			pm.scale_curve = m._curve_tex([[0.0, 0.72], [0.12, 1.15], [0.58, 2.0], [1.0, 2.65]])
			pm.color_ramp = m._grad_tex([0.0, 0.018, 0.24, 0.68, 1.0], [Color(0.012, 0.012, 0.013, 0.0), Color(0.018, 0.018, 0.02, 1.0), Color(0.035, 0.034, 0.033, 1.0), Color(0.09, 0.088, 0.085, 0.82), Color(0.22, 0.21, 0.20, 0.0)])
			pm.turbulence_enabled = true
			pm.turbulence_noise_strength = 4.4
			pm.turbulence_noise_scale = 1.55
			pm.turbulence_noise_speed = Vector3(0.0, 0.8, 0.0)
			pm.turbulence_influence_min = 0.12
			pm.turbulence_influence_max = 0.32
			# Длиннее шлейф: дым живёт дольше, но растёт вместе с ним и требуемая эмиссия.
			smoke.lifetime = 7.5
			# Фиксированный размер пула: не меняем GPU-ресурс каждый кадр.
			# Глобальный лимит эмиттеров ограничивает суммарную нагрузку.
			smoke.amount = C.REALISTIC_SMOKE_PARTICLES_PER_EMITTER
		smoke.add_to_group("smoke_fx")
		smoke.process_material = pm
		smoke.draw_pass_1 = qs
		smoke.local_coords = false
		smoke.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
		smoke.visibility_aabb = aabb
		smoke.position = pos
		smoke.fixed_fps = 0
	# --- искры: независимы от режима дыма ---
	var sparks = GPUParticles3D.new()
	var pm2 = ParticleProcessMaterial.new()
	pm2.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm2.emission_sphere_radius = 0.6
	pm2.direction = dir
	pm2.spread = 65.0
	pm2.initial_velocity_min = 22.0
	pm2.initial_velocity_max = 65.0
	pm2.gravity = Vector3(0, -14.0, 0)
	pm2.scale_min = 0.5
	pm2.scale_max = 1.0
	pm2.particle_flag_align_y = true
	pm2.color_ramp = m._grad_tex([0.0, 0.35, 1.0], [Color(1.0, 0.95, 0.6, 1.0), Color(1.0, 0.45, 0.1, 0.9), Color(0.4, 0.07, 0.0, 0.0)])
	var spm = StandardMaterial3D.new()
	spm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	spm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	spm.billboard_keep_scale = true
	spm.vertex_color_use_as_albedo = true
	spm.albedo_texture = _fx_tex()
	var qp = QuadMesh.new()
	qp.size = Vector2(0.18, 1.6)
	qp.material = spm
	sparks.process_material = pm2
	sparks.draw_pass_1 = qp
	sparks.amount = maxi(6, int(30.0 * k))
	sparks.lifetime = 0.9
	sparks.local_coords = false
	sparks.visibility_aabb = aabb
	sparks.position = pos
	if smoke != null:
		parent.add_child(smoke)
		smoke.emitting = true
		if smoke_quality == m.SMOKE_QUALITY_REALISTIC:
			m.smoke_emitters.append({
				"particles": smoke,
				"player_source": is_player_smoke,
				"source_position": parent.to_global(pos),
				"source_node": parent,
				"source_local_position": pos,
				"created_ms": Time.get_ticks_msec()
			})
	if with_sparks:
		parent.add_child(sparks)
		sparks.emitting = true
	return smoke
	if life_s <= 0.0: return
	var tm = m.get_tree().create_timer(life_s)
	tm.timeout.connect(func():
		if is_instance_valid(smoke): smoke.emitting = false
		if is_instance_valid(sparks): sparks.emitting = false
		await m.get_tree().create_timer(5.5).timeout
		if is_instance_valid(smoke): smoke.queue_free()
		if is_instance_valid(sparks): sparks.queue_free())
 
func _ensure_damage_smoke(key: String, parent: Node3D, pos: Vector3, player_source: bool, frac: float) -> void:
	var cur: Dictionary = m.damage_smoke.get(key, {})
	var ps = cur.get("particles")
	if ps != null and is_instance_valid(ps) and (ps as GPUParticles3D).emitting: return
	if Time.get_ticks_msec() - int(cur.get("ms", -60000)) < 2000: return       # после вытеснения приоритетом даём событийному дыму окно
	var smoke: GPUParticles3D = _spark_fx(parent, pos, Vector3.UP, 0.0, clampf(1.3 - frac, 0.6, 1.3), false)
	m.damage_smoke[key] = {"particles": smoke, "ms": Time.get_ticks_msec()}

func _stop_damage_smoke(key: String) -> void:
	var cur: Dictionary = m.damage_smoke.get(key, {})
	m.damage_smoke.erase(key)
	var ps = cur.get("particles")
	if ps != null and is_instance_valid(ps):
		(ps as GPUParticles3D).emitting = false
		m.get_tree().create_timer(5.0).timeout.connect(func(): if is_instance_valid(ps): ps.queue_free())

func _update_smoke_emitters() -> void:
	# Только очистка реестра. Параметры GPU-эмиттеров не меняются каждый кадр.
	_realistic_smoke_emitter_count()

