extends SceneTree

# Проверка дальнего поля: прямоугольная область рельефа (охват трассы, срезок и тупиков + запас) и четыре плоскости
# за её границей — статичные, без отверстий, не зависят от корабля.
# godot --path . --windowed --resolution 1600x900 --script res://region_edge_probe.gd -- uishot=edge [track_mode=STATIC] [out=/tmp/edge]

var out := "/tmp/edge"
var main
var ship: RigidBody3D
var ring: MeshInstance3D

func _init() -> void:
	call_deferred("_run")

func _shot(tag: String) -> void:
	if ship != null:                                                           # корабль под камерой: коллизии стримятся по нему, как в игре
		ship.freeze = true; ship.collision_layer = 0; ship.collision_mask = 0
		ship.global_transform = Transform3D(Basis.IDENTITY, main.cc_tf.origin + Vector3(0, -30.0, 0))
		ship.linear_velocity = Vector3.ZERO; ship.angular_velocity = Vector3.ZERO
	for i in 30: await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_png("%s/%s.png" % [out, tag])
	print("SHOT ", tag, " ship=", ship.global_position if ship != null else null)

func _old_ring(on: bool) -> void:                                            # «было»: кольцо, следовавшее за кораблём с дырой 26 км, — для сравнения в том же кадре
	if not on:
		if ring != null: ring.queue_free(); ring = null
		return
	ring = MeshInstance3D.new()
	var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 64:
		var a0 := TAU * float(i) / 64.0; var a1 := TAU * float(i + 1) / 64.0
		var i0 := Vector3(cos(a0) * 26000.0, 0.0, sin(a0) * 26000.0); var i1 := Vector3(cos(a1) * 26000.0, 0.0, sin(a1) * 26000.0)
		var o0 := Vector3(cos(a0) * 300000.0, 0.0, sin(a0) * 300000.0); var o1 := Vector3(cos(a1) * 300000.0, 0.0, sin(a1) * 300000.0)
		for v in [i0, o0, o1, i0, o1, i1]:
			st.set_normal(Vector3.UP); st.add_vertex(v)
	ring.mesh = st.commit(); ring.material_override = main.terr_mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = Vector3(main.cc_tf.origin.x, 5500.0, main.cc_tf.origin.z)
	main.add_child(ring)

func _ground(x: float, z: float) -> float:                                   # высота земли по физике (луч вниз по слою рельефа)
	await physics_frame
	var hit: Dictionary = main.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 9000.0, z), Vector3(x, -500.0, z), 1))
	return float(hit["position"].y) if not hit.is_empty() else NAN

func _tf(pos: Vector3, look: Vector3) -> Transform3D:
	return Transform3D(Basis.IDENTITY, pos).looking_at(look, Vector3.UP)

