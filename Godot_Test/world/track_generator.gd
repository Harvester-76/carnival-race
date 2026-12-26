class_name TrackGenerator
extends RefCounted
## Сборка мира и трассы: срезки, тупики, чанки, пропы. Пишет/читает поля m.*

const C := preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _build_track() -> void:
	m._ero_init()                                                           # seed эрозии и ярусы: до ветки кэша, чтобы не зависеть от перезагрузки сцены
	var km = [Vector2(0, -0), Vector2(0, -3.44), Vector2(0, -6.88), Vector2(0.43, -10.32), Vector2(1.89, -13.33), Vector2(4.47, -15.31), Vector2(7.91, -16.17), Vector2(11.35, -16.17), Vector2(14.62, -17.37), Vector2(18.06, -19.44), Vector2(21.5, -20.3), Vector2(24.77, -18.23), Vector2(27.18, -14.79), Vector2(28.38, -10.75), Vector2(27.78, -7.31), Vector2(25.8, -4.47), Vector2(25.37, -1.29), Vector2(27.35, 2.15), Vector2(29.07, 6.02), Vector2(28.21, 9.89), Vector2(25.11, 12.21), Vector2(21.5, 12.21), Vector2(18.23, 10.32), Vector2(14.96, 10.84), Vector2(11.52, 13.59), Vector2(8.08, 16.34), Vector2(4.82, 15.65), Vector2(1.89, 11.7), Vector2(0.09, 6.02)]
	m.track_open = false
	var gen_cuts: Array = []
	if m.track_seed > 0:
		var use_tc: bool = bool(m.cfg.get("track_cache", true))                # настройка «Кэширование трассы»: быстрее перезагрузка ценой оперативной памяти
		if m.gen_len_km > 0.0:
			var ck = "tg_%d_%d" % [m.track_seed, roundi(m.gen_len_km * 10.0)]
			var gen: Dictionary
			if use_tc and Engine.has_meta(ck): gen = Engine.get_meta(ck)
			else:
				gen = preload("res://trackgen.gd").generate_open(m.track_seed, m.gen_len_km)
				if use_tc: Engine.set_meta(ck, gen)                                 # маршруты чистые по seed: при перезагрузке сцены не считаем их заново
			km = (gen["pts"] as Array).duplicate(); gen_cuts = (gen["cuts"] as Array).duplicate(); m.track_open = true
			var kl: Vector2 = km[km.size() - 1]; var kd: Vector2 = (kl - km[km.size() - 2]).normalized()
			for ti in C.FIN_TAIL_PTS: km.append(kl + kd * 3.44 * float(ti + 1))      # прямой хвост: последняя срезка заканчивается до финиша, и за ним остаётся участок торможения
		else:
			var ks = "tg_%d_closed" % m.track_seed
			if use_tc and Engine.has_meta(ks): km = (Engine.get_meta(ks) as Array).duplicate()
			else:
				km = preload("res://trackgen.gd").generate(m.track_seed)
				if use_tc: Engine.set_meta(ks, km)
	var n = km.size()
	var nseg = n - 1 if m.track_open else n
	var sub = 4 if m.track_open else 16
	for i in nseg:
		var p0: Vector2 = km[maxi(i - 1, 0) if m.track_open else (i - 1 + n) % n] * 1000.0; var p1: Vector2 = km[i] * 1000.0
		var p2: Vector2 = km[i + 1 if m.track_open else (i + 1) % n] * 1000.0; var p3: Vector2 = km[mini(i + 2, n - 1) if m.track_open else (i + 2) % n] * 1000.0
		for k in sub:
			var t = float(k) / float(sub)
			m.trk_pts.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t))
	if m.track_open: m.trk_pts.append(km[n - 1] * 1000.0)
	var cnt = m.trk_pts.size()
	m.trk_s.resize(cnt)
	var acc = 0.0
	for i in cnt:
		m.trk_s[i] = acc
		if m.track_open and i == cnt - 1: break
		acc += m.trk_pts[i].distance_to(m.trk_pts[(i + 1) % cnt])
	m.trk_len = acc
	var tb_key = "tk_%d_%s" % [m.track_seed, str(roundi(m.gen_len_km * 10.0)) if m.track_open else "closed"]
	if m.track_seed > 0 and bool(m.cfg.get("track_cache", true)) and Engine.has_meta(tb_key):    # весь детерминированный хвост сборки трассы (сетки сегментов — самая долгая часть) не считаем заново при перезагрузке сцены
		var tb: Dictionary = Engine.get_meta(tb_key)
		m.narrow_s = tb["narrow"]; m.wv = tb["wv"]; m.race_len = tb["race_len"]
		m.branches = tb["b"]; m.forks = tb["f"]; m.spurs = tb["s"]
		m.seg_a = tb["sa"]; m.seg_b = tb["sb"]; m.seg_sa = tb["ssa"]; m.seg_sb = tb["ssb"]; m.seg_path = tb["spath"]
		m.seg_grid = tb["sg"]; m.spur_grid = tb["sug"]; m.seg_grid_paths = tb["sgp"]; m.track_tiles = tb["tt"]
	else:
		if m.track_seed > 0:
			var nr = RandomNumberGenerator.new(); nr.seed = m.track_seed * 31 + 5
			m.narrow_s = []
			var n_narrow = clampi(int(m.trk_len / 40000.0), 3, 24)
			for tries in 400:
				var cs = nr.randf_range(30000.0, m.trk_len - 10000.0); var okn = true
				for o in m.narrow_s: if absf(float(o) - cs) < 15000.0: okn = false
				if okn and m.narrow_s.size() < n_narrow: m.narrow_s.append(cs)
			m.wv = [nr.randf_range(0.15, 0.4), nr.randf_range(0.00006, 0.00018), nr.randf_range(0.0, TAU), nr.randf_range(0.08, 0.25), nr.randf_range(0.0003, 0.0009), nr.randf_range(0.0, TAU)]   # ширина каньона плавает по участкам
		m.race_len = m.trk_len - (24000.0 if m.track_open else 6000.0)                 # у открытой трассы финиш за 24 км до конца: там прямая для торможения
		if m.track_open: _make_cuts(gen_cuts, sub); _make_spurs()
		else: _make_branches(m.track_seed if m.track_seed > 0 else 7)
		for i in (cnt - 1 if m.track_open else cnt):
			m.seg_a.append(m.trk_pts[i]); m.seg_b.append(m.trk_pts[(i + 1) % cnt]); m.seg_sa.append(m.trk_s[i]); m.seg_sb.append(m.trk_s[i + 1] if i + 1 < cnt else m.trk_len); m.seg_path.append(0)
		for bi in m.branches.size():
			var br: Dictionary = m.branches[bi]; var bp: PackedVector2Array = br["pts"]; var bs: PackedFloat32Array = br["s"]
			for j in range(bp.size() - 1):
				m.seg_a.append(bp[j]); m.seg_b.append(bp[j + 1]); m.seg_sa.append(bs[j]); m.seg_sb.append(bs[j + 1]); m.seg_path.append(bi + 1)
		var n_main_segs = m.seg_a.size()
		for si in m.spurs.size():
			var sp: Dictionary = m.spurs[si]; var spp: PackedVector2Array = sp["pts"]; var spc: PackedFloat32Array = sp["cum"]
			for j in range(spp.size() - 1):
				m.seg_a.append(spp[j]); m.seg_b.append(spp[j + 1]); m.seg_sa.append(spc[j]); m.seg_sb.append(spc[j + 1]); m.seg_path.append(C.SPUR_BASE + si)
		for i in m.seg_a.size():
			var a = m.seg_a[i]; var b = m.seg_b[i]
			var lo = Vector2(minf(a.x, b.x), minf(a.y, b.y)) - Vector2(m.INFL, m.INFL); var hi = Vector2(maxf(a.x, b.x), maxf(a.y, b.y)) + Vector2(m.INFL, m.INFL)
			for cx in range(int(floor(lo.x / m.GCELL)), int(floor(hi.x / m.GCELL)) + 1):
				for cz in range(int(floor(lo.y / m.GCELL)), int(floor(hi.y / m.GCELL)) + 1):
					var key = Vector2i(cx, cz)
					var gr: Dictionary = m.seg_grid if i < n_main_segs else m.spur_grid
					var lst: PackedInt32Array = gr.get(key, PackedInt32Array())
					lst.append(i); gr[key] = lst
					if i < n_main_segs:
						var path_ids: PackedInt32Array = m.seg_grid_paths.get(key, PackedInt32Array())
						if not path_ids.has(m.seg_path[i]): path_ids.append(m.seg_path[i])
						m.seg_grid_paths[key] = path_ids
			var tx0 = int(floor((a.x - m.INFL - 3500.0) / C.TILE)); var tx1 = int(floor((a.x + m.INFL + 3500.0) / C.TILE))
			var tz0 = int(floor((a.y - m.INFL - 3500.0) / C.TILE)); var tz1 = int(floor((a.y + m.INFL + 3500.0) / C.TILE))
			if i % 4 == 0:
				for tx in range(tx0, tx1 + 1):
					for tz in range(tz0, tz1 + 1): m.track_tiles[Vector2i(tx, tz)] = true
		if m.track_seed > 0 and bool(m.cfg.get("track_cache", true)):
			Engine.set_meta(tb_key, {"narrow": m.narrow_s, "wv": m.wv, "race_len": m.race_len, "b": m.branches, "f": m.forks, "s": m.spurs, "sa": m.seg_a, "sb": m.seg_b, "ssa": m.seg_sa, "ssb": m.seg_sb, "spath": m.seg_path, "sg": m.seg_grid, "sug": m.spur_grid, "sgp": m.seg_grid_paths, "tt": m.track_tiles})

