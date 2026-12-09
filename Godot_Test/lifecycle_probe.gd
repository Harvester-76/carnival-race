extends SceneTree

# Проверка жизненного цикла сцены: пауза → возврат в игру (не должно отбрасывать корабль), музыка при выходе в меню,
# перезагрузка сцены (ошибки Jolt «body1 is null», работа контактов после перезагрузки).
# godot --path . --windowed --resolution 1280x720 --script res://lifecycle_probe.gd -- uishot=lifecycle part=pause|pause_ground|music|reload [from=menu|race]

var part := "pause"
var from := "menu"
var main

func _init() -> void:
	call_deferred("_run")

func _logv(tag: String) -> void:
	var s: RigidBody3D = main.ship
	print(tag, " frame=", main.frame, " ts=", Engine.time_scale, " v=", s.linear_velocity.snappedf(0.01), " |v|=%.2f" % s.linear_velocity.length(), " w=", s.angular_velocity.snappedf(0.001), " y=%.2f" % s.global_position.y, " contacts=", s.get_contact_count(), " state=", main.ui.state)

func _race_on() -> void:                                                    # гонка без вступления (как в штатных FLOW-проверках main.gd)
	main.ui._show_state("hud"); main.start_t = 0.0; main.racing = true; Engine.time_scale = 1.0

func _thr(on: bool) -> void:                                                # удерживать клавишу газа
	var ev := InputEventKey.new(); ev.physical_keycode = int(main.keys["thr"]); ev.pressed = on
	Input.parse_input_event(ev)

func _contacts_report(tag: String) -> void:                                 # кто из тел с монитором контактов сейчас чего-то касается
	var found := 0
	for n in main.find_children("*", "RigidBody3D", true, false):
		var rb := n as RigidBody3D
		if rb.contact_monitor and rb.get_contact_count() > 0:
			found += 1
			var names: Array = []
			for b in rb.get_colliding_bodies(): names.append(b.name)
			print("CONTACTS ", tag, " body=", rb.name, " n=", rb.get_contact_count(), " with=", names, " pos=", rb.global_position.snappedf(1.0))
	print("CONTACTS ", tag, " bodies_in_contact=", found)

func _settle_contact(seconds: float) -> void:                               # посадить корабль на пол: без удержания высоты, только гравитация Jolt
	var s: RigidBody3D = main.ship
	var p := s.global_position
	main.gravity_on = false
	var bottom: float = (main.hull_aabb as AABB).position.y
	s.global_position = Vector3(p.x, main.height(p.x, p.z) - bottom + 3.0, p.z)
	s.linear_velocity = Vector3(0, -20, 0); s.angular_velocity = Vector3.ZERO
	for i in int(seconds * 60.0): await physics_frame

func _contact_check(tag: String) -> void:
	var s: RigidBody3D = main.ship
	var floor_y: float = main.height(s.global_position.x, s.global_position.z)
	print("CONTACT ", tag, " freeze=", s.freeze, " ship_y=%.2f floor_y=%.2f agl=%.2f contact_count=%d colliding=%s" % [s.global_position.y, floor_y, s.global_position.y - floor_y, s.get_contact_count(), str(s.get_colliding_bodies())])

func _boot() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""                                                        # отключить штатный uishot-прогон (выход на 70-м кадре)
	for i in 90: await process_frame

func _part_pause(ground: bool) -> void:
	_race_on()
	for b in main.bots: (b["rb"] as RigidBody3D).collision_layer = 0            # боты не задевают корабль игрока: сравнение прогонов чистое
	if ground: await _settle_contact(3.0)
	else:
		_thr(true)
		for i in 300:                                                       # 5 с полёта
			await physics_frame
			if i % 60 == 59: _logv("FLY")
	_logv("BEFORE")
	main.ui.open_pause()
	for i in 240:                                                            # 4 с паузы
		await physics_frame
		if i % 60 == 59: _logv("PAUSED")
	main.ui.close_pause()
	for i in 120:
		await physics_frame
		if i < 12 or i % 12 == 0: _logv("RESUMED")
	_thr(false)

func _part_music() -> void:
	main.ui._show_state("hud"); main.begin_intro()
	for i in 120: await process_frame
	print("MUSIC race: ", _music_state())
	main.ui._to_menu()
	for i in 300:
		await process_frame
		if i % 60 == 59: print("MUSIC menu frame ", i + 1, ": ", _music_state())
	print("MUSIC_END")

func _music_state() -> String:
	var m = main.music
	var out: String = "mode=" + str(m.mode) + " ts=" + str(Engine.time_scale)
	for i in 2:
		var p: AudioStreamPlayer = m.pl[i]
		out += " | pl%d file=%s playing=%s vol_db=%.1f stream_paused=%s" % [i, m.files[i], str(p.playing), p.volume_db, str(p.stream_paused)]
	return out

func _part_reload() -> void:
	var frozen_reload := from == "menu_frozen"
	_race_on()                                                            # в первой сцене: посадить корабль на пол и убедиться, что контакт виден
	await _settle_contact(3.0)
	_contact_check("scene1")
	if from == "race":
		main.gravity_on = true; main.hold_alt = main.ship.global_position.y + 800.0
		_thr(true)
		for i in 300: await physics_frame
	else:
		main.ui.open_menu()                                                 # как при запуске игры: меню поверх живого кадра
		for i in 120: await physics_frame
	_logv("BEFORE_RELOAD")
	_contacts_report("before")
	var old = main
	main.reload_title = "Перезапуск заезда" if from == "race" else "Возврат в главное меню"
	if not frozen_reload: Engine.time_scale = 1.0                          # так делают рестарт/старт заезда; menu_frozen — как reloadtest (time_scale остаётся 0)
	Engine.set_meta("skip_menu", true); main._reset()
	while true:
		await process_frame
		var cs = current_scene
		if cs != null and cs != old and cs.get("cam") != null: break
	main = current_scene
	main.ui_shot = ""
	print("RELOADED frame=", main.frame, " ts=", Engine.time_scale)
	if frozen_reload:
		for i in 240: await physics_frame                                  # 2 с заморозки после перезагрузки
		print("FROZEN_AFTER_RELOAD ts=", Engine.time_scale, " state=", main.ui.state)
	_race_on()
	await _settle_contact(3.0)
	_logv("AFTER_SETTLE")
	_contact_check("scene2")
	print("LIFECYCLE_DONE")

func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("part="): part = a.substr(5)
		if a.begins_with("from="): from = a.substr(5)
	await _boot()
	match part:
		"pause": await _part_pause(false)
		"pause_ground": await _part_pause(true)
		"music": await _part_music()
		"reload": await _part_reload()
	print("LIFECYCLE_DONE")
	quit(0)
