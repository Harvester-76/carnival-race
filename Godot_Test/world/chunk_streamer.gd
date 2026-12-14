class_name ChunkStreamer
extends RefCounted
## Стриминг и LOD чанков рельефа. Пишет/читает поля m.*

const C := preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _desired_lod(c: Vector2, sp: Vector2, ahead: Array) -> int:
	var d = c.distance_to(sp)
	if d < C.LOD0_R: return 0
	var da = 1e12; var daf = 1e12
	for i in ahead.size():
		var dp = c.distance_to(ahead[i] as Vector2)
		if i < 3: da = minf(da, dp)
		daf = minf(daf, dp)
	if da < C.LOD0_AHEAD: return 0
	if minf(d, da) < C.LOD1_R: return 1
	return 2 if (d < C.LOD2_R or daf < C.LOD2_FAR) else -1

func _stream_stats(ahead: Array, sp: Vector2) -> void:
	var n = [0, 0, 0]
	for k in m.chunks.keys(): n[k.z] += 1
	var tk = Vector2i(int(floor(sp.x / C.TILE)), int(floor(sp.y / C.TILE)))
	var have = ""
	for l in 3: if m.chunks.has(Vector3i(tk.x, tk.y, l)): have += str(l)
	var ah = ""
	for p in ahead:
		var ak = Vector2i(int(floor((p as Vector2).x / C.TILE)), int(floor((p as Vector2).y / C.TILE)))
		var hh = ""
		for l in 3: if m.chunks.has(Vector3i(ak.x, ak.y, l)): hh += str(l)
		ah += (hh if hh != "" else "-") + " "
	m.chunk_mutex.lock(); var rd = m.chunk_data.size(); m.chunk_mutex.unlock()
	m._slog("STREAM v=%d lod0=%d lod1=%d lod2=%d jobs=%d ready=%d built=%d upd_max=%.1fms ship_tile=%s ahead=[%s] state=%s" % [int(m.ship.linear_velocity.length()), n[0], n[1], n[2], m.chunk_jobs.size(), rd, m.stream_built, m.stream_max_us / 1000.0, have if have != "" else "НЕТ", ah.strip_edges(), m.ui.state if m.ui != null else ""])
	if not have.contains("0") and m.ship.linear_velocity.length() > 100.0: m._slog("GAP ship над плиткой без подробного уровня: есть=" + have)
	m.stream_max_us = 0; m.stream_built = 0

