class_name PartDamage
extends RefCounted
## Урон деталям, отрыв и вмятины. Пишет/читает поля главного узла m.*

var m

func _init(main) -> void:
	m = main

func _bot_impact(b: Dictionary, pos: Vector3, power: float) -> void:
	var rb: RigidBody3D = b["rb"]
	var local = rb.to_local(pos)
	_apply_impact_damage(b["hp"], b["parts"], local, power, func(nm: String, dir: Vector3): _bot_detach(b, nm, dir), func(nm: String): m._stop_damage_smoke("b%d:%s" % [m.bots.find(b), nm]))

func _bot_detach(b: Dictionary, nm: String, dir: Vector3) -> void:
	m._stop_damage_smoke("b%d:%s" % [m.bots.find(b), nm])
	var bparts: Dictionary = b["parts"]
	if not bparts.has(nm): return
	var rb: RigidBody3D = b["rb"]
	var mi: MeshInstance3D = bparts[nm]; bparts.erase(nm)
	if b.has("lod") and not (b["lod"] as Dictionary).is_empty(): m.SHIP_LOD.hide_part(b["lod"], nm)   # из упрощённой модели этого бота деталь тоже пропадает
	if (b["lamps"] as Dictionary).has(nm): (b["lamps"][nm] as Node).queue_free(); (b["lamps"] as Dictionary).erase(nm)
	if nm.begins_with("SM_Wing_"):
		var tag = nm.substr(nm.length() - 2)
		var top = nm.begins_with("SM_Wing_Top")
		for other in bparts.keys():
			if other.ends_with(tag) and ((top and (other.begins_with("SM_Engine_Shunt_Top") or other.begins_with("SM_Spotlight_Top"))) or (not top and other.begins_with("SM_Engine_Shunt_Bot"))): _bot_detach(b, other, dir)
	var is_eng = nm.begins_with("SM_Engine")
	if is_eng:
		m._dead_engine_look(mi)
		var bp: Vector3 = (b["eng"][nm]["pos"] as Vector3) if b["eng"].has(nm) else Vector3.ZERO
		var od = Vector3(bp.x, 0.0, bp.z).normalized() if Vector2(bp.x, bp.z).length() > 0.1 else Vector3.UP
		m._spark_fx(rb, bp, od, 0.0, 0.35)                                                               # из бота, где был мотор
	var d = RigidBody3D.new(); d.mass = 800.0 if nm.begins_with("SM_Engine") or nm.begins_with("SM_Wing") else 100.0
	d.collision_layer = 2; d.collision_mask = 1 | 2; d.gravity_scale = 1.0 if m.gravity_on else 0.0
	m.add_child(d)
	d.global_transform = mi.global_transform
	var ab = mi.get_aabb(); var bx = BoxShape3D.new(); bx.size = ab.size.max(Vector3.ONE * 0.1)
	var cs = CollisionShape3D.new(); cs.shape = bx; cs.position = ab.get_center(); d.add_child(cs)
	mi.get_parent().remove_child(mi); mi.transform = Transform3D.IDENTITY; d.add_child(mi)
	d.linear_velocity = rb.linear_velocity + rb.global_transform.basis * (dir + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5)) * 12.0
	d.angular_velocity = Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 3.0
	m.debris.append(d)
	if is_eng: m._spark_fx(d, mi.get_aabb().get_center(), Vector3.UP, 6.0, 0.3)

func _lamp_lost(nm: String) -> void:
	if m.lens_halos.has(nm): (m.lens_halos[nm] as Node).queue_free(); m.lens_halos.erase(nm)
	if m.spot_lights.has(nm): (m.spot_lights[nm] as Node).queue_free(); m.spot_lights.erase(nm)

