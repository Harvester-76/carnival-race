extends RefCounted
# Упрощённые модели кораблей (LOD) для дальних соперников (main.gd: _lod_attach / _lod_update; запекание — tools/bake_ship_lod.gd).
# Вблизи рисуется полная модель: ~80 узлов и ~290 поверхностей, то есть ~300 draw calls на корабль. Издалека корабль занимает десятки пикселей,
# поэтому вместо неё рисуются несколько слитых мешей (одна поверхность на материал), а геометрия упрощена в разы.
# Упрощает сам движок (meshoptimizer через ImporterMesh.generate_lods): для каждой поверхности строится цепочка уровней «вдвое меньше треугольников»,
# берётся последний уровень с ошибкой не больше допуска. Разрезы UV и жёсткие рёбра остаются закреплёнными (как у штатных авто-LOD импорта),
# поэтому текстуры не съезжают; нормали, тангенты и UV берутся у сохранившихся вершин исходной сетки.
# Все вершины — в осях корабля (узел LOD без сдвига и масштаба), поэтому шейдер обшивки получает offset = 0.
# Сведения для шейдеров, которые в полной модели брались с узла (центр и ось ядра мотора, центр ореола огня), хранятся в вершинах: CUSTOM0, CUSTOM1.

const VERSION := 1
const HULL_ERR_M := 0.15               # допуск упрощения корпуса в режиме «упрощённый корпус» (игрок видит свой корпус вблизи)
const ERR_M := 0.25                 # допуск упрощения: наибольшее смещение геометрии, м
const ERR_REL := 0.004              # ...и не меньше этой доли наибольшего размера детали
const MIN_TRIS := 36                # мельче этого треугольников поверхность не упрощается
const SKIP_PREFIX := ["SM_HexPlate", "SM_Hull_Body_LOD1"]                    # соперники их всё равно не показывают
const INTERIOR_PREFIX := ["SM_Cabin", "SM_Cargo", "SM_Corridor", "SM_Room"]   # интерьер снаружи не виден

static func lod_dir(model: String) -> String:               # папка корабля (у базовой модели это папка над model/) + lod
	var d := model.get_base_dir()
	if d.get_file() == "model": d = d.get_base_dir()
	return d.path_join("lod")

# Класс поверхности: что сливается в один меш. "" = в дальней модели не рисуется
static func surface_class(node: String, mat: String) -> String:
	for p in SKIP_PREFIX:
		if node.begins_with(p): return ""
	for p in INTERIOR_PREFIX:
		if node.begins_with(p): return ""
	if mat == "": return ""
	match mat:
		"Material": return "hull_wb" if node.begins_with("SM_Wing_Bot_") else "hull"   # у нижних крыльев своя краска (wbot)
		"MAT_Engine_Glow": return "glow"
		"MAT_Engine_Core": return "core"
		"MAT_Marker_Glow": return "marker_halo"
		"MAT_Marker_Red": return "marker_core"
		"MAT_Lamp_Lens": return "lens"
		_: return "m_" + mat                                                             # прочие материалы — как есть, одним мешом на материал

# Части корабля с вариацией корпуса — ровно так их собирает игра (main.gd _fill_variant): готовый вариант из variants/<ключ>.scn, иначе деформация исходной модели
static func build_parts(model: PackedScene, key: String, spec: Dictionary, ship_dir: String) -> Node3D:
	var holder := Node3D.new()
	if not spec.is_empty():
		var vp := "%s/variants/%s.scn" % [ship_dir, key]
		if ResourceLoader.exists(vp):
			var inst := (load(vp) as PackedScene).instantiate()
			if str(inst.get_meta("spec", "")) == JSON.stringify(spec):
				for n in inst.get_children():
					inst.remove_child(n); n.owner = null; holder.add_child(n)       # владелец был у исходной модели
				inst.free()
				return holder
			inst.free()
	var root := model.instantiate()
	for n in root.get_children():
		root.remove_child(n); n.owner = null; holder.add_child(n)
	root.free()
	ShipVariant.apply(holder, spec)
	for ch in holder.get_children():
		if ch.is_queued_for_deletion(): holder.remove_child(ch); ch.free()
	return holder

