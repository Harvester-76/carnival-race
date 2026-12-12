extends RefCounted
## Обвязка автотестов (soak / speedtest / ram / uishot-съёмка). В обычной игре не участвует.
## Ссылка на главный узел (main.gd) хранится в m: поля и методы main доступны как m.<имя>.

var m

func _init(main) -> void:
	m = main

const RAM_SPEEDS = [500.0, 1000.0, 2000.0, 3000.0, 4500.0]
const RAM_KINDS = [["пол", 15.0], ["пол", 45.0], ["стена", 0.0]]
const RAM_S = [12000.0, 40000.0]

# --- автотест «soak»: -- soak bot=N soakmax=секунд out=папка; окно настоящее, корабль игрока повторяет полёт бота N ---
func _soak_begin() -> void:
	m.ui._show_state("hud"); m.start_t = 3.0
	if m.ram: m.ship.freeze = true
	if m.fly: _fly_setup()
	elif m.ram: pass
	else: m.ship.collision_layer = 0; m.ship.collision_mask = 0
	m.soak_t0 = Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(m.evo_out if m.evo_out != "" else "/private/tmp/soak")
	m._slog("SOAK старт bot=%d name=%s max=%.0fс" % [m.soak_bot, m.bots[m.soak_bot]["name"], m.soak_max])

func _soak_sync() -> void:                                                 # автопилот-призрак: идёт по оси трассы на 3 км/с, высота = рельеф впереди + запас
	if m.start_t > 0.0: return
	var dt = 1.0 / 120.0
	m.soak_v = minf(m.soak_v + 600.0 * dt, m.soak_vmax)
	m.soak_s += m.soak_v * dt
	var at: Array = m._track_at(m.soak_s)
	var p: Vector2 = at[0]; var tg: Vector2 = at[1]
	var hmax = 0.0
	for k in range(0, 7): var q: Vector2 = (m._track_at(m.soak_s + k * 500.0))[0]; hmax = maxf(hmax, m.height(q.x, q.y))
	var tgt = minf(hmax + 350.0, m.RIM_Y - 100.0)
	var ny = m.soak_y + clampf(tgt - m.soak_y, -600.0 * dt, 900.0 * dt)
	var vy = (ny - m.soak_y) / dt; m.soak_y = ny
	var fwd = Vector3(tg.x, 0.0, tg.y)
	m.ship.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), Vector3(p.x, m.soak_y, p.y))
	m.ship.linear_velocity = fwd * m.soak_v + Vector3(0.0, vy, 0.0); m.ship.angular_velocity = Vector3.ZERO

func _soak_end(why: String) -> void:
	var b: Dictionary = m.bots[m.soak_bot]
	m._slog("SOAK конец: %s t=%.0fс прогресс=%.0f/%.0f км кадров_>33мс=%d >100мс=%d худший=%.0fмс мин_fps=%.0f" % [why, (Time.get_ticks_msec() - m.soak_t0) / 1000.0, _soak_prog() / 1000.0, m.race_len / 1000.0, m.soak_slow, m.soak_hitch, m.soak_worst * 1000.0, m.soak_fps_min])
	if m.fly: m._slog("FLY итог " + _fly_txt())
	_soak_shot("end")
	m.get_tree().quit()

func _soak_shot(tag: String) -> void:
	var d = m.evo_out if m.evo_out != "" else "/private/tmp/soak"
	m.soak_shot_n += 1
	m.get_viewport().get_texture().get_image().save_png("%s/bot%d_%03d_%s.png" % [d, m.soak_bot, m.soak_shot_n, tag])

