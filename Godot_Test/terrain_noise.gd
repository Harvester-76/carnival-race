extends RefCounted
# Детерминированный шум для генерации рельефа: целочисленный хэш + интерполяция.
# Без sin(), rand и состояния; все произведения меньше 2^63 (множители < 2^31, явные маски), дробная арифметика —
# только базовые операции IEEE-754. Поэтому результат побитно одинаков на любой машине при тех же входных данных
# и безопасен из рабочих потоков (WorkerThreadPool). Эталон для проверки: terrain_determinism_test.gd.
#
# Функции с суффиксом m принимают уже перемешанный seed (seed_mix / octave_seeds): для рельефа он считается один раз,
# а не на каждой выборке. Обёртки без суффикса дают те же значения.

const MASK32 := 0xFFFFFFFF
const OCTAVE_STEP := 0x9E3779B1

# 32-битный миксер: xor-сдвиги и нечётные множители
static func _mix32(v: int) -> int:
	v = (v ^ (v >> 16)) & MASK32
	v = (v * 0x7F4A7C15) & MASK32
	v = (v ^ (v >> 15)) & MASK32
	v = (v * 0x636A4E19) & MASK32
	v = (v ^ (v >> 16)) & MASK32
	return v

# канал шума: перемешанный seed
static func seed_mix(seed: int) -> int:
	return _mix32((seed & MASK32) ^ 0x9E3779B9)

# каналы для октав fbm: seed, seed + OCTAVE_STEP, ...
static func octave_seeds(seed: int, octaves: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	for i in octaves:
		out.append(seed_mix((seed + i * OCTAVE_STEP) & MASK32))
	return out

# 0..1 по целочисленной ячейке (ix, iz) и каналу sm (_mix32 в развёрнутом виде — это самая частая операция рельефа)
static func hash2m(ix: int, iz: int, sm: int) -> float:
	var w := iz & MASK32
	w = (w ^ (w >> 16)) & MASK32
	w = (w * 0x7F4A7C15) & MASK32
	w = (w ^ (w >> 15)) & MASK32
	w = (w * 0x636A4E19) & MASK32
	w = (w ^ (w >> 16)) & MASK32
	var v := (((ix & MASK32) * 0x7F4A7C15) & MASK32) ^ w ^ sm
	v = (v ^ (v >> 16)) & MASK32
	v = (v * 0x7F4A7C15) & MASK32
	v = (v ^ (v >> 15)) & MASK32
	v = (v * 0x636A4E19) & MASK32
	v = (v ^ (v >> 16)) & MASK32
	return float(v & 0xFFFFFF) / 16777216.0

static func hash2(ix: int, iz: int, seed: int) -> float:
	return hash2m(ix, iz, seed_mix(seed))

# 0..1 по целому индексу (например, параметры слоёв по номеру яруса)
static func hash1(i: int, seed: int) -> float:
	return float(_mix32((i ^ seed ^ 0x68BC21EB) & MASK32) & 0xFFFFFF) / 16777216.0

# -1..1: билинейный value-noise с квинтическим сглаживанием; cell — размер ячейки в тех же единицах, что x и z
static func value2m(x: float, z: float, cell: float, sm: int) -> float:
	var fx := x / cell
	var fz := z / cell
	var ix := int(floor(fx))
	var iz := int(floor(fz))
	var tx := fx - float(ix)
	var tz := fz - float(iz)
	tx = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
	tz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0)
	var h00 := hash2m(ix, iz, sm)
	var h10 := hash2m(ix + 1, iz, sm)
	var h01 := hash2m(ix, iz + 1, sm)
	var h11 := hash2m(ix + 1, iz + 1, sm)
	var a := h00 + (h10 - h00) * tx
	var b := h01 + (h11 - h01) * tx
	return (a + (b - a) * tz) * 2.0 - 1.0

static func value2(x: float, z: float, cell: float, seed: int) -> float:
	return value2m(x, z, cell, seed_mix(seed))

# -1..1: сумма октав value-noise; каждая следующая октава мельче в lacunarity раз и слабее в gain раз
static func fbm2m(x: float, z: float, cell: float, sms: PackedInt64Array, gain := 0.45, lacunarity := 2.7) -> float:
	var total := 0.0
	var amp := 1.0
	var norm := 0.0
	var c := cell
	for i in sms.size():
		total += amp * value2m(x, z, c, sms[i])
		norm += amp
		amp *= gain
		c /= lacunarity
	return total / norm

static func fbm2(x: float, z: float, cell: float, seed: int, octaves := 2, gain := 0.45, lacunarity := 2.7) -> float:
	return fbm2m(x, z, cell, octave_seeds(seed, octaves), gain, lacunarity)
