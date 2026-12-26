extends CanvasLayer
# Интерфейс демо «Третий шанс»: главное меню, пауза, обратный отсчёт, HUD гонки, экран результатов.
# Управляется геймпадом (ui_* действия: стик/крестовина, A, B) и клавиатурой. Данные берёт у main.gd (ссылка main).

class DialogProgressBar extends Control:
	var progress := 0.0
	var indeterminate := true
	var phase := 0.0
	func _ready() -> void:
		custom_minimum_size = Vector2(500, 14)
		process_mode = Node.PROCESS_MODE_ALWAYS
		clip_contents = true
	func _process(_dt: float) -> void:
		phase = Time.get_ticks_msec() / 1000.0
		queue_redraw()
	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(1.0, 1.0, 1.0, 0.16), true, 5.0)
		var fill_w := size.x * clampf(progress, 0.0, 1.0)
		if indeterminate:
			fill_w = size.x * 0.22
			var x := fmod(phase * size.x * 0.32, size.x + fill_w) - fill_w
			draw_rect(Rect2(x, 0, fill_w, size.y), Color(1.0, 0.54, 0.12), true, 5.0)
		else:
			draw_rect(Rect2(0, 0, fill_w, size.y), Color(1.0, 0.54, 0.12), true, 5.0)
			if fill_w > 12.0:
				var shine_w := minf(fill_w * 0.16, 52.0)
				var shine_x := fmod(phase * size.x * 0.3, maxf(fill_w - shine_w, 1.0))
				draw_rect(Rect2(shine_x, 0, shine_w, size.y), Color(1.0, 0.85, 0.58, 0.55), true, 5.0)

var main: Node
var state := "hud"                 # menu | pause | hud | results
var sel := 0
var items: Array = []
var root: Control
var menu_panel: Control
var side: ColorRect
var title_lbl: Label
var sub_lbl: Label
var item_lbls: Array = []
var desc_lbl: Label
var hint_lbl: Label
var dim: ColorRect
var hud_root: Control
var hud: HudWidgets                                                          # виджеты HUD по дизайну Claude Design (hud_widgets.gd)
var cnt_pulse := 0.0
var cnt_last := 0
var lbl_count: Label
var lbl_skip: Label
var ov_ctl: Control
var ov_off := Vector2.ZERO
var ov_sc := 1.0
var res_panel: Control
var res_title: Label
var res_rows: Array = []
var res_btns: Array = []
var res_sub: Label
var marks: Array = []
var res_t_show := -1.0
var go_t := 0.0
var last_count := 99
var map_b := Rect2()
var map_s := 1.0
var marker_root: Control
var skin: MenuSkin
var about_link := 0
var race_reload_pending := false
var link_cur := {}                                                           # открытая в диалоге ссылка: {name, url, qr}
var static_dialog_overlay: Control
var static_dialog_title: Label
var static_dialog_body: Label
var static_install_status: Label
var static_install_percent: Label
var static_install_bar: DialogProgressBar
var static_dialog_primary: Button
var static_dialog_secondary: Button
var static_dialog_primary_action: Callable
var static_dialog_secondary_action: Callable
var static_dialog_mode := ""
func open_link(name: String, url: String, qr: String) -> void:               # ссылка в браузер открывается только кнопкой «Перейти» в диалоге
	link_cur = {"name": name, "url": url, "qr": qr}; goto_page("link")
const GITHUB_URL := "https://github.com/Harvester-76/carnival-race"
const LINKS := ["https://vk.ru/re_cycle", "https://m.soundcloud.com/cored_bitch"]
const ABOUT_TEXT := "Демо-прототип космической гонки по мотивам цикла Ольги Громыко «Космоолухи». Идея игры возникла под впечатлением от иллюстраций ManekiNeko с кораблями этой вселенной. Прототип на Godot %s (физика Jolt): одна трасса, четыре корабля, двенадцать участников и пять уровней сложности."
const ACH := [
	{"id": "finish", "title": "Первый блин", "cond": "Дойти до финиша."},
	{"id": "podium", "title": "На подиуме", "cond": "Финишировать в тройке."},
	{"id": "win", "title": "Любимец публики", "cond": "Прийти к финишу первым."},
	{"id": "clean", "title": "Без единой царапины", "cond": "Финишировать без единого удара."},
	{"id": "low", "title": "Под потолком", "cond": "Финишировать, ни разу не поднявшись выше края каньона."},
	{"id": "side", "title": "Не как все", "cond": "Свернуть на боковой проход трассы."},
	{"id": "tourist", "title": "Турист со стажем", "cond": "Финишировать на уровне «Турист»."},
	{"id": "veteran", "title": "Видел всякое", "cond": "Финишировать на уровне «Ветеран»."},
	{"id": "cyborg", "title": "Киборг в душе", "cond": "Финишировать на уровне «Киборг»."},
	{"id": "freya", "title": "Старушка Фрея", "cond": "Финишировать на «Фрее»."},
	{"id": "record", "title": "Личный рекорд", "cond": "Улучшить своё время на трассе."},
	{"id": "book", "title": "Как в книге", "cond": "Прийти первым на «Третьем шансе»: стартуя последним.", "hidden": true},
	{"id": "short_music", "title": "Недолго музыка играла", "cond": "Пройти трассу до завершения стартового трека Re:Cycle — Retribution."},
	{"id": "crash_total", "title": "Полный крах", "cond": "Максимально разрушить свой корабль: потерять все детали (кнопка «взорвать всё» не считается)."},
	{"id": "lost3", "title": "Заблудился в трёх соснах", "cond": "Двигаться по трассе в обратную сторону более 20 км за один заезд."},
	{"id": "pilot_test", "title": "Лётчик испытатель", "cond": "Дойти до финиша на всех кораблях."},
	{"id": "academy", "title": "Летная Академия", "cond": "Дойти до финиша на всех уровнях сложности."},
	{"id": "klutz", "title": "Криворукий", "cond": "Получить 10 дисквалификаций подряд."},
	{"id": "gamepad", "title": "Истинный геймер", "cond": "Совершить полёт на геймпаде."},
	{"id": "keyboard", "title": "Клавиатурный маньяк", "cond": "Совершить полёт на клавиатуре."},
	{"id": "custom", "title": "Кастомайзер", "cond": "Настроить управление под себя."},
	{"id": "custom_adv", "title": "Продвинутый кастомайзер", "cond": "Настроить продвинутые опции управления под себя."},
	{"id": "loser", "title": "Лузер", "cond": "Прийти к финишу последним."},
	{"id": "beat_dev", "title": "Победил Разработчика", "cond": "Прийти к финишу быстрее рекорда разработчика (с новыми версиями игры рекорды обновляются)."},
	{"id": "aggressor", "title": "Агрессор", "cond": "Совершить столкновение с другим кораблём."},
	{"id": "melomaniac", "title": "Меломан", "cond": "Прослушать до конца все треки игры: и в меню, и в гонке."},
	{"id": "seagull", "title": "Чайка", "cond": "Дойти до финиша на «Долгоносике»."},
	{"id": "not_mine", "title": "Это не мое", "cond": "Выйти из игры при первом запуске, не начав ни одной гонки."},
	{"id": "tester", "title": "Тестировщик", "cond": "Посетить все экраны и подэкраны меню и совершить хотя бы одну гонку."},
	{"id": "shor", "title": "Шор", "cond": "Назначить тангаж и крен на правый стик."},
	{"id": "os_win", "title": "Установщик Винды", "cond": "Запустить игру на Windows."},
	{"id": "os_mac", "title": "Маковод", "cond": "Запустить игру на macOS."},
	{"id": "os_linux", "title": "Собрал ядро", "cond": "Запустить игру на Linux."},
	{"id": "os_android", "title": "Ржавое ведерко", "cond": "Запустить игру на Android."},
	{"id": "os_ios", "title": "Владелец огрызка", "cond": "Запустить игру на iOS."},
	{"id": "jeweler", "title": "Ювелир", "cond": "Дойти до финиша, ни разу не поднявшись выше 2000 метров."},
	{"id": "brave", "title": "Выпил для храбрости", "cond": "Пройти более 60% трассы с креном больше 60 градусов."},
	{"id": "eyes", "title": "Глазами пилота", "cond": "Дойти до финиша, ни разу не покинув вид из кабины."},
	{"id": "speed", "title": "Скоростной демон", "cond": "Пройти всю трассу на полной тяге: выйти на полную мощность тяговых моторов за первые 10 секунд заезда и не отпускать газ до финиша."},
	{"id": "unstick3", "title": "Опять застрял", "cond": "Использовать все три возврата на трассу за один заезд."},
	{"id": "intact", "title": "Целёхонек", "cond": "Дойти до финиша, не потеряв ни одной детали."},
	{"id": "km1000", "title": "Налётчик", "cond": "Налетать суммарно 20000 км."},
	{"id": "vet25", "title": "Ветеран трассы", "cond": "Дойти до финиша 25 раз."},
	{"id": "will", "title": "Воля к победе", "cond": "Прийти к финишу первым, потеряв все моторы."},
	{"id": "timid", "title": "Робкий гонщик", "cond": "Нажать «Выход», а потом передумать."},
	{"id": "connoisseur", "title": "Ценитель", "cond": "Получить «Летная Академия», «Лётчик испытатель», «Меломан» и посмотреть катсцену до конца."},
	{"id": "graveyard", "title": "Кладбище кораблей", "cond": "Полностью уничтожить каждый корабль в игре."},
	{"id": "hacker", "title": "Мамкин хацкер", "cond": "Попытаться руками подправить файл прогресса.", "hidden": true},
	{"id": "collector", "title": "Коллекционер грамот", "cond": "Получить 20 других достижений."}]
const DEV_RECORD := 137.36                                                  # рекорд разработчика, с (2:17.36, «Дальнобойщик»): один на все уровни и корабли; обновляется с версиями игры
const OS_ACH := {"Windows": "os_win", "macOS": "os_mac", "Linux": "os_linux", "FreeBSD": "os_linux", "NetBSD": "os_linux", "OpenBSD": "os_linux", "BSD": "os_linux", "Android": "os_android", "iOS": "os_ios"}
const MUSIC_ALL := ["tuman.mp3", "radium.mp3", "avenger.mp3", "globacide.mp3", "retribution.mp3", "results.mp3"]
const PAGES_ALL := ["settings", "controls", "sound", "camera", "camera_dolly", "interface", "keys", "pad", "advanced", "ach", "about", "project", "exit"]
const PROJECT_SECTIONS := [
	{"t": "О проекте", "body": "Карнавальская Гонка — игра по мотивам цикла Ольги Громыко «Космоолухи»: гонка транспортных кораблей по гигантскому каньону планеты Карнавал, где побеждает не самый быстрый, а самый хитрый, везучий и живучий. Главная цель — передать дух книжных гонок: ветвящуюся трассу, где путь выбирают на ходу, подножки соперникам, обвалы, тупики и отыгрыш ролей. Идея игры возникла под впечатлением от иллюстраций ManekiNeko с космическими кораблями этой вселенной.\n\nСейчас перед вами демо-прототип на движке Godot. Он нужен, чтобы обкатать управление кораблём, поведение соперников и показать идею. Полноценная игра будет делаться на Unreal Engine."},
	{"t": "Режимы игры", "body": "Тренировочный режим. Гонка с ботами. Можно выбрать участок реальной трассы из книги длиной 3–5 минут игрового времени и отрабатывать именно его. Правила выбывания (застрял, перевёрнут, вылетел за кромку) задаются отдельно для каждого режима и хранятся как данные, а не зашиты в код.\n\nRP-режим. Игра служит средой для ролевой игры: гонка идёт по всей трассе целиком. Сломанный корабль не дисквалифицируется автоматически, он ждёт эвакуации, а решения (штраф, возврат на трассу, дисквалификация) принимают живые судьи.\n\nСетевая гонка без RP: правила применяет автомат. В далёкой перспективе возможна ролевая игра (RPG)."},
	{"t": "Роли и состояния", "body": "Роли. Гонщик ранжируется и может быть дисквалифицирован. Судья или наблюдатель (в RP-режиме) дисквалифицирует, возвращает на трассу, назначает штраф. Служебная техника (эвакуаторы, флайеры-репортёры, сопровождение) без ранга летает вне трассы.\n\nСостояния гонщика: на дистанции; застрял (нет продвижения, нет моторов или перевёрнут); ждёт эвакуации; возвращён со штрафом; дисквалифицирован (в том числе за подъём выше кромки каньона); финишировал.\n\nВсе решения идут через один механизм «решение по участнику»: в RP-режиме его вызывает судья, в остальных режимах автомат."},
	{"t": "Трасса из книги", "body": "В книге трасса — разлом-каньон длиной около тысячи километров у экватора планеты. Это не одна линия, а дерево развилок: часть пути проходят все участники, часть — по разным каналам, и о соседнем канале знаешь только со слов комментатора. Искусственные тупики на схеме не отмечены, поэтому каждый год пилоты открывают трассу «на ощупь».\n\nУчастки: Малый Сток, Игольное Ушко, Заворот Кишок, Задница Дьявола, Крысоловка (технический тоннель), Песочные Часы с фальш-дном и финиш.\n\nВся книжная трасса займёт около часа игры. В тренировочном режиме можно выбрать участок на 3–5 минут, в RP-режиме проходится вся трасса целиком."},
	{"t": "Трасса в демо", "body": "В демо трасса сгенерирована программой и не повторяет книжную: около 640 км, три срезки (узкие извилистые ущелья с изломанными краями, которые сокращают путь) и несколько тупиков, в конце которых стоят каменные «леса» столбов в духе Чжанцзяцзе. Ошибиться и потеряться в каньоне здесь можно так же, как в книге.\n\nУчастков из книги (Игольное Ушко, Заворот Кишок, Задница Дьявола, Крысоловка, Песочные Часы) в демо нет: их построят сразу в Unreal."},
	{"t": "Ограничения демо", "body": "Графика и рельеф. В Godot рельеф задан формулой высоты: каньон слоистый, с уступами, но без нависающих скал, пещер, арок и тоннелей. Освещение, туман и материалы упрощены, нет качественных теней и детальных скал.\n\nКарта. Есть только упрощённая схема линии трассы, настоящей карты каньона с лабиринтом пока нет. Трасса одна.\n\nОстальное. Нет сетевой игры, судей и служебной техники. Соперники — боты с общим набором повадок. Скорости и размеры каньона подобраны для удобства управления, а не по книжным масштабам."},
	{"t": "Что будет в Unreal", "body": "Итоговая игра делается на Unreal Engine. Трассу строят в нём сразу, а не переносят из Godot: инструменты ландшафта, Nanite и World Partition позволяют построить каньон длиной до тысячи километров с тоннелями, нависающими скалами, арками, Крысоловкой и Песочными Часами.\n\nГрафика: реалистичное освещение, пыль, погода, детальные скалы и корабли. Карта: полная схема трассы с развилками (искусственные тупики на ней по-прежнему не отмечены) и карта участка во время гонки.\n\nИз Godot переносятся числа: параметры управления, логика ботов, правила гонки, размеры и скорости."},
	{"t": "Корабли", "body": "Сейчас четыре корабля («Третий шанс», «Фрея», «Долгоносик», «Аргамак») сделаны из одной базовой модели: нейросеть изменила её пропорции и добавила или убрала каюты, а ливреи различаются только окраской. Поэтому они так похожи друг на друга.\n\nВ финальной версии каждый корабль станет уникальной моделью со своей формой корпуса, моторами и характером, как в книге: у каждого свои сильные стороны и слабости. Кораблей тоже станет больше."},
	{"t": "Иллюстрации", "body": "Из книги взяты только картинки уровней сложности, пока без разрешения художника. Все остальные изображения (фоны меню, иконки грамот и другие) сгенерированы нейросетью.\n\nЭто временное решение для демо-прототипа. В дальнейшем все эти изображения планируется заменить оригинальными, созданными специально для игры."},
	{"t": "Авторство и творческий вклад", "body": "Harvester — автор идеи и разработчик игры.\n\nManekiNeko — художник и дизайнер. Её иллюстрации космических кораблей для этой вселенной вдохновили появление идеи игры. С её разрешения планируется использовать концепты четырёх кораблей с обязательным указанием авторства. Эти концепты пока не включены в демо.\n\nRe:Cycle — автор музыкальных композиций, предоставленных для использования в игре с его разрешения. Музыка не создавалась специально для проекта."},
	{"t": "Управление", "body": "Корабль держится на трёх видах моторов: тяговые разгоняют, взлётные держат высоту и тормозят, маневровые на крыльях поворачивают и сдвигают. Есть пять уровней сложности управления: чем выше, тем меньше помогает гашение лишней инерции (самый сложный — «Киборг»).\n\nДетали отрываются при ударах, потеря моторов меняет поведение корабля. Эта модель управления переносится в Unreal."},
	{"t": "Сторонние материалы и благодарности", "body": "Текстуры: LeLu VFX — LeLu’s Free Textures Pack 1 (CC0, атрибуция не требуется по условиям страницы). Источник: https://leluvfx.gumroad.com/l/freeTextures. Автор разрешает коммерческое использование и изменение текстур, но запрещает перепродажу и распространение самого набора.\n\nТехнические референсы по VFX (не включены в игру): GodotSimpleExplosionVFX и GodotExplosionVFX, автор Duarte David, лицензия MIT, Copyright 2020. Их репозитории были изучены; код и ресурсы из них в проект не переносились.\n\nПодробные сведения об источниках и условиях: https://github.com/Harvester-76/carnival-race/blob/godot-demo/ASSET_SOURCES.md"}]