func _soak_frame(dt: float) -> void:
	m.soak_fr += 1; m.soak_worst = maxf(m.soak_worst, dt); m.soak_sw = maxf(m.soak_sw, dt)
	if dt > 0.033: m.soak_slow += 1
	if dt > 0.1:
		m.soak_hitch += 1
		m._slog("HITCH %.0fмс v=%d state=%s lod0=%d jobs=%d" % [dt * 1000.0, int(m.ship.linear_velocity.length()), m.ui.state, _count_lod(0), m.chunk_jobs.size()])
	var el = (Time.get_ticks_msec() - m.soak_t0) / 1000.0
	if int(el) > m.soak_sec:
		m.soak_sec = int(el)
		var fps = m.soak_fr
		m.soak_fps_min = minf(m.soak_fps_min, float(fps))
		var b: Dictionary = m.bots[m.soak_bot]
		m._slog("SOAK t=%d fps=%d worst=%.0fмс прогресс=%.1fкм v=%d y=%d" % [m.soak_sec, fps, m.soak_sw * 1000.0, _soak_prog() / 1000.0, int(m.ship.linear_velocity.length()), int(m.ship.global_position.y)])
		m.soak_fr = 0; m.soak_sw = 0.0
		if m.soak_sec % 20 == 0: _soak_shot("t%d" % m.soak_sec)
		if m.fly: m._slog("FLY " + _fly_txt())
		if _soak_prog() >= m.race_len: _soak_end("финиш")
		elif m.fly and bool(m.bots[m.soak_bot].get("dnf", false)): _soak_end("корабль выбыл (DNF)")
		elif m.soak_sec >= m.soak_max: _soak_end("лимит времени")

func _count_lod(l: int) -> int:
	var n = 0
	for k in m.chunks.keys(): if k.z == l: n += 1
	return n

func _soak_prog() -> float: return float(m.bots[m.soak_bot]["prog"]) if m.fly else m.soak_s

func _fly_txt() -> String:
	var b: Dictionary = m.bots[m.soak_bot]
	var dbg_s = "hold=%d cos=%.2f vy=%d thr=%.2f " % [int(b["hold"]), m.ship.global_transform.basis.y.y, int(m.ship.linear_velocity.y), float(b["thr"])]
	dbg_s += String(b.get("dbg", "")) + " | "
	return dbg_s + "hits=%d вылетов=%d под_рельефом_кадров=%d (макс %.0f м) кадров_с_контактом=%d depen=%d деталей=%d" % [int(b["hits"]), int(b["resp"]), m.soak_under, m.soak_under_max, m.soak_contact, m.soak_depen, m.parts.size()]

# --- автотест «speedtest»: полный газ на заданных высотах, замер равновесной скорости: -- test speedtest ---
func _speedtest_begin() -> void:
	m.speedtest_active = true
	m.ui._show_state("hud"); m.start_t = 0.0; m.racing = true
	m.log_disabled = true
	m.assist = false
	m.ship.gravity_scale = 0.0; m.ship.lock_rotation = true                      # прямолинейный полёт: без гравитации и вращения
	m.ship.collision_layer = 0; m.ship.collision_mask = 0                        # чистый замер аэродинамики, рельеф не мешает
	for b in m.bots: (b["rb"] as RigidBody3D).freeze = true; b["dnf"] = true   # боты стоят на старте
	_speedtest_next()

func _speedtest_next() -> void:
	m.speedtest_i += 1
	if m.speedtest_i >= m.speedtest_alts.size():
		print("SPEEDTEST done"); m.get_tree().quit(); return
	var alt: float = m.speedtest_alts[m.speedtest_i]
	m.ship.global_position = Vector3(0.0, alt, 0.0)
	m.ship.global_transform.basis = Basis.IDENTITY
	m.ship.linear_velocity = Vector3(0.0, 0.0, -300.0)                         # разгонный инициал вперёд (-Z)
	m.ship.angular_velocity = Vector3.ZERO
	m.speedtest_t = 0.0; m.speedtest_v.clear()
	print("SPEEDTEST alt=%d begin" % int(alt))

