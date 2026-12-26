extends Node3D
# Тестовый полёт «Третьего шанса»: модель, схема управления (клавиатура + геймпад, 2 схемы), отлёт деталей, чекпоинты.
# Ось корабля в Godot: нос = -Z, верх = +Y, правый борт = +X.
# Моторы: взлётные (днище) держат высоту над уровнем моря и тянут вдоль «верха» корабля; тяговые (корма) тянут вперёд, без тормоза;
# маневровые (концы крыльев, 4 шт.) дают вектор тяги, который задаёт пилот. Атмосферное сопротивление рассчитывается отдельной физической подсистемой.

const APP_VERSION := "0.1.2"
const SMOKE_QUALITY_OFF := 0
const SMOKE_QUALITY_SIMPLE := 1
const SMOKE_QUALITY_REALISTIC := 2
const SMOKE_QUALITY_NAMES := ["Выключен", "Упрощённый", "Реалистичный"]
const STATIC_TRACK_RUNTIME := preload("res://static_track_runtime.gd")
const PERFORMANCE_DIAGNOSTICS := preload("res://performance_diagnostics.gd")
const CARNIVAL_ATMOSPHERE := preload("res://physics/carnival_atmosphere.gd")
const CARNIVAL_AERODYNAMICS := preload("res://physics/carnival_aerodynamics.gd")
const SHIP_CATALOG_SCRIPT := preload("res://ship_catalog.gd")
const SHIP_LOD := preload("res://ship_lod.gd")                                # упрощённые модели дальних соперников (ships/base/lod, tools/bake_ship_lod.gd)
const DEV_HARNESS := preload("res://tools/dev_harness.gd")                    # автотесты (soak/speedtest/ram/uishot) вынесены из main.gd
const INPUT_MANAGER := preload("res://input/input_manager.gd")                   # контроллеры ввода: клавиатура/геймпад + свои
const FLIGHT_LOG := preload("res://infra/flight_log.gd")                       # телеметрия полёта (flight_log.csv)
const SHADER_FACTORY := preload("res://render/shader_factory.gd")                 # шейдеры/материалы (render/)
const CAMERA_DIRECTOR := preload("res://camera/camera_director.gd")               # камера/интро (camera/)
const HUD_FACTORY := preload("res://ui/hud.gd")                                # HUD/карточки кораблей (ui/)
const PART_DAMAGE := preload("res://combat/part_damage.gd")                     # урон/отрыв/вмятины (combat/)
const PARTICLES_FX := preload("res://fx/particles.gd")                          # искры/дым/эмиттеры (fx/)
const BOT_AI := preload("res://ai/bot_ai.gd")                             # поведение ботов (ai/)
const SHIP_RIG := preload("res://ship/ship_rig.gd")                        # сборка/визуал корабля (ship/)
const CHUNK_STREAMER := preload("res://world/chunk_streamer.gd")               # стриминг/LOD чанков (world/)
const TRACK_QUERY := preload("res://world/track_query.gd")                   # запросы трассы/height/эрозия (world/)
const TRACK_GENERATOR := preload("res://world/track_generator.gd")           # сборка мира/трассы (world/)
const FLIGHT_MODEL := preload("res://flight/flight_model.gd")                 # помощники полёта/физики (flight/)
const C := preload("res://config/game_config.gd")                             # константы игры — в config/game_config.gd
var AERO_PROFILE: Dictionary = CARNIVAL_AERODYNAMICS.DEFAULT_PROFILE.duplicate(true)
var BOT_AERO_PROFILE: Dictionary = CARNIVAL_AERODYNAMICS.DEFAULT_PROFILE.duplicate(true)
var ship_profiles: Array[Dictionary] = []
var active_ship_profile: Dictionary = {}
const TRACK_STORAGE_SCRIPT := preload("res://static_track_pipeline/track_storage.gd")
const TERRAIN_MATERIAL_FACTORY := preload("res://terrain/terrain_material_factory.gd")
const TERRAIN_LAYER_STACK := preload("res://terrain/canyon_terrain_stack.tres")
const TERRAIN_NOISE := preload("res://terrain_noise.gd")
const KARNAVAL_SKY_CONTROLLER := preload("res://environment/karnaval_sky_controller.gd")
const CAM_MODES := ["chase", "far", "side", "free", "right", "cockpit"]
const CAM_NAMES := ["Сзади", "Далеко сзади", "Сбоку слева", "Облёт корабля", "Сбоку справа", "От первого лица"]
# Корабли-участники из книг (порядок от сильнейшего бота к слабейшему): Космоолухи-4 «Космотехнолухи», Космоолухи-9 «Киберканикулы»
const G := 9.8
const STAB_ENGINE_VIS_GAIN := 0.6           # визуальная сила маневровых от стабилизации: 1 рад/с² гашения → 0.6 силы (заметнее обычного газа)
var ship_names: Array[String] = []
var ship_id := 0
var ship_mass_kg := 40000.0
var bot_mass_kg := 40000.0                 # масса ботов из базового профиля (боты — общий корпус, а не корабль игрока)
var bot_tune := {}                         # моторные константы ботов: снимок базового профиля до наложения моторов корабля игрока
var ship_sc := 1.0
var hull_pos0 := Vector3.ZERO                       # положение корпуса в исходных (не масштабированных) координатах модели
const GRID_DY := 120.0         # шаг между рядами по высоте, м
var player_start := Vector3(0.0, 1700.0, 0.0)
const START_ALT := 1700.0     # старт над вторым ярусом (полка на ~1100 м), а не в русле
const PLATEAU_Y := 5500.0
const GCELL := 500.0
const INFL := 7500.0        # дальше этого от трассы только плато

var diagnostic_max_speed_override := 0.0

var ship: RigidBody3D
var smoke_emitters: Array[Dictionary] = [] # живые реалистичные эмиттеры; плотность обновляется по текущей скорости источника
var parts := {}
var shapes := {}
var cam: Camera3D
var cam_mode := 0
var hull_mats: Array = []                   # материалы обшивки игрока: сюда пишутся вмятины от ударов
var dents: Array = []                       # Vector4: центр (в координатах обшивки) и радиус
var p_back := 0.0                           # статистика заезда для достижений: путь назад, макс. высота и скорость, путь с креном > 60°, детали на старте, «взорвать всё», вид из кабины весь заезд
var p_max_y := 0.0
var p_max_v := 0.0
var p_bank_dist := 0.0
var p_full_thr_t := -1.0                    # race_t первого выхода тяговых моторов на полную тягу (для достижения speed); -1 = ещё не вышли
var p_full_thr_ok := true                   # полная тяга взята в первые 10 с заезда и с тех пор не отпускалась до финиша
const ACH_FULL_MAIN_ACC := 1500.0           # полная тяга тяговых моторов сейчас: main_acc (1500 м/с²) × полный газ (thr.max = 1.0)
var p_parts0 := -1
var p_boom := false
var p_cam_ck := true
var p_prev_prog := 0.0
var race_dist := 0.0
var ship_sfx: ShipSfx
var start_frozen := false                   # корабль заморожен до старта гонки
var look_in := Vector2.ZERO                 # правый стик геймпада: осмотр из кабины (в этом виде стик не управляет маневровыми)
var look_cur := Vector2.ZERO                # текущий поворот головы: x — влево/вправо, y — вверх/вниз (рад)
var gravity_on := true
var assist := true
var scheme := 0              # активная схема: 0 = один джойстик маневровых + гироскоп, 1 = два джойстика (левое/правое крыло), физика без гироскопа
var scheme_choice := 0       # выбранная игроком схема для сохранения в конфиг (на «Киборге» активна схема 2, но выбор пользователя не теряется)
var hud: Label
var ui: CanvasLayer
var music: Node
const INTRO_T := 27.465            # момент старта кораблей в треке Retribution (вступление: 0–21 с катсцена, 21–27.465 с отсчёт)
const INTRO_SLIDE_T := 10.33       # начало катсцены — слайдшоу из видов каньона (0…10.33 с трека); дальше общий план решётки со схемой трассы, с 13.757 с — пролёты как раньше
const INTRO_CUTS := [4.1, 8.11, INTRO_SLIDE_T]   # склейки слайдов (на акцентах вступления): затемнение по 0,15 с с каждой стороны
var intro_on := false
var world_env: Environment
var plateau_plane: MeshInstance3D        # дальнее поле Static: четыре плоскости из материала рельефа за границей прямоугольной области трассы (статичны, без отверстий)
var intro_skipped := false
var intro_seen := false
var intro_late: Array = []         # опоздавшие: на общем плане въезжают в свои места сетки [{i, slot, from, t0, dur}]
var intro_slide_geo := {}          # геометрия слайдов (кромка стенки, центр решётки): считается один раз за катсцену
var intro_fade: ColorRect
func skip_intro() -> void:                                                  # пропуск катсцены: музыка перематывается на момент, когда в отсчёте «3»
	intro_skipped = true
	music.seek_intro(INTRO_T - C.INTRO_SKIP_LEFT); cam_snap = true; intro_picks = []
	_intro_late_reset()
	if intro_fade != null: intro_fade.visible = false
	if Input.is_action_just_pressed("assist"): assist = not assist         # A на геймпаде — и пропуск, и стабилизация: нажатие не должно выключать стабилизацию
	if world_env != null: world_env.fog_density = C.FOG_BASE
var cam_snap := false
func in_cutscene() -> bool: return intro_on and start_t > INTRO_T - C.INTRO_CUT
func intro_t() -> float: return INTRO_T - start_t if in_cutscene() else 99.0
func intro_sliding() -> bool: return in_cutscene() and INTRO_T - start_t < INTRO_SLIDE_T     # идут кадры каньона (заголовки соперников скрыты)
func intro_map_t() -> float:                                                  # секунды с начала общего плана решётки (по ним живёт схема трассы); вне катсцены 99
	return (INTRO_T - start_t) - INTRO_SLIDE_T if in_cutscene() else 99.0
func music_ok() -> bool: return not (evo_mode or test_mode or shot_mode or soak or not (ui_shot == "" or ui_shot == "intro"))
func begin_intro() -> void:
	p_min_level = _lvl(); p_level_prev = _lvl(); p_level_changed = false
	p_full_thr_t = -1.0; p_full_thr_ok = true
	if music == null or not music_ok(): start_t = 4.0; return
	assist = true; start_t = INTRO_T; intro_on = true; cam_snap = true; music.play_intro(); intro_skipped = false; intro_seen = false
	if world_env != null: world_env.fog_density = C.FOG_BASE                     # профиль сцены做起雾 вчетверо плотнее рабочего: катсцена должна идти с базовой прозрачностью
	intro_slide_geo = {}
	_intro_late_place()

var shot_k := 0
var ui_shot := ""
var tour_bot := 1
var tour_ready := false
var tour_targets: Array = []
var tour_i := -1
var tour_phase := ""
var tour_pf0 := 0
var tour_cap := false
var tour_c := 0
var fixed_cam := Transform3D.IDENTITY
var help: Label
var impact_cd := 0.0
var prev_speed := 0.0
var last_contact_f := -999
var last_contact_pos := Vector3.ZERO         # мировая точка контакта корабля с опорой (из физического шага)
var last_contact_pos_ok := false
var shake_imp := 0.0
var prev_v_c := Vector3.ZERO
var accel_vec_s := Vector3.ZERO
var prev_vel := Vector3.ZERO                # скорость прошлого кадра: по её изменению определяется, с какой стороны был удар
var acc_s := 0.0                                                            # сглаженное ускорение корабля, м/с²: тряска камеры включается только выше порога
var health_w0 := 0.0                                                        # суммарный вес деталей целого корабля

func part_weight(nm: String) -> float: return 2.0 if (nm.begins_with("SM_Engine_") or nm.begins_with("SM_Wing_")) else 1.0

var det_done := false
var cps: Array[MeshInstance3D] = []
var next_cp := 0
var race_t := 0.0
var racing := false
var interior_vis := true
var interior_forced := false                                               # интерьер включён принудительно: активна кабина; при выходе — по настройке
var sun_light: DirectionalLight3D
var part_hp := {}                                                          # деталь -> hp: моторы/крылья/подножки держат несколько ударов; стекло и т.п. без hp
var damage_smoke := {}                                                     # ключ -> {particles, ms}: дым повреждённых моторов через общий конвейер и бюджеты дыма
var motors_off := false                                                    # «Моторы»: посадочный выключатель — тяга и удержание высоты полностью отключены
var eng_vis_on := 1.0                                                      # визуальная готовность моторов 0..1: плавное гашение и розжиг
var eng_vis_clock := 0.0                                                   # локальное время мерцания при переключении моторов
var sky_ctl
var bot_engine_mats: Array = []                                             # три общих материала моторов ботов (смена анимации)
var glow_static_shader: Shader                                              # статичные варианты моторов («Графика»): тот же текст без TIME
var core_static_shader: Shader
var blade_static_shader: Shader
var flame_static_shader: Shader
var core_lod_static_shader: Shader
var shot_mode := false
var soak := false                                                          # автотест: игрок повторяет полёт бота, графика настоящая
var soak_bot := 0
var soak_max := 900.0
var soak_t0 := 0
var soak_fr := 0
var soak_worst := 0.0
var soak_sw := 0.0
var soak_slow := 0
var soak_hitch := 0
var soak_sec := 0
var speedtest_active := false                                              # автотест: полный газ, замер равновесной скорости по высотам
var speedtest_alts: Array = [2000.0, 4000.0, 6000.0, 8000.0, 11000.0]
var speedtest_i := -1
var speedtest_t := 0.0
var speedtest_v: Array = []
var soak_shot_n := 0
var soak_fps_min := 999.0
var test_mode := false
var frame := 0
var free_yaw := 0.0
var mat_glass: ShaderMaterial
var debris: Array[RigidBody3D] = []
var hull_shader: Shader
var hull_bite_shader: Shader
var flame_shader: Shader
var glow_shader: Shader
var core_shader: Shader
var marker_core_shader: Shader
var lens_shader: Shader                                                     # линза прожектора: светится, когда огни включены
var lens_halo_mat: ShaderMaterial
var lights_on := true                                                       # прожекторы и габариты игрока (кнопка «lights»)
var lamp_mats: Array = []                                                   # материалы игрока с габаритами и линзами: [материал, имя параметра]
var lens_halos := {}                                                        # часть -> ореол линзы
var spot_lights := {}                                                       # часть -> SpotLight3D
var halo_shader: Shader                                                     # ореол маршевых моторов бота при форсаже: виден издалека искоркой, вблизи скрыт
var halo_mat: ShaderMaterial
var marker_shader: Shader                                                  # ореол габаритных огней на концах крыльев: вблизи исчезает, вдали растёт («боке»), чтобы огни были видны издалека
var blade_shader: Shader                                                    # свет внутри мотора на стенках лопастей (оверлей поверх корпуса мотора)
var core_lod_shader: Shader                                                 # те же два шейдера для слитой дальней модели: центр и ось ядра, центры ореолов записаны в вершины
var marker_lod_shader: Shader
var lod_mats := {}                                                          # общие для всех ботов материалы дальней модели
var lod_warned := false
var engines := {}            # имя -> {kind, mi, flame, fmat, pos, mats}
var kind_total := {"main": 0, "lift": 0, "shunt": 0, "nose": 0}
var hold_alt := START_ALT
var kb_thr := 0.0
var thr := 0.0
var lift_ratio := 0.0
var lift_in := 0.0
var lift_hold := 0.0
var tune = preload("res://tune.gd").new()
# Боты летают на общем корпусе (res://ships/base), поэтому их физика берётся из базового профиля,
# а не из профиля выбранного игроком корабля; BP() — моторные ключи из снимка базы, P() — общие настройки.
func BP(k: String) -> float: return float(bot_tune.get(k, tune.v.get(k, 0.0)))
var tech_open := false
var physics_frozen := false              # сервер физики выключен, мир заморожен (меню, пауза) — см. _sync_physics
var tech_shot_n := 0
func P(k: String) -> float: return tune.v[k]
# --- лог полёта: flight_log.csv рядом с проектом (перезаписывается при каждом запуске), 20 Гц; F5 / кнопка B = пометка «здесь что-то не так» ---
var log_disabled := false
var log_prev_local_velocity := Vector3.ZERO
var log_prev_local_velocity_valid := false
var log_local_delta_velocity_tick := Vector3.ZERO
var log_gravity_local_accel := Vector3.ZERO
var log_engine_force_local := Vector3.ZERO
var log_assist_force_local := Vector3.ZERO
var log_engine_force_world := Vector3.ZERO
var log_assist_force_world := Vector3.ZERO
var dbg := {}
# снос: угол между направлением носа и скоростью в горизонтали (+ = нос правее движения); от него зависит, куда толкают взлётные при крене
# Переназначаемые клавиши клавиатуры: [id, название, клавиша по умолчанию]
const KEYBIND := [
	["thr", "Газ (тяговые)", KEY_W], ["lift_up", "Взлётные: форсаж", KEY_SPACE], ["lift_down", "Взлётные: замедление", KEY_CTRL],
	["pitch_up", "Нос вверх", KEY_UP], ["pitch_down", "Нос вниз", KEY_DOWN], ["yaw_left", "Рыскание влево", KEY_LEFT], ["yaw_right", "Рыскание вправо", KEY_RIGHT],
	["roll_left", "Крен влево", KEY_Q], ["roll_right", "Крен вправо", KEY_E],
	["sh_fwd", "Маневровые: вперёд", KEY_I], ["sh_back", "Маневровые: назад", KEY_K], ["sh_left", "Маневровые: влево", KEY_J], ["sh_right", "Маневровые: вправо", KEY_L],
	["boost", "Усиление маневровых", KEY_SHIFT],
	["look_left", "Взгляд влево (из кабины)", KEY_N], ["look_right", "Взгляд вправо (из кабины)", KEY_M], ["look_up", "Взгляд вверх (из кабины)", KEY_B], ["look_down", "Взгляд вниз (из кабины)", KEY_COMMA],
	["cam", "Камера", KEY_V], ["assist", "Стабилизация вращения", KEY_T], ["grav", "Гравитация", KEY_G], ["motors", "Моторы: вкл/выкл", KEY_O], ["interior", "Интерьер", KEY_H], ["lights", "Прожекторы и габариты", KEY_P],
	["detach", "Оторвать деталь", KEY_X], ["boom", "Оторвать всё", KEY_Z], ["reset", "Сброс на старт", KEY_R], ["unstick", "Вернуть на трассу (+20 с)", KEY_Y]]
