extends SceneTree

# Воспроизведение бага уровня сложности: выбрать «Турист» в меню → старт гонки → рестарт.
# godot --path . --windowed --resolution 1280x720 --script res://level_probe.gd -- uishot=levelprobe

var main
var steps: Array = []

func _init() -> void:
	call_deferred("_run")

func _file_level() -> String:
	var cf := ConfigFile.new()
	cf.load("user://controls.cfg")
	return str(cf.get_value("controls", "level", "?"))

func _logv(tag: String) -> void:
	print(tag, " mem_level=", main.cfg["level"], " (", main.LEVEL_NAMES[main._lvl()], ") file_level=", _file_level(), " assist=", main.assist, " scheme=", main.scheme, " state=", main.ui.state, " frame=", main.frame)

func _boot() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	while main.get("cam") == null: await process_frame
	main.ui_shot = ""
	for i in 90: await process_frame

func _run() -> void:
	await _boot()
	_logv("BOOT")
	if main.ui.state != "menu": main.ui.open_menu()
	while int(main.cfg["level"]) != 0: main.ui._change_level(1)          # выбрать «Турист», как в меню
	_logv("SELECTED")
	print("FILE_AFTER_SELECT level=", _file_level())
	main.ui.sel = 0
	main.ui._activate()                                                  # «Старт»
	var t0 := Time.get_ticks_msec()
	while main.ui.state != "hud" and Time.get_ticks_msec() - t0 < 30000: await process_frame
	main.start_t = 0.5                                                   # почти старт, без ожидания отсчёта
	for i in 30: await physics_frame
	_logv("RACE")
	main.ui._restart()                                                   # «Заново»: _reset -> _reload_game
	t0 = Time.get_ticks_msec()
	var old = main
	while Time.get_ticks_msec() - t0 < 45000:
		await process_frame
		var cs = current_scene
		if cs != null and cs != old and cs.get("cam") != null: break
	main = current_scene
	main.ui_shot = ""
	for i in 60: await process_frame
	_logv("RESTARTED")
	# ещё раз: меню поверх гонки и старт заезда (menu_over_race -> пересборка сцены)
	main.ui._to_menu()
	for i in 30: await process_frame
	_logv("MENU_OVER_RACE")
	if int(main.cfg["level"]) != 0:
		while int(main.cfg["level"]) != 0: main.ui._change_level(1)
	main.ui._activate()
	t0 = Time.get_ticks_msec()
	old = main
	while Time.get_ticks_msec() - t0 < 45000:
		await process_frame
		var cs = current_scene
		if cs != null and cs != old and cs.get("cam") != null: break
	main = current_scene
	main.ui_shot = ""
	for i in 60: await process_frame
	main.start_t = 0.5
	for i in 30: await physics_frame
	_logv("RESTART2")
	print("LEVEL_PROBE_DONE")
	quit(0)