func _make_cuts(cuts: Array, sub: int) -> void:
	m.branches.clear(); m.forks.clear()
	for ct in cuts:
		var kp: Array = ct["pts"]
		var n = kp.size()
		var pts = PackedVector2Array()
		for i in n - 1:
			var p0: Vector2 = kp[maxi(i - 1, 0)] * 1000.0; var p1: Vector2 = kp[i] * 1000.0; var p2: Vector2 = kp[i + 1] * 1000.0; var p3: Vector2 = kp[mini(i + 2, n - 1)] * 1000.0
			for k in sub:
				var t = float(k) / float(sub)
				pts.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t))
		pts.append(kp[n - 1] * 1000.0)
		var s_in: float = m.trk_s[int(ct["a"]) * sub]; var s_out: float = m.trk_s[int(ct["b"]) * sub]
		var cum = PackedFloat32Array(); cum.resize(pts.size()); var acc = 0.0
		for i in pts.size():
			cum[i] = acc
			if i + 1 < pts.size(): acc += pts[i].distance_to(pts[i + 1])
		var ss = PackedFloat32Array(); ss.resize(pts.size())
		for i in pts.size(): ss[i] = s_in + (s_out - s_in) * cum[i] / maxf(acc, 1.0)
		var ctype: String = ct.get("type", "wind")
		var br = {"pts": pts, "s": ss, "in": s_in, "out": s_out, "w": 0.4, "ph": float(m.branches.size()) * 1.7 + 0.4, "type": ctype, "ceil": 99999.0, "needle_s": -1.0, "needle_y": 700.0, "sc": acc / maxf(s_out - s_in, 1.0)}
		if ctype == "needle":
			var cum2 = 0.0; var half = acc * 0.5
			for i in range(1, pts.size()):
				cum2 += pts[i].distance_to(pts[i - 1])
				if cum2 >= half: br["needle_s"] = ss[i]; break
		m.branches.append(br)
		m.forks.append({"in": s_in, "out": s_out, "ids": [m.branches.size()], "gain": 1.0 - acc / maxf(s_out - s_in, 1.0), "type": ctype})

