class_name CameraDirector
extends RefCounted
## Камера и вступительные катсцены. Пишет/читает поля главного узла m.*

const C = preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _intro_late_place() -> void:                                           # опоздавшие (каждый четвёртый бот): до своего вылета скрыты, чтобы не «стоять» в воздухе нигде в кадрах
	m.intro_late.clear()
	if m.bots.is_empty(): return
	var tp0: Array = m._track_at(0.0)
	var f = Vector3(tp0[1].x, 0.0, tp0[1].y); var r = Vector3(-f.z, 0.0, f.x)   # направление гонки и вправо от него
	var k = 0
	for i in m.bots.size():
		if i % 4 != 1: continue
		var rb: RigidBody3D = (m.bots[i] as Dictionary)["rb"]
		var slot = rb.global_transform                                    # все уже расставлены по местам
		var side = -1.0 if k % 2 == 0 else 1.0
		var fp: Vector3 = slot.origin + r * (150.0 * side) - f * 1100.0 + Vector3.UP * 280.0   # старт подлёта: позади решётки, выше, вбок
		fp.y = maxf(fp.y, m.height(fp.x, fp.z) + 150.0)
		var ctrl: Vector3 = slot.origin + Vector3.UP * 340.0 - f * 300.0 + r * (140.0 * side)   # контрольная точка дуги: сверху-сзади, со смещением к своему борту
		m.intro_late.append({"i": i, "slot": slot, "from": fp, "ctrl": ctrl, "side": side, "t0": 8.3 + 0.4 * float(k), "dur": 2.5})   # вылет ещё на слайде снижения (8.3…9.1 с), прибытие 10.8…11.6 с — медленно, до схемы и пролётов
		rb.global_transform = Transform3D(Basis.from_euler(Vector3(0.0, 0.17 * side, 0.12 * side)), fp)
		rb.linear_velocity = Vector3.ZERO; rb.angular_velocity = Vector3.ZERO
		rb.visible = false                                                 # пока не вылетел — его нигде не видно
		k += 1

func _intro_late_step(u: float) -> void:                                    # подлёт опоздавших: дуга над решёткой (Безье), торможение с задиранием носа и креном, докатка к боевой ориентации
	for it in m.intro_late:
		var b: Dictionary = m.bots[int(it["i"])]; var rb: RigidBody3D = b["rb"]
		var t = clampf((u - float(it["t0"])) / float(it["dur"]), 0.0, 1.0)
		rb.visible = t > 0.0
		if t <= 0.0: continue
		var slot: Transform3D = it["slot"]
		var k = 1.0 - pow(1.0 - t, 1.8)                                    # разгон и длинное торможение: в середине путь почти линейный, края мягкие
		var p0: Vector3 = it["from"]; var pc: Vector3 = it["ctrl"]; var p2: Vector3 = slot.origin
		var a0 = p0.lerp(pc, k); var a1 = pc.lerp(p2, k)
		var pos = a0.lerp(a1, k)                                           # квадратичная Безье: кривая вместо прямой
		var d1 = a1 - a0                                                   # касательная = направление полёта
		if d1.length() < 1.0: d1 = -slot.basis.z
		var side: float = it["side"]
		var bank = side * 0.22 * sin(PI * minf(t * 1.15, 1.0))             # крен по дуге, выпрямляется у места
		var brake = clampf((t - 0.3) / 0.7, 0.0, 1.0)
		var pitch = 0.2 * sin(PI * brake)                                  # нос задирается при торможении и опускается при постановке
		var q = Quaternion(Basis.looking_at(d1.normalized(), Vector3.UP)) * Quaternion(Basis.from_euler(Vector3(pitch, 0.0, bank)))
		q = q.slerp(slot.basis.get_rotation_quaternion(), clampf((t - 0.75) / 0.25, 0.0, 1.0))   # последняя четверть — докатка к ориентации в строю
		rb.global_transform = Transform3D(Basis(q), pos)
		b["thr"] = 1.0 if t < 0.75 else 0.0                                 # ореолы форсажа на разгоне, гаснут перед постановкой