func _on_impact(pos: Vector3, power: float, dv_world: Vector3 = Vector3.ZERO) -> void:
	if m.impact_cd > 0.0: return
	if power >= 14.0:                                                                      # отскок от стен и рельефа: доля потерянной скорости возвращается импульсом от поверхности
		var ship_hit = false
		for b in m.ship.get_colliding_bodies():
			var rb2 = b as RigidBody3D
			if rb2 != null and rb2.collision_layer & 8: ship_hit = true; break
		if not ship_hit and dv_world.length() > 4.0:
			m.ship.apply_central_impulse(dv_world.normalized() * m.ship.mass * minf(dv_world.length() * m.P("bounce_share"), 40.0))
	if m.ship_sfx != null: m.ship_sfx.impact(power)
	if power >= 10.0: _add_dent(m.ship.to_local(pos) / m.ship_sc, clampf(2.5 + power * 0.06, 2.5, 9.0))
	m._log_event("IMPACT power=%d" % int(power))
	m.shake_imp = clampf(power / 80.0, 0.0, 1.6)
	if bool(m.cfg.get("rumble", true)):                                       # вибрация геймпада: сильнее от силы удара (на Windows работает, на Mac зависит от контроллера)
		for dev in Input.get_connected_joypads():
			Input.start_joy_vibration(dev, clampf(power / 160.0, 0.25, 0.9), clampf(power / 100.0, 0.35, 1.0), clampf(0.15 + power / 300.0, 0.15, 0.6))
	m.impact_cd = 0.25
	var local = m.ship.to_local(pos)
	_apply_impact_damage(m.part_hp, m.parts, local, power, func(nm: String, dir: Vector3): _detach(nm, dir), func(nm: String): m._stop_damage_smoke("p:" + nm))

func _detach(nm: String, dir: Vector3 = Vector3.ZERO) -> void:
	if not m.parts.has(nm): return
	if m.ship_sfx != null: m.ship_sfx.part_lost(nm)
	m._log_event("DETACH " + nm)
	var mi: MeshInstance3D = m.parts[nm]; m.parts.erase(nm)
	m._stop_damage_smoke("p:" + nm)
	_lamp_lost(nm)
	if nm.begins_with("SM_Wing_"):                      # вместе с верхним крылом отлетают его маневровый и верхний прожектор, с нижним — его маневровый
		var tag = nm.substr(nm.length() - 2)
		var top = nm.begins_with("SM_Wing_Top")
		for other in m.parts.keys():
			if other.ends_with(tag) and ((top and (other.begins_with("SM_Engine_Shunt_Top") or other.begins_with("SM_Spotlight_Top"))) or (not top and other.begins_with("SM_Engine_Shunt_Bot"))): _detach(other, dir)
	var fx_info: Dictionary = {}
	if m.engines.has(nm):
		(m.engines[nm]["pivot"] as Node3D).visible = false
		var en = m.engines[nm]
		var ed: Vector3 = en["dir"] if (en["dir"] as Vector3).length() > 0.01 else Vector3.UP
		fx_info = {"spos": en["pos"], "sdir": (mi.transform.basis * ed).normalized(), "cen": en["cen"], "ldir": ed.normalized(), "ext": en["ext"]}
		m._dead_engine_look(mi)
	var rb = RigidBody3D.new(); rb.mass = 800.0 if nm.begins_with("SM_Engine") or nm.begins_with("SM_Wing") else 100.0
	rb.collision_layer = 2; rb.collision_mask = 1 | 2; rb.gravity_scale = 1.0 if m.gravity_on else 0.0
	m.get_tree().current_scene.add_child(rb)
	rb.global_transform = mi.global_transform
	var shp: Shape3D
	if m.shapes.has(nm):
		shp = (m.shapes[nm] as CollisionShape3D).shape; m.shapes[nm].queue_free(); m.shapes.erase(nm)
	else:
		var ab = mi.get_aabb(); var bx = BoxShape3D.new(); bx.size = ab.size.max(Vector3.ONE * 0.1) * m.ship_sc; shp = bx
	var cs = CollisionShape3D.new(); cs.shape = shp; rb.add_child(cs)
	mi.get_parent().remove_child(mi); mi.transform = Transform3D.IDENTITY; rb.add_child(mi)
	rb.linear_velocity = m.ship.linear_velocity + m.ship.global_transform.basis * (dir + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5)) * 12.0
	rb.angular_velocity = Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 3.0
	m.debris.append(rb)
	if not fx_info.is_empty():
		m._spark_fx(m.ship, fx_info["spos"], fx_info["sdir"], 0.0, 1.0)                                  # из корабля, где был мотор
		var back: Vector3 = (fx_info["cen"] as Vector3) - (fx_info["ldir"] as Vector3) * ((fx_info["ext"] as Vector3).dot((fx_info["ldir"] as Vector3).abs()) * 0.5)
		m._spark_fx(rb, back, -(fx_info["ldir"] as Vector3), 10.0, 0.8)                                  # из тыльной стороны оторвавшегося мотора
	await m.get_tree().create_timer(0.8).timeout
	if is_instance_valid(rb): rb.collision_mask = 1 | 2 | 8