func _update_chunks(max_build: int = 2) -> void:
	var t_us = Time.get_ticks_usec()
	if m.tile_buckets.is_empty(): m._build_buckets()
	var sp = Vector2(m.ship.global_position.x, m.ship.global_position.z)
	var ahead = m._ahead_points(sp)
	var want = {}; var lod_of = {}
	var score_of = {}; var missing = []
	var spd = maxf(m.ship.linear_velocity.length(), 300.0)
	var centers: Array = [[sp, int(C.LOD2_R / C.TILE) + 2]]
	for ai in ahead.size(): centers.append([ahead[ai], int((C.LOD1_R if ai < 3 else C.LOD2_FAR) / C.TILE) + 2])
	for cr in centers:
		var cp: Vector2 = cr[0]; var rt: int = cr[1]
		var bx0 = (int(floor(cp.x / C.TILE)) - rt) >> 3; var bx1 = (int(floor(cp.x / C.TILE)) + rt) >> 3
		var bz0 = (int(floor(cp.y / C.TILE)) - rt) >> 3; var bz1 = (int(floor(cp.y / C.TILE)) + rt) >> 3
		for bx in range(bx0, bx1 + 1):
			for bz in range(bz0, bz1 + 1):
				if not m.tile_buckets.has(Vector2i(bx, bz)): continue
				for tk in (m.tile_buckets[Vector2i(bx, bz)] as Array):
					if lod_of.has(tk): continue
					var lod = _desired_lod(Vector2((tk.x + 0.5) * C.TILE, (tk.y + 0.5) * C.TILE), sp, ahead)
					lod_of[tk] = lod
					if lod < 0: continue
					var key = Vector3i(tk.x, tk.y, lod)
					want[key] = true
					var cc = Vector2((tk.x + 0.5) * C.TILE, (tk.y + 0.5) * C.TILE)
					var urg: float = cc.distance_to(sp) / spd                         # срочность: за сколько секунд до плитки долетим
					for ai in ahead.size(): urg = minf(urg, float(C.AHEAD_T[ai]) + cc.distance_to(ahead[ai] as Vector2) / spd)
					var scr: float = urg + float([0.0, 0.7, 4.0][lod])
					score_of[key] = scr
					if not m.chunks.has(key) and not m.chunk_jobs.has(key): missing.append([scr, key])
	missing.sort_custom(func(a, b): return a[0] < b[0])
	var n2 = 0                                                                 # дальние грубые плитки идут отдельной очередью: иначе подробные забивают её и горизонт не грузится
	for jk in m.chunk_jobs.keys(): if jk.z == 2: n2 += 1
	var n1 = m.chunk_jobs.size() - n2
	for mk in missing:                                                          # в работу берём только самые срочные, иначе очередь забита ненужным
		if mk[1].z == 2:
			if n2 >= 24 and m.job_cap < 1000: continue
			n2 += 1
		else:
			if n1 >= m.job_cap: continue
			n1 += 1
		m.chunk_jobs[mk[1]] = WorkerThreadPool.add_task(m._gen_tile.bind(mk[1]))
	m.want_c = want; m.score_c = score_of
	m._build_ready(max_build, -1 if max_build >= 1000 else 3500)
	for key in m.chunks.keys():
		if want.has(key): continue
		var dl: int = int(lod_of.get(Vector2i(key.x, key.y), -1))
		if dl < 0 or m.chunks.has(Vector3i(key.x, key.y, dl)):               # плитка не нужна или уже заменена нужным уровнем
			m.chunks[key][0].queue_free()
			if m.chunks[key][1] != null: m.chunks[key][1].queue_free()
			m.chunks.erase(key)
	m.stream_max_us = maxi(m.stream_max_us, Time.get_ticks_usec() - t_us)
	if Time.get_ticks_msec() - m.stream_t > 1000: m.stream_t = Time.get_ticks_msec(); _stream_stats(ahead, sp)

func _preload_chunks() -> void:
	if m.static_mode:
		print("STATIC collision streaming enabled; generated tiles skipped")
		return
	var t0 = Time.get_ticks_msec()
	m.job_cap = 1000000
	var ids = []
	for tx in range(-2, 2):
		for tz in range(-2, 2):
			if m.track_tiles.has(Vector2i(tx, tz)):
				var key = Vector3i(tx, tz, 0)
				m.chunk_jobs[key] = WorkerThreadPool.add_task(m._gen_tile.bind(key))
	for key in m.chunk_jobs.keys(): WorkerThreadPool.wait_for_task_completion(m.chunk_jobs[key])
	m.chunk_jobs.clear()
	_update_chunks(0)
	for key in m.chunk_jobs.keys(): WorkerThreadPool.wait_for_task_completion(m.chunk_jobs[key])
	m.chunk_jobs.clear()
	_update_chunks(100000)
	m.job_cap = 48
	print("preload ms=", Time.get_ticks_msec() - t0, " tiles=", m.chunks.size())