func _intro_late_reset() -> void:                                           # пропуск катсцены: опоздавшие мгновенно на местах
	for it in m.intro_late:
		var b: Dictionary = m.bots[int(it["i"])]; var rb: RigidBody3D = b["rb"]
		rb.global_transform = it["slot"]; rb.linear_velocity = Vector3.ZERO; rb.angular_velocity = Vector3.ZERO
		rb.visible = true; b["thr"] = 0.0
	m.intro_late.clear()

func _intro_late_dists() -> Array:                                          # (снимки вступления) сколько метров осталось опоздавшим до своих мест
	var out: Array = []
	for it in m.intro_late:
		var rb: RigidBody3D = (m.bots[int(it["i"])] as Dictionary)["rb"]
		out.append(snappedf(rb.global_position.distance_to((it["slot"] as Transform3D).origin), 1.0))
	return out

func _intro_fade_node() -> ColorRect:                                       # чёрная вуаль склеек слайдов: выше 3D (слой 5), ниже интерфейса (слой 10)
	if m.intro_fade == null:
		var cl = CanvasLayer.new(); cl.layer = 5; m.add_child(cl)
		m.intro_fade = ColorRect.new(); m.intro_fade.color = Color.BLACK; m.intro_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
		m.intro_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE; m.intro_fade.visible = false
		cl.add_child(m.intro_fade)
	return m.intro_fade

func _intro_fade_step() -> void:                                            # вуаль: плавное проявление в начале и постепенные затемнение/осветление на склейках — камера в это время не останавливается
	if m.intro_fade == null and not m.in_cutscene(): return
	var fr = _intro_fade_node()
	if m.intro_skipped or not m.in_cutscene():
		fr.visible = false; return
	var u = m.INTRO_T - m.start_t
	var a = 1.0 - smoothstep(0.0, 0.5, u)                                   # проявление из чёрного за полсекунды
	for c in m.INTRO_CUTS: a = maxf(a, smoothstep(0.35, 0.0, absf(u - float(c))))   # склейка: плавный провал в чёрный 0,7 с, вершина точно на склейке
	fr.visible = a > 0.001; fr.color.a = a