func _make_spurs() -> void:
	m.spurs.clear()
	if not m.track_open or m.branches.is_empty() or C.SPURS_PER_CUT <= 0: return
	var rng = RandomNumberGenerator.new(); rng.seed = maxi(m.track_seed, 1) * 131 + 17
	var mainp = PackedVector2Array(m.trk_pts)
	for bi in m.branches.size():
		var br: Dictionary = m.branches[bi]; var bp: PackedVector2Array = br["pts"]; var bs: PackedFloat32Array = br["s"]
		var made = 0
		for attempt in 260:
			if made >= C.SPURS_PER_CUT: break
			var i = rng.randi_range(int(bp.size() * 0.12), int(bp.size() * 0.88))
			var P = bp[i]; var T = (bp[mini(i + 3, bp.size() - 1)] - bp[maxi(i - 3, 0)]).normalized()
			var side = 1.0 if rng.randf() < 0.5 else -1.0
			var hd = T.rotated(side * deg_to_rad(rng.randf_range(38.0, 68.0)))
			var want_len = rng.randf_range(11000.0, 19000.0)
			var pts = PackedVector2Array([P]); var cum = PackedFloat32Array([0.0])
			var cur = P; var dd = 0.0
			while dd < want_len:
				if dd > 2200.0:
					hd = hd.rotated(rng.randf_range(-0.2, 0.2) + (rng.randf_range(-0.7, 0.7) if rng.randf() < 0.14 else 0.0))   # изломы
				cur += hd * 500.0; dd += 500.0; pts.append(cur); cum.append(dd)
			var ok = true
			for k in range(1, pts.size()):
				var pk = pts[k]; var dk = cum[k]
				if m._min_dist_to(pk, mainp, 2) < (C.SPUR_MAIN_GAP if dk > 2500.0 else 6500.0): ok = false; break
				for oj in m.branches.size():
					var op: PackedVector2Array = (m.branches[oj] as Dictionary)["pts"]
					var gap = C.SPUR_CUT_GAP
					if oj == bi: gap = minf(0.5 * maxf(dk - 1000.0, 0.0), 3000.0) if dk < want_len * 0.45 else 5000.0     # от своей срезки уходим постепенно, чаша — подальше
					if gap > 0.0 and m._min_dist_to(pk, op, 2) < gap: ok = false; break
				if not ok: break
				for os in m.spurs:
					if m._min_dist_to(pk, (os as Dictionary)["pts"], 1) < C.SPUR_CUT_GAP: ok = false; break
				if not ok: break
				for j in range(0, k):                                             # не сворачивать к самому себе
					if dk - cum[j] > 3500.0 and pk.distance_to(pts[j]) < 0.5 * (dk - cum[j]): ok = false; break
				if not ok: break
			if not ok: continue
			m.spurs.append({"pts": pts, "cum": cum, "sj": bs[i], "parent": bi + 1, "ssc": maxf(float(br["sc"]), 0.3), "w": 0.4, "ph": rng.randf_range(0.0, TAU), "len": dd})
			made += 1

func _spur_pillars(x: float, z: float, h: float, dd: float, d: float, sl: float) -> float:
	var cf = smoothstep(sl * 0.30, sl * 0.62, d)
	if cf <= 0.0 or dd >= C.PILLAR_ZONE_DD: return h
	var zf = 1.0 - smoothstep(C.PILLAR_ZONE_DD * 0.62, C.PILLAR_ZONE_DD, dd)
	var cs = C.PILLAR_CELL
	var ix0 = int(floor(x / cs)); var iz0 = int(floor(z / cs))
	var best = 0.0
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var ci = ix0 + dx; var cj = iz0 + dz
			if m._hash2(ci, cj, 11) > C.PILLAR_DENS * cf: continue
			var cx = (float(ci) + 0.15 + 0.7 * m._hash2(ci, cj, 23)) * cs; var cz = (float(cj) + 0.15 + 0.7 * m._hash2(ci, cj, 29)) * cs
			var rad = lerpf(55.0, 150.0, m._hash2(ci, cj, 37))
			var dist = Vector2(x - cx, z - cz).length()
			if dist >= rad: continue
			var prof = 1.0 - smoothstep(rad * 0.72, rad, dist)
			var top = lerpf(800.0, 4400.0, pow(m._hash2(ci, cj, 51), 0.8)) * (1.0 + 0.05 * sin(x * 0.11 + z * 0.09))
			best = maxf(best, prof * top)
	return maxf(h, best * zf - 8.0)