var keys: Dictionary:
	get:
		return _pd().keyboard.keys
# кнопки/оси геймпада: [id, название, привязка по умолчанию, вид: "m" = стик/курок/кнопка, "b" = только кнопка]
const PADBIND := [
	["pitch_up", "Нос вверх", {"t": "a", "i": JOY_AXIS_LEFT_Y, "s": 1}, "m"], ["pitch_down", "Нос вниз", {"t": "a", "i": JOY_AXIS_LEFT_Y, "s": -1}, "m"],
	["roll_left", "Крен влево", {"t": "a", "i": JOY_AXIS_LEFT_X, "s": -1}, "m"], ["roll_right", "Крен вправо", {"t": "a", "i": JOY_AXIS_LEFT_X, "s": 1}, "m"],
	["yaw_left", "Рыскание влево", {"t": "b", "i": JOY_BUTTON_LEFT_SHOULDER, "s": 1}, "m"], ["yaw_right", "Рыскание вправо", {"t": "b", "i": JOY_BUTTON_RIGHT_SHOULDER, "s": 1}, "m"],
	["thr", "Газ (тяговые)", {"t": "a", "i": JOY_AXIS_TRIGGER_RIGHT, "s": 1}, "m"], ["boost", "Усиление маневровых", {"t": "a", "i": JOY_AXIS_TRIGGER_LEFT, "s": 1}, "m"],
	["lift_up", "Взлётные: форсаж", {"t": "b", "i": JOY_BUTTON_DPAD_UP, "s": 1}, "m"], ["lift_down", "Взлётные: замедление", {"t": "b", "i": JOY_BUTTON_DPAD_DOWN, "s": 1}, "m"],
	["assist", "Стабилизация вращения", {"t": "b", "i": JOY_BUTTON_A, "s": 1}, "b"], ["detach", "Оторвать деталь", {"t": "b", "i": JOY_BUTTON_X, "s": 1}, "b"],
	["cam", "Камера", {"t": "b", "i": JOY_BUTTON_RIGHT_STICK, "s": 1}, "b"], ["motors", "Моторы: вкл/выкл", {"t": "b", "i": JOY_BUTTON_DPAD_RIGHT, "s": 1}, "b"], ["interior", "Интерьер", {"t": "b", "i": JOY_BUTTON_BACK, "s": 1}, "b"], ["lights", "Прожекторы и габариты", {"t": "b", "i": JOY_BUTTON_DPAD_LEFT, "s": 1}, "b"],
	["scheme", "Схема геймпада 1/2", {"t": "b", "i": JOY_BUTTON_Y, "s": 1}, "b"]]
var pad: Dictionary:
	get:
		return _pd().gamepad.pad

const LEVEL_NAMES := ["Турист", "Дальнобойщик", "Любимец букмекеров", "Ветеран", "Киборг"]
const LEVEL_TAGS := ["Случайно попал на трассу", "Честный работяга с опытом дальних перелётов", "Ставки один к трём!", "Видел всякое", "Ощущает корабль, как продолжение своего тела"]
# гашение «неносовой» инерции: [вбок, вверх-вниз, усиление при тяге главных], 1/с; Ветеран = как раньше; Киборг = как Ветеран, но без помощи
var prev_lvl := -1
func _lvl() -> int: return clampi(int(cfg["level"]), 0, 4)
var p_min_level := -1                                                       # минимальный уровень сложности, использованный в текущем заезде (для рекордов и достижений)
var p_level_prev := -1                                                     # предыдущий уровень сложности в текущем заезде (для отметки о смене на финише)
var p_level_changed := false                                                # уровень сложности менялся в процессе текущего заезда
func _race_level() -> int: return _lvl() if p_min_level < 0 else clampi(p_min_level, 0, 4)
var cfg := {"version": APP_VERSION, "hud_mode": 0, "hud_alpha": 0.72, "hud_margin": 0.0, "hud_level": true, "hud_chip": true, "inv_lx": false, "inv_ly": false, "inv_rx": false, "inv_ry": false, "swap_roll": false, "inv_kb_pitch": false, "deadzone": 0.12, "level": 3, "pause_level_warn_seen": false, "vol": 1.0, "music": 0.8, "menu_music": 0.5, "sfx": 1.0, "rumble": true, "ship_sfx": 0.8, "cam_view": 0, "track_mode": "STATIC", "track_id": "", "track_source": "Static", "stats": {}, "ship": 0, "ach": {}, "rec": {}, "track_cache": true, "tex_cache": true, "smoke_quality": SMOKE_QUALITY_SIMPLE, "gfx_hull_detail": true, "gfx_interior": true, "gfx_engine_anim": true, "gfx_shadows": true, "gfx_terrain_textures": true, "gfx_sky_clouds": true, "gfx_terrain_lite": false}
var static_mode := false
var static_unavailable := false
var static_track_verified := false
var static_runtime: StaticTrackRuntime
var track_storage: TrackStorage
var static_track_root := ""
var static_manifest := {}                # манифест установленной Static-выпечки (track.json)
var active_static_track_id := ""
var static_track_error := ""
var track_worker_pid := -1
var track_worker_id := ""
var track_worker_status := ""
var track_worker_poll := 0
var performance_diag: Node
var track_generation_ms := 0.0
var generated_preload_ms := 0.0
var presentation_load_ms := -1.0
var initial_track_load_ms := 0.0
var ab_slot_request := -1
var ab_slot_resolved := -1
var lineup_slots: Array = []
var esc_prev := false
var menu_open := false
var reload_in_progress := false
var menu_i := 0
var menu_label: Label
const N_BOTS := 11
# вариации корпусов ботов (подробности в ship_variant.gd): нос/каюты/корма/размер; у «Долгоносика» ещё маневровый на кронштейне под носом
const BOT_VARIANTS := {
	1: {"nose": [-22.0, 1.55], "nose_engine": true},
	2: {"nose": [-22.0, 1.2], "cabins": -1, "rear": [26.0, 1.15, 1.0]},
	3: {"scale": 0.82, "cabins": -2, "nose": [-22.0, 1.1]},
	4: {"nose": [-22.0, 0.88], "cabins": 1},
	6: {"nose": [-22.0, 1.3], "cabins": -2},
	7: {"cabins": 2, "rear": [24.0, 1.12, 1.18]},
	8: {"rear": [22.0, 1.0, 1.28], "scale": 0.95}}
const RIM_Y := 5350.0       # выше этого высота «запретная»: ограничения не видно, но надо уйти за RIM_GRACE секунд
const RIM_GRACE := 8.0
var bots: Array = []
var ship_scene: PackedScene
var bot_tex := {}
var bot_hull_shape: ConvexPolygonShape3D
var start_t := 4.0
var use_loading := false                                                    # экран загрузки и поэтапная сборка сцены (в обучении и тестовых снимках выключены)
var loading: LoadingScreen
var reload_title := "Перезапуск"
var p_dsq := false                                                          # игрок дисквалифицирован: заезд для него окончен, показывается таблица
var unstick_n := 0
var unstick_cd := 0.0
var msg_t := 0.0
var msg_txt := ""
var rim_t := 0.0
var dsq_t := 0.0
var p_last_s := -1.0
var p_lap := 0
var s0 := -1.0           # s линии старта/финиша
var p_prog := 0.0        # накопленный путь игрока вдоль трассы, м (назад — минус)
var p_rel := 0.0
var rank := 1
var warn_label: Label
var eng_force := {}          # имя маневрового -> вектор силы в осях корабля (0..1)
var last_ctrl := {}
var _reset_now := false
var terr_mat: ShaderMaterial
var chunks := {}
var trk_pts := PackedVector2Array()
var trk_s := PackedFloat32Array()
var trk_len := 0.0
var seg_grid := {}
var track_tiles := {}
var lap := 0
var arch_s: Array = []
var chunk_jobs := {}
var chunk_data := {}
var chunk_mutex := Mutex.new()

var track_seed := 0           # 0 = нарисованная трасса, N>0 = генератор trackgen.gd (с len=N — открытая трасса заданной длины)
var evo_mode := false
var genes_path := ""
var evo_secs := 180.0
var evo_out := ""
var evo_skill := false
var narrow_s: Array = [36000.0, 58000.0, 84000.0]
var wv: Array = []
var seg_a := PackedVector2Array()          # отрезки всех путей (главный + объезд): концы, s в системе главного пути, номер пути
var seg_b := PackedVector2Array()
var seg_sa := PackedFloat32Array()
var seg_sb := PackedFloat32Array()
var seg_path := PackedInt32Array()
var seg_grid_paths := {}                 # ID маршрутов в ячейке: объединяем перекрывающиеся коридоры
var branches: Array = []                   # рукава-объезды: {"pts","s","in","out"}; путь 1..N; s у точек = s главного пути в том же месте
var spurs: Array = []                      # тупики: {"pts","cum","sj","parent","w","ph","len"}; в seg_sa/seg_sb хранится путь вдоль тупика, а s в _tq3 = s развилки (прогресс не растёт)
var spur_grid := {}                         # сетка отрезков тупиков (отдельно от seg_grid, чтобы рельеф вне тупиков остался прежним)
var forks: Array = []                      # развилки по порядку: {"in","out","ids":[номера путей]}
var track_open := false                    # true = открытая трасса (старт и финиш в разных местах), false = замкнутая петля
var gen_len_km := 0.0
var explicit_track := false
var race_len := 1e12                       # длина гонки по s: финиш до возврата к старту
var evo_t := 0.0
var p_fin := false
var p_fin_t := 0.0
var p_hits := 0                                                              # удары игрока за заезд (для достижений)
var p_hit_pv := 0.0
var p_hit_cd := 0.0
var p_rim_ever := false                                                      # хоть раз выше края каньона
var p_side := false                                                          # хоть раз на боковой ветке трассы

# Развилки: рукав-объезд уходит вбок от главного пути и сливается обратно; между ними остаётся скальный остров. Бывают одиночные (один объезд)
# и двойные (объезды с двух сторон — три канала). Размещаются по всей трассе, после длинного разгона.
# Срезающие ветки (открытая трасса): короткая узкая хорда от начала «широкого блока» основной трассы к его концу.
# s у точек ветки растёт линейно по длине ветки от s_in до s_out главного пути, поэтому прогресс и ранги сопоставимы.
# Тупиковые ответвления срезок (открытая трасса): такое же узкое ущелье с изломанными краями, уходит под углом от срезки и кончается каменной чашей
# со «лесом» столбов. Сами срезки и основная трасса не меняются: тупики строятся отдельным генератором с запасом расстояния до них (кроме устья).
func _hash2(i: int, j: int, k: int) -> float:                             # детерминированный шум 0..1 по целочисленной ячейке
	return fposmod(sin(float(i) * 127.1 + float(j) * 311.7 + float(k) * 74.7) * 43758.5453, 1.0)

# «Лес» столбов в конце тупика (как в Чжанцзяцзе): вертикальные колонны с плоскими вершинами растут со дна; к стенам ущелья сливаются с ними
# NARROW_S заменён переменной narrow_s   # редкие места, где ярусы сужены почти до прежнего (первый поворот s=9..24 км всегда широкий)
# --- крупная эрозия склонов и ярусы обрывов: детерминированно, зависят только от track_seed ---
var erosion_on := true                     # false = ровные стены, как раньше
var tiers_on := false                      # ярусы обрывов: выключены — ступени ~100 м не выдерживают сетку 62.5 м (LOD1 и запечённый меш Static): «зубцы» и колонны
var erosion_gain := 0.20                  # глубина промоин — доля расстояния от оси до стенки (стенка сдвигается по горизонтали)
var erosion_shape := 2.0                   # нелинейность шума: 1 = как есть, 2 = парабола x(2-x): промоины и бутаны чаще на полную глубину, но без обрывов в месте смены знака
var erosion_cell := 620.0                  # характерный размер промоин, м
# размер ячеек шума — erosion_cell; вторая октава мельче в 2.7 раза
var tier_steps := 2                       # на сколько ступеней разбит каждый обрыв
var tier_cliff_w := 41.0                   # ширина ступени (ед. dd, ~100 м): уже нельзя — на сетке 31 м грань распадается на «травинки»
var tier_bench_w := 28.0                   # ширина полки между ступенями (ед. dd, ~70 м), ±25% по хэшу номера яруса
var ero_seed := 17
var ero_sms := PackedInt64Array()          # перемешанные каналы шума для октав эрозии (считаются один раз)
var tier_e := PackedFloat64Array()         # на каждый обрыв: начало/конец ступени 1, 2 и 3 (ед. dd, без ex)
var rim_round := 1.6                     # скос кромки верхнего обрыва (только основная трасса): 0 = ровный обрыв, 1 = как есть, больше = скос на большей части трассы; меняется вдоль трассы детерминированным шумом
var rim_share_min := 0.3                  # какая доля высоты обрыва приходится на скос: минимум (там, где шум слаб)…
var rim_share_max := 0.9                  # …и максимум; 1.0 = весь верхний обрыв — скос. Было 0.15…0.6 — кромка «маловата»
var rim_run_min := 0.22                   # заложение скоса (горизонталь на вертикаль, до множителя 1.5 в _rim_geo): 0.22 ≈ 78° в середине ската — видно и снизу, под крутым углом…
var rim_run_max := 0.46                   # …0.46 ≈ 65°. Полого нельзя: из каньона кромка видна под 45–60°, и более пологий скос развёрнут от зрителя
var rim_gate_m := C.RIM_TIER_H_M * rim_share_max * rim_run_max * 1.5 + 1.0   # ширина скоса на полной силе, м: дальше шум кромки не считается (там уже плато); пересчитывается в _ero_init
var gem_recess_m := 45.0                 # на сколько радужные жилы утоплены в стенку по горизонтали, м (0 = выключено)
var ero_rim_sms := PackedInt64Array()     # каналы шума для скоса кромки (две октавы)
var gem_bands := PackedFloat64Array()    # радужные жилы из стека слоёв: начало, конец (м), глубина утопления и высота плавного входа

func _loading_node() -> LoadingScreen:
	var n = Engine.get_meta("loading_node") if Engine.has_meta("loading_node") else null
	if n == null or not is_instance_valid(n):
		n = LoadingScreen.new(); Engine.set_meta("loading_node", n)
		get_tree().root.add_child.call_deferred(n)
	return n

func _lt(f: float, txt: String) -> void:                                    # этап сборки сцены: обновить прогресс и дать кадр на отрисовку экрана загрузки
	if not use_loading: return
	loading.progress(f, txt)
	await get_tree().process_frame

func _reload_game() -> void:                                                # перезагрузка сцены с экраном загрузки (перезапуск, возврат в меню, смена корабля)
	if reload_in_progress: return
	var scene_tree := get_tree()
	if scene_tree == null:
		push_error("Cannot reload game scene: main node is outside the SceneTree")
		return
	reload_in_progress = true
	_sync_physics()                                                         # вызвавший уже вернул Engine.time_scale = 1 — физика нужна на время загрузки
	set_process(false); set_physics_process(false)
	if not use_loading: scene_tree.reload_current_scene.call_deferred(); return
	print("RELOAD t=", Time.get_ticks_msec())
	var ld := _loading_node()
	await scene_tree.process_frame
	if not is_inside_tree(): return
	ld.begin(reload_title)
	await scene_tree.process_frame; await scene_tree.process_frame
	if not is_inside_tree(): return
	scene_tree.reload_current_scene()

