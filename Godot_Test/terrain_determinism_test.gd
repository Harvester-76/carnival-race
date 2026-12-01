extends SceneTree
# Проверка детерминированности рельефа: godot --headless --path . --script res://terrain_determinism_test.gd
# 1) шум (terrain_noise.gd) побитно совпадает с эталоном, посчитанным тем же алгоритмом на Python;
# 2) контрольная сумма высот по фиксированной сетке вдоль всей трассы: одинаковые числа на любой машине
#    при тех же seed/длине означают одну и ту же трассу. Сверяйте вывод TERRAIN_DETERMINISM_RESULT между запусками и машинами.

const MAIN := preload("res://main.gd")
const NZ := preload("res://terrain_noise.gd")
const SEED := 11
const LENGTH_KM := 650.0
const S_STEP := 400.0          # шаг вдоль маршрута, м
const OFF_STEP := 250.0        # шаг поперёк, м
const OFF_MAX := 3000.0
# Этилон: python3 noise_reference.py (те же выражения в том же порядке)
const EXPECT := [
	["hash2", [0, 0, 0], "0000008026fcce3f"],
	["hash2", [-123, 456, 789], "0000006045ffe63f"],
	["hash2", [100000, -99999, 17], "00000000251ec03f"],
	["hash2", [564, -1187, 11208267380], "000000807acde03f"],
	["hash2", [1048576, -2097149, 4294967295], "00000080be04e13f"],
	["hash1", [3, 17], "000000802a36c33f"],
	["hash1", [17, 2020], "000000208b52ec3f"],
	["value2", [12345.678, -23456.789, 620.0, 2020], "e8556f6dc326d4bf"],
	["value2", [-0.5, 0.25, 620.0, 0], "35d582bdec81e0bf"],
	["value2", [310.0, 620.0, 620.0, 7], "00000000f43ec73f"],
	["fbm2", [12345.678, -23456.789, 620.0, 2020], "f5706a995537a23f"],
	["fbm2", [-98765.4321, 13579.2468, 620.0, 2020], "d5cd2195702fb63f"],
]

func _initialize() -> void:
	call_deferred("_run")

func _noise_reference_ok() -> bool:
	var bad := 0
	for c in EXPECT:
		var a: Array = c[1]
		var v: float
		match c[0]:
			"hash2": v = NZ.hash2(a[0], a[1], a[2])
			"hash1": v = NZ.hash1(a[0], a[1])
			"value2": v = NZ.value2(a[0], a[1], a[2], a[3])
			"fbm2": v = NZ.fbm2(a[0], a[1], a[2], a[3])
		if PackedFloat64Array([v]).to_byte_array().hex_encode() != String(c[2]): bad += 1
	return bad == 0

func _noise_stats() -> Dictionary:
	var n := 20000
	var sum := 0.0
	var sq := 0.0
	var lo := 1.0
	var hi := 0.0
	var over := 0
	for i in n:
		var v := NZ.hash2((i * 7919) % 1000 - 500, (i * 104729) % 1000 - 500, 2020)
		sum += v
		sq += v * v
		lo = minf(lo, v)
		hi = maxf(hi, v)
		if NZ.fbm2(float(i) * 37.13, float(i) * 11.71, 620.0, 2020) > 0.5: over += 1
	var mean := sum / float(n)
	return {"hash_mean": snappedf(mean, 0.001), "hash_sd": snappedf(sqrt(sq / float(n) - mean * mean), 0.001), "hash_min": snappedf(lo, 0.001), "hash_max": snappedf(hi, 0.001), "fbm_share_over_0.5": snappedf(float(over) / float(n), 0.001)}

# Точки съёмки: главный путь, рукава и тупики; для каждой — поперечное сечение
func _sample_points(track: Node3D) -> Array:
	var pts := []
	var len: float = track.get("trk_len")
	var s := 0.0
	while s < len:
		var at: Array = track.call("_track_at", s)
		pts.append([at[0], at[1], 0])
		s += S_STEP
	for lines in [track.get("branches"), track.get("spurs")]:
		for br in lines:
			var bp: PackedVector2Array = br["pts"]
			var acc := 0.0
			for i in range(bp.size() - 1):
				var seg: Vector2 = bp[i + 1] - bp[i]
				var l := seg.length()
				while acc < l:
					var t := acc / maxf(l, 0.001)
					pts.append([bp[i] + seg * t, seg.normalized(), 1])
					acc += S_STEP * 2.0
				acc -= l
	return pts

