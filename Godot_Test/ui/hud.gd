class_name HudFactory
extends RefCounted
## HUD, помощь и карточки кораблей. Пишет/читает поля главного узла m.*

const C := preload("res://config/game_config.gd")
const SHIP_SFX := preload("res://ship_sfx.gd")

var m

func _init(main) -> void:
	m = main

func ship_health() -> float:                                                # здоровье 0..1: доля уцелевших деталей (двигатели и крылья весят вдвое)
	if m.health_w0 <= 0.0: return 1.0
	var w := 0.0
	for n in m.parts: w += m.part_weight(String(n))
	return clampf(w / m.health_w0, 0.0, 1.0)

func ship_slogan(i: int) -> String:                                        # слоган корабля: из профиля, у старых кораблей — из констант
	if i >= 0 and i < m.ship_profiles.size():
		var s := String(m.ship_profiles[i].get("slogan", ""))
		if s != "": return s
	return C.SHIP_SLOGANS[i] if i >= 0 and i < C.SHIP_SLOGANS.size() else ""

func ship_desc(i: int) -> String:
	if i >= 0 and i < m.ship_profiles.size():
		var d := String(m.ship_profiles[i].get("desc", ""))
		if d != "": return d
	return C.SHIP_DESC[i] if i >= 0 and i < C.SHIP_DESC.size() else ""

func ship_menu_pic(i: int) -> Texture2D:                                   # портрет для карточки меню: путь из профиля, null если нет
	if i >= 0 and i < m.ship_profiles.size():
		var p := String(m.ship_profiles[i].get("menu_pic", ""))
		if p != "" and ResourceLoader.exists(p): return load(p)
	return null

func _build_hud() -> void:
	var cl := CanvasLayer.new(); m.add_child(cl)
	m.hud = Label.new(); m.hud.position = Vector2(16, 12); m.hud.add_theme_font_size_override("font_size", 18)
	m.hud.add_theme_color_override("font_outline_color", Color.BLACK); m.hud.add_theme_constant_override("outline_size", 6)
	cl.add_child(m.hud)
	m.help = Label.new(); m.help.position = Vector2(16, 130); m.help.add_theme_font_size_override("font_size", 15)
	m.help.add_theme_color_override("font_outline_color", Color.BLACK); m.help.add_theme_constant_override("outline_size", 5)
	cl.add_child(m.help)
	m.tune.build(cl)
	m.menu_label = Label.new(); m.menu_label.position = Vector2(300, 220); m.menu_label.visible = false
	m.menu_label.add_theme_font_size_override("font_size", 22)
	m.menu_label.add_theme_color_override("font_outline_color", Color.BLACK); m.menu_label.add_theme_constant_override("outline_size", 8)
	cl.add_child(m.menu_label)
	m.warn_label = Label.new(); m.warn_label.position = Vector2(420, 330); m.warn_label.visible = false
	m.warn_label.add_theme_font_size_override("font_size", 40); m.warn_label.add_theme_color_override("font_color", Color(1, 0.25, 0.2))
	m.warn_label.add_theme_color_override("font_outline_color", Color.BLACK); m.warn_label.add_theme_constant_override("outline_size", 10)
	cl.add_child(m.warn_label)
	var dbg: bool = m.shot_mode or m.test_mode or "debughud" in OS.get_cmdline_user_args()
	m.hud.visible = dbg; m.help.visible = dbg
	m.ui = preload("res://demo_ui.gd").new(); m.ui.main = m; m.add_child(m.ui)
	if m.music_ok(): m.ship_sfx = SHIP_SFX.new(); m.add_child(m.ship_sfx); m.ship_sfx.setup(m)
	m.music = preload("res://music.gd").new(); m.music.cfg = m.cfg; m.add_child(m.music); m.music.track_done.connect(m.ui.on_track_done)

func _help_text() -> String:
	var kb := "КЛАВИАТУРА: W газ (тяговые, тормоза нет) | Space/Ctrl форсаж/замедление взлётных | стрелки тангаж+рыскание, Q/E крен | I/K/J/L вектор маневровых, Shift усиление\n"
	var s1 := "ГЕЙПАД (схема 1): RT газ | RB/LB... см. ниже | левый стик: тангаж+рыскание (толкает хвост) | правый стик: отдача маневровых (стик вправо = струи влево) | LB/RB крен, LT усиление | D-pad вверх/вниз: форсаж/замедление взлётных\n"
	var s2 := "ГЕЙПАД (схема 2): RT газ | левый стик: левые маневровые (вперёд-назад, вправо = вверх) | правый стик: правые | LT усиление | RB/LB форсаж/замедление взлётных | A гироскоп-стабилизация\n"
	return kb + (s1 if m.scheme == 0 else s2) + "F2/Y переключить схему | V/R3 камера | T/A стабилизация | G гравитация | X оторвать | Z оторвать всё | R/Start сброс | H интерьер | F3 диагностика | Esc/L3 меню | F1 скрыть подсказку"