const CREAM := Color(0.97, 0.9, 0.75)
const ORANGE := Color(1.0, 0.58, 0.16)
const DARK := Color(0.07, 0.05, 0.03, 0.62)
const LEVEL_DESC := ["Максимальная помощь: корабль едет почти как автомобиль, сам выравнивается по крену.",
	"Сильная помощь: снос гасится, крен выравнивается.", "Помощь слабее, управление ближе к настоящему.",
	"Без гашения сноса: инерция как есть. Для тех, кто освоился.", "Всё вручную: нет удержания высоты и стабилизации, схема 2. Вращение гасит только атмосфера — чем выше, тем слабее. Для психов."]

var sfx: UiSfx

func _ready() -> void:
	layer = 10
	_apply_volume()                                                            # общая громкость из настроек действует с запуска, а не только после её изменения
	sfx = UiSfx.new(); sfx.cfg = main.cfg; add_child(sfx)
	root = Control.new(); root.set_anchors_preset(Control.PRESET_FULL_RECT); root.mouse_filter = Control.MOUSE_FILTER_IGNORE; add_child(root)
	marker_root = Control.new(); marker_root.set_anchors_preset(Control.PRESET_FULL_RECT); marker_root.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(marker_root); root.move_child(marker_root, 0)
	_build_hud(); _build_menu(); _build_results()
	call_deferred("_check_platform"); call_deferred("_check_derived"); call_deferred("_apply_tamper")
	skin = MenuSkin.new(); root.add_child(skin); skin.route_map = hud.route_map; skin.visible = false
	_show_state("hud")

func _lbl(text: String, size: int, col: Color, parent: Control, pos := Vector2.ZERO) -> Label:
	var l := Label.new(); l.text = text; l.position = pos
	l.add_theme_font_size_override("font_size", size); l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9)); l.add_theme_constant_override("outline_size", maxi(3, size / 7))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE; parent.add_child(l); return l

# ---------- HUD ----------
func _build_hud() -> void:
	ov_ctl = Control.new(); ov_ctl.set_anchors_preset(Control.PRESET_FULL_RECT); ov_ctl.mouse_filter = Control.MOUSE_FILTER_IGNORE; ov_ctl.visible = false; root.add_child(ov_ctl); ov_ctl.draw.connect(_draw_ov)
	lbl_skip = _lbl("A / Enter — пропустить заставку", 24, Color(1, 1, 1, 0.8), root, Vector2(1030, 835)); lbl_skip.visible = false
	hud_root = Control.new(); hud_root.set_anchors_preset(Control.PRESET_FULL_RECT); hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(hud_root)
	hud = HudWidgets.new(); hud_root.add_child(hud); hud.setup(main, self)
	var cc := Control.new(); cc.set_anchors_preset(Control.PRESET_CENTER); cc.mouse_filter = Control.MOUSE_FILTER_IGNORE; hud_root.add_child(cc)
	lbl_count = _lbl("", 200, ORANGE, cc, Vector2(-300, -250)); lbl_count.add_theme_constant_override("outline_size", 10)      # отсчёт: Dela 200, обводка ink 10
	lbl_count.add_theme_font_override("font", load("res://menu_v2/fonts/DelaGothicOne-400.ttf")); lbl_count.add_theme_color_override("font_outline_color", Color("060A18"))
	lbl_count.size = Vector2(600, 260); lbl_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; lbl_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; lbl_count.pivot_offset = Vector2(300, 130)

func _map_setup() -> void:
	var lo := Vector2(1e12, 1e12); var hi := Vector2(-1e12, -1e12)
	for p in main.trk_pts: lo = lo.min(p); hi = hi.max(p)
	var sz := hi - lo
	map_s = minf(240.0 / maxf(sz.x, 1.0), 240.0 / maxf(sz.y, 1.0))
	map_b = Rect2(lo, sz)

func _ovp(p: Vector2) -> Vector2:
	return ov_off + (p - map_b.position) * ov_sc

func _draw_ov() -> void:                                                    # схема трассы над общим планом решётки (последний слайд вступления): маршрут прорисовывается от старта к финишу за 1,2 с и быстро уходит
	var u: float = main.intro_map_t(); var c := ov_ctl
	var a := (1.0 - smoothstep(1.5, 1.9, u)) * smoothstep(0.0, 0.25, u)
	if a <= 0.0 or u < 0.0: return
	if map_b.size == Vector2.ZERO: _map_setup()
	c.draw_rect(Rect2(Vector2.ZERO, c.size), Color(0.02, 0.012, 0.008, 0.5 * a))
	var area := Rect2(c.size.x * 0.07, c.size.y * 0.17, c.size.x * 0.86, c.size.y * 0.68)
	ov_sc = minf(area.size.x / maxf(map_b.size.x, 1.0), area.size.y / maxf(map_b.size.y, 1.0))
	ov_off = area.position + (area.size - map_b.size * ov_sc) * 0.5
	var rev := smoothstep(0.0, 1.0, clampf(u / 1.2, 0.0, 1.0))
	var n: int = int(main.trk_pts.size() * rev)
	var pts := PackedVector2Array()
	for i in range(0, n, 3): pts.append(_ovp(main.trk_pts[i]))
	if pts.size() > 1: c.draw_polyline(pts, Color(0.97, 0.88, 0.68, a), 5.0, true)
	var ba := clampf((u - 0.7) / 0.5, 0.0, 1.0) * a
	if ba > 0.0:
		for br in main.branches:
			var bp := PackedVector2Array(); for p in (br["pts"] as PackedVector2Array): bp.append(_ovp(p))
			if bp.size() > 1: c.draw_polyline(bp, Color(1.0, 0.54, 0.12, ba), 4.0, true)
	var f := ThemeDB.fallback_font
	var s0: float = main.s0 if main.s0 >= 0.0 else 0.0
	var ps := _ovp((main._track_at(s0) as Array)[0]); var pf2 := _ovp((main._track_at(s0 + main.race_len) as Array)[0])
	c.draw_circle(ps, 9.0, Color(0.3, 1.0, 0.4, a)); c.draw_string(f, ps + Vector2(14, -10), "СТАРТ", HORIZONTAL_ALIGNMENT_LEFT, 300, 28, Color(0.3, 1.0, 0.4, a))
	if rev > 0.92:
		var fa := clampf((rev - 0.92) / 0.08, 0.0, 1.0) * a
		c.draw_circle(pf2, 9.0, Color(1.0, 0.3, 0.2, fa)); c.draw_string(f, pf2 + Vector2(14, -10), "ФИНИШ", HORIZONTAL_ALIGNMENT_LEFT, 300, 28, Color(1.0, 0.3, 0.2, fa))
	c.draw_string(f, Vector2(c.size.x * 0.07, c.size.y * 0.12), "ТРАССА · %d КМ" % int(round(main.race_len / 1000.0)), HORIZONTAL_ALIGNMENT_LEFT, 900, 46, Color(1.0, 0.54, 0.12, a))
	if ba > 0.0: c.draw_string(f, Vector2(c.size.x * 0.07, c.size.y * 0.89), "оранжевым — срезки", HORIZONTAL_ALIGNMENT_LEFT, 700, 26, Color(1.0, 0.54, 0.12, ba))

# ---------- Меню / пауза ----------
# Страницы: main (меню/пауза) → settings → controls (→ keys, advanced → organ:<ключ>) | sound | camera
var page := "main"
var scroll: ScrollContainer
var vbox: VBoxContainer
var page_lbl: Label
var plot: Control
var fl_pad := 0
var fl_kb := 0
var pm_sel := ""                     # экран «Кнопки геймпада»: id выбранного элемента (открыт список действий)
var pm_cur := "a4"                   # курсор с клавиатуры
var pm_opt := 0
var pm_top := 0
var pm_frame := -1
var pm_lat := {}                     # оси, которые уже сработали и ещё не вернулись в ноль
var pm_msg := ""
var pm_msg_t := 0.0
var capturing := ""                    # id действия, для которого ждём нажатие клавиши
var opened_frame := -1
const ORGAN_SHORT := {"thr": "Газ (тяговые моторы)", "pitch": "Тангаж", "yaw": "Рыскание", "roll": "Крен", "shunt": "Маневровые (вектор)", "boost": "Усиление маневровых", "lift": "Взлётные моторы"}

class PlotCtl extends Control:
	var ui
	func _init() -> void:
		custom_minimum_size = Vector2(560, 520); mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _draw() -> void:
		if not ui.page.begins_with("organ:"): return
		var organ: String = ui.page.substr(6)
		var tn = ui.main.tune
		var f := ThemeDB.fallback_font
		var s: float = tn.v[organ + ".start"]; var mx: float = tn.v[organ + ".max"]
		var t: float = tn.time_of(organ)
		var lo := minf(0.0, minf(s, mx)); var hi := maxf(0.0, maxf(s, mx))
		if hi - lo < 0.0001: hi = lo + 1.0
		var titles := ["Стик / курок геймпада: усилие по отклонению", "Кнопка геймпада / клавиша-стрелка: усилие по времени удержания"]
		for pi in 2:
			var oy := pi * 270.0
			draw_rect(Rect2(0, oy, 560, 250), Color(0.04, 0.025, 0.015, 0.78))
			draw_string(f, Vector2(10, oy + 20), titles[pi], HORIZONTAL_ALIGNMENT_LEFT, 540, 15, Color(1.0, 0.78, 0.4))
			var r := Rect2(54, oy + 34, 490, 170)
			for i in 11:
				var x := r.position.x + r.size.x * i / 10.0
				draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), Color(1, 1, 1, 0.10 if i % 5 else 0.25))
				var y := r.position.y + r.size.y * i / 10.0
				draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), Color(1, 1, 1, 0.10 if i % 5 else 0.25))
			for i: int in [0, 5, 10]:
				var val: float = lo + (hi - lo) * i / 10.0
				draw_string(f, Vector2(6, r.end.y - r.size.y * i / 10.0 + 4), "%.2f" % val, HORIZONTAL_ALIGNMENT_LEFT, 46, 12, Color(0.8, 0.8, 0.8))
				var xv := (1.0 * i / 10.0) if pi == 0 else (t * i / 10.0)
				draw_string(f, Vector2(r.position.x + r.size.x * i / 10.0 - 12, r.end.y + 16), "%.2f" % xv, HORIZONTAL_ALIGNMENT_LEFT, 40, 12, Color(0.8, 0.8, 0.8))
			draw_string(f, Vector2(r.position.x, r.end.y + 36), "отклонение 0…1" if pi == 0 else "время удержания, с", HORIZONTAL_ALIGNMENT_LEFT, 490, 12, Color(0.65, 0.65, 0.65))
			var dz: float = clampf(float(ui.main.cfg["deadzone"]), 0.0, 0.9) if pi == 0 else 0.0
			if dz > 0.0:
				draw_rect(Rect2(r.position.x, r.position.y, r.size.x * dz, r.size.y), Color(0.9, 0.25, 0.2, 0.22))
				draw_string(f, Vector2(r.position.x + 4, r.position.y + 14), "мёртвая зона", HORIZONTAL_ALIGNMENT_LEFT, 120, 12, Color(1, 0.55, 0.5))
			var pts := PackedVector2Array()
			for i in 81:
				var u := i / 80.0
				var e: float = tn.effort(organ, maxf(u, 0.0001)) if i > 0 else s
				pts.append(Vector2(r.position.x + r.size.x * (dz + (1.0 - dz) * u), r.end.y - r.size.y * (e - lo) / (hi - lo)))
			draw_polyline(pts, Color(1, 0.8, 0.25), 2.5)
			draw_circle(pts[0], 5, Color(0.4, 1, 0.5)); draw_circle(pts[80], 5, Color(1, 0.4, 0.4))

