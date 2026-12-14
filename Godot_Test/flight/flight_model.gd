class_name FlightModel
extends RefCounted
## Помощники полёта: скорость, снос, отрыв от рельефа, тяга/перекос, маневровые. Пишет/читает поля m.*

var m

func _init(main) -> void:
	m = main

func _max_speed_limit() -> float:
	return m.diagnostic_max_speed_override if m.diagnostic_max_speed_override > 0.0 else m.P("max_speed")

func _slip() -> float:
	var f = -m.ship.global_transform.basis.z
	var v = m.ship.linear_velocity
	if Vector2(v.x, v.z).length() < 30.0: return 0.0
	var a = Vector2(f.x, f.z).angle_to(Vector2(v.x, v.z))
	return -rad_to_deg(a)
func _depenetrate(dt: float) -> void:                                      # корабль оказался внутри рельефа (подробная плитка появилась поверх грубой): выталкиваем по нормали наружу
	if m.detail_swap_t <= 0.0: return
	m.detail_swap_t -= dt
	var t = m.ship.global_transform
	var worst = 0.0; var wn = Vector3.UP
	var c = m.hull_aabb.get_center(); var h = m.hull_aabb.size * 0.5 * 0.6
	for sx in [-1.0, 0.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 0.0, 1.0]:
				var pw: Vector3 = t * (c + Vector3(sx * h.x, sy * h.y, sz * h.z))
				var gh = m.height(pw.x, pw.z)
				var dv = gh - pw.y
				if dv <= 0.0: continue
				var dhx = (m.height(pw.x + 6.0, pw.z) - m.height(pw.x - 6.0, pw.z)) / 12.0
				var dhz = (m.height(pw.x, pw.z + 6.0) - m.height(pw.x, pw.z - 6.0)) / 12.0
				var nrm = Vector3(-dhx, 1.0, -dhz).normalized()
				var dn = dv * nrm.y
				if dn > worst: worst = dn; wn = nrm
	if worst > 3.0:
		m.soak_depen += 1
		m.ship.global_position += wn * (worst + 2.0)
		var vn = m.ship.linear_velocity.dot(wn)
		if vn < 0.0: m.ship.linear_velocity -= wn * vn
		m._log_event("DEPEN %.1f" % worst)

func _rel_s(sv: float) -> float:
	if m.s0 < 0.0: m.s0 = m._track_query(0.0, 0.0).y
	if m.track_open: return sv - m.s0
	return fposmod(sv - m.s0 + m.trk_len * 0.5, m.trk_len) - m.trk_len * 0.5

func _acc_prog(prog: float, rel_last: float, rel: float) -> float:
	var d = rel - rel_last
	if m.track_open: return prog + d
	if d > m.trk_len * 0.5: d -= m.trk_len
	elif d < -m.trk_len * 0.5: d += m.trk_len
	return prog + d

func _apply_atmospheric_drag(body: RigidBody3D, profile: Dictionary) -> void:
	var air = m.CARNIVAL_ATMOSPHERE.sample(body.global_position.y)
	var aero = m.CARNIVAL_AERODYNAMICS.evaluate_drag(body, float(air["density_kg_m3"]), float(air["speed_of_sound_mps"]), Vector3.ZERO, profile)
	body.apply_central_force(aero["force_n"])

func _finish_brake(body: RigidBody3D, mass: float) -> void:
	var v = body.linear_velocity; var sp = v.length()
	if sp < 8.0: return
	var vd = v / sp; var pos = body.global_position; var dstop = 7000.0
	for dd in range(400, 9001, 400):
		var q = pos + vd * float(dd)
		if m.height(q.x, q.z) > pos.y - 150.0: dstop = maxf(float(dd) - 400.0, 500.0); break
	var a = clampf(maxf(sp * sp / (2.0 * dstop * 0.7), 480.0), 160.0, 2400.0)
	body.apply_central_force(-vd * mass * a)

func _skew_torque(eng: Dictionary, have: Dictionary, kind: String, dir_w: Vector3, thrust: float, bs: Basis, com: Vector3) -> Vector3:
	var n_all = 0; var n_alive = 0; var s_all = Vector3.ZERO; var s_alive = Vector3.ZERO
	for k in eng:
		if eng[k]["kind"] != kind: continue
		var tq: Vector3 = (bs * ((eng[k]["pos"] as Vector3) - com)).cross(dir_w)
		n_all += 1; s_all += tq
		if have.has(k): n_alive += 1; s_alive += tq
	if n_alive == 0 or n_all == 0 or n_alive == n_all: return Vector3.ZERO
	return thrust * m.P("eng_skew") * (s_alive / float(n_alive) - s_all / float(n_all))

func _remaining(kind: String) -> float:
	var n = 0
	for k in m.engines: if m.engines[k]["kind"] == kind and m.parts.has(k): n += 1
	return float(n) / maxf(1.0, float(m.kind_total[kind]))

func _sync_physics() -> void:
	# Мир замораживается через Engine.time_scale = 0, но Godot при этом продолжает тикать физику с нулевым шагом и вызывать _physics_process(0).
	# Jolt с нулевым шагом выходит из Update сразу: приложенные силы (включая гравитацию) не применяются и не сбрасываются — копятся
	# за всю паузу и выстреливают одним рывком на первом кадре после возврата (корабль отбрасывало в сторону). Поэтому при заморозке
	# сервер физики выключается, а _physics_process ничего не прикладывает. Вызывается и при прямых присваиваниях Engine.time_scale.
	var frozen = Engine.time_scale == 0.0
	if frozen == m.physics_frozen: return
	_set_physics_frozen(frozen)

func _set_physics_frozen(frozen: bool) -> void:
	m.physics_frozen = frozen
	PhysicsServer3D.set_active(not frozen)

