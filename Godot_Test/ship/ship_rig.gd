class_name ShipRig
extends RefCounted
## Сборка и визуал корабля: корпус, моторы, материалы, интерьер. Пишет/читает поля m.*

const C := preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _fill_variant(target: Node3D, key: String, spec: Dictionary) -> Dictionary:
	if not spec.is_empty():                                                    # готовый корпус из tools/bake_variants.gd (разрезание сетки в игре занимает секунды)
		var bp = "res://ships/base/variants/%s.scn" % key
		if ResourceLoader.exists(bp):
			var pk: PackedScene = Engine.get_meta("vp_" + key) if Engine.has_meta("vp_" + key) else (load(bp) as PackedScene)
			Engine.set_meta("vp_" + key, pk)                                    # держим в памяти: при перезагрузке сцены не читать десятки мегабайт заново
			var inst = pk.instantiate()
			if str(inst.get_meta("spec", "")) == JSON.stringify(spec):
				for n in inst.get_children():
					inst.remove_child(n); n.owner = null; target.add_child(n)
				inst.free()
				var bres = {}
				var lod = target.get_node_or_null("SM_Hull_Body_LOD1") as MeshInstance3D
				var hb = target.get_node_or_null("SM_Hull_Body") as MeshInstance3D
				if lod != null: bres["shape"] = lod.mesh.create_convex_shape(true, true)
				if hb != null: bres["com"] = hb.position + hb.mesh.get_aabb().get_center()
				return bres
			inst.free()
	var mk = "vc_" + key
	if not spec.is_empty() and Engine.has_meta(mk):
		var c: Dictionary = Engine.get_meta(mk)
		for ch in (c["holder"] as Node3D).get_children(): target.add_child(ch.duplicate())
		return c["res"]
	var root = m.ship_scene.instantiate()
	for n in root.get_children():
		root.remove_child(n); n.owner = null; target.add_child(n)
	root.free()
	var res = {}
	if not spec.is_empty():
		res = ShipVariant.apply(target, spec)
		var holder = Node3D.new()
		for ch in target.get_children():
			if not ch.is_queued_for_deletion(): holder.add_child(ch.duplicate())
		Engine.set_meta(mk, {"holder": holder, "res": res})
	return res

func _mesh_children(n: Node) -> Array:
	var r = []
	for c in n.get_children():
		if c is MeshInstance3D: r.append(c)
	return r