func _build_menu() -> void:
	dim = ColorRect.new(); dim.set_anchors_preset(Control.PRESET_FULL_RECT); dim.color = Color(0.05, 0.03, 0.02, 0.22); dim.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(dim)
	menu_panel = Control.new(); menu_panel.set_anchors_preset(Control.PRESET_FULL_RECT); menu_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(menu_panel)
	side = ColorRect.new(); side.position = Vector2(0, 0); side.size = Vector2(760, 2000); side.color = Color(0.04, 0.025, 0.015, 0.72); side.mouse_filter = Control.MOUSE_FILTER_IGNORE; menu_panel.add_child(side)
	title_lbl = _lbl("КАРНАВАЛЬСКАЯ\nГОНКА", 76, CREAM, menu_panel, Vector2(90, 70))
	sub_lbl = _lbl("Космоолухи · демо-прототип", 26, ORANGE, menu_panel, Vector2(96, 290))
	page_lbl = _lbl("", 38, ORANGE, menu_panel, Vector2(90, 40)); page_lbl.custom_minimum_size = Vector2(620, 0); page_lbl.size = Vector2(620, 90); page_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scroll = ScrollContainer.new(); scroll.position = Vector2(90, 330); scroll.size = Vector2(640, 380); scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE; menu_panel.add_child(scroll)
	vbox = VBoxContainer.new(); vbox.custom_minimum_size = Vector2(620, 0); vbox.add_theme_constant_override("separation", 8); vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE; scroll.add_child(vbox)
	desc_lbl = _lbl("", 20, Color(1, 1, 1, 0.75), menu_panel, Vector2(96, 730))
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; desc_lbl.custom_minimum_size = Vector2(620, 0); desc_lbl.size = Vector2(620, 80)
	hint_lbl = _lbl("↑↓ выбор    A / Enter подтвердить    ◀ ▶ изменить    B / Esc назад", 18, Color(1, 1, 1, 0.5), menu_panel, Vector2(96, 842))
	hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; hint_lbl.custom_minimum_size = Vector2(620, 0); hint_lbl.size = Vector2(620, 40)
	plot = PlotCtl.new(); plot.ui = self; plot.position = Vector2(800, 120); menu_panel.add_child(plot)
	_build_static_dialog()

func _build_static_dialog() -> void:
	static_dialog_overlay = Control.new()
	static_dialog_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	static_dialog_overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	static_dialog_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	static_dialog_overlay.z_index = 100
	static_dialog_overlay.visible = false
	root.add_child(static_dialog_overlay)
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.015, 0.025, 0.07, 0.72)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	static_dialog_overlay.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	static_dialog_overlay.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(620, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.025, 0.045, 0.105, 0.94)
	panel_style.border_color = Color(1.0, 0.54, 0.12, 0.95)
	panel_style.set_border_width_all(2)
	panel_style.set_corner_radius_all(8)
	panel_style.shadow_color = Color(0, 0, 0, 0.42)
	panel_style.shadow_size = 18
	panel_style.content_margin_left = 30
	panel_style.content_margin_right = 30
	panel_style.content_margin_top = 24
	panel_style.content_margin_bottom = 24
	panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	panel.add_child(box)
	static_dialog_title = Label.new()
	static_dialog_title.add_theme_color_override("font_color", ORANGE)
	static_dialog_title.add_theme_font_size_override("font_size", 30)
	static_dialog_title.add_theme_font_override("font", load("res://menu_v2/fonts/DelaGothicOne-400.ttf"))
	static_dialog_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(static_dialog_title)
	static_dialog_body = Label.new()
	static_dialog_body.add_theme_color_override("font_color", CREAM)
	static_dialog_body.add_theme_font_size_override("font_size", 20)
	static_dialog_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	static_dialog_body.custom_minimum_size = Vector2(540, 0)
	static_dialog_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(static_dialog_body)
	static_install_status = Label.new()
	static_install_status.add_theme_color_override("font_color", CREAM)
	static_install_status.add_theme_font_size_override("font_size", 18)
	static_install_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	static_install_status.custom_minimum_size = Vector2(540, 44)
	static_install_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	static_install_status.visible = false
	box.add_child(static_install_status)
	static_install_bar = DialogProgressBar.new()
	static_install_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	static_install_bar.visible = false
	box.add_child(static_install_bar)
	static_install_percent = Label.new()
	static_install_percent.add_theme_color_override("font_color", ORANGE)
	static_install_percent.add_theme_font_size_override("font_size", 18)
	static_install_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	static_install_percent.visible = false
	box.add_child(static_install_percent)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 12)
	box.add_child(buttons)
	static_dialog_secondary = _static_dialog_button()
	static_dialog_secondary.pressed.connect(_on_static_dialog_secondary)
	buttons.add_child(static_dialog_secondary)
	static_dialog_primary = _static_dialog_button()
	static_dialog_primary.pressed.connect(_on_static_dialog_primary)
	buttons.add_child(static_dialog_primary)

func _static_dialog_button() -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(190, 54)
	b.add_theme_font_size_override("font_size", 20)
	b.add_theme_color_override("font_color", CREAM)
	b.add_theme_color_override("font_hover_color", Color("060A18"))
	b.add_theme_color_override("font_pressed_color", Color("060A18"))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.04, 0.075, 0.16, 0.72)
	normal.border_color = Color(1.0, 0.54, 0.12, 0.88)
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(4)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(1.0, 0.54, 0.12, 0.95)
	var pressed := hover.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.9, 0.36, 0.06, 1.0)
	var focus := normal.duplicate() as StyleBoxFlat
	focus.border_color = CREAM
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("focus", focus)
	return b

func _show_static_dialog(mode: String, title: String, body: String, primary_text: String, primary_action: Callable, secondary_text := "", secondary_action := Callable()) -> void:
	static_dialog_mode = mode
	static_dialog_title.text = title
	static_dialog_body.text = body
	static_dialog_primary.text = primary_text
	static_dialog_primary_action = primary_action
	static_dialog_secondary.text = secondary_text
	static_dialog_secondary_action = secondary_action
	static_dialog_secondary.visible = not secondary_text.is_empty()
	static_dialog_primary.visible = mode != "progress"
	static_dialog_secondary.visible = mode != "progress" and not secondary_text.is_empty()
	static_dialog_body.visible = not body.is_empty()
	static_install_status.visible = mode == "progress"
	static_install_bar.visible = mode == "progress"
	static_install_percent.visible = mode == "progress"
	static_dialog_overlay.show()
	static_dialog_primary.grab_focus()

func _hide_static_dialog() -> void:
	static_dialog_overlay.hide()
	static_dialog_mode = ""
	static_dialog_primary_action = Callable()
	static_dialog_secondary_action = Callable()

func _on_static_dialog_primary() -> void:
	var action := static_dialog_primary_action
	_hide_static_dialog()
	if action.is_valid(): action.call()

func _on_static_dialog_secondary() -> void:
	var action := static_dialog_secondary_action
	_hide_static_dialog()
	if action.is_valid(): action.call()

func _bool_item(label: String, key: String, hint := "") -> Dictionary:
	return {"t": "%s:  %s" % [label, "ВКЛ" if main.cfg[key] else "выкл"], "l": label, "kind": "toggle", "on": bool(main.cfg[key]), "d": hint, "a": func(): _tog(key), "s": func(_d): _tog(key)}

func _tv_bool_item(label: String, key: String, hint := "") -> Dictionary:
	var enabled := float(main.tune.v.get(key, 1.0)) >= 0.5
	var toggle := func(): _set_tv(key, 0.0 if enabled else 1.0); _refresh_items()
	return {"t": "%s:  %s" % [label, "ВКЛ" if enabled else "выкл"], "l": label, "kind": "toggle", "on": enabled, "d": hint, "a": toggle, "s": func(_d): toggle.call()}

func _num_item(label: String, get_v: Callable, set_v: Callable, step: float, lo: float, hi: float, hint := "", fmt := "%.2f") -> Dictionary:
	var stepf := func(d: int): set_v.call(clampf(snappedf(float(get_v.call()) + d * step, step * 0.01), lo, hi))
	return {"t": ("%s:  ◀ " + fmt + " ▶") % [label, get_v.call()], "l": label, "kind": "slider", "pct": (float(get_v.call()) - lo) / maxf(hi - lo, 0.0001), "vtxt": fmt % get_v.call(), "tw": 300.0, "d": hint, "a": func(): stepf.call(1), "s": stepf}

func _tv_item(label: String, key: String, step: float, lo: float, hi: float, hint := "", fmt := "%.2f") -> Dictionary:
	return _num_item(label, func(): return main.tune.v[key], func(x): _set_tv(key, x), step, lo, hi, hint, fmt)