func part_hp_frac(hp: Dictionary, nm: String) -> float:                      # доля hp детали (0..1); -1 = здоровья нет (стекло и т.п.)
	var hp_max = _part_hp_max(nm)
	if hp_max <= 0.0: return -1.0
	return clampf(float(hp.get(nm, hp_max)) / hp_max, 0.0, 1.0)

func _part_hp_max(nm: String) -> float:
	if nm.begins_with("SM_Foot_"): return m.P("part_hp_foot")
	if nm.begins_with("SM_Engine_") or nm.begins_with("SM_Wing_"): return m.P("part_hp_engine")
	return 0.0                                                                # стекло/прожекторы/люки: отрыв как раньше, без hp

func _apply_impact_damage(hp: Dictionary, parts_dict: Dictionary, local: Vector3, power: float, detach: Callable, on_detached: Callable) -> void:
	var cand = []
	for n in parts_dict: cand.append([((parts_dict[n]) as MeshInstance3D).position.distance_to(local), n])
	cand.sort_custom(func(a, b): return a[0] < b[0])
	var radius = 14.0 + power * 0.3
	var dmg = power * m.P("part_dmg")
	var dealt = 0
	for c in cand:
		var nm: String = c[1]
		if not parts_dict.has(nm): continue
		if c[0] > radius or dealt >= 2: break
		var dir = (local - ((parts_dict[nm]) as MeshInstance3D).position).normalized() * -1.0
		var hp_max = _part_hp_max(nm)
		if hp_max <= 0.0: detach.call(nm, dir); continue
		var instant_t = m.P("part_foot_instant") if nm.begins_with("SM_Foot_") else m.P("part_instant")
		if power >= instant_t: detach.call(nm, dir)
		else:
			var hpv = float(hp.get(nm, hp_max)) - dmg * (0.5 if dealt == 1 else 1.0)
			hp[nm] = hpv
			if hpv <= 0.0: detach.call(nm, dir)
		dealt += 1

func _add_dent(po: Vector3, r: float) -> void:                            # вмятина на обшивке игрока (только вид: коллизии не меняются)
	if not bool(m.cfg.get("gfx_hull_detail", true)): return                      # корпус упрощён: вмятин нет
	var merged = false
	for i in m.dents.size():
		var d: Vector4 = m.dents[i]
		if Vector3(d.x, d.y, d.z).distance_to(po) < d.w * 0.6:                    # рядом уже есть вмятина: она растёт
			m.dents[i] = Vector4(d.x, d.y, d.z, minf(d.w + r * 0.35, 16.0)); merged = true; break
	if not merged:
		if m.dents.size() >= 8: m.dents.pop_front()
		m.dents.append(Vector4(po.x, po.y, po.z, r))
	var arr = PackedVector4Array(); arr.resize(8)
	for i in m.dents.size(): arr[i] = m.dents[i]
	for m in m.hull_mats:
		(m as ShaderMaterial).set_shader_parameter("dents", arr); (m as ShaderMaterial).set_shader_parameter("dent_n", float(m.dents.size()))

