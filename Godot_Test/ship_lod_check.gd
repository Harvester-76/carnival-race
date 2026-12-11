extends SceneTree

# Проверка упрощённой модели дальних соперников (ship_lod.gd): одинаковый кадр с полной моделью и с дальней, кадры у порога переключения,
# число отрисовок. Окно настоящее.
# godot --path . --windowed --resolution 1600x900 --script res://ship_lod_check.gd -- uishot=shiplocheck out=/tmp/shiplod/shots [bot=0]

var out := "/tmp/shiplod/shots"
var main

func _init() -> void:
	call_deferred("_run")

func _shot(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_png("%s/%s.png" % [out, tag])

func _force(lvl: int) -> void:                                                    # рисовать всех соперников заданной детализацией, независимо от дистанции
	for b in main.bots:
		var L: Dictionary = b.get("lod", {})
		if L.is_empty(): continue
		L["lvl"] = lvl
		L["t1"] = 1.0e9 if lvl == 0 else 0.001
		for n in (L["full"] as Array):
			if is_instance_valid(n): (n as MeshInstance3D).visible = lvl == 0
		for n in (L["nodes"] as Array): (n as MeshInstance3D).visible = lvl >= 1

func _lvl(b: Dictionary) -> int:
	var L: Dictionary = b.get("lod", {})
	return int(L["lvl"]) if not L.is_empty() else -1

func _place(bot: RigidBody3D, eye: Vector3, fwd: Vector3, d: float, cam: Camera3D) -> void:
	var p: Vector3 = eye + fwd * d
	p.y = maxf(p.y, main.height(p.x, p.z) + 150.0)
	bot.global_transform = Transform3D(Basis.looking_at(-fwd, Vector3.UP), p)
	main.cc_tf = Transform3D(Basis.IDENTITY, eye).looking_at(p, Vector3.UP)          # камеру закрепляет _camera(): ui_shot="hatchcam" + cc_on
	main.cc_fov = 70.0

func _pair(bot: RigidBody3D, eye: Vector3, fwd: Vector3, d: float, cam: Camera3D, tag: String) -> void:
	_place(bot, eye, fwd, d, cam)
	_force(0)
	for i in 4: await process_frame
	await _shot(tag + "_full")
	_force(1)
	for i in 4: await process_frame
	await _shot(tag + "_lod")
	print("PAIR ", tag, " d=%.0f" % eye.distance_to(bot.global_position), " lvl=", _lvl(main.bots[0]))

func _diag() -> void:                                                         # режим mode=diag: полёт (soak …) по фазам, в каждой — свои fps и отрисовки
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	var phases := [["A: как в игре (LOD)", 0], ["B: соперники скрыты", 1], ["C: соперники полной детализации", 2], ["D: как в игре, LOD", 0], ["E: LOD, скрыт корабль игрока", 3], ["F: как в игре, LOD", 0]]
	var durs := [10.0, 10.0, 10.0, 10.0, 10.0, 10.0]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("pd="): durs = Array(a.substr(3).split(",")).map(func(x: float) -> float: return x)   # (не используется) длина фаз
	var t0 := Time.get_ticks_msec()
	for ph in phases.size():
		var kind: int = phases[ph][1]
		for b in main.bots:
			var rb: RigidBody3D = (b as Dictionary)["rb"]
			var L: Dictionary = (b as Dictionary).get("lod", {})
			rb.visible = kind != 1
			if not L.is_empty():
				L["t1"] = 1.0e9 if kind == 2 else 700.0
				L["lvl"] = 0 if kind == 2 else 1
				for n in (L["full"] as Array): if is_instance_valid(n): (n as MeshInstance3D).visible = kind == 2
				for n in (L["nodes"] as Array): (n as MeshInstance3D).visible = kind != 2
		(main.ship as RigidBody3D).visible = kind != 3
		await process_frame; await process_frame
		var frames := 0; var worst := 0.0; var slow := 0
		var dts: Array[float] = []; var dcs: Array[float] = []; var prs: Array[float] = []; var prims := 0.0
		var ts := Time.get_ticks_msec()
		while Time.get_ticks_msec() - ts < int(durs[ph] * 1000.0):
			await process_frame
			var dt := root.get_process_delta_time()
			frames += 1; worst = maxf(worst, dt); if dt > 0.033: slow += 1
			dts.append(dt); dcs.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)); prs.append(Performance.get_monitor(Performance.TIME_PROCESS))
			prims += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		dts.sort(); dcs.sort(); prs.sort()
		var lvl_line := ""
		for i in main.bots.size():
			var b: Dictionary = main.bots[i]
			lvl_line += "%d:%.1fkm%s " % [i, main.cam.global_position.distance_to((b["rb"] as RigidBody3D).global_position) / 1000.0, "" if (b["rb"] as RigidBody3D).visible else "(H)"]
		print("PHASE %s | fps=%.1f  кадр_медиана=%.1fмс  >33мс=%d  худший=%.0fмс | draw_calls медиана=%d (min %d, max %d) | process=%.1fмс | примитивов=%.2fмлн | %s" % [phases[ph][0], float(frames) / durs[ph], dts[dts.size() / 2] * 1000.0, slow, worst * 1000.0, int(dcs[dcs.size() / 2]), int(dcs[0]), int(dcs[dcs.size() - 1]), prs[prs.size() / 2] * 1000.0, prims / float(maxi(frames, 1)) / 1.0e6, lvl_line])
	print("DIAG_DONE")
	quit(0)