func _page_items() -> Array:
	var lv: String = main.LEVEL_NAMES[main._lvl()]
	var lvl_desc: String = main.LEVEL_TAGS[main._lvl()] + "\n" + LEVEL_DESC[main._lvl()]
	if state == "pause": lvl_desc += "\n\nДля результатов, рекордов и достижений будет учтён минимальный уровень сложности, использованный за этот заезд."
	var lvl_item := {"t": "Сложность:  ◀ %s ▶" % lv, "l": "Сложность", "kind": "choice", "val": lv, "cw": 300.0, "cfs": 26, "d": lvl_desc, "s": func(d): _change_level(d), "a": func(): _change_level(1), "id": "level"}
	var sid: int = clampi(int(main.cfg.get("ship", 0)), 0, main.ship_names.size() - 1)
	var ship_item := {"t": "Корабль:  ◀ %s ▶" % main.ship_names[sid], "l": "Корабль", "kind": "choice", "val": main.ship_names[sid], "cw": 300.0, "cfs": 26, "d": main.ship_desc(sid), "s": func(d): _change_ship(d), "a": func(): _change_ship(1), "id": "ship"}
	var back := {"t": "Назад", "a": func(): back_page()}
	var it: Array = []
	match page:
		"main":
			if state == "menu":
				var track_mode := "Static" if String(main.cfg.get("track_mode", "STATIC")) == "STATIC" else "Generated"
				var track_item := {"t": "Трасса: ◀ %s ▶" % track_mode, "l": "Трасса", "kind": "choice", "val": track_mode, "cw": 300.0, "cfs": 26, "d": "Generated — процедурная трасса. Static — подготовленная трасса seed 11 / 650 км.", "s": func(_d): _set_track_mode(String(main.cfg.get("track_mode", "STATIC")) != "STATIC"), "a": func(): _set_track_mode(String(main.cfg.get("track_mode", "STATIC")) != "STATIC"), "id": "track_mode"}
				it = [{"t": "Старт", "a": func(): _start_race(), "id": "start"}, lvl_item, ship_item, track_item, {"t": "Достижения", "kind": "action", "a": func(): goto_page("ach"), "id": "achievements"}, {"t": "Настройки", "kind": "action", "a": func(): goto_page("settings"), "id": "settings"}, {"t": "Об игре", "kind": "action", "a": func(): goto_page("about"), "id": "about"}, {"t": "Выход", "a": func(): goto_page("exit"), "id": "exit"}]
			elif state == "pause":
				it = [{"t": "Продолжить", "a": func(): close_pause()}, {"t": "Начать заново", "a": func(): _restart()}, {"t": "Вернуть на трассу  (+20 с)", "a": func(): close_pause(); main._unstick()}, lvl_item, {"t": "Настройки", "kind": "action", "a": func(): goto_page("settings")}, {"t": "В главное меню", "a": func(): _to_menu()}]
		"exit":
			it = [{"t": "Да, выйти", "a": func(): _quit_game()}, {"t": "Остаться", "a": func(): grant("timid"); back_page()}]
		"link":
			it = [{"t": "Закрыть", "a": func(): back_page()}, {"t": "Перейти", "a": func(): OS.shell_open(String(link_cur.get("url", ""))); back_page()}]
		"project":
			for ps in PROJECT_SECTIONS: it.append({"t": ps["t"], "body": ps["body"]})
		"about":
			it = [
				{"role": "Проект", "name": "Планы и режимы", "d": "Описание режимов, трассы, ограничений демо и планов на Unreal.", "a": func(): goto_page("project")},
				{"role": "Автор идеи и разработчик", "name": "Harvester", "tg": "https://t.me/another_test_subject", "d": "Автор идеи и разработчик Godot-демо.", "a": func(): open_link("Telegram-канал Harvester", "https://t.me/another_test_subject", "tg")},
				{"role": "Концепты кораблей", "name": "ManekiNeko", "vk": "https://vk.ru/natalyzyko", "d": "Четыре концепта кораблей; использование запланировано с разрешения и с указанием авторства.", "a": func(): open_link("ManekiNeko — VK", "https://vk.ru/natalyzyko", "vk")},
				{"role": "Исходники проекта", "name": "GitHub", "gh": GITHUB_URL, "d": "Исходный код и история разработки проекта.", "a": func(): open_link("Проект на GitHub", GITHUB_URL, "github")},
				{"role": "Музыка", "name": "Re:Cycle", "links": true, "lk": about_link, "d": "Музыка предоставлена автором с разрешения; не создавалась специально для игры.", "s": func(d): about_link = posmod(about_link + d, 2), "a": func(): open_link(["Re:Cycle — VK", "Re:Cycle — SoundCloud"][about_link], LINKS[about_link], ["vk_music", "soundcloud"][about_link])}
			]
		"ach":
			var got: Dictionary = main.cfg.get("ach", {})
			for a in ACH:
				var has: bool = got.has(a["id"])
				it.append({"id": a["id"], "title": a["title"], "cond": a["cond"], "st": "got" if has else ("hidden" if a.get("hidden", false) else "lock"), "when": String(got.get(a["id"], "")), "prog": "" if has else _ach_prog(String(a["id"]))})
		"settings":
			it = [{"t": "Управление", "kind": "action", "a": func(): goto_page("controls")}, {"t": "Звук", "kind": "action", "a": func(): goto_page("sound")}, {"t": "Камера", "kind": "action", "a": func(): goto_page("camera")}, {"t": "Интерфейс", "kind": "action", "d": "Режим HUD, прозрачность панелей, отступ от края экрана и что показывать.", "a": func(): goto_page("interface")}, {"t": "Производительность", "kind": "action", "d": "Кэширование и другие параметры производительности.", "a": func(): goto_page("perf")}, back]
		"perf":
			it = [{"t": "Графика", "kind": "action", "d": "Упрощения картинки ради FPS: корпус, интерьер кораблей, моторы, тени, дым.", "a": func(): goto_page("perfgfx")}, {"t": "Память", "kind": "action", "d": "Кэширование трассы и текстур: быстрее перезагрузка сцены ценой оперативной памяти.", "a": func(): goto_page("perfmem")}, back]
		"perfgfx":
			var smoke_modes: Array = main.SMOKE_QUALITY_NAMES
			var smoke_mode := clampi(int(main.cfg.get("smoke_quality", main.SMOKE_QUALITY_SIMPLE)), main.SMOKE_QUALITY_OFF, main.SMOKE_QUALITY_REALISTIC)
			var smoke := {"t": "Качество дыма:  ◀ %s ▶" % smoke_modes[smoke_mode], "l": "Качество дыма", "kind": "choice", "val": smoke_modes[smoke_mode], "cw": 300.0, "cfs": 26, "d": "Упрощённый — исходный эффект. Реалистичный — более крупные клубы, выраженная турбулентность и плотность шлейфа, зависящая от скорости. Выключен — дым не создаётся; искры остаются.", "s": func(d): _change_smoke_quality(d), "a": func(): _change_smoke_quality(1), "id": "smoke_quality"}
			var hull_hint := "Детальный — как задумано, поддерживает вмятины от ударов. Упрощённый — тот же корпус с в разы меньшим числом полигонов (у соперников вблизи тоже); вмятины не появляются."
			var int_hint := "Салон, грузовой отсек, коридоры и комнаты — видны через иллюминаторы и в облётах. На FPS стоит до ~180 отрисовок на корабль."
			var anim_hint := "Мерцание дисков, «угли» в ядрах и пламя моторов станут неподвижными, картинка та же; экономит заполнение экрана вблизи. Ореолы форсажа остаются живыми."
			var sh_hint := "Солнечные тени рельефа и кораблей (до 600 м). Полный проход карты теней — одна из дорогих частей кадра."
			var terr_hint := "выкл — рельеф однотонными цветами пластов: полосы каньона остаются, а текстуры, микрорельеф и затенение кромок уходят. Большой выигрыш на заполнение экрана."
			var sky_hint := "выкл — чистый градиент неба с дымкой: без облаков, кольца и звезды. Экономия на каждом пикселе неба."
			var terr_lite_hint := "выкл — полный вид: параллакс слоёв, смешение соседних пластов и микрорельеф вдали. ВКЛ — облегчённый шейдер: пропускает второй пласт вне полосы перехода, лишние проходы карты высот и параллакс дальше 3 км — быстрее, но дальние стены выглядят площе."
			var pidx: int = main.gfx_preset_index()                              # «Свой» выводится сам, если ключи не совпали ни с одним пресетом
			var plabel := ("Красиво|Средне|Быстро".split("|")[pidx] if pidx >= 0 else "Свой")
			var preset := {"t": "Пресет:  ◀ %s ▶" % plabel, "l": "Пресет", "kind": "choice", "val": plabel, "cw": 220.0, "cfs": 26, "d": "Красиво — всё включено (замер: 1439 отрисовок). Средне — упрощённый корпус и без интерьера, тени живые: ~710 отрисовок, вид почти тот же. Быстро — всё упрощено, включая однотонный рельеф и простое небо. Ручное изменение любой строки ниже ставит пресет «Свой».", "s": func(d): main.apply_gfx_preset(posmod(main.gfx_preset_index() + d, 3)), "a": func(): main.apply_gfx_preset(posmod(main.gfx_preset_index() + 1, 3)), "id": "gfx_preset"}
			it = [preset, smoke, _gfx_bool_row("Корпус", "gfx_hull_detail", hull_hint, "set_gfx_hull_detail"), _gfx_bool_row("Интерьер кораблей", "gfx_interior", int_hint, "set_gfx_interior"), _gfx_bool_row("Анимация моторов", "gfx_engine_anim", anim_hint, "set_gfx_engine_anim"), _gfx_bool_row("Тени", "gfx_shadows", sh_hint, "set_gfx_shadows"), _gfx_bool_row("Текстуры рельефа", "gfx_terrain_textures", terr_hint, "set_gfx_terrain_textures"), _gfx_bool_row("Облегчённый рельеф", "gfx_terrain_lite", terr_lite_hint, "set_gfx_terrain_lite"), _gfx_bool_row("Небо с облаками", "gfx_sky_clouds", sky_hint, "set_gfx_sky_clouds"), back]
		"perfmem":
			var cache_hint := "Будет использоваться больше оперативной памяти, но карта будет быстрее загружаться при перезапуске."
			var tc := _bool_item("Кэширование трассы", "track_cache", cache_hint); tc["sub"] = cache_hint
			var tex_hint := "Текстуры кораблей и ливреек останутся в памяти: перезапуск заезда заметно быстрее (около 0,6 ГБ памяти)."
			var xc := _bool_item("Кэширование текстур", "tex_cache", tex_hint); xc["sub"] = tex_hint
			it = [tc, xc, back]
		"controls":
			it = [{"t": "Схема геймпада:  ◀ %d ▶" % (main.scheme_choice + 1), "l": "Схема геймпада", "kind": "choice", "val": "%d" % (main.scheme_choice + 1), "cw": 80.0, "cfs": 28, "d": "Схема 1: левый стик — тангаж (вверх-вниз) и крен (влево-вправо), бамперы LB/RB — рыскание, правый стик — маневровые (всё переназначается). Схема 2: каждый стик управляет своим бортом маневровых. На уровне «Киборг» всегда используется схема 2, но выбранная здесь схема сохраняется для остальных уровней.", "s": func(_d): _flip_scheme(), "a": func(): _flip_scheme()},
				_bool_item("Левый стик, влево-вправо: инверсия", "inv_lx"), _bool_item("Левый стик, вверх-вниз: инверсия", "inv_ly"),
				_bool_item("Правый стик, влево-вправо: инверсия", "inv_rx"), _bool_item("Правый стик, вверх-вниз: инверсия", "inv_ry"),
				_bool_item("Клавиатура: инверсия тангажа (стрелки вверх-вниз)", "inv_kb_pitch"),
				_num_item("Мёртвая зона стиков", func(): return float(main.cfg["deadzone"]), func(x): _set_cfg("deadzone", x), 0.01, 0.0, 0.4, "Отклонение стика, меньше которого он считается нулевым."),
				{"t": "Кнопки геймпада…", "kind": "action", "d": "Переназначение стиков, курков и кнопок геймпада: тангаж, крен, рыскание, газ и другие.", "a": func(): goto_page("pad")},
				{"t": "Клавиши клавиатуры…", "kind": "action", "d": "Переназначение клавиш: газ, взлётные, повороты, маневровые, камера и другие.", "a": func(): goto_page("keys")},
				{"t": "Расширенные…", "kind": "action", "d": "Степень нажатия: как растёт усилие от отклонения стика или от времени удержания кнопки.", "a": func(): goto_page("advanced")},
				{"t": "Сбросить кнопки геймпада", "d": "Вернуть кнопки и стики геймпада к значениям по умолчанию. Инверсии, схема и клавиши клавиатуры не меняются.", "a": func(): _reset_pad()},
				{"t": "Сбросить управление", "d": "Вернуть инверсии, схему, мёртвую зону и клавиши к значениям по умолчанию.", "a": func(): _reset_controls()}, back]
		"pad":
			for pb in main.PADBIND:
				var pid: String = pb[0]
				var pcap: bool = capturing == "pad:" + pid
				it.append({"t": "%s:  %s" % [pb[1], "нажмите кнопку или отклоните стик…" if pcap else main.pad_name(main.pad[pid])], "l": pb[1], "kind": "value", "val": "нажмите кнопку…" if pcap else main.pad_name(main.pad[pid]), "cap": pcap, "d": "A / Enter — выбрать, затем нажать кнопку, курок или отклонить стик. Esc или Start — отмена. Если назначение занято, действия поменяются местами.", "a": func(): capturing = "pad:" + pid; _refresh_items()})
			it.append({"t": "Сбросить кнопки геймпада", "a": func(): _reset_pad()})
			it.append(back)
		"keys":
			for kb in main.KEYBIND:
				var id: String = kb[0]
				var cap: bool = capturing == id
				it.append({"t": "%s:  %s" % [kb[1], "нажмите клавишу…" if cap else OS.get_keycode_string(main.keys[id]).to_upper()], "l": kb[1], "kind": "value", "val": "нажмите клавишу…" if cap else OS.get_keycode_string(main.keys[id]).to_upper(), "cap": cap, "d": "Enter / A — выбрать, затем нажать новую клавишу. Esc — отмена. Если клавиша занята, действия поменяются клавишами.", "a": func(): capturing = id; _refresh_items()})
			it.append({"t": "Сбросить клавиши", "a": func(): _reset_keys()})
			it.append(back)
		"advanced":
			for o in main.tune.ORGANS:
				var key: String = o[0]
				it.append({"t": ORGAN_SHORT.get(key, o[1]), "kind": "action", "d": o[2], "a": func(): goto_page("organ:" + key)})
			it.append({"t": "Сбросить все кривые", "d": "Вернуть степень нажатия всех органов к значениям по умолчанию.", "a": func(): _reset_organ(""), "d2": ""})
			it.append(back)
		"sound":
			it = [_num_item("Общая громкость", func(): return float(main.cfg["vol"]), func(x): _set_vol(x), 0.1, 0.0, 1.0, "Общая громкость игры.", "%.1f"),
				_num_item("Музыка в гонке", func(): return float(main.cfg["music"]), func(x): _set_music(x), 0.1, 0.0, 1.0, "Громкость музыки во время гонки и вступления.", "%.1f"),
				_num_item("Музыка в меню", func(): return float(main.cfg["menu_music"]), func(x): _set_menu_music(x), 0.1, 0.0, 1.0, "Громкость музыки в главном меню и на экране результатов.", "%.1f"),
				_num_item("Звуки корабля", func(): return float(main.cfg["ship_sfx"]), func(x): _set_cfg("ship_sfx", x), 0.1, 0.0, 1.0, "Гул моторов, маневровые, сигнал приближения к земле и взрывы при ударах.", "%.1f"),
				_num_item("Звуки интерфейса", func(): return float(main.cfg["sfx"]), func(x): _set_sfx(x), 0.1, 0.0, 1.0, "Щелчки, переключатели и сигналы меню.", "%.1f"), back]
		"interface":
			var hmn := ["Полный", "Минимальный", "Стрим"]
			var hm := clampi(int(main.cfg.get("hud_mode", 0)), 0, 2)
			it = [{"t": "Режим HUD:  ◀ %s ▶" % hmn[hm], "l": "Режим HUD", "kind": "choice", "val": hmn[hm], "cw": 300.0, "cfs": 26, "d": "Полный: все приборы. Минимальный: скорость, горизонт и предупреждения, остальное появляется на 2 с, когда нужно. Стрим: без приборов, гонка как зрелище. В гонке переключается клавишей F2.", "s": func(d): _change_hud_mode(d), "a": func(): _change_hud_mode(1)},
				_num_item("Прозрачность панелей", func(): return float(main.cfg["hud_alpha"]), func(x): _set_cfg("hud_alpha", x), 0.04, 0.0, 1.0, "Насколько плотно залиты тёмные плашки виджетов HUD: 0 — прозрачные, 1 — непрозрачные. По умолчанию 0,72.", "%.2f"),
				_num_item("Отступ HUD от края, %", func(): return float(main.cfg["hud_margin"]), func(x): _set_cfg("hud_margin", x), 0.5, 0.0, 5.0, "Для телевизоров, где обрезаются края: HUD немного сжимается к центру, чтобы целиком вписаться в экран с отступом. 5% — размеры около 90%. По умолчанию 0.", "%.1f"),
				_bool_item("Уровень сложности в HUD", "hud_level", "Подпись уровня под полосой прогресса (в режиме «Стрим» скрыта всегда)."),
				_bool_item("Чип удара под здоровьем", "hud_chip", "Строка словами «УДАР: ПРАВОЕ КРЫЛО · 0,9 с» под панелью здоровья. Выключите, если хватает дуг и подсветки на самой схеме."),
				{"t": "Сбросить интерфейс", "d": "Вернуть режим, прозрачность, отступ и переключатели HUD к значениям по умолчанию.", "a": func(): _reset_hud()}, back]
		"camera":
			var cvn: String = main.CAM_NAMES[clampi(int(main.cfg["cam_view"]), 0, main.CAM_NAMES.size() - 1)]
			it = [{"t": "Вид камеры:  ◀ %s ▶" % cvn, "l": "Вид камеры", "kind": "choice", "val": cvn, "cw": 320.0, "cfs": 26, "d": "Какой вид камеры включается в начале гонки. Во время гонки его можно менять клавишей камеры. «От первого лица» — из кабины, камера жёстко закреплена на корабле.", "s": func(d): _change_cam_view(d), "a": func(): _change_cam_view(1)},
				_tv_item("Плавность следования камеры", "cam_smooth", 0.1, 0.0, 5.0, "0 — жёсткая камера, больше — плавнее отстаёт от корабля.", "%.1f"),
				{"t": "Dolly Zoom…", "kind": "action", "d": "Чувствительность, длительность, смещение камеры и расширение угла при разгоне.", "a": func(): goto_page("camera_dolly")},
				_tv_item("Тряска камеры", "cam_shake", 0.1, 0.0, 2.0, "Тряска только при очень больших ускорениях (свыше ≈35 g) и при ударах. 0 — без тряски.", "%.1f"),
				_bool_item("Вибрация геймпада при ударах", "rumble", "Короткая вибрация геймпада при столкновениях; сила зависит от удара."), back]
		"camera_dolly":
			it = [_tv_bool_item("Dolly Zoom", "cam_dolly_enabled", "Включает или отключает эффект. По умолчанию включён."),
				_tv_item("Порог ускорения", "cam_dolly_accel", 50.0, 0.0, 3000.0, "Эффект включается только если камера находится позади корабля в пределах заданного угла. 0 — выключено.", "%.0f м/с²"),
				_tv_item("Допустимый угол сзади", "cam_dolly_rear_angle", 1.0, 0.0, 90.0, "Максимальное отклонение камеры от задней оси корабля для срабатывания эффекта.", "%.0f°"),
				_tv_item("Смещение камеры к кораблю", "cam_dolly_offset", 1.0, 0.0, 40.0, "Насколько приблизить камеру при силе эффекта 1. Уменьшите, если ближняя часть корабля становится слишком крупной.", "%.0f м"),
				_tv_item("Добавка угла FOV", "cam_dolly_fov", 1.0, 0.0, 40.0, "Сколько градусов добавить к обычному углу обзора при силе эффекта 1. Настраивается независимо от приближения.", "%.0f°"),
				_tv_item("Сила эффекта", "cam_dolly_strength", 0.05, 0.0, 1.0, "0 — эффект выключен; 1 — используются полные смещение камеры и добавка FOV.", "%.2f"),
				_tv_item("Длительность эффекта", "cam_dolly_duration", 0.1, 0.0, 3.0, "Половина времени занимает приближение камеры, половина — плавное возвращение. Шаг 0,1 с; 0 — выключено.", "%.1f с"), back]
		_:
			if page.begins_with("organ:"):
				var o: String = page.substr(6)
				it = [_tv_item("Стартовое усилие", o + ".start", 0.05, 0.0, 5.0, "Усилие в момент нажатия (стик: как только вышел из мёртвой зоны)."),
					_tv_item("Максимальное усилие", o + ".max", 0.05, 0.0, 5.0, "Усилие при полном отклонении стика или после полного времени удержания."),
					_tv_item("Время до максимума, с (кнопки, стрелки)", o + ".time", 0.05, 0.05, 3.0, "Сколько держать кнопку или клавишу, чтобы дойти до максимума. Для стиков не используется."),
					{"t": "Кривая:  ◀ %s ▶" % main.tune.FN_NAMES[int(main.tune.v[o + ".fn"])], "l": "Кривая", "kind": "choice", "val": String(main.tune.FN_NAMES[int(main.tune.v[o + ".fn"])]), "cw": 280.0, "cfs": 26, "d": "Линейная, экспоненциальная (вначале мягко, в конце резко) или логарифмическая (вначале резко).", "a": func(): _fn_step(o, 1), "s": func(d): _fn_step(o, d)},
					_tv_item("Крутизна кривой", o + ".k", 0.5, 0.5, 10.0, "Для экспоненты и логарифма: больше — круче изгиб. У линейной не используется.", "%.1f"),
					{"t": "Сбросить эту кривую", "a": func(): _reset_organ(o)}, back]
	return it

