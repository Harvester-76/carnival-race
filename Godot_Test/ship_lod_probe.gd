extends SceneTree

# Исследование LOD кораблей соперников:
#   ... --script res://ship_lod_probe.gd -- uishot=shiplo d=pix out=/tmp/shiplo        — таблица «расстояние -> пиксели», перепись частей бота, кадры-образцы
#   ... -- soak soakv=2500 soakmax=75 hide_m=8000                                       — полёт-замер FPS, боты дальше hide_m скрыты (0 = все видны)

var out := "/tmp/shiplo"
var main

func _init() -> void:
	call_deferred("_run")

func _shot(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_png("%s/%s.png" % [out, tag])

func _tf(pos: Vector3, look: Vector3) -> Transform3D:
	return Transform3D(Basis.IDENTITY, pos).looking_at(look, Vector3.UP)

func _pixel_bbox(bot: RigidBody3D, cam: Camera3D) -> Dictionary:
	var aabb: AABB = main.hull_aabb
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var ok := true
	for i in 8:
		var c := Vector3((i & 1) * aabb.size.x - aabb.position.x, ((i >> 1) & 1) * aabb.size.y - aabb.position.y, ((i >> 2) & 1) * aabb.size.z - aabb.position.z)
		var w: Vector3 = bot.global_transform * (c + aabb.position)
		if cam.is_position_behind(w): ok = false
		var s: Vector2 = cam.unproject_position(w)
		lo = lo.min(s); hi = hi.max(s)
	return {"ok": ok, "w": hi.x - lo.x, "h": hi.y - lo.y, "area": (hi.x - lo.x) * (hi.y - lo.y)}

func _census(bot: RigidBody3D) -> Dictionary:
	var meshes := 0
	var surfaces := 0
	var halos := 0
	var tris := 0
	for n in bot.get_children():
		if n is MeshInstance3D and n.visible and not n.is_queued_for_deletion():
			meshes += 1
			var m: Mesh = (n as MeshInstance3D).mesh
			if m != null:
				surfaces += m.get_surface_count()
				if m is ArrayMesh or m is PrimitiveMesh:
					for k in m.get_surface_count():
						var arr: Array = m.surface_get_arrays(k)
						var va: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
						var ia: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
						tris += (ia.size() if ia != null else va.size()) / 3
	return {"meshes": meshes, "surfaces": surfaces, "tris": tris, "halos": halos}

func _run() -> void:
	var mode := "pix"
	var hide_m := 0.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="): out = a.substr(4)
		if a.begins_with("d="): mode = a.substr(2)
		if a.begins_with("hide_m="): hide_m = float(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	if mode == "hide":
		# полёт-замер: как в soak, но боты дальше hide_m скрыты (видимость обновляется каждый кадр)
		var t := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t < 78000:
			await process_frame
			if hide_m <= 0.0: continue
			var pp: Vector3 = main.ship.global_position
			for b in main.bots:
				var rb: RigidBody3D = (b as Dictionary)["rb"]
				rb.visible = rb.global_position.distance_to(pp) <= hide_m
		print("HIDE_DONE hide_m=", hide_m)
		quit(0)
		return
	# --- таблица пикселей ---
	var cam: Camera3D = main.cam
	main.ui._show_state("hud")
	main.start_t = 3600.0                                                   # боты не стартуют, пока идёт обмер
	main.racing = false
	main.ui.visible = false
	var ship: RigidBody3D = main.ship
	ship.freeze = true; ship.collision_layer = 0
	ship.global_transform = Transform3D(Basis.IDENTITY, Vector3(0.0, main.START_ALT + 40.0, 0.0))
	main.hold_alt = ship.global_position.y
	var bot: RigidBody3D = (main.bots[0] as Dictionary)["rb"]
	bot.freeze = true; bot.collision_layer = 0
	for i in 30: await process_frame
	print("CENSUS bot0=", _census(bot))
	var tris_one: int = _census(bot)["tris"]
	var meshes_one: int = _census(bot)["meshes"]
	var surfaces_one: int = _census(bot)["surfaces"]
	# изолированная стоимость отрисовки одного бота: draw calls без ботов / с одним ботом вблизи
	for b in main.bots: ((b as Dictionary)["rb"] as RigidBody3D).visible = false
	bot.visible = false
	bot.global_transform = Transform3D(Basis.IDENTITY, ship.global_position + Vector3(0.0, 0.0, -60.0))
	for i in 12: await process_frame
	var dc_none: int = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	bot.visible = true
	for i in 12: await process_frame
	var dc_one: int = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	print("CENSUS bots=", main.bots.size(), " tris_per_bot=", tris_one, " meshes_per_bot=", meshes_one, " surfaces_per_bot=", surfaces_one, " draw_calls: none=", dc_none, " one_close=", dc_one, " per_bot≈", dc_one - dc_none)
	var dists := [150.0, 250.0, 400.0, 600.0, 900.0, 1300.0, 2000.0, 3000.0, 4500.0, 6500.0, 9000.0, 13000.0, 18000.0, 25000.0]
	var shots := {300.0: "d300", 1000.0: "d1000", 3000.0: "d3000", 8000.0: "d8000", 20000.0: "d20000"}
	var ahead: Vector3 = -ship.global_transform.basis.z
	var base := ship.global_position
	var right := ship.global_transform.basis.x
	for b in main.bots:
		var rb: RigidBody3D = (b as Dictionary)["rb"]
		rb.visible = rb == bot                                                  # в кадре только подопытный бот
	for d in dists:
		var p: Vector3 = base + ahead * d
		p.y = maxf(p.y, main.height(p.x, p.z) + 120.0)
		bot.global_transform = Transform3D(Basis.looking_at((base - p).normalized(), Vector3.UP), p)
		cam.global_transform = _tf(base + right * 8.0 + Vector3.UP * 6.0, bot.global_position)
		var eye: Vector3 = base + right * 8.0 + Vector3.UP * 6.0
		var d_eye: float = eye.distance_to(bot.global_position)
		for i in 6: await process_frame
		var px := _pixel_bbox(bot, cam)
		print("PX d=%.0f d_eye=%.0f  bbox=%.0fx%.0f  area=%.0f px  (%.3f%% экрана)  угл.размер=%.2f°" % [d, d_eye, px["w"], px["h"], px["area"], 100.0 * px["area"] / 1440000.0, rad_to_deg(2.0 * atan(6.0 / d_eye))])
		if shots.has(d):
			await _shot(shots[d])
	print("PIX_DONE")
	quit(0)