func _bench() -> void:                                                        # режим mode=bench: стоячий кадр «все соперники впереди», полная модель против дальнейшей
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	main.ui._show_state("hud")
	main.start_t = 3600.0
	main.racing = true
	Engine.time_scale = 1.0
	var ship: RigidBody3D = main.ship
	ship.freeze = true; ship.collision_layer = 0
	var base := Vector3(0.0, main.START_ALT + 40.0, 0.0)
	ship.global_transform = Transform3D(Basis.IDENTITY, base)
	main.hold_alt = base.y
	while Engine.get_process_frames() < 100: await process_frame
	main.ui_shot = "hatchcam"; main.cc_on = true; main.cc_fov = 70.0
	var fwd := Vector3(0, 0, -1); var right := Vector3(1, 0, 0)
	var eye := base + Vector3(0, 9, 88)                                         # как игровая камера сзади
	main.cc_tf = Transform3D(Basis.IDENTITY, eye).looking_at(base + fwd * 60.0 + Vector3(0, 4, 0), Vector3.UP)
	for i in main.bots.size():
		var rb: RigidBody3D = (main.bots[i] as Dictionary)["rb"]
		rb.freeze = true; rb.collision_layer = 0; rb.visible = true
		var p: Vector3 = base + fwd * (900.0 + 160.0 * float(i % 4)) + right * ((float(i) - 5.0) * 115.0) + Vector3(0, 60.0 * float(i % 2) - 30.0, 0)
		p.y = maxf(p.y, main.height(p.x, p.z) + 150.0)
		rb.global_transform = Transform3D(Basis.looking_at(-fwd, Vector3.UP), p)
	var phases := [0, 1, 0, 1, 0, 1]
	var names := ["полная", "LOD   "]
	var rows := {}
	for ph in phases.size():
		_force(phases[ph])
		for i in 20: await process_frame
		var frames := 0
		var dts: Array[float] = []; var dcs: Array[float] = []
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 7000:
			await process_frame
			dts.append(root.get_process_delta_time()); dcs.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		dts.sort(); dcs.sort()
		var slow := 0
		for d in dts: if d > 0.033: slow += 1
		print("BENCH %s | fps=%.1f  кадр p50=%.1f p95=%.1f p99=%.1fмс  >33мс=%d/%d  draw_calls=%d" % [names[phases[ph]], float(dts.size()) / (float(Time.get_ticks_msec() - t0) / 1000.0), dts[dts.size() / 2] * 1000.0, dts[int(dts.size() * 0.95)] * 1000.0, dts[int(dts.size() * 0.99)] * 1000.0, slow, dts.size(), int(dcs[dcs.size() / 2])])
		if not rows.has(phases[ph]): rows[phases[ph]] = []
		(rows[phases[ph]] as Array).append(float(dts.size()) / (float(Time.get_ticks_msec() - t0) / 1000.0))
	print("BENCH_DONE")
	quit(0)