# Корпуса с вариациями строятся долго (разрезание сетки в GDScript), поэтому готовый набор частей хранится в Engine и копируется при перезагрузке сцены
func _ready() -> void:
	var startup_args := OS.get_cmdline_user_args()
	if "static_install_worker" in startup_args:
		set_process(false)
		set_physics_process(false)
		track_storage = TRACK_STORAGE_SCRIPT.new()
		track_storage.ensure_root()
		call_deferred("_run_static_install_worker", startup_args)
		return
	var startup_usec := Time.get_ticks_usec()
	var ready_t := Time.get_ticks_usec()
	track_storage = TRACK_STORAGE_SCRIPT.new()
	track_storage.ensure_root()
	print("[LOAD_STAGE]   storage ms=%.0f" % (float(Time.get_ticks_usec() - ready_t) / 1000.0)); ready_t = Time.get_ticks_usec()
	_load_cfg()
	print("[LOAD_STAGE]   cfg ms=%.0f" % (float(Time.get_ticks_usec() - ready_t) / 1000.0)); ready_t = Time.get_ticks_usec()
	var ua := OS.get_cmdline_user_args()
	shot_mode = "shot" in ua
	test_mode = "test" in ua
	evo_mode = "evo" in ua
	fly = "fly" in ua
	ram = "ram" in ua
	soak = "soak" in ua or fly or ram
	for a in ua:
		if a.begins_with("cam="): cam_mode = int(a.substr(4))
		if a.begins_with("max_speed_override="): diagnostic_max_speed_override = maxf(float(a.substr(19)), 0.0)
		if a.begins_with("scheme="): scheme = int(a.substr(7)); scheme_choice = scheme
		if a.begins_with("level="): cfg["level"] = int(a.substr(6))
		if a.begins_with("ship="): cfg["ship"] = int(a.substr(5))
		if a.begins_with("track="): track_seed = int(a.substr(6)); explicit_track = true
		if a.begins_with("len="): gen_len_km = float(a.substr(4))
		if a.begins_with("secs="): evo_secs = float(a.substr(5))
		if a.begins_with("out="): evo_out = a.substr(4)
		if a.begins_with("genes="): genes_path = a.substr(6)
		if a == "skill": evo_skill = true
		if a.begins_with("bot="): soak_bot = int(a.substr(4))
		if a.begins_with("soakv="): soak_vmax = float(a.substr(6))
		if a.begins_with("soakmax="): soak_max = float(a.substr(8))
		if a.begins_with("track_source=") or a.begins_with("track_mode="):
			var track_arg := a.get_slice("=", 1).to_upper()
			cfg["track_mode"] = "STATIC" if track_arg == "STATIC" else "GENERATED"
			cfg["track_source"] = "Static" if track_arg == "STATIC" else "Generated"
	static_mode = String(cfg.get("track_mode", "STATIC")) == "STATIC"
	cfg["track_id"] = track_storage.STATIC_TRACK_ID
	active_static_track_id = track_storage.STATIC_TRACK_ID if static_mode else ""
	static_unavailable = false
	static_track_verified = false
	static_track_error = ""
	static_track_root = ""
	static_manifest = {}
	if static_mode:
		var selected_track: Dictionary = track_storage.installed_track()
		if bool(selected_track.get("ok", false)):
			static_track_root = String(selected_track["root"])
			static_manifest = selected_track.get("manifest", {})             # манифест выпечки: его границы задают прямоугольную область рельефа
			static_track_verified = true
		else:
			static_unavailable = true
			static_track_error = String(selected_track.get("error", "Static-трасса не выбрана"))
			static_mode = false
	for a in ua:
		if a.begins_with("ab_slot="): ab_slot_request = int(a.substr(8))
	if static_mode and not STATIC_TRACK_RUNTIME.has_export(static_track_root):
		static_unavailable = true
		static_mode = false
		static_track_error = "Подготовленная Static-трасса отсутствует или повреждена. Её можно распаковать перед запуском гонки."
		push_warning(static_track_error)
	print("[LOAD_STAGE]   static ms=%.0f" % (float(Time.get_ticks_usec() - ready_t) / 1000.0)); ready_t = Time.get_ticks_usec()
	ship_profiles = SHIP_CATALOG_SCRIPT.load_ships()
	print("[LOAD_STAGE]   каталог ms=%.0f" % (float(Time.get_ticks_usec() - ready_t) / 1000.0)); ready_t = Time.get_ticks_usec()
	ship_names.clear()
	for profile in ship_profiles: ship_names.append(String(profile["name"]))
	if ship_profiles.is_empty():
		push_error("[SHIP_CATALOG] No valid ship profiles found")
		return
	var base_profile: Dictionary = SHIP_CATALOG_SCRIPT.load_base()             # боты — общий корпус: физика из базы, не из корабля игрока
	BOT_AERO_PROFILE = Dictionary(base_profile.get("aerodynamics", CARNIVAL_AERODYNAMICS.DEFAULT_PROFILE)).duplicate(true)
	bot_mass_kg = float(base_profile.get("mass_kg", C.MASS))
	bot_tune.clear()
	var base_motors: Dictionary = base_profile.get("motors", {})
	for motor_key in base_motors: bot_tune[motor_key] = float(base_motors[motor_key])
	ship_id = clampi(int(cfg.get("ship", 0)), 0, ship_profiles.size() - 1)
	active_ship_profile = ship_profiles[ship_id]
	ship_mass_kg = float(active_ship_profile.get("mass_kg", C.MASS))
	AERO_PROFILE = Dictionary(active_ship_profile.get("aerodynamics", CARNIVAL_AERODYNAMICS.DEFAULT_PROFILE)).duplicate(true)
	var motor_profile: Dictionary = active_ship_profile.get("motors", {})
	for motor_key in motor_profile: tune.v[motor_key] = float(motor_profile[motor_key])
	var has_shot := false
	for a2 in ua: if a2.begins_with("uishot="): has_shot = true
	use_loading = not (evo_mode or test_mode or shot_mode or soak or has_shot)
	if use_loading:
		set_process(false); set_physics_process(false)
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN: DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		loading = _loading_node()
		await get_tree().process_frame
		if not loading.active: loading.begin("Загрузка игры")                      # если экран уже показан перед перезагрузкой, название остаётся прежним
		await get_tree().process_frame
	if not explicit_track and not evo_mode:                                    # по умолчанию: длинная открытая трасса с развилками (около 650 км)
		track_seed = 11; gen_len_km = 650.0
	await _lt(0.02, "Шейдеры")
	var stage_t := startup_usec
	var sub_t := Time.get_ticks_usec()
	_make_shaders()
	print("[LOAD_STAGE]   шейдеры ms=%.0f" % (float(Time.get_ticks_usec() - sub_t) / 1000.0)); sub_t = Time.get_ticks_usec()
	_setup_input()
	print("[LOAD_STAGE]   ввод ms=%.0f" % (float(Time.get_ticks_usec() - sub_t) / 1000.0)); sub_t = Time.get_ticks_usec()
	performance_diag = PERFORMANCE_DIAGNOSTICS.new()
	performance_diag.name = "PerformanceDiagnostics"
	add_child(performance_diag)
	performance_diag.configure(self)
	print("[LOAD_STAGE]   диагностика ms=%.0f" % (float(Time.get_ticks_usec() - sub_t) / 1000.0))
	print("[LOAD_STAGE] подготовка ms=%.0f" % (float(Time.get_ticks_usec() - stage_t) / 1000.0)); stage_t = Time.get_ticks_usec()
	await _lt(0.04, "Трасса")
	var track_started := Time.get_ticks_usec()
	_build_track()
	print("[RACE_GEOMETRY] seed=%d open=%s centerline_m=%.1f race_route_m=%.1f finish_tail_m=%.1f cuts=%d" % [track_seed, str(track_open), trk_len, race_len, trk_len - race_len, branches.size()])
	track_generation_ms = float(Time.get_ticks_usec() - track_started) / 1000.0
	print("[LOAD_STAGE] трасса ms=%.0f" % (float(Time.get_ticks_usec() - stage_t) / 1000.0)); stage_t = Time.get_ticks_usec()
	await _lt(0.08, "Мир")
	_build_world()
	print("[LOAD_STAGE] мир ms=%.0f" % (float(Time.get_ticks_usec() - stage_t) / 1000.0)); stage_t = Time.get_ticks_usec()
	if static_mode:
		static_runtime = STATIC_TRACK_RUNTIME.new()
		static_runtime.name = "StaticTrackRuntime"
		add_child(static_runtime)
		var presentation_started := Time.get_ticks_usec()
		if static_runtime.load_presentation(terr_mat, static_track_root, static_manifest):
			presentation_load_ms = float(Time.get_ticks_usec() - presentation_started) / 1000.0
		else:
			static_unavailable = true
			static_track_error = "Не удалось загрузить подготовленную Static-трассу. Попробуйте распаковать её заново."
			static_mode = false
			static_runtime.queue_free(); static_runtime = null
	if static_mode and static_runtime != null: _build_far_field(_region_rect())   # Static: за прямоугольной областью выпечки — плоскости дальнего поля
	await _lt(0.10, "Ваш корабль")
	var ship_started := Time.get_ticks_usec()
	_build_ship()
	print("[LOAD_STAGE] корабль ms=%.0f" % (float(Time.get_ticks_usec() - ship_started) / 1000.0))
	await _lt(0.30, "Рельеф")
	if evo_mode: _preload_evo()
	else:
		var terrain_load_started := Time.get_ticks_usec()
		_preload_chunks()
		if not static_mode: generated_preload_ms = float(Time.get_ticks_usec() - terrain_load_started) / 1000.0
	print("[LOAD_STAGE] рельеф ms=%.0f" % (float(Time.get_ticks_usec() - stage_t) / 1000.0)); stage_t = Time.get_ticks_usec()
	await _spawn_bots()
	print("[LOAD_STAGE] соперники ms=%.0f" % (float(Time.get_ticks_usec() - stage_t) / 1000.0)); stage_t = Time.get_ticks_usec()
	if static_mode and static_runtime != null:
		static_runtime.configure(ship, terr_mat)
	initial_track_load_ms = float(Time.get_ticks_usec() - startup_usec) / 1000.0
	performance_diag.announce_startup_complete()
	await _lt(0.94, "Интерфейс")
	_build_arches()
	_build_cut_props()
	_build_hud()
	print("[LOAD_STAGE] интерфейс ms=%.0f  всего ms=%.0f" % [float(Time.get_ticks_usec() - stage_t) / 1000.0, float(Time.get_ticks_usec() - startup_usec) / 1000.0])
	log_disabled = "no_flight_log" in ua
	cam = Camera3D.new(); cam.far = 90000.0; cam.fov = 70.0; add_child(cam)
	_reset()
	if evo_mode: ship.freeze = true; ship.global_position = Vector3(300000.0, 1000.0, 300000.0)
	for ua2 in OS.get_cmdline_user_args():
		if ua2.begins_with("uishot="): ui_shot = ua2.substr(7)
		if ua2.begins_with("tourc="): tour_c = int(ua2.substr(6))
	if soak: _dev()._soak_begin()
	elif "speedtest" in ua: _dev()._speedtest_begin()
	elif not (evo_mode or test_mode or shot_mode or ui_shot != "" or (Engine.has_meta("skip_menu") and not static_unavailable)):
		ui.open_menu()
		if Engine.has_meta("menu_sel"): ui.sel = int(Engine.get_meta("menu_sel")); Engine.remove_meta("menu_sel"); ui._refresh_items()
	elif Engine.has_meta("skip_menu") and music_ok(): begin_intro()
	if use_loading:
		loading.progress(1.0, "Готово"); loading.finish(); print("LOADED t=", Time.get_ticks_msec())
		set_process(true); set_physics_process(true)

func _run_static_install_worker(args: PackedStringArray) -> void:
	var status_path := "user://tracks/.jobs/static_seed11_install.json"
	var cancel_path := "user://tracks/.jobs/static_seed11_install.cancel"
	for arg in args:
		if arg.begins_with("status="): status_path = arg.substr(7)
		elif arg.begins_with("cancel="): cancel_path = arg.substr(7)
	var result: Dictionary = await track_storage.install_static_track(status_path, cancel_path, self)
	print("STATIC_INSTALL_WORKER_FINISHED ", JSON.stringify(result))
	get_tree().quit(0 if bool(result.get("ok", false)) else 2)

func start_static_install() -> Dictionary:
	if track_worker_pid > 0 and OS.is_process_running(track_worker_pid): return {"ok": false, "error": "Распаковка уже выполняется."}
	var jobs_root := "user://tracks/.jobs"
	var mkdir_err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(jobs_root))
	if mkdir_err != OK: return {"ok": false, "error": "Не удалось создать служебный каталог распаковки (%d)." % mkdir_err}
	var job_id := "static_seed11_install"
	var status_path := jobs_root.path_join(job_id + ".json")
	var cancel_path := jobs_root.path_join(job_id + ".cancel")
	var stale_cancel := ProjectSettings.globalize_path(cancel_path)
	if FileAccess.file_exists(stale_cancel): DirAccess.remove_absolute(stale_cancel)
	var initial := FileAccess.open(status_path, FileAccess.WRITE)
	if initial == null: return {"ok": false, "error": "Не удалось создать файл состояния распаковки (%d)." % FileAccess.get_open_error()}
	initial.store_string(JSON.stringify({"status": "starting", "message": "Запуск StaticTrackExportJob", "completed_chunks": 0, "total_chunks": 0, "progress": 0.0}) + "\n")
	initial.close()
	var args := PackedStringArray(["--headless"])
	if OS.has_feature("editor"):
		args.append("--path"); args.append(ProjectSettings.globalize_path("res://"))
	args.append_array(PackedStringArray(["--", "static_install_worker", "status=" + status_path, "cancel=" + cancel_path]))
	track_worker_pid = OS.create_process(OS.get_executable_path(), args, false)
	if track_worker_pid < 0:
		track_worker_pid = -1
		return {"ok": false, "error": "Не удалось запустить процесс распаковки."}
	track_worker_id = job_id
	track_worker_status = JSON.stringify({"status": "starting", "message": "Запуск StaticTrackExportJob", "completed_chunks": 0, "total_chunks": 0, "progress": 0.0})
	track_worker_poll = 0
	return {"ok": true}

func poll_static_install(_dt: float) -> Dictionary:
	if track_worker_pid <= 0: return {}
	var now_ms := Time.get_ticks_msec()
	if track_worker_poll > 0 and now_ms - track_worker_poll < 200: return {"running": true, "message": track_worker_status}
	track_worker_poll = now_ms
	var status_path := "user://tracks/.jobs".path_join(track_worker_id + ".json")
	if FileAccess.file_exists(status_path):
		var status_parser := JSON.new()
		if status_parser.parse(FileAccess.get_file_as_string(status_path)) == OK and status_parser.data is Dictionary:
			track_worker_status = JSON.stringify(status_parser.data)
	var running := OS.is_process_running(track_worker_pid)
	if not running:
		track_worker_pid = -1
		var status: Dictionary = {}
		if FileAccess.file_exists(status_path):
			var final_parser := JSON.new()
			if final_parser.parse(FileAccess.get_file_as_string(status_path)) == OK and final_parser.data is Dictionary: status = final_parser.data
		if str(status.get("status", "")) == "ready":
			return {"running": false, "status": "ready"}
		return {"running": false, "status": str(status.get("status", "interrupted")), "message": str(status.get("message", "Распаковка завершилась без публикации трассы"))}
	return {"running": true, "message": track_worker_status}

var tile_buckets := {}
func _ahead_points(sp: Vector2) -> Array:                                   # точки по трассе впереди корабля (1, 2 и 3.5 с полёта): там плитки нужны раньше, чем корабль долетит
	var pts: Array = []
	var spd := ship.linear_velocity.length()
	var q := _tq3(sp.x, sp.y)
	if q.x < 1e8 and spd > 30.0 and q.z >= float(C.SPUR_BASE) - 0.5:             # в тупике плитки грузятся вдоль самого тупика
		var qr := _tq3_raw(sp.x, sp.y); var spr: Dictionary = spurs[int(qr.z) - C.SPUR_BASE]; var spp: PackedVector2Array = spr["pts"]; var spc: PackedFloat32Array = spr["cum"]
		var k0 := clampi(int(qr.y / 500.0), 0, spp.size() - 2)
		var tg2 := (spp[k0 + 1] - spp[k0]).normalized()
		var fw2 := Vector2(-ship.global_transform.basis.z.x, -ship.global_transform.basis.z.z)
		var sg2 := 1.0 if tg2.dot(fw2) >= 0.0 else -1.0
		for tt in C.AHEAD_T:
			var dk := clampf(qr.y + sg2 * maxf(spd, 250.0) * tt, 0.0, float(spr["len"]))
			var kk := clampi(int(dk / 500.0), 0, spp.size() - 2)
			pts.append(spp[kk].lerp(spp[kk + 1], clampf((dk - spc[kk]) / 500.0, 0.0, 1.0)))
	elif q.x < 1e8 and spd > 30.0:
		var path := int(q.z); var sc := 1.0
		if path >= 1 and path <= branches.size(): sc = float(branches[path - 1]["sc"])
		var fw := Vector2(-ship.global_transform.basis.z.x, -ship.global_transform.basis.z.z)
		var tg: Vector2 = (_track_at_p(q.y, path) as Array)[1]
		var sg := 1.0 if tg.dot(fw) >= 0.0 else -1.0
		for tt in C.AHEAD_T: pts.append((_track_at_p(q.y + sg * maxf(spd, 250.0) * tt / sc, path) as Array)[0])
	return pts

var stream_f: FileAccess
var stream_max_us := 0
var stream_built := 0
var stream_t := 0
func _slog(msg: String) -> void:                                           # лог подгрузки рельефа: user://stream.log
	if stream_f == null: stream_f = FileAccess.open("user://soak_stream.log" if soak else "user://stream.log", FileAccess.WRITE)
	if stream_f != null: stream_f.store_line("%.1f %s" % [Time.get_ticks_msec() / 1000.0, msg]); stream_f.flush()

var job_cap := 48
var want_c := {}
var score_c := {}
func _build_ready(max_build: int, budget_us: int) -> void:
	var t_us := Time.get_ticks_usec()
	chunk_mutex.lock()
	var ready := chunk_data.keys()
	chunk_mutex.unlock()
	ready.sort_custom(func(a, b): return float(score_c.get(a, 1e9)) < float(score_c.get(b, 1e9)))
	var r2 := ready.filter(func(k): return k.z == 2)                           # грубые без коллизии строятся дёшево: у них свой бюджет
	var r1 := ready.filter(func(k): return k.z != 2)
	var built := 0
	for pass_i in 2:
		var lst: Array = r2 if pass_i == 0 else r1
		var bud := 1500 if (pass_i == 0 and budget_us > 0) else budget_us
		var mxb := 12 if (pass_i == 0 and budget_us > 0) else max_build
		built = 0; t_us = Time.get_ticks_usec()
		_build_list(lst, mxb, bud, t_us)
	stream_max_us = maxi(stream_max_us, Time.get_ticks_usec() - t_us)

var detail_swap_t := 0.0
var chunk_tick := 0                      # свой счётчик кадров отрисовки: frame стоит, когда время остановлено (меню, пауза)
var hull_aabb := AABB(Vector3(-24, -6, -28), Vector3(48, 12, 56))
func _exit_tree() -> void:
	for dev in Input.get_connected_joypads(): Input.stop_joy_vibration(dev)     # не оставляем геймпад вибрировать после выхода/аварийного закрытия
	_log_close("application_exit")
	for k in chunk_jobs.keys(): WorkerThreadPool.wait_for_task_completion(chunk_jobs[k])
	chunk_jobs.clear()

func _preload_evo() -> void:
	# обучение: рельеф вдоль всей трассы грубой сеткой (lod 1, шаг ~62 м) и только коллизия, без картинки
	var t0 := Time.get_ticks_msec()
	for k in track_tiles.keys(): chunk_jobs[Vector3i(k.x, k.y, 1)] = WorkerThreadPool.add_task(_gen_tile.bind(Vector3i(k.x, k.y, 1)))
	for key in chunk_jobs.keys(): WorkerThreadPool.wait_for_task_completion(chunk_jobs[key])
	chunk_jobs.clear()
	chunk_mutex.lock(); var keys := chunk_data.keys(); chunk_mutex.unlock()
	for key in keys:
		var arr = chunk_data[key]
		var am := ArrayMesh.new(); var ar := []; ar.resize(Mesh.ARRAY_MAX)
		ar[Mesh.ARRAY_VERTEX] = arr[0]; ar[Mesh.ARRAY_NORMAL] = arr[1]; ar[Mesh.ARRAY_INDEX] = arr[2]
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ar)
		var body := StaticBody3D.new(); var cs := CollisionShape3D.new(); var tri := am.create_trimesh_shape(); tri.backface_collision = true
		cs.shape = tri; body.add_child(cs); add_child(body)
	chunk_data.clear()
	print("evo terrain ms=", Time.get_ticks_msec() - t0, " tiles=", keys.size())