func _tour_step(pf: int) -> void:
	if pf == 20:
		m.ui._show_state("hud"); m.start_t = 0.0; m.racing = true; Engine.time_scale = 1.0
		m.ship.freeze = true; m.ship.collision_layer = 0; m.ship.collision_mask = 0; m.ship.visible = false
		for k in m.branches.size():
			if m.tour_c > 0 and k + 1 != m.tour_c: continue
			var br: Dictionary = m.branches[k]; var sin_: float = br["in"]; var sout: float = br["out"]
			m.tour_targets.append({"name": "c%d_a_podlet" % (k + 1), "path": 0, "s": sin_ - 800.0, "start": sin_ - 4200.0})
			m.tour_targets.append({"name": "c%d_b_vhod" % (k + 1), "path": k + 1, "s": sin_ + 3000.0, "start": sin_ + 300.0})
			m.tour_targets.append({"name": "c%d_c_seredina" % (k + 1), "path": k + 1, "s": (sin_ + sout) * 0.5, "start": (sin_ + sout) * 0.5 - 3200.0})
			if float(br["needle_s"]) > 0.0:
				var ns: float = br["needle_s"]
				m.tour_targets.append({"name": "c%d_d_ushko_izdali" % (k + 1), "path": k + 1, "fixed": [-1100.0, 0.0, 700.0, 0.0], "ns": ns})
				m.tour_targets.append({"name": "c%d_e_ushko_blizko" % (k + 1), "path": k + 1, "fixed": [-260.0, 0.0, 700.0, 0.0], "ns": ns})
				m.tour_targets.append({"name": "c%d_f_ushko_sboku" % (k + 1), "path": k + 1, "fixed": [-90.0, 520.0, 700.0, 0.0], "ns": ns})
				m.tour_targets.append({"name": "c%d_g_ushko_za_stenkoy" % (k + 1), "path": k + 1, "fixed": [190.0, 0.0, 700.0, 0.0], "ns": ns})
			else:
				m.tour_targets.append({"name": "c%d_d_vyhod" % (k + 1), "path": k + 1, "s": sout - 2500.0, "start": sout - 5600.0})
		m.tour_i = -1; m.tour_phase = "next"
	if pf < 25 or m.tour_i >= m.tour_targets.size() and m.tour_phase != "next": return
	var b: Dictionary = m.bots[m.tour_bot]; var rb = b["rb"] as RigidBody3D
	if m.tour_phase != "":
		m.ship.global_position = rb.global_position + Vector3(0, 600, 0)
	if m.tour_phase == "next":
		m.tour_i += 1
		if m.tour_i >= m.tour_targets.size(): m.get_tree().quit(); return
		var tg: Dictionary = m.tour_targets[m.tour_i]
		if tg.has("fixed"):                                                  # статичный кадр: камера у стенки «ушка», бот убран
			var fx: Array = tg["fixed"]; var br2: Dictionary = m.branches[int(tg["path"]) - 1]
			var tot2 = 0.0; var bp2: PackedVector2Array = br2["pts"]
			for i2 in range(1, bp2.size()): tot2 += bp2[i2].distance_to(bp2[i2 - 1])
			var nf2 = m._cut_frame(bp2, tot2 * 0.5); var pw: Vector2 = nf2[0]; var tw: Vector2 = nf2[1]; var nw: Vector2 = nf2[2]
			var cpos2 = Vector3(pw.x, float(fx[2]), pw.y) + Vector3(tw.x, 0, tw.y) * float(fx[0]) + Vector3(nw.x, 0, nw.y) * float(fx[1])
			m.fixed_cam = Transform3D(Basis.IDENTITY, cpos2).looking_at(Vector3(pw.x, 700.0, pw.y), Vector3.UP)
			m.ship.global_position = Vector3(pw.x, 800.0, pw.y); rb.global_position = Vector3(pw.x, 3000.0, pw.y); rb.freeze = true
			m.tour_pf0 = pf; m.tour_phase = "fixed_wait"; m.tour_ready = true; return
		var fr = m._track_at_p(float(tg["start"]), int(tg["path"])); var p2: Vector2 = fr[0]; var d2: Vector2 = fr[1]
		var alt = 430.0 if int(tg["path"]) > 0 else 1100.0
		if int(tg["path"]) > 0 and float((m.branches[int(tg["path"]) - 1] as Dictionary)["needle_s"]) > 0.0: alt = 900.0      # как в гонке: на срезку бот входит сверху
		rb.freeze = true; rb.global_transform = Transform3D(Basis.looking_at(Vector3(d2.x, 0, d2.y), Vector3.UP), Vector3(p2.x, alt, p2.y))
		rb.linear_velocity = Vector3(d2.x, 0, d2.y) * 700.0; rb.angular_velocity = Vector3.ZERO
		b["hold"] = alt; b["thr"] = 0.0; b["path"] = int(tg["path"]); b["fin"] = false; b["done"] = false; b["dnf"] = false; rb.freeze = false; b["resp"] = 0; b["fk"] = m.forks.size(); b["fkd"] = m.forks.size()
		var rl = m._rel_s(float(tg["start"])); b["rel"] = rl; b["prog"] = rl; b["rel_init"] = true; b["still"] = 0.0; b["pv"] = 0.0; b["icd"] = 1.0
		m.tour_pf0 = pf; m.tour_phase = "settle"; m.tour_ready = true
	elif m.tour_phase == "fixed_wait" and pf - m.tour_pf0 > 300:
		var tgf: Dictionary = m.tour_targets[m.tour_i]
		m.get_viewport().get_texture().get_image().save_png("/private/tmp/tour_%02d_%s.png" % [m.tour_i, String(tgf["name"])])
		print("TOUR ", m.tour_i, " ", tgf["name"], " fixed")
		m.tour_phase = "next"
	elif m.tour_phase == "settle" and pf - m.tour_pf0 > 300:
		rb.freeze = false; rb.linear_velocity = (-rb.global_transform.basis.z) * 700.0; m.tour_phase = "run"; m.tour_pf0 = pf
	elif m.tour_phase == "run":
		var tg2: Dictionary = m.tour_targets[m.tour_i]
		var cur_s = float(b["last_s"])
		if cur_s >= float(tg2["s"]) or pf - m.tour_pf0 > 1500:
			m.tour_phase = "shot"; m.tour_pf0 = pf
			var nm = "/private/tmp/tour_%02d_%s.png" % [m.tour_i, String(tg2["name"])]
			m.get_viewport().get_texture().get_image().save_png(nm)
			print("TOUR ", m.tour_i, " ", tg2["name"], " s=", int(cur_s), " v=", int((b["rb"] as RigidBody3D).linear_velocity.length()), " y=", int(rb.global_position.y), " hits=", b["hits"], " resp=", b["resp"])
			m.tour_phase = "next"