func _make_branches(sd: int) -> void:
	var rng = RandomNumberGenerator.new(); rng.seed = sd * 97 + 11
	var mm = m.trk_pts.size()
	m.branches.clear(); m.forks.clear()
	var s_end = m.race_len - 14000.0
	var cur = 30000.0
	var guard = 0
	while guard < 200:
		guard += 1
		var s_in = cur + rng.randf_range(4000.0, 34000.0)
		var span = rng.randf_range(6500.0, 15000.0)
		var s_out = s_in + span
		if s_out > s_end: break
		var want = 2 if rng.randf() < 0.38 else 1
		var sides = [1.0, -1.0] if rng.randf() < 0.5 else [-1.0, 1.0]
		var got: Array = []
		for side in sides:
			if got.size() >= want: break
			var amp = rng.randf_range(2800.0, 4200.0)
			for attempt in 3:
				var pts = PackedVector2Array(); var ss = PackedFloat32Array()
				for i in mm:
					if m.trk_s[i] < s_in or m.trk_s[i] > s_out: continue
					var u = (m.trk_s[i] - s_in) / (s_out - s_in)
					var tg = (m.trk_pts[mini(i + 1, mm - 1)] - m.trk_pts[maxi(i - 1, 0)]).normalized()
					pts.append(m.trk_pts[i] + Vector2(-tg.y, tg.x) * float(side) * amp * pow(sin(PI * u), 0.9)); ss.append(m.trk_s[i])
				if pts.size() < 10: break
				var ok = true
				for k in range(1, pts.size() - 1):                                     # без крутых изломов
					var d0 = (pts[k] - pts[k - 1]).normalized(); var d1 = (pts[k + 1] - pts[k]).normalized()
					if acos(clampf(d0.dot(d1), -1.0, 1.0)) > 0.6: ok = false; break
				if ok:                                                                   # рукав не должен подходить к другим частям трассы
					for k in range(0, pts.size(), 2):
						for i in range(0, mm, 2):
							if (m.trk_s[i] < s_in - 5000.0 or m.trk_s[i] > s_out + 5000.0) and pts[k].distance_to(m.trk_pts[i]) < 3500.0: ok = false; break
						if not ok: break
				if ok: got.append({"pts": pts, "s": ss, "in": ss[0], "out": ss[ss.size() - 1]}); break
				amp *= 0.8
		if got.size() > 0:
			var ids: Array = []
			for g in got: m.branches.append(g); ids.append(m.branches.size())
			m.forks.append({"in": float(got[0]["in"]), "out": float(got[0]["out"]), "ids": ids})
			cur = s_out + 4000.0
		else: cur = s_in + 3000.0

func _wk(sv: float) -> float:                                              # множитель ширины каньона на участке (1 = базовая); у ручной трассы всегда 1
	if m.wv.is_empty(): return 1.0
	var k = clampf(1.0 + float(m.wv[0]) * sin(sv * float(m.wv[1]) + float(m.wv[2])) + float(m.wv[3]) * sin(sv * float(m.wv[4]) + float(m.wv[5])), 0.55, 1.5)
	return maxf(k, 1.0) if sv < 25000.0 else k

func _profile(dd: float, ex: float, rim_n: float, m_per_dd: float) -> float:  # профиль склонов без русла и мелкого шума, в единицах hs (700 = плато)
	return 140.0 * smoothstep(60.0, 300.0, dd) + 160.0 * m._tier(dd, 0, ex) + 170.0 * m._tier(dd, 1, ex) + 230.0 * m._tier_top(dd, ex, rim_n, m_per_dd)

func _build_world() -> void:
	var env = Environment.new()
	var sky_controller = m.KARNAVAL_SKY_CONTROLLER.new()
	m.sky_ctl = sky_controller
	sky_controller.name = "KarnavalSkyController"
	m.add_child(sky_controller)
	env.background_mode = Environment.BG_SKY; env.sky = sky_controller.create_sky()
	m.sky_ctl.set_simple(not bool(m.cfg.get("gfx_sky_clouds", true)))                              # «Графика»: выкл = простое небо
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY; env.ambient_light_energy = 0.9
	m.KARNAVAL_SKY_CONTROLLER.apply_fog_profile(env)
	env.glow_enabled = true; env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	if "nofog" in OS.get_cmdline_user_args(): env.fog_enabled = false
	var we = WorldEnvironment.new(); we.environment = env; m.add_child(we); m.world_env = env
	var sun = DirectionalLight3D.new(); sun.rotation_degrees = Vector3(-40, 35, 0); sun.light_color = Color(1.0, 0.9, 0.75)
	sun.light_energy = 1.3; sun.shadow_enabled = bool(m.cfg.get("gfx_shadows", true)); sun.directional_shadow_max_distance = 600.0; m.add_child(sun)
	sky_controller.bind_sun_light(sun)
	m.sun_light = sun
	m.terr_mat = m.TERRAIN_MATERIAL_FACTORY.create_material(m.TERRAIN_LAYER_STACK)
	m.terr_mat.set_shader_parameter("sun_direction_world", sun.global_basis.z.normalized())     # тени от карнизов пластов в шейдере считают от направления солнца
	m.terr_mat.set_shader_parameter("flat_colors", 0.0 if bool(m.cfg.get("gfx_terrain_textures", true)) else 1.0)   # «Графика»: выкл = однотонный рельеф
	m.terr_mat.set_shader_parameter("terrain_lite", 1.0 if bool(m.cfg.get("gfx_terrain_lite", false)) else 0.0)    # «Графика»: облегчённый шейдер рельефа

