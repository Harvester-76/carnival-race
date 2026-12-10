extends SceneTree
# Запекание упрощённых моделей кораблей (LOD): дальние соперники рисуются несколькими слитыми мешами вместо ~300 поверхностей каждый.
#   godot --headless --path . --script res://tools/bake_ship_lod.gd -- [ship=<id>|all] [key=<вариация>] [err=<допуск упрощения, м>] [check=1]
# Новый корабль: положить в res://ships/<имя>/ модель с текстурами и ship.json (как у остальных) → запустить скрипт → рядом с ship.json
# появится lod/<ключ>.scn для каждой вариации корпуса (bot0… — соперники, ship0 — «Третий шанс» на месте соперника).
# Игра подхватывает файлы сама; пока их нет (или вариация другая), соперники рисуются полной моделью. После замены модели скрипт запускается снова.
# Модель менялась, а файлы не пересобраны — проверяется здесь же: сравнивается md5 модели с записанным в lod/lod.json.

const ShipLod := preload("res://ship_lod.gd")

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var only := "all"; var err_m: float = ShipLod.ERR_M; var check_only := false; var only_key := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("ship="): only = a.substr(5)
		if a.begins_with("err="): err_m = float(a.substr(4))
		if a == "check=1": check_only = true
		if a.begins_with("key="): only_key = a.substr(4)             # одна вариация (отладка, быстрая проверка)
	var cat = load("res://ship_catalog.gd")
	var cm: Dictionary = (load("res://main.gd") as GDScript).get_script_constant_map()
	var bv: Dictionary = cm.get("BOT_VARIANTS", {})
	var keys: Array = []                                        # [ключ, спецификация вариации] — те же, что собирает main.gd _spawn_bots
	for i in int(cm.get("N_BOTS", 11)): keys.append(["bot%d" % i, bv.get(i, {})])
	keys.append(["ship0", {}])
	var profiles: Array = [cat.load_base()]
	profiles.append_array(cat.load_ships())
	var models: Array = []
	for p in profiles:
		var model := String(p.get("model", ""))
		if model == "" or not ResourceLoader.exists(model): continue
		if only != "all" and only != String(p.get("id", "")): continue
		if not models.has(model): models.append(model)
	if models.is_empty():
		print("LOD: нет моделей для запекания", "" if only == "all" else " (ship=%s)" % only)
		quit(1)
		return
	var stale := 0
	for model in models:
		var dir := ShipLod.lod_dir(model)
		var mf := "%s/lod.json" % dir
		var md5 := FileAccess.get_md5(model)
		var old := {}
		if FileAccess.file_exists(mf):
			var parsed = JSON.parse_string(FileAccess.get_file_as_string(mf))
			if parsed is Dictionary: old = parsed
		if check_only:
			var ok := String(old.get("model_md5", "")) == md5
			for k in keys:
				var path := "%s/%s.scn" % [dir, k[0]]
				var kok: bool = ok and FileAccess.file_exists(path) and String((old.get("keys", {}) as Dictionary).get(k[0], "")) == JSON.stringify(k[1])
				if not kok: stale += 1
				print("  %s %-6s %s" % [model.get_file(), k[0], "актуально" if kok else "НЕТ / УСТАРЕЛО"])
			continue
		var ps: PackedScene = load(model)
		DirAccess.make_dir_recursive_absolute(dir)
		var t0 := Time.get_ticks_msec()
		print("LOD ", model, "  допуск %.2f м  ->  %s" % [err_m, dir])
		var manifest := {"version": ShipLod.VERSION, "model": model, "model_md5": md5, "err_m": err_m}
		var mkeys := {}
		for k in keys:
			var key: String = k[0]; var spec: Dictionary = k[1]
			if only_key != "" and key != only_key: continue
			var holder := ShipLod.build_parts(ps, key, spec, dir.get_base_dir())
			var res := ShipLod.generate(holder, err_m)
			var root: Node3D = res["root"]
			root.set_meta("spec", JSON.stringify(spec))
			var pk := PackedScene.new()
			var e1 := pk.pack(root)
			var e2 := ResourceSaver.save(pk, "%s/%s.scn" % [dir, key])
			print("  %-6s мешей %2d  треугольники %6d -> %5d (%.0f%%)  %s" % [key, root.get_child_count(), res["src_tris"], res["tris"], 100.0 * float(res["tris"]) / float(maxi(int(res["src_tris"]), 1)), _stat_line(res["stats"])])
			if e1 != OK or e2 != OK: print("  ОШИБКА записи ", key, ": pack=", e1, " save=", e2)
			mkeys[key] = JSON.stringify(spec)
			holder.free(); root.free()
		manifest["keys"] = mkeys
		var f := FileAccess.open(mf, FileAccess.WRITE)
		f.store_string(JSON.stringify(manifest, "  ")); f.close()
		print("  готово: %d мс" % (Time.get_ticks_msec() - t0))
	if check_only:
		print("LOD check: ", "всё актуально" if stale == 0 else "устарело: %d" % stale)
		quit(0 if stale == 0 else 1)
		return
	quit(0)

func _stat_line(stats: Dictionary) -> String:                  # класс: стало/было, …
	var out := ""
	for cls in stats:
		var st: Dictionary = stats[cls]
		out += "%s %d/%d, " % [cls, int(st["tris"]), int(st["src_tris"])]
	return out.substr(0, out.length() - 2)
