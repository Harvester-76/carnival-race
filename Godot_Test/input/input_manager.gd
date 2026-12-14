class_name InputManager
extends RefCounted
## Менеджер ввода: опрашивает зарегистрированные контроллеры, складывает их
## снимки в канонических каналах и собирает итоговую команду управления.
## Свой контроллер — наследник InputController, добавленный через register().

var tune
var cfg: Dictionary
var keyboard
var gamepad
var controllers: Array = []
var hold_t := {}                                                            # орган -> время удержания цифровой кнопки, с
var log_event: Callable

func _init(tune_ref, cfg_ref: Dictionary, keybind: Array, padbind: Array, log_ev: Callable = Callable()) -> void:
	tune = tune_ref
	cfg = cfg_ref
	log_event = log_ev
	keyboard = preload("res://input/keyboard_controller.gd").new(keybind)
	gamepad = preload("res://input/gamepad_controller.gd").new(padbind, tune_ref)
	controllers = [keyboard, gamepad]

func register(ctrl) -> void:
	controllers.append(ctrl)

func load_config(cf) -> void:
	for c in controllers: c.load_config(cf)

func save_config(cf) -> void:
	for c in controllers: c.save_config(cf)

func apply_keys() -> void:
	keyboard.apply_input_map()
	gamepad.apply_input_map()

func handle_event(e: InputEvent) -> void:
	for c in controllers: c.handle_event(e)

func setup_input_map() -> void:
	if InputMap.has_action("cam"): return                     # после перезагрузки сцены действия уже есть
	var kb: Dictionary = keyboard.keys
	var m := {"cam": kb["cam"], "grav": kb["grav"], "assist": kb["assist"], "motors": kb["motors"], "detach": kb["detach"], "boom": kb["boom"], "reset": kb["reset"], "unstick": kb["unstick"], "interior": kb["interior"], "lights": kb["lights"], "scheme": KEY_F2, "menu": KEY_ESCAPE, "tech": KEY_F6, "mark": KEY_F5, "help": KEY_F1}
	for a in m:
		InputMap.add_action(a)
		var ev := InputEventKey.new(); ev.physical_keycode = m[a]; InputMap.action_add_event(a, ev)
	var jb := {"cam": JOY_BUTTON_RIGHT_STICK, "scheme": JOY_BUTTON_Y, "assist": JOY_BUTTON_A, "motors": JOY_BUTTON_DPAD_RIGHT, "detach": JOY_BUTTON_X, "interior": JOY_BUTTON_BACK, "lights": JOY_BUTTON_DPAD_LEFT, "menu": JOY_BUTTON_LEFT_STICK, "mark": JOY_BUTTON_B}
	for a in jb:
		var ev := InputEventJoypadButton.new(); ev.button_index = jb[a]; InputMap.action_add_event(a, ev)
	gamepad.apply_input_map()
	var evs := InputEventJoypadButton.new(); evs.button_index = JOY_BUTTON_START; InputMap.action_add_event("menu", evs)      # Start = пауза
	for pr in [["ui_accept", JOY_BUTTON_A], ["ui_cancel", JOY_BUTTON_B]]:                          # A = подтвердить, B = назад
		var evx := InputEventJoypadButton.new(); evx.button_index = pr[1]; InputMap.action_add_event(pr[0], evx)

func read_controls(dt: float, ctx: Dictionary) -> Dictionary:
	var c := {"thr": 0.0, "lift": 0.0, "gyro": Vector3.ZERO, "tr": Vector3.ZERO, "shl": Vector3.ZERO, "shr": Vector3.ZERO, "boost": 0.0, "look": Vector2.ZERO}
	var stuck: Array = keyboard.unstick()
	if log_event.is_valid():
		for kc in stuck: log_event.call("UNSTICK key=%d: опрос видел зажатой, событий не было" % int(kc))
	if bool(ctx.get("speedtest_active", false)): c["thr"] = 1.0; return c
	var sum_lift := 0.0
	var sum_gyro := Vector3.ZERO
	var sum_sh := Vector3.ZERO
	var thr_btn := 0.0
	var boost_btn := 0.0
	var thr_axis := 0.0
	var boost_axis := 0.0
	var gyro_axis := Vector3.ZERO
	var tr_extra := Vector3.ZERO
	var shl_extra := Vector3.ZERO
	var shr_extra := Vector3.ZERO
	var lift_extra := 0.0
	var look := Vector2.ZERO
	for ctrl in controllers:
		if not ctrl.available(): continue
		var s: Dictionary = ctrl.poll(dt, ctx)
		sum_lift += float(s.lift)
		sum_gyro += s.gyro
		sum_sh += s.sh
		thr_btn = maxf(thr_btn, float(s.thr_btn))
		boost_btn = maxf(boost_btn, float(s.boost_btn))
		thr_axis = clampf(thr_axis + float(s.thr_axis), 0.0, 1.0)
		boost_axis = clampf(boost_axis + float(s.boost_axis), 0.0, 1.0)
		gyro_axis += s.gyro_axis
		tr_extra += s.tr_extra
		shl_extra += s.shl_extra
		shr_extra += s.shr_extra
		lift_extra += float(s.lift_extra)
		look += s.look
	var held := func(organ: String, on: bool) -> float:      # кнопка: усилие по времени удержания
		hold_t[organ] = (float(hold_t.get(organ, 0.0)) + dt) if on else 0.0
		return tune.effort(organ, float(hold_t[organ]) / tune.time_of(organ)) if on else 0.0
	var stk := func(organ: String, x: float) -> float:       # стик/курок: усилие по отклонению
		return signf(x) * tune.effort(organ, absf(x))
	var sh: Vector3 = sum_sh.normalized() * float(held.call("shunt", sum_sh.length() > 0.0))
	var boost: float = maxf(float(held.call("boost", boost_btn > 0.0)), float(stk.call("boost", clampf(boost_axis, 0.0, 1.0))))
	var thr_v: float = maxf(float(held.call("thr", thr_btn > 0.0)), float(stk.call("thr", clampf(thr_axis, 0.0, 1.0))))
	var shl: Vector3 = sh + shl_extra
	var shr: Vector3 = sh + shr_extra
	var tr: Vector3 = sh + tr_extra
	var gyro: Vector3 = sum_gyro
	c["thr"] = thr_v; c["lift"] = clampf(sum_lift + lift_extra, -1.0, 1.0); c["boost"] = boost
	var gcl := Vector3.ZERO
	var gnames := ["pitch", "yaw", "roll"]
	for i in 3:                                              # кнопки (2 состояния): усилие по времени удержания; стик уже пересчитан по отклонению
		var kv := clampf(gyro[i], -1.0, 1.0)
		gcl[i] = clampf(signf(kv) * float(held.call(gnames[i], absf(kv) > 0.0)) + gyro_axis[i], -1.0, 1.0)
	c["gyro"] = gcl
	c["shl"] = shl.limit_length(1.0); c["shr"] = shr.limit_length(1.0); c["tr"] = tr.limit_length(1.0)
	c["look"] = look.limit_length(1.0)
	return c