func _speedtest_frame(dt: float) -> void:
	m.ship.angular_velocity = Vector3.ZERO
	m.ship.global_transform.basis = Basis.IDENTITY
	m.speedtest_t += dt
	var sp = m.ship.linear_velocity.length()
	m.speedtest_v.append(sp)
	if m.speedtest_t < 3.0 or int(m.speedtest_t * 10.0) % 20 == 0: return
	var n_tail = maxi(m.speedtest_v.size() - int(2.0 / maxf(dt, 0.001)), 1)   # последние 2 с: сошлось, если разброс < 2 м/с
	var vmin: float = m.speedtest_v[n_tail]; var vmax: float = vmin
	for j in range(n_tail, m.speedtest_v.size()):
		vmin = minf(vmin, m.speedtest_v[j]); vmax = maxf(vmax, m.speedtest_v[j])
	if m.speedtest_t < 16.0 and vmax - vmin >= 2.0: return
	var mean = 0.0
	for j in range(n_tail, m.speedtest_v.size()): mean += m.speedtest_v[j]
	mean /= float(m.speedtest_v.size() - n_tail)
	var air = m.CARNIVAL_ATMOSPHERE.sample(m.ship.global_position.y)
	print("SPEEDTEST alt=%d v_eq=%.0f м/с (%.0f км/ч) mach=%.2f rho=%.4f a0=%.1f t=%.1f" % [int(m.ship.global_position.y), mean, mean * 3.6, sp / float(air["speed_of_sound_mps"]), float(air["density_kg_m3"]), float(air["speed_of_sound_mps"]), m.speedtest_t])
	_speedtest_next()

func _fly_setup() -> void:                                                  # настоящий корабль становится «ботом» с генами бота 0
	var b: Dictionary = m.bots[0].duplicate()
	var eng = {}
	for nm in m.engines: eng[nm] = {"kind": m.engines[nm]["kind"], "pos": m.engines[nm]["pos"]}
	b["rb"] = m.ship; b["parts"] = m.parts; b["eng"] = eng; b["tot"] = m.kind_total.duplicate(); b["ptot"] = m.parts.size(); b["name"] = "Корабль-тест"
	for k in ["hits", "resp", "path", "fk", "ct"]: b[k] = 0
	b["ct"] = -999; b["fkd"] = -1; b["fin"] = false; b["done"] = false; b["dnf"] = false; b["rel_init"] = false; b["prog"] = 0.0; b["rel"] = 0.0
	b["still"] = 0.0; b["pv"] = 0.0; b["icd"] = 0.0; b["thr"] = 0.0; b["hold"] = m.START_ALT
	m.bots.append(b); m.soak_bot = m.bots.size() - 1

func _fly_step(dt: float) -> void:
	m._step_bots(dt)
	if m.start_t > 0.0: return
	var p = m.ship.global_position
	var dep = m.height(p.x, p.z) - p.y
	if dep > 2.0: m.soak_under += 1; m.soak_under_max = maxf(m.soak_under_max, dep)
	if m.ship.get_contact_count() > 0: m.soak_contact += 1

func _ram_step(dt: float) -> void:
	var ns = RAM_SPEEDS.size(); var nk = RAM_KINDS.size()
	if m.ram_i >= ns * nk * RAM_S.size(): _soak_end("ram: все пробы"); return
	if m.start_t > 0.0: return
	var spd: float = RAM_SPEEDS[m.ram_i % ns]; var kd: Array = RAM_KINDS[(m.ram_i / ns) % nk]; var sv: float = RAM_S[(m.ram_i / (ns * nk)) % RAM_S.size()]
	var at: Array = m._track_at(sv); var p: Vector2 = at[0]; var tg: Vector2 = at[1]
	var nn = Vector2(-tg.y, tg.x)
	var wall: bool = kd[0] == "стена"
	var ang = deg_to_rad(float(kd[1]))
	var dir = Vector3(nn.x, 0.0, nn.y) if wall else Vector3(tg.x * cos(ang), -sin(ang), tg.y * cos(ang))
	m.ram_f += 1
	if m.ram_f == 1:
		var y0 = m.height(p.x, p.y) + (250.0 if wall else 400.0)
		m.ship.freeze = true
		m.ship.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP), Vector3(p.x, y0, p.y))
		m.ship.linear_velocity = Vector3.ZERO; m.ship.angular_velocity = Vector3.ZERO
		m.ram_go = 0
	elif m.ram_go == 0:
		if (m.ram_f >= 300 and m.chunk_jobs.size() < 3) or m.ram_f > 1200:
			m.ship.freeze = false; m.ship.linear_velocity = dir * spd; m.ram_go = m.ram_f; m.ram_depth = 0.0; m.ram_cont = 0; m.ram_dep0 = m.soak_depen
	else:
		var q = m.ship.global_position
		m.ram_depth = maxf(m.ram_depth, m.height(q.x, q.z) - q.y)
		if m.ship.get_contact_count() > 0: m.ram_cont += 1
		if m.ram_f - m.ram_go >= 480:
			var endd = m.height(q.x, q.z) - q.y
			m._slog("RAM %s %d° v=%d s=%d: глубина_макс=%.1f м конец_под_рельефом=%s v_конец=%d контактных_кадров=%d depen=%d%s" % [kd[0], int(kd[1]), int(spd), int(sv), m.ram_depth, "ДА" if endd > 5.0 else "нет", int(m.ship.linear_velocity.length()), m.ram_cont, m.soak_depen - m.ram_dep0, "  ТУННЕЛЬ" if m.ram_depth > 30.0 else ""])
			m.ram_i += 1; m.ram_f = 0; m.ram_go = 0