func _gfx() -> void:                                                          # режим mode=gfx: кадры корпуса крупным планом, затем полёт по фазам упрощений
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	DirAccess.make_dir_recursive_absolute(out)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)             # снять потолок 60 Гц: видно реальное время кадра
	main.ui._show_state("hud")
	main.start_t = 3600.0
	main.racing = true
	Engine.time_scale = 1.0
	var ship: RigidBody3D = main.ship
	ship.freeze = true; ship.collision_layer = 0
	var base := Vector3(0.0, main.START_ALT + 40.0, 0.0)
	ship.global_transform = Transform3D(Basis.IDENTITY, base)
	main.hold_alt = base.y
	for b in main.bots: ((b as Dictionary)["rb"] as RigidBody3D).visible = false   # замер стоимости корабля игрока и мира
	while Engine.get_process_frames() < 100: await process_frame
	main.ui_shot = "hatchcam"; main.cc_on = true; main.cc_fov = 70.0
	main.cc_tf = Transform3D(Basis.IDENTITY, base + Vector3(30, 12, 66)).looking_at(base + Vector3(0, 2, -14), Vector3.UP)   # борт корпуса вблизи
	main.ui.visible = false
	for i in 8: await process_frame
	await _shot("gfx_hull_full")
	main.set_gfx_hull_detail(false)
	for i in 8: await process_frame
	await _shot("gfx_hull_simpl")
	main.set_gfx_hull_detail(true)
	main.cc_on = false; main.ui_shot = ""; main.ui.visible = true
	var phases := [["A: всё как сейчас", {}], ["B: корпус упрощён", {"gfx_hull_detail": false}], ["C: без интерьера", {"gfx_interior": false}], ["D: без теней", {"gfx_shadows": false}], ["E: моторы статичные", {"gfx_engine_anim": false}], ["F: рельеф однотонный", {"gfx_terrain_textures": false}], ["G: небо простое", {"gfx_sky_clouds": false}], ["H: всё упрощено", {"gfx_hull_detail": false, "gfx_interior": false, "gfx_shadows": false, "gfx_engine_anim": false, "gfx_terrain_textures": false, "gfx_sky_clouds": false}]]
	for ph in phases.size():
		var ch: Dictionary = phases[ph][1]
		main.set_gfx_hull_detail(bool(ch.get("gfx_hull_detail", true)))
		main.set_gfx_interior(bool(ch.get("gfx_interior", true)))
		main.set_gfx_engine_anim(bool(ch.get("gfx_engine_anim", true)))
		main.set_gfx_shadows(bool(ch.get("gfx_shadows", true)))
		main.set_gfx_terrain_textures(bool(ch.get("gfx_terrain_textures", true)))
		main.set_gfx_sky_clouds(bool(ch.get("gfx_sky_clouds", true)))
		for i in 4: await process_frame
		var dts: Array[float] = []; var dcs: Array[float] = []
		var ts := Time.get_ticks_msec()
		while Time.get_ticks_msec() - ts < 8000:
			await process_frame
			dts.append(root.get_process_delta_time()); dcs.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		dts.sort(); dcs.sort()
		var slow := 0
		for d in dts: if d > 0.033: slow += 1
		print("GFX %s | fps=%.1f  кадр p50=%.1f p95=%.1f p99=%.1f мс  >33мс=%d/%d  draw_calls=%d" % [phases[ph][0], float(dts.size()) / 8.0, dts[dts.size() / 2] * 1000.0, dts[int(dts.size() * 0.95)] * 1000.0, dts[int(dts.size() * 0.99)] * 1000.0, slow, dts.size(), int(dcs[dcs.size() / 2])])
		if phases[ph][0].begins_with("F"): await _shot("phase_flat_terrain")
		elif phases[ph][0].begins_with("G"): await _shot("phase_simple_sky")
	print("GFX_DONE")
	quit(0)