# После финиша: торможение вдоль скорости с запасом до ближайшей стены (по формуле высоты), затем зависание
# Боты летят на тех же моторах и параметрах (tuning.json), что и игрок; ИИ выдаёт усилия моторов напрямую (кривые органов управления — только для человека)
# --- Подстройка ботов под игрока (только в настоящей гонке; в обучении и тестах боты честные) ---
var bot_run_t := 0.0                                                       # секунд с момента старта (для «втопить на старте»)
# Упрощённый режим бота вне зоны видимости: едет по рельсам трассы со средней скоростью × подстройка, без физики и столкновений
func _race_tex(path: String) -> Texture2D:                                  # тяжёлые PNG держим в Engine: перезагрузка сцены не декодирует их заново
	var ck := "rtex_" + path.md5_text()
	if bool(cfg.get("tex_cache", true)) and Engine.has_meta(ck): return Engine.get_meta(ck)
	var t: Texture2D = load(path)
	if bool(cfg.get("tex_cache", true)): Engine.set_meta(ck, t)
	return t

func _scaled_shape(shp: ConvexPolygonShape3D, sc: float) -> ConvexPolygonShape3D:
	if sc != 1.0:
		var pts := shp.points
		for i in pts.size(): pts[i] *= sc
		shp.points = pts
	return shp

var marker_geo_cache := {}
func _marker_instance_params(mi: MeshInstance3D, surf: int, is_player := false) -> void:         # центр шара ореола в осях меша: вокруг него масштабируется ореол
	var key := "%d:%d" % [mi.mesh.get_instance_id(), surf]
	if not marker_geo_cache.has(key):
		var vs: PackedVector3Array = mi.mesh.surface_get_arrays(surf)[Mesh.ARRAY_VERTEX]
		var c := Vector3.ZERO
		for v in vs: c += v
		marker_geo_cache[key] = c / float(maxi(vs.size(), 1))
	mi.set_instance_shader_parameter("mctr", marker_geo_cache[key]); mi.set_instance_shader_parameter("big", 1.0 if is_player else 0.0)      # у корабля игрока ореолы большие и яркие на любой дистанции

func _lens_info(mi: MeshInstance3D) -> Dictionary:                         # центр линзы и направление луча в осях меша (низ: вниз, верх: вперёд)
	for si in mi.mesh.get_surface_count():
		var cm := mi.mesh.surface_get_material(si)
		if cm != null and cm.resource_name == "MAT_Lamp_Lens":
			var vs: PackedVector3Array = mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			var c := Vector3.ZERO
			for v in vs: c += v
			return {"c": c / float(maxi(vs.size(), 1)), "dir": Vector3.DOWN if String(mi.name).begins_with("SM_Spotlight_Belly") else Vector3.FORWARD}
	return {}

func _make_spot(mi: MeshInstance3D) -> SpotLight3D:                        # настоящий свет: прожектор над носом смотрит вперёд
	var li := _lens_info(mi)
	if li.is_empty(): return null
	var sl := SpotLight3D.new()
	sl.light_color = Color(1.0, 0.93, 0.78); sl.light_energy = 4.0; sl.spot_range = 700.0; sl.spot_angle = 20.0; sl.spot_angle_attenuation = 0.8; sl.shadow_enabled = false
	sl.position = mi.transform * ((li["c"] as Vector3) + (li["dir"] as Vector3) * 0.5); sl.rotation_degrees = Vector3(-2.0, 0.0, 0.0)
	ship.add_child(sl)
	return sl

