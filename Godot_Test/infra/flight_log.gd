class_name FlightLog
extends RefCounted
## Телеметрия полёта: flight_log.csv (перезаписывается при каждом запуске),
## строка каждые 6 тиков физики и пометки F5/кнопка B.

var m
var f: FileAccess
var n := 0
var ev := ""
var t := 0.0

func _init(main) -> void:
	m = main

func is_open() -> bool: return f != null

func tick(dt: float) -> void:
	if f != null: t += dt

func open() -> void:
	if bool(m.log_disabled) or f != null or not bool(m.racing): return
	var log_path := ProjectSettings.globalize_path("res://flight_log.csv")
	print("[FLIGHT_LOG] target: ", log_path)
	f = FileAccess.open(log_path, FileAccess.WRITE)
	if f == null:
		push_error("[FLIGHT_LOG] Cannot open file: %s, error=%s" % [log_path, error_string(FileAccess.get_open_error())])
		return
	n = 0
	t = 0.0
	ev = ""
	print("[FLIGHT_LOG] opened for active race")
	f.store_line("# tuning " + JSON.stringify(m.tune.v) + " scheme=" + str(m.scheme) + " gravity=" + str(m.gravity_on))
	f.store_line("t,race_t_s,progress_m,race_length_m,remaining_m,integrated_distance_m,average_speed_mps,max_speed_seen_mps,altitude_agl_m,x,y,z,vx,vy,vz,speed,cos_tilt,bank_deg,pitch_deg,slip_deg,thr_cmd,thr,lift_in,lift_hold_s,li,t_lift_g,tmax_g,tmax_limit,boost_g,boost_cap_g,dump_g,inv,hold_alt,clear_ahead,gy_x,gy_y,gy_z,tr_x,tr_z,boost_in,lift_rem,main_rem,shunt_rem,parts,event,air_density_kg_m3,mach,cd,drag_n,dynamic_pressure_pa,local_vx_mps,local_vy_mps,local_vz_mps,drag_local_x_n,drag_local_y_n,drag_local_z_n,local_dvx_tick_mps,local_dvy_tick_mps,local_dvz_tick_mps,gravity_local_x_mps2,gravity_local_y_mps2,gravity_local_z_mps2,engine_force_local_x_n,engine_force_local_y_n,engine_force_local_z_n,assist_force_local_x_n,assist_force_local_y_n,assist_force_local_z_n")

func close(reason: String) -> void:
	if f == null: return
	f.store_line("# END " + reason + " race_t_s=" + str(snappedf(float(m.race_t), 0.01)) + " progress_m=" + str(int(m.p_prog)))
	f.flush()
	f.close()
	f = null
	ev = ""

func event(t_: String) -> void:
	if f == null: return
	ev += (";" if ev != "" else "") + t_

func write_row(ctrl: Dictionary) -> void:
	if f == null: return
	var bs: Basis = m.ship.global_transform.basis
	var p: Vector3 = m.ship.global_position; var v: Vector3 = m.ship.linear_velocity
	var clr: float = p.y - float(m.height(p.x, p.z))
	for tt in [0.5, 1.0, 2.0, 3.0]: clr = minf(clr, p.y + v.y * tt - float(m.height(p.x + v.x * tt, p.z + v.z * tt)))
	var gyv: Vector3 = ctrl["gyro"]; var trv: Vector3 = ctrl["tr"]
	var bank := rad_to_deg(asin(clampf(bs.x.y, -1.0, 1.0)))
	var pitch := rad_to_deg(asin(clampf(-bs.z.y, -1.0, 1.0)))
	var mg := float(m.ship_mass_kg) * float(m.G)
	var agl: float = p.y - float(m.height(p.x, p.z))
	var avg_speed := float(m.race_dist) / maxf(float(m.race_t), 0.001)
	var remaining := maxf(float(m.race_len) - float(m.p_prog), 0.0)
	var air: Dictionary = m.CARNIVAL_ATMOSPHERE.sample(p.y)
	var aero: Dictionary = m.CARNIVAL_AERODYNAMICS.evaluate_drag(m.ship, float(air["density_kg_m3"]), float(air["speed_of_sound_mps"]), Vector3.ZERO, m.AERO_PROFILE)
	var aero_local_v: Vector3 = aero["local_velocity_mps"]
	var aero_local_drag: Vector3 = aero["local_force_n"]
	var row := [snappedf(t, 0.01), snappedf(float(m.race_t), 0.01), int(m.p_prog), int(m.race_len), int(remaining), int(m.race_dist), int(avg_speed), int(m.p_max_v), int(agl), int(p.x), int(p.y), int(p.z), int(v.x), int(v.y), int(v.z), int(v.length()), snappedf(bs.y.y, 0.001), snappedf(bank, 0.1), snappedf(pitch, 0.1), snappedf(float(m._slip()), 0.1),
		snappedf(float(ctrl["thr"]), 0.001), snappedf(float(m.thr), 0.001), snappedf(float(ctrl["lift"]), 0.01), snappedf(float(m.lift_hold), 0.01), snappedf(float(m.dbg.get("li", 0.0)), 0.001),
		snappedf(float(m.dbg.get("t_lift", 0.0)) / mg, 0.01), snappedf(float(m.dbg.get("tmax", 0.0)) / mg, 0.01), m.dbg.get("limit", ""), snappedf(float(m.dbg.get("want", 0.0)) / mg, 0.01), snappedf(float(m.dbg.get("cap", 0.0)) / mg, 0.01),
		snappedf(float(m.dbg.get("dump", 0.0)) / mg, 0.01), int(m.dbg.get("inv", 0)), int(m.hold_alt), int(clr), snappedf(gyv.x, 0.01), snappedf(gyv.y, 0.01), snappedf(gyv.z, 0.01), snappedf(trv.x, 0.01), snappedf(trv.z, 0.01),
		snappedf(float(ctrl["boost"]), 0.01), snappedf(float(m._remaining("lift")), 0.01), snappedf(float(m._remaining("main")), 0.01), snappedf(float(m._remaining("shunt")), 0.01), m.parts.size(), ev,
		float(air["density_kg_m3"]), float(aero["mach"]), float(aero["cd"]), float(aero["force_n"].length()), float(aero["dynamic_pressure_pa"]),
		snappedf(aero_local_v.x, 0.01), snappedf(aero_local_v.y, 0.01), snappedf(aero_local_v.z, 0.01),
		snappedf(aero_local_drag.x, 1.0), snappedf(aero_local_drag.y, 1.0), snappedf(aero_local_drag.z, 1.0),
		snappedf(m.log_local_delta_velocity_tick.x, 0.001), snappedf(m.log_local_delta_velocity_tick.y, 0.001), snappedf(m.log_local_delta_velocity_tick.z, 0.001),
		snappedf(m.log_gravity_local_accel.x, 0.001), snappedf(m.log_gravity_local_accel.y, 0.001), snappedf(m.log_gravity_local_accel.z, 0.001),
		snappedf(m.log_engine_force_local.x, 1.0), snappedf(m.log_engine_force_local.y, 1.0), snappedf(m.log_engine_force_local.z, 1.0),
		snappedf(m.log_assist_force_local.x, 1.0), snappedf(m.log_assist_force_local.y, 1.0), snappedf(m.log_assist_force_local.z, 1.0)]
	f.store_line(",".join(PackedStringArray(row.map(func(x): return str(x)))))
	ev = ""
	n += 1
	if n % 40 == 0: f.flush()