func _build_ship() -> void:
	var ps: PackedScene = load(String(m.active_ship_profile.get("model", "res://ships/base/model/ship.glb")))
	m.ship_scene = ps
	m.ship = RigidBody3D.new(); m.ship.name = "Ship"; m.ship.mass = m.ship_mass_kg; m.ship.gravity_scale = 1.0
	m.ship.collision_layer = 8; m.ship.collision_mask = 1 | 2 | 8
	m.ship.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE; m.ship.linear_damp = 0.01
	m.ship.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE; m.ship.angular_damp = 0.0
	m.add_child(m.ship)
	var hull_shape: ConvexPolygonShape3D = null
	_fill_variant(m.ship, "ship_" + String(m.active_ship_profile.get("id", str(m.ship_id))), Dictionary(m.active_ship_profile.get("variant", {})))
	m.ship_sc = float(m.active_ship_profile.get("scale", 1.0))                                      # «Фрея» меньше: все части уменьшаются вместе с их положениями
	if m.ship_sc != 1.0:
		for n in m.ship.get_children():
			if n is Node3D: (n as Node3D).position *= m.ship_sc; (n as Node3D).scale = Vector3.ONE * m.ship_sc
	m.hull_pos0 = (m.ship.get_node("SM_Hull_Body") as Node3D).position / m.ship_sc
	var texture_profile: Dictionary = m.active_ship_profile.get("textures", {})
	var hull_tex = {
		"alb": m._race_tex(String(texture_profile.get("albedo", "res://ships/base/textures/hull_albedo_4096.png"))),
		"rgh": m._race_tex(String(texture_profile.get("roughness", "res://ships/base/textures/hull_roughness_4096.png"))),
		"mtl": m._race_tex(String(texture_profile.get("metallic", "res://ships/base/textures/hull_metallic_4096.png"))),
		"dec": m._race_tex(String(texture_profile.get("decal", "res://ships/base/textures/decal_third_chance.png"))),
		"two_sided": bool(texture_profile.get("two_sided", false))
	}
	if texture_profile.has("bite"):
		var bite: Dictionary = texture_profile["bite"]
		var coords: Array = bite.get("c", [0.0, 0.0, 0.0])
		hull_tex["bite"] = {"part": String(bite.get("part", "")), "c": Vector3(float(coords[0]), float(coords[1]), float(coords[2])), "r": float(bite.get("r", 0.0))}
	m.lamp_mats.clear(); m.lens_halos.clear(); m.spot_lights.clear()
	for n in m.ship.get_children():
		if n is not MeshInstance3D or n.is_queued_for_deletion(): continue       # вырезанные при подрезке корпуса окна ещё числятся детьми до конца кадра: в части разрушения их брать нельзя
		var mi = n as MeshInstance3D
		var nm: String = n.name
		if nm.begins_with("SM_HexPlate"): n.visible = false
		_fix_materials(mi, hull_tex, m.ship_sc, true)
		for k in mi.mesh.get_surface_count():
			var hm = mi.get_surface_override_material(k) as ShaderMaterial
			if hm != null and hm.shader != null and hm.shader.code.contains("dents"): m.hull_mats.append(hm)
		if nm == "SM_Hull_Body_LOD1":
			hull_shape = m._scaled_shape(mi.mesh.create_convex_shape(true, true), m.ship_sc); n.visible = false
		var det = false
		for p in C.DETACH_PREFIX:
			if nm.begins_with(p): det = true
		if not det: continue
		m.parts[nm] = n
		var shp: Shape3D = null
		for ch in _mesh_children(n):
			shp = m._scaled_shape((ch as MeshInstance3D).mesh.create_convex_shape(true, true), m.ship_sc); ch.queue_free()
		if shp == null and not nm.begins_with("SM_Glass"):
			shp = m._scaled_shape(mi.mesh.create_convex_shape(true, true), m.ship_sc)
		if shp != null:
			var cs = CollisionShape3D.new(); cs.shape = shp; cs.transform = Transform3D(n.transform.basis.orthonormalized(), n.position); cs.name = "COL_" + nm
			m.ship.add_child(cs); m.shapes[nm] = cs
		if nm.begins_with("SM_Glass"): mi.material_override = _glass_mat()
		if nm.begins_with("SM_Spotlight_"):
			var lh = _make_lens_halo(m.ship, mi, true)
			if lh != null: m.lens_halos[nm] = lh
			if nm.begins_with("SM_Spotlight_Top"):
				var sl = m._make_spot(mi)
				if sl != null: m.spot_lights[nm] = sl
		if nm.begins_with("SM_Engine_"): _setup_engine(mi)
	m.part_hp.clear()
	var start_dmg: Dictionary = m.active_ship_profile.get("starting_damage", {})
	for snm in start_dmg:                                                        # стартовый износ детали (например, у «Фреи» дымит правый верхний маневровый)
		if m.parts.has(snm):
			var hmx: float = m._part_hp_max(snm)
			if hmx > 0.0: m.part_hp[snm] = hmx * clampf(float(start_dmg[snm]), 0.0, 1.0)
	m.health_w0 = 0.0
	for pn in m.parts: m.health_w0 += m.part_weight(String(pn))
	_apply_lights()
	var hc = CollisionShape3D.new(); hc.shape = hull_shape; m.ship.add_child(hc)
	var aabb = AABB()
	if m.ship.has_node("SM_Hull_Body"): aabb = (m.ship.get_node("SM_Hull_Body") as MeshInstance3D).get_aabb()
	m.ship.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM; m.ship.center_of_mass = (m.ship.get_node("SM_Hull_Body") as Node3D).position + aabb.get_center() * m.ship_sc
	m.ship.can_sleep = false; m.ship.continuous_cd = true
	var ship_pm = PhysicsMaterial.new(); ship_pm.bounce = 0.35; ship_pm.friction = 0.7
	m.ship.physics_material_override = ship_pm                                  # отскок от стен и рельефа: корабли не «прилипают»
	m.ship.contact_monitor = true; m.ship.max_contacts_reported = 4      # удар = настоящее касание; торможение двигателями ударом не считается
	if not bool(m.cfg.get("gfx_hull_detail", true)) and m.ship.has_node("SM_Hull_Body"):
		_set_hull_mesh(m.ship.get_node("SM_Hull_Body") as MeshInstance3D, false)                 # «Графика»: упрощённый корпус (com уже посчитан)
	m.interior_vis = bool(m.cfg.get("gfx_interior", true)); _apply_interior()