# --- упрощённая модель дальнего соперника (ship_lod.gd; запекается tools/bake_ship_lod.gd в ships/<корабль>/lod/) ---
var core_geo_cache := {}                                                   # меш + поверхность -> [центр, ось, радиус] светящегося ядра (в осях меша)
# Препятствия срезок: у извилистых — карнизы-козырьки над руслом (верхние ярусы смыкаются в узкую щель, русло внизу шире), у «ушка» — поперечная стенка
# с очень узкой горизонтальной расщелиной (60 × 24 м) и огнями по краям.
# Съёмка прохождения бота по срезкам: -- uishot=tour. Бот телепортируется на подлёт к точке, камера за ним, снимок в момент прохождения.
func _cut_frame(pts: PackedVector2Array, dist: float) -> Array:               # точка, касательная и нормаль на расстоянии dist вдоль ветки
	var acc := 0.0
	for i in range(1, pts.size()):
		var seg := pts[i].distance_to(pts[i - 1])
		if acc + seg >= dist:
			var t := (dist - acc) / maxf(seg, 0.001); var tg := (pts[i] - pts[i - 1]).normalized()
			return [pts[i - 1].lerp(pts[i], t), tg, Vector2(-tg.y, tg.x)]
		acc += seg
	var tg2 := (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
	return [pts[pts.size() - 1], tg2, Vector2(-tg2.y, tg2.x)]

func _wall_dist(p: Vector2, n: Vector2, side: float, y: float) -> float:       # на каком расстоянии от оси стена каньона достигает высоты y
	for d in range(60, 3200, 40):
		var q := p + n * side * float(d)
		if height(q.x, q.y) >= y: return float(d)
	return -1.0

func _color_cps() -> void:
	for i in cps.size():
		var m := cps[i].material_override as StandardMaterial3D
		var col := Color(0.2, 1.0, 0.4) if i == next_cp else (Color(0.3, 0.3, 0.35) if i > next_cp else Color(0.15, 0.4, 0.8))
		m.albedo_color = col; m.emission = col; m.emission_energy_multiplier = 3.0 if i == next_cp else 0.6

func _reset() -> void:
	p_min_level = _lvl(); p_level_prev = _lvl(); p_level_changed = false
	p_full_thr_t = -1.0; p_full_thr_ok = true
	for d in debris: if is_instance_valid(d): d.queue_free()
	debris.clear()
	if frame > 0:
		_reload_game(); return
	ship.global_transform = Transform3D(Basis.IDENTITY, player_start)
	ship.linear_velocity = Vector3.ZERO; ship.angular_velocity = Vector3.ZERO
	hold_alt = player_start.y
	next_cp = 0; race_t = 0.0; racing = false; _color_cps()

func _load_cfg() -> void:
	var cf := ConfigFile.new()
	var has_cf := cf.load(C.CFG_PATH) == OK
	for ua in OS.get_cmdline_user_args():
		if ua.begins_with("tuning="): tune.path_override = ua.substr(7)
	if not tune.load_file() and has_cf:
		for k in ["lift_max", "lift_boost", "hold_kp", "hold_kd", "lift_cos", "lift_side"]:
			if cf.has_section_key("controls", k): tune.v[k] = float(cf.get_value("controls", k))
		if cf.has_section_key("controls", "lift_ramp"): tune.v["lift.time"] = float(cf.get_value("controls", "lift_ramp"))
		tune.save_file()
	_load_keys(cf if has_cf else null)
	_load_pad(cf if has_cf else null)
	if not has_cf: return
	for k in cfg: cfg[k] = cf.get_value("controls", k, cfg[k])
	var warn_seen_missing := not cf.has_section_key("controls", "pause_level_warn_seen")       # миграция старых конфигов: новый флаг предупреждения о смене сложности
	cfg["pause_level_warn_seen"] = bool(cfg.get("pause_level_warn_seen", false))
	cfg["smoke_quality"] = clampi(int(cfg.get("smoke_quality", SMOKE_QUALITY_SIMPLE)), SMOKE_QUALITY_OFF, SMOKE_QUALITY_REALISTIC)
	if not cf.has_section_key("controls", "track_mode"):
		cfg["track_mode"] = "STATIC" if String(cfg.get("track_source", "Static")) == "Static" else "GENERATED"
	if not cf.has_section_key("controls", "track_id"): cfg["track_id"] = ""
	cfg["track_source"] = "Static" if String(cfg.get("track_mode", "STATIC")) == "STATIC" else "Generated"
	scheme = int(cf.get_value("controls", "scheme", scheme))
	scheme_choice = scheme
	cam_mode = clampi(int(cfg["cam_view"]), 0, CAM_MODES.size() - 1)
	
	var stored := String(cf.get_value("controls", "sig", ""))
	var side := _read_sig_file()
	
	# Считываем версию из файла. Если её там нет (v0.1.1 и ниже) — считаем её "0.1.1"
	var file_version := String(cf.get_value("controls", "version", "0.1.1"))
	
	# 1. Сначала проверяем по новому стабильному алгоритму v0.1.2
	var now := _progress_sig()
	var ok := (stored == now and (side == "" or side == now)) or (stored == "" and (side == "" or side == now))
	
	# 2. Легаси-проверку запускаем ТОЛЬКО если файл пришёл из старых версий (ниже 0.1.2)
	if not ok and stored != "" and file_version.naturalcasecmp_to("0.1.2") < 0:
		Engine.set_meta("use_legacy_sig", true)
		var legacy_now := _progress_sig()
		Engine.remove_meta("use_legacy_sig")
		
		if stored == legacy_now and (side == "" or side == legacy_now):
			ok = true
			# Старое сохранение успешно распознано! 
			# Перезаписываем его. Функция _save_cfg() автоматически добавит "version": "0.1.2" и чистый хэш
			_save_cfg() 
			print("Выполнена безопасная миграция файла сохранения с версии " + file_version + " на " + APP_VERSION)

	if not ok and not (evo_mode or test_mode or soak or shot_mode):
		cfg["ach"] = {}; cfg["rec"] = {}; cfg["stats"] = {}; tamper_flag = true; _save_cfg()
	elif stored == "" or warn_seen_missing: _save_cfg()

# Подпись прогресса (достижения, рекорды, статистика): если файл правили руками, при старте подпись не сойдётся
var tamper_flag := false
func _canon(v) -> String:
	if v is Dictionary:
		var ks := (v as Dictionary).keys(); ks.sort_custom(func(a, b): return String(a) < String(b))
		var s := "{"
		for k in ks: s += String(k) + ":" + _canon(v[k]) + ","
		return s + "}"
	if v is Array:
		var s2 := "["
		for e in v: s2 += _canon(e) + ","
		return s2 + "]"
	if v is float or v is int: 
		# Если включен режим миграции, вызываем оригинальный проблемный вариант
		if Engine.has_meta("use_legacy_sig"):
			return "%.9g" % float(v)
		return String.num(float(v), 9)
	return str(v)



func _progress_sig() -> String:
	return (C.SIG_SALT + _canon({"ach": cfg.get("ach", {}), "rec": cfg.get("rec", {}), "stats": cfg.get("stats", {})})).sha256_text()

func _read_sig_file() -> String:
	if not FileAccess.file_exists(C.SIG_PATH): return ""
	var f := FileAccess.open(C.SIG_PATH, FileAccess.READ)
	return f.get_as_text().strip_edges() if f != null else ""

func _save_cfg() -> void:
	var cf := ConfigFile.new()
	cfg["version"] = APP_VERSION # Принудительно пишем актуальную версию перед хэшированием
	cfg["track_mode"] = "STATIC" if String(cfg.get("track_mode", "STATIC")) == "STATIC" else "GENERATED"
	cfg["track_source"] = "Static" if cfg["track_mode"] == "STATIC" else "Generated"
	for k in cfg: cf.set_value("controls", k, cfg[k])
	cf.set_value("controls", "scheme", scheme_choice)
	var sig := _progress_sig(); cf.set_value("controls", "sig", sig)
	var sf := FileAccess.open(C.SIG_PATH, FileAccess.WRITE)
	if sf != null: sf.store_string(sig)
	_pd().save_config(cf)
	cf.save(C.CFG_PATH)

func _menu_text() -> String:
	var t := "НАСТРОЙКИ УПРАВЛЕНИЯ (сохраняются автоматически)\n\n"
	for i in C.MENU_ITEMS.size():
		var key: String = C.MENU_ITEMS[i][0]
		var val := ""
		if key == "scheme": val = "схема %d" % (scheme_choice + 1)
		elif key == "level": val = LEVEL_NAMES[_lvl()]
		elif key == "deadzone": val = "%.2f" % cfg[key]
		elif key == "tech": val = "F6"
		else: val = "ВКЛ" if cfg[key] else "выкл"
		t += ("▶ " if i == menu_i else "   ") + C.MENU_ITEMS[i][1] + "  [" + val + "]\n"
	t += "\nВверх/вниз выбрать, Enter / A / вправо изменить, Esc / L3 закрыть"
	return t

func _menu_step(dir: int) -> void:
	var key: String = C.MENU_ITEMS[menu_i][0]
	if key == "scheme":
		scheme_choice = 1 - scheme_choice
		if _lvl() != 4: scheme = scheme_choice
	elif key == "level":
		cfg[key] = posmod(int(cfg[key]) + dir, 5)
		if int(cfg[key]) != 4: scheme = scheme_choice
	elif key == "deadzone":
		var i := C.DEADZONES.find(cfg[key]); if i < 0: i = 2
		cfg[key] = C.DEADZONES[clampi(i + dir, 0, C.DEADZONES.size() - 1)]
	elif key == "tech": menu_open = false; _set_tech(true)
	else: cfg[key] = not cfg[key]
	_save_cfg()

# Перекос тяги при потере моторов: оставшиеся моторы несут общую тягу поровну, и их общий момент относительно центра масс сдвигается
func _physics_process(dt: float) -> void:
	frame += 1
	if dt > 0.0: _sync_physics()                                               # шаг с ненулевым dt: мир разморожен (в т.ч. после прямого присваивания Engine.time_scale)
	elif not physics_frozen: _set_physics_frozen(true)                        # нулевой dt — кадр заморожен: физику выключаем сразу, не дожидаясь _process
	if physics_frozen: return                                               # мир заморожен: силы не прикладываем — иначе Jolt накопит их за всю паузу
	if speedtest_active: _dev()._speedtest_frame(dt)
	var log_basis := ship.global_transform.basis
	var log_local_velocity_now := log_basis.inverse() * ship.linear_velocity
	log_local_delta_velocity_tick = log_local_velocity_now - log_prev_local_velocity if log_prev_local_velocity_valid else Vector3.ZERO
	log_prev_local_velocity = log_local_velocity_now
	log_prev_local_velocity_valid = true
	log_gravity_local_accel = log_basis.inverse() * ship.get_gravity()
	log_engine_force_world = Vector3.ZERO
	log_assist_force_world = Vector3.ZERO
	log_engine_force_local = Vector3.ZERO
	log_assist_force_local = Vector3.ZERO
	if unstick_cd > 0.0: unstick_cd -= dt
	if frame > 3 and dt > 0.0:
		var vv := ship.linear_velocity
		var accel_raw := (vv - prev_v_c) / dt
		var accel_filter := 1.0 - exp(-dt / 0.12)
		acc_s = lerpf(acc_s, accel_raw.length(), accel_filter)
		accel_vec_s = accel_vec_s.lerp(accel_raw, accel_filter)
		prev_v_c = vv
	if evo_mode:                                                      # обучение: игрока нет, считаем только ботов
		if start_t > 0.0: start_t -= dt
		else: evo_t += dt
		_step_bots(dt)
		if frame > (evo_secs + 4.0) * 60.0:
			var res := []
			for b in bots: res.append({"prog": (race_len * (1.0 + (evo_t - float(b["fin_t"])) / maxf(evo_t, 1.0)) if b["fin"] else minf(float(b["prog"]), race_len)), "fin": float(b["fin_t"]) if b["fin"] else -1.0, "det": int(b.get("det", 0)), "br": branches.size(), "path": int(b["path"]), "hits": int(b["hits"]), "resp": int(b["resp"]), "lost": int(b["ptot"]) - (b["parts"] as Dictionary).size(), "above": float(b.get("above", 0.0))})
			var f := FileAccess.open(evo_out, FileAccess.WRITE); f.store_string(JSON.stringify(res)); f.close()
			get_tree().quit()
		return
	if ram: _dev()._ram_step(dt); return
	if fly: _dev()._fly_step(dt); return
	if soak: _dev()._soak_sync()
	if impact_cd > 0.0: impact_cd -= dt
	if ship.get_contact_count() > 0:
		last_contact_f = frame
		var cst := PhysicsServer3D.body_get_direct_state(ship.get_rid())
		if cst != null and cst.get_contact_count() > 0:
			var csum := Vector3.ZERO
			for ci in cst.get_contact_count(): csum += cst.get_contact_local_position(ci)
			last_contact_pos = csum / float(cst.get_contact_count()); last_contact_pos_ok = true
	if racing and not p_fin:
		var psp := ship.linear_velocity.length()
		if p_hit_cd > 0.0: p_hit_cd -= dt
		elif p_hit_pv - psp > 8.0 and frame - last_contact_f <= 24: p_hits += 1; p_hit_cd = 0.25
		p_hit_pv = psp
	if ship.linear_velocity.length() > _max_speed_limit(): ship.linear_velocity = ship.linear_velocity.limit_length(_max_speed_limit())
	if frame > 10 and ship.global_position.y < -30.0:                  # спасалка: корабль провалился под рельеф (отрицательная высота) — поднять над землёй
		var sp0 := ship.global_position; var hr := height(sp0.x, sp0.z)
		ship.global_position = Vector3(sp0.x, hr + 400.0, sp0.z)
		ship.linear_velocity = Vector3(ship.linear_velocity.x, maxf(ship.linear_velocity.y, 0.0), ship.linear_velocity.z)
		_log_event("RESCUE below ground y=%d" % int(sp0.y))
	var ctrl := _read_controls(dt)
	if (ui != null and ui.state == "results") or p_fin or p_dsq: ctrl = {"thr": 0.0, "lift": 0.0, "gyro": Vector3.ZERO, "tr": Vector3.ZERO, "shl": Vector3.ZERO, "shr": Vector3.ZERO, "boost": 0.0}
	if start_t > 0.0: ctrl["thr"] = 0.0
	var hold_start := start_t > 0.0 and not (soak or ram or fly or evo_mode or test_mode)           # до старта корабль стоит намертво: ни взлётные, ни маневровые, ни случайные нажатия его не сдвинут
	if hold_start:
		ctrl = {"thr": 0.0, "lift": 0.0, "gyro": Vector3.ZERO, "tr": Vector3.ZERO, "shl": Vector3.ZERO, "shr": Vector3.ZERO, "boost": 0.0}
		if not ship.freeze: ship.freeze = true; start_frozen = true
		ship.linear_velocity = Vector3.ZERO; ship.angular_velocity = Vector3.ZERO
	elif start_frozen:
		start_frozen = false; ship.freeze = false; ship.linear_velocity = Vector3.ZERO; ship.angular_velocity = Vector3.ZERO; hold_alt = ship.global_position.y
	if _reset_now: _reset_now = false; _reset()
	if test_mode and not speedtest_active: ctrl = _test_controls()
	last_ctrl = ctrl
	_track_stats(dt)
	var bs := ship.global_transform.basis
	var m := ship_mass_kg
	# --- тяговые: вперёд (-Z), без тормоза ---
	thr = move_toward(thr, 0.0 if motors_off else ctrl["thr"], P("main_spool") * dt)                    # «Моторы выкл»: тяга спулится до нуля
	var f_main := bs * Vector3(0, 0, -1) * m * P("main_acc") * thr * _remaining("main")
	ship.apply_central_force(f_main)
	log_engine_force_world += f_main
	_apply_atmospheric_drag(ship, AERO_PROFILE)
	var lv := _lvl()
	if (p_fin or p_dsq) and lv == 4: lv = 3                                             # после финиша автопилот работает как у Ветерана: тормозит и держит высоту
	if prev_lvl < 0: prev_lvl = lv
	if lv != 4 and prev_lvl == 4: assist = true                             # ушли с Киборга: вернуть стабилизацию
	prev_lvl = lv
	if lv == 4: scheme = 1; assist = false                                  # Киборг: схема 2, никаких стабилизаций
	else: scheme = scheme_choice                                          # остальные уровни: выбранная игроком схема (выбор на Киборге не затирается)
	if p_fin or p_dsq: _finish_brake(ship, m); ship.angular_velocity *= 0.985
	var sl: Array = C.LEVEL_SLIP[lv]
	if float(sl[0]) > 0.0 or float(sl[1]) > 0.0:                          # гашение скорости поперёк носа: вбок и вверх-вниз по осям корабля, сильнее при тяге главных
		var lvel := ship.linear_velocity
		var fs := -(bs.x * bs.x.dot(lvel) * float(sl[0]) + bs.y * bs.y.dot(lvel) * float(sl[1])) * P("slip_scale") * (1.0 + float(sl[2]) * thr)
		if fs.length() > P("slip_amax"): fs = fs.normalized() * P("slip_amax")
		ship.apply_central_force(fs * m)
		log_assist_force_world += fs * m
	if lv > 1: ship.apply_torque(_skew_torque(engines, parts, "main", bs * Vector3(0, 0, -1), f_main.length(), bs, ship.center_of_mass))
	# --- взлётные: удержание высоты, тяга вдоль «верха» корабля ---
	var up := bs.y
	var cos_t := up.dot(Vector3.UP)
	var y := ship.global_position.y
	var vy := ship.linear_velocity.y
	var g := G if gravity_on else 0.0
	var tmax := m * G * P("lift_max") * _remaining("lift") * (1.0 + P("lift_side") * (1.0 - maxf(cos_t, 0.0)))   # при крене на бок тяга растёт, чтобы гасить боковую инерцию
	var t_nom := m * g / clampf(cos_t, P("lift_cos"), 1.0)
	var t_lift := 0.0
	var boost_dump := Vector3.ZERO
	var idle_slide := Vector3.ZERO
	var li_raw: float = ctrl["lift"]
	if absf(li_raw) > 0.05: lift_hold += dt
	else: lift_hold = 0.0
	var li := signf(li_raw) * tune.effort("lift", lift_hold / tune.time_of("lift")) if absf(li_raw) > 0.05 else 0.0
	if absf(li_raw) > 0.05 and not motors_off:
		hold_alt = y
		# форсаж: полная тяга вдоль верха корабля (боковая составляющая сильная), но вертикальная часть ограничена cos^lift_boost_tilt
		var t_top := m * G * P("lift_max") * _remaining("lift") * P("lift_boost")       # тяга при полном усилии форсажа (в горизонте)
		t_lift = m * g + (t_top - m * g) * li if li > 0 else m * g * (1.0 + P("lift_down") * li)
		dbg["want"] = t_lift
		if li > 0 and cos_t > 0.0:
			var cap := t_lift * pow(cos_t, P("lift_boost_tilt"))
			dbg["cap"] = cap
			var fv := minf(t_lift, tmax) * cos_t
			if fv > cap: boost_dump = Vector3.DOWN * (fv - cap)
	elif gravity_on and not motors_off:
		dbg["want"] = 0.0; dbg["cap"] = 0.0
		var a_c := P("hold_kp") * (hold_alt - y) - P("hold_kd") * vy
		if P("hold_acc_max") > 0.0: a_c = minf(a_c, P("hold_acc_max") * pow(maxf(cos_t, 0.0), P("hold_tilt_pow")))      # в крене удержание высоты не раскачивается на полную: корабль больше проваливается
		t_lift = m * (g + a_c) / clampf(cos_t, P("lift_cos"), 1.0)
		idle_slide = Vector3(up.x, 0.0, up.z) * m * g * P("lift_idle_slide")
		if lv == 4: t_lift = 0.0; idle_slide = Vector3.ZERO                  # Киборг: удержания высоты нет, взлётные только вручную      # на холостых взлётных небольшой крен/тангаж даёт усиленный боковой снос
	if cos_t < P("lift_inv_cos") and t_lift > 0.0: t_lift = minf(tmax, m * G * P("lift_max") * _remaining("lift")) * (1.0 if absf(li_raw) > 0.05 else P("lift_inv_power"))          # вверх ногами: само не включается (lift_inv_power), но ручной форсаж работает на полную моторы не держат, а валят корабль вниз на полной тяге
	dbg["inv"] = 1 if cos_t < P("lift_inv_cos") else 0
	dbg["limit"] = "tmax" if t_lift > tmax else ("li_ramp" if (absf(li_raw) > 0.05 and absf(li) < tune.v["lift.max"] * 0.999) else ("li_max" if absf(li_raw) > 0.05 else ""))   # tmax = упёрлись в потолок тяги; li_ramp = форсаж ещё нарастает по времени; li_max = усилие дошло до максимума органа (lift.max)
	t_lift = clampf(t_lift, 0.0, tmax)
	dbg["li"] = li; dbg["t_lift"] = t_lift; dbg["tmax"] = tmax; dbg["dump"] = boost_dump.length()
	lift_ratio = t_lift / maxf(1.0, m * G * P("lift_max"))
	ship.apply_central_force(up * t_lift + boost_dump + idle_slide)
	log_engine_force_world += up * t_lift
	log_assist_force_world += boost_dump + idle_slide
	if lv > 1: ship.apply_torque(_skew_torque(engines, parts, "lift", up, t_lift, bs, ship.center_of_mass))
	# --- маневровые (концы крыльев, у кормы): сила в точке двигателя, поэтому толкают хвост и вращают корабль ---
	var boost: float = 1.0 + P("shunt_boost_gain") * float(ctrl["boost"])
	var gy: Vector3 = ctrl["gyro"]
	var tr: Vector3 = ctrl["tr"]
	eng_force.clear()
	for nm in engines:
		var e = engines[nm]
		if motors_off or e["kind"] != "shunt" or not parts.has(nm): continue
		var pos: Vector3 = e["pos"]
		var left := pos.x < 0.0
		var f := Vector3.ZERO
		if scheme == 0:
			# хвост толкается: нос вверх = хвост вниз; рыскание влево = хвост вправо; крен влево = левые вниз, правые вверх
			f = Vector3(tr.x + gy.y, -gy.x + (-gy.z if left else gy.z), tr.z)
		else:
			f = Vector3(ctrl["shl"] if left else ctrl["shr"])
		var b01: float = ctrl["boost"]
		var fv := f.limit_length(1.0) * boost + Vector3(0, 0, -P("shunt_boost_fwd") * b01)       # форсаж без команды даёт тягу вперёд (струи назад)
		eng_force[nm] = fv
		ship.apply_force(bs * fv * m * P("shunt_acc"), bs * pos)
		log_engine_force_world += bs * fv * m * P("shunt_acc")
	if not motors_off and engines.has(C.NOSE_ENG) and parts.has(C.NOSE_ENG):                           # «Долгоносик»: форсаж без команд на маневровые = носовой маневровый тормозит (струя вперёд), сила по оси корабля без перекоса
		var cmd := Vector3(tr.x + gy.y, -gy.x + gy.z, tr.z) if scheme == 0 else Vector3(ctrl["shl"]) + Vector3(ctrl["shr"])
		var b02: float = clampf(float(ctrl["boost"]), 0.0, 1.0) * (1.0 - clampf(cmd.length(), 0.0, 1.0))
		var vfw := -bs.z.dot(ship.linear_velocity)                                   # тормозит только пока корабль движется вперёд: назад не разгоняет
		var fb := Vector3(0, 0, 1) * b02 * C.NOSE_BRAKE * clampf(vfw / 25.0, 0.0, 1.0)
		eng_force[C.NOSE_ENG] = fb
		if b02 > 0.0:
			var nose_force_world := bs * fb * m * P("main_acc")
			ship.apply_force(nose_force_world, bs * Vector3(0.0, (ship.center_of_mass).y, (engines[C.NOSE_ENG]["pos"] as Vector3).z))
			log_engine_force_world += nose_force_world
	# --- стабилизация: гасит вращение, пока нет команды на вращение ---
	var av := bs.inverse() * ship.angular_velocity
	var av_before_stab := av
	var stab_on := assist and not motors_off and (lv > 1 or _remaining("shunt") > 0.999)       # Салага/Ученик: при потере маневровых стабилизация отключается; «Моторы выкл» отключает и её, и выравнивание
	var lvl_done := false
	if stab_on and float(C.LEVEL_ROLL[lv]) > 0.0 and ((scheme == 0 and absf(gy.z) < 0.02) or (scheme == 1 and Vector2(ctrl["shl"].y, ctrl["shr"].y).length() < 0.05)):
		var fw := -bs.z                                                      # плавно выравниваем крен: верх корабля к «плоскому» положению вокруг носа
		var flat := Vector3.UP - fw * Vector3.UP.dot(fw)
		if flat.length() > 0.2:
			flat = flat.normalized()
			var th := atan2(fw.dot(bs.y.cross(flat)), bs.y.dot(flat))
			av.z = -move_toward(-av.z, clampf(float(C.LEVEL_ROLL[lv]) * th, -1.2, 1.2), 3.0 * dt); lvl_done = true      # выравнивание заменяет гашение по крену, иначе они гасят друг друга
	if stab_on and scheme == 0:                                  # гашение по осям: рыскание гасится сильнее и независимо от команд тангажа/крена
		var dk: float = C.LEVEL_DAMP[lv]
		var ad := [P("assist_damp") * dk, P("assist_damp_yaw") * dk, P("assist_damp") * dk]
		for i in 3:
			if i == 2 and lvl_done: continue
			if absf(gy[i]) < 0.02: av[i] = move_toward(av[i], 0.0, float(ad[i]) * dt)
	elif stab_on and Vector2(ctrl["shl"].y, ctrl["shr"].y).length() < 0.05: av = av.move_toward(Vector3.ZERO, P("assist_damp") * dt)
	var stab_av := Vector3.ZERO
	if stab_on and dt > 0.0: stab_av = (av - av_before_stab) / dt       # угловое ускорение, которое внесла стабилизация (локальные оси, рад/с²)
	if stab_on and not motors_off:                                      # показываем её работу маневровыми: они разворачиваются против вращения и дают форсаж
		for nm in engines:
			var es = engines[nm]
			if es["kind"] != "shunt" or not parts.has(nm): continue
			var rp: Vector3 = es["pos"]
			var sz := 1.0 if rp.z >= 0.0 else -1.0
			var sx := 1.0 if rp.x >= 0.0 else -1.0
			var fs := Vector3(stab_av.y * sz, -stab_av.x * sz + stab_av.z * sx, 0.0) * STAB_ENGINE_VIS_GAIN
			eng_force[nm] = (eng_force.get(nm, Vector3.ZERO) as Vector3) + fs
	if not stab_on:                                              # стабилизация выключена (Киборг): вращение гасит только атмосфера, с высотой всё слабее и выше порога — никак
		var air_y := ship.global_position.y
		var air_top: float = P("air_spin_top")
		if air_top > 0.0 and air_y < air_top:
			var rho: float = float(CARNIVAL_ATMOSPHERE.sample(air_y)["density_kg_m3"])
			var rho0: float = float(CARNIVAL_ATMOSPHERE.sample(0.0)["density_kg_m3"])
			var air_k: float = clampf(1.0 - air_y / air_top, 0.0, 1.0) * rho / maxf(rho0, 0.0001)
			av = av.move_toward(Vector3.ZERO, P("air_spin_damp") * air_k * dt)
	if av.length() > P("max_spin"): av = av.normalized() * P("max_spin")
	ship.angular_velocity = bs * av
	log_engine_force_local = ship.global_transform.basis.inverse() * log_engine_force_world
	log_assist_force_local = ship.global_transform.basis.inverse() * log_assist_force_world
	_fl().tick(dt)
	if frame % 6 == 0: _fl().write_row(ctrl)
	_step_bots(dt)
	if "reset" in OS.get_cmdline_user_args() and frame == 120: _reset_now = true
	if test_mode:
		if frame % 60 == 0: print("t=", frame / 60, " v=", int(ship.linear_velocity.length()), " y=", int(y), " parts=", parts.size(), " thr=", snappedf(thr, 0.01), " lift=", snappedf(lift_ratio, 0.01), " cp=", next_cp, " bots v=", int(bots[0]["rb"].linear_velocity.length()), "/", int(bots[5]["rb"].linear_velocity.length()), " s=", int(bots[0]["last_s"]), " y=", int(bots[0]["rb"].global_position.y), " rank=", rank)
		if not speedtest_active and frame > (14400 if "long" in OS.get_cmdline_user_args() else 3600):
			for b in bots: print("END ", b["name"], " s=", int(b["last_s"]), " lap=", b["lap"], " v=", int((b["rb"] as RigidBody3D).linear_velocity.length()), " y=", int((b["rb"] as RigidBody3D).global_position.y), " parts=", b["parts"].size())
			get_tree().quit()

func _test_controls() -> Dictionary:
	var t := frame / 60.0
	var c := {"thr": 1.0 if t > 2.0 else 0.0, "lift": 0.0, "gyro": Vector3.ZERO, "tr": Vector3.ZERO, "shl": Vector3.ZERO, "shr": Vector3.ZERO, "boost": 0.0}
	if "side" in OS.get_cmdline_user_args():
		c["thr"] = 0.0
		if frame == 5:
			ship.global_transform = Transform3D(Basis(Vector3(0, 0, 1), -PI / 2.0), Vector3(0.0, 150.0, 0.0))      # крен 90°: верх корабля = +X
			ship.linear_velocity = Vector3(-300.0, 0.0, 0.0)
		if frame >= 5 and frame % 15 == 0 and frame < 200: print('SIDE vx=', int(ship.linear_velocity.x), ' lift=', snappedf(lift_ratio, 0.01))
		if frame > 20 and frame < 600: c["lift"] = 1.0
	if "drift" in OS.get_cmdline_user_args():                           # проверка гашения сноса: нос на -Z, скорость 400 м/с вбок
		c["thr"] = 0.0
		if frame == 5: ship.global_transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 800.0, 0.0)); ship.linear_velocity = Vector3(400.0, 0.0, 0.0); hold_alt = 800.0
		if frame >= 5 and frame % 30 == 0 and frame < 400: print("DRIFT f=", frame, " vlat=", int(ship.global_transform.basis.x.dot(ship.linear_velocity)), " vvert=", int(ship.global_transform.basis.y.dot(ship.linear_velocity)), " y=", int(ship.global_position.y))
	if "roll" in OS.get_cmdline_user_args():                            # проверка самовыравнивания крена: крен 60°, нос вперёд
		c["thr"] = 0.0
		if frame == 5: ship.global_transform = Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(60.0)), Vector3(0.0, 800.0, 0.0)); ship.linear_velocity = Vector3(0.0, 0.0, -200.0); hold_alt = 800.0
		if frame >= 5 and frame % 30 == 0 and frame < 400: print("ROLL f=", frame, " krenDeg=", int(rad_to_deg(asin(clampf(ship.global_transform.basis.x.y, -1.0, 1.0)))), " y=", int(ship.global_position.y))
	if "climb" in OS.get_cmdline_user_args():
		c["thr"] = 0.0
		if frame > 60 and frame < 360: c["lift"] = 1.0
	if "inv" in OS.get_cmdline_user_args():
		c["thr"] = 0.0
		if frame == 5: ship.global_transform = Transform3D(Basis(Vector3(0, 0, 1), PI), ship.global_position)
	if "att" in OS.get_cmdline_user_args():
		c["thr"] = 0.0; gravity_on = false; ship.gravity_scale = 0.0
		if frame < 60: c["gyro"] = Vector3(1, 0, 0)
		elif frame < 120: c["tr"] = Vector3(1, 0, 0)
		if frame == 59 or frame == 119:
			for nm in engines:
				if engines[nm]["kind"] == "shunt": print(nm, " flame_dir(local)=", (engines[nm]["pivot"] as Node3D).basis.y.normalized(), " f=", eng_force.get(nm)); break
			print("ang vel local=", ship.global_transform.basis.inverse() * ship.angular_velocity, " lin local=", ship.global_transform.basis.inverse() * ship.linear_velocity)
	if "shunt" in OS.get_cmdline_user_args():
		c["thr"] = 0.0; c["shl"] = Vector3(0, 0, -1); c["shr"] = Vector3(0, 0, -1)
		if frame == 5:
			ship.global_transform = Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(70.0)) * Basis(Vector3(1, 0, 0), deg_to_rad(20.0)), ship.global_position); gravity_on = false; ship.gravity_scale = 0.0
		if frame % 60 == 0: print("local v=", ship.global_transform.basis.inverse() * ship.linear_velocity, " world v=", ship.linear_velocity)
	return c