func _quit_game() -> void:
	if int(_stats().get("starts", 0)) == 0 and not has_ach("not_mine"):          # «Это не моё»: за всё время не начато ни одной гонки
		grant("not_mine")
		await get_tree().create_timer(1.6, true, false, true).timeout        # дать увидеть плашку и услышать звук
	get_tree().quit()

func _ach_prog(id: String) -> String:
	var st := _stats()
	match id:
		"klutz": return "%d / 10" % int(st.get("dsq_streak", 0))
		"pilot_test": return "%d / %d" % [_sarr("ships_done").size(), main.ship_names.size()]
		"academy": return "%d / 5" % _sarr("levels_done").size()
		"melomaniac": return "%d / %d" % [_sarr("heard").size(), MUSIC_ALL.size()]
		"tester": return "%d / %d" % [_sarr("screens").size(), _screens_total()]
		"km1000": return "%d / 20000 км" % int(float(st.get("km", 0.0)))
		"graveyard": return "%d / %d" % [_sarr("wrecked").size(), main.ship_names.size()]
		"connoisseur":
			var gt: Dictionary = main.cfg.get("ach", {}); var c4 := 0
			for k4 in ["academy", "pilot_test", "melomaniac"]: if gt.has(k4): c4 += 1
			if bool(st.get("cutscene", false)): c4 += 1
			return "%d / 4" % c4
		"vet25": return "%d / 25" % int(st.get("finishes", 0))
		"collector": return "%d / 20" % mini(_ach_count_others(), 20)
	return ""

func _change_hud_mode(d: int) -> void:
	main.cfg["hud_mode"] = posmod(int(main.cfg.get("hud_mode", 0)) + d, 3)
	if hud != null: hud.mode = int(main.cfg["hud_mode"])
	main._save_cfg(); _refresh_items()

func _reset_hud() -> void:
	main.cfg["hud_mode"] = 0; main.cfg["hud_alpha"] = 0.72; main.cfg["hud_margin"] = 0.0; main.cfg["hud_level"] = true; main.cfg["hud_chip"] = true
	if hud != null: hud.mode = 0
	main._save_cfg(); sfx.play("back"); _refresh_items()

func _tog(key: String) -> void:
	main.cfg[key] = not main.cfg[key]; main._save_cfg()

func _set_tv(key: String, x: float) -> void:
	main.tune.v[key] = x; main.tune.save_file()

func _set_cfg(key: String, x) -> void:
	main.cfg[key] = x; main._save_cfg()

func _gfx_bool_row(label: String, key: String, hint: String, setter: String) -> Dictionary:   # переключатель «Графики»: живой вызов сеттера main
	var on := bool(main.cfg.get(key, true))
	return {"t": "%s:  %s" % [label, "ВКЛ" if on else "выкл"], "l": label, "kind": "toggle", "on": on, "d": hint, "sub": hint, "a": func(): main.call(setter, not on), "s": func(_d): main.call(setter, not on)}

func _set_music(x: float) -> void:
	_set_cfg("music", x); main.music.refresh()

func _set_menu_music(x: float) -> void:
	_set_cfg("menu_music", x); main.music.refresh()

func _set_sfx(x: float) -> void:
	_set_cfg("sfx", x)

func _flip_scheme() -> void:
	main.scheme_choice = 1 - main.scheme_choice
	if main._lvl() != 4: main.scheme = main.scheme_choice
	main._save_cfg()

func _set_vol(x: float) -> void:
	main.cfg["vol"] = x; main._save_cfg(); _apply_volume()

func _reset_keys() -> void:
	for kb in main.KEYBIND: main.keys[kb[0]] = kb[2]
	main.apply_keys(); main._save_cfg()

func _reset_organ(o: String) -> void:
	if o == "": main.tune.reset_organs()
	else: main.tune.reset_organ(o)
	main.tune.save_file()

func _show_sel(c) -> void:
	if is_instance_valid(c) and c.is_inside_tree(): scroll.ensure_control_visible(c)

func _fn_step(o: String, d: int) -> void:
	main.tune.v[o + ".fn"] = float(posmod(int(main.tune.v[o + ".fn"]) + d, 3)); main.tune.save_file()

func _apply_volume() -> void:
	var v: float = float(main.cfg["vol"])
	AudioServer.set_bus_mute(0, v <= 0.001); AudioServer.set_bus_volume_db(0, linear_to_db(maxf(v, 0.0001)))

func _reset_pad() -> void:
	main._load_pad(); main.apply_pad(); main._save_cfg(); _refresh_items()

func _reset_controls() -> void:
	for k in ["inv_lx", "inv_ly", "inv_rx", "inv_ry", "swap_roll", "inv_kb_pitch"]: main.cfg[k] = false
	main._load_pad(); main.apply_pad()
	main.cfg["deadzone"] = 0.12; main.scheme = 0; main.scheme_choice = 0
	for kb in main.KEYBIND: main.keys[kb[0]] = kb[2]
	main.apply_keys(); main._save_cfg()

func goto_page(p: String) -> void:
	page = p; sel = 0; capturing = ""; pm_sel = ""; pm_cur = "a4"; _refresh_items(); _visit(p)

func back_page() -> void:
	capturing = ""; pm_sel = ""; sfx.play("back"); check_custom()
	var parent := {"settings": "main", "controls": "settings", "sound": "settings", "camera": "settings", "camera_dolly": "camera", "interface": "settings", "keys": "controls", "pad": "controls", "advanced": "controls", "perf": "settings", "perfmem": "perf", "perfgfx": "perf", "ach": "main", "about": "main", "project": "about", "link": "about", "exit": "main"}
	if page.begins_with("organ:"): page = "advanced"
	elif page == "main": return
	else: page = parent.get(page, "main")
	sel = 0; _refresh_items()
	if main.tune != null: main.tune.save_file()
	main._save_cfg()

func _page_title() -> String:
	match page:
		"settings": return "НАСТРОЙКИ"
		"controls": return "НАСТРОЙКИ › УПРАВЛЕНИЕ"
		"keys": return "УПРАВЛЕНИЕ › КЛАВИШИ"
		"pad": return "УПРАВЛЕНИЕ › ГЕЙМПАД"
		"advanced": return "УПРАВЛЕНИЕ › РАСШИРЕННЫЕ"
		"sound": return "НАСТРОЙКИ › ЗВУК"
		"camera": return "НАСТРОЙКИ › КАМЕРА"
		"camera_dolly": return "КАМЕРА › DOLLY ZOOM"
		"interface": return "НАСТРОЙКИ › ИНТЕРФЕЙС"
		"perf": return "НАСТРОЙКИ › ПРОИЗВОДИТЕЛЬНОСТЬ"
		"perfmem": return "ПРОИЗВОДИТЕЛЬНОСТЬ › ПАМЯТЬ"
		"perfgfx": return "ПРОИЗВОДИТЕЛЬНОСТЬ › ГРАФИКА"
		"ach": return "ДОСТИЖЕНИЯ"
		"about": return "ОБ ИГРЕ"
		"project": return "ОБ ИГРЕ › О ПРОЕКТЕ"
		"link": return "ОТКРЫТЬ ССЫЛКУ?"
		"exit": return "ВЫ УВЕРЕНЫ?"
	if page.begins_with("organ:"): return "РАСШИРЕННЫЕ › " + String(ORGAN_SHORT.get(page.substr(6), page.substr(6))).to_upper()
	return ""

func _refresh_items() -> void:
	if state == "results":
		items = [{"t": "Ещё раз", "id": "again"}, {"t": "В главное меню", "id": "tomenu"}]
		sel = clampi(sel, 0, items.size() - 1)
		skin.items = items; skin.sel = sel; skin.mode = "results"; skin.hint_btns = [{"k": "pad", "g": "↑↓", "l": "Выбор"}, {"k": "A", "g": "", "l": "Выбрать"}]
		for i in res_btns.size():
			var l: Label = res_btns[i]; l.text = ("▶ " if i == sel else "   ") + items[i]["t"]; l.add_theme_color_override("font_color", ORANGE if i == sel else CREAM)
		return
	items = _page_items()
	sel = clampi(sel, 0, maxi(items.size() - 1, 0))
	_sync_skin()
	var sub := page != "main"
	title_lbl.visible = (state == "menu" and not sub) or (state == "pause" and not sub)
	sub_lbl.visible = state == "menu" and not sub
	page_lbl.visible = sub; page_lbl.text = _page_title()
	side.size = Vector2(3000, 2000) if sub else Vector2(760, 2000); side.color = Color(0, 0, 0, 1) if sub else Color(0.04, 0.025, 0.015, 0.72)
	scroll.position = Vector2(90, 150 if sub else 330); scroll.size = Vector2(640, 560 if sub else 380)
	plot.visible = page.begins_with("organ:"); plot.queue_redraw()
	for c in vbox.get_children(): vbox.remove_child(c); c.queue_free()
	var cur: Label = null
	for i in items.size():
		var l := _lbl(("▶ " if i == sel else "   ") + String(items[i].get("t", "")), 34 if not sub else 28, ORANGE if i == sel else CREAM, vbox)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; l.custom_minimum_size = Vector2(620, 0)
		if i == sel: cur = l
		if items[i].has("sub"):                                                    # подсказка мелким шрифтом прямо под пунктом
			var sl := _lbl(String(items[i]["sub"]), 18, Color(1, 1, 1, 0.55), vbox)
			sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; sl.custom_minimum_size = Vector2(620, 0)
	if cur != null: _show_sel.call_deferred(cur)
	desc_lbl.text = String(items[sel].get("d", "")) if items.size() > 0 else ""

func _sync_skin() -> void:                                                 # данные для оформления меню v2 (menu_skin.gd)
	if skin == null: return
	var bt := func(k: String, g: String, l: String) -> Dictionary: return {"k": k, "g": g, "l": l}
	skin.items = items; skin.sel = sel
	skin.hint = String(items[sel].get("d", "")) if items.size() > 0 else ""
	var ud: Array = [bt.call("pad", "↑↓", "Выбор")]
	skin.title = _page_title(); skin.rows_w = 1000.0
	if plot != null and plot.get_parent() != skin: plot.get_parent().remove_child(plot); skin.add_child(plot)
	plot.visible = page.begins_with("organ:")
	if plot.visible: plot.position = skin.design_offset() + Vector2(860, 224); skin.rows_w = 720.0
	match page:
		"main":
			if state == "menu":
				skin.mode = "main"
				var bg_by_item := {"start": "bar", "track_mode": "track", "level": "port", "ship": "hangar", "achievements": "cabin", "settings": "engine", "about": "about", "exit": "exit"}
				var selected_id := String(items[sel].get("id", "")) if items.size() > 0 else "start"
				skin.bg_key = String(bg_by_item.get(selected_id, "bar"))
				skin.card = {}
				skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("pad", "◀▶", "Изменить"), bt.call("A", "", "Выбрать")]
				if selected_id == "level":
					var lvn: int = main._lvl()
					skin.card = {"n": lvn + 1, "total": 5, "name": main.LEVEL_NAMES[lvn], "slogan": main.LEVEL_TAGS[lvn], "desc": LEVEL_DESC[lvn], "pic": load("res://menu_v2/levels/level_%d.png" % (lvn + 1))}
				elif selected_id == "ship":
					var sid: int = clampi(int(main.cfg.get("ship", 0)), 0, main.ship_names.size() - 1)
					skin.card = {"n": sid + 1, "total": main.ship_names.size(), "name": main.ship_names[sid], "slogan": main.ship_slogan(sid), "desc": main.ship_desc(sid), "pic": main.ship_menu_pic(sid)}
				elif selected_id == "track_mode":
					skin.card = {"race_len": float(main.race_len)}
			else:
				skin.mode = "pause"; skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("A", "", "Выбрать"), bt.call("B", "", "Продолжить")]
		"about":
			var vi := Engine.get_version_info()
			skin.mode = "about"; skin.card = {"version": "демо-прототип · версия 0.1", "about": ABOUT_TEXT % ("%d.%d" % [vi["major"], vi["minor"]])}
			skin.hint = "Отзывы и баги: kolyanasd@gmail.com"
			skin.hint_btns = [bt.call("pad", "◀▶", "Ссылка"), bt.call("A", "", "Открыть ссылку"), bt.call("B", "", "Назад")]
		"link":
			skin.mode = "linkdlg"; skin.hint = String(link_cur.get("url", ""))
			skin.card = {"name": String(link_cur.get("name", "")), "qr": load("res://menu_v2/qr/%s.png" % String(link_cur.get("qr", "tg")))}
			skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("A", "", "Выбрать"), bt.call("B", "", "Закрыть")]
		"project":
			skin.mode = "project"; skin.hint = "Режимы, трасса, ограничения демо и планы на Unreal."
			skin.hint_btns = [bt.call("pad", "↑↓", "Раздел"), bt.call("B", "", "Назад")]
		"exit":
			skin.mode = "dialog"; skin.hint = "Игра закроется, несохранённого ничего нет."
			skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("A", "", "Выбрать"), bt.call("B", "", "Назад")]
		"pad":
			skin.mode = "padmap"
		"ach":
			skin.mode = "ach"; skin.hint = "Закрытые грамоты показывают условие. Скрытые откроются сами."
			skin.hint_btns = [bt.call("pad", "↑↓◀▶", "Выбор"), bt.call("B", "", "Назад")]
			if not Input.is_action_pressed("ui_accept"): pass
		_:
			skin.mode = "page"
			skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("pad", "◀▶", "Изменить"), bt.call("A", "", "Выбрать"), bt.call("B", "", "Назад")]

