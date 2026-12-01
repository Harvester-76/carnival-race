extends SceneTree
# Сверка запечённого меша с генератором без запуска игры: каждая вершина куска коллизии должна
# равняться height(x, z) в той же точке. Запуск: godot --headless --path . --script res://static_bake_check.gd -- file=<ply> [...]
const MAIN := preload("res://main.gd")

func _initialize() -> void:
	call_deferred("_run")

func _check(track: Node3D, path: String) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	var hdr_end := 0
	for i in range(bytes.size() - 11):
		if bytes[i] == 10 and bytes[i + 1] == 101 and bytes[i + 2] == 110 and bytes[i + 3] == 100 and bytes[i + 4] == 95:
			hdr_end = bytes.find(10, i + 1) + 1        # "end_header" is the last header line
			break
	var header := bytes.slice(0, hdr_end).get_string_from_utf8()
	var nv := 0
	for line in header.split("\n"):
		if line.begins_with("element vertex"): nv = int(line.split(" ")[2])
	var max_diff := 0.0
	var sum_diff := 0.0
	var n := 0
	var off := hdr_end
	for v in nv:
		var x := bytes.decode_float(off)
		var z := bytes.decode_float(off + 8)
		var y := bytes.decode_float(off + 4)
		off += 24
		var d := absf(float(track.call("height", x, z)) - y)
		max_diff = maxf(max_diff, d)
		sum_diff += d
		n += 1
	print("BAKE_CHECK %s vertices=%d mean_diff_m=%.5f max_diff_m=%.4f" % [path.get_file().get_basename(), n, sum_diff / float(n), max_diff])

func _run() -> void:
	var files := []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("file="): files.append(a.substr(5))
	var track := MAIN.new() as Node3D
	track.set("track_seed", 11); track.set("gen_len_km", 650.0)
	track.call("_build_track")
	for f in files: _check(track, f)
	track.free()
	quit(0)