# --- съёмка срезок изнутри: -- uishot=cutcam [tourc=N]: камера стоит в расщелине на разных высотах, без интерфейса, кадры в /private/tmp/cuts/ ---
func _cutcam_step(pf: int) -> void:
	if pf == 20:
		m.ui._show_state("hud"); m.start_t = 0.0; m.racing = true; m.ui.visible = false
		m.ship.freeze = true; m.ship.collision_layer = 0; m.ship.collision_mask = 0; m.ship.visible = false
		for b in m.bots: (b["rb"] as RigidBody3D).freeze = true; (b["rb"] as RigidBody3D).visible = false
		DirAccess.make_dir_recursive_absolute("/private/tmp/cuts")
		for k in m.branches.size():
			if m.tour_c > 0 and k + 1 != m.tour_c: continue
			var fr_list: Array = [0.1, 0.3, 0.5, 0.7, 0.9] if m.branches[k]["type"] == "wind" else [0.15, 0.3, 0.4, 0.46, 0.62]       # у «уха» стенка ровно посередине
			for fr in fr_list:
				for dy in [[0.0, "низ"], [1.0, "середина"], [2.0, "верх"]]: m.cc_list.append({"k": k, "f": fr, "dy": dy[0], "n": dy[1]})
		m.cc_i = -1; m.cc_pf0 = pf; m.cc_on = false
	if pf < 25 or m.cc_list.is_empty(): return
	if m.cc_i >= 0 and pf - m.cc_pf0 > 260:
		var t: Dictionary = m.cc_list[m.cc_i]
		m.get_viewport().get_texture().get_image().save_png("/private/tmp/cuts/cut%d_f%02d_%s.png" % [int(t["k"]) + 1, int(float(t["f"]) * 100.0), String(t["n"]) if false else ["low", "mid", "high"][int(t["dy"])]])
		m.cc_i += 1; m.cc_pf0 = pf
	elif m.cc_i < 0: m.cc_i = 0; m.cc_pf0 = pf
	if m.cc_i >= m.cc_list.size(): m.get_tree().quit(); return
	if pf == m.cc_pf0:
		var t2: Dictionary = m.cc_list[m.cc_i]
		var br: Dictionary = m.branches[int(t2["k"])]; var pts: PackedVector2Array = br["pts"]
		var tot = 0.0
		for i in range(1, pts.size()): tot += pts[i].distance_to(pts[i - 1])
		var fr2 = m._cut_frame(pts, tot * float(t2["f"])); var pp: Vector2 = fr2[0]; var tg: Vector2 = fr2[1]
		var yfl = m.height(pp.x, pp.y)
		var yroof = m._roof_y(tot * float(t2["f"]), int(t2["k"])) if m.branches[int(t2["k"])]["type"] == "wind" else 1500.0
		var y: float = yfl + [150.0, (yroof - yfl) * 0.5 if yroof - yfl > 400.0 else 600.0, maxf(yroof - 130.0, yfl + 300.0)][int(t2["dy"])]
		m.ship.global_position = Vector3(pp.x, y, pp.y)
		m.cc_tf = Transform3D(Basis.looking_at(Vector3(tg.x, -0.05, tg.y), Vector3.UP), Vector3(pp.x, y, pp.y))
		m.cc_on = true