func _build_far_field(region: Rect2) -> void:                             # за границей области трассы — четыре плоскости до бесконечности (статичные, без отверстий, вровень с плато)
	# Только Static: его рельеф не зависит от корабля. Область плоскости никогда не пересекают: внутри неё выпеченные чанки плюс ровные
	# клетки плато (StaticTrackRuntime). Рельеф дальше m.INFL от трассы, срезок и тупиков — ровное плато на m.PLATEAU_Y, а запас области
	# (ROUTE_PAD) больше m.INFL, поэтому на границе области стык незаметен. Текстура в мировых координатах (трипланарный шейдер).
	# В Generated плоскости не нужны: между краем плиток вокруг корабля и границей области остался бы просвет неба.
	m.plateau_plane = MeshInstance3D.new()
	var far_mesh = SurfaceTool.new(); far_mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var far = C.FAR_EXTENT
	var x0 = region.position.x; var x1 = region.end.x; var z0 = region.position.y; var z1 = region.end.y
	var quads = [
		[Vector2(x1, z0 - far), Vector2(x1 + far, z1 + far)],              # 1: восток
		[Vector2(x0 - far, z0 - far), Vector2(x0, z1 + far)],              # 2: запад
		[Vector2(x0, z0 - far), Vector2(x1, z0)],                          # 3: север
		[Vector2(x0, z1), Vector2(x1, z1 + far)]                           # 4: юг
	]
	for quad in quads:
		var qa: Vector2 = quad[0]; var qb: Vector2 = quad[1]
		var a = Vector3(qa.x, 0.0, qa.y); var b = Vector3(qb.x, 0.0, qa.y); var c = Vector3(qb.x, 0.0, qb.y); var d = Vector3(qa.x, 0.0, qb.y)
		for v in [a, c, b, a, d, c]:                                       # лицевой стороной вверх — как у выпеченных чанков
			far_mesh.set_normal(Vector3.UP); far_mesh.add_vertex(v)        # нормаль вверх — освещение как у плато
		var body = StaticBody3D.new(); body.name = "FarFieldCollision"; body.collision_layer = 1; body.collision_mask = 0
		var shape = BoxShape3D.new(); shape.size = Vector3(qb.x - qa.x, C.FAR_THICK, qb.y - qa.y)
		var collision = CollisionShape3D.new(); collision.shape = shape
		collision.position = Vector3((qa.x + qb.x) * 0.5, m.PLATEAU_Y - C.FAR_THICK * 0.5, (qa.y + qb.y) * 0.5)
		body.add_child(collision); m.add_child(body)
	m.plateau_plane.mesh = far_mesh.commit(); m.plateau_plane.material_override = m.terr_mat
	m.plateau_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.plateau_plane.position = Vector3(0.0, m.PLATEAU_Y, 0.0)
	m.add_child(m.plateau_plane)

func _gen_tile(key: Vector3i) -> void:
	# считается в потоке: вершины/нормали/индексы плитки рельефа 1000x1000 м (lod 0: шаг ~31 м, lod 1: ~62 м, lod 2: ~125 м)
	var n = 32 if key.z == 0 else (16 if key.z == 1 else 8)
	var step = C.TILE / n
	var w = n + 3
	var hgt = PackedFloat32Array(); hgt.resize(w * w)
	var x0 = key.x * C.TILE; var z0 = key.y * C.TILE
	for j in w:
		for i in w: hgt[j * w + i] = m.height(x0 + (i - 1) * step, z0 + (j - 1) * step)
	if key.z == 0:
		# Совмещаем середины границ LOD0 с рёбрами LOD1, чтобы коллизионные
		# сетки разного уровня детализации имели общую линию стыка.
		for i in range(1, n, 2):
			for edge_j in [0, n]:
				var row: int = (edge_j + 1) * w
				hgt[row + i + 1] = (hgt[row + i] + hgt[row + i + 2]) * 0.5
			for edge_i in [0, n]:
				var col: int = edge_i + 1
				hgt[(i + 1) * w + col] = (hgt[i * w + col] + hgt[(i + 2) * w + col]) * 0.5
	var verts = PackedVector3Array(); verts.resize((n + 1) * (n + 1))
	var norms = PackedVector3Array(); norms.resize((n + 1) * (n + 1))
	if key.z >= 1:
		# Грубые уровни: нормали по сглаженным уклонам (окно 3x3). На отвесных стенах разность соседних
		# колонок скачет от точки к точке и стена уходит «в рубчик»; сглаживание убирает полосы, не трогая геометрию.
		var sx = PackedFloat32Array(); sx.resize(w * w)
		var sz = PackedFloat32Array(); sz.resize(w * w)
		var inv = 1.0 / (2.0 * step)
		for j in range(1, w - 1):
			for i in range(1, w - 1):
				var g = j * w + i
				sx[g] = (hgt[g + 1] - hgt[g - 1]) * inv
				sz[g] = (hgt[g + w] - hgt[g - w]) * inv
		for j in n + 1:
			for i in n + 1:
				var gi = (j + 1) * w + (i + 1)
				var ax = (sx[gi - 1] + sx[gi + 1] + sx[gi - w] + sx[gi + w]) * 2.0 + sx[gi] * 4.0 + sx[gi - w - 1] + sx[gi - w + 1] + sx[gi + w - 1] + sx[gi + w + 1]
				var az = (sz[gi - 1] + sz[gi + 1] + sz[gi - w] + sz[gi + w]) * 2.0 + sz[gi] * 4.0 + sz[gi - w - 1] + sz[gi - w + 1] + sz[gi + w - 1] + sz[gi + w + 1]
				verts[j * (n + 1) + i] = Vector3(x0 + i * step, hgt[gi], z0 + j * step)
				norms[j * (n + 1) + i] = Vector3(-ax, 16.0, -az).normalized()
	else:
		for j in n + 1:
			for i in n + 1:
				var gi = (j + 1) * w + (i + 1)
				var dhx = (hgt[gi + 1] - hgt[gi - 1]) / (2.0 * step)
				var dhz = (hgt[gi + w] - hgt[gi - w]) / (2.0 * step)
				verts[j * (n + 1) + i] = Vector3(x0 + i * step, hgt[gi], z0 + j * step)
				norms[j * (n + 1) + i] = Vector3(-dhx, 1.0, -dhz).normalized()
	var idx = PackedInt32Array(); idx.resize(n * n * 6)
	var k = 0
	for j in n:
		for i in n:
			var a = j * (n + 1) + i; var b = a + 1; var c = a + (n + 1); var d = c + 1
			idx[k] = a; idx[k + 1] = b; idx[k + 2] = c; idx[k + 3] = b; idx[k + 4] = d; idx[k + 5] = c; k += 6
	m.chunk_mutex.lock(); m.chunk_data[key] = [verts, norms, idx]; m.chunk_mutex.unlock()