# [центр, ось, радиус] светящегося ядра в осях меша мотора — те же величины, что main.gd _core_instance_params кладёт в параметры узла
static func core_geo(mi: MeshInstance3D) -> Array:
	var gi := -1; var ci := -1
	for si in mi.mesh.get_surface_count():
		var cm := mi.mesh.surface_get_material(si)
		if cm == null: continue
		if cm.resource_name == "MAT_Engine_Glow": gi = si
		elif cm.resource_name == "MAT_Engine_Core": ci = si
	if ci < 0: return []
	var cv: PackedVector3Array = mi.mesh.surface_get_arrays(ci)[Mesh.ARRAY_VERTEX]
	var c := Vector3.ZERO; var ax := Vector3(0, 0, 1)
	if gi >= 0:                                       # ось и центр — по плоскому симметричному диску свечения: его нормаль точно вдоль оси
		var ga: Array = mi.mesh.surface_get_arrays(gi)
		var gv: PackedVector3Array = ga[Mesh.ARRAY_VERTEX]; var gn: PackedVector3Array = ga[Mesh.ARRAY_NORMAL]
		var nav := Vector3.ZERO
		for k in gv.size(): c += gv[k]; nav += gn[k]
		c /= float(maxi(gv.size(), 1))
		if nav.length() > 0.01:
			ax = nav.normalized()
			if ax.dot(c - mi.mesh.get_aabb().get_center()) < 0.0: ax = -ax   # наружу: от середины мотора к диску
	else:
		for v in cv: c += v
		c /= float(maxi(cv.size(), 1))
	var rad := 0.0
	for v in cv: rad = maxf(rad, (v - c - ax * (v - c).dot(ax)).length())
	return [c, ax, rad]

# центр линзы прожектора в осях меша и направление луча — как main.gd _lens_info
static func lens_info(mi: MeshInstance3D) -> Dictionary:
	for si in mi.mesh.get_surface_count():
		var cm := mi.mesh.surface_get_material(si)
		if cm != null and cm.resource_name == "MAT_Lamp_Lens":
			var vs: PackedVector3Array = mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			var c := Vector3.ZERO
			for v in vs: c += v
			return {"c": c / float(maxi(vs.size(), 1)), "dir": Vector3.DOWN if String(mi.name).begins_with("SM_Spotlight_Belly") else Vector3.FORWARD}
	return {}

# holder: узлы корабля с окончательными мешами и положениями. Возвращает {"root": узел «LOD» с детьми-мешами (все скрыты), "stats": {...}}
static func generate(holder: Node3D, err_m: float = ERR_M) -> Dictionary:
	var items := {}                                   # класс -> [{mi, surf, part, arr}] или [{halo: центр сферы}] для ореолов линз
	for n in holder.get_children():
		if not (n is MeshInstance3D) or n.is_queued_for_deletion(): continue
		var mi := n as MeshInstance3D
		if mi.mesh == null: continue
		var nm := String(mi.name)
		for s in mi.mesh.get_surface_count():
			if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES: continue   # линии/точки в дальнюю модель не попадают
			var m := mi.mesh.surface_get_material(s)
			var cls := surface_class(nm, m.resource_name if m != null else "")
			if cls == "": continue
			if not items.has(cls): items[cls] = []
			(items[cls] as Array).append({"mi": mi, "surf": s, "part": nm, "arr": mi.mesh.surface_get_arrays(s)})
	if items.has("lens"):                             # ореол линзы — отдельная сфера у каждого прожектора (в полной модели такой же узел создаёт main.gd _make_lens_halo)
		items["lens_halo"] = []
		for it in (items["lens"] as Array):
			var mi: MeshInstance3D = it["mi"]
			var li := lens_info(mi)
			if li.is_empty(): continue
			(items["lens_halo"] as Array).append({"mi": mi, "surf": it["surf"], "part": it["part"], "halo": mi.transform * ((li["c"] as Vector3) + (li["dir"] as Vector3) * 0.35)})
	var root := Node3D.new(); root.name = "LOD"
	var stats := {}
	var keys := items.keys(); keys.sort()
	var full_tris := 0
	for cls in keys:
		var list: Array = items[cls]
		var res := _merge(list, cls, err_m)
		var node: MeshInstance3D = res["node"]
		node.name = "L1_" + _safe(String(cls))
		node.set_meta("cls", cls); node.set_meta("src", _representative(list, String(cls))); node.set_meta("parts", res["parts"]); node.set_meta("flags", res["flags"])
		root.add_child(node); node.owner = root
		stats[cls] = {"tris": res["tris"], "src_tris": res["src_tris"], "parts": list.size()}
		full_tris += int(res["src_tris"])
	var aabb := AABB(); var first := true
	for ch in root.get_children():
		var a: AABB = (ch as MeshInstance3D).mesh.get_aabb()
		aabb = a if first else aabb.merge(a); first = false
	root.set_meta("version", VERSION)
	root.set_meta("size", maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z)))
	return {"root": root, "stats": stats, "tris": _lod_tris(root), "src_tris": full_tris}

