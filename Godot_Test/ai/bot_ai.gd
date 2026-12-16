class_name BotAI
extends RefCounted
## Поведение ботов: гены, шаг, виртуальный режим, догон. Пишет/читает поля m.*

const C := preload("res://config/game_config.gd")

var m

func _init(main) -> void:
	m = main

func _grid_pos(slot: Vector2i, cols: int) -> Vector3: return Vector3((float(slot.x) - float(cols - 1) * 0.5) * C.GRID_DX, m.START_ALT + m.GRID_DY * float(slot.y), 0.0)
func _grid_center() -> Vector3:                                             # центр решётки по местам в сетке, а не по текущим позициям (опоздавшие ещё подлетают)
	var c = m.player_start
	for b in m.bots: c += (b["grid"] as Vector3) if b.has("grid") else (b["rb"] as RigidBody3D).global_position
	return c / float(m.bots.size() + 1)

func _spawn_bots() -> void:                                                  # корутина: между кораблями обновляется экран загрузки
	var n_all = m.N_BOTS + (0 if m.evo_mode else 1)                          # стартовая сетка: ровные шеренги по высоте (книга: шесть рядов от края до края каньона), места по жеребьёвке, в том числе у игрока
	var cols = ceili(float(n_all) / float(C.GRID_ROWS))
	var slots = []
	for r in C.GRID_ROWS:
		for c in cols: slots.append(Vector2i(c, r))
	slots = slots.slice(0, n_all)                                      # ряды заполняются подряд: свободное место только в конце последнего ряда
	if Engine.has_meta("track_source_lineup"):
		slots = Engine.get_meta("track_source_lineup")
		Engine.remove_meta("track_source_lineup")
		if slots.size() > 0:
			var start_col = clampi(roundi(float(slots[0].x) + float(cols - 1) * 0.5), 0, cols - 1)
			var start_row = clampi(roundi(float(slots[0].y - m.START_ALT) / m.GRID_DY), 0, C.GRID_ROWS - 1)
			m.ab_slot_resolved = start_row * cols + start_col
	elif m.ab_slot_request >= 0:
		m.ab_slot_resolved = clampi(m.ab_slot_request, 0, slots.size() - 1)
		var requested_start: Vector2i = slots[m.ab_slot_resolved]
		slots.remove_at(m.ab_slot_resolved)
		slots.insert(0, requested_start)
	else:
		slots.shuffle()                                                    # жеребьёвка: кто на каком месте
	m.lineup_slots = slots.duplicate()
	var off = 0
	if not m.evo_mode: m.player_start = _grid_pos(slots[0], cols); off = 1
	var hull_inst = m.ship_scene.instantiate()
	var lod = hull_inst.get_node("SM_Hull_Body_LOD1") as MeshInstance3D
	m.bot_hull_shape = lod.mesh.create_convex_shape(true, true)
	m.hull_aabb = lod.mesh.get_aabb()
	m.hull_aabb = AABB(m.hull_aabb.position * m.ship_sc, m.hull_aabb.size * m.ship_sc)
	hull_inst.queue_free()
	m.bot_tex = {"alb": m._race_tex("res://ships/base/textures/hull_albedo_4096.png"), "rgh": m._race_tex("res://ships/base/textures/hull_roughness_4096.png"), "mtl": m._race_tex("res://ships/base/textures/hull_metallic_4096.png"), "dec": m._race_tex("res://ships/base/textures/decal_third_chance.png")}
	var glow = ShaderMaterial.new(); glow.shader = m.glow_shader; glow.set_shader_parameter("power", 0.6)
	var core = ShaderMaterial.new(); core.shader = m.core_shader; core.set_shader_parameter("power", 0.6)
	var blade = ShaderMaterial.new(); blade.shader = m.blade_shader; blade.set_shader_parameter("power", 0.6)
	for i in m.N_BOTS:
		var slot: Vector2i = slots[i + off]
		var rb = RigidBody3D.new(); rb.name = "Bot%d" % i; rb.mass = m.bot_mass_kg; rb.gravity_scale = 1.0
		rb.collision_layer = 8; rb.collision_mask = 1 | 8
		rb.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE; rb.linear_damp = 0.01
		rb.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE; rb.angular_damp = 0.0
		rb.continuous_cd = true; rb.can_sleep = false; rb.freeze = true
		rb.contact_monitor = true; rb.max_contacts_reported = 4
		var btex = m.bot_tex.duplicate()                                     # своя ливрея: краска, полосы, номер, имя и эмблема (tools/make_liveries.py)
		var swapped: bool = int(m.active_ship_profile.get("livery_bot_index", -1)) == i                    # игрок выбрал корабль этого бота: на его месте летит «Третий шанс», чтобы не было двойников
		if not m.evo_mode and not swapped and ResourceLoader.exists("res://ships/base/textures/livery_%d_albedo.png" % i):
			btex["alb"] = m._race_tex("res://ships/base/textures/livery_%d_albedo.png" % i); btex["dec"] = m._race_tex("res://ships/base/textures/livery_%d_decal.png" % i); btex["two_sided"] = true
		await m._lt(0.30 + 0.62 * float(i) / float(m.N_BOTS), "Соперники: %d из %d" % [i + 1, m.N_BOTS])
		var vspec: Dictionary = m.BOT_VARIANTS.get(i, {}) if not (m.evo_mode or swapped or "novariants" in OS.get_cmdline_user_args()) else {}
		var vkey = "ship0" if swapped else "bot%d" % i
		var vres = m._fill_variant(rb, vkey, vspec)
		for n in rb.get_children():
			if n is not MeshInstance3D: continue
			var nm = String(n.name)
			var is_int = nm.begins_with("SM_Cabin") or nm.begins_with("SM_Cargo") or nm.begins_with("SM_Corridor") or nm.begins_with("SM_Room")
			if (is_int and m.evo_mode) or nm.begins_with("SM_HexPlate") or nm.begins_with("SM_Hull_Body_LOD1"):                 # интерьер у ботов виден в катсцене и при обгонах; в обучении (без картинки) убираем
				n.queue_free(); continue
			if is_int and not bool(m.cfg.get("gfx_interior", true)): n.visible = false                   # «Графика»: интерьер выключен
			var mi = n as MeshInstance3D
			for ch in m._mesh_children(n): ch.queue_free()
			m._fix_materials(mi, btex)
			for k in mi.mesh.get_surface_count():
				var mat = mi.mesh.surface_get_material(k)
				if mat == null: continue
				if mat.resource_name == "MAT_Engine_Glow": mi.set_surface_override_material(k, glow)
				elif mat.resource_name == "MAT_Engine_Core": mi.set_surface_override_material(k, core); m._core_instance_params(mi, k); mi.material_overlay = blade
			if nm.begins_with("SM_Glass"): mi.material_override = m._glass_mat()
		var bparts = {}; var beng = {}; var bhalos = {}; var blamps = {}; var btot = {"main": 0, "lift": 0, "shunt": 0}
		for n in rb.get_children():
			if n is not MeshInstance3D or n.is_queued_for_deletion(): continue
			var nm2 = String(n.name)
			var det2 = false
			for p in C.DETACH_PREFIX:
				if nm2.begins_with(p): det2 = true
			if not det2: continue
			bparts[nm2] = n
			if nm2.begins_with("SM_Spotlight_"):
				var blh = m._make_lens_halo(rb, n as MeshInstance3D, false)
				if blh != null: blamps[nm2] = blh
			if nm2.begins_with("SM_Engine_"):
				var kd = "shunt"
				if nm2.contains("Traction"): kd = "main"
				elif nm2.contains("TakeOff"): kd = "lift"
				beng[nm2] = {"kind": kd, "pos": (n as MeshInstance3D).transform * (n as MeshInstance3D).get_aabb().get_center()}
				btot[kd] += 1
				if kd == "main" and not m.evo_mode:                               # ореол при форсаже, виден издалека
					var dc = m._engine_disc_center(n as MeshInstance3D)
					if dc != null:
						var hm = MeshInstance3D.new(); var sp = SphereMesh.new(); sp.radius = 1.0; sp.height = 2.0; sp.radial_segments = 12; sp.rings = 6
						hm.mesh = sp; hm.material_override = m.halo_mat; hm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; hm.position = (n as MeshInstance3D).transform * (dc as Vector3)
						rb.add_child(hm)
						bhalos[nm2] = hm
		var cs = CollisionShape3D.new(); cs.shape = vres.get("shape", m.bot_hull_shape); rb.add_child(cs)
		rb.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM; rb.center_of_mass = vres.get("com", m.ship.center_of_mass / m.ship_sc)
		var lodn = m._lod_attach(rb, vkey, vspec, bhalos)                       # упрощённая модель для дальних дистанций ({} = рисуется полной)
		m.add_child(rb)
		rb.global_transform = Transform3D(Basis.IDENTITY, _grid_pos(slot, cols))
		if not bool(m.cfg.get("gfx_hull_detail", true)):
			for n in rb.get_children():
				if n is MeshInstance3D and String(n.name) == "SM_Hull_Body": m._set_hull_mesh(n as MeshInstance3D, false)      # «Графика»: упрощённый корпус (com и коллизия уже посчитаны)
		var gg = _bot_genes(i)
		m.bots.append({"rb": rb, "g": gg, "lane_x": float(gg["lane"]), "lane_y": lerpf(250.0, 1700.0, float(gg["alt_pref"])), "hits": 0, "resp": 0, "vbase": 0.0, "last_s": 0.0, "lap": 0, "prog": 0.0, "rel": 0.0, "rel_init": false, "ct": -999, "path": 0, "fk": 0, "fkd": -1, "fin": false, "fin_t": 0.0, "still": 0.0, "parts": bparts, "ptot": bparts.size(), "eng": beng, "halos": bhalos, "lamps": blamps, "tot": btot, "thr": 0.0, "hold": _grid_pos(slot, cols).y, "grid": _grid_pos(slot, cols), "pv": 0.0, "icd": 0.0, "name": "Третий шанс" if swapped else C.BOT_NAMES[i % C.BOT_NAMES.size()], "lod": lodn, "hp": {}})

