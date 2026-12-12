extends SceneTree

# Баг «выбрал Турист — гонка Ветеран»: управление настоящими нажатиями клавиш по скину меню.
# godot --path . --windowed --resolution 1280x720 --script res://level_probe2.gd -- uishot=levelprobe2

var main
var pf := 0
var stage := 0
var t0 := 0

func _init() -> void:
	call_deferred("_run")

func _key(code: int, on: bool) -> void:
	var e := InputEventKey.new(); e.physical_keycode = code as Key; e.pressed = on
	Input.parse_input_event(e)

func _tap(code: int) -> void:
	_key(code, true)
	# отпускание в следующем кадре — просто запланировать
	var s := stage
	await process_frame
	await process_frame
	_key(code, false)
	await process_frame

func _file_level() -> String:
	var cf := ConfigFile.new()
	cf.load("user://controls.cfg")
	return str(cf.get_value("controls", "level", "?"))

func _logv(tag: String) -> void:
	print(tag, " mem=", main.cfg["level"], " (", main.LEVEL_NAMES[main._lvl()], ") file=", _file_level(), " sel=", main.ui.sel, " item=", String(main.ui.items[main.ui.sel].get("l", main.ui.items[main.ui.sel].get("t", "?"))), " state=", main.ui.state)

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	var t := Time.get_ticks_msec()
	while main.ui.state != "menu" and Time.get_ticks_msec() - t < 40000: await process_frame
	if main.ui.state != "menu": main.ui.open_menu()
	for i in 10: await process_frame
	_logv("MENU")
	# ВНИЗ на «Сложность» (второй пункт)
	await _tap(KEY_DOWN)
	for i in 10: await process_frame
	_logv("ON_LEVEL_ITEM")
	# ◀ три раза: 3 -> 0 (Турист)
	for i in 3:
		await _tap(KEY_LEFT)
		for k in 6: await process_frame
	_logv("AFTER_LEFTS")
	print("FILE_NOW=", _file_level())
	# ВВЕРХ на «Старт», Enter
	await _tap(KEY_UP)
	for k in 6: await process_frame
	_logv("ON_START")
	await _tap(KEY_ENTER)
	t = Time.get_ticks_msec()
	while main.ui.state != "hud" and Time.get_ticks_msec() - t < 30000: await process_frame
	main.start_t = 0.5
	for i in 20: await physics_frame
	_logv("RACE")
	# пауза (ESC), вниз на «Начать заново», Enter
	await _tap(KEY_ESCAPE)
	for k in 10: await process_frame
	_logv("PAUSED")
	await _tap(KEY_DOWN)
	for k in 6: await process_frame
	_logv("ON_RESTART")
	await _tap(KEY_ENTER)
	t = Time.get_ticks_msec()
	var old = main
	while Time.get_ticks_msec() - t < 45000:
		await process_frame
		var cs = current_scene
		if cs != null and cs != old and cs.get("cam") != null: break
	main = current_scene
	main.ui_shot = ""
	for i in 60: await process_frame
	_logv("RESTARTED")
	print("LEVEL_PROBE2_DONE")
	quit(0)