func _build_buckets() -> void:
	for k in m.track_tiles.keys():
		var bk = Vector2i(k.x >> 3, k.y >> 3)
		if not m.tile_buckets.has(bk): m.tile_buckets[bk] = []
		(m.tile_buckets[bk] as Array).append(k)

func _build_list(ready: Array, max_build: int, budget_us: int, t_us: int) -> void:
	var built = 0
	for key in ready:
		if built >= max_build: break
		if budget_us > 0 and built > 0 and Time.get_ticks_usec() - t_us > budget_us: break
		var want = m.want_c
		m.chunk_mutex.lock(); var arr = m.chunk_data[key]; m.chunk_data.erase(key); m.chunk_mutex.unlock()
		if m.chunk_jobs.has(key):
			WorkerThreadPool.wait_for_task_completion(m.chunk_jobs[key]); m.chunk_jobs.erase(key)
		if not want.has(key): continue                                      # пока считалась, плитка стала не нужна
		var am = ArrayMesh.new(); var ar = []; ar.resize(Mesh.ARRAY_MAX)
		ar[Mesh.ARRAY_VERTEX] = arr[0]; ar[Mesh.ARRAY_NORMAL] = arr[1]; ar[Mesh.ARRAY_INDEX] = arr[2]
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ar)
		var mi = MeshInstance3D.new(); mi.mesh = am; mi.material_override = m.terr_mat; m.add_child(mi)
		var body: StaticBody3D = null
		if key.z <= 1:                                                      # подробные плитки и грубые (шаг 62 м) имеют коллизию
			body = StaticBody3D.new(); var cs = CollisionShape3D.new(); var tri = am.create_trimesh_shape(); tri.backface_collision = true
			cs.shape = tri; body.add_child(cs); m.add_child(body)
		m.chunks[key] = [mi, body]; built += 1; m.stream_built += 1
		if key.z == 0: m.detail_swap_t = 1.2                                   # появилась подробная коллизия: на секунду включаем выталкивание из рельефа

func _build_checkpoints() -> void:
	var tor = TorusMesh.new(); tor.inner_radius = 170.0; tor.outer_radius = 188.0
	var nring = int(m.trk_len / C.RING_GAP)
	for k in range(1, nring + 1):
		var sv = k * C.RING_GAP
		var at = m._track_at(sv)
		var pos2: Vector2 = at[0]; var tg2: Vector2 = at[1]
		var y = 420.0 + 160.0 * sin(k * 0.7)
		for ar in m.arch_s:
			if absf(sv - ar) < 400.0: y = 330.0
		var mi = MeshInstance3D.new(); mi.mesh = tor
		mi.position = Vector3(pos2.x, y, pos2.y)
		mi.basis = Basis(Quaternion(Vector3.UP, Vector3(tg2.x, 0.0, tg2.y)))
		var mat = StandardMaterial3D.new(); mat.emission_enabled = true; mi.material_override = mat; m.add_child(mi); m.cps.append(mi)
	m._color_cps()

func _rock_blob(center: Vector3, r: Vector3, basis: Basis, mat: Material, rs: RandomNumberGenerator) -> void:
	# органичный нарост: суперэллипсоид с шумом (не выступает за номинальный размер, чтобы щель не перекрывалась)
	var nl = 12; var nr = 18; var nn_ = 3.0
	var ph = rs.randf() * TAU; var fx = rs.randf_range(1.5, 3.0); var fy = rs.randf_range(1.5, 3.0)
	var pts: PackedVector3Array = PackedVector3Array()
	for a in range(nl + 1):
		var th = PI * float(a) / float(nl)
		for b in range(nr):
			var ph2 = TAU * float(b) / float(nr)
			var u = Vector3(sin(th) * cos(ph2), cos(th), sin(th) * sin(ph2))
			var nrm = pow(pow(absf(u.x), nn_) + pow(absf(u.y), nn_) + pow(absf(u.z), nn_), 1.0 / nn_)
			var k = 0.84 + 0.16 * sin(fx * ph2 + ph) * cos(fy * th * 2.0 + ph * 0.7)
			pts.append(Vector3(u.x / nrm * r.x, u.y / nrm * r.y, u.z / nrm * r.z) * k)
	var st = SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for a in nl:
		for b in nr:
			var b2 = (b + 1) % nr
			var p00 = pts[a * nr + b]; var p01 = pts[a * nr + b2]; var p10 = pts[(a + 1) * nr + b]; var p11 = pts[(a + 1) * nr + b2]
			for tri in [[p00, p10, p01], [p01, p10, p11]]: for v in tri: st.add_vertex(v)
	st.generate_normals()
	var mesh = st.commit()
	var mi = MeshInstance3D.new(); mi.mesh = mesh; mi.material_override = mat
	var body = StaticBody3D.new(); var cs = CollisionShape3D.new(); var sh = ConvexPolygonShape3D.new(); sh.points = pts; cs.shape = sh; body.add_child(cs)
	m.add_child(mi); m.add_child(body)
	var tr = Transform3D(Basis(basis.x, basis.y, -basis.z), center); mi.global_transform = tr; body.global_transform = tr      # базис хода правый