func _fix_materials(mi: MeshInstance3D, tex: Dictionary, sc: float = 1.0, is_player = false) -> void:
	for i in mi.mesh.get_surface_count():
		var mat = mi.mesh.surface_get_material(i)
		if mat == null: continue
		if mat.resource_name == "MAT_Lamp_Lens":                  # линза прожектора
			var lm = ShaderMaterial.new(); lm.shader = m.lens_shader; mi.set_surface_override_material(i, lm)
			if is_player: m.lamp_mats.append([lm, "lit"])
			continue
		if mat.resource_name == "MAT_Marker_Red":                 # сама лампа габаритного огня: светится, а не крашена
			var rm = ShaderMaterial.new(); rm.shader = m.marker_core_shader; mi.set_surface_override_material(i, rm)
			if is_player: m.lamp_mats.append([rm, "lit"])
			continue
		if mat.resource_name == "MAT_Marker_Glow":                # габаритный огонь: ореол зависит от расстояния до камеры
			var gm = ShaderMaterial.new(); gm.shader = m.marker_shader; mi.set_surface_override_material(i, gm); m._marker_instance_params(mi, i, is_player)
			if is_player: m.lamp_mats.append([gm, "on"])
			continue
		if mat.resource_name == "MAT_Engines" and String(mi.name) == "SM_Hull_Body":   # внутренняя часть у двигателей: ровная и темнее
			var em = StandardMaterial3D.new()
			em.albedo_color = Color(0.055, 0.05, 0.045); em.metallic = 0.55; em.roughness = 0.72; em.cull_mode = BaseMaterial3D.CULL_DISABLED
			mi.set_surface_override_material(i, em)
			continue
		if mat.resource_name == "Material":                       # обшивка: свои текстуры + шестигранники по формуле
			var sm = ShaderMaterial.new(); sm.shader = m.hull_shader
			var bt: Dictionary = tex.get("bite", {})
			if not bt.is_empty() and String(mi.name) == String(bt["part"]):
				sm.shader = m.hull_bite_shader; sm.set_shader_parameter("bite_on", 1.0); sm.set_shader_parameter("bite_c", bt["c"]); sm.set_shader_parameter("bite_r", float(bt["r"]))
			sm.set_shader_parameter("two_sided", 1.0 if tex.get("two_sided", false) else 0.0); sm.set_shader_parameter("alb", tex["alb"]); sm.set_shader_parameter("rgh", tex["rgh"]); sm.set_shader_parameter("mtl", tex["mtl"])
			sm.set_shader_parameter("offset", mi.position / sc); sm.set_shader_parameter("decal", tex["dec"]); sm.set_shader_parameter("dec_o", m.hull_pos0)
			sm.set_shader_parameter("dent_deform", 1.0 if String(mi.name) == "SM_Hull_Body" else 0.0)       # вершины продавливаем только на толстой обшивке корпуса: тонкие крылья и их цилиндры иначе выворачивает
			if String(mi.name).begins_with("SM_Wing_Bot_") and (tex["alb"] as Texture2D).resource_path.contains("hull_albedo"): sm.set_shader_parameter("wbot", 1.0)       # у «Третьего шанса» и ботов без ливреи: новые полоски на нижних крыльях
			mi.set_surface_override_material(i, sm)

func _make_lens_halo(parent: Node3D, mi: MeshInstance3D, player: bool) -> MeshInstance3D:   # мягкий ореол линзы, виден издалека и вблизи
	var li = m._lens_info(mi)
	if li.is_empty(): return null
	var hm = MeshInstance3D.new(); var sp = SphereMesh.new(); sp.radius = 0.9; sp.height = 1.8; sp.radial_segments = 12; sp.rings = 6
	hm.mesh = sp; hm.material_override = m.lens_halo_mat; hm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hm.position = mi.transform * ((li["c"] as Vector3) + (li["dir"] as Vector3) * 0.35)
	parent.add_child(hm)
	hm.set_instance_shader_parameter("mctr", Vector3.ZERO); hm.set_instance_shader_parameter("big", 0.35 if player else 0.0)
	hm.set_instance_shader_parameter("haxis", (mi.transform.basis * (li["dir"] as Vector3)).normalized())
	hm.set_instance_shader_parameter("front_only", 1.0 if String(mi.name).begins_with("SM_Spotlight_Top") else 0.0)   # с тыла скрываем только ореолы прожекторов на крыше
	return hm

