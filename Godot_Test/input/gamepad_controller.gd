class_name GamepadController
extends "res://input/input_controller.gd"
## Геймпадный источник ввода: переназначение осей/кнопок, InputMap-действия,
## мёртвая зона, инверсии, две схемы раскладки и аналоговые каналы управления.

const C := preload("res://config/game_config.gd")

var bindings: Array
var pad := {}                                                               # id -> {t: "a"|"b", i: индекс, s: знак}
var pad_fake := {}                                                          # тест: подмена значений без живого геймпада
var tune

func _init(bindings_: Array, tune_ref) -> void:
	bindings = bindings_
	tune = tune_ref
	for pb in bindings: pad[pb[0]] = (pb[2] as Dictionary).duplicate()

func id() -> String: return "gamepad"
func available() -> bool: return Input.get_connected_joypads().size() > 0

func load_config(cf) -> void:
	for pb in bindings:
		pad[pb[0]] = (pb[2] as Dictionary).duplicate()
		if cf != null and cf.has_section_key("pad", pb[0]):
			var p := String(cf.get_value("pad", pb[0])).split(":")
			if p.size() == 3 and p[0] in ["a", "b"]: pad[pb[0]] = {"t": p[0], "i": int(p[1]), "s": int(p[2])}

func save_config(cf) -> void:
	for pb in bindings: cf.set_value("pad", pb[0], "%s:%d:%d" % [pad[pb[0]]["t"], pad[pb[0]]["i"], pad[pb[0]]["s"]])

func apply_input_map() -> void:                                             # кнопочные действия InputMap берут кнопки из pad
	for pb in bindings:
		if pb[3] != "b" or not InputMap.has_action(pb[0]): continue
		for ev in InputMap.action_get_events(pb[0]): if ev is InputEventJoypadButton: InputMap.action_erase_event(pb[0], ev)
		if pad[pb[0]]["t"] == "b":
			var e := InputEventJoypadButton.new(); e.button_index = int(pad[pb[0]]["i"]); InputMap.action_add_event(pb[0], e)

func pad_name(b: Dictionary) -> String:
	if b["t"] == "b": return C.PAD_BTN_NAMES[int(b["i"])] if int(b["i"]) < C.PAD_BTN_NAMES.size() else "кнопка %d" % int(b["i"])
	var i := int(b["i"]); var s := int(b["s"])
	match i:
		0: return "Л. стик ←" if s < 0 else "Л. стик →"
		1: return "Л. стик ↑" if s < 0 else "Л. стик ↓"
		2: return "П. стик ←" if s < 0 else "П. стик →"
		3: return "П. стик ↑" if s < 0 else "П. стик ↓"
		4: return "LT"
		5: return "RT"
	return "ось %d" % i

func _dzf(v: float, z: float) -> float:
	return 0.0 if absf(v) < z else signf(v) * (absf(v) - z) / (1.0 - z)

func _axis_inv(v: float, i: int, cfg: Dictionary) -> float:
	if i < 4 and bool(cfg.get(["inv_lx", "inv_ly", "inv_rx", "inv_ry"][i], false)): v = -v
	return _dzf(v, float(cfg.get("deadzone", 0.12)))

func analog(d: int, id: String, cfg: Dictionary) -> float:                  # аналоговое значение 0..1 (ось), для кнопки 0
	if not pad_fake.is_empty(): return float(pad_fake.get(id + ":a", 0.0))
	var b: Dictionary = pad[id]
	if b["t"] != "a": return 0.0
	var i := int(b["i"]); var v := Input.get_joy_axis(d, i)
	if i < 4:
		if bool(cfg.get(["inv_lx", "inv_ly", "inv_rx", "inv_ry"][i], false)): v = -v
		v = _dzf(v, float(cfg.get("deadzone", 0.12)))
	return maxf(v * float(b["s"]), 0.0)

func button(d: int, id: String) -> float:                                   # нажата ли кнопка (1/0)
	if not pad_fake.is_empty(): return float(pad_fake.get(id + ":b", 0.0))
	var b: Dictionary = pad[id]
	return 1.0 if b["t"] == "b" and Input.is_joy_button_pressed(d, int(b["i"])) else 0.0

