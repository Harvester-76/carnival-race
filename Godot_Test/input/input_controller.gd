class_name InputController
extends RefCounted
## Общий интерфейс источника ввода.
##
## GDScript не имеет ключевого слова `interface`, поэтому интерфейс выражен
## базовым классом с набором переопределяемых методов. Менеджер ввода держит
## список контроллеров и складывает их снимки, поэтому свой контроллер — это
## наследник InputController, реализующий available() и poll().
##
## Снимок (Dictionary) в канонических каналах управления:
##   lift        float   — прямое прибавление к команде взлётных
##   gyro        Vector3 — цифровой вклад в тангаж/рыскание/крен (до кривой удержания)
##   sh          Vector3 — вектор маневровых (x вправо, z назад), до нормализации
##   thr_btn     float   — цифровой газ 0/1 (кривая удержания)
##   boost_btn   float   — цифровое усиление 0/1
##   thr_axis    float   — аналоговый газ 0..1 (кривая отклонения)
##   boost_axis  float   — аналоговое усиление 0..1
##   gyro_axis   Vector3 — аналоговый вклад в тангаж/рыскание/крен (уже с кривой)
##   tr_extra    Vector3 — вклад правого стика в отдачу (схема 1)
##   shl_extra   Vector3 — левый стик (схема 2)
##   shr_extra   Vector3 — правый стик (схема 2)
##   lift_extra  float   — RB−LB (схема 2)
##   look        Vector2 — осмотр из кабины
##   has_scheme  bool    — контроллер обработал схему геймпада
func neutral() -> Dictionary:
	return {"lift": 0.0, "gyro": Vector3.ZERO, "sh": Vector3.ZERO, "thr_btn": 0.0, "boost_btn": 0.0,
		"thr_axis": 0.0, "boost_axis": 0.0, "gyro_axis": Vector3.ZERO, "tr_extra": Vector3.ZERO,
		"shl_extra": Vector3.ZERO, "shr_extra": Vector3.ZERO, "lift_extra": 0.0,
		"look": Vector2.ZERO, "has_scheme": false}

func id() -> String: return "base"
func available() -> bool: return false
func load_config(_cf) -> void: pass
func save_config(_cf) -> void: pass
func apply_input_map() -> void: pass
func handle_event(_e: InputEvent) -> void: pass
func poll(_dt: float, _ctx: Dictionary) -> Dictionary: return neutral()