func _apply_lights() -> void:
	var v = 1.0 if m.lights_on else 0.0
	for lmt in m.lamp_mats: (lmt[0] as ShaderMaterial).set_shader_parameter(lmt[1], v)
	for h in m.lens_halos.values(): if is_instance_valid(h): (h as MeshInstance3D).set_instance_shader_parameter("lit", v)
	for sl in m.spot_lights.values(): if is_instance_valid(sl): (sl as SpotLight3D).visible = m.lights_on

func _engine_disc_center(mi: MeshInstance3D) -> Variant:                    # центр диска сопла в осях меша (из кеша ядра), null если не найден
	for si in mi.mesh.get_surface_count():
		var cm = mi.mesh.surface_get_material(si)
		if cm != null and cm.resource_name == "MAT_Engine_Core":
			var key = "%d:%d" % [mi.mesh.get_instance_id(), si]
			if m.core_geo_cache.has(key): return (m.core_geo_cache[key] as Array)[0]
	return null

func _glass_mat() -> ShaderMaterial:
	if m.mat_glass == null:
		var sh = Shader.new()
		sh.code = """shader_type spatial; render_mode cull_disabled, depth_draw_always;
void fragment(){ ALBEDO=vec3(0.06,0.15,0.25); ROUGHNESS=0.04; SPECULAR=0.6; ALPHA=FRONT_FACING?0.5:0.03; }"""
		m.mat_glass = ShaderMaterial.new(); m.mat_glass.shader = sh
	return m.mat_glass