func _intro_cam(u: float) -> void:                                          # u = секунды от начала трека: 0–10.33 виды каньона, до 13.757 общий план решётки (последний слайд, со схемой трассы), 13.757–19.2 быстрые пролёты у случайных кораблей, в конце наш
	var o = m.ship.global_position
	var c = m._grid_center()
	var f = -m.ship.global_transform.basis.z; f.y = 0.0; f = f.normalized()
	var r = f.cross(Vector3.UP).normalized() * -1.0
	if m.intro_picks.size() < 4:
		m.intro_picks = range(m.bots.size()); m.intro_picks.shuffle()
	var pos: Vector3; var look = c; var fov = 70.0
	m.intro_u = u
	if u < m.INTRO_SLIDE_T:
		_intro_slide(u); return
	elif u < 13.757:                                                         # последний слайд — общий план решётки сзади-слева (видна вся шеренга и сопла), равномерный наезд; опоздавшие подъезжают сзади
		var t = clampf((u - m.INTRO_SLIDE_T) / (13.757 - m.INTRO_SLIDE_T), 0.0, 1.0)   # без smoothstep: камера не замирает у склейки
		var a = lerpf(2.45, 2.85, t)
		pos = c + (r * sin(a) - f * cos(a)) * lerpf(470.0, 400.0, t) + Vector3.UP * lerpf(100.0, 75.0, t)
	elif u < 19.2:                                                           # 4 коротких пролёта рядом со случайными кораблями
		var k = mini(int((u - 13.757) / 1.36), 3); var t = fmod(u - 13.757, 1.36) / 1.36
		var tb = (m.bots[int(m.intro_picks[k]) % m.bots.size()]["rb"] as RigidBody3D).global_position
		if m.world_env != null: m.world_env.fog_density = C.FOG_BASE
		if k % 2 == 1:                                                       # сзади: камера догоняет корабль и проскакивает сбоку
			pos = tb - f * lerpf(95.0, 25.0, t) + r * lerpf(-30.0, 38.0, t) * (1.0 if k == 1 else -1.0) + Vector3.UP * (9.0 + 6.0 * t)
			look = tb + f * 40.0
		else:
			var a = lerpf(-0.9, 0.9, t) * (1.0 if k == 0 else -1.0) + (0.0 if k == 0 else 1.57)
			pos = tb + (r * cos(a) + f * sin(a) * 1.4) * lerpf(70.0, 48.0, t) + Vector3.UP * (10.0 + 8.0 * t)
			look = tb
		fov = 62.0 + 10.0 * t
	else:                                                                    # финал: наш корабль, камера заходит ему за корму — как в гонке
		var t = smoothstep(0.0, 1.0, (u - 19.2) / 1.8)
		var a = lerpf(0.6, PI, t)
		pos = o + (r * sin(a) + f * cos(a)) * lerpf(70.0, 85.0, t) + Vector3.UP * lerpf(10.0, 22.0, t)
		look = o + f * 60.0 * t + Vector3.UP * (3.0 + 3.0 * t)
	pos.y = maxf(pos.y, m.height(pos.x, pos.z) + 15.0)
	m.cam.global_transform = Transform3D(Basis.IDENTITY, pos).looking_at(look, Vector3.UP)
	m.cam.fov = fov

