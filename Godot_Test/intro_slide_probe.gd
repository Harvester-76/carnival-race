extends SceneTree

# Подбор камер вступления: снимает варианты кадров каньона (начало катсцены) и общего плана решётки с опоздавшими,
# которые расставлены на заданный момент трека. Без самой катсцены: игра грузится с uishot=probe, камера закрепляется вручную.
# godot --path . --windowed --resolution 1600x900 --script res://intro_slide_probe.gd -- uishot=probe [out=/tmp/intro_probe] [part=all|grid|canyon]
# Кадры <out>/<имя>.png: p* — панорама, c* — кромка и небо, d* — снижение к решётке, g* — общий план решётки (с опоздавшими).

var out := "/tmp/intro_probe"
var main
var ship: RigidBody3D
var part := "all"

func _init() -> void:
	call_deferred("_run")

func _shot(tag: String) -> void:
	for i in 30: await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_png("%s/%s.png" % [out, tag])
	print("SHOT ", tag)

func _tf(s: float, lat: float, y: float, look: Vector3) -> Transform3D:           # камера в координатах трассы: отметка, сдвиг вправо от оси, высота, точка прицела
	var p: Array = main._track_at(s)
	var pos: Vector3 = Vector3(p[0].x, y, p[0].y) + Vector3(-p[1].y, 0.0, p[1].x) * lat
	pos.y = maxf(pos.y, main.height(pos.x, pos.z) + 15.0)
	return Transform3D(Basis.IDENTITY, pos).looking_at(look, Vector3.UP)

func _rim_pt(s: float, y: float) -> Vector3:                                     # точка на гребне стенки справа на отметке s
	var p: Array = main._track_at(s)
	return Vector3(p[0].x, y, p[0].y) + Vector3(-p[1].y, 0.0, p[1].x) * main._rim_dist(p)

func _grid_tf(a: float, rad: float, h: float) -> Transform3D:                    # облёт решётки: угол (как в _intro_cam), радиус, высота
	var c: Vector3 = main._grid_center()
	var f: Vector3 = main.intro_slide_geo["f"]; var r: Vector3 = f.cross(Vector3.UP).normalized() * -1.0
	return Transform3D(Basis.IDENTITY, c + (r * sin(a) - f * cos(a)) * rad + Vector3.UP * h).looking_at(c, Vector3.UP)

func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="): out = a.substr(4)
		elif a.begins_with("part="): part = a.substr(5)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""                                                            # штатной автосъёмки uishot (кадр 70) не нужно
	main.start_t = 60.0                                                         # «идёт отсчёт»: боты стоят в сетке (иначе _step_bots их запускает)
	ship = main.ship
	var cam: Camera3D = main.cam
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500 or Engine.get_process_frames() < 80: await process_frame
	main.ui_shot = "hatchcam"                                                    # камера закреплена вручную (cc_tf), как в hatchcam
	main.cc_fov = cam.fov
	main.cc_on = true
	main.ui.visible = false
	main._intro_slide_setup()
	var f: Vector3 = main.intro_slide_geo["f"]
	var grid: Vector3 = main._grid_center()
	var r5: float = main._rim_dist(main._track_at(5900.0))
	# панорама
	var cams: Array = [
		["p1_axis_5.6km_4300", _tf(5600.0, 0.0, 4300.0, grid + Vector3.UP * 900.0)],
		["p2_axis_7.5km_4600", _tf(7500.0, 0.0, 4600.0, grid + Vector3.UP * 2600.0)],
		["p3_left_4.5km_4000", _tf(4500.0, -0.25 * main._rim_dist(main._track_at(4500.0)), 4000.0, grid + Vector3.UP * 1200.0)],
		# кромка и небо
		["c1_lat35_4900_far6km", _tf(5900.0, 0.35 * r5, 4900.0, _rim_pt(11900.0, 5450.0))],
		["c2_lat20_5100_far5km", _tf(5900.0, 0.2 * r5, 5100.0, _rim_pt(10900.0, 5500.0))],
		["c3_lat50_4800_far4km", _tf(5900.0, 0.5 * r5, 4800.0, _rim_pt(9900.0, 5400.0))],
		# снижение к решётке (середина и конец варианта)
		["d1_mid", _tf(2100.0, 0.0, 2800.0, grid + f * 100.0)],
		["d2_mid_low", _tf(1750.0, 0.0, 2325.0, grid + Vector3.UP * 100.0)],
		["d2_end_low", _tf(900.0, 0.0, 2050.0, grid + Vector3.UP * 100.0)],
		["d3_side", _tf(2200.0, -0.3 * main._rim_dist(main._track_at(2200.0)), 2700.0, grid + f * 100.0)],
	]
	if part != "grid":
		for c in cams:
			main.cc_tf = c[1]
			await _shot(c[0])
	# общий план решётки с опоздавшими
	main._intro_late_place()
	var gs: Array = [["g4", -1.89, -1.49, 380.0, 300.0, 90.0, 55.0], ["g6", 2.5, 2.9, 480.0, 400.0, 110.0, 80.0], ["g7", 2.2, 2.6, 520.0, 430.0, 150.0, 100.0], ["g8", 2.9, 3.2, 460.0, 390.0, 90.0, 70.0], ["g9", 0.7, 1.0, 460.0, 380.0, 80.0, 60.0]]
	for g in gs:
		for u in [12.2, 12.7, 13.2]:
			var t: float = smoothstep(0.0, 1.0, (u - main.INTRO_SLIDE_T) / (13.757 - main.INTRO_SLIDE_T))
			main._intro_late_step(u)
			main.cc_tf = _grid_tf(lerpf(g[1], g[2], t), lerpf(g[3], g[4], t), lerpf(g[5], g[6], t))
			print("GRID ", g[0], " u=", u, " late_to_slot=", main._intro_late_dists())
			await _shot("%s_u%.1f" % [g[0], u])
	print("PROBE_DONE")
	quit(0)