func _core_instance_params(mi: MeshInstance3D, surf: int) -> void:         # рисунок ядра и света лопастей строится вокруг оси мотора: центр, направление наружу и радиусы берём из геометрии
	var key = "%d:%d" % [mi.mesh.get_instance_id(), surf]
	if not m.core_geo_cache.has(key):
		var cv: PackedVector3Array = mi.mesh.surface_get_arrays(surf)[Mesh.ARRAY_VERTEX]
		var c = Vector3.ZERO; var ax = Vector3(0, 0, 1)
		var rad_g = 0.0
		var gi = -1                                                       # ось и центр берём по диску MAT_Engine_Glow: он плоский и симметричный, нормаль диска точно вдоль оси (у купола ядра среднее по нормалям уходит в сторону)
		for si in mi.mesh.get_surface_count():
			var gm = mi.mesh.surface_get_material(si)
			if gm != null and gm.resource_name == "MAT_Engine_Glow": gi = si; break
		if gi >= 0:
			var ga = mi.mesh.surface_get_arrays(gi)
			var gv: PackedVector3Array = ga[Mesh.ARRAY_VERTEX]; var gn: PackedVector3Array = ga[Mesh.ARRAY_NORMAL]
			var nav = Vector3.ZERO
			for k in gv.size(): c += gv[k]; nav += gn[k]
			c /= float(maxi(gv.size(), 1))
			if nav.length() > 0.01:
				ax = nav.normalized()
				if ax.dot(c - mi.mesh.get_aabb().get_center()) < 0.0: ax = -ax          # наружу: от середины мотора к диску
			for v in gv: rad_g = maxf(rad_g, (v - c - ax * (v - c).dot(ax)).length())
		else:
			for v in cv: c += v
			c /= float(maxi(cv.size(), 1))
		var rad = 0.0; var t_lo = -1e9                                    # радиус ядра и где оно кончается по оси
		for v in cv:
			rad = maxf(rad, (v - c - ax * (v - c).dot(ax)).length()); t_lo = maxf(t_lo, (v - c).dot(ax))
		var ts = []                                                       # где кончаются лопасти: 95-й процентиль координат вершин корпуса в кольце лопастей
		for si in mi.mesh.get_surface_count():
			var bm = mi.mesh.surface_get_material(si)
			if bm == null or bm.resource_name == "MAT_Engine_Glow" or bm.resource_name == "MAT_Engine_Core": continue
			for v in (mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				var tt = (v - c).dot(ax); var rr = (v - c - ax * tt).length()
				if tt > t_lo and rr > rad_g * 0.85 and rr < rad_g * 1.45: ts.append(tt)
		ts.sort()
		var t_hi: float = float(ts[int(float(ts.size() - 1) * 0.95)]) if ts.size() > 8 else t_lo + rad_g * 0.8
		m.core_geo_cache[key] = [c, ax, rad, rad_g, t_lo, maxf(t_hi, t_lo + 0.05)]
	var g: Array = m.core_geo_cache[key]
	mi.set_instance_shader_parameter("ctr", g[0]); mi.set_instance_shader_parameter("axis", g[1]); mi.set_instance_shader_parameter("rad", g[2]); mi.set_instance_shader_parameter("rad_g", g[3]); mi.set_instance_shader_parameter("t_lo", g[4]); mi.set_instance_shader_parameter("t_hi", g[5])

func _setup_engine(mi: MeshInstance3D) -> void:
	var nm = String(mi.name)
	var kind = "shunt"
	if nm.contains("Traction"): kind = "main"
	elif nm.contains("TakeOff"): kind = "lift"
	elif nm == C.NOSE_ENG: kind = "nose"                                           # носовой маневровый «Долгоносика»: только тормозит, в управление не входит
	var ab = mi.get_aabb()
	var c = ab.get_center()
	var noz = c; var dir = Vector3.ZERO; var r = 0.3
	for i in mi.mesh.get_surface_count():                    # центр и ось сопла берём по диску свечения
		var gm = mi.mesh.surface_get_material(i)
		if gm == null or gm.resource_name != "MAT_Engine_Glow": continue
		var arr = mi.mesh.surface_get_arrays(i)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]; var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		if vs.is_empty(): continue
		var cen = Vector3.ZERO; var nav = Vector3.ZERO
		for k in vs.size(): cen += vs[k]; nav += ns[k]
		cen /= vs.size(); nav = nav.normalized()
		if nav.dot(cen - c) < 0.0: nav = -nav
		var rad = 0.0
		for k in vs.size(): rad = maxf(rad, vs[k].distance_to(cen))
		noz = cen; dir = nav; r = rad * 0.85
	if dir == Vector3.ZERO:
		if kind == "main": noz = Vector3(c.x, c.y, ab.end.z); dir = Vector3(0, 0, 1); r = 0.3 * minf(ab.size.x, ab.size.y)
		elif kind == "lift": noz = Vector3(c.x, ab.position.y, c.z); dir = Vector3(0, -1, 0); r = 0.3 * ab.size.x
	var mats: Array = []
	for i in mi.mesh.get_surface_count():
		var mat = mi.mesh.surface_get_material(i)
		if mat == null: continue
		var anim = bool(m.cfg.get("gfx_engine_anim", true))
		if mat.resource_name == "MAT_Engine_Glow":
			var sm = ShaderMaterial.new(); sm.shader = m.glow_shader if anim else m.glow_static_shader; mi.set_surface_override_material(i, sm); mats.append(sm); sm.set_meta("anim_kind", "glow")
		elif mat.resource_name == "MAT_Engine_Core":
			var sm = ShaderMaterial.new(); sm.shader = m.core_shader if anim else m.core_static_shader; mi.set_surface_override_material(i, sm); mats.append(sm); _core_instance_params(mi, i); sm.set_meta("anim_kind", "core")
			var bl = ShaderMaterial.new(); bl.shader = m.blade_shader if anim else m.blade_static_shader; mi.material_overlay = bl; mats.append(bl); bl.set_meta("anim_kind", "blade")
	var pivot = Node3D.new(); pivot.position = noz; mi.add_child(pivot)
	var cone = CylinderMesh.new(); cone.top_radius = 0.0; cone.bottom_radius = 1.0; cone.height = 1.0
	cone.radial_segments = 24; cone.rings = 10; cone.cap_top = false; cone.cap_bottom = false     # кольца нужны, чтобы конус плавно гнулся и развевался к концу
	var fm = MeshInstance3D.new(); fm.mesh = cone; fm.position = Vector3(0, 0.5, 0); fm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var smf = ShaderMaterial.new(); smf.shader = m.flame_shader if bool(m.cfg.get("gfx_engine_anim", true)) else m.flame_static_shader; fm.material_override = smf; pivot.add_child(fm); smf.set_meta("anim_kind", "flame")
	var ftx := load("res://assets/fx/flame_pan_cyl45.png") as Texture2D
	var wtx := load("res://assets/fx/flame_wind_noise.png") as Texture2D
	if ftx != null: smf.set_shader_parameter("flame_tex", ftx)
	if wtx != null: smf.set_shader_parameter("wind_tex", wtx)
	if kind == "shunt" or kind == "nose": smf.set_shader_parameter("fast", 1.0)
	if "flames" in OS.get_cmdline_user_args(): print("FLAME ", nm, " pos=", mi.transform * noz, " dir=", dir, " r=", snappedf(r, 0.01))
	m.engines[nm] = {"kind": kind, "mi": mi, "pivot": pivot, "fmat": smf, "pos": mi.transform * c, "dir": dir, "r": r, "mats": mats, "cen": c, "ext": ab.size}
	m.kind_total[kind] += 1