func _bot_genes(i: int) -> Dictionary:
	var lst: Array = []
	var path = m.genes_path if m.genes_path != "" else "res://bot_genes.json"
	if FileAccess.file_exists(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Array: lst = parsed
	var g: Dictionary = C.GENE_DEF.duplicate()
	if lst.size() > 0:
		var src: Dictionary = lst[i % lst.size()]
		for k in src: if g.has(k): g[k] = float(src[k])
	else:                                                              # по умолчанию три характера
		var tier = 2 if i < 3 else (1 if i < 6 else 0)
		g["v_max"] = [1000.0, 1400.0, 1800.0][tier]; g["lat_acc"] = [100.0, 140.0, 180.0][tier]; g["a_cap"] = [250.0, 350.0, 450.0][tier]
		g["alt_pref"] = randf(); g["lane"] = randf_range(-700.0, 700.0)
	if not m.evo_mode or m.evo_skill:                                       # уровни мастерства: бот 1 сильнейший, последний слабейший; обучение идёт без них
		var sk = lerpf(m.P("bot_skill_max"), m.P("bot_skill_min"), float(i) / float(maxi(1, m.N_BOTS - 1)))
		for k in ["v_max", "lat_acc", "a_cap"]: g[k] = float(g[k]) * sk
		if m.P("bot_chars") > 0.5:                                        # характеры по высоте: низкий / высокий / ищущий свободную высоту
			match i % 3:
				0: g["alt_pref"] = 0.08; g["alt_free"] = 0.0
				1: g["alt_pref"] = 0.75; g["alt_free"] = 0.0
				2: g["alt_free"] = 0.9
	return g

func _bot_progress(b: Dictionary) -> float:
	return float(b["prog"])

func _bot_rem(b: Dictionary, kind: String) -> float:
	var n = 0
	for k in b["eng"]: if b["eng"][k]["kind"] == kind and b["parts"].has(k): n += 1
	return float(n) / maxf(1.0, float(b["tot"][kind]))

func _step_bots(dt: float) -> void:
	var pos_all: Array = [m.ship.global_position]
	var vel_all: Array = [m.ship.linear_velocity]
	for b in m.bots: pos_all.append((b["rb"] as RigidBody3D).global_position); vel_all.append((b["rb"] as RigidBody3D).linear_velocity)
	if m.start_t <= 0.0 and m.racing: m.bot_run_t += dt
	for bi0 in m.bots.size(): _bot_halos(m.bots[bi0], bi0)
	for bi in m.bots.size():
		var b: Dictionary = m.bots[bi]
		var rb: RigidBody3D = b["rb"]
		if m.start_t > 0.0 or b.get("dnf", false) or b.get("done", false) or (m.ui_shot == "tour" and (m.tour_phase == "settle" or m.tour_phase == "fixed_wait") and bi == m.tour_bot): continue
		var virt = bool(b.get("virt", false))                                  # вне зоны видимости: упрощённый режим без физики (см. _bot_virtual)
		if not virt: m._apply_atmospheric_drag(rb, m.BOT_AERO_PROFILE)
		if rb.freeze and not virt: rb.freeze = false
		var pos = rb.global_position; var vel = rb.linear_velocity
		if pos.y > m.RIM_Y and not bool(b.get("fin", false)): b["above"] = float(b.get("above", 0.0)) + dt                  # время выше потолка гонки (обучение штрафует улёт вверх)
		if vel.length() > m._max_speed_limit(): vel = vel.limit_length(m._max_speed_limit()); rb.linear_velocity = vel
		if not m.evo_mode and not virt and Vector2(pos.x - m.ship.global_position.x, pos.z - m.ship.global_position.z).length() > C.LOD0_R - 400.0:
			var hg = m.height(pos.x, pos.z)                                     # далеко от игрока физического рельефа нет: считаем землю по формуле высоты
			if pos.y < hg + 25.0:
				var e = 30.0
				var nrm = Vector3((m.height(pos.x - e, pos.z) - m.height(pos.x + e, pos.z)) / (2.0 * e), 1.0, (m.height(pos.x, pos.z - e) - m.height(pos.x, pos.z + e)) / (2.0 * e)).normalized()
				var vn = vel.dot(nrm)
				if vn < 0.0:
					vel -= nrm * vn * 1.4; rb.linear_velocity = vel
					if -vn > 8.0 and float(b["icd"]) <= 0.0:
						b["icd"] = 0.25; b["hits"] = int(b["hits"]) + 1; m._bot_impact(b, pos - nrm * 20.0, -vn * 2.4)
				rb.global_position.y = maxf(pos.y, hg + 25.0); pos = rb.global_position
		var gn: Dictionary = b["g"]; var gn_pre = gn
		var q = Vector2(0.0, float(b["vs"])) if virt else m._track_query(pos.x, pos.z)
		var sv = q.y
		var relb = m._rel_s(sv)
		if not b["rel_init"]: b["rel"] = relb; b["prog"] = relb; b["rel_init"] = true
		b["prog"] = m._acc_prog(float(b["prog"]), float(b["rel"]), relb); b["rel"] = relb
		b["lap"] = int(floor(float(b["prog"]) / m.trk_len))
		b["last_s"] = sv
		if not b["fin"] and float(b["prog"]) >= m.race_len: b["fin"] = true; b["fin_t"] = m.evo_t if m.evo_mode else m.race_t
		if b["fin"] and virt:                                                   # финиш в упрощённом режиме: просто встаёт на линии финиша
			rb.linear_velocity = Vector3.ZERO; rb.freeze = true; rb.visible = true; b["done"] = true; continue
		if b["fin"]:                                                           # финишировавший бот тормозит, зависает и стоит
			if vel.length() > 8.0:
				m._finish_brake(rb, m.bot_mass_kg); rb.gravity_scale = 0.0; rb.angular_velocity *= 0.95
			else:
				rb.linear_velocity = Vector3.ZERO; rb.angular_velocity = Vector3.ZERO; rb.freeze = true; b["done"] = true
			continue
		var pth = int(b["path"])                                              # развилки: выбор рукава на подлёте
		if m.forks.size() > 0:
			var fi = int(b["fk"])
			if fi > 0 and sv < float(m.forks[fi - 1]["in"]) - 7000.0: fi = 0       # начался новый круг (у замкнутой трассы)
			while fi < m.forks.size() and sv > float(m.forks[fi]["out"]) + 2000.0: fi += 1
			if fi < m.forks.size():
				var fk: Dictionary = m.forks[fi]
				if int(b["fkd"]) != fi and sv > float(fk["in"]) - 3500.0 and sv < float(fk["in"]) + 300.0:
					b["fkd"] = fi
					var ids: Array = fk["ids"]; var rr = float(gn_pre["route"]); var pick = 0
					var gain = float(fk.get("gain", 0.0))
					if gain > 0.0:                                                          # срезка: чем она короче основного пути, тем охотнее её выбирают
						var thr = 1.2 if String(fk.get("type", "")) == "needle" else 0.62
						if rr + 0.9 * gain + 0.3 * (1.0 - float(bi) / float(maxi(1, m.N_BOTS - 1))) > thr: pick = int(ids[0])
					elif rr > 0.5: pick = int(ids[clampi(int((rr - 0.5) / 0.5 * ids.size()), 0, ids.size() - 1)])
					if not m.evo_mode and m.P("fork_flip") > 0.5 and (bi + fi) % 3 == 1: pick = int(ids[0]) if pick == 0 else 0
					b["path"] = pick; pth = pick
					if pick != 0: b["det"] = int(b.get("det", 0)) + 1
				if pth > 0 and sv > float(fk["out"]) + 200.0: b["path"] = 0; pth = 0
			b["fk"] = fi
		if _bots_adapt_ok():                                                    # зона видимости игрока: далеко — без физики, близко — честный полёт
			var dpl = Vector2(pos.x - m.ship.global_position.x, pos.z - m.ship.global_position.z).length()
			if not virt and dpl > m.P("virt_on") and m.P("bot_virtual") > 0.5 and not b["fin"]:
				virt = true; b["virt"] = true; b["vs"] = sv; b["v_ema"] = maxf(float(b.get("v_ema", 0.0)), 0.55 * float(gn["v_max"]))
				rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC; rb.freeze = true; rb.visible = false
			elif virt and dpl < m.P("virt_off"):
				virt = false; b["virt"] = false; rb.freeze = false; rb.visible = true
				var vtg = (m._track_at_p(sv, pth))[1] as Vector2
				vel = Vector3(vtg.x, 0.0, vtg.y) * float(b.get("v_virt", 600.0)); rb.linear_velocity = vel; rb.angular_velocity = Vector3.ZERO
				b["pv"] = vel.length(); b["still"] = 0.0; b["icd"] = 0.5; b["thr"] = clampf(vel.length() / maxf(float(gn["v_max"]), 1.0), 0.0, 1.0)
			if virt: _bot_virtual(b, dt, pth); continue
		var la = 500.0 + vel.length() * 0.9
		var cl = maxf(float(gn["look_min"]), vel.length() * float(gn["look_k"]))   # на скорости смотрим дальше вперёд
		var tg0: Vector2 = (m._track_at_p(sv, pth))[1]; var tg1: Vector2 = (m._track_at_p(sv + cl, pth))[1]
		var ang = acos(clampf(tg0.dot(tg1), -1.0, 1.0))
		var cross = tg0.x * tg1.y - tg0.y * tg1.x
		var lane = clampf(float(b["lane_x"]) + float(gn["apex"]) * clampf(ang / 0.6, 0.0, 1.0) * signf(cross) * 900.0, -900.0, 900.0)   # срезаем поворот по внутренней
		if pth > 0: lane = clampf(lane, -60.0, 60.0)                           # на срезке русло узкое: держимся оси
		var at: Array = m._track_at_p(sv + la, pth)
		var p2: Vector2 = at[0]; var tg: Vector2 = at[1]
		var perp = Vector2(-tg.y, tg.x)
		var tp = Vector3(p2.x + perp.x * lane, 0.0, p2.y + perp.y * lane)
		var dirv = Vector3(tp.x - pos.x, 0.0, tp.z - pos.z).normalized()
		var vcurve = sqrt(float(gn["lat_acc"]) * cl / maxf(ang, 0.02))
		var vdes = minf(float(gn["v_max"]), vcurve)
		var lk = _bot_launch(b, bi)                                           # «втопить на старте»: первые секунды часть ботов жмёт на полную
		if lk > 0.0: vdes = lerpf(vdes, maxf(vdes, m._max_speed_limit() * 0.9), lk)
		vdes = minf(vdes * _rubber(b), m._max_speed_limit() * 0.97)                  # подстройка: игрок оторвался — боты быстрее, игрок отстал — медленнее
		var ovf: float = _overtake_floor(b)
		if ovf > 0.0: vdes = maxf(vdes, ovf)                                 # гарантированный обгон после жёсткого удара игрока
		var cutb: Dictionary = m.branches[pth - 1] if (pth > 0 and pth <= m.branches.size()) else {}
		var needle_d = 1e9
		if not cutb.is_empty() and float(cutb["needle_s"]) > 0.0:
			needle_d = absf(sv - float(cutb["needle_s"])) * float(cutb["sc"])          # в метрах по самой срезке (s растянут)
			if needle_d < 14000.0: vdes = minf(vdes, 420.0 + needle_d * 0.08); lane = 0.0      # «игольное ухо»: замедляемся и выходим на ось
		var bs = rb.global_transform.basis
		var bm = m.bot_mass_kg
		var g = m.G if m.gravity_on else 0.0
		rb.gravity_scale = 1.0 if m.gravity_on else 0.0
		var fwd = -bs.z; var up = bs.y; var right = bs.x
		# --- желаемая высота: полоса, но не ниже рельефа впереди ---
		var hmax = m.height(tp.x, tp.z)
		for tt in [0.6, 1.2, 2.4, 4.0]: hmax = maxf(hmax, m.height(pos.x + vel.x * tt, pos.z + vel.z * tt))
		var tgt_alt = lerpf(250.0, 1700.0, float(gn["alt_pref"]))
		if float(gn["alt_free"]) > 0.01:                                      # идём на высоте, где меньше всего соперников рядом
			var bestc = 1e18; var base_alt = tgt_alt
			for ci in 8:
				var cand = lerpf(300.0, 1900.0, ci / 7.0)
				var md = 600.0
				for j in pos_all.size():
					var o: Vector3 = pos_all[j]; var dd2 = (o - pos).length()
					if dd2 > 1.0 and dd2 < 5000.0: md = minf(md, absf(cand - o.y))
				var cost = absf(cand - base_alt) * 0.4 - float(gn["alt_free"]) * minf(md, 400.0) * 1.5
				if cost < bestc: bestc = cost; tgt_alt = cand
		if not cutb.is_empty() and sv > float(cutb["in"]) + 600.0 and sv < float(cutb["out"]) - 600.0:
			tgt_alt = minf(tgt_alt, float(cutb["ceil"]) - 200.0)                     # под карнизами срезки
			if needle_d < 14000.0: tgt_alt = float(cutb["needle_y"]) + 8.0                  # заранее снижаемся и выходим точно на щель
		tgt_alt = minf(maxf(tgt_alt, hmax + (60.0 if not cutb.is_empty() else float(gn["clear_m"]))), m.RIM_Y - 300.0)
		for ar in m.arch_s:                                                    # боты арки облетают поверху (перемычка на высоте 670–890 м)
			if absf(sv - float(ar)) < 2500.0 and tgt_alt < 1050.0: tgt_alt = 1050.0
		b["hold"] = move_toward(float(b["hold"]), tgt_alt, (400.0 if tgt_alt > float(b["hold"]) else ((220.0 if absf(float(b["hold"]) - tgt_alt) > 150.0 else 50.0) if needle_d < 14000.0 else 80.0)) * dt)
		# --- желаемое горизонтальное ускорение ---
		var vh = Vector3(vel.x, 0.0, vel.z)
		b["v_ema"] = lerpf(float(b.get("v_ema", vh.length())), vh.length(), 1.0 - exp(-dt / 8.0))      # средняя скорость: с ней бот едет по рельсам вне зоны видимости
		var a_des = (dirv * vdes - vh) * float(gn["a_gain"])
		for j in pos_all.size():                                           # расхождение с соседями
			var d: Vector3 = pos - pos_all[j]
			var l = d.length()
			if l > 0.1 and l < 160.0:
				var dh = Vector3(d.x, 0.0, d.z)
				if dh.length() > 0.1: a_des += dh.normalized() * (160.0 - l) / 160.0 * 45.0 * float(gn["sep_w"])
		if float(gn["avoid"]) > 0.01:                                          # упреждающее уклонение: кто сблизится меньше 260 м в ближайшие 6 с, от того уходим вбок
			for j in pos_all.size():
				var pr: Vector3 = pos_all[j] - pos
				if pr.length() < 1.0 or pr.length() > 2500.0: continue
				var rv: Vector3 = vel_all[j] - vel
				var rv2 = rv.length_squared()
				if rv2 < 100.0: continue
				var tc = clampf(-pr.dot(rv) / rv2, 0.0, 6.0)
				var cp = pr + rv * tc
				var dm = cp.length()
				if dm < 260.0 and -pr.dot(rv) > 0.0:
					var away = Vector3(-cp.x, 0.0, -cp.z)
					if away.length() < 5.0: away = Vector3(-dirv.z, 0.0, dirv.x)
					a_des += away.normalized() * (1.0 - dm / 260.0) * (1.0 - tc / 6.0) * 180.0 * float(gn["avoid"])
		var acap = lerpf(float(gn["a_cap"]), maxf(float(gn["a_cap"]), m.BP("main_acc") * 0.9), lk)
		if a_des.length() > acap: a_des = a_des.normalized() * acap
		# --- часть ускорения отдаём взлётным: крен даёт боковой сдвиг без рыскания, наклон носом вверх — торможение ---
		var a_lift = Vector3.ZERO
		var hd = (vh.normalized() if vh.length() > 30.0 else dirv)
		if m.gravity_on and (float(gn["bank"]) > 0.01 or float(gn["lift_brake"]) > 0.01) and pos.y - m.height(pos.x, pos.z) > float(gn["clear_m"]) * 0.7:
			var rh0 = Vector3(-hd.z, 0.0, hd.x)
			a_lift = rh0 * a_des.dot(rh0) * float(gn["bank"]) + hd * minf(a_des.dot(hd), 0.0) * float(gn["lift_brake"])
		var a_main = a_des - a_lift
		# --- потолок: прогноз через 3 с; при flip: перевернуться пузом кверху и дать взлётными вниз, иначе пикирование носом вниз ---
		var ceil_y = m.RIM_Y - 300.0
		var u_dn = 0.0
		if m.gravity_on:
			if vel.y > 0.0: u_dn = clampf((pos.y + vel.y * 3.0 - ceil_y) / 600.0, 0.0, 1.0)
			elif vel.y > -150.0: u_dn = clampf((pos.y - ceil_y) / 300.0, 0.0, 1.0)
		var flip_mode = true                                                  # переворот у потолка включён всегда (гены обучены с ним)
		var fl = int(b.get("fl", 0))                                         # 0 штатно, 1 перевёрнут (тянем вниз взлётными), 2 возврат в нормальное положение
		var cos_t = up.dot(Vector3.UP)
		if flip_mode and m.gravity_on:
			if fl == 0 and vel.y > 0.0 and pos.y + vel.y * 5.0 > ceil_y: fl = 1             # переворот занимает ~2,5 с, поэтому прогноз на 5 с
			elif fl == 1 and vel.y < 50.0 and pos.y < ceil_y - 900.0: fl = 2
			elif fl == 2 and cos_t > 0.6: fl = 0
			b["fl"] = fl
		var tmax = bm * m.G * m.BP("lift_max") * _bot_rem(b, "lift") * (1.0 + m.BP("lift_side") * (1.0 - maxf(cos_t, 0.0)))
		var t_lift = 0.0
		if m.gravity_on:
			var a_c = m.BP("hold_kp") * (float(b["hold"]) - pos.y) - m.BP("hold_kd") * vel.y
			if "botcap" in OS.get_cmdline_user_args() and m.BP("hold_acc_max") > 0.0: a_c = minf(a_c, m.BP("hold_acc_max") * pow(maxf(cos_t, 0.0), m.BP("hold_tilt_pow")))
			t_lift = bm * (g + a_c) / clampf(cos_t, m.BP("lift_cos"), 1.0)
			if cos_t < m.BP("lift_inv_cos") and t_lift > 0.0: t_lift = tmax
			var sin_t = sqrt(maxf(0.0, 1.0 - cos_t * cos_t))
			if a_lift.length() > 1.0 and sin_t > 0.1:                          # форсаж взлётных в сторону уже наклонённого «верха»
				var uh = Vector3(up.x, 0.0, up.z)
				if uh.dot(a_lift.normalized()) > 0.5 * uh.length(): t_lift = maxf(t_lift, minf(bm * a_lift.length() / sin_t, bm * (g + 3.0 * m.G) / maxf(cos_t, 0.2)))
		if m.fly and bi == m.soak_bot: b["dbg"] = "a_lift=%d a_des=%d t_lift/mg=%.2f tmax/mg=%.1f cos=%.2f hold=%d y=%d vy=%d tgt_alt=%d hmax=%d" % [int(a_lift.length()), int(a_des.length()), t_lift / (m * m.G), tmax / (m * m.G), cos_t, int(b["hold"]), int(pos.y), int(vel.y), int(tgt_alt), int(hmax)]
		if flip_mode and fl != 0:
			if fl == 1 and cos_t < -0.3:                                        # вверх ногами: тянем вниз, гасим вертикальную скорость до целевой
				var hmx = m.height(pos.x, pos.z)
				var vy_t = clampf((ceil_y - 1200.0 - pos.y) * 0.3, -300.0, 100.0)
				if pos.y - hmx < 700.0: vy_t = maxf(vy_t, 0.0)
				t_lift = clampf(bm * ((vel.y - vy_t) * 3.0 - g), 0.0, tmax) / maxf(-cos_t, 0.3)
			else: t_lift = 0.0                                                 # в переходе взлётные выключены (иначе тянут вбок)
		rb.apply_central_force(up * clampf(t_lift, 0.0, tmax))
		rb.apply_torque(m._skew_torque(b["eng"], b["parts"], "lift", up, clampf(t_lift, 0.0, tmax), bs, rb.center_of_mass))
		# --- курс: нос туда, куда нужно ускоряться (если не нужно тормозить) ---
		var vdir = vh.normalized() if vh.length() > 30.0 else dirv
		var nd = a_main.normalized() if a_main.length() > 5.0 else vdir      # нос туда, куда нужно ускорение: тяговые работают и как поворот, и как торможение (разворот кормой)
		var up_t = Vector3.UP
		if a_lift.length() > 1.0:
			var tilt = float(gn["bank_max"]) * clampf(a_lift.length() / float(gn["bank_scale"]), 0.0, 1.0)
			up_t = (Vector3.UP * cos(tilt) + a_lift.normalized() * sin(tilt)).normalized()
		if flip_mode and fl == 1: up_t = Vector3.DOWN
		var fproj = (nd - up_t * nd.dot(up_t))
		fproj = fproj.normalized() if fproj.length() > 0.05 else nd
		if u_dn > 0.0 and not flip_mode: fproj = (fproj * cos(0.8 * u_dn) - Vector3.UP * sin(0.8 * u_dn)).normalized()
		var tq = Basis.looking_at(fproj, up_t).get_rotation_quaternion()
		var qe = tq * bs.get_rotation_quaternion().inverse()
		if qe.w < 0.0: qe = Quaternion(-qe.x, -qe.y, -qe.z, -qe.w)
		qe = qe.normalized()
		var eang = 2.0 * acos(clampf(qe.w, -1.0, 1.0))
		var eax = Vector3(qe.x, qe.y, qe.z).normalized() if eang > 0.0001 else Vector3.ZERO
		var el = bs.inverse() * (eax * eang)
		var wl = bs.inverse() * rb.angular_velocity
		var wd = el * float(gn["att_gain"])
		if wd.length() > 1.5: wd = wd.normalized() * 1.5
		var gy = (wd - wl) * 1.5
		gy = Vector3(clampf(gy.x, -1.0, 1.0), clampf(gy.y, -1.0, 1.0), clampf(gy.z, -1.0, 1.0))
		# --- тяговые ---
		var fh = Vector3(fwd.x, 0.0, fwd.z).normalized()
		var a_fwd = a_main.dot(fh)
		var a_mag = a_main.length()
		var align = clampf((fh.dot(nd) - float(gn["align_lo"])) / (1.0 - float(gn["align_lo"])), 0.0, 1.0)
		var thr_cmd = clampf(a_mag / m.BP("main_acc"), 0.0, 1.0) * align
		if fl != 0 and (fl == 2 or cos_t > -0.8): thr_cmd = 0.0              # в развороте у потолка основные выключены: иначе нос уходит вверх и подъём растёт
		b["thr"] = move_toward(float(b["thr"]), thr_cmd, m.BP("main_spool") * dt)
		rb.apply_central_force(fwd * bm * m.BP("main_acc") * float(b["thr"]) * _bot_rem(b, "main"))
		rb.apply_torque(m._skew_torque(b["eng"], b["parts"], "main", fwd, bm * m.BP("main_acc") * float(b["thr"]) * _bot_rem(b, "main"), bs, rb.center_of_mass))
		# --- маневровые: тангаж/рыскание/крен, боковая подвижка, торможение ---
		var rs = maxf(0.05, _bot_rem(b, "shunt"))
		var strafe = clampf(1.0 - eang / 0.5, 0.0, 1.0)             # боковая подвижка только когда нос уже почти по курсу, иначе она гасит разворот
		var trv = Vector3(clampf(a_main.dot(Vector3(right.x, 0.0, right.z).normalized()) / (4.0 * m.BP("shunt_acc") * rs), -1.0, 1.0) * strafe, 0.0, clampf(-a_fwd / (4.0 * m.BP("shunt_acc") * rs), 0.0, 1.0))
		for k in b["eng"]:
			if b["eng"][k]["kind"] != "shunt" or not b["parts"].has(k): continue
			var epos: Vector3 = b["eng"][k]["pos"]
			var left = epos.x < 0.0
			var sg = 1.0 if epos.z >= rb.center_of_mass.z else -1.0                  # носовой маневровый (впереди центра масс) толкает в обратную сторону: момент тот же, поворот «за нос»
			var rsg = 0.0 if absf(epos.x) < 1.0 else (-1.0 if left else 1.0)           # крен только от крыльевых (на оси корабля плеча по крену нет)
			var f = Vector3(trv.x + sg * gy.y, -sg * gy.x + rsg * gy.z, trv.z).limit_length(1.0)
			rb.apply_force(bs * f * bm * m.BP("shunt_acc"), bs * epos)
		var av = bs.inverse() * rb.angular_velocity
		if m.assist and gy.length() < 0.02: av = av.move_toward(Vector3.ZERO, m.P("assist_damp") * dt)
		if av.length() > m.P("max_spin"): av = av.normalized() * m.P("max_spin")
		rb.angular_velocity = bs * av
		# --- повреждения: резкая потеря скорости = удар ---
		var sp = vel.length()
		if rb.get_contact_count() > 0: b["ct"] = m.frame
		if float(b["icd"]) > 0.0: b["icd"] = float(b["icd"]) - dt
		elif float(b["pv"]) - sp > 8.0 and float(b["pv"]) > 0.0 and m.frame - int(b["ct"]) <= 24:
			b["icd"] = 0.25
			b["hits"] = int(b["hits"]) + 1
			m._log_event("BOT_HIT %s drop=%d s=%d" % [b["name"], int(float(b["pv"]) - sp), int(sv)])
			m._bot_impact(b, pos + vel.normalized() * 25.0 if sp > 1.0 else pos, (float(b["pv"]) - sp) * 2.4)
		b["pv"] = sp
		if m.frame % 30 == 0:                                                                     # дым повреждённых моторов: тот же конвейер и бюджеты
			for nm3 in b["eng"]:
				var key3: String = "b%d:%s" % [bi, nm3]
				var kind3: String = String(b["eng"][nm3].get("kind", ""))
				if not (b["parts"] as Dictionary).has(nm3):
					if kind3 == "shunt" or kind3 == "nose": m._ensure_damage_smoke(key3, rb, (b["eng"][nm3]["pos"] as Vector3), false, 0.0)
					else: m._stop_damage_smoke(key3)
					continue
				var fr3 = m.part_hp_frac(b.get("hp", {}) as Dictionary, nm3)
				if fr3 >= 0.0 and fr3 <= m.P("damage_smoke_frac"): m._ensure_damage_smoke(key3, rb, (b["eng"][nm3]["pos"] as Vector3), false, fr3)
		# застрял или вылетел — вернуть на трассу
		b["still"] = float(b["still"]) + dt if vel.length() < 25.0 else 0.0
		if (float(b["still"]) > 3.0 and m.start_t <= 0.0) or q.x > 6000.0:
			if pth > 0 and pth <= m.branches.size() and float((m.branches[pth - 1] as Dictionary)["needle_s"]) > 0.0 and absf(sv - float((m.branches[pth - 1] as Dictionary)["needle_s"])) < 1500.0:
				sv = float((m.branches[pth - 1] as Dictionary)["in"]) - 200.0; pth = 0; b["path"] = 0        # разбился об «ушко» — дальше по длинной основной трассе
			var rs2: Array = m._track_at_p(sv, pth)
			var rp: Vector2 = rs2[0]; var rt: Vector2 = rs2[1]
			var ry = minf(maxf(float(b["lane_y"]), m.height(rp.x, rp.y) + 300.0), m.RIM_Y - 300.0)
			rb.global_transform = Transform3D(Basis.looking_at(Vector3(rt.x, 0.0, rt.y), Vector3.UP), Vector3(rp.x, ry, rp.y))
			rb.linear_velocity = Vector3(rt.x, 0.0, rt.y) * 150.0; rb.angular_velocity = Vector3.ZERO
			b["still"] = 0.0; b["pv"] = 0.0; b["hold"] = ry; b["thr"] = 0.0
			b["resp"] = int(b["resp"]) + 1
			m._log_event("BOT_RESPAWN %s s=%d" % [b["name"], int(sv)])
			if not m.evo_mode and m.P("bot_max_resp") > 0.5 and int(b["resp"]) >= int(m.P("bot_max_resp")):   # слишком много вылетов: бот сходит с дистанции и стоит на месте
				b["dnf"] = true; rb.linear_velocity = Vector3.ZERO; rb.freeze = true
				m._log_event("BOT_DNF %s" % b["name"])

func _bots_adapt_ok() -> bool:
	return not (m.evo_mode or m.soak or m.test_mode or m.shot_mode) and (m.ui_shot == "" or m.ui_shot == "intro")

func _rubber(b: Dictionary) -> float:                                      # множитель скорости: >1 бот отстаёт от игрока, <1 бот впереди игрока
	if not _bots_adapt_ok() or not m.racing or m.p_fin or m.p_dsq or m.P("bot_virtual") < 0.5: return 1.0
	var gap = m.p_prog - float(b["prog"])
	if gap > 0.0:                                                              # бот позади игрока: догон зависит от отрыва в секундах (при нашей скорости), а не в метрах: на скорости 2000 м/с минута отрыва это 120 км
		var vp = maxf(m.ship.linear_velocity.length(), 500.0)
		return 1.0 + m.P("rubber_up") * clampf(gap / (vp * maxf(m.P("rubber_t"), 1.0)), 0.0, 1.0)
	return 1.0 + m.P("rubber_dn") * clampf(gap / maxf(m.P("rubber_r"), 1.0), -1.0, 0.0)

func _bot_launch(b: Dictionary, bi: int) -> float:                         # ген старта 0..1 у каждого бота (сильные бонус) × затухание за bot_launch_t секунд
	var tl = m.P("bot_launch_t")
	if tl <= 0.0 or not _bots_adapt_ok() or m.bot_run_t >= tl: return 0.0
	if not b.has("launch"): b["launch"] = lerpf(m.P("bot_launch_min"), 1.0, clampf(0.35 * (1.0 - float(bi) / float(maxi(1, m.N_BOTS - 1))) + 0.65 * m._hash2(bi, 7, 3), 0.0, 1.0))
	return float(b["launch"]) * (1.0 - smoothstep(0.6 * tl, tl, m.bot_run_t))

func _overtake_floor(b: Dictionary) -> float:                              # нижняя граница скорости бота с активным «гарантированным обгоном»; 0 = нет
	if float(b.get("overtake_until", 0.0)) < float(Time.get_ticks_msec()): return 0.0
	if m.p_fin or m.p_dsq or not m.racing: return 0.0
	if float(b["prog"]) > m.p_prog: return 0.0                             # обгон состоялся: буст больше не нужен
	var vpl = maxf(m.ship.linear_velocity.length(), 500.0)
	return vpl * m.P("crash_overtake_gain")

func on_player_crash(power: float) -> void:                                # жёсткий удар игрока: ближайший сзади бот на том же пути обязан обогнать
	if not _bots_adapt_ok() or not m.racing or m.p_fin or m.p_dsq: return
	if power < m.P("crash_overtake_power"): return
	var ppath := int(m._tq3(m.ship.global_position.x, m.ship.global_position.z).z)
	var best: Dictionary = {}; var best_prog: float = -1e18
	for b in m.bots:
		if bool(b.get("fin", false)) or bool(b.get("dnf", false)): continue
		var gap: float = m.p_prog - float(b["prog"])
		if gap <= 0.0: continue                                            # бот впереди — не кандидат
		if int(b.get("path", 0)) != ppath: continue                        # тот же маршрут (вне развилок у всех путь 0)
		if float(b["prog"]) > best_prog: best_prog = float(b["prog"]); best = b
	if best.is_empty(): return
	best["overtake_until"] = float(Time.get_ticks_msec()) + m.P("crash_overtake_t") * 1000.0
	m._log_event("OVERTAKE_DOG %s power=%d" % [String(best.get("name", "")), int(power)])

func _bot_virtual(b: Dictionary, dt: float, pth: int) -> void:
	var rb: RigidBody3D = b["rb"]; var gn: Dictionary = b["g"]
	var cut = pth > 0 and pth <= m.branches.size()
	var sc = float((m.branches[pth - 1] as Dictionary)["sc"]) if cut else 1.0
	var v = maxf(float(b["v_ema"]), 300.0) * _rubber(b) * (0.8 if cut else 1.0)
	if _bots_adapt_ok() and m.racing and not m.p_fin and not m.p_dsq:                  # игрок оторвался дальше rubber_t секунд: бот едет почти с его скоростью, отрыв больше не растёт
		var vpl = maxf(m.ship.linear_velocity.length(), 500.0)
		if (m.p_prog - float(b["prog"])) > vpl * m.P("rubber_t"): v = maxf(v, vpl * m.P("rubber_floor"))
	var ovf2: float = _overtake_floor(b)
	if ovf2 > 0.0: v = maxf(v, ovf2)                                     # гарантированный обгон после жёсткого удара игрока
	b["v_virt"] = v
	var vs = float(b["vs"]) + v * dt / maxf(sc, 0.3)
	b["vs"] = vs
	var at: Array = m._track_at_p(vs, pth)
	var p2: Vector2 = at[0]; var tg: Vector2 = at[1]
	var lane = 0.0 if cut else clampf(float(b["lane_x"]), -600.0, 600.0)
	var px = p2.x - tg.y * lane; var pz = p2.y + tg.x * lane
	var alt = minf(maxf(float(b["hold"]), m.height(px, pz) + float(gn["clear_m"])), m.RIM_Y - 300.0)
	b["hold"] = alt
	rb.global_transform = Transform3D(Basis.looking_at(Vector3(tg.x, 0.0, tg.y), Vector3.UP), Vector3(px, alt, pz))
	rb.linear_velocity = Vector3(tg.x, 0.0, tg.y) * v; rb.angular_velocity = Vector3.ZERO

func _bot_halos(b: Dictionary, bi: int) -> void:                          # форсаж: тяга около максимума, старт («втопить») или догон игрока
	if not b.has("halos"): return
	var virt = bool(b.get("virt", false))
	var pw = 0.0
	if virt: pw = clampf((_rubber(b) - 1.12) * 3.0, 0.0, 1.0)
	else: pw = clampf((float(b.get("thr", 0.0)) - 0.9) / 0.1, 0.0, 1.0)
	pw = maxf(pw, _bot_launch(b, bi))
	for nm in b["halos"]:
		var h: MeshInstance3D = b["halos"][nm]
		if not is_instance_valid(h): continue
		h.set_instance_shader_parameter("pw", pw if (b["parts"] as Dictionary).has(nm) else 0.0)

func _apply_bots_interior(v: bool) -> void:
	for b in m.bots:
		for n in (b["rb"] as RigidBody3D).get_children():
			if n is MeshInstance3D and not n.is_queued_for_deletion():
				var nm = String(n.name)
				if nm.begins_with("SM_Cabin") or nm.begins_with("SM_Cargo") or nm.begins_with("SM_Corridor") or nm.begins_with("SM_Room"): n.visible = v