func _unstick() -> void:                                                    # вернуть корабль на трассу: назад по пути, в центр, горизонтально, без скорости; цена — штраф ко времени и лимит
	if not racing or p_fin or p_dsq or start_t > 0.0 or ui.state != "hud": return
	if unstick_cd > 0.0: msg_txt = "Возврат на трассу доступен через %d с" % int(ceil(unstick_cd)); msg_t = 1.5; ui.sfx.play("error"); return
	if unstick_n >= C.UNSTICK_MAX: msg_txt = "Лимит возвратов на трассу исчерпан"; msg_t = 2.0; ui.sfx.play("error"); return
	var tq := _tq3(ship.global_position.x, ship.global_position.z)
	var path := int(tq.z)
	var st: float = float(tq.y) - C.UNSTICK_BACK
	if s0 >= 0.0: st = maxf(st, s0 - 60.0)
	var at := _track_at_p(st, path)
	var pt: Vector2 = at[0]; var dr: Vector2 = at[1]
	var y := height(pt.x, pt.y) + 450.0
	var hd := Vector3(dr.x, 0.0, dr.y)
	if hd.length() < 0.1: hd = Vector3(0, 0, -1)
	ship.linear_velocity = Vector3.ZERO; ship.angular_velocity = Vector3.ZERO
	ship.global_transform = Transform3D(Basis.looking_at(hd.normalized(), Vector3.UP), Vector3(pt.x, y, pt.y))
	hold_alt = y; cam_snap = true; impact_cd = 1.0; prev_speed = 0.0; prev_v_c = Vector3.ZERO; accel_vec_s = Vector3.ZERO; acc_s = 0.0
	unstick_n += 1; unstick_cd = 10.0; race_t += C.UNSTICK_PENALTY
	msg_txt = "ВОЗВРАТ НА ТРАССУ   +%d с   (%d из %d)" % [int(C.UNSTICK_PENALTY), unstick_n, C.UNSTICK_MAX]; msg_t = 3.0
	ui.sfx.play("pop"); _log_event("UNSTICK %d s=%.0f" % [unstick_n, st])

func _disqualify() -> void:                                                 # заезд для игрока окончен: корабль зависает, показывается таблица, как на финише
	_log_event("DISQUALIFIED")
	_log_close("disqualified")
	msg_t = 0.0; warn_label.visible = false
	p_dsq = true; rim_t = 0.0; hold_alt = ship.global_position.y; assist = true
	ui._show_state("results"); ui._update_results()

var fx_tex_res: Texture2D
# Мотор «выключен»: пластина свечения становится полностью прозрачной, ядро получает материал основной части мотора
var smoke_tex_realistic_res: Texture2D
var smoke_tex_res: Texture2D
# Дым и искры из места, где был мотор, и из задней стороны оторвавшегося мотора (GPU-частицы с турбулентностью)
func set_smoke_quality(value: int) -> void:
	cfg["smoke_quality"] = clampi(value, SMOKE_QUALITY_OFF, SMOKE_QUALITY_REALISTIC)
	if int(cfg["smoke_quality"]) == SMOKE_QUALITY_OFF:
		for node in get_tree().get_nodes_in_group("smoke_fx"):
			if node is GPUParticles3D:
				(node as GPUParticles3D).emitting = false
				node.queue_free()
	_save_cfg()

# Лимит глобального бюджета реалистичного дыма. Повреждённые моторы могут оставлять постоянные эмиттеры.

# Дым и искры из места, где был мотор, и из задней стороны оторвавшегося мотора.
# Упрощённый режим сохраняет прежние параметры; реалистичный ограничен общим бюджетом частиц.
# Урон от удара: ближайшая к точке деталь — полный урон, вторая — половину; очень сильный удар отрывает сразу.
# Хрупкие детали (стекло/прожекторы/люки) отрываются как раньше. Хранилище hp отдельное: у игрока part_hp, у бота b["hp"].
func _update_engines(dt: float) -> void:
	var target_on := 0.0 if motors_off else 1.0
	eng_vis_on = move_toward(eng_vis_on, target_on, dt * (1.3 if motors_off else 1.7))
	eng_vis_clock += dt
	var trans := clampf(absf(target_on - eng_vis_on) * 3.0, 0.0, 1.0)          # мерцание только во время перехода
	var fl := clampf(0.55 + 0.28 * sin(eng_vis_clock * 47.0) + 0.22 * sin(eng_vis_clock * 83.0 + 1.3), 0.08, 1.0)
	var vis := eng_vis_on * lerpf(1.0, fl, trans)
	if frame % 30 == 0:                                                        # дым повреждённых моторов игрока: общий бюджет игрока (3 эмиттера)
		for nm in engines:
			var key: String = "p:" + nm
			var ekind: String = String(engines[nm].get("kind", ""))
			if not parts.has(nm):
				if ekind == "shunt" or ekind == "nose":
					_ensure_damage_smoke(key, ship, engines[nm]["pos"], true, 0.0)   # оторванный маневровый продолжает дымить из своего посадочного места
				else: _stop_damage_smoke(key)
				continue
			var fr := part_hp_frac(part_hp, nm)
			if fr >= 0.0 and fr <= P("damage_smoke_frac"): _ensure_damage_smoke(key, ship, engines[nm]["pos"], true, fr)
	for nm in engines:
		var e = engines[nm]
		if not parts.has(nm): continue
		var p := 0.0
		var kind: String = e["kind"]
		var d: Vector3 = e.get("vis_dir", e["dir"])
		if kind == "main":
			p = thr
			d = e["dir"]
		elif kind == "lift":
			p = clampf(lift_ratio * 2.2, 0.0, 1.0)
			d = e["dir"]
		else:
			var f: Vector3 = eng_force.get(nm, Vector3.ZERO)
			p = clampf(f.length() * (1.8 if kind == "nose" else 0.45), 0.0, 1.0)
			if f.length() > 0.02: d = -f.normalized()                           # струя бьёт против силы
		var p_tgt := 0.0 if motors_off else p
		var pv: float = float(e.get("p_vis", p))
		pv = move_toward(pv, p_tgt, dt * (1.5 if motors_off else 12.0))
		e["p_vis"] = pv; e["vis_dir"] = d
		var pivot: Node3D = e["pivot"]
		var L := 0.5 + pv * (28.0 if kind == "main" else 9.0 if kind == "lift" else 15.0)
		if kind == "shunt" or kind == "nose": L = 1.0 + pv * 15.0                           # маневровые: длинные тонкие быстрые струи
		var r: float = e["r"] * (0.55 if (kind == "shunt" or kind == "nose") else 1.0)
		if d.length() > 0.01:
			pivot.basis = Basis(Quaternion(Vector3.UP, d.normalized())) * Basis.from_scale(Vector3(r, L, r))
		(e["fmat"] as ShaderMaterial).set_shader_parameter("power", pv)
		(e["fmat"] as ShaderMaterial).set_shader_parameter("run", vis)
		for mt in e["mats"]:
			(mt as ShaderMaterial).set_shader_parameter("power", pv)
			(mt as ShaderMaterial).set_shader_parameter("run", vis)
		if vis <= 0.01: _rig()._engine_dead_look(e)
		else: _rig()._engine_live_look(e)

func _set_tech(on: bool) -> void:
	tech_open = on; tune.root.visible = on
	if not on: get_viewport().gui_release_focus(); tune.save_file()
	_sync_time_scale()

func _sync_time_scale() -> void:
	Engine.time_scale = 0.0 if (tech_open or menu_open or (ui != null and ui.blocking())) else 1.0
	_sync_physics()