# --- кадр из тупика: -- uishot=spurcam spur=K f=0..1 y=высота над дном back=м назад по оси (камера смотрит вдоль тупика к чаше); out=путь ---
func _spurcam_step(pf: int) -> void:
	if pf == 20:
		m.ui._show_state("hud"); m.start_t = 0.0; m.racing = true; m.ui.visible = false
		m.ship.freeze = true; m.ship.collision_layer = 0; m.ship.collision_mask = 0; m.ship.visible = false
		for b in m.bots: (b["rb"] as RigidBody3D).freeze = true; (b["rb"] as RigidBody3D).visible = false
		var k = 0; var f = 0.8; var yy = 900.0; var back = 1500.0; var pitch = -0.05
		for a in OS.get_cmdline_user_args():
			if a.begins_with("spur="): k = int(a.substr(5))
			if a.begins_with("f="): f = float(a.substr(2))
			if a.begins_with("y="): yy = float(a.substr(2))
			if a.begins_with("back="): back = float(a.substr(5))
			if a.begins_with("pitch="): pitch = float(a.substr(6))
		var sp: Dictionary = m.spurs[k]; var spp: PackedVector2Array = sp["pts"]; var spc: PackedFloat32Array = sp["cum"]
		var dk = clampf(float(sp["len"]) * f, 0.0, float(sp["len"]) - 1.0)
		var kk = clampi(int(dk / 500.0), 0, spp.size() - 2)
		var pp = spp[kk].lerp(spp[kk + 1], clampf((dk - spc[kk]) / 500.0, 0.0, 1.0)); var tg = (spp[kk + 1] - spp[kk]).normalized()
		pp -= tg * back
		var y = m.height(pp.x, pp.y) + yy
		m.ship.global_position = Vector3(pp.x, y, pp.y)
		m.cc_tf = Transform3D(Basis.looking_at(Vector3(tg.x, pitch, tg.y), Vector3.UP), Vector3(pp.x, y, pp.y)); m.cc_on = true
	if pf == 240:
		var outp = "/private/tmp/spurcam.png"
		for a in OS.get_cmdline_user_args(): if a.begins_with("out="): outp = a.substr(4)
		m.get_viewport().get_texture().get_image().save_png(outp); m.get_tree().quit()