# ---------- Достижения ----------
func _ach_on() -> bool: return main.ui_shot == "" and not (main.evo_mode or main.test_mode or main.soak)

func _stats() -> Dictionary:
	var st = main.cfg.get("stats", {})
	if not (st is Dictionary): st = {}
	main.cfg["stats"] = st
	return st

func _sarr(key: String) -> Array:
	var st := _stats()
	if not st.has(key) or not (st[key] is Array): st[key] = []
	return st[key]

func _sadd(key: String, v) -> bool:                                          # добавить в множество статистики; true, если значение новое
	var a := _sarr(key)
	if a.has(v): return false
	a.append(v); return true

func has_ach(id: String) -> bool: return (main.cfg.get("ach", {}) as Dictionary).has(id)

func grant(id: String, ctx := "") -> void:                                   # выдать достижение сразу (не на экране финиша): всплывающая плашка и сохранение
	if not _ach_on() or has_ach(id): return
	var got: Dictionary = main.cfg.get("ach", {}); var dt := Time.get_datetime_dict_from_system()
	got[id] = "%02d.%02d.%d%s" % [dt["day"], dt["month"], dt["year"], (" · " + ctx) if ctx != "" else ""]
	main.cfg["ach"] = got; main._save_cfg()
	for a in ACH: if a["id"] == id: _toast("Достижение: " + String(a["title"])); break
	sfx.play("unlock")
	if id != "collector" and id != "connoisseur": _check_derived()

var toast_lbl: Label
var toast_t := 0.0
func _apply_tamper() -> void:                                                # файл прогресса правили руками: рекорды и достижения уже обнулены, выдаём единственное достижение
	if not main.tamper_flag: return
	main.tamper_flag = false; grant("hacker", "прогресс обнулён")

func _ach_count_others() -> int:                                              # сколько получено достижений, кроме самого «Коллекционера»
	var n := 0
	for k in (main.cfg.get("ach", {}) as Dictionary): if String(k) != "collector": n += 1
	return n

func _derived_ok(id: String, got: Dictionary) -> bool:                       # достижения, которые зависят от других достижений
	match id:
		"connoisseur": return got.has("academy") and got.has("pilot_test") and got.has("melomaniac") and bool(_stats().get("cutscene", false))
		"collector":
			var n := 0
			for k in got: if String(k) != "collector": n += 1
			return n >= 20
	return false

func _check_derived() -> void:
	var got: Dictionary = main.cfg.get("ach", {})
	for did in ["connoisseur", "collector"]: if not got.has(did) and _derived_ok(did, got): grant(did); got = main.cfg.get("ach", {})

func cutscene_seen() -> void:                                                # катсцена досмотрена до конца (без пропуска)
	if not _ach_on() or bool(_stats().get("cutscene", false)): return
	_stats()["cutscene"] = true; main._save_cfg(); _check_derived()

func ship_wrecked(sid: int) -> void:                                         # корабль полностью уничтожен (без кнопки «взорвать всё»)
	if not _ach_on(): return
	if _sadd("wrecked", sid):
		main._save_cfg()
		if _sarr("wrecked").size() >= main.ship_names.size(): grant("graveyard")

func _toast(txt: String) -> void:
	if toast_lbl == null:
		toast_lbl = _lbl("", 28, ORANGE, root, Vector2(0, 22)); toast_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP); toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		toast_lbl.anchor_left = 0.0; toast_lbl.anchor_right = 1.0; toast_lbl.offset_left = 0.0; toast_lbl.offset_right = 0.0; toast_lbl.offset_top = 22.0
		toast_lbl.add_theme_constant_override("outline_size", 8); toast_lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	toast_lbl.text = txt; toast_lbl.visible = true; toast_lbl.modulate.a = 1.0; toast_t = Time.get_ticks_msec() / 1000.0 + 4.0

func on_track_done(file: String) -> void:                                    # трек доигран до конца
	if not _ach_on(): return
	if _sadd("heard", file):
		main._save_cfg()
		var all := true
		for f in MUSIC_ALL: if not _sarr("heard").has(f): all = false
		if all: grant("melomaniac")

func _check_platform() -> void:
	if main.tamper_flag: return                                              # после наказания за правку файла выдаётся только «Мамкин хацкер»
	var id: String = OS_ACH.get(OS.get_name(), "")
	if id != "": grant(id)

func _visit(p: String) -> void:                                              # экран меню посещён
	if not _ach_on(): return
	if _sadd("screens", p): main._save_cfg()
	_check_tester()

func _screens_total() -> int:
	var n := PAGES_ALL.size()
	for o in main.tune.ORGANS: n += 1
	return n

func _check_tester() -> void:
	var seen := _sarr("screens")
	for p in PAGES_ALL: if not seen.has(p): return
	for o in main.tune.ORGANS: if not seen.has("organ:" + String(o[0])): return
	if int(_stats().get("races", 0)) >= 1: grant("tester")

func check_custom() -> void:                                                 # управление и продвинутые настройки отличаются от стандартных
	if not _ach_on(): return
	var changed := false
	for kb in main.KEYBIND: if int(main.keys[kb[0]]) != int(kb[2]): changed = true
	for pb in main.PADBIND:
		var b: Dictionary = main.pad[pb[0]]; var d: Dictionary = pb[2]
		if b["t"] != d["t"] or int(b["i"]) != int(d["i"]) or int(b["s"]) != int(d["s"]): changed = true
	for k in ["inv_lx", "inv_ly", "inv_rx", "inv_ry", "swap_roll", "inv_kb_pitch"]: if bool(main.cfg.get(k, false)): changed = true
	if absf(float(main.cfg.get("deadzone", 0.12)) - 0.12) > 0.001: changed = true
	if changed: grant("custom")
	var adv := false
	for o in main.tune.ORGANS:
		var k: String = o[0]
		if absf(float(main.tune.v[k + ".start"]) - float(o[3])) > 0.001 or absf(float(main.tune.v[k + ".max"]) - float(o[4])) > 0.001 or absf(float(main.tune.v[k + ".time"]) - float(o[5])) > 0.001 or int(main.tune.v[k + ".fn"]) != int(o[6]) or absf(float(main.tune.v[k + ".k"]) - float(o[7])) > 0.001: adv = true
	if adv: grant("custom_adv")
	var right := true                                                         # тангаж и крен на правом стике (оси 2 и 3)
	for id in ["pitch_up", "pitch_down", "roll_left", "roll_right"]:
		var b2: Dictionary = main.pad[id]
		if b2["t"] != "a" or not (int(b2["i"]) in [2, 3]): right = false
	if right: grant("shor")

var fin_info := {}
func _eval_finish() -> void:                                                # рекорд и новые достижения за этот финиш; в тестовых снимках конфиг не трогаем
	fin_info = {"rec_new": false, "rec_prev": -1.0, "ach": []}
	if main.ui_shot == "results": fin_info = {"rec_new": true, "rec_prev": 74.31, "ach": [{"id": ACH[3]["id"], "name": ACH[3]["title"], "cond": ACH[3]["cond"]}, {"id": ACH[10]["id"], "name": ACH[10]["title"], "cond": ACH[10]["cond"]}]}; return
	if main.ui_shot != "" or not (main.p_fin or main.p_dsq): return
	var stt := _stats()
	stt["races"] = int(stt.get("races", 0)) + 1; stt["km"] = float(stt.get("km", 0.0)) + main.race_dist / 1000.0
	if main.p_dsq:                                                             # дисквалификация: серия подряд
		stt["dsq_streak"] = int(stt.get("dsq_streak", 0)) + 1; main._save_cfg()
		if int(stt["dsq_streak"]) >= 10: grant("klutz")
		_check_tester(); return
	stt["dsq_streak"] = 0
	var lvl: int = main._race_level(); var sid := int(main.cfg.get("ship", 0)); var key := "%d:%d" % [lvl, sid]
	_sadd("ships_done", sid); _sadd("levels_done", lvl); stt["finishes"] = int(stt.get("finishes", 0)) + 1
	var rec: Dictionary = main.cfg.get("rec", {}); var t: float = main.p_fin_t
	if rec.has(key): fin_info["rec_prev"] = float(rec[key])
	if not rec.has(key) or t < float(rec[key]): fin_info["rec_new"] = true; rec[key] = t
	main.cfg["rec"] = rec
	var earned := ["finish"]
	if main.rank <= 3: earned.append("podium")
	if main.rank == 1: earned.append("win")
	if main.p_hits == 0: earned.append("clean")
	if not main.p_rim_ever: earned.append("low")
	if main.p_side: earned.append("side")
	var lid: Dictionary = {0: "tourist", 3: "veteran", 4: "cyborg"}
	if lid.has(lvl): earned.append(lid[lvl])
	if sid == 1: earned.append("freya")
	if main.rank == 1 and sid == 0: earned.append("book")
	if bool(fin_info["rec_new"]) and float(fin_info["rec_prev"]) >= 0.0: earned.append("record")
	var ret_len: float = (load("res://music/retribution.mp3") as AudioStream).get_length()
	if t < ret_len - main.INTRO_T: earned.append("short_music")
	if main.rank == main.bots.size() + 1: earned.append("loser")
	if t < DEV_RECORD: earned.append("beat_dev")
	if sid == 2: earned.append("seagull")
	if _sarr("ships_done").size() >= main.ship_names.size(): earned.append("pilot_test")
	if _sarr("levels_done").size() >= 5: earned.append("academy")
	if main.p_max_y <= 2000.0: earned.append("jeweler")
	if main.p_bank_dist > 0.6 * main.race_len: earned.append("brave")
	if main.p_full_thr_ok and main.p_full_thr_t >= 0.0: earned.append("speed")
	if main.p_cam_ck and main.CAM_MODES[main.cam_mode] == "cockpit": earned.append("eyes")
	if main.p_parts0 >= 0 and main.parts.size() >= main.p_parts0: earned.append("intact")
	if float(stt["km"]) >= 20000.0: earned.append("km1000")
	if int(stt["finishes"]) >= 25: earned.append("vet25")
	var eng_left := false
	for pn in main.parts: if String(pn).begins_with("SM_Engine_"): eng_left = true
	if main.rank == 1 and not eng_left: earned.append("will")
	var got: Dictionary = main.cfg.get("ach", {}); var dt := Time.get_datetime_dict_from_system()
	var when := "%02d.%02d.%d · %s, %s" % [dt["day"], dt["month"], dt["year"], main.LEVEL_NAMES[lvl], main.ship_names[sid]]
	for a in ACH:
		if earned.has(a["id"]) and not got.has(a["id"]): got[a["id"]] = when; fin_info["ach"].append({"id": a["id"], "name": a["title"], "cond": a["cond"]})
	for did in ["connoisseur", "collector"]:                                  # зависимые от других достижений могут открыться сразу вместе с финишем
		if not got.has(did) and _derived_ok(did, got):
			got[did] = when
			for a in ACH: if a["id"] == did: fin_info["ach"].append({"id": did, "name": a["title"], "cond": a["cond"]})
	main.cfg["ach"] = got; main._save_cfg(); _check_tester()

func _show_state(st: String) -> void:
	state = st
	var menu_like := st in ["menu", "pause"]
	menu_panel.visible = false; dim.visible = false; skin.visible = menu_like or st == "results"
	if st == "results":
		skin.mode = "results"; _eval_finish()
		sfx.play("error" if main.p_dsq else ("record" if bool(fin_info.get("rec_new", false)) else ("unlock" if not (fin_info.get("ach", []) as Array).is_empty() else "pop")))
	if st == "pause": title_lbl.text = "ПАУЗА"
	elif st == "menu": title_lbl.text = "КАРНАВАЛЬСКАЯ\nГОНКА"
	hud_root.visible = st in ["hud", "pause"]; marker_root.visible = st != "results"
	if main.music != null and main.music_ok():
		if st == "menu": main.music.set_paused(false); main.music.play_menu()
		elif st == "results": main.music.play_results()
	res_panel.visible = false
	page = "main"; capturing = ""; sel = 0; _refresh_items()

func open_menu() -> void:
	main.cam_mode = 3
	if main._lvl() != 4: main.scheme = main.scheme_choice
	_show_state("menu"); main._sync_time_scale()

func open_pause() -> void:
	if state != "hud": return
	opened_frame = Engine.get_process_frames()
	_show_state("pause"); main._sync_time_scale(); if main.music != null: main.music.set_paused(true)

func close_pause() -> void:
	sfx.play("back")
	main._save_cfg(); main.tune.save_file()
	_show_state("hud"); main._sync_time_scale(); if main.music != null: main.music.set_paused(false)

func blocking() -> bool:
	return state in ["menu", "pause"]

func on_settings_closed() -> void:
	main._sync_time_scale()

func _set_track_mode(use_static: bool) -> void:
	main.cfg["track_mode"] = "STATIC" if use_static else "GENERATED"
	main.cfg["track_id"] = main.track_storage.STATIC_TRACK_ID
	main._save_cfg(); _refresh_items()

func _confirm_static_install() -> void:
	var result: Dictionary = main.start_static_install()
	if not bool(result.get("ok", false)):
		_show_static_error(String(result.get("error", "Не удалось начать распаковку трассы.")))
		return
	static_install_bar.progress = 0.0
	static_install_bar.indeterminate = true
	static_install_status.text = "Подготовка к распаковке…"
	static_install_percent.text = ""
	_show_static_dialog("progress", "Распаковка Static-трассы", "", "", Callable())

func _poll_static_install(dt: float) -> void:
	if main.track_worker_pid <= 0: return
	var result: Dictionary = main.poll_static_install(dt)
	if result.is_empty(): return
	if bool(result.get("running", false)):
		var progress: Variant = JSON.parse_string(main.track_worker_status)
		if progress is Dictionary:
			var total_chunks := int(progress.get("total_chunks", 0))
			static_install_bar.indeterminate = total_chunks <= 0
			static_install_bar.progress = clampf(float(progress.get("progress", 0.0)), 0.0, 1.0)
			static_install_bar.queue_redraw()
			static_install_status.text = _static_progress_text(String(progress.get("message", "")))
			static_install_percent.text = "%d%%" % roundi(static_install_bar.progress * 100.0) if total_chunks > 0 else ""
		return
	if result.get("status", "") == "ready":
		main.cfg["track_id"] = main.track_storage.STATIC_TRACK_ID
		main.static_unavailable = false
		main.static_track_verified = true
		main.static_track_error = ""
		main._save_cfg()
		_show_static_dialog("done", "Static-трасса распакована", "Распаковка и проверка завершены. Начать гонку на Static-трассе?", "Начать гонку", _start_race, "Остаться в меню", Callable())
	else:
		_show_static_error(String(result.get("message", "Распаковка не завершена. Готовая трасса не опубликована.")))