func _process(dt: float) -> void:
	_update_smoke_emitters()
	if not debris.is_empty(): _cleanup_debris(dt)
	_sync_physics()                                                         # сервер физики следует за Engine.time_scale (мир заморожен/разморожен)
	_intro_fade_step()                                                         # вуаль склеек слайдов вступления
	if Engine.get_process_frames() == 400 and "reloadtest" in OS.get_cmdline_user_args() and not Engine.has_meta("rt_done"):          # проверка перезапуска с экраном загрузки
		Engine.set_meta("rt_done", true); reload_title = "Возврат в главное меню"; _reset()
	if "reloadtest" in OS.get_cmdline_user_args() and Engine.has_meta("rt_done") and Engine.get_process_frames() == 1500:
		get_viewport().get_texture().get_image().save_png("/private/tmp/after_reload.png"); print("AFTER visible=", loading.visible if loading != null else null, " state=", ui.state); get_tree().quit()
	if "menutest" in OS.get_cmdline_user_args():                               # проверка мгновенного возврата в меню и повторного старта через пересборку
		var ms := int(Engine.get_meta("mt_stage", 0))
		var mt := Time.get_ticks_msec()
		if ms == 0 and Engine.get_process_frames() == 80 and ui.state == "menu":
			Engine.set_meta("mt_stage", 1); Engine.set_meta("mt_t0", mt); ui._start_race()
		elif ms == 1 and ui.state == "hud" and mt - int(Engine.get_meta("mt_t0", 0)) > 2000:
			Engine.set_meta("mt_stage", 2); Engine.set_meta("mt_t1", mt); ui._to_menu(); print("MENUTEST to_menu call t=", mt)
		elif ms == 2 and Engine.get_process_frames() % 3 == 0:
			Engine.set_meta("mt_stage", 3)
			print("MENUTEST menu_open state=", ui.state, " dt_ms=", mt - int(Engine.get_meta("mt_t1", 0)), " time_scale=", Engine.time_scale)
			Engine.set_meta("mt_t1", mt)
		elif ms == 3 and mt - int(Engine.get_meta("mt_t1", 0)) > 1000:
			Engine.set_meta("mt_stage", 4); Engine.set_meta("mt_t2", mt); print("MENUTEST start_again call t=", mt); ui._start_race()
		elif ms == 4 and ui.state == "hud":
			Engine.set_meta("mt_stage", 5)
			print("MENUTEST restarted state=", ui.state, " racing=", racing, " reload_ms=", mt - int(Engine.get_meta("mt_t2", 0)))
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("/private/tmp/after_menutest.png"); get_tree().quit()
	if soak: _dev()._soak_frame(dt)
	if ui_shot != "":                                                          # снимки экранов интерфейса: -- uishot=menu|pause|hud|results
		var pf := Engine.get_process_frames()
		if pf == 20:
			match ui_shot:
				"menu":
					ui.open_menu()
					for ma in OS.get_cmdline_user_args():
						if ma.begins_with("msel="): ui.sel = int(ma.substr(5)); ui._refresh_items()
				"pause": ui.open_pause()
				"results": p_fin = true; p_fin_t = 71.4; rank = 3; ui._show_state("results"); ui._update_results()
		if pf == 20 and ui_shot.begins_with("page_"):
			ui.open_menu(); cfg["level"] = 2; ui.goto_page(ui_shot.substr(5).replace("_", ":"))
		if pf == 20 and ui_shot == "results": for b in bots: b["name"] = "Маленькое Стремительное Копье" if b["name"] == "Аргамак" else b["name"]
		if ui_shot == "tilebench" and pf == 5:
			var tk := track_tiles.keys(); var t0 := Time.get_ticks_msec()
			for q in 100: _gen_tile(Vector3i(tk[q * 7 % tk.size()].x, tk[q * 7 % tk.size()].y, 1))
			var t1 := Time.get_ticks_msec(); var t2 := t1
			for q in 20: _gen_tile(Vector3i(tk[q * 7 % tk.size()].x, tk[q * 7 % tk.size()].y, 0))
			print("TILEBENCH tiles=", tk.size(), " lod1_ms_per=", (t1 - t0) / 100.0, " lod0_ms_per=", (Time.get_ticks_msec() - t2) / 20.0, " cores=", OS.get_processor_count()); get_tree().quit()
		if ui_shot == "dump" and pf == 5:
			var dd := {"main": [], "cuts": [], "needle": [], "len": trk_len, "race": race_len, "s0": s0}
			for i in range(0, trk_pts.size(), 2): dd["main"].append([trk_pts[i].x, trk_pts[i].y])
			for br in branches:
				var arr := []; for p in (br["pts"] as PackedVector2Array): arr.append([p.x, p.y])
				dd["cuts"].append({"pts": arr, "type": br["type"], "in": br["in"], "out": br["out"], "needle_s": br["needle_s"]})
				if float(br["needle_s"]) > 0.0:
					var nf := _track_at_p(float(br["needle_s"]), branches.find(br) + 1); dd["needle"].append([(nf[0] as Vector2).x, (nf[0] as Vector2).y])
			var fdd := FileAccess.open("/private/tmp/track_dump.json", FileAccess.WRITE); fdd.store_string(JSON.stringify(dd)); fdd.close(); get_tree().quit()
		if ui_shot == "intro":                                                     # проверка вступления: отсчёт от позиции трека, кадры катсцены
			if pf == 20: AudioServer.set_bus_mute(0, true); ui._start_race()
			if pf == 700 and OS.get_cmdline_user_args().has("skiptest"): skip_intro()
			for a in OS.get_cmdline_user_args():                                # skipat=N — пропуск катсцены на кадре N (проверка пропуска во время слайдов)
				if a.begins_with("skipat=") and pf == int(a.substr(7)): skip_intro(); print("INTRO skip at pf=", pf, " u=", snappedf(intro_t(), 0.01))
			if pf % 120 == 60 and intro_skipped and not racing: print("INTRO after-skip pf=", pf, " start_t=", snappedf(start_t, 0.001), " cut=", in_cutscene(), " fade_visible=", intro_fade != null and intro_fade.visible, " late_left=", intro_late.size(), " markers=", ui.marker_root.visible)
			if pf >= 20 and pf % 120 == 0: print("INTRO pf=", pf, " start_t=", snappedf(start_t, 0.001), " pos=", snappedf(music.intro_pos(), 0.001), " racing=", racing, " cut=", in_cutscene(), " y=", int(ship.global_position.y), " v=", int(ship.linear_velocity.length()), " late_to_slot=", _intro_late_dists())
			for tt in [[0.6, "p1"], [2.2, "p2"], [3.9, "p3"], [4.0, "x1"], [4.45, "x2"], [5.2, "p4"], [7.4, "p5"], [8.0, "x3"], [8.45, "x4"], [9.0, "p6"], [10.2, "p7"], [10.9, "m1"], [11.7, "m2"], [12.6, "m3"], [13.4, "m4"], [13.9, "m5"], [1.0, "a"], [3.0, "b"], [5.0, "c"], [10.0, "d"], [14.4, "e"], [15.8, "f"], [17.2, "g"], [18.5, "h"], [20.3, "i"], [23.0, "j"], [26.5, "k"]]:
				if intro_on and absf(INTRO_T - start_t - float(tt[0])) < 0.012 and not FileAccess.file_exists("/private/tmp/intro_%s.png" % tt[1]): get_viewport().get_texture().get_image().save_png("/private/tmp/intro_%s.png" % tt[1])
			if racing and pf > 100: print("INTRO racing at pf=", pf); get_tree().quit()
		if ui_shot == "padlog":                                                     # снимает сырые оси и итоговые команды вращения при ручном управлении
			if pf == 20: AudioServer.set_bus_mute(0, true); ui._show_state("hud"); start_t = 0.0; racing = true; assist = true
			if pf >= 60 and pf % 30 == 0 and pf < 2400:
				var cg: Vector3 = last_ctrl.get("gyro", Vector3.ZERO)
				print("PL pf=", pf, " raw L=", snappedf(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), 0.001), ",", snappedf(Input.get_joy_axis(0, JOY_AXIS_LEFT_Y), 0.001), " LB=", Input.is_joy_button_pressed(0, JOY_BUTTON_LEFT_SHOULDER), " RB=", Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER), " gyro=", snappedf(cg.x, 0.001), ",", snappedf(cg.y, 0.001), ",", snappedf(cg.z, 0.001), " dz=", cfg["deadzone"], " lvl=", cfg["level"], " assist=", assist, " av=", snappedf(ship.angular_velocity.length(), 0.001), " pads=", Input.get_connected_joypads().size())
			if pf == 2400: get_tree().quit()
		if ui_shot.begins_with("padtest"):                                          # проверка стабилизации: padtest_roll / _yaw / _pitch; команда 1 с, потом отпускаем
			var what := ui_shot.substr(8)
			if pf == 20: ui._show_state("hud"); start_t = 0.0; racing = true; cfg["level"] = 0; assist = true
			if pf == 21: _pd().gamepad.pad_fake = {"x": 0}
			if pf == 200 and what == "level": ship.rotate_object_local(Vector3(0, 0, 1), deg_to_rad(40.0))
			if pf == 200: _pd().gamepad.pad_fake = {("pitch_up:a" if what == "pitch" else what + "_left:a"): 0.7} if what != "yaw" else {"yaw_left:b": 1.0}
			if pf == 320: _pd().gamepad.pad_fake = {"x": 0}
			if pf >= 180 and pf % 20 == 0 and pf <= 800:
				var avl: Vector3 = ship.global_transform.basis.inverse() * ship.angular_velocity
				print("PT ", what, " pf=", pf, " av=", snappedf(avl.x, 0.001), ",", snappedf(avl.y, 0.001), ",", snappedf(avl.z, 0.001), " bank=", snappedf(rad_to_deg(asin(clampf(ship.global_transform.basis.x.y, -1.0, 1.0))), 0.1), " assist=", assist, " scheme=", scheme)
			if pf == 800: get_tree().quit()
		if ui_shot == "tour": _tour_step(pf)
		if ui_shot == "cutcam": _dev()._cutcam_step(pf)
		if ui_shot == "spurcam": _dev()._spurcam_step(pf)
		if ui_shot == "cutship": _dev()._cutship_step(pf)
		if ui_shot == "gridcam": _dev()._gridcam_step(pf)
		if ui_shot == "liverycam": _dev()._liverycam_step(pf)
		if ui_shot == "shippic": _dev()._shippic_step(pf)
		if ui_shot == "shipswap":                                              # проверка выбора корабля в меню: переключить на Фрею, сцена пересоберётся, выбор в меню сохранится
			if pf == 30 and not Engine.has_meta("swapped"):
				Engine.set_meta("swapped", true); ui.open_menu(); ui.sel = 2; ui._change_ship(1)
			if pf == 3 and Engine.has_meta("swapped"): ui.open_menu(); ui.sel = int(Engine.get_meta("menu_sel")) if Engine.has_meta("menu_sel") else 0
			if pf == 90 and Engine.has_meta("swapped"): print("SWAP ship_id=", ship_id, " cfg=", cfg["ship"], " sel=", ui.sel); get_viewport().get_texture().get_image().save_png("/private/tmp/shipswap.png"); cfg["ship"] = 0; _save_cfg(); get_tree().quit()
		if ui_shot == "cutwidth" and pf == 5: _dev()._cutwidth(); get_tree().quit()
		if ui_shot == "tmap" and pf == 5: _dev()._tmap_dump(); get_tree().quit()
		if ui_shot == "hatchcam":
			if pf == 20:
				var hv := [-22.0, 1.0, 10.6, -11.9, 0.97, 10.6]
				for a in OS.get_cmdline_user_args(): if a.begins_with("v="): hv = Array(a.substr(2).split(",")).map(func(x): return float(x))
				var cp0 := ship.global_transform * Vector3(hv[0], hv[1], hv[2]); var tp0 := ship.global_transform * Vector3(hv[3], hv[4], hv[5])
				cc_tf = Transform3D(Basis.IDENTITY, cp0).looking_at(tp0, Vector3.UP); cc_on = true; ui.visible = false
			if pf == 60:
				var outp := "/private/tmp/hatchcam.png"
				for a in OS.get_cmdline_user_args(): if a.begins_with("out="): outp = a.substr(4)
				get_viewport().get_texture().get_image().save_png(outp); get_tree().quit()
		if ui_shot == "fin":
			if pf == 20: ui._show_state("hud"); start_t = 0.0; racing = true; Engine.time_scale = 1.0
			if pf == 40:
				ship.linear_velocity = -ship.global_transform.basis.z * 2400.0
				p_fin = true; p_fin_t = race_t; hold_alt = ship.global_position.y; assist = true
			if pf >= 40 and pf % 40 == 0: print("FIN pf=", pf, " v=", int(ship.linear_velocity.length()), " y=", int(ship.global_position.y), " z=", int(ship.global_position.z), " parts=", parts.size(), " state=", ui.state)
			if pf == 700: get_tree().quit()
		if ui_shot == "flowpad":
			if pf == 20: ui.open_menu()
			if pf == 40:
				var e := InputEventJoypadButton.new(); e.device = 0; e.button_index = JOY_BUTTON_A; e.pressed = true; Input.parse_input_event(e)
				print("INJECT A pf=", pf, " accept_pressed=", Input.is_action_pressed("ui_accept"))
			if pf == 42:
				print("AFTER pf=", pf, " accept_pressed=", Input.is_action_pressed("ui_accept"), " just=", Input.is_action_just_pressed("ui_accept"))
			if pf == 41: print("PF41 just=", Input.is_action_just_pressed("ui_accept"), " pressed=", Input.is_action_pressed("ui_accept"))
			if pf == 60:
				for an in ["ui_accept", "ui_cancel", "ui_up", "ui_down", "ui_left", "ui_right", "menu", "assist", "mark"]:
					var es := []
					for ev3 in InputMap.action_get_events(an): es.append(ev3.as_text())
					print("ACT ", an, " -> ", es)
				print("PADS ", Input.get_connected_joypads(), " names=", Input.get_connected_joypads().map(func(d): return Input.get_joy_name(d)))
			if pf == 120: print("STATE ", ui.state, " ts=", Engine.time_scale, " start_t=", start_t); get_tree().quit()
		if ui_shot == "unstick":                                                   # проверка возврата на трассу и дисквалификации: -- uishot=unstick [dsq]
			if pf == 40: ui._show_state("hud"); start_t = 0.0; racing = true; ship.global_position = ship.global_position + Vector3(0, 0, -6000.0); ship.linear_velocity = Vector3(0, 0, -300.0)
			if pf == 70: print("UNSTICK before pos=", ship.global_position, " v=", ship.linear_velocity.length(), " prog=", int(p_prog), " race_t=", race_t); _unstick()
			if pf == 75: print("UNSTICK after pos=", ship.global_position, " v=", ship.linear_velocity.length(), " prog=", int(p_prog), " race_t=", race_t, " n=", unstick_n, " fwd=", -ship.global_transform.basis.z, " up=", ship.global_transform.basis.y)
			if pf == 80 and "dsq" in OS.get_cmdline_user_args(): _disqualify()
			if pf == 100: get_viewport().get_texture().get_image().save_png("/private/tmp/ui_unstick.png"); get_tree().quit()
		if ui_shot == "flow":
			if pf == 20: ui.open_menu()
			if pf == 40: ui.sel = 0; ui._activate()
			if pf % 60 == 0 and pf >= 40: print("FLOW pf=", pf, " state=", ui.state, " start_t=", snappedf(start_t, 0.1), " race_t=", snappedf(race_t, 0.1), " v=", int(ship.linear_velocity.length()), " ts=", Engine.time_scale)
			if pf == 400: get_tree().quit()
		if pf == 70 and ui_shot != "spurcam" and ui_shot != "hatchcam" and ui_shot != "flow" and ui_shot != "flowpad" and ui_shot != "fin" and ui_shot != "tour" and ui_shot != "dump" and ui_shot != "intro" and not ui_shot.begins_with("padtest") and ui_shot != "padlog" and ui_shot != "tilebench" and ui_shot != "cutcam" and ui_shot != "cutwidth" and ui_shot != "cutship" and ui_shot != "gridcam" and ui_shot != "liverycam" and ui_shot != "shipswap" and ui_shot != "unstick":
			var shot_sfx := ""                                                         # -- hudmock=N: снимок «ui_hud_mN.png», чтобы сценарии можно было снимать параллельно
			for ua in OS.get_cmdline_user_args(): if ua.begins_with("hudmock="): shot_sfx = "_m" + ua.substr(8)
			get_viewport().get_texture().get_image().save_png("/private/tmp/ui_" + ui_shot + shot_sfx + ".png"); get_tree().quit()
	if "tech" in OS.get_cmdline_user_args() and frame >= 40 and tech_shot_n == 0 and not tech_open: _set_tech(true)
	var esc := Input.is_key_pressed(KEY_ESCAPE)
	if Input.is_action_just_pressed("tech") or (tech_open and esc and not esc_prev):
		_set_tech(not tech_open); esc_prev = esc; return
	if tech_open:
		esc_prev = esc
		if "tech" in OS.get_cmdline_user_args():
			tech_shot_n += 1
			if tech_shot_n == 12:
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("/private/tmp/shot_tech.png"); get_tree().quit()
		return
	if ui.capturing == "":
		if Input.is_action_just_pressed("menu") and ui.state == "pause": ui.close_pause()
		elif (Input.is_action_just_pressed("menu") or (esc and not esc_prev)) and ui.state == "hud": ui.open_pause()
	esc_prev = esc
	menu_label.visible = false
	var live: bool = ui.state == "hud"
	var sp := ship.linear_velocity.length()
	if impact_cd <= 0.0 and prev_speed - sp > 12.0 and frame - last_contact_f <= 24:
		var dv: Vector3 = ship.linear_velocity - prev_vel                          # толчок направлен от стенки
		var hp: Vector3 = ship.global_position
		if last_contact_pos_ok and frame - last_contact_f <= 24:
			hp = last_contact_pos                                                   # точка удара — реальный контакт корпуса (а не проекция по направлению толчка)
		elif dv.length() > 1.0:
			var ld: Vector3 = (ship.global_transform.basis.inverse() * (-dv)).normalized()
			var ex: Vector3 = hull_aabb.size * 0.5
			var tt: float = 1e9
			for ax in 3:
				if absf(ld[ax]) > 0.001: tt = minf(tt, ex[ax] / absf(ld[ax]))
			hp = ship.to_global(hull_aabb.get_center() + ld * tt * 0.9)
		_on_impact(hp, (prev_speed - sp) * 1.2, dv)
		_ai().on_player_crash((prev_speed - sp) * 1.2)                       # после жёсткого удара один из ботов сзади обязан обогнать
	prev_speed = sp; prev_vel = ship.linear_velocity
	if live and Input.is_action_just_pressed("cam"): cam_mode = (cam_mode + 1) % CAM_MODES.size()
	if live and Input.is_action_just_pressed("scheme") and _lvl() != 4: scheme_choice = 1 - scheme_choice; scheme = scheme_choice
	if live and Input.is_action_just_pressed("help"): help.visible = not help.visible; hud.visible = help.visible
	if live and Input.is_action_just_pressed("mark"): _log_event("MARK")
	if live and Input.is_action_just_pressed("grav"):
		gravity_on = not gravity_on; ship.gravity_scale = 1.0 if gravity_on else 0.0
	if live and Input.is_action_just_pressed("assist"): assist = not assist
	if live and Input.is_action_just_pressed("motors"):
		motors_off = not motors_off
		if not motors_off and is_instance_valid(ship): hold_alt = ship.global_position.y        # включение: держим текущую высоту, без подброса
		msg_txt = "Моторы выключены" if motors_off else "Моторы запущены"; msg_t = 1.5
	if live and Input.is_action_just_pressed("detach") and not parts.is_empty(): _detach(parts.keys().pick_random(), Vector3(randf() - 0.5, 0.5, randf() - 0.5))
	if live and Input.is_action_just_pressed("boom"): p_boom = true; for n in parts.keys(): _detach(n, Vector3(randf() - 0.5, 0.5, randf() - 0.5))
	if live and Input.is_action_just_pressed("reset"): reload_title = "Сброс на старт"; _reset()
	if live and Input.is_action_just_pressed("unstick"): _unstick()
	if live and in_cutscene() and Input.is_action_just_pressed("ui_accept"): skip_intro()
	if live and Input.is_action_just_pressed("lights"): lights_on = not lights_on; _apply_lights()
	if live and Input.is_action_just_pressed("interior"):
		interior_vis = not interior_vis; _apply_interior()
	if start_t > 0.0:
		var ip: float = music.intro_pos() if intro_on else -1.0
		# пока трек не зазвучал (буферизация, первые кадры) катсцена идёт по времени dt:
		# иначе start_t пересчитывается в одно и то же значение и камера замирает на одном виде
		if ip >= 0.0: start_t = maxf(INTRO_T - ip, 0.0)                   # отсчёт привязан к позиции трека: рифф ровно в момент старта
		else: start_t = maxf(start_t - dt, 0.0)
		if intro_on and not intro_late.is_empty() and in_cutscene(): _intro_late_step(INTRO_T - start_t)   # опоздавшие подъезжают к местам на общем плане
		if intro_on and not intro_skipped and intro_seen == false and start_t <= INTRO_T - C.INTRO_CUT: intro_seen = true; ui.cutscene_seen()
		if start_t <= 0.0:
			racing = true
			_log_open()
			if intro_on: intro_on = false; music.race_started()
	if not p_fin and not p_dsq:
		var cur_lvl := _lvl()
		if p_min_level < 0:
			p_min_level = cur_lvl; p_level_prev = cur_lvl
		else:
			if cur_lvl != p_level_prev:
				p_level_changed = true; p_level_prev = cur_lvl
			p_min_level = mini(p_min_level, cur_lvl)
	if racing: race_t += dt
	# запретная зона по высоте: границы не видно и не бьёт, но надо выйти за RIM_GRACE секунд
	if ship.global_position.y > RIM_Y and not soak and not speedtest_active and not p_dsq and dsq_t <= 0.0:       # после дисквалификации (и пока идёт её отсчёт) время выше потолка больше не копится
		rim_t += dt
		if racing: p_rim_ever = true
	else: rim_t = maxf(0.0, rim_t - dt * 2.0)
	if dsq_t > 0.0:
		dsq_t -= dt
		warn_label.visible = true; warn_label.text = "ДИСКВАЛИФИКАЦИЯ"
		if dsq_t <= 0.0: _disqualify()
	elif msg_t > 0.0:
		msg_t -= dt; warn_label.visible = false                                    # сообщение рисует HUD (hud_widgets.gd, полоса внизу)
	elif rim_t > 0.0:
		warn_label.visible = false                                                  # тревогу потолка рисует HUD (hud_widgets.gd)
		if rim_t >= RIM_GRACE and not p_dsq and not p_fin: dsq_t = 3.0; rim_t = 0.0; _log_event("DISQUALIFIED rim")
	else: warn_label.visible = false
	var pq := _track_query(ship.global_position.x, ship.global_position.z)
	var prel := _rel_s(pq.y)
	if racing and not p_fin and _tq3(ship.global_position.x, ship.global_position.z).z > 0.5: p_side = true
	if p_last_s < 0.0: p_rel = prel; p_prog = prel; p_last_s = 0.0
	p_prog = _acc_prog(p_prog, p_rel, prel); p_rel = prel
	var pprog := p_prog
	lap = int(floor(pprog / trk_len)) if pprog > 0.0 else -1
	if not p_fin and not p_dsq and pprog >= race_len:
		p_fin = true; p_fin_t = race_t; hold_alt = ship.global_position.y; assist = true
		_log_event("FINISH")
		_log_close("finish")      # дальше корабль сам тормозит и зависает
	rank = 1
	for b in bots:
		if p_fin:
			if b["fin"] and float(b["fin_t"]) < p_fin_t: rank += 1
		elif b["fin"] or _bot_progress(b) > pprog: rank += 1
	chunk_tick += 1
	if not static_mode and chunk_tick % 4 == 0: _update_chunks(6)
	else: _build_ready(6, 3500)
	_depenetrate(dt)
	_update_engines(dt)
	_camera(dt)
	_lod_update()
	var h := ship.global_position.y
	var padn := Input.get_connected_joypads().size()
	hud.text = "Скорость %d м/с (%d км/ч)   Высота %d м (держим %d)   Газ %d%% (тяга %d м/с²)   Взлётные %.1f g\nСхема %s   Стабилизация вращения %s   Гравитация %s   Моторы %s   Геймпад %s   Снос %+d°   Крен %+d°\nПозиция %d/%d   Круг %d   Время %.1f с   Деталей %d   Камера %s   Уровень %s%s" % [
		ship.linear_velocity.length(), ship.linear_velocity.length() * 3.6, h, hold_alt, thr * 100.0, P("main_acc") * thr, lift_ratio * P("lift_max"), "1 (всё через хвостовые маневровые)" if scheme == 0 else "2 (два джойстика)", "вкл" if assist else "выкл", "вкл" if gravity_on else "выкл", "выкл" if motors_off else "вкл", "найден" if padn > 0 else "нет", int(_slip()), int(rad_to_deg(asin(clampf(ship.global_transform.basis.x.y, -1.0, 1.0)))),
		rank, bots.size() + 1, maxi(lap + 1, 1), race_t, parts.size(), CAM_MODES[cam_mode], LEVEL_NAMES[_lvl()], ("\nСТАРТ через %d" % int(ceil(start_t)) if start_t > 0.0 else "") + ("\nФИНИШ! время %.1f с, место %d" % [p_fin_t, rank] if p_fin else "")]
	help.text = _help_text()
	if shot_mode and "detshot" in OS.get_cmdline_user_args() and frame >= 20 and not det_done:
		det_done = true
		for n2 in ["SM_Engine_Traction_Main", "SM_Engine_Traction_L", "SM_Engine_Shunt_Top_L", "SM_Engine_TakeOff_Back_L2"]: _detach(n2, Vector3(0, 0, 1))
	if shot_mode and frame >= (560 if "detshot" in OS.get_cmdline_user_args() else 40):
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("/private/tmp/shot_" + CAM_MODES[cam_mode] + ".png"); get_tree().quit()

var cam_rel := Vector3(0, 22, 85)
var cam_up := Vector3.UP
var cam_p := Vector3.ZERO
var cam_v := Vector3.ZERO
var cam_dolly_elapsed := -1.0
var cam_dolly_armed := true
var cam_dolly_weight := 0.0
var cam_dolly_fov_weight := 0.0

var intro_picks: Array = []
var intro_u := 99.0
# --- раздел «Графика» в настройках производительности: живые упрощения ради FPS ---
func set_gfx_hull_detail(v: bool) -> void:
	cfg["gfx_hull_detail"] = v; _apply_hull_detail(); _save_cfg()

func set_gfx_interior(v: bool) -> void:
	cfg["gfx_interior"] = v
	interior_forced = false
	interior_vis = v
	_apply_interior()
	_apply_bots_interior(v)
	_save_cfg()

func set_gfx_engine_anim(v: bool) -> void:
	cfg["gfx_engine_anim"] = v
	_apply_engine_anim()
	_save_cfg()

func _shader_by_kind(kind: String, animated: bool) -> Shader:               # анимированный или статичный вариант по метке материала
	match kind:
		"glow": return glow_shader if animated else glow_static_shader
		"core": return core_shader if animated else core_static_shader
		"blade": return blade_shader if animated else blade_static_shader
		"flame": return flame_shader if animated else flame_static_shader
		"core_lod": return core_lod_shader if animated else core_lod_static_shader
	return null

func _apply_engine_anim() -> void:
	var animated := bool(cfg.get("gfx_engine_anim", true))
	var swap: Array = []
	for e in engines.values():
		for mt in e["mats"]: swap.append(mt)
		swap.append(e["fmat"])
		if is_instance_valid(e["mi"]) and (e["mi"] as MeshInstance3D).material_overlay != null: swap.append((e["mi"] as MeshInstance3D).material_overlay)
	for mt in bot_engine_mats: swap.append(mt)
	for mt in lod_mats.values(): swap.append(mt)
	for mt in swap:
		var sm := mt as ShaderMaterial
		if sm == null or not sm.has_meta("anim_kind"): continue
		var sh := _shader_by_kind(String(sm.get_meta("anim_kind")), animated)
		if sh != null: sm.shader = sh

func set_gfx_shadows(v: bool) -> void:
	cfg["gfx_shadows"] = v
	if sun_light != null: sun_light.shadow_enabled = v
	_save_cfg()

func set_gfx_terrain_textures(v: bool) -> void:                             # «Графика»: текстуры рельефа; выкл = однотонные цвета пластов
	cfg["gfx_terrain_textures"] = v
	if terr_mat != null: terr_mat.set_shader_parameter("flat_colors", 0.0 if v else 1.0)
	_save_cfg()