func _intro_slide_setup() -> void:                                          # геометрия слайдов: расстояния до кромки в двух местах и точка прицела на гребне
	var p0: Array = m._track_at(0.0)
	var pc: Array = m._track_at(5900.0); var pc2: Array = m._track_at(7400.0)
	var pf: Array = m._track_at(11400.0); var rightf = Vector3(-pf[1].y, 0.0, pf[1].x)   # точка прицела на гребне в 4–5,5 км впереди камеры
	m.intro_slide_geo = {"f": Vector3(p0[1].x, 0.0, p0[1].y), "rim_d": m._rim_dist(pc), "rim_d2": m._rim_dist(pc2), "rim_far": Vector3(pf[0].x, 5500.0, pf[0].y) + rightf * m._rim_dist(pf)}

func _intro_slide(u: float) -> void:                                        # слайдшоу: камеры едут без остановок (движение линейное, склейка гаснет в чёрном), решётки в первых кадрах нет
	if m.intro_slide_geo.is_empty(): _intro_slide_setup()
	var grid = m._grid_center()
	var pos: Vector3; var look: Vector3
	if u < 4.1:                                                              # панорама: над осью в 6–7 км от старта, плывём вперёд по ходу гонки и смотрим вдоль каньона — старт за спиной
		var t = clampf(u / 4.1, 0.0, 1.0)
		var p: Array = m._track_at(lerpf(6000.0, 6800.0, t))
		var lp: Array = m._track_at(lerpf(11600.0, 12400.0, t))
		pos = Vector3(p[0].x, 4400.0, p[0].y)
		look = Vector3(lp[0].x, 2600.0, lp[0].y)
	elif u < 8.11:                                                           # кромка и небо: у стенки на четверти расстояния до гребня, чуть ниже кромки, взгляд вдоль гребня вперёд
		var t = clampf((u - 4.1) / 4.01, 0.0, 1.0)
		var p: Array = m._track_at(lerpf(7000.0, 7800.0, t))
		pos = Vector3(p[0].x, 5050.0, p[0].y) + Vector3(-p[1].y, 0.0, p[1].x) * (0.25 * float(m.intro_slide_geo["rim_d2"]))
		look = m.intro_slide_geo["rim_far"]
	else:                                                                    # снижение к решётке: с 3 км до 0,9 км, 3000 → 2050 м, взгляд на центр решётки
		var t = clampf((u - 8.11) / (m.INTRO_SLIDE_T - 8.11), 0.0, 1.0)
		var p: Array = m._track_at(lerpf(3000.0, 900.0, t))
		pos = Vector3(p[0].x, lerpf(3000.0, 2050.0, t), p[0].y)
		look = grid + Vector3(0.0, 50.0, 0.0)
	pos.y = maxf(pos.y, m.height(pos.x, pos.z) + 15.0)
	m.cam.global_transform = Transform3D(Basis.IDENTITY, pos).looking_at(look, Vector3.UP)
	m.cam.fov = 70.0