# --- карта рельефа сверху (тестовая): -- uishot=tmap cut=K [half=м] [res=N] [out=путь]; центр — середина срезки K (1..3) ---
func _tmap_dump() -> void:
	var ua = OS.get_cmdline_user_args(); var k = 1; var half = 14000.0; var rs = 900; var outp = "/private/tmp/tmap.png"; var cxz = Vector2.INF
	for a in ua:
		if a.begins_with("cut="): k = int(a.substr(4))
		if a.begins_with("half="): half = float(a.substr(5))
		if a.begins_with("res="): rs = int(a.substr(4))
		if a.begins_with("out="): outp = a.substr(4)
		if a.begins_with("cx="): cxz.x = float(a.substr(3))
		if a.begins_with("cz="): cxz.y = float(a.substr(3))
	var c = cxz
	if c == Vector2.INF:
		if k <= 0: c = m._track_at(m.trk_len * 0.5)[0]
		else:
			var bp: PackedVector2Array = m.branches[k - 1]["pts"]; c = bp[bp.size() / 2]
	var img = Image.create(rs, rs, false, Image.FORMAT_RGB8)
	var hm = PackedFloat32Array(); hm.resize(rs * rs)
	var st = half * 2.0 / float(rs)
	for j in rs:
		for i in rs: hm[j * rs + i] = m.height(c.x - half + i * st, c.y - half + j * st)
	for j in rs:
		for i in rs:
			var h = hm[j * rs + i]
			var hx = hm[j * rs + mini(i + 1, rs - 1)] - hm[j * rs + maxi(i - 1, 0)]
			var hz = hm[mini(j + 1, rs - 1) * rs + i] - hm[maxi(j - 1, 0) * rs + i]
			var sh = clampf(0.62 + (-hx * 0.7 - hz * 0.7) / (2.0 * st) * 0.5, 0.15, 1.0)
			var t = clampf(h / m.PLATEAU_Y, 0.0, 1.0)
			var col = Color(0.25, 0.3, 0.45).lerp(Color(0.95, 0.7, 0.4), t) * sh
			img.set_pixel(i, j, Color(col.r, col.g, col.b))
	for bi in m.branches.size():
		var bp2: PackedVector2Array = m.branches[bi]["pts"]
		for p in bp2:
			var px = int((p.x - c.x + half) / st); var py = int((p.y - c.y + half) / st)
			if px >= 0 and px < rs and py >= 0 and py < rs: img.set_pixel(px, py, Color(1, 0, 0))
	for sp in m.spurs:
		for p in (sp["pts"] as PackedVector2Array):
			var px3 = int((p.x - c.x + half) / st); var py3 = int((p.y - c.y + half) / st)
			if px3 >= 1 and px3 < rs - 1 and py3 >= 1 and py3 < rs - 1:
				for ox in range(-1, 2): img.set_pixel(px3 + ox, py3, Color(1, 1, 0))
	for p in m.trk_pts:
		var px2 = int((p.x - c.x + half) / st); var py2 = int((p.y - c.y + half) / st)
		if px2 >= 0 and px2 < rs and py2 >= 0 and py2 < rs: img.set_pixel(px2, py2, Color(0, 1, 0))
	img.save_png(outp)

# --- ширина срезок: -- uishot=cutwidth. Расстояние между стенами на высоте дна + ofs, по центру пути, каждые 60 м ---
func _wallw(p: Vector2, n: Vector2, side: float, y: float) -> float:
	for d in range(2, 3000, 4):
		var q = p + n * side * float(d)
		if m.height(q.x, q.y) >= y: return float(d)
	return 3000.0

func _cutwidth() -> void:
	var offs = [50.0, 100.0, 200.0, 400.0, 800.0, 1500.0]
	var groups: Array = []
	for k in m.branches.size(): groups.append([("срезка %d (%s)" % [k + 1, m.branches[k]["type"]]), (m.branches[k]["pts"] as PackedVector2Array), -1])
	groups.append(["главная трасса (s 30-300 км)", PackedVector2Array(), 0])
	for g in groups:
		var res = {}
		for o in offs: res[o] = []
		var pts: PackedVector2Array = g[1]
		var samples: Array = []
		if int(g[2]) == 0:
			var sv = 30000.0
			while sv < 300000.0:
				var at = m._track_at(sv); samples.append([at[0], at[1]]); sv += 600.0
		else:
			var tot = 0.0
			for i in range(1, pts.size()): tot += pts[i].distance_to(pts[i - 1])
			var dist = 600.0
			while dist < tot - 600.0:
				var fr = m._cut_frame(pts, dist); samples.append([fr[0], fr[1]]); dist += 60.0
		for sm in samples:
			var p: Vector2 = sm[0]; var tg: Vector2 = sm[1]; var nn = Vector2(-tg.y, tg.x)
			var fl = m.height(p.x, p.y)
			for o in offs: res[o].append(_wallw(p, nn, -1.0, fl + o) + _wallw(p, nn, 1.0, fl + o))
		var line = "WIDTH %s:" % g[0]
		for o in offs:
			var a: Array = res[o]; a.sort()
			line += "  +%dм: мин %d / p10 %d / медиана %d" % [int(o), int(a[0]), int(a[int(a.size() * 0.1)]), int(a[a.size() / 2])]
		print(line)