func _lod_attach(rb: RigidBody3D, key: String, spec: Dictionary, halos: Dictionary) -> Dictionary:
	var model = String(m.active_ship_profile.get("model", "res://ships/base/model/ship.glb"))
	var pk = m.SHIP_LOD.load_scene(key, model, spec)
	if pk == null:                                                             # не запечено или вариация другая: соперник всегда рисуется полной моделью
		if not m.lod_warned:
			m.lod_warned = true
			print("LOD: у модели ", model, " нет упрощённых копий для дальних соперников. Запеките: godot --headless --path . --script res://tools/bake_ship_lod.gd")
		return {}
	var inst = pk.instantiate()
	var nodes: Array = []
	var full: Array = []
	for n in rb.get_children():                                               # всё, что видно вблизи; ореолы форсажа не трогаем — они и издалека нужны
		if n is MeshInstance3D and not n.is_queued_for_deletion() and not halos.values().has(n): full.append(n)
	for ch in inst.get_children():
		inst.remove_child(ch); ch.owner = null; rb.add_child(ch)
		var mi = ch as MeshInstance3D
		var src: Array = mi.get_meta("src")
		var smi = rb.get_node_or_null(NodePath(String(src[0]))) as MeshInstance3D
		if smi != null:
			mi.material_override = smi.material_override
			mi.set_surface_override_material(0, _lod_material(String(mi.get_meta("cls")), smi.get_active_material(int(src[1]))))
		nodes.append(mi)
	var t1 = C.LOD1_M * clampf(float(inst.get_meta("size", C.LOD_SIZE0)) / C.LOD_SIZE0, 0.25, 4.0)   # граница — в длинах корпуса: другая модель переключается при том же размере на экране
	inst.free()
	return {"nodes": nodes, "full": full, "lvl": 0, "t1": t1}

func _lod_material(cls: String, tpl: Material) -> Material:                  # материал слитого меша берётся у полной модели, кроме трёх случаев ниже
	if tpl == null: return null
	if cls == "hull" or cls == "hull_wb":                                     # обшивка: та же краска, но вершины уже в осях корабля (offset = 0)
		var hm = tpl.duplicate() as ShaderMaterial
		hm.set_shader_parameter("offset", Vector3.ZERO)
		return hm
	if cls == "core" or cls == "marker_halo" or cls == "lens_halo":           # шейдер читает геометрию из вершин; параметры — те же, что у полной модели
		if cls == "lens_halo": tpl = m.lens_halo_mat
		var mk = cls + ":" + str(tpl.get_instance_id())
		if not m.lod_mats.has(mk):
			var lm = tpl.duplicate() as ShaderMaterial
			lm.shader = (m.core_lod_shader if bool(m.cfg.get("gfx_engine_anim", true)) else m.core_lod_static_shader) if cls == "core" else m.marker_lod_shader
			if cls == "core": lm.set_meta("anim_kind", "core_lod")
			m.lod_mats[mk] = lm
		return m.lod_mats[mk]
	return tpl

func _lod_update() -> void:                                                   # по расстоянию до камеры (не до игрока): в катсцене, меню и облётах детали полные
	if m.cam == null: return
	var cp = m.cam.global_position
	var near: Array = []
	for b in m.bots:
		var L: Dictionary = b.get("lod", {})
		if L.is_empty(): continue
		var d = cp.distance_to((b["rb"] as RigidBody3D).global_position)
		var lvl = int(L["lvl"])
		if lvl == 0 and d > float(L["t1"]): lvl = 1
		elif lvl == 1 and d < float(L["t1"]) * C.LOD_HYST: lvl = 0
		if lvl == 0: near.append([d, L])
		else: _lod_set(L, lvl)
	near.sort_custom(func(a, b): return a[0] < b[0])                        # полную модель рисуют только ближайшие: иначе скопление соперников даёт тысячи draw calls
	for i in near.size():
		_lod_set(near[i][1], 0 if i < int(C.LOD_FULL_MAX) else 1)

func _lod_set(L: Dictionary, lvl: int) -> void:
	if lvl == int(L["lvl"]): return
	L["lvl"] = lvl
	for n in (L["full"] as Array):                                          # детальные узлы — только вблизи
		if is_instance_valid(n): (n as MeshInstance3D).visible = lvl == 0
	for n in (L["nodes"] as Array): (n as MeshInstance3D).visible = lvl >= 1