func _static_box(center: Vector3, size: Vector3, basis: Basis, mat: Material) -> void:
	var bm = BoxMesh.new(); bm.size = size
	var mi = MeshInstance3D.new(); mi.mesh = bm; mi.material_override = mat
	var body = StaticBody3D.new(); var cs = CollisionShape3D.new(); var bx = BoxShape3D.new(); bx.size = size; cs.shape = bx; body.add_child(cs)
	m.add_child(mi); m.add_child(body)
	var tr = Transform3D(basis, center); mi.global_transform = tr; body.global_transform = tr

func _build_cut_props() -> void:
	if not C.PROPS or m.branches.is_empty() or m.track_open == false: return
	var rng = RandomNumberGenerator.new(); rng.seed = m.track_seed * 13 + 3
	var mat: Material = m.terr_mat
	for bi in m.branches.size():
		var br: Dictionary = m.branches[bi]; var pts: PackedVector2Array = br["pts"]
		var total = 0.0
		for i in range(1, pts.size()): total += pts[i].distance_to(pts[i - 1])
		if br["type"] == "wind":                                                 # узкая органичная расщелина: сверху сомкнута «крышей», ширина и ярусы плавают по длине, с боков выступы
			var step = 80.0; var dist = 2200.0; var ymin = 99999.0; var side_n = 0
			while dist < total - 2200.0:
				var fr = m._cut_frame(pts, dist); var p: Vector2 = fr[0]; var tg: Vector2 = fr[1]; var nn: Vector2 = fr[2]
				var yr = m._roof_y(dist, bi)      # высота «потолка» меняется по длине
				var dl = m._wall_dist(p, nn, -1.0, yr); var dr = m._wall_dist(p, nn, 1.0, yr)
				if dl > 0.0 and dr > 0.0:
					var off = (dr - dl) * 0.5
					var basis = Basis(Vector3(nn.x, 0.0, nn.y), Vector3.UP, Vector3(tg.x, 0.0, tg.y))
					_static_box(Vector3(p.x + nn.x * off, yr + (5700.0 - yr) * 0.5, p.y + nn.y * off), Vector3(dl + dr + 240.0, 5700.0 - yr, step * 1.15), basis, mat)
					ymin = minf(ymin, yr)
					if int(dist / step) % 11 == 0 and rng.randf() < 0.75:                    # выступ с одной из стен: сужает щель на высоте, заставляет «змейкой» идти по центру/низу
						var sd = 1.0 if side_n % 2 == 0 else -1.0; side_n += 1
						var dw = dr if sd > 0.0 else dl
						var rx = dw * rng.randf_range(0.34, 0.46)
						var cy = rng.randf_range(260.0, maxf(yr - 260.0, 300.0))
						var lat = off + sd * (dw - rx * 0.9)
						_rock_blob(Vector3(p.x + nn.x * lat, cy, p.y + nn.y * lat), Vector3(rx, rng.randf_range(50.0, 90.0), step * rng.randf_range(1.4, 2.4)), basis, mat, rng)
				dist += step
			br["ceil"] = ymin
		elif br["type"] == "needle":
			var fr2 = m._cut_frame(pts, total * 0.5); var p2: Vector2 = fr2[0]; var tg2: Vector2 = fr2[1]; var n2: Vector2 = fr2[2]
			var tq = m._tq3(p2.x, p2.y)
			if int(tq.z) == bi + 1: br["needle_s"] = tq.y                            # привязываем «ушко» к реальному положению стенки
			var yc: float = br["needle_y"]
			var dwl = m._wall_dist(p2, n2, -1.0, 3300.0); var dwr = m._wall_dist(p2, n2, 1.0, 3300.0)
			if dwl < 0.0: dwl = 3200.0
			if dwr < 0.0: dwr = 3200.0
			var basis2 = Basis(Vector3(n2.x, 0.0, n2.y), Vector3.UP, Vector3(tg2.x, 0.0, tg2.y))
			var gy0 = yc - C.NEEDLE_H * 0.5; var gy1 = yc + C.NEEDLE_H * 0.5
			var ylow = -60.0; var yhigh = 5700.0; var thick = 150.0
			var half_w = maxf(dwl, dwr) + 120.0
			var ctr = Vector3(p2.x, 0.0, p2.y)
			_static_box(ctr + Vector3(0, (ylow + gy0) * 0.5, 0), Vector3(half_w * 2.0, gy0 - ylow, thick), basis2, mat)
			_static_box(ctr + Vector3(0, (gy1 + yhigh) * 0.5, 0), Vector3(half_w * 2.0, yhigh - gy1, thick), basis2, mat)
			for side in [-1.0, 1.0]:
				var lat = (C.NEEDLE_W * 0.5 + half_w) * 0.5
				var c3: Vector3 = ctr + Vector3(n2.x, 0.0, n2.y) * float(side) * lat + Vector3(0, yc, 0)
				_static_box(c3, Vector3(half_w - C.NEEDLE_W * 0.5, C.NEEDLE_H, thick), basis2, mat)
			# огни по краям щели, чтобы её было видно издали
			var lm = StandardMaterial3D.new(); lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; lm.albedo_color = Color(1.0, 0.55, 0.12)
			var fz = Vector3(tg2.x, 0.0, tg2.y) * (thick * 0.5 + 1.0)
			for sgn in [-1.0, 1.0]:
				for zz in [-1.0, 1.0]:
					var bm = BoxMesh.new(); bm.size = Vector3(2.0, C.NEEDLE_H + 6.0, 2.0)
					var mi = MeshInstance3D.new(); mi.mesh = bm; mi.material_override = lm; m.add_child(mi)
					mi.global_transform = Transform3D(basis2, ctr + Vector3(n2.x, 0.0, n2.y) * sgn * (C.NEEDLE_W * 0.5 + 1.0) + Vector3(0, yc, 0) + fz * zz)
			var bm2 = BoxMesh.new(); bm2.size = Vector3(C.NEEDLE_W + 6.0, 2.0, 2.0)
			for yy in [gy0 - 1.0, gy1 + 1.0]:
				for zz in [-1.0, 1.0]:
					var mi2 = MeshInstance3D.new(); mi2.mesh = bm2; mi2.material_override = lm; m.add_child(mi2)
					mi2.global_transform = Transform3D(basis2, ctr + Vector3(0, yy, 0) + fz * zz)