func _stk(organ: String, x: float) -> float:
	return signf(x) * tune.effort(organ, absf(x))

func poll(_dt: float, ctx: Dictionary) -> Dictionary:
	var sn := neutral()
	if not available(): return sn
	var cfg: Dictionary = ctx.get("cfg", {})
	var scheme := int(ctx.get("scheme", 0))
	var d := 0
	var A := {}; var B := {}
	for pb in bindings:
		var pid: String = pb[0]
		if (pad[pid] as Dictionary)["t"] == "a": A[pid] = analog(d, pid, cfg)
		else: B[pid] = button(d, pid)
	var lx := _axis_inv(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), 0, cfg)
	var ly := _axis_inv(Input.get_joy_axis(d, JOY_AXIS_LEFT_Y), 1, cfg)
	var rx := _axis_inv(Input.get_joy_axis(d, JOY_AXIS_RIGHT_X), 2, cfg)
	var ry := _axis_inv(Input.get_joy_axis(d, JOY_AXIS_RIGHT_Y), 3, cfg)
	var dead := float(cfg.get("deadzone", 0.12))
	var lx_raw := _dzf(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), dead)             # схема 2: прямое направление сопел без старых инверсий осей
	var ly_raw := _dzf(Input.get_joy_axis(d, JOY_AXIS_LEFT_Y), dead)
	var rx_raw := _dzf(Input.get_joy_axis(d, JOY_AXIS_RIGHT_X), dead)
	var ry_raw := _dzf(Input.get_joy_axis(d, JOY_AXIS_RIGHT_Y), dead)
	var lb := Input.is_joy_button_pressed(d, JOY_BUTTON_LEFT_SHOULDER)
	var rb := Input.is_joy_button_pressed(d, JOY_BUTTON_RIGHT_SHOULDER)
	if String(ctx.get("cam_name", "")) == "cockpit" and scheme == 0:           # в схеме 2 (Киборг) правый стик и в кабине управляет правым бортом, а не камерой
		sn["look"] = Vector2(rx, ry).limit_length(1.0); rx = 0.0; ry = 0.0
	sn["thr_axis"] = clampf(float(A.get("thr", 0.0)) + float(B.get("thr", 0.0)), 0.0, 1.0)
	sn["boost_axis"] = clampf(float(A.get("boost", 0.0)) + float(B.get("boost", 0.0)), 0.0, 1.0)
	if scheme == 0:                                                         # нос вверх = +x, рыскание влево = +y, крен влево = +z
		sn["lift"] = float(A.get("lift_up", 0.0)) + float(B.get("lift_up", 0.0)) - float(A.get("lift_down", 0.0)) - float(B.get("lift_down", 0.0))
		sn["gyro"] = Vector3(float(B.get("pitch_up", 0.0)) - float(B.get("pitch_down", 0.0)), float(B.get("yaw_left", 0.0)) - float(B.get("yaw_right", 0.0)), float(B.get("roll_left", 0.0)) - float(B.get("roll_right", 0.0)))
		var pv := float(A.get("pitch_up", 0.0)) - float(A.get("pitch_down", 0.0))
		var yv := float(A.get("yaw_left", 0.0)) - float(A.get("yaw_right", 0.0))
		var rv := float(A.get("roll_left", 0.0)) - float(A.get("roll_right", 0.0))
		sn["gyro_axis"] = Vector3(_stk("pitch", pv), _stk("yaw", yv), _stk("roll", rv))
		var tv := Vector3(rx, 0.0, ry)
		sn["tr_extra"] = tv.normalized() * tune.effort("shunt", tv.length())
	else:                                                                   # схема 2: два джойстика
		var lv := Vector2(lx_raw, ly_raw)
		var rv2 := Vector2(rx_raw, ry_raw)
		sn["shl_extra"] = Vector3(-lv.x, lv.y, 0.0).normalized() * tune.effort("shunt", lv.length())      # влево-вправо — вбок, вверх-вниз — по вертикали
		sn["shr_extra"] = Vector3(-rv2.x, rv2.y, 0.0).normalized() * tune.effort("shunt", rv2.length())
		sn["lift_extra"] = (1.0 if rb else 0.0) - (1.0 if lb else 0.0)
	sn["has_scheme"] = true
	return sn