func _cam_tail(dt: float) -> void:                                          # угол обзора и тряска: общие для всех видов
	var base_fov = 70.0 + 25.0 * clampf(m.ship.linear_velocity.length() / m._max_speed_limit(), 0.0, 1.0)
	var dolly_mix = m.cam_dolly_fov_weight * clampf(m.P("cam_dolly_strength"), 0.0, 1.0)
	var dolly_fov_add = maxf(m.P("cam_dolly_fov"), 0.0) * dolly_mix
	m.cam.fov = clampf(base_fov + dolly_fov_add, 8.0, 130.0)
	var shake_fov_gain = tan(deg_to_rad(m.cam.fov * 0.5)) / maxf(tan(deg_to_rad(base_fov * 0.5)), 0.001)
	m.shake_imp = maxf(0.0, m.shake_imp - dt * 1.4)
	var sk = m.P("cam_shake")
	if sk > 0.001 and m.frame > 3 and m.ui.state != "menu":                         # тряска камеры: от тяги, скорости и ударов
		var tt = Time.get_ticks_msec() * 0.001
		var hp = m.ship_health()
		var kth: float = float(m.active_ship_profile.get("camera_shake_scale", 1.0)) * lerpf(C.SHAKE_HEALTH_MIN, 1.0, hp)     # чем сильнее корабль разбит, тем ниже порог
		var a_amp = 0.0 if (m.p_fin or m.p_dsq) else clampf((m.acc_s - C.SHAKE_ACC0 * kth) / ((C.SHAKE_ACC1 - C.SHAKE_ACC0) * kth), 0.0, 1.0)
		var amp = (a_amp * 0.8 + m.shake_imp) * sk * (1.0 + (1.0 - hp) * 1.2) * shake_fov_gain # компенсируем визуальное ослабление тряски при широком FOV
		if amp > 0.001:
			var off2 = Vector3(sin(tt * 83.0), sin(tt * 67.0 + 1.7), sin(tt * 97.0 + 0.4)) * 0.5 * amp
			m.cam.global_position += m.cam.global_transform.basis * off2
			m.cam.rotate_object_local(Vector3.FORWARD, sin(tt * 53.0) * 0.004 * amp)

func _cam_dolly_cancel() -> void:
	m.cam_dolly_elapsed = -1.0
	m.cam_dolly_weight = 0.0
	m.cam_dolly_fov_weight = 0.0
	m.cam_dolly_armed = true

func _cam_dolly_step(dt: float) -> float:
	var threshold = maxf(m.P("cam_dolly_accel"), 0.0)
	var duration = clampf(m.P("cam_dolly_duration"), 0.0, 3.0)
	var strength = clampf(m.P("cam_dolly_strength"), 0.0, 1.0)
	var away_dir = (m.ship.global_position - m.cam.global_position).normalized()
	var away_accel = m.accel_vec_s.dot(away_dir)
	var ship_back = m.ship.global_transform.basis.z.normalized()
	var ship_to_camera = (m.cam.global_position - m.ship.global_position).normalized()
	var rear_angle = rad_to_deg(ship_back.angle_to(ship_to_camera))
	var allowed_rear_angle = clampf(m.P("cam_dolly_rear_angle"), 0.0, 180.0)
	var camera_is_behind = ship_back.dot(ship_to_camera) > 0.0 and rear_angle <= allowed_rear_angle
	if not m.racing or m.start_t > 0.0 or m.P("cam_dolly_enabled") < 0.5 or threshold <= 0.0 or duration <= 0.0 or strength <= 0.001:
		m.cam_dolly_elapsed = -1.0
		m.cam_dolly_weight = 0.0
		m.cam_dolly_fov_weight = 0.0
		if not m.racing or threshold <= 0.0 or away_accel < threshold * 0.65: m.cam_dolly_armed = true
		return 0.0
	if m.cam_dolly_elapsed < 0.0 and away_accel < threshold * 0.65: m.cam_dolly_armed = true
	if m.cam_dolly_elapsed < 0.0 and m.cam_dolly_armed and camera_is_behind and away_accel >= threshold:
		m.cam_dolly_elapsed = 0.0
		m.cam_dolly_armed = false
		return 0.0
	if m.cam_dolly_elapsed < 0.0: return 0.0
	m.cam_dolly_elapsed += minf(dt, 0.05)
	if m.cam_dolly_elapsed >= duration:
		m.cam_dolly_elapsed = -1.0
		m.cam_dolly_armed = away_accel < threshold * 0.65
		return 0.0
	var progress = clampf(m.cam_dolly_elapsed / duration, 0.0, 1.0)
	var fade_phase = progress * 2.0 if progress <= 0.5 else (1.0 - progress) * 2.0
	return fade_phase * fade_phase * fade_phase * (fade_phase * (fade_phase * 6.0 - 15.0) + 10.0)