func _build_arches() -> void:
	if not C.PROPS: return
	# каменные перемычки над трассой: пролететь надо под ними
	var asvs: Array = [7000.0, m.trk_len * 0.77] if not m.track_open else []
	if m.track_open:
		var ak = 0
		while 7000.0 + ak * 70000.0 < m.race_len - 15000.0:
			var cand = 7000.0 + ak * 70000.0 + (float((ak * 7919) % 20) - 10.0) * 700.0
			for fk in m.forks:                                                       # арка не должна перекрывать развилку
				if cand > float(fk["in"]) - 6000.0 and cand < float(fk["out"]) + 6000.0: cand = float(fk["out"]) + 7000.0
			asvs.append(cand); ak += 1
	for asv in asvs:
		var bi = 0
		for i in m.trk_pts.size():
			if m.trk_s[i] <= asv: bi = i
		var at = m._track_at(m.trk_s[bi])
		var pos2: Vector2 = at[0]; var tg2: Vector2 = at[1]
		m.arch_s.append(m.trk_s[bi])
		var bm = BoxMesh.new(); bm.size = Vector3(7000, 220, 200)
		var mi = MeshInstance3D.new(); mi.mesh = bm; mi.material_override = m.terr_mat
		var body = StaticBody3D.new(); var cs = CollisionShape3D.new(); var bx = BoxShape3D.new(); bx.size = bm.size; cs.shape = bx; body.add_child(cs)
		var basis = Basis(Vector3(-tg2.y, 0.0, tg2.x), Vector3.UP, Vector3(tg2.x, 0.0, tg2.y))    # длинная ось поперёк трассы
		var tr = Transform3D(basis, Vector3(pos2.x, 780.0, pos2.y))
		m.add_child(mi); m.add_child(body); mi.global_transform = tr; body.global_transform = tr

func _track_stats(dt: float) -> void:                                       # учёт заезда для достижений
	if not m.racing or m.p_fin or m.p_dsq or m.start_t > 0.0 or m.ui == null or m.ui.state != "hud" or m.evo_mode or m.test_mode or m.soak: return
	if m.p_parts0 < 0: m.p_parts0 = m.parts.size(); m.p_prev_prog = m.p_prog
	var d = m.p_prog - m.p_prev_prog; m.p_prev_prog = m.p_prog
	if absf(d) < 600.0:
		if d < 0.0: m.p_back += -d
		var bs = m.ship.global_transform.basis
		if absf(rad_to_deg(atan2(bs.x.y, bs.y.y))) > 60.0: m.p_bank_dist += absf(d)
	m.p_max_y = maxf(m.p_max_y, m.ship.global_position.y)
	var sp = m.ship.linear_velocity.length(); m.p_max_v = maxf(m.p_max_v, sp); m.race_dist += sp * dt
	# достижение speed: полную тягу тяговых моторов взять в первые 10 с заезда и не отпускать до финиша
	if m.p_full_thr_ok:
		var full_acc: float = m.P("main_acc") * m.thr * m._remaining("main")
		if m.p_full_thr_t < 0.0:
			if full_acc >= m.ACH_FULL_MAIN_ACC - 0.5:
				if m.race_t <= 10.0: m.p_full_thr_t = m.race_t
				else: m.p_full_thr_ok = false
			elif m.race_t > 10.0: m.p_full_thr_ok = false
		elif full_acc < m.ACH_FULL_MAIN_ACC - 0.5:
			m.p_full_thr_ok = false
	if m.CAM_MODES[m.cam_mode] != "cockpit": m.p_cam_ck = false
	for b in m.ship.get_colliding_bodies():
		if b != null and String(b.name).begins_with("Bot"): m.ui.grant("aggressor")
	if m.p_back >= 20000.0: m.ui.grant("lost3")
	if m.unstick_n >= C.UNSTICK_MAX: m.ui.grant("unstick3")
	if m.parts.is_empty() and not m.p_boom: m.ui.grant("crash_total"); m.ui.ship_wrecked(m.ship_id)

