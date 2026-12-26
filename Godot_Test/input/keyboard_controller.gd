class_name KeyboardController
extends "res://input/input_controller.gd"
## Клавиатурный источник ввода: переназначение клавиш, InputMap-действия,
## лечение залипших клавиш и цифровые каналы управления.

const C := preload("res://config/game_config.gd")

var bindings: Array
var keys := {}                                                              # id -> physical keycode
var kb_event := {}                                                          # физический код -> нажата ли по реальным событиям
var kb_stuck := {}                                                          # физический код -> сколько тиков длится расхождение

func _init(bindings_: Array) -> void:
	bindings = bindings_
	for kb in bindings: keys[kb[0]] = kb[2]

func id() -> String: return "keyboard"
func available() -> bool: return true

func load_config(cf) -> void:
	for kb in bindings: keys[kb[0]] = kb[2]
	if cf != null:
		for kb in bindings:
			var kc := int(cf.get_value("keys", kb[0], keys[kb[0]]))
			if kb[0] == "motors" and kc == int(KEY_S): kc = int(keys[kb[0]])             # миграция: старый дефолт «Моторы» на S перенесён на O
			if OS.get_keycode_string(kc as Key) != "" and kc > 0: keys[kb[0]] = kc          # битые значения в файле игнорируются

func save_config(cf) -> void:
	for kb in bindings: cf.set_value("keys", kb[0], keys[kb[0]])

func apply_input_map() -> void:
	for a in C.KEY_ACTIONS:
		if not InputMap.has_action(a): continue
		for ev in InputMap.action_get_events(a): if ev is InputEventKey: InputMap.action_erase_event(a, ev)
		var e := InputEventKey.new(); e.physical_keycode = keys[a]; InputMap.action_add_event(a, e)

func handle_event(e: InputEvent) -> void:
	if not (e is InputEventKey): return
	var kc := int(e.physical_keycode)
	var mm: int = e.get_modifiers_mask()
	if kc != 0: kb_event[kc] = e.is_pressed()                               # про СВОЮ клавишу событие знает лучше маски
	else:
		kb_event[int(KEY_CTRL)] = (mm & KEY_MASK_CTRL) != 0
		kb_event[int(KEY_ALT)] = (mm & KEY_MASK_ALT) != 0
		kb_event[int(KEY_SHIFT)] = (mm & KEY_MASK_SHIFT) != 0
		kb_event[int(KEY_META)] = (mm & KEY_MASK_META) != 0
	if e.is_pressed() and kc != int(KEY_CTRL) and kc != int(KEY_ALT) and kc != int(KEY_SHIFT) and kc != int(KEY_META):
		kb_event[int(KEY_CTRL)] = (mm & KEY_MASK_CTRL) != 0
		kb_event[int(KEY_ALT)] = (mm & KEY_MASK_ALT) != 0
		kb_event[int(KEY_SHIFT)] = (mm & KEY_MASK_SHIFT) != 0
		kb_event[int(KEY_META)] = (mm & KEY_MASK_META) != 0

func unstick() -> Array:                                                    # расхождение опроса и событий дольше ~0,1 с лечим синтетическим отпусканием
	var out := []
	for k in keys.values():
		var kc := int(k)
		if Input.is_physical_key_pressed(kc) and not bool(kb_event.get(kc, false)):
			kb_stuck[kc] = int(kb_stuck.get(kc, 0)) + 1
			if int(kb_stuck[kc]) >= 12:
				var ev := InputEventKey.new(); ev.physical_keycode = kc; ev.pressed = false
				Input.parse_input_event(ev); kb_stuck[kc] = 0; kb_event[kc] = false
				out.append(kc)
		else: kb_stuck.erase(kc)
	return out

func down(id: String) -> float:
	return 1.0 if Input.is_physical_key_pressed(keys[id]) else 0.0

func poll(_dt: float, ctx: Dictionary) -> Dictionary:
	var sn := neutral()
	var cfg: Dictionary = ctx.get("cfg", {})
	var s := -1.0 if bool(cfg.get("inv_kb_pitch", false)) else 1.0
	sn["lift"] = down("lift_up") - down("lift_down")
	sn["gyro"] = Vector3((down("pitch_down") - down("pitch_up")) * s, down("yaw_left") - down("yaw_right"), down("roll_left") - down("roll_right"))
	sn["sh"] = Vector3(down("sh_right") - down("sh_left"), 0.0, down("sh_back") - down("sh_fwd"))     # x вправо, z назад
	sn["thr_btn"] = down("thr")
	sn["boost_btn"] = down("boost")
	if String(ctx.get("cam_name", "")) == "cockpit":
		sn["look"] = Vector2(down("look_right") - down("look_left"), down("look_down") - down("look_up"))
	return sn