func _run() -> void:
	var bi := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="): out = a.substr(4)
		if a.begins_with("bot="): bi = int(a.substr(4))
	var margs := " ".join(OS.get_cmdline_user_args())
	if margs.contains("mode=diag"): await _diag(); return
	if margs.contains("mode=bench"): await _bench(); return
	if margs.contains("mode=gfx"): await _gfx(); return
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	main.ui._show_state("hud")
	main.start_t = 3600.0                                                   # боты не стартуют
	main.racing = false
	main.ui.visible = false
	var ship: RigidBody3D = main.ship
	ship.freeze = true; ship.collision_layer = 0
	ship.visible = false                                              # корабль игрока стоит в точке камеры
	var cam: Camera3D = main.cam
	var base: Vector3 = Vector3(0.0, main.START_ALT + 40.0, 0.0)
	ship.global_transform = Transform3D(Basis.IDENTITY, base)
	main.hold_alt = base.y
	while Engine.get_process_frames() < 100: await process_frame               # у режима «hatchcam» свои выходы на 20-м и 60-м кадрах движка — включаем его позже
	main.ui_shot = "hatchcam"; main.cc_on = true
	for i in 10: await process_frame
	var bot: RigidBody3D = (main.bots[bi] as Dictionary)["rb"]
	bot.freeze = true; bot.collision_layer = 0
	for b in main.bots:
		var rb: RigidBody3D = (b as Dictionary)["rb"]
		rb.visible = rb == bot
	var n_lod := 0; var n_full := 0; var t1 := ""
	for b in main.bots:
		var L: Dictionary = (b as Dictionary).get("lod", {})
		if L.is_empty(): continue
		n_lod += 1
		n_full += (L["full"] as Array).size()
		if t1 == "": t1 = " meshes=%d full=%d t1=%.0f" % [(L["nodes"] as Array).size(), (L["full"] as Array).size(), float(L["t1"])]
	print("LOD bots_with_lod=", n_lod, "/", main.bots.size(), t1, " cam=", cam.global_position.snappedf(1.0))
	var fwd := Vector3(0, 0, -1)
	var right := Vector3(1, 0, 0)
	var eye := base
	# 1) одинаковые кадры: полная модель и дальнейшая, сзади (двигатели в кадре)
	for d in [700.0, 1200.0, 300.0, 150.0]:
		await _pair(bot, eye, fwd, d, cam, "d%d" % int(d))
	# 2) тот же кадр сбоку-сзади: силуэт и краска
	var fwd2 := (Vector3(0.75, 0.0, -0.66)).normalized()
	for d in [700.0, 250.0]:
		await _pair(bot, eye, fwd2, d, cam, "side%d" % int(d))
	# 3) настоящий порог: логика игры (_lod_update), бот в 2 м по обе стороны границы
	for b in main.bots:
		var L: Dictionary = (b as Dictionary).get("lod", {})
		if L.is_empty(): continue
		L["t1"] = 700.0
	var L0: Dictionary = (main.bots[bi] as Dictionary)["lod"]
	L0["lvl"] = 0
	for n in (L0["full"] as Array): if is_instance_valid(n): (n as MeshInstance3D).visible = true
	for n in (L0["nodes"] as Array): (n as MeshInstance3D).visible = false
	for d in [699.0, 701.0, 640.0, 620.0]:                                           # 699: полная; 701: дальнейшая; 640: ещё дальнейшая (гистерезис до 630); 620: снова полная
		_place(bot, eye, fwd, d, cam)
		for i in 4: await process_frame
		await _shot("sw_%d" % int(d))
		print("SWITCH d=%.0f lvl=%d" % [d, _lvl(main.bots[bi])])
	# 4) отрисовки: все соперники в кадре на 900 м, полная модель против дальнейшей
	for i in main.bots.size():
		var rb: RigidBody3D = (main.bots[i] as Dictionary)["rb"]
		rb.visible = true
		var p: Vector3 = eye + (fwd + right * ((float(i) - 5.0) * 0.16)).normalized() * 900.0
		rb.global_transform = Transform3D(Basis.looking_at(-fwd, Vector3.UP), p)
	for lvl in [0, 1]:
		_force(lvl)
		var dc := 0
		for i in 16:
			await process_frame
			if i >= 8: dc += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		print("DRAWS all_bots lvl=", lvl, " draw_calls=", dc / 8)
	for b in main.bots: ((b as Dictionary)["rb"] as RigidBody3D).visible = false
	for i in 12: await process_frame
	print("DRAWS no_bots draw_calls=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	print("SHIPLOD_CHECK_DONE")
	quit(0)
