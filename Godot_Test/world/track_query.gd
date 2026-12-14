class_name TrackQuery
extends RefCounted
## Запросы трассы, высота рельефа, эрозия и ярусы. Пишет/читает поля m.*

const C := preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _rim_dist(tp: Array) -> float:                                         # расстояние от оси трассы до кромки стенки справа по ходу
	var right = Vector3(-tp[1].y, 0.0, tp[1].x)
	var d = 100.0
	while d < 9000.0:
		var q: Vector3 = Vector3(tp[0].x, 0.0, tp[0].y) + right * d
		if height(q.x, q.z) >= 5490.0: break
		d += 25.0
	return d
func _min_dist_to(p: Vector2, arr: PackedVector2Array, step: int = 1) -> float:
	var dm = 1e18
	for i in range(0, arr.size(), step): dm = minf(dm, p.distance_squared_to(arr[i]))
	return sqrt(dm)

func _track_query(x: float, z: float) -> Vector2:
	var r = _tq3(x, z)
	return Vector2(r.x, r.y)

func _tq3(x: float, z: float) -> Vector3:                                   # (расстояние до ближайшего пути, s в системе главного пути, номер пути)
	var r = _tq3_raw(x, z)
	if r.z >= float(C.SPUR_BASE) - 0.5: r.y = float((m.spurs[int(r.z) - C.SPUR_BASE] as Dictionary)["sj"])    # в тупике прогресс стоит на месте: s развилки
	return r