static func _lod_tris(root: Node3D) -> int:
	var t := 0
	for ch in root.get_children(): t += int(((ch as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3)
	return t

static func _representative(list: Array, cls: String) -> Array:     # [узел, поверхность], чей материал игра берёт для слитого меша
	for it in list:
		var part := String(it["part"])
		if (cls == "hull" and part == "SM_Hull_Body") or (cls == "hull_wb" and part.begins_with("SM_Wing_Bot_")): return [part, int(it["surf"])]
	return [String(list[0]["part"]), int(list[0]["surf"])]

static func _safe(s: String) -> String:
	for c in [".", ":", "@", "/", "\"", "%", " "]: s = s.replace(c, "_")
	return s

static var _sphere: Array = []      # сфера ореола линзы: радиус 0.9, 12×6 — как в main.gd _make_lens_halo

static func _decimate(arr: Array, budget: float) -> PackedInt32Array:
	var src: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if src == null or src.size() == 0:
		src = PackedInt32Array(); src.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
		for i in src.size(): src[i] = i
	if src.size() % 3 != 0: src = src.slice(0, src.size() - src.size() % 3)
	if src.size() <= MIN_TRIS * 3: return src
	var im := ImporterMesh.new()
	var a2: Array = []; a2.resize(Mesh.ARRAY_MAX)
	a2[Mesh.ARRAY_VERTEX] = arr[Mesh.ARRAY_VERTEX]; a2[Mesh.ARRAY_INDEX] = src
	if arr[Mesh.ARRAY_NORMAL] != null: a2[Mesh.ARRAY_NORMAL] = arr[Mesh.ARRAY_NORMAL]
	if arr[Mesh.ARRAY_TEX_UV] != null: a2[Mesh.ARRAY_TEX_UV] = arr[Mesh.ARRAY_TEX_UV]
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, a2)
	im.generate_lods(60.0, 25.0, [])
	var n := im.get_surface_lod_count(0)
	if n <= 0: return src
	var best: PackedInt32Array = im.get_surface_lod_indices(0, 0)       # первый уровень (вдвое меньше) берём всегда: ошибка на нём — доли метра
	for l in n:
		if im.get_surface_lod_size(0, l) <= budget: best = im.get_surface_lod_indices(0, l)
	return best

static func _extent(v: PackedVector3Array) -> float:
	if v.is_empty(): return 0.0
	var lo := v[0]; var hi := v[0]
	for q in v:
		lo = lo.min(q); hi = hi.max(q)
	return maxf(hi.x - lo.x, maxf(hi.y - lo.y, hi.z - lo.z))

# Сливает поверхности одного класса в один меш в осях корабля. Возвращает {node, parts, flags, tris, src_tris}; parts: имя детали -> [[первый индекс, сколько], ...]
static func _merge(list: Array, cls: String, err_m: float) -> Dictionary:
	var V := PackedVector3Array(); var N := PackedVector3Array(); var T := PackedFloat32Array(); var U := PackedVector2Array(); var U2 := PackedVector2Array(); var C := PackedColorArray()
	var C0 := PackedFloat32Array(); var C1 := PackedFloat32Array(); var I := PackedInt32Array()
	var parts := {}
	var halo := cls == "marker_halo" or cls == "lens_halo"
	var core := cls == "core"
	var has := [false, false, false, false, false]                  # нормали, тангенты, UV, UV2, цвет — есть ли хоть у одной поверхности класса
	for it in list:
		if it.has("halo"): continue
		var a: Array = it["arr"]
		for k in 5:
			if a[[Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR][k]] != null: has[k] = true
	var src_tris := 0
	for it in list:
		var mi: MeshInstance3D = it["mi"]
		var xf: Transform3D = mi.transform
		var nb: Basis = xf.basis.inverse().transposed()             # нормали при неоднородном масштабе детали
		var part: String = it["part"]
		var first := V.size()
		if it.has("halo"):
			if _sphere.is_empty():
				var sm := SphereMesh.new(); sm.radius = 0.9; sm.height = 1.8; sm.radial_segments = 12; sm.rings = 6
				_sphere = sm.get_mesh_arrays()
			var c: Vector3 = it["halo"]
			var sv: PackedVector3Array = _sphere[Mesh.ARRAY_VERTEX]; var si: PackedInt32Array = _sphere[Mesh.ARRAY_INDEX]
			for q in sv:
				V.append(c + q); N.append(q.normalized()); _v4(C0, c.x, c.y, c.z, 0.0)
			for o in si: I.append(first + o)
			src_tris += si.size() / 3
			_add_part(parts, part, first, V.size() - first)
			continue
		var arr: Array = it["arr"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var tan: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2] if arr[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		var col: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var sc := xf.basis.get_scale()
		var idx := _decimate(arr, maxf(err_m, ERR_REL * _extent(v) * maxf(absf(sc.x), maxf(absf(sc.y), absf(sc.z)))))
		var si0 = arr[Mesh.ARRAY_INDEX]
		src_tris += ((si0 as PackedInt32Array).size() if si0 != null else v.size()) / 3
		var map := PackedInt32Array(); map.resize(v.size()); map.fill(-1)
		var mc := Vector3.ZERO                                      # центр ореола в осях корабля
		if halo:
			for q in v: mc += q
			mc = xf * (mc / float(maxi(v.size(), 1)))
		var geo: Array = core_geo(mi) if core else []
		var k := 0
		while k < idx.size():
			var fn := Vector3.UP
			if has[0] and nrm.is_empty(): fn = (v[idx[k + 1]] - v[idx[k]]).cross(v[idx[k + 2]] - v[idx[k]]).normalized()
			for e in 3:
				var o := idx[k + e]
				if map[o] >= 0:
					I.append(map[o]); continue
				map[o] = V.size()
				I.append(map[o]); V.append(xf * v[o])
				if has[0]: N.append((nb * (nrm[o] if not nrm.is_empty() else fn)).normalized())
				if has[1]:
					var t4 := (xf.basis * (Vector3(1, 0, 0) if tan.is_empty() else Vector3(tan[o * 4], tan[o * 4 + 1], tan[o * 4 + 2]))).normalized()
					T.append(t4.x); T.append(t4.y); T.append(t4.z); T.append((tan[o * 4 + 3] if not tan.is_empty() else 1.0) * (1.0 if xf.basis.determinant() >= 0.0 else -1.0))
				if has[2]: U.append(uv[o] if not uv.is_empty() else Vector2.ZERO)
				if has[3]: U2.append(uv2[o] if not uv2.is_empty() else Vector2.ZERO)
				if has[4]: C.append(col[o] if not col.is_empty() else Color.WHITE)
				if halo: _v4(C0, mc.x, mc.y, mc.z, 0.0)
				if not geo.is_empty():                              # ядро мотора: относительное положение вершины, ось и радиус — в вершинах
					var d: Vector3 = v[o] - (geo[0] as Vector3); var ax: Vector3 = geo[1]
					_v4(C0, d.x, d.y, d.z, 0.0); _v4(C1, ax.x, ax.y, ax.z, float(geo[2]))
			k += 3
		_add_part(parts, part, first, V.size() - first)
	var out: Array = []; out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = V; out[Mesh.ARRAY_INDEX] = I
	if has[0]: out[Mesh.ARRAY_NORMAL] = N
	if has[1]: out[Mesh.ARRAY_TANGENT] = T
	if has[2]: out[Mesh.ARRAY_TEX_UV] = U
	if has[3]: out[Mesh.ARRAY_TEX_UV2] = U2
	if has[4]: out[Mesh.ARRAY_COLOR] = C
	var flags := 0
	if not C0.is_empty(): out[Mesh.ARRAY_CUSTOM0] = C0; flags |= Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	if not C1.is_empty(): out[Mesh.ARRAY_CUSTOM1] = C1; flags |= Mesh.ARRAY_FORMAT_CUSTOM1 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out, [], {}, flags)
	am.surface_set_name(0, cls)
	var node := MeshInstance3D.new()
	node.mesh = am
	node.visible = false
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return {"node": node, "parts": parts, "flags": flags, "tris": I.size() / 3, "src_tris": src_tris}

static func _v4(a: PackedFloat32Array, x: float, y: float, z: float, w: float) -> void:   # четыре значения подряд: append принимает только одно
	a.append(x); a.append(y); a.append(z); a.append(w)

static func _add_part(parts: Dictionary, part: String, first: int, count: int) -> void:
	if count <= 0: return
	if not parts.has(part): parts[part] = []
	(parts[part] as Array).append([first, count])

# Запечённая модель для ключа (или null: не запечено, устарела или вариация другая — тогда рисуется полная модель)
static func load_scene(key: String, model: String, spec: Dictionary) -> PackedScene:
	var mk := "lodp_" + key + "_" + model.md5_text()
	if Engine.has_meta(mk): return Engine.get_meta(mk)
	var path := "%s/%s.scn" % [lod_dir(model), key]
	var pk: PackedScene = load(path) if ResourceLoader.exists(path) else null
	if pk != null:
		var inst := pk.instantiate()
		var ok := str(inst.get_meta("version", 0)) == str(VERSION) and str(inst.get_meta("spec", "")) == JSON.stringify(spec)
		inst.free()
		if not ok: pk = null
	Engine.set_meta(mk, pk)                           # держим в памяти: при перезагрузке сцены не читать заново
	return pk

# Деталь отлетела: из дальней модели именно этого бота она тоже пропадает (вершины детали схлопываются в начало координат — треугольники вырождаются)
static func hide_part(lod: Dictionary, part: String) -> void:
	for n in (lod["nodes"] as Array):
		var mi := n as MeshInstance3D
		if not mi.has_meta("parts"): continue
		var parts: Dictionary = mi.get_meta("parts")
		if not parts.has(part): continue
		var am := mi.mesh as ArrayMesh
		var arr: Array = am.surface_get_arrays(0)
		var V: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for rng in (parts[part] as Array):
			for i in range(int(rng[0]), int(rng[0]) + int(rng[1])): V[i] = Vector3.ZERO
		arr[Mesh.ARRAY_VERTEX] = V
		var nm := ArrayMesh.new()
		nm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, int(mi.get_meta("flags", 0)))
		nm.surface_set_name(0, am.surface_get_name(0))
		mi.mesh = nm
		parts.erase(part)
		mi.set_meta("parts", parts)

# RAW-упрощение всех поверхностей меша: UV-швы и рёбра закреплены (текстуры не съезжают), материалы, имена и порядок поверхностей сохраняются.
# Вершины остаются исходными, меняется только индексный буфер. Кеш в Engine: одна модель — одно упрощение на допуск.
static func decimate_mesh(mesh: Mesh, err_m: float) -> ArrayMesh:
	var key := "loddm_" + str(mesh.get_instance_id()).md5_text() + "_" + String.num(err_m * 1000, 0)    # md5: ключ Engine.set_meta обязан быть идентификатором (без точек и минусов)
	if Engine.has_meta(key): return Engine.get_meta(key)
	var am := ArrayMesh.new()
	for s in mesh.get_surface_count():
		if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES: continue
		var arr := mesh.surface_get_arrays(s)
		var out: Array = []; out.resize(Mesh.ARRAY_MAX)
		for k in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
			out[k] = arr[k]
		out[Mesh.ARRAY_INDEX] = _decimate(arr, err_m)
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		am.surface_set_material(am.get_surface_count() - 1, mesh.surface_get_material(s))
		am.surface_set_name(am.get_surface_count() - 1, mesh.surface_get_name(s))
	Engine.set_meta(key, am)
	return am
