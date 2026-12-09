extends SceneTree

# Скос у кромки верхнего обрыва — варианты размера в самой игре, из одного запуска (Generated): камеры одни и те же,
# меняются только rim_share_* / rim_run_*; корабль заморожен и спрятан, плитки вокруг него строятся принудительно, интерфейс выключен.
# godot --path . --windowed --resolution 1600x900 --script res://terrain_ingame_ab.gd -- uishot=ab track_mode=GENERATED [out=/tmp/terrain_ingame_ab] [spots=34,30,249] [variants=off,old,big,huge]
# spots — отметки основной трассы в км. Вариант: off = ровный обрыв; old / big / huge = пресеты PRESETS; или четыре числа
# share_min:share_max:run_min:run_max. Кадры <out>/sNNN_<вид>_vK.png (K — номер варианта):
#   side — над осью трассы на 4200 м, взгляд на кромку ближней стены;  high — камера игрока на высоте 4100 м.

const RIM_ON := 1.6
const HIGH_Y := 4100.0
const SIDE_Y := 4200.0
const RIM_Y := 5490.0
const SETTLE := 45                                                         # кадров на успокоение теней и тумана перед кадром
const PRESETS := {"old": "0.15:0.6:0.2:0.42", "big": "0.3:0.9:0.22:0.46", "huge": "0.45:1.0:0.26:0.55"}
var out := "/tmp/terrain_ingame_ab"
var main
var ship: RigidBody3D

func _init() -> void:
	call_deferred("_run")

func _rebuild() -> void:                                                        # как _preload_chunks(), но вокруг текущего положения корабля
	for k in main.chunk_jobs.keys(): WorkerThreadPool.wait_for_task_completion(main.chunk_jobs[k])
	main.chunk_jobs.clear()
	main.chunk_mutex.lock(); main.chunk_data.clear(); main.chunk_mutex.unlock()
	for k in main.chunks.keys():
		main.chunks[k][0].queue_free()
		if main.chunks[k][1] != null: main.chunks[k][1].queue_free()
	main.chunks.clear()
	main.job_cap = 1000000
	main._update_chunks(0)
	for k in main.chunk_jobs.keys(): WorkerThreadPool.wait_for_task_completion(main.chunk_jobs[k])
	main.chunk_jobs.clear()
	main._update_chunks(100000)
	main.job_cap = 48

func _shot(tag: String) -> void:
	for i in SETTLE:
		if not ship.freeze: ship.freeze = true
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.save_png("%s/%s.png" % [out, tag])
	print("SHOT ", tag, " chunks=", main.chunks.size(), " t=", Time.get_ticks_msec())

func _hidden_at(tf_cam: Transform3D) -> void:                                 # камера закреплена, корабль спрятан под ним (вокруг него строятся плитки), без интерфейса
	main.ui.visible = false; ship.visible = false
	ship.freeze = true; ship.collision_layer = 0; ship.collision_mask = 0
	ship.global_transform = Transform3D(Basis.IDENTITY, tf_cam.origin + Vector3(0, -30.0, 0))
	ship.linear_velocity = Vector3.ZERO; ship.angular_velocity = Vector3.ZERO
	main.cc_tf = tf_cam

func _chase_tf(rel: Transform3D, tp: Array, y: float) -> Transform3D:         # камера игрока в том же положении относительно корабля, что на старте
	var stf := Transform3D(Basis.looking_at(Vector3(tp[1].x, 0.0, tp[1].y), Vector3.UP), Vector3(tp[0].x, y, tp[0].y))
	return stf * rel

func _side_tf(tp: Array) -> Transform3D:                                        # над осью трассы, взгляд на кромку ближайшей стены
	var p: Vector2 = tp[0]; var tg: Vector2 = tp[1]
	var best := 1e9; var best_pt := p
	for side_v in [-1.0, 1.0]:
		var side: float = side_v
		var nrm := Vector2(-tg.y, tg.x) * side
		var d := 100.0
		while d < 9000.0:
			var q: Vector2 = p + nrm * d
			if main.height(q.x, q.y) >= RIM_Y: break
			d += 25.0
		if d < best: best = d; best_pt = p + nrm * d
	var pos := Vector3(p.x, SIDE_Y, p.y)
	print("SIDE dist_to_rim=", best)
	return Transform3D(Basis.looking_at(Vector3(best_pt.x, 5350.0, best_pt.y) - pos, Vector3.UP), pos)

func _apply(v: String) -> void:                                                # пресет или share_min:share_max:run_min:run_max; off — ровный обрыв
	var spec: String = PRESETS.get(v, v)
	if v == "off":
		main.rim_round = 0.0
		return
	var p := spec.split(":")
	if p.size() != 4:
		push_error("bad variant '%s' (need off | preset | share_min:share_max:run_min:run_max)" % v)
		p = PRESETS["big"].split(":")
	main.rim_round = RIM_ON
	main.rim_share_min = float(p[0]); main.rim_share_max = float(p[1]); main.rim_run_min = float(p[2]); main.rim_run_max = float(p[3])
	main._ero_init()

func _rim_info(s: float, tp: Array, tag: String) -> void:
	var rn: float = main._rim_noise(s)
	var w: float = main._rim_geo(rn, 1.0).x                                    # заложение скоса в метрах (при 1 м на ед. dd)
	var run: float = lerpf(main.rim_run_min, main.rim_run_max, rn)
	print("SPOT ", tag, " s=%.1fkm x=%.0f z=%.0f rim_n=%.2f chamfer_h=%.0fm chamfer_w=%.0fm" % [s / 1000.0, tp[0].x, tp[0].y, rn, w / maxf(0.01, run * 1.5), w])

func _run() -> void:
	var spots: Array[float] = [34000.0, 30000.0, 249000.0]
	var variants: Array = ["off", "old", "big", "huge"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="): out = a.substr(4)
		elif a.begins_with("spots="):
			spots.clear()
			for s in a.substr(6).split(","): spots.append(float(s) * 1000.0)
		elif a.begins_with("variants="):
			variants.clear()
			for v in a.substr(9).split(","): variants.append(v)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""                                                            # штатной автосъёмки uishot (кадр 70) не нужно
	ship = main.ship
	var cam: Camera3D = main.cam
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500 or Engine.get_process_frames() < 80: await process_frame   # камера встаёт за кораблём
	var rel: Transform3D = ship.global_transform.affine_inverse() * cam.global_transform
	print("READY pf=", Engine.get_process_frames(), " cam_rel=", rel.origin, " cam_fwd=", -rel.basis.z, " fov=", cam.fov)
	main.ui_shot = "hatchcam"                                                    # дальше камера закреплена вручную (cc_tf), как в hatchcam
	main.cc_fov = cam.fov
	main.cc_on = true
	var t_all := Time.get_ticks_msec()
	for s in spots:
		var tp: Array = main._track_at(s)
		var high_tf := _chase_tf(rel, tp, HIGH_Y)
		_apply("big")                                                             # кромка для прицеливания камеры — как при пресете по умолчанию
		var side_tf := _side_tf(tp)                                             # одна на все варианты: цель — кромка при пресете по умолчанию
		for vi in variants.size():
			_apply(String(variants[vi]))
			_rim_info(s, tp, "v%d %s" % [vi, variants[vi]])
			_hidden_at(side_tf); _rebuild()
			await _shot("s%03d_side_v%d" % [int(s / 1000.0), vi])
			_hidden_at(high_tf)
			await _shot("s%03d_high_v%d" % [int(s / 1000.0), vi])
	print("AB_DONE ms=", Time.get_ticks_msec() - t_all)
	quit(0)