# --- корабль в самых узких и типичных местах срезок: -- uishot=cutship (кадры в /private/tmp/cuts2/) ---
func _cutship_step(pf: int) -> void:
	if pf == 20:
		m.ui._show_state("hud"); m.start_t = 0.0; m.racing = true; m.ui.visible = false
		m.ship.freeze = true; m.ship.collision_layer = 0; m.ship.collision_mask = 0; m.ship.visible = true
		for b in m.bots: (b["rb"] as RigidBody3D).freeze = true; (b["rb"] as RigidBody3D).visible = false
		DirAccess.make_dir_recursive_absolute("/private/tmp/cuts2")
		for k in m.branches.size():
			var pts: PackedVector2Array = m.branches[k]["pts"]
			var tot = 0.0
			for i in range(1, pts.size()): tot += pts[i].distance_to(pts[i - 1])
			var ws: Array = []
			var dist = 600.0
			while dist < tot - 600.0:
				var fr = m._cut_frame(pts, dist); var p: Vector2 = fr[0]; var nn: Vector2 = fr[2]
				var fl = m.height(p.x, p.y)
				ws.append([_wallw(p, nn, -1.0, fl + 200.0) + _wallw(p, nn, 1.0, fl + 200.0), dist]); dist += 60.0
			ws.sort_custom(func(a, b): return a[0] < b[0])
			m.cc_list.append({"k": k, "d": ws[0][1], "w": ws[0][0], "n": "narrowest"})
			m.cc_list.append({"k": k, "d": ws[ws.size() / 2][1], "w": ws[ws.size() / 2][0], "n": "typical"})
		m.cc_i = -1; m.cc_pf0 = pf; m.cc_on = false
	if pf < 25 or m.cc_list.is_empty(): return
	if m.cc_i >= 0 and pf - m.cc_pf0 > 260:
		var t: Dictionary = m.cc_list[m.cc_i]
		m.get_viewport().get_texture().get_image().save_png("/private/tmp/cuts2/cut%d_%s_w%d.png" % [int(t["k"]) + 1, String(t["n"]), int(t["w"])])
		m.cc_i += 1; m.cc_pf0 = pf
	elif m.cc_i < 0: m.cc_i = 0; m.cc_pf0 = pf
	if m.cc_i >= m.cc_list.size(): m.get_tree().quit(); return
	if pf == m.cc_pf0:
		var t2: Dictionary = m.cc_list[m.cc_i]
		var pts2: PackedVector2Array = m.branches[int(t2["k"])]["pts"]
		var fr2 = m._cut_frame(pts2, float(t2["d"])); var pp: Vector2 = fr2[0]; var tg: Vector2 = fr2[1]
		var y = m.height(pp.x, pp.y) + 200.0
		var fwd = Vector3(tg.x, 0.0, tg.y)
		m.ship.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), Vector3(pp.x, y, pp.y))
		m.ship.linear_velocity = Vector3.ZERO; m.ship.angular_velocity = Vector3.ZERO
		m.cc_tf = Transform3D(Basis.IDENTITY, Vector3(pp.x, y + 60.0, pp.y) - fwd * 230.0).looking_at(Vector3(pp.x, y, pp.y) + fwd * 60.0, Vector3.UP)
		m.cc_on = true

# --- снимки стартовой сетки: -- uishot=gridcam (кадры в /private/tmp/grid/): сзади, спереди, сверху-сбоку ---
func _gridcam_step(pf: int) -> void:
	if pf == 20:
		m.ui._show_state("hud"); m.ui.visible = false; m.start_t = 99.0; m.racing = false
		DirAccess.make_dir_recursive_absolute("/private/tmp/grid")
	var views = [["back", Vector3(0, 30, 850), Vector3(0, 0, 0)], ["front", Vector3(0, 30, -850), Vector3(0, 0, 0)], ["side", Vector3(1500, 120, 500), Vector3(0, 0, 0)], ["high", Vector3(0, 520, 900), Vector3(0, 0, 0)]]
	var k = (pf - 40) / 90
	if pf >= 40 and k < views.size():
		var v: Array = views[k]
		var c = Vector3(0.0, m.START_ALT + m.GRID_DY * 0.5, 0.0)
		m.cc_fov = 80.0; m.cc_tf = Transform3D(Basis.IDENTITY, c + (v[1] as Vector3)).looking_at(c, Vector3.UP); m.cc_on = true
		if (pf - 40) % 90 == 80:
			m.get_viewport().get_texture().get_image().save_png("/private/tmp/grid/grid_%s.png" % v[0])
	elif k >= views.size(): m.get_tree().quit()