func _static_progress_text(message: String) -> String:
	var translations := {
		"Building procedural geometry source": "Подготовка геометрии трассы…",
		"Selecting route coverage": "Подготовка маршрутов и покрытия…",
		"Preflight complete": "Подготовка завершена…",
		"Writing route and generation metadata": "Запись данных о маршрутах…",
		"Writing artifact checksums": "Проверка целостности файлов…",
		"Validating generated track": "Проверка собранной трассы…",
		"Publishing complete output": "Завершение и публикация трассы…",
		"Track export is ready": "Распаковка и проверка завершены."
	}
	for key in translations:
		if message.contains(key): return String(translations[key])
	var chunk_re := RegEx.new()
	chunk_re.compile("^.+: (\\d+ / \\d+ chunks)$")
	var chunk_match := chunk_re.search(message)
	if chunk_match != null: return "Сборка геометрии: %s" % chunk_match.get_string(1)
	if message.begins_with("Writing "): return "Сборка геометрии трассы…"
	return "Распаковка Static-трассы…" if message.is_empty() else message

func _show_static_error(message: String) -> void:
	_show_static_dialog("error", "Не удалось распаковать Static-трассу", message, "Закрыть", Callable())

func _start_race() -> void:
	var behind_race: bool = Engine.has_meta("menu_over_race")                   # флаг ставит _to_menu: за меню осталась прошлая гонка, сцену пересобираем при старте заезда
	if behind_race: Engine.remove_meta("menu_over_race")
	var want_static := String(main.cfg.get("track_mode", "STATIC")) == "STATIC"
	if want_static:
		if not main.static_track_verified:
			var installed: Dictionary = main.track_storage.installed_track()
			if not bool(installed.get("ok", false)):
				_show_static_dialog("confirm", "Распаковать Static-трассу?", "Перед запуском необходимо распаковать Static-трассу. Это займёт примерно 5–10 минут и около 2 ГБ свободного места.\n\nТрасса будет подготовлена локально: интернет для её получения не используется.", "Распаковать", _confirm_static_install, "Не сейчас", Callable())
				return
			main.static_track_verified = true
		if main.static_unavailable:
			_show_static_error(String(main.static_track_error) if not String(main.static_track_error).is_empty() else "Static-трасса проверена, но runtime-загрузчик не смог её открыть.")
			return
	if want_static != main.static_mode and race_reload_pending: return
	var sts := _stats(); sts["starts"] = int(sts.get("starts", 0)) + 1; main._save_cfg()
	if want_static != main.static_mode:
		race_reload_pending = true
		Engine.set_meta("track_source_lineup", main.lineup_slots.duplicate())
		Engine.set_meta("skip_menu", true)
		main.reload_title = "Загрузка статической трассы" if want_static else "Загрузка Generated-трассы"
		Engine.time_scale = 1.0; main._reload_game(); return
	if int(main.cfg.get("ship", 0)) != main.ship_id: _reload_for_ship(); return
	if behind_race:
		main.reload_title = "Загрузка заезда"; Engine.time_scale = 1.0; Engine.set_meta("skip_menu", true)
		main._reload_game(); return
	state = "hud"; _show_state("hud"); main.cam_mode = clampi(int(main.cfg["cam_view"]), 0, main.CAM_NAMES.size() - 1); main.begin_intro(); main._sync_time_scale()

func _change_track_source(d: int) -> void:
	_set_track_mode(String(main.cfg.get("track_mode", "STATIC")) != "STATIC")

func _reload_for_ship() -> void:                                            # выбран другой корабль: экран загрузки, затем сцена пересобирается и гонка стартует сразу
	main.reload_title = "Загрузка корабля «%s»" % main.ship_names[int(main.cfg["ship"])]
	Engine.time_scale = 1.0; Engine.set_meta("skip_menu", true)
	main._reload_game()

func _restart() -> void:
	main.reload_title = "Перезапуск заезда"; Engine.time_scale = 1.0; Engine.set_meta("skip_menu", true); main._reset()

func _to_menu() -> void:
	# меню открывается поверх живого кадра: сцену не пересобираем, мир замрёт через _sync_time_scale (ui.blocking)
	# флаг нужна _start_race: при старте заезженной гонки сцену придётся один раз пересобрать
	Engine.time_scale = 1.0
	Engine.set_meta("menu_over_race", true)
	if Engine.has_meta("skip_menu"): Engine.remove_meta("skip_menu")
	open_menu()

func _activate() -> void:
	if state == "results":
		if items[sel]["id"] == "again": _restart()
		else: _to_menu()
		return
	var it0: Dictionary = items[sel]
	var kd := String(it0.get("kind", ""))
	if kd == "toggle": sfx.play("toggle")
	elif kd == "slider": sfx.play("tick")
	elif page == "exit" and sel == 0 and state == "menu": sfx.play("delete")
	elif String(it0.get("t", "")) == "Старт": sfx.play("confirm")
	elif it0.get("a") == null: sfx.play("error")
	else: sfx.play("select")
	var a = items[sel].get("a")
	if a != null: (a as Callable).call(); _refresh_items()

func _step(d: int) -> void:
	var s = items[sel].get("s")
	if s != null:
		var kd := String(items[sel].get("kind", ""))
		sfx.play("toggle" if kd == "toggle" else ("tick" if kd == "slider" else "move"))
		(s as Callable).call(d); _refresh_items()

func _change_smoke_quality(d: int) -> void:
	var next_mode := posmod(int(main.cfg.get("smoke_quality", main.SMOKE_QUALITY_SIMPLE)) + d, main.SMOKE_QUALITY_NAMES.size())
	main.set_smoke_quality(next_mode)

func _change_ship(d: int) -> void:                                           # в меню только листаем карточки; сцена с выбранным кораблём пересобирается при старте гонки (_start_race)
	main.cfg["ship"] = posmod(int(main.cfg.get("ship", 0)) + d, main.ship_names.size()); main._save_cfg()

func _change_cam_view(d: int) -> void:
	main.cfg["cam_view"] = posmod(int(main.cfg["cam_view"]) + d, main.CAM_NAMES.size()); main._save_cfg(); _refresh_items()

func _change_level(d: int) -> void:
	var nxt := posmod(int(main.cfg["level"]) + d, 5)
	if state == "pause" and not bool(main.cfg.get("pause_level_warn_seen", false)):
		_show_static_dialog("confirm", "Смена сложности в гонке", "Для результатов, рекордов и достижений будет учтён минимальный уровень сложности, использованный за этот заезд (сейчас зачтён: «%s»).\n\nЕсли вы уже летели на более простом уровне, повышение сложности перед финишем не поможет. Это предупреждение показывается один раз.\n\nПереключить на «%s»?" % [main.LEVEL_NAMES[main._race_level()], main.LEVEL_NAMES[nxt]], "Переключить", func(): _confirm_pause_level(nxt), "Отмена", Callable())
		return
	_apply_level(nxt)

func _confirm_pause_level(nxt: int) -> void:
	main.cfg["pause_level_warn_seen"] = true; main._save_cfg()
	_apply_level(nxt)

func _apply_level(nxt: int) -> void:
	main.cfg["level"] = nxt
	if nxt != 4: main.scheme = main.scheme_choice
	main._save_cfg(); _refresh_items()

func _input(ev: InputEvent) -> void:                                   # перехват клавиши при переназначении
	if state == "hud" and main.racing and main.start_t <= 0.0 and not main.p_fin and _ach_on():                 # полёт на геймпаде / клавиатуре: достаточно нескольких событий
		if (ev is InputEventJoypadButton and ev.pressed) or (ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) > 0.4):
			fl_pad += 1
			if fl_pad >= 3: grant("gamepad")
		elif ev is InputEventKey and ev.pressed and not ev.echo:
			fl_kb += 1
			if fl_kb >= 3: grant("keyboard")
	if page == "pad" and state in ["menu", "pause"]: _padmap_input(ev); return
	if capturing.begins_with("pad:"):
		_pad_capture(ev); return
	if capturing == "" or not (ev is InputEventKey) or not ev.pressed or ev.echo: return
	get_viewport().set_input_as_handled()
	var kc: int = (ev as InputEventKey).physical_keycode
	if kc == KEY_ESCAPE: capturing = ""; _refresh_items(); return
	if kc in [KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6]: return  # служебные клавиши
	for k2 in main.keys:
		if k2 != capturing and main.keys[k2] == kc: main.keys[k2] = main.keys[capturing]        # занята — меняемся
	main.keys[capturing] = kc; capturing = ""
	main.apply_keys(); main._save_cfg(); _refresh_items()

func _pad_capture(ev: InputEvent) -> void:
	var nb := {}
	if ev is InputEventKey and ev.pressed and not ev.echo and (ev as InputEventKey).physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled(); capturing = ""; _refresh_items(); return
	if ev is InputEventJoypadButton and ev.pressed:
		get_viewport().set_input_as_handled()
		if (ev as InputEventJoypadButton).button_index == JOY_BUTTON_START: capturing = ""; _refresh_items(); return
		nb = {"t": "b", "i": (ev as InputEventJoypadButton).button_index, "s": 1}
	elif ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) > 0.7:
		get_viewport().set_input_as_handled()
		var ax := (ev as InputEventJoypadMotion).axis
		nb = {"t": "a", "i": ax, "s": 1 if (ev as InputEventJoypadMotion).axis_value > 0.0 else -1}
		if ax >= 4: nb["s"] = 1
	if nb.is_empty(): return
	var id := capturing.substr(4)
	var kind := ""
	for pb in main.PADBIND: if pb[0] == id: kind = pb[3]
	if kind == "b" and nb["t"] != "b": return                           # для этого действия подходит только кнопка
	var old: Dictionary = main.pad[id]
	for pb in main.PADBIND:
		var o2: String = pb[0]
		if o2 != id and main.pad[o2]["t"] == nb["t"] and main.pad[o2]["i"] == nb["i"] and main.pad[o2]["s"] == nb["s"] and (pb[3] == "m" or old["t"] == "b"):
			main.pad[o2] = old.duplicate()
	main.pad[id] = nb; capturing = ""
	main.apply_pad(); main._save_cfg(); _refresh_items()

# ---------- Экран «Кнопки геймпада»: нажать кнопку на геймпаде (кроме B) — открыть список действий для неё ----------
func _pm_slot(id: String) -> Dictionary:
	for sl in MenuSkin.PAD_SLOTS: if sl["id"] == id: return sl
	return {}

func _pm_eq(b: Dictionary, sl: Dictionary) -> bool:                           # привязка b стоит на элементе sl?
	if String(b["t"]) != String(sl["t"]) or int(b["i"]) != int(sl["i"]): return false
	return String(sl["t"]) == "b" or int(sl["i"]) >= 4 or int(b["s"]) == int(sl["s"])

func _pm_opts(sl: Dictionary) -> Array:
	var out := []
	for pb in main.PADBIND:
		var id: String = pb[0]; var cur := _pm_eq(main.pad[id], sl); var dis := false
		if pb[3] == "b" and String(sl["t"]) != "b": dis = true                  # кнопочное действие нельзя повесить на ось или курок
		if not cur and not dis:
			for pb2 in main.PADBIND:                                          # занявший элемент получит прежнюю привязку этого действия — ему она должна подходить
				if pb2[0] != id and _pm_eq(main.pad[pb2[0]], sl) and pb2[3] == "b" and String(main.pad[id]["t"]) != "b": dis = true
		out.append({"id": id, "name": pb[1], "note": "текущее" if cur else main.pad_name(main.pad[id]), "cur": cur, "dis": dis})
	out.append({"id": "_reset", "name": "Сбросить все кнопки", "note": "по умолчанию", "cur": false, "dis": false})
	return out

func _pm_open(sl: Dictionary) -> void:
	if String(sl.get("lock", "")) != "":
		sfx.play("error"); pm_msg = "Эта кнопка закреплена: %s." % String(sl["lock"]).split(" · ")[0].to_lower(); pm_msg_t = Time.get_ticks_msec() / 1000.0 + 2.5; return
	pm_sel = String(sl["id"]); pm_cur = pm_sel; pm_frame = Engine.get_process_frames(); sfx.play("select")
	var opts := _pm_opts(sl); pm_opt = 0; pm_top = 0
	for i in opts.size(): if opts[i]["cur"]: pm_opt = i
	pm_top = clampi(pm_opt - 4, 0, maxi(opts.size() - 8, 0))

func _pm_assign() -> void:
	var sl := _pm_slot(pm_sel); var opts := _pm_opts(sl); var o: Dictionary = opts[pm_opt]
	if bool(o["dis"]): sfx.play("error"); return
	if o["id"] == "_reset": _reset_pad(); sfx.play("confirm"); pm_sel = ""; return
	if not bool(o["cur"]):
		var old: Dictionary = (main.pad[o["id"]] as Dictionary).duplicate()
		for pb in main.PADBIND:
			if pb[0] != o["id"] and _pm_eq(main.pad[pb[0]], sl): main.pad[pb[0]] = old.duplicate()
		main.pad[o["id"]] = {"t": sl["t"], "i": sl["i"], "s": sl["s"]}
		main.apply_pad(); main._save_cfg(); check_custom()
	sfx.play("confirm"); pm_sel = ""

func _pm_lock_reason() -> String:                                           # при схеме 2 и на уровне «Киборг» кнопки геймпада переназначить нельзя
	if main.scheme == 1: return "Включена схема геймпада 2: кнопки в ней закреплены, переназначение недоступно. Схему можно сменить в разделе «Управление»."
	if main._lvl() == 4: return "На уровне «Киборг» действует схема геймпада 2: переназначение кнопок недоступно. Выберите другой уровень сложности."
	return ""