func set_gfx_terrain_lite(v: bool) -> void:                                # «Графика»: облегчённый шейдер рельефа; выкл = полный вид
	cfg["gfx_terrain_lite"] = v
	if terr_mat != null: terr_mat.set_shader_parameter("terrain_lite", 1.0 if v else 0.0)
	_save_cfg()

func set_gfx_sky_clouds(v: bool) -> void:                                   # «Графика»: обычное небо; выкл = градиент без облаков
	cfg["gfx_sky_clouds"] = v
	if sky_ctl != null: sky_ctl.set_simple(not v)
	_save_cfg()

# Пресеты «Графики» — на основе замеров 2026-12-10 (ship_lod_check mode=gfx, 1600x900, корабль игрока в кадре, vsync снят):
# Красиво 1439 отрисовок / 41.9 fps; Средне (корпус упрощён + без интерьера) 710; Быстро (всё) 459 / 49.2 fps (+17%).

func gfx_preset_index() -> int:                                             # какой пресет совпадает с текущими ключами; -1 = «Свой»
	for i in C.GFX_PRESETS.size():
		var ok := true
		for k in ["gfx_hull_detail", "gfx_interior", "gfx_engine_anim", "gfx_shadows", "gfx_terrain_textures", "gfx_sky_clouds", "gfx_terrain_lite"]:
			var dflt := false if k == "gfx_terrain_lite" else true
			if bool((C.GFX_PRESETS[i] as Dictionary)[k]) != bool(cfg.get(k, dflt)): ok = false; break
		if ok: return i
	return -1

func apply_gfx_preset(i: int) -> void:
	if i < 0 or i >= C.GFX_PRESETS.size(): return
	var p: Dictionary = C.GFX_PRESETS[i]
	set_gfx_hull_detail(bool(p["gfx_hull_detail"]))
	set_gfx_interior(bool(p["gfx_interior"]))
	set_gfx_engine_anim(bool(p["gfx_engine_anim"]))
	set_gfx_shadows(bool(p["gfx_shadows"]))
	set_gfx_terrain_textures(bool(p["gfx_terrain_textures"]))
	set_gfx_sky_clouds(bool(p["gfx_sky_clouds"]))
	set_gfx_terrain_lite(bool(p["gfx_terrain_lite"]))

func _cockpit_eye() -> Vector3:                                           # глаза пилота: по центру мостика над спинками кресел, в координатах корабля
	var sn := ship.get_node_or_null("SM_Cabin_Seats") as MeshInstance3D
	if sn == null: return Vector3(0, 0, -20)
	var b: AABB = sn.transform * sn.get_aabb()
	return Vector3(0.0, b.end.y + 0.25, b.position.z + b.size.z * 0.55)

# --- состояние автотестов (soak/speedtest/uishot); функции — tools/dev_harness.gd (var dev) ---
var dev                                                                    # лениво создаваемый экземпляр tools/dev_harness.gd
func _dev():
	if dev == null: dev = DEV_HARNESS.new(self)
	return dev
var soak_s := 0.0
var ram := false                                                           # режим -- ram: пробные удары кораблём в пол и стену на разных скоростях
var ram_i := 0
var ram_f := 0
var ram_go := 0
var ram_depth := 0.0
var ram_cont := 0
var ram_dep0 := 0
var fly := false                                                           # режим -- fly: настоящий корабль со столкновениями ведёт ИИ ботов
var soak_under := 0
var soak_under_max := 0.0
var soak_contact := 0
var soak_depen := 0
var soak_vmax := 3200.0
var soak_v := 0.0
var soak_y := 1700.0
var cc_on := false
var cc_fov := 75.0
var cc_tf := Transform3D.IDENTITY
var cc_list: Array = []
var cc_i := 0
var cc_pf0 := 0

# --- ввод: контроллеры клавиатуры/геймпада и менеджер (input/) ---
var pd                                                                  # лениво создаваемый менеджер ввода
func _pd():
	if pd == null: pd = INPUT_MANAGER.new(tune, cfg, KEYBIND, PADBIND, Callable(self, "_log_event"))
	return pd

func _setup_input() -> void:
	_pd().setup_input_map()

func _input(e: InputEvent) -> void:
	_pd().handle_event(e)

func _read_controls(dt: float) -> Dictionary:
	var c: Dictionary = _pd().read_controls(dt, {"cfg": cfg, "scheme": scheme, "cam_name": CAM_MODES[cam_mode], "speedtest_active": speedtest_active})
	look_in = c.get("look", Vector2.ZERO)
	return c

func pad_name(b: Dictionary) -> String:
	return _pd().gamepad.pad_name(b)

func apply_pad() -> void:
	_pd().gamepad.apply_input_map()

func apply_keys() -> void:
	_pd().apply_keys()

func _load_keys(cf = null) -> void:
	_pd().keyboard.load_config(cf)

func _load_pad(cf = null) -> void:
	_pd().gamepad.load_config(cf)

# --- телеметрия (infra/flight_log.gd) ---
var flight_log
func _fl():
	if flight_log == null: flight_log = FLIGHT_LOG.new(self)
	return flight_log
func _log_open() -> void: _fl().open()
func _log_close(reason: String) -> void: _fl().close(reason)
func _log_event(t: String) -> void: _fl().event(t)

# --- шейдеры (render/shader_factory.gd) ---
var shader_factory
func _sf():
	if shader_factory == null: shader_factory = SHADER_FACTORY.new(self)
	return shader_factory
func _make_shaders() -> void: _sf().build()

# --- камера/интро (camera/camera_director.gd) ---
var camera_director
func _cam_dir():
	if camera_director == null: camera_director = CAMERA_DIRECTOR.new(self)
	return camera_director
func _camera(dt: float) -> void: _cam_dir()._camera(dt)
func _cam_tail(dt: float) -> void: _cam_dir()._cam_tail(dt)
func _cam_dolly_cancel() -> void: _cam_dir()._cam_dolly_cancel()
func _cam_dolly_step(dt: float) -> float: return _cam_dir()._cam_dolly_step(dt)
func _tour_step(pf: int) -> void: _cam_dir()._tour_step(pf)
func _intro_cam(u: float) -> void: _cam_dir()._intro_cam(u)
func _intro_slide_setup() -> void: _cam_dir()._intro_slide_setup()
func _intro_slide(u: float) -> void: _cam_dir()._intro_slide(u)
func _intro_fade_node() -> ColorRect: return _cam_dir()._intro_fade_node()
func _intro_fade_step() -> void: _cam_dir()._intro_fade_step()
func _intro_late_place() -> void: _cam_dir()._intro_late_place()
func _intro_late_step(u: float) -> void: _cam_dir()._intro_late_step(u)
func _intro_late_reset() -> void: _cam_dir()._intro_late_reset()
func _intro_late_dists() -> Array: return _cam_dir()._intro_late_dists()

# --- HUD/карточки кораблей (ui/hud.gd) ---
var hud_factory
func _hud_f():
	if hud_factory == null: hud_factory = HUD_FACTORY.new(self)
	return hud_factory
func ship_health() -> float: return _hud_f().ship_health()
func ship_slogan(i: int) -> String: return _hud_f().ship_slogan(i)
func ship_desc(i: int) -> String: return _hud_f().ship_desc(i)
func ship_menu_pic(i: int) -> Texture2D: return _hud_f().ship_menu_pic(i)
func _build_hud() -> void: _hud_f()._build_hud()
func _help_text() -> String: return _hud_f()._help_text()

# --- урон/отрыв (combat/part_damage.gd) ---
var part_damage
func _pdmg():
	if part_damage == null: part_damage = PART_DAMAGE.new(self)
	return part_damage
func _on_impact(pos: Vector3, power: float, dv_world: Vector3 = Vector3.ZERO) -> void: _pdmg()._on_impact(pos, power, dv_world)
func _detach(nm: String, dir: Vector3 = Vector3.ZERO) -> void: _pdmg()._detach(nm, dir)
func _bot_impact(b: Dictionary, pos: Vector3, power: float) -> void: _pdmg()._bot_impact(b, pos, power)
func _cleanup_debris(dt: float = 0.0) -> void: _pdmg()._cleanup_debris(dt)
func _lamp_lost(nm: String) -> void: _pdmg()._lamp_lost(nm)
func part_hp_frac(hp: Dictionary, nm: String) -> float: return _pdmg().part_hp_frac(hp, nm)
func _part_hp_max(nm: String) -> float: return _pdmg()._part_hp_max(nm)

# --- FX (fx/particles.gd) ---
var particles_fx
func _pfx():
	if particles_fx == null: particles_fx = PARTICLES_FX.new(self)
	return particles_fx
func _spark_fx(parent: Node3D, pos: Vector3, dir: Vector3, life_s: float, k: float = 1.0, with_sparks: bool = true) -> GPUParticles3D: return _pfx()._spark_fx(parent, pos, dir, life_s, k, with_sparks)
func _ensure_damage_smoke(key: String, parent: Node3D, pos: Vector3, player_source: bool, frac: float) -> void: _pfx()._ensure_damage_smoke(key, parent, pos, player_source, frac)
func _stop_damage_smoke(key: String) -> void: _pfx()._stop_damage_smoke(key)
func _update_smoke_emitters() -> void: _pfx()._update_smoke_emitters()

# --- боты (ai/bot_ai.gd) ---
var bot_ai
func _ai():
	if bot_ai == null: bot_ai = BOT_AI.new(self)
	return bot_ai
func _spawn_bots() -> void: await _ai()._spawn_bots()
func _step_bots(dt: float) -> void: _ai()._step_bots(dt)
func _grid_pos(slot: Vector2i, cols: int) -> Vector3: return _ai()._grid_pos(slot, cols)
func _grid_center() -> Vector3: return _ai()._grid_center()
func _bot_progress(b: Dictionary) -> float: return _ai()._bot_progress(b)
func _apply_bots_interior(v: bool) -> void: _ai()._apply_bots_interior(v)

# --- сборка/визуал корабля (ship/ship_rig.gd) ---
var ship_rig
func _rig():
	if ship_rig == null: ship_rig = SHIP_RIG.new(self)
	return ship_rig
func _build_ship() -> void: _rig()._build_ship()
func _fill_variant(target: Node3D, key: String, spec: Dictionary) -> Dictionary: return _rig()._fill_variant(target, key, spec)
func _mesh_children(n: Node) -> Array: return _rig()._mesh_children(n)
func _fix_materials(mi: MeshInstance3D, tex: Dictionary, sc: float = 1.0, is_player := false) -> void: _rig()._fix_materials(mi, tex, sc, is_player)
func _make_lens_halo(parent: Node3D, mi: MeshInstance3D, player: bool) -> MeshInstance3D: return _rig()._make_lens_halo(parent, mi, player)
func _apply_lights() -> void: _rig()._apply_lights()
func _engine_disc_center(mi: MeshInstance3D): return _rig()._engine_disc_center(mi)
func _glass_mat() -> ShaderMaterial: return _rig()._glass_mat()
func _core_instance_params(mi: MeshInstance3D, surf: int) -> void: _rig()._core_instance_params(mi, surf)
func _setup_engine(mi: MeshInstance3D) -> void: _rig()._setup_engine(mi)
func _dead_engine_look(mi: MeshInstance3D) -> void: _rig()._dead_engine_look(mi)
func _apply_interior() -> void: _rig()._apply_interior()
func _apply_hull_detail() -> void: _rig()._apply_hull_detail()
func _set_hull_mesh(mi: MeshInstance3D, detailed: bool) -> void: _rig()._set_hull_mesh(mi, detailed)

# --- стриминг/LOD чанков (world/chunk_streamer.gd) ---
var chunk_streamer
func _cs():
	if chunk_streamer == null: chunk_streamer = CHUNK_STREAMER.new(self)
	return chunk_streamer
func _desired_lod(c: Vector2, sp: Vector2, ahead: Array) -> int: return _cs()._desired_lod(c, sp, ahead)
func _stream_stats(ahead: Array, sp: Vector2) -> void: _cs()._stream_stats(ahead, sp)
func _update_chunks(max_build: int = 2) -> void: _cs()._update_chunks(max_build)
func _preload_chunks() -> void: _cs()._preload_chunks()
func _lod_attach(rb: RigidBody3D, key: String, spec: Dictionary, halos: Dictionary) -> Dictionary: return _cs()._lod_attach(rb, key, spec, halos)
func _lod_material(cls: String, tpl: Material) -> Material: return _cs()._lod_material(cls, tpl)
func _lod_update() -> void: _cs()._lod_update()

# --- запросы трассы/height/эрозия (world/track_query.gd) ---
var track_query
func _tq():
	if track_query == null: track_query = TRACK_QUERY.new(self)
	return track_query
func _rim_dist(tp: Array) -> float: return _tq()._rim_dist(tp)
func _min_dist_to(p: Vector2, arr: PackedVector2Array, step: int = 1) -> float: return _tq()._min_dist_to(p, arr, step)
func _track_query(x: float, z: float) -> Vector2: return _tq()._track_query(x, z)
func _tq3(x: float, z: float) -> Vector3: return _tq()._tq3(x, z)
func _tq3_cls(x: float, z: float, grid: Dictionary, only_path: int = -1) -> Vector3: return _tq()._tq3_cls(x, z, grid, only_path)
func _tq3_raw(x: float, z: float) -> Vector3: return _tq()._tq3_raw(x, z)
func _track_at_p(sv: float, path: int) -> Array: return _tq()._track_at_p(sv, path)
func _track_at(sv: float) -> Array: return _tq()._track_at(sv)
func _shelf_extra(sv: float) -> float: return _tq()._shelf_extra(sv)
func _ero_init() -> void: _tq()._ero_init()
func _gem_ranges() -> PackedFloat64Array: return _tq()._gem_ranges()
func _rim_geo(rim_n: float, m_per_dd: float) -> Vector2: return _tq()._rim_geo(rim_n, m_per_dd)
func _rim_noise(sv: float) -> float: return _tq()._rim_noise(sv)
func _tier_top(dd: float, ex: float, rim_n: float, m_per_dd: float) -> float: return _tq()._tier_top(dd, ex, rim_n, m_per_dd)
func _erosion(x: float, z: float, dd: float) -> float: return _tq()._erosion(x, z, dd)
func _ero_shape(v: float) -> float: return _tq()._ero_shape(v)
func _tier(dd: float, k: int, ex: float) -> float: return _tq()._tier(dd, k, ex)
func height(x: float, z: float) -> float: return _tq().height(x, z)
func _h_at(x: float, z: float, q3: Vector3) -> float: return _tq()._h_at(x, z, q3)
func _region_rect() -> Rect2: return _tq()._region_rect()
func _roof_y(dist: float, bi: int) -> float: return _tq()._roof_y(dist, bi)
func _curve_tex(pts: Array) -> CurveTexture: return _tq()._curve_tex(pts)
func _grad_tex(offs: Array, cols: Array) -> GradientTexture1D: return _tq()._grad_tex(offs, cols)

# --- сборка мира/трассы (world/track_generator.gd) ---
var track_generator
func _tg():
	if track_generator == null: track_generator = TRACK_GENERATOR.new(self)
	return track_generator
func _build_world() -> void: _tg()._build_world()
func _build_track() -> void: _tg()._build_track()
func _make_cuts(cuts: Array, sub: int) -> void: _tg()._make_cuts(cuts, sub)
func _make_spurs() -> void: _tg()._make_spurs()
func _spur_pillars(x: float, z: float, h: float, dd: float, d: float, sl: float) -> float: return _tg()._spur_pillars(x, z, h, dd, d, sl)
func _make_branches(sd: int) -> void: _tg()._make_branches(sd)
func _wk(sv: float) -> float: return _tg()._wk(sv)
func _profile(dd: float, ex: float, rim_n: float, m_per_dd: float) -> float: return _tg()._profile(dd, ex, rim_n, m_per_dd)
func _build_far_field(region: Rect2) -> void: _tg()._build_far_field(region)
func _gen_tile(key: Vector3i) -> void: _tg()._gen_tile(key)
func _build_buckets() -> void: _tg()._build_buckets()
func _build_list(ready: Array, max_build: int, budget_us: int, t_us: int) -> void: _tg()._build_list(ready, max_build, budget_us, t_us)
func _build_checkpoints() -> void: _tg()._build_checkpoints()
func _rock_blob(center: Vector3, r: Vector3, basis: Basis, mat: Material, rs: RandomNumberGenerator) -> void: _tg()._rock_blob(center, r, basis, mat, rs)
func _static_box(center: Vector3, size: Vector3, basis: Basis, mat: Material) -> void: _tg()._static_box(center, size, basis, mat)
func _build_cut_props() -> void: _tg()._build_cut_props()
func _build_arches() -> void: _tg()._build_arches()
func _track_stats(dt: float) -> void: _tg()._track_stats(dt)

# --- помощники полёта (flight/flight_model.gd) ---
var flight_model
func _fm():
	if flight_model == null: flight_model = FLIGHT_MODEL.new(self)
	return flight_model
func _max_speed_limit() -> float: return float(_fm()._max_speed_limit())
func _slip() -> float: return float(_fm()._slip())
func _depenetrate(dt: float) -> void: _fm()._depenetrate(dt)
func _rel_s(sv: float) -> float: return float(_fm()._rel_s(sv))
func _acc_prog(prog: float, rel_last: float, rel: float) -> float: return float(_fm()._acc_prog(prog, rel_last, rel))
func _apply_atmospheric_drag(body: RigidBody3D, profile: Dictionary) -> void: _fm()._apply_atmospheric_drag(body, profile)
func _finish_brake(body: RigidBody3D, mass: float) -> void: _fm()._finish_brake(body, mass)
func _skew_torque(eng: Dictionary, have: Dictionary, kind: String, dir_w: Vector3, thrust: float, bs: Basis, com: Vector3) -> Vector3: return _fm()._skew_torque(eng, have, kind, dir_w, thrust, bs, com)
func _remaining(kind: String) -> float: return float(_fm()._remaining(kind))
func _sync_physics() -> void: _fm()._sync_physics()
func _set_physics_frozen(frozen: bool) -> void: _fm()._set_physics_frozen(frozen)