# --- портреты кораблей: -- uishot=liverycam [nofog] (кадры /private/tmp/liv/): у каждого бота справа-спереди и слева-сзади; затем наш корабль ---
func _shippic_step(pf: int) -> void:                                       # картинка корабля для меню: два прохода на чёрном и белом фоне, альфа считается из разности (tools: menu_v2/mk_shippic.py)
	if pf == 20:
		m.ui._show_state("hud"); m.ui.visible = false; m.start_t = 99.0; m.racing = false
		for b in m.bots: (b["rb"] as RigidBody3D).freeze = true; (b["rb"] as RigidBody3D).visible = false
		m.ship.freeze = true; m.ship.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 3000, 0))
		m.cam.far = 700.0; m.world_env.glow_enabled = false
		m.world_env.background_mode = Environment.BG_COLOR; m.world_env.background_color = Color.BLACK
		m.world_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; m.world_env.ambient_light_color = Color(0.62, 0.66, 0.78); m.world_env.ambient_light_energy = 1.0
		m.world_env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED; m.world_env.fog_enabled = false
		m.cc_fov = 30.0; m.cc_on = true
		m.cc_tf = Transform3D(Basis.IDENTITY, Vector3(0, 3000, 0) + Vector3(86, 31, -94)).looking_at(Vector3(0, 3000, 0) + Vector3(0, -3, 0), Vector3.UP)
	if pf == 40:
		m.get_viewport().get_texture().get_image().save_png("/private/tmp/shippic_black.png"); m.world_env.background_color = Color.WHITE
	if pf == 52:
		m.get_viewport().get_texture().get_image().save_png("/private/tmp/shippic_white.png"); m.get_tree().quit()

func _liverycam_step(pf: int) -> void:
	if pf == 20:
		m.ui._show_state("hud"); m.ui.visible = false; m.start_t = 99.0; m.racing = false
		DirAccess.make_dir_recursive_absolute("/private/tmp/liv")
	var n = m.bots.size() + 1
	var k = (pf - 40) / 12
	if pf >= 40 and k < n * 3:
		var bi = k / 3; var side = k % 3
		var tgt: Vector3 = m.ship.global_position if bi == m.bots.size() else (m.bots[bi]["rb"] as RigidBody3D).global_position
		var nm = "ship" if bi == m.bots.size() else "bot%02d" % bi
		m.cc_fov = 42.0
		var off = Vector3(95, 22, -80) if side == 0 else (Vector3(-95, 25, 80) if side == 1 else Vector3(60, 85, 40))
		var aim = tgt + Vector3(0, 2, 0)
		if "cabcam" in OS.get_cmdline_user_args(): off = Vector3(46, 4, -10) if side == 0 else (Vector3(46, 22, -10) if side == 1 else Vector3(-46, 4, -10)); aim = tgt + Vector3(0, 2, -10)
		if "nosecam" in OS.get_cmdline_user_args(): off = Vector3(32, -6, -78) if side == 0 else (Vector3(-32, -8, -80) if side == 1 else Vector3(0, -18, -90)); aim = tgt + Vector3(0, -5, -43)
		m.cc_tf = Transform3D(Basis.IDENTITY, tgt + off).looking_at(aim, Vector3.UP); m.cc_on = true
		if (pf - 40) % 12 == 10:
			m.get_viewport().get_texture().get_image().save_png("/private/tmp/liv/%s_%s.png" % [nm, ["R", "L", "T"][side]])
	elif k >= n * 3: m.get_tree().quit()