func _dead_engine_look(mi: MeshInstance3D) -> void:
	if mi.mesh == null or m.evo_mode: return
	mi.material_overlay = null                                                # мёртвый мотор не светится
	var body: Material = null
	for i in mi.mesh.get_surface_count():
		var mat = mi.mesh.surface_get_material(i)
		if mat != null and mat.resource_name == "MAT_Engines": body = mat; break
	var clear = StandardMaterial3D.new(); clear.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA; clear.albedo_color = Color(1, 1, 1, 0.0)
	clear.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; clear.cull_mode = BaseMaterial3D.CULL_DISABLED
	for i in mi.mesh.get_surface_count():
		var mat = mi.mesh.surface_get_material(i)
		if mat == null: continue
		if mat.resource_name == "MAT_Engine_Glow": mi.set_surface_override_material(i, clear)
		elif mat.resource_name == "MAT_Engine_Core":
			if body != null: mi.set_surface_override_material(i, body)
			else:
				var dm = StandardMaterial3D.new(); dm.albedo_color = Color(0.1, 0.1, 0.11); dm.roughness = 0.8; dm.metallic = 0.6; mi.set_surface_override_material(i, dm)

func _engine_dead_look(e: Dictionary) -> void:                              # погасший мотор выглядит как отвалившийся: без свечения, ядро — корпус мотора
	if bool(e.get("dead_look", false)): return
	var mi: MeshInstance3D = e["mi"]
	if mi.mesh == null: return
	if not e.has("look_saved"):
		var saved := {}
		for i in mi.mesh.get_surface_count():
			var mat = mi.mesh.surface_get_material(i)
			if mat != null and (mat.resource_name == "MAT_Engine_Glow" or mat.resource_name == "MAT_Engine_Core"):
				saved[i] = mi.get_surface_override_material(i)
		e["look_saved"] = saved; e["overlay_saved"] = mi.material_overlay
	e["dead_look"] = true
	_dead_engine_look(mi)

func _engine_live_look(e: Dictionary) -> void:                              # вернуть светящиеся поверхности при розжиге
	if not bool(e.get("dead_look", false)): return
	var mi: MeshInstance3D = e["mi"]
	if mi.mesh == null: return
	for i in (e.get("look_saved", {}) as Dictionary):
		mi.set_surface_override_material(int(i), (e["look_saved"] as Dictionary)[i])
	mi.material_overlay = e.get("overlay_saved")
	e["dead_look"] = false

func _apply_interior() -> void:
	for n in m.ship.get_children():
		if n is MeshInstance3D and (n.name.begins_with("SM_Cabin") or n.name.begins_with("SM_Cargo") or n.name.begins_with("SM_Corridor") or n.name.begins_with("SM_Room")): n.visible = m.interior_vis

func _apply_hull_detail() -> void:                                          # корпус: детальный (вмятины) или упрощённый (в разы меньше полигонов)
	var detailed = bool(m.cfg.get("gfx_hull_detail", true))
	if m.ship.has_node("SM_Hull_Body"): _set_hull_mesh(m.ship.get_node("SM_Hull_Body") as MeshInstance3D, detailed)
	for b in m.bots:
		for n in (b["rb"] as RigidBody3D).get_children():
			if n is MeshInstance3D and String(n.name) == "SM_Hull_Body": _set_hull_mesh(n as MeshInstance3D, detailed)

func _set_hull_mesh(mi: MeshInstance3D, detailed: bool) -> void:
	var full: Mesh = mi.get_meta("hull_full_mesh", mi.mesh)                     # исходный меш запоминаем при первой подмене
	mi.set_meta("hull_full_mesh", full)
	var target: Mesh = full if detailed else m.SHIP_LOD.decimate_mesh(full, m.SHIP_LOD.HULL_ERR_M)
	if mi.mesh == target: return
	mi.mesh = target
	if not detailed:                                                           # на упрощённом корпусе вмятин нет
		m.dents.clear()
		for hm in m.hull_mats: (hm as ShaderMaterial).set_shader_parameter("dent_n", 0.0)      # hull_mats хранит материалы напрямую

