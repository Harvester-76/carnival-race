extends SceneTree
# Сила скоса кромки верхнего обрыва вдоль основной трассы (шум зависит только от track_seed):
# godot --headless --path . --script res://terrain_rim_profile.gd
# Печатает долю трассы без скоса / со слабым / средним / сильным, отметки сильных и средних участков и таблицу каждые 10 км.
const MAIN := preload("res://main.gd")
func _initialize() -> void:
	var t: Node3D = MAIN.new()
	t.set("track_seed", 11); t.set("gen_len_km", 650.0)
	t.call("_build_track")
	var len: float = t.get("trk_len")
	var step := 500.0
	var s := 0.0
	var vals := PackedFloat32Array()
	while s < len:
		vals.append(t.call("_rim_noise", s))
		s += step
	var tot := vals.size(); var n0 := 0; var nlo := 0; var nmid := 0; var nstr := 0
	for v in vals:
		if v <= 0.001: n0 += 1
		elif v < 0.25: nlo += 1
		elif v < 0.6: nmid += 1
		else: nstr += 1
	print("RIMPROFILE len_km=%.0f samples=%d zero=%.0f%% weak=%.0f%% mid=%.0f%% strong=%.0f%%" % [len / 1000.0, tot, 100.0 * n0 / tot, 100.0 * nlo / tot, 100.0 * nmid / tot, 100.0 * nstr / tot])
	var strong: Array = []; var medium: Array = []
	for i in vals.size():
		if i * step < 30000.0: continue
		if vals[i] >= 0.85: strong.append("%.0fkm(%.2f)" % [i * step / 1000.0, vals[i]])
		elif vals[i] >= 0.45 and vals[i] <= 0.6: medium.append("%.0fkm(%.2f)" % [i * step / 1000.0, vals[i]])
	var pick := func(arr: Array, cnt: int) -> String:
		var out := ""
		for k in cnt:
			var idx := int(float(k) * float(arr.size() - 1) / maxf(1.0, float(cnt - 1)))
			out += String(arr[idx]) + " "
		return out
	print("STRONG n=", strong.size(), " ", pick.call(strong, 14))
	print("MEDIUM n=", medium.size(), " ", pick.call(medium, 14))
	var row := "EVERY10KM "
	for i in range(0, vals.size(), 20): row += "%.2f " % vals[i]
	print(row)
	t.free()
	quit(0)