func _scan(track: Node3D, pts: Array) -> Dictionary:
	var sum := 0
	var xr := 0
	var lo := 1e18
	var hi := -1e18
	var count := 0
	var heights := PackedFloat64Array()
	for p in pts:
		var base: Vector2 = p[0]
		var tg: Vector2 = p[1]
		var nrm := Vector2(-tg.y, tg.x)
		var off := -OFF_MAX
		while off <= OFF_MAX:
			var q: Vector2 = base + nrm * off
			var h: float = track.call("height", q.x, q.y)
			var mm := roundi(h * 1000.0)
			sum += mm
			xr ^= mm
			lo = minf(lo, h)
			hi = maxf(hi, h)
			count += 1
			heights.append(h)
			off += OFF_STEP
	return {"sum": sum, "xor": xr, "count": count, "min_y": lo, "max_y": hi, "heights": heights}

func _hex(v: int, digits: int) -> String:
	var s := "0000000000000000" + String.num_uint64(v & 0x7FFFFFFFFFFFFFFF, 16)
	return s.substr(s.length() - digits, digits)

func _run() -> void:
	var t0 := Time.get_ticks_usec()
	var ref_ok := _noise_reference_ok()
	var stats := _noise_stats()
	var track := MAIN.new() as Node3D
	track.set("track_seed", SEED)
	track.set("gen_len_km", LENGTH_KM)
	track.call("_build_track")
	var pts := _sample_points(track)
	var t1 := Time.get_ticks_usec()
	track.set("erosion_on", true); track.set("tiers_on", false)      # конфигурация по умолчанию (ярусы выключены)
	var now := _scan(track, pts)
	var t2 := Time.get_ticks_usec()
	track.set("erosion_on", false); track.set("tiers_on", false)     # ровные стены, как до эрозии
	var before := _scan(track, pts)
	track.set("erosion_on", true); track.set("tiers_on", false)
	var drop := 0.0
	var rise := 0.0
	var changed := 0
	for i in now["count"]:
		var d: float = now["heights"][i] - before["heights"][i]
		if absf(d) > 0.5: changed += 1
		drop = minf(drop, d)
		rise = maxf(rise, d)
	# повторная выборка тех же точек после переключений: состояние не должно протекать
	var recheck := PackedFloat64Array()
	for i in range(0, pts.size(), 37):
		var q: Vector2 = pts[i][0]
		recheck.append(float(track.call("height", q.x, q.y)))
	var stable := true
	for i in recheck.size():
		var idx: int = i * 37 * (int(OFF_MAX / OFF_STEP) * 2 + 1) + int(OFF_MAX / OFF_STEP)
		if recheck[i] != now["heights"][idx]: stable = false
	var report := {
		"godot": Engine.get_version_info().string,
		"seed": SEED, "length_km": LENGTH_KM, "erosion_seed": track.get("ero_seed"),
		"noise_reference_bit_exact": ref_ok, "noise": stats,
		"cross_sections": pts.size(), "samples": now["count"],
		"height_sum_mm_hex": _hex(now["sum"], 16), "height_xor_mm_hex": _hex(now["xor"], 16),
		"height_min_m": snappedf(now["min_y"], 0.001), "height_max_m": snappedf(now["max_y"], 0.001),
		"recompute_stable": stable,
		"erosion_vs_plain": {"samples_changed": changed, "max_drop_m": snappedf(drop, 0.01), "max_rise_m": snappedf(rise, 0.01)},
		"plain_sum_mm_hex": _hex(before["sum"], 16),
		"ms": {"build": (t1 - t0) / 1000, "scan": (t2 - t1) / 1000}
	}
	print("TERRAIN_DETERMINISM_RESULT ", JSON.stringify(report))
	var ok: bool = ref_ok and stable and changed > 0 and now["count"] == before["count"]
	print("TERRAIN_DETERMINISM ", "OK" if ok else "FAILED")
	track.free()
	quit(0 if ok else 1)