func _tq3_cls(x: float, z: float, grid: Dictionary, only_path: int = -1) -> Vector3: # ближайший отрезок из сетки; only_path ограничивает выбор одним рукавом
	var key = Vector2i(int(floor(x / m.GCELL)), int(floor(z / m.GCELL)))
	if not grid.has(key): return Vector3(1e9, 0.0, 0.0)
	var best = 1e18; var bs = 0.0; var bp = 0
	var pt = Vector2(x, z)
	for i in (grid[key] as PackedInt32Array):
		if only_path >= 0 and m.seg_path[i] != only_path: continue
		var a = m.seg_a[i]; var ab = m.seg_b[i] - a
		var l2 = ab.length_squared()
		var t = clampf((pt - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
		var d2 = pt.distance_squared_to(a + ab * t)
		if d2 < best: best = d2; bs = lerpf(m.seg_sa[i], m.seg_sb[i], t); bp = m.seg_path[i]
	return Vector3(sqrt(best), bs, float(bp))

func _tq3_raw(x: float, z: float) -> Vector3:                               # ближайший путь с учётом тупиков (в них s = путь вдоль тупика)
	var r = _tq3_cls(x, z, m.seg_grid)
	if m.spur_grid.is_empty(): return r
	var r2 = _tq3_cls(x, z, m.spur_grid)
	return r2 if r2.x < r.x else r

func _track_at_p(sv: float, path: int) -> Array:                          # точка и направление пути; рукав задан только между его in и out
	if path >= C.SPUR_BASE: path = int((m.spurs[path - C.SPUR_BASE] as Dictionary)["parent"])      # из тупика возвращаются на его срезку
	if path >= 1 and path <= m.branches.size():
		var br: Dictionary = m.branches[path - 1]; var bs: PackedFloat32Array = br["s"]; var bp: PackedVector2Array = br["pts"]
		if sv >= float(br["in"]) and sv <= float(br["out"]):
			var lo = 0; var hi = bs.size() - 2
			while lo < hi:
				var mid = (lo + hi + 1) / 2
				if bs[mid] <= sv: lo = mid
				else: hi = mid - 1
			var a = bp[lo]; var b = bp[lo + 1]
			var t = clampf((sv - bs[lo]) / maxf(0.001, bs[lo + 1] - bs[lo]), 0.0, 1.0)
			return [a.lerp(b, t), (b - a).normalized()]
	return _track_at(sv)

func _track_at(sv: float) -> Array:
	sv = clampf(sv, 0.0, m.trk_len - 0.01) if m.track_open else fposmod(sv, m.trk_len)
	var lo = 0; var hi = m.trk_s.size() - (2 if m.track_open else 1)
	while lo < hi:
		var mid = (lo + hi + 1) / 2
		if m.trk_s[mid] <= sv: lo = mid
		else: hi = mid - 1
	var cnt = m.trk_pts.size()
	var a = m.trk_pts[lo]; var b = m.trk_pts[(lo + 1) % cnt]
	var seg = b - a
	var t = (sv - m.trk_s[lo]) / maxf(0.001, seg.length())
	return [a + seg * t, seg.normalized()]

func _shelf_extra(sv: float) -> float:
	var k = 0.0
	for c in m.narrow_s: k = maxf(k, 1.0 - smoothstep(1500.0, 3500.0, absf(sv - c)))
	return C.SHELF_EXTRA * (1.0 - 0.85 * k)

func _ero_init() -> void:                                                    # зависит только от track_seed: вызывается до ветки кэша трассы
	m.ero_seed = (m.track_seed * C.EROSION_SEED_MUL + C.EROSION_SEED_ADD) & 0xFFFFFFFF
	m.ero_sms = m.TERRAIN_NOISE.octave_seeds(m.ero_seed, 2)
	m.ero_rim_sms = m.TERRAIN_NOISE.octave_seeds(m.ero_seed, 4).slice(2)
	m.rim_gate_m = C.RIM_TIER_H_M * m.rim_share_max * m.rim_run_max * 1.5 + 1.0
	m.gem_bands = _gem_ranges()
	var st = maxi(m.tier_steps, 1)
	m.tier_e.resize(C.TIER_START.size() * st * 2)
	for k in C.TIER_START.size():
		var cur: float = C.TIER_START[k]
		for i in st:
			m.tier_e[k * st * 2 + i * 2] = cur
			cur += m.tier_cliff_w
			m.tier_e[k * st * 2 + i * 2 + 1] = cur
			if i < st - 1: cur += m.tier_bench_w * (0.75 + 0.5 * m.TERRAIN_NOISE.hash1(k * 8 + i, m.ero_seed))    # твёрдые и мягкие слои чередуются

func _gem_ranges() -> PackedFloat64Array:                                   # радужные жилы из стека слоёв: подряд идущие слои без текстуры — одна жила
	var out = PackedFloat64Array()
	if m.TERRAIN_LAYER_STACK == null: return out
	var y: float = m.TERRAIN_LAYER_STACK.base_height_m
	var open_from = -1.0
	for stratum in m.TERRAIN_LAYER_STACK.strata:
		var gem: bool = stratum == null or stratum.material == null or stratum.material.albedo_texture == null
		if gem:
			if open_from < 0.0: open_from = y
		elif open_from >= 0.0:
			out.append_array(PackedFloat64Array([open_from, y, m.gem_recess_m, minf(50.0, C.GEM_RECESS_SOFT * (y - open_from))])); open_from = -1.0
		y += maxf(stratum.thickness_m, 0.01) if stratum != null else 0.01
	if open_from >= 0.0: out.append_array(PackedFloat64Array([open_from, y, m.gem_recess_m, minf(50.0, C.GEM_RECESS_SOFT * (y - open_from))]))
	return out

func _rim_geo(rim_n: float, m_per_dd: float) -> Vector2:                      # скос у кромки верхнего обрыва: (ширина, перекрытие с отвесной частью), ед. dd
	var w = C.RIM_TIER_H_M * lerpf(m.rim_share_min, m.rim_share_max, rim_n) * lerpf(m.rim_run_min, m.rim_run_max, rim_n) * 1.5 / maxf(m_per_dd, 0.01)
	return Vector2(w, minf(0.5 * C.TIER_OLD_W[2], 0.4 * w))

func _rim_noise(sv: float) -> float:                                          # сила скоса у кромки верхнего обрыва 0..1: два масштаба детерминированного шума вдоль трассы
	if m.rim_round <= 0.0: return 0.0                                         # ровный обрыв
	var n = 0.65 * m.TERRAIN_NOISE.value2m(sv, 0.5, C.RIM_CELL_M, m.ero_rim_sms[0]) + 0.35 * m.TERRAIN_NOISE.value2m(sv, 0.5, C.RIM_CELL2_M, m.ero_rim_sms[1])
	n = clampf(0.5 + 0.5 * n * m.rim_round, 0.0, 1.0)
	return n * n

func _tier_top(dd: float, ex: float, rim_n: float, m_per_dd: float) -> float:   # верхний обрыв: отвесная часть и скос у кромки (крутой, чтобы его было видно снизу)
	var a = C.TIER_START[2] + ex
	var b = a + C.TIER_OLD_W[2]
	if rim_n <= 0.0: return smoothstep(a, b, dd)
	var geo = _rim_geo(rim_n, m_per_dd)
	var share = lerpf(m.rim_share_min, m.rim_share_max, rim_n)
	# скос начинается раньше, чем заканчивается отвесная часть, — иначе на стыке обе кривые имеют нулевой наклон и выходит полка
	return (1.0 - share) * smoothstep(a, b, dd) + share * smoothstep(b - geo.y, b - geo.y + geo.x, dd)

func _erosion(x: float, z: float, dd: float) -> float:                       # множитель сдвига стенки: >0 вглубь (промоины), <0 наружу (бутаны)
	if dd <= C.EROSION_GATE0 or dd >= C.EROSION_MAX_DD: return 0.0
	if m.ero_sms.is_empty(): _ero_init()
	var e = m.TERRAIN_NOISE.fbm2m(x, z, m.erosion_cell, m.ero_sms)                 # шум в мировых координатах: там, где каньоны перекрываются, узор непрерывен
	if e < 0.0: e = -_ero_shape(-e) * C.EROSION_OUT
	else: e = _ero_shape(e)
	return m.erosion_gain * e * smoothstep(C.EROSION_GATE0, C.EROSION_GATE1, dd)

func _ero_shape(v: float) -> float:                                          # только базовые операции и корень: побитно одинаковый результат на всех платформах (IEEE-754)
	if m.erosion_shape == 2.0: return v * (2.0 - v)                            # парабола: наклон у нуля конечный (у корня — бесконечный, получались отвесные «швы»)
	if m.erosion_shape == 0.5: return sqrt(v)
	return v                                                               # 1 = без нелинейности

func _tier(dd: float, k: int, ex: float) -> float:                           # 0..1 по высоте обрыва k: лестница из TIER_STEPS ступеней
	if not m.tiers_on: return smoothstep(C.TIER_START[k] + ex, C.TIER_START[k] + C.TIER_OLD_W[k] + ex, dd)
	if m.tier_e.is_empty(): _ero_init()
	var b = k * maxi(m.tier_steps, 1) * 2
	var h = 0.0
	for i in maxi(m.tier_steps, 1):
		h += smoothstep(m.tier_e[b + i * 2] + ex, m.tier_e[b + i * 2 + 1] + ex, dd)
	return h / float(maxi(m.tier_steps, 1))

func height(x: float, z: float) -> float:
	# Основной путь и срезки образуют одну поверхность. При выборе только
	# ближайшей линии переход между перекрывающимися коридорами создаёт скачок высоты.
	var key = Vector2i(int(floor(x / m.GCELL)), int(floor(z / m.GCELL)))
	var path_ids: PackedInt32Array = m.seg_grid_paths.get(key, PackedInt32Array())
	var h = m.PLATEAU_Y
	if path_ids.is_empty():
		h = _h_at(x, z, _tq3_cls(x, z, m.seg_grid))
	else:
		for path_id in path_ids:
			var route_q = _tq3_cls(x, z, m.seg_grid, path_id)
			if route_q.x < m.INFL: h = minf(h, _h_at(x, z, route_q))
	if not m.spur_grid.is_empty():
		var qs = _tq3_cls(x, z, m.spur_grid)
		if qs.x < m.INFL: h = minf(h, _h_at(x, z, qs))                       # тупики врезаются в рельеф как объединение ущелий (швов нет)
	return h

func _h_at(x: float, z: float, q3: Vector3) -> float:
	# профиль в духе Гранд-каньона: сухое русло, ступенчатые склоны-террасы, плато
	var q = Vector2(q3.x, q3.y)
	if q.x >= m.INFL: return m.PLATEAU_Y
	var spk = int(q3.z) - C.SPUR_BASE if q3.z >= float(C.SPUR_BASE) - 0.5 else -1
	var spd = 0.0                                                       # путь вдоль тупика
	var pw = 1.0 if q3.z < 0.5 else (float((m.spurs[spk] as Dictionary)["w"]) if spk >= 0 else float((m.branches[int(q3.z) - 1] as Dictionary).get("w", 1.0)))
	var sv = q.y
	if spk >= 0:
		var spr: Dictionary = m.spurs[spk]; spd = q.y; sv = float(spr["sj"]) + spd / float(spr["ssc"]); var sl = float(spr["len"])
		pw *= (1.0 + 0.2 * sin(sv * 0.0021 + float(spr["ph"])) + 0.1 * sin(sv * 0.0057 + 2.0 * float(spr["ph"]))) * (1.0 + 0.6 * smoothstep(sl * 0.55, sl * 0.9, spd))     # к концу тупик расширяется в чашу
	elif q3.z >= 0.5: pw *= 1.0 + 0.2 * sin(sv * 0.0021 + float((m.branches[int(q3.z) - 1] as Dictionary).get("ph", 0.0))) + 0.1 * sin(sv * 0.0057 + 2.0 * float((m.branches[int(q3.z) - 1] as Dictionary).get("ph", 0.0)))     # ширина расщелины плавает по длине среза
	var ds = minf(sv, m.trk_len - sv)                                     # расстояние до линии старта вдоль трассы
	var startw = 1.0 + 1.3 * exp(-(ds / 2800.0) * (ds / 2800.0))        # у стартовой линии каньон намного шире — «площадка» перед линией: разгон и подлёт опоздавших
	var base = C.WIDTH_SCALE * startw * m._wk(sv) * pw                    # метров на единицу dd (без покачивания ширины)
	var wob = 1.0 + 0.22 * sin(sv * 0.00045 + 0.5) + 0.12 * sin(sv * 0.0013)
	var dd: float = q.x / base * wob
	var dde = (dd * (1.0 + _erosion(x, z, dd))) if m.erosion_on else dd     # эрозия сдвигает стенку по горизонтали — обрыв уходит целиком; русло и столбы в тупиках остаются на dd
	var ex = _shelf_extra(sv)                                           # на сколько расширен второй ярус (в тех же единицах dd); русло и первая стенка прежние
	var rim_n = 0.0                                                    # скос кромки — только на основной трассе (срезки и тупики оставляем прежними) и только на самом верхнем обрыве
	if q3.z < 0.5 and dde > C.TIER_START[2] - 1.0 and dde < C.TIER_START[2] + C.TIER_OLD_W[2] + m.rim_gate_m * wob / base: rim_n = _rim_noise(sv)
	var h = m._profile(dde, ex, rim_n, base / wob) * (m.PLATEAU_Y / 700.0)
	# радужные жилы утоплены в стенку: в их диапазоне высот та же высота достигается дальше от оси — стенка в жиле отступает
	if m.gem_recess_m > 0.0 and not m.gem_bands.is_empty() and h > m.gem_bands[0] - 50.0 and h < m.gem_bands[m.gem_bands.size() - 3] + 50.0:
		var rec = 0.0
		var i = 0
		while i < m.gem_bands.size():
			var soft: float = m.gem_bands[i + 3]
			rec += m.gem_bands[i + 2] * smoothstep(m.gem_bands[i] - soft, m.gem_bands[i] + soft, h) * (1.0 - smoothstep(m.gem_bands[i + 1] - soft, m.gem_bands[i + 1] + soft, h))
			i += 4
		if rec > 0.0: h = m._profile(dde - minf(rec * wob / base, C.GEM_RECESS_MAX_DD), ex, rim_n, base / wob) * (m.PLATEAU_Y / 700.0)
	h -= 12.0 * exp(-(dde / 22.0) * (dde / 22.0))
	var rim_geo = _rim_geo(rim_n, base / wob)
	var rim = (m.tier_e[m.tier_e.size() - 1] if m.tiers_on and not m.tier_e.is_empty() else C.TIER_START[2] + C.TIER_OLD_W[2] - rim_geo.y + rim_geo.x) + ex     # верхняя кромка последнего обрыва
	var fade = 1.0 - smoothstep(rim - 30.0, rim + 30.0, dde)
	var nz = sin(x * 0.071 + z * 0.053) * sin(z * 0.067 - x * 0.031) + 0.5 * sin(x * 0.19 + z * 0.13) + 0.6 * sin((x + z) * 0.013)
	h += nz * 6.0 * fade
	if spk >= 0: h = m._spur_pillars(x, z, h, dd, spd, float((m.spurs[spk] as Dictionary)["len"]))
	return m.PLATEAU_Y + (h - m.PLATEAU_Y) * (1.0 - smoothstep(m.INFL * 0.8, m.INFL, q.x))

func _region_rect() -> Rect2:                                             # прямоугольная область рельефа Static: охват трассы, срезок и тупиков + запас; за ней — плоскости дальнего поля
	if m.static_runtime != null and m.static_runtime.region_rect.has_area(): return m.static_runtime.region_rect   # границы своей выпечки
	var polylines: Array = [m.trk_pts]
	for branch in m.branches: polylines.append((branch as Dictionary)["pts"])
	for spur in m.spurs: polylines.append((spur as Dictionary)["pts"])
	return m.track_storage.EXPORT_JOB.region_bounds(polylines, m.track_storage.EXPORT_JOB.ROUTE_PAD)

func _roof_y(dist: float, bi: int) -> float:
	return clampf(1250.0 + 650.0 * sin(dist * 0.0006 + float(bi)) + 200.0 * sin(dist * 0.0017 + 1.7 * float(bi)), 650.0, 2300.0)

func _curve_tex(pts: Array) -> CurveTexture:
	var cv = Curve.new()
	for p in pts: cv.add_point(Vector2(p[0], p[1]))
	var ct = CurveTexture.new(); ct.curve = cv; return ct

func _grad_tex(offs: Array, cols: Array) -> GradientTexture1D:
	var g = Gradient.new(); g.offsets = PackedFloat32Array(offs); g.colors = PackedColorArray(cols)
	var t = GradientTexture1D.new(); t.gradient = g; return t