func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="): out = a.substr(4)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	var cam: Camera3D = main.cam
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500 or Engine.get_process_frames() < 80: await process_frame
	main.ui_shot = "hatchcam"
	main.cc_fov = cam.fov
	main.cc_on = true
	main.ui.visible = false
	main.start_t = 60.0
	ship = main.ship
	ship.visible = false
	var rt = main.static_runtime
	if rt == null:                                                            # Generated: дальнего поля нет (рельеф — плитки вокруг корабля); проверяем только запуск
		for i in 120: await process_frame
		print("GEN far_field=", main.plateau_plane, " chunks=", main.chunks.size())
		var g0: Array = main._track_at(0.0)
		main.cc_tf = _tf(Vector3(g0[0].x, 6300.0, g0[0].y), Vector3(g0[0].x - 30000.0, 5400.0, g0[0].y + 3000.0))
		await _shot("gen_west")
		print("EDGE_DONE")
		quit(0)
		return
	var reg: Rect2 = rt.region_rect
	# целостность области: каждая клетка 2 км — либо выпеченный чанк, либо ровная клетка заполнения; снаружи плоскости
	var cells := int(ceil(reg.size.x / 2000.0)) * int(ceil(reg.size.y / 2000.0))
	var baked_in := 0; var baked_out := 0
	for key in rt.collision_files.keys():
		if reg.has_point(Vector2(key) * 2000.0): baked_in += 1
		else: baked_out += 1
	print("REGION ", reg, " cells=", cells, " baked_in=", baked_in, " baked_out=", baked_out, " flat=", rt.flat_cells.size(), " covered=", baked_in + rt.flat_cells.size() == cells)
	var arrays: Array = rt.fill_mesh.mesh.surface_get_arrays(0)
	var va: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var nrm := (va[1] - va[0]).cross(va[2] - va[0])
	print("FILL verts=", va.size(), " first_triangle_normal=", nrm, " planes_aabb=", main.plateau_plane.get_aabb())
	var x1 := reg.end.x; var z1 := reg.end.y
	var tp: Array = main._track_at(30000.0)
	var fl: float = main.height(tp[0].x, tp[0].y)
	var tp2: Array = main._track_at(38000.0)
	print("TRACK30 pos=", tp[0], " floor=", fl)
	# 1) из каньона: вид вдоль — над каньоном ничего нет
	main.cc_tf = _tf(Vector3(tp[0].x, fl + 950.0, tp[0].y), Vector3(tp2[0].x, main.height(tp2[0].x, tp2[0].y) + 800.0, tp2[0].y))
	await _shot("canyon_horizon")
	print("GROUND canyon_floor=", await _ground(tp[0].x, tp[0].y), " analytic=", fl)
	# 2) над плато у трассы: земля до горизонта
	main.cc_tf = _tf(Vector3(tp[0].x, 6300.0, tp[0].y), Vector3(tp[0].x + 9000.0, 4800.0, tp[0].y + 22000.0))
	await _shot("above_region")
	_old_ring(true)                                                          # «было»: у края дыры кольца (26 км) против края выпечки (25 км) — щель в пустоту
	await _shot("above_region_before")
	_old_ring(false)
	# 2b) с самой восточной точки трассы, поднявшись над плато (5,9 км), на восток: ближайшая граница области в 25 км
	var ex := -INF; var ep := Vector2.ZERO
	for p in main.trk_pts:
		if p.x > ex: ex = p.x; ep = p
	main.cc_tf = _tf(Vector3(ep.x, 5900.0, ep.y), Vector3(ep.x + 30000.0, 5600.0, ep.y))
	await _shot("east_edge")
	_old_ring(true)
	await _shot("east_edge_before")
	_old_ring(false)
	print("EAST point=", ep, " region_edge_dist=", x1 - ep.x)
	# 3) у восточной границы области с высоты: стык области и плоскости
	main.cc_tf = _tf(Vector3(x1 + 2200.0, 6700.0, tp[0].y), Vector3(x1 - 5000.0, 5400.0, tp[0].y))
	await _shot("edge_from_above")
	var kin := Vector2i(int(floor((x1 - 1000.0) / 2000.0)), int(floor(tp[0].y / 2000.0)))
	var kout := Vector2i(int(floor((x1 + 1000.0) / 2000.0)), int(floor(tp[0].y / 2000.0)))
	print("GROUND edge inside x=", x1 - 1000.0, " key=", kin, " flat=", rt.flat_cells.has(kin), " y=", await _ground(x1 - 1000.0, tp[0].y), " | outside x=", x1 + 1000.0, " key=", kout, " y=", await _ground(x1 + 1000.0, tp[0].y))
	# 4) угол области с высоты: сходятся область и две плоскости
	main.cc_tf = _tf(Vector3(x1 + 3000.0, 6700.0, z1 + 3000.0), Vector3(x1 - 4000.0, 5500.0, z1 - 4000.0))
	await _shot("corner_from_above")
	# 5) за границей области (30 км) — под ногами плоскость
	main.cc_tf = _tf(Vector3(x1 + 30000.0, 6700.0, tp[0].y), Vector3(x1 + 24000.0, 5300.0, tp[0].y))
	await _shot("far_out_down")
	print("GROUND plane 30km out y=", await _ground(x1 + 30000.0, tp[0].y))
	# 5b) стыки вблизи, узкий угол обзора (25°), с высоты 80 м в 1,5 км: щелей быть не должно — ровная клетка/плоскость и выпеченный чанк/ровная клетка
	main.cc_fov = 25.0
	main.cc_tf = _tf(Vector3(x1 + 1500.0, 5580.0, tp[0].y), Vector3(x1, 5500.0, tp[0].y))
	await _shot("seam_fill_plane")
	var seam := Vector2.INF; var nb := Vector2.ZERO
	for key in rt.flat_cells.keys():
		for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if rt.collision_files.has(key + off): seam = Vector2(key); nb = Vector2(off); break
		if seam != Vector2.INF: break
	if seam != Vector2.INF:
		var mid := Vector2(seam.x * 2000.0 + 1000.0, seam.y * 2000.0 + (2000.0 if nb.y > 0.0 else 0.0))
		if nb.x != 0.0: mid = Vector2(seam.x * 2000.0 + (2000.0 if nb.x > 0.0 else 0.0), seam.y * 2000.0 + 1000.0)
		var tdir := nb.normalized()
		main.cc_tf = _tf(Vector3(mid.x + tdir.x * 1500.0, 5580.0, mid.y + tdir.y * 1500.0), Vector3(mid.x, 5500.0, mid.y))
		await _shot("seam_baked_fill")
		print("SEAM baked/fill at ", mid, " neighbour=", nb)
	main.cc_fov = cam.fov
	# 6) вдоль трассы со старта с 6,2 км: далёкие участки каньона — настоящий рельеф (то же место с прежним кольцом — «было»)
	var t0p: Array = main._track_at(0.0); var tfar: Array = main._track_at(60000.0)
	main.cc_tf = _tf(Vector3(t0p[0].x, 6200.0, t0p[0].y), Vector3(tfar[0].x, 4800.0, tfar[0].y))
	await _shot("along_track")
	_old_ring(true)
	await _shot("along_track_before")
	_old_ring(false)
	# 7) строго вверх и тот же кадр без плоскостей: небо не отличается
	main.cc_tf = _tf(Vector3(tp[0].x, fl + 400.0, tp[0].y), Vector3(tp[0].x, 50000.0, tp[0].y))
	await _shot("straight_up")
	main.plateau_plane.visible = false
	await _shot("straight_up_noplane")
	main.plateau_plane.visible = true
	print("EDGE_DONE")
	quit(0)