func _camera(dt: float) -> void:
	if (m.ui_shot == "cutcam" or m.ui_shot == "hatchcam" or m.ui_shot == "spurcam" or m.ui_shot == "cutship" or m.ui_shot == "gridcam" or m.ui_shot == "liverycam" or m.ui_shot == "shippic") and m.cc_on: _cam_dolly_cancel(); m.cam.global_transform = m.cc_tf; m.cam.fov = m.cc_fov; return
	var t = m.ship.global_transform
	if m.ui_shot == "tour" and m.tour_ready:                                      # режим съёмки: камера за ботом
		_cam_dolly_cancel()
		if m.tour_phase == "fixed_wait": m.cam.global_transform = m.fixed_cam; return
		var tb: Dictionary = m.bots[m.tour_bot]; var trb = tb["rb"] as RigidBody3D
		var tfw = -trb.global_transform.basis.z
		var cpos = trb.global_position - tfw * 190.0 + Vector3(0, 55, 0)
		m.cam.global_transform = Transform3D(Basis.IDENTITY, cpos).looking_at(trb.global_position + tfw * 260.0, Vector3.UP); return
	if m.intro_on and m.start_t > m.INTRO_T - C.INTRO_CUT:                           # катсцена под вступление: облёт стартовой решётки
		_cam_dolly_cancel()
		m.cam_snap = true; _intro_cam(m.INTRO_T - m.start_t); return
	if m.ui != null and m.ui.state == "menu":                                    # главное меню: камера медленно облетает корабль
		_cam_dolly_cancel()
		var ya = Time.get_ticks_msec() / 1000.0 * 0.22
		var cp = t.origin + Vector3(sin(ya) * 125.0, 22.0, cos(ya) * 125.0)
		var look = t.origin + Vector3(0, 2, 0)
		var rgt = Vector3(cp.z - t.origin.z, 0.0, -(cp.x - t.origin.x)).normalized()
		m.cam.global_transform = Transform3D(Basis.IDENTITY, cp).looking_at(look - rgt * 46.0, Vector3.UP); return        # корабль смещён вправо от тёмной панели меню
	if m.CAM_MODES[m.cam_mode] == "cockpit":                                     # вид из кабины: камера жёстко закреплена на корабле
		_cam_dolly_cancel()
		if not m.interior_vis and not m.interior_forced: m.interior_forced = true; m.interior_vis = true; m._apply_interior()      # в кабине интерьер принудительно; настройка вернётся при выходе
		var tgt = Vector2(-m.look_in.x * C.LOOK_YAW, -m.look_in.y * C.LOOK_PITCH)          # стик вправо — взгляд вправо, вверх — вверх
		var kl = 1.0 - exp(-minf(dt, 0.1) * (9.0 if m.look_in.length() > 0.01 else 3.5))      # за стиком быстро, обратно к «вперёд» плавно
		m.look_cur = m.look_cur.lerp(tgt, kl)
		m.cam.global_transform = Transform3D(t.basis * Basis.from_euler(Vector3(m.look_cur.y, m.look_cur.x, 0.0), EULER_ORDER_YXZ), t * m._cockpit_eye())
		m.cam_snap = true; _cam_tail(dt); return
	m.look_cur = Vector2.ZERO
	if m.interior_forced:                                                          # вышли из кабины: интерьер по настройке
		m.interior_forced = false
		m.interior_vis = bool(m.cfg.get("gfx_interior", true))
		m._apply_interior()
	var rel: Vector3; var look: Vector3; var up = t.basis.y
	match m.CAM_MODES[m.cam_mode]:
		"chase": rel = t.basis * Vector3(0, 22, 85); look = t * Vector3(0, 6, -60)
		"far": rel = t.basis * Vector3(0, 45, 170); look = t * Vector3(0, 0, -30)
		"side": rel = t.basis * Vector3(-95, 12, -5); look = t.origin; up = Vector3.UP
		"right": rel = t.basis * Vector3(95, 12, 15); look = t.origin + t.basis * Vector3(0, 0, 15); up = Vector3.UP
		_:
			m.free_yaw += dt * 0.35
			rel = Vector3(sin(m.free_yaw), 0.25, cos(m.free_yaw)) * 110.0; look = t.origin; up = Vector3.UP
	# камера «следует»: смещение относительно корабля догоняет плавно (на скорости не отстаёт, при манёврах запаздывает)
	var cs = maxf(m.P("cam_smooth"), 0.0)
	m.cam_dolly_weight = _cam_dolly_step(dt)
	var dolly_mix = m.cam_dolly_weight * clampf(m.P("cam_dolly_strength"), 0.0, 1.0)
	m.cam_dolly_fov_weight = m.cam_dolly_weight
	var k_off = 1.0 if cs * m.P("cam_off_lag") < 0.001 else 1.0 - exp(-dt / (cs * m.P("cam_off_lag")))
	var fresh = m.frame < 4 or m.cam_snap
	m.cam_rel = rel if fresh else m.cam_rel.lerp(rel, k_off)
	m.cam_up = up if fresh else m.cam_up.lerp(up, k_off).normalized()
	# якорь камеры: пружина по положению + по скорости (предсказание), поэтому на постоянной скорости нет отставания
	var lag = cs * m.P("cam_pos_lag")
	if fresh or (m.cam_p - t.origin).length() > 3000.0:
		m.cam_p = t.origin; m.cam_v = m.ship.linear_velocity
	else:
		if lag < 0.01:
			m.cam_p = t.origin; m.cam_v = m.ship.linear_velocity
		else:
			var w = 1.0 / lag
			var acc = w * w * (t.origin - m.cam_p) + 2.0 * w * (m.ship.linear_velocity - m.cam_v)
			m.cam_v += acc * dt; m.cam_p += m.cam_v * dt
	var pos = m.cam_p + m.cam_rel
	# Dolly zoom: move toward the ship by a tunable distance; FOV widening is tuned separately.
	var dolly_offset = maxf(m.P("cam_dolly_offset"), 0.0) * dolly_mix
	if dolly_offset > 0.001:
		var toward_ship = t.origin - pos
		if toward_ship.length() > 0.001: pos += toward_ship.normalized() * dolly_offset
	# не проваливаться в землю: луч от корабля к камере + не ниже рельефа
	var q = PhysicsRayQueryParameters3D.create(t.origin + t.basis.y * 8.0, pos, 1)
	var hit = m.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty(): pos = hit["position"] + (hit["normal"] as Vector3) * 6.0
	var off = pos - t.origin                                   # не ближе 70 м к кораблю, иначе при ударе камера оказывается внутри него
	var min_camera_distance = maxf(10.0, 70.0 - dolly_offset)
	if off.length() < min_camera_distance: pos = t.origin + (off.normalized() if off.length() > 0.5 else Vector3.UP) * min_camera_distance
	# пол камеры по формуле высоты: за стенкой Generated-каньона m.height() даёт уровень плато, а на Static там ещё настоящее ущелье —
	# поэтому «пол» не поднимает камеру выше корабля, от скачка вверх («корабль резко отдаляется») на границе расчётной зоны
	pos.y = maxf(pos.y, minf(m.height(pos.x, pos.z) + 10.0, t.origin.y + 12.0))
	var dir = look - pos
	if dir.length() < 1.0: dir = -t.basis.z
	var want = Transform3D(Basis.IDENTITY, pos).looking_at(pos + dir, m.cam_up if absf(dir.normalized().dot(m.cam_up)) < 0.98 else Vector3.UP)
	if not fresh:
		var qq = m.cam.global_transform.basis.get_rotation_quaternion().slerp(want.basis.get_rotation_quaternion(), 1.0 if cs * m.P("cam_rot_lag") < 0.001 else 1.0 - exp(-dt / (cs * m.P("cam_rot_lag"))))
		m.cam.global_transform = Transform3D(Basis(qq), pos)
	else: m.cam.global_transform = want
	m.cam_snap = false
	_cam_tail(dt)