func _padmap_input(ev: InputEvent) -> void:
	if pm_sel != "": return
	if _pm_lock_reason() != "":
		if (ev is InputEventJoypadButton and ev.pressed and (ev as InputEventJoypadButton).button_index != JOY_BUTTON_B) or (ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) > 0.8 and not pm_lat.has(int((ev as InputEventJoypadMotion).axis))):
			if ev is InputEventJoypadMotion: pm_lat[int((ev as InputEventJoypadMotion).axis)] = true
			sfx.play("error")
		elif ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) < 0.4: pm_lat.erase(int((ev as InputEventJoypadMotion).axis))
		return
	var hit := {}
	if ev is InputEventJoypadButton and ev.pressed:
		var bi := (ev as InputEventJoypadButton).button_index
		if bi == JOY_BUTTON_B: return                                          # B — назад (обработает навигация)
		for sl in MenuSkin.PAD_SLOTS: if sl["t"] == "b" and int(sl["i"]) == bi: hit = sl
	elif ev is InputEventJoypadMotion:
		var m := ev as InputEventJoypadMotion; var ax := int(m.axis); var v := m.axis_value
		if absf(v) < 0.4: pm_lat.erase(ax); return
		if absf(v) < 0.7 or pm_lat.has(ax): return
		for sl in MenuSkin.PAD_SLOTS:
			if sl["t"] == "a" and int(sl["i"]) == ax and (ax >= 4 or (int(sl["s"]) < 0) == (v < 0.0)): hit = sl
		if not hit.is_empty() or ax < 4: pm_lat[ax] = true
	if hit.is_empty(): return
	get_viewport().set_input_as_handled(); pm_frame = Engine.get_process_frames(); pm_cur = String(hit["id"])
	_pm_open(hit)

func _padmap_nav() -> void:                                                  # клавиатура и подтверждение/отмена
	var fr := Engine.get_process_frames()
	if fr == pm_frame or fr == opened_frame: return
	if pm_sel != "":
		var opts := _pm_opts(_pm_slot(pm_sel)); var n := opts.size(); var o0 := pm_opt
		if Input.is_action_just_pressed("ui_down"): pm_opt = (pm_opt + 1) % n
		if Input.is_action_just_pressed("ui_up"): pm_opt = (pm_opt - 1 + n) % n
		if pm_opt != o0: sfx.play("move")
		if pm_opt < pm_top: pm_top = pm_opt
		if pm_opt > pm_top + 7: pm_top = pm_opt - 7
		if pm_opt == 0: pm_top = 0
		if Input.is_action_just_pressed("ui_accept"): _pm_assign()
		elif Input.is_action_just_pressed("ui_cancel"): pm_sel = ""; sfx.play("back")
		return
	if _pm_lock_reason() != "":
		if Input.is_action_just_pressed("ui_cancel"): back_page()
		elif Input.is_action_just_pressed("ui_accept") or Input.is_action_just_pressed("ui_up") or Input.is_action_just_pressed("ui_down"): sfx.play("error")
		return
	var order: Array = []
	for sl in MenuSkin.PAD_SLOTS: order.append(sl["id"])
	var k := order.find(pm_cur); var k0 := k
	if Input.is_action_just_pressed("ui_down"): k = (k + 1) % order.size()
	if Input.is_action_just_pressed("ui_up"): k = (k - 1 + order.size()) % order.size()
	if k != k0: pm_cur = order[k]; sfx.play("move")
	if Input.is_action_just_pressed("ui_accept"): _pm_open(_pm_slot(pm_cur))
	elif Input.is_action_just_pressed("ui_cancel"): back_page()

func _padmap_sync() -> void:
	if skin == null: return
	var acts := {}; var live := {}
	var pads := Input.get_connected_joypads()
	for sl in MenuSkin.PAD_SLOTS:
		var names: Array = []
		for pb in main.PADBIND: if _pm_eq(main.pad[pb[0]], sl): names.append(pb[1])
		acts[sl["id"]] = " · ".join(names)
		for dev in pads:
			if sl["t"] == "b":
				if Input.is_joy_button_pressed(dev, int(sl["i"])): live[sl["id"]] = true
			else:
				var v := Input.get_joy_axis(dev, int(sl["i"]))
				if (int(sl["i"]) >= 4 and v > 0.5) or (int(sl["i"]) < 4 and v * float(sl["s"]) > 0.5): live[sl["id"]] = true
	var lockr := _pm_lock_reason()
	if lockr != "": pm_sel = ""; live = {}
	var pm := {"acts": acts, "sel": pm_sel, "cur": pm_cur, "live": live, "locked": lockr}
	var bt := func(k: String, g: String, l: String) -> Dictionary: return {"k": k, "g": g, "l": l}
	if lockr != "":
		pm["hint"] = "Кнопки геймпада сейчас переназначить нельзя."
		skin.hint_btns = [bt.call("B", "", "Назад")]
	elif pm_sel != "":
		pm["pop"] = {"rows": _pm_opts(_pm_slot(pm_sel)), "sel": pm_opt, "top": pm_top}
		pm["hint"] = "Выберите действие. Если оно уже занято, элементы поменяются местами."
		skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("A", "", "Назначить"), bt.call("B", "", "Отмена")]
	else:
		pm["hint"] = pm_msg if Time.get_ticks_msec() / 1000.0 < pm_msg_t else "Нажмите кнопку или отклоните стик на геймпаде, и откроется список действий для неё."
		skin.hint_btns = [bt.call("pad", "↑↓", "Выбор"), bt.call("A", "", "Открыть"), bt.call("B", "", "Назад")]
	skin.padmap = pm

# ---------- Результаты ----------
func _build_results() -> void:
	res_panel = Control.new(); res_panel.set_anchors_preset(Control.PRESET_CENTER); res_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(res_panel)
	var bg := ColorRect.new(); bg.position = Vector2(-380, -340); bg.size = Vector2(760, 640); bg.color = DARK; res_panel.add_child(bg)
	res_title = _lbl("ФИНИШ", 60, ORANGE, res_panel, Vector2(-350, -336))
	res_sub = _lbl("", 28, CREAM, res_panel, Vector2(-346, -268))
	var rows := VBoxContainer.new(); rows.position = Vector2(-350, -215); rows.add_theme_constant_override("separation", 0); rows.mouse_filter = Control.MOUSE_FILTER_IGNORE; res_panel.add_child(rows)
	for i in 11:
		var hb := HBoxContainer.new(); hb.add_theme_constant_override("separation", 6); hb.mouse_filter = Control.MOUSE_FILTER_IGNORE; rows.add_child(hb)
		var row := [_lbl("", 22, CREAM, hb), _lbl("", 22, CREAM, hb), _lbl("", 22, CREAM, hb)]
		(row[0] as Label).custom_minimum_size = Vector2(44, 0)
		var nm := row[1] as Label; nm.custom_minimum_size = Vector2(390, 0); nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; nm.size_flags_horizontal = Control.SIZE_FILL
		(row[2] as Label).custom_minimum_size = Vector2(240, 0); (row[2] as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		res_rows.append(row)
	for i in 2: res_btns.append(_lbl("", 34, CREAM, res_panel, Vector2(-350 + i * 330, 252)))
	res_panel.visible = false

func _update_results() -> void:
	var ents := []
	ents.append({"n": "Вы", "fin": main.p_fin, "t": main.p_fin_t, "p": (-1.0 if main.p_dsq else main.p_prog), "me": true, "dnf": main.p_dsq})
	for b in main.bots: ents.append({"n": b["name"], "fin": b["fin"], "t": b["fin_t"], "p": b["prog"], "me": false, "dnf": b.get("dnf", false)})
	ents.sort_custom(func(a, b):
		if a["fin"] and b["fin"]: return a["t"] < b["t"]
		if a["fin"] != b["fin"]: return a["fin"]
		return a["p"] > b["p"])
	var place := 1
	for i in res_rows.size():
		var r: Array = res_rows[i]
		if i >= ents.size(): for l in r: (l as Label).text = ""; continue
		var e: Dictionary = ents[i]
		var col := ORANGE if e["me"] else CREAM
		(r[0] as Label).text = "%d" % (i + 1); (r[1] as Label).text = e["n"]
		(r[2] as Label).text = ("%.1f с" % e["t"]) if e["fin"] else (("дисквал." if (e["me"] and main.p_dsq) else "сошёл") if e["dnf"] else "%d%% дистанции" % int(clampf(float(e["p"]) / main.race_len, 0.0, 1.0) * 100.0))
		for l in r: (l as Label).add_theme_color_override("font_color", col)
	res_sub.text = "дисквалификация" if main.p_dsq else "место %d из %d  ·  %.1f с" % [main.rank, main.bots.size() + 1, main.p_fin_t]
	var rws: Array = []
	for i in ents.size():
		var e2: Dictionary = ents[i]
		rws.append({"n": e2["n"], "place": i + 1, "me": e2["me"], "dnf": not e2["fin"], "time": skin._mmss(float(e2["t"])) if e2["fin"] else (("дисквал." if (e2["me"] and main.p_dsq) else "сошёл") if e2["dnf"] else "%d%%" % int(clampf(float(e2["p"]) / main.race_len, 0.0, 1.0) * 100.0))})
	skin.res["dsq"] = main.p_dsq; skin.res["rows"] = rws; skin.res["place"] = (main.bots.size() + 1 if main.p_dsq else main.rank); skin.res["of"] = main.bots.size() + 1
	skin.res["ship"] = main.ship_names[clampi(int(main.cfg.get("ship", 0)), 0, main.ship_names.size() - 1)]; skin.res["level"] = main.LEVEL_NAMES[main._race_level()]
	skin.res["level_note"] = "Данные учтены для минимального уровня, использованного в процессе текущей сессии." if main.p_level_changed else ""
	skin.res["time_txt"] = skin._mmss(main.p_fin_t) if main.p_fin else "—"
	skin.res["rec_new"] = bool(fin_info.get("rec_new", false)); skin.res["rec_prev"] = skin._mmss(float(fin_info["rec_prev"])) if float(fin_info.get("rec_prev", -1.0)) >= 0.0 else ""
	var rk: String = "%d:%d" % [main._race_level(), int(main.cfg.get("ship", 0))]
	skin.res["rec_txt"] = "рекорд трассы " + skin._mmss(float(main.cfg.get("rec", {}).get(rk, main.p_fin_t))) if main.p_fin else ""
	skin.res["ach"] = fin_info.get("ach", [])

# ---------- Маркеры соперников: подписи одного размера независимо от расстояния ----------
func _update_markers() -> void:                                                # подписи соперников рисует hud_widgets.gd (слой marker_root); на кадрах каньона в начале катсцены скрыты
	marker_root.visible = state in ["hud", "pause", "results"] and main.cam != null and not main.intro_sliding()

# ---------- Каждый кадр ----------
func _process(_dt: float) -> void:
	if main == null or not is_instance_valid(main): return
	_poll_static_install(_dt)
	if static_dialog_overlay != null and static_dialog_overlay.visible:
		if static_dialog_mode != "progress" and Input.is_action_just_pressed("ui_cancel"):
			_on_static_dialog_secondary()
		return
	if main.ship == null: return
	if plot != null and plot.visible and skin != null: plot.position = skin.design_offset() + Vector2(860, 224)
	if toast_lbl != null and toast_lbl.visible:                                    # плашка получения достижения гаснет
		var left := toast_t - Time.get_ticks_msec() / 1000.0
		if left <= 0.0: toast_lbl.visible = false
		else: toast_lbl.modulate.a = clampf(left / 0.8, 0.0, 1.0)
	_update_markers()
	# обратный отсчёт
	if state in ["hud", "pause"]: hud_root.visible = not main.in_cutscene()
	lbl_skip.visible = state == "hud" and main.in_cutscene()
	var mt: float = main.intro_map_t()                                      # схема трассы — только на слайде решётки, после кадров каньона
	ov_ctl.visible = state == "hud" and mt >= 0.0 and mt < 2.2
	if ov_ctl.visible: ov_ctl.queue_redraw()
	var cnt: int = int(ceil(main.start_t)) if main.start_t > 0.0 and main.start_t <= 6.0 and state == "hud" else 0
	if cnt > 0:
		if cnt != cnt_last: cnt_pulse = 0.25; cnt_last = cnt                  # на каждой цифре масштаб 1,3 → 1,0 за 0,25 с
		lbl_count.add_theme_font_size_override("font_size", 200); lbl_count.text = str(cnt); lbl_count.visible = true; go_t = 0.9; last_count = cnt
	elif go_t > 0.0 and state == "hud":
		go_t -= _dt if _dt > 0.0 else 0.016
		if cnt_last != -1: cnt_pulse = 0.25; cnt_last = -1
		lbl_count.add_theme_font_size_override("font_size", 120); lbl_count.text = "СТАРТ!"; lbl_count.visible = true
		lbl_count.modulate.a = clampf(go_t / 0.3, 0.0, 1.0)                    # «СТАРТ!» держится 0,8 с и гаснет 0,3 с
	else: lbl_count.visible = false; lbl_count.modulate.a = 1.0; cnt_last = 0
	cnt_pulse = maxf(cnt_pulse - (_dt if _dt > 0.0 else 0.016), 0.0)
	var pk := 1.0 + 0.3 * (1.0 - pow(1.0 - cnt_pulse / 0.25, 2.0)) if cnt_pulse > 0.0 else 1.0
	lbl_count.scale = Vector2(pk, pk)
	# финиш -> результаты
	if state == "hud" and main.p_fin and res_t_show < 0.0: res_t_show = Time.get_ticks_msec() / 1000.0 + 2.5
	if state == "hud" and res_t_show > 0.0 and Time.get_ticks_msec() / 1000.0 >= res_t_show:
		_show_state("results"); _update_results()
	if state == "results": _update_results()
	# навигация
	if page == "pad" and state in ["menu", "pause"] and not main.tech_open: _padmap_nav(); _padmap_sync()
	elif state in ["menu", "pause", "results"] and not main.tech_open and capturing == "":
		var gn := items.size()
		var sel0 := sel
		if page == "ach" and state == "menu":                                   # грамоты сеткой 4×3: ↑↓ по рядам, ◀▶ по одной
			if Input.is_action_just_pressed("ui_down"): sel = sel + 4 if sel + 4 < gn else sel % 4; _refresh_items()
			if Input.is_action_just_pressed("ui_up"): sel = sel - 4 if sel >= 4 else mini((gn - 1) / 4 * 4 + sel % 4, gn - 1); _refresh_items()
			if Input.is_action_just_pressed("ui_left"): sel = posmod(sel - 1, gn); _refresh_items()
			if Input.is_action_just_pressed("ui_right"): sel = posmod(sel + 1, gn); _refresh_items()
		else:
			if Input.is_action_just_pressed("ui_down"): sel = (sel + 1) % gn; _refresh_items()
			if Input.is_action_just_pressed("ui_up"): sel = (sel - 1 + gn) % gn; _refresh_items()
			if state != "results":
				if Input.is_action_just_pressed("ui_left"): _step(-1)
				if Input.is_action_just_pressed("ui_right"): _step(1)
		if sel != sel0: sfx.play("move")
		if Input.is_action_just_pressed("ui_accept"): _activate()
		elif state != "results" and Input.is_action_just_pressed("ui_cancel") and Engine.get_process_frames() != opened_frame:
			if page != "main": back_page()
			elif state == "pause": close_pause()
