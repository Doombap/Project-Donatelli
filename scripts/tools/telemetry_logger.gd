class_name TelemetryLogger
extends Node

## Live Driving Telemetry + Visual Snapshot Recorder ([F9] Start/Stop).
## Writes 60 Hz CSV logs (full tire forces Fx/Fy/Fz, wheel omegas, caster assist,
## handbrake recovery state, yaw acceleration, understeer gradient) + synced
## 960x540 JPG frames + automatic handling-event timeline in summary.txt.

signal recording_changed(is_recording: bool, file_path: String)

const SAMPLE_INTERVAL := 1.0 / 60.0
const FRAME_INTERVAL := 0.45
const EVENT_COOLDOWN := 0.16
const LOG_DIR := "user://telemetry_logs"
const MAX_TIMELINE_EVENTS := 40

var is_recording: bool = false
var current_session_dir: String = ""
var current_file_path: String = ""
var sample_count: int = 0
var frame_count: int = 0

var _vehicle: VehicleController = null
var _file: FileAccess = null
var _elapsed: float = 0.0
var _accum: float = 0.0
var _frame_accum: float = 0.0
var _event_cd: float = 0.0
var _last_frame_name: String = ""
var _pending_event_reason: String = ""
var _prev_yaw_rate: float = 0.0
var _prev_hb_active: bool = false
var _last_timeline_s: float = -10.0
var _timeline: Array[String] = []
var _stats: Dictionary = {}
var _pending_tasks: Array[int] = []
var _pending_shift_quality: String = ""


func set_vehicle(vehicle: VehicleController) -> void:
	if is_recording and vehicle != _vehicle:
		stop_recording()
	_vehicle = vehicle


func toggle_recording() -> void:
	if is_recording:
		stop_recording()
	else:
		start_recording()


func start_recording() -> void:
	if _vehicle == null or not is_instance_valid(_vehicle):
		return
	_cleanup_old_sessions()
	var dt_str := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var preset_id := _vehicle.vehicle_preset if _vehicle.vehicle_preset != "" else "car"
	current_session_dir = "%s/%s_%s" % [LOG_DIR, preset_id, dt_str]
	DirAccess.make_dir_recursive_absolute(current_session_dir)
	current_file_path = "%s/telemetry.csv" % current_session_dir
	_file = FileAccess.open(current_file_path, FileAccess.WRITE)
	if _file == null:
		push_warning("TelemetryLogger: Failed to open %s" % current_file_path)
		return

	_file.store_line(
		"time_s,speed_kmh,v_fwd,v_lat,body_slip_deg,rpm,gear,shift_q,throttle,brake,clt_in,clt_eng,kick,boost,"
		+ "pad_src,pad_lx,pad_lt,pad_rt,steer_raw,steer_in,steer_deg,steer_fr_deg,steer_avg_deg,eff_max_steer_deg,caster_deg,pitch_deg,roll_deg,"
		+ "g_long,g_lat,yaw_rate_rads,yaw_acc_rads2,yaw_gain,us_deg,"
		+ "abs_act,tcs_act,hb_act,hb_state,speed_steer_en,tire_compound,"
		+ "comp_fl,comp_fr,comp_rl,comp_rr,svel_fl,svel_fr,svel_rl,svel_rr,"
		+ "fz_fl,fz_fr,fz_rl,fz_rr,fx_fl,fx_fr,fx_rl,fx_rr,fy_fl,fy_fr,fy_rl,fy_rr,"
		+ "om_fl,om_fr,om_rl,om_rr,"
		+ "sa_fl,sa_fr,sa_rl,sa_rr,sr_fl,sr_fr,sr_rl,sr_rr,"
		+ "grip_fl,grip_fr,grip_rl,grip_rr,temp_fl,temp_fr,temp_rl,temp_rr,"
		+ "ti_fl,to_fl,ti_fr,to_fr,ti_rl,to_rl,ti_rr,to_rr,tc_fl,tc_fr,tc_rl,tc_rr,"
		+ "psi_fl,psi_fr,psi_rl,psi_rr,btemp_fl,btemp_fr,btemp_rl,btemp_rr,bfade_fl,bfade_fr,"
		+ "mz_fl,mz_fr,arb_f,arb_r,aero_f,aero_r,dccd_f,oil_c,ic_c,clt_c,fuel_l,wear_fl,wear_fr,wear_rl,wear_rr,surface,lap_num,sector,cur_lap_s,best_lap_s,steer_sens,custom_curve,frame"
	)
	_elapsed = 0.0
	_accum = 0.0
	_frame_accum = FRAME_INTERVAL
	_event_cd = 0.0
	sample_count = 0
	frame_count = 0
	_last_frame_name = ""
	_pending_event_reason = "start"
	_prev_yaw_rate = 0.0
	_prev_hb_active = false
	_last_timeline_s = -10.0
	_pending_shift_quality = ""
	_timeline.clear()
	_stats = {
		"car": str(_vehicle.config.display_name) if _vehicle.config else preset_id,
		"tire_compound": _vehicle.get_tire_compound_name() if _vehicle.has_method("get_tire_compound_name") else "Street",
		"speed_steer_en": _vehicle.speed_steer_enabled,
		"steer_sens": _vehicle.input_mgr.steer_sensitivity if _vehicle.input_mgr != null else 1.0,
		"custom_curve": _vehicle.input_mgr.use_custom_speed_curve if _vehicle.input_mgr != null else false,
		"best_lap_s": -1.0,
		"max_speed_kmh": 0.0,
		"peak_lat_g": 0.0,
		"peak_long_g": 0.0,
		"peak_body_slip_deg": 0.0,
		"peak_yaw_rate": 0.0,
		"peak_yaw_acc": 0.0,
		"peak_caster_deg": 0.0,
		"max_steer_deg": 0.0,
		"corner_n": 0,
		"corner_us_sum": 0.0,
		"corner_glat_sum": 0.0,
		"us_gt5_rows": 0,
		"os_lt5_rows": 0,
		"asphalt_rows": 0,
		"offroad_rows": 0,
		"max_brake_temp_c": 0.0,
		"max_tire_temp_c": 0.0,
		"max_tire_psi": 0.0,
		"max_oil_c": 0.0,
		"max_clutch_c": 0.0,
		"max_ic_c": 0.0,
		"max_arb_n": 0.0,
		"bottom_outs": 0,
		"abs_rows": 0,
		"tcs_rows": 0,
		"hb_rows": 0,
		"kick_rows": 0,
		"shifts": {},
	}
	is_recording = true
	recording_changed.emit(true, ProjectSettings.globalize_path(current_session_dir))


func stop_recording() -> void:
	if not is_recording:
		_wait_pending_tasks()
		return
	is_recording = false
	_wait_pending_tasks()
	var saved := ProjectSettings.globalize_path(current_session_dir)
	if _file != null:
		_file.flush()
		_file.close()
		_file = null
	_write_summary()
	recording_changed.emit(false, saved)


func _wait_pending_tasks() -> void:
	for tid in _pending_tasks:
		WorkerThreadPool.wait_for_task_completion(tid)
	_pending_tasks.clear()


func _prune_completed_tasks() -> void:
	var still_running: Array[int] = []
	for tid in _pending_tasks:
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			still_running.append(tid)
	_pending_tasks = still_running


func _write_summary() -> void:
	if current_session_dir == "" or _stats.is_empty():
		return
	var sf := FileAccess.open("%s/summary.txt" % current_session_dir, FileAccess.WRITE)
	if sf == null:
		return
	var best_lap_s := float(_stats.get("best_lap_s", -1.0))
	var best_lap_txt := ("%.3fs" % best_lap_s) if best_lap_s > 0.0 else "--"
	sf.store_line("Session: %s | Tire: %s | SpeedSteer: %s | SteerSens: %.2f | CustomCurve: %s | BestLap: %s" % [
		_stats.get("car", ""),
		str(_stats.get("tire_compound", "Street")),
		"ON" if bool(_stats.get("speed_steer_en", true)) else "OFF",
		float(_stats.get("steer_sens", 1.0)),
		"ON" if bool(_stats.get("custom_curve", false)) else "OFF",
		best_lap_txt
	])
	sf.store_line("Duration: %.2fs | Rows: %d (60Hz) | Screenshots: %d | Asphalt=%d Offroad=%d" % [
		_elapsed, sample_count, frame_count, int(_stats.get("asphalt_rows", 0)), int(_stats.get("offroad_rows", 0))
	])
	var cn := maxi(int(_stats.get("corner_n", 0)), 1)
	sf.store_line("Cornering Balance: AvgUS=%+.2fd | AvgLatG=%.2fG | MaxSteer=%.1fd | US>5d=%d | OS<-5d=%d" % [
		float(_stats.get("corner_us_sum", 0.0)) / float(cn),
		float(_stats.get("corner_glat_sum", 0.0)) / float(cn),
		float(_stats.get("max_steer_deg", 0.0)),
		int(_stats.get("us_gt5_rows", 0)),
		int(_stats.get("os_lt5_rows", 0)),
	])
	sf.store_line("Max Speed: %.1f km/h | Peak LatG: %.2f | Peak LongG: %.2f | Peak BodySlip: %.1f deg" % [
		float(_stats["max_speed_kmh"]), float(_stats["peak_lat_g"]),
		float(_stats["peak_long_g"]), float(_stats["peak_body_slip_deg"])
	])
	sf.store_line("Peak YawRate: %.2f rad/s | Peak YawAcc: %.2f rad/s2 | Peak CasterAssist: %.1f deg" % [
		float(_stats["peak_yaw_rate"]), float(_stats["peak_yaw_acc"]), float(_stats["peak_caster_deg"])
	])
	sf.store_line("Max BrakeTemp: %.0f C | Max TireTemp: %.1f C | Max TirePSI: %.2f" % [
		float(_stats["max_brake_temp_c"]), float(_stats["max_tire_temp_c"]), float(_stats["max_tire_psi"])
	])
	sf.store_line("Max Oil: %.1f C | Max Clutch: %.1f C | Max IC: %.1f C | Peak ARB: %.0f N" % [
		float(_stats["max_oil_c"]), float(_stats["max_clutch_c"]),
		float(_stats["max_ic_c"]), float(_stats["max_arb_n"])
	])
	sf.store_line("Events: BottomOuts=%d | ABS=%d | TCS=%d | Handbrake=%d | ClutchKick=%d | Shifts=%s" % [
		int(_stats["bottom_outs"]), int(_stats["abs_rows"]),
		int(_stats["tcs_rows"]), int(_stats["hb_rows"]),
		int(_stats["kick_rows"]), str(_stats["shifts"])
	])
	if not _timeline.is_empty():
		sf.store_line("")
		sf.store_line("=== HANDLING TIMELINE ===")
		for line in _timeline:
			sf.store_line(line)
	sf.close()


func _exit_tree() -> void:
	stop_recording()


func _cleanup_old_sessions() -> void:
	_wait_pending_tasks()
	var dir := DirAccess.open(LOG_DIR)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != ".." and entry != "live_snapshots":
			var full := "%s/%s" % [LOG_DIR, entry]
			if dir.current_is_dir():
				_remove_dir_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		entry = dir.get_next()
	dir.list_dir_end()


static func _remove_dir_recursive(path: String) -> void:
	var sub := DirAccess.open(path)
	if sub != null:
		sub.list_dir_begin()
		var f := sub.get_next()
		while f != "":
			if f != "." and f != "..":
				var fp := "%s/%s" % [path, f]
				if sub.current_is_dir():
					_remove_dir_recursive(fp)
				else:
					DirAccess.remove_absolute(fp)
			f = sub.get_next()
		sub.list_dir_end()
	DirAccess.remove_absolute(path)


func _process(dt: float) -> void:
	if not is_recording or _vehicle == null or not is_instance_valid(_vehicle):
		return
	if DisplayServer.get_name() == "headless":
		return
	_frame_accum += dt
	_event_cd = maxf(0.0, _event_cd - dt)
	if _frame_accum >= FRAME_INTERVAL or (_pending_event_reason != "" and _event_cd <= 0.0):
		_frame_accum = 0.0
		_event_cd = EVENT_COOLDOWN
		var reason := _pending_event_reason if _pending_event_reason != "" else "tick"
		_pending_event_reason = ""
		_capture_frame(reason)


func _capture_frame(reason: String) -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var tex := vp.get_texture()
	if tex == null:
		return
	var img := tex.get_image()
	if img == null or img.is_empty():
		return

	frame_count += 1
	var fname := "f%04d_%06.2fs_%s.jpg" % [frame_count, _elapsed, reason]
	_last_frame_name = fname
	var abs_path := ProjectSettings.globalize_path("%s/%s" % [current_session_dir, fname])
	_prune_completed_tasks()
	var tid := WorkerThreadPool.add_task(func() -> void:
		if img.get_width() > 960:
			var aspect := float(img.get_height()) / maxf(float(img.get_width()), 1.0)
			img.resize(960, int(round(960.0 * aspect)), Image.INTERPOLATE_BILINEAR)
		img.save_jpg(abs_path, 0.82)
	)
	_pending_tasks.append(tid)


func _log_timeline(tag: String, spd: float, slip_deg: float, yaw_r: float, yaw_a: float, caster_deg: float, hb_st: float, us_deg: float) -> void:
	if _timeline.size() >= MAX_TIMELINE_EVENTS:
		return
	if (_elapsed - _last_timeline_s) < 0.35 and tag != "HB_PULL" and tag != "HB_REL":
		return
	_last_timeline_s = _elapsed
	_timeline.append("t=%06.2fs | %-8s | spd=%5.1f | slip=%+5.1fd | yaw=%+5.2f (acc=%+5.1f) | caster=%+4.1fd | hb=%.2f | US=%+4.1fd | %s" % [
		_elapsed, tag, spd, slip_deg, yaw_r, yaw_a, caster_deg, hb_st, us_deg, _last_frame_name
	])


func _physics_process(dt: float) -> void:
	if not is_recording:
		return
	if _file == null or _vehicle == null or not is_instance_valid(_vehicle):
		stop_recording()
		return
	_elapsed += dt
	if _vehicle.drivetrain != null and _vehicle.drivetrain.shift_finish_event:
		if _pending_event_reason == "" and _event_cd <= 0.0:
			_pending_event_reason = "shift"
		if _vehicle.drivetrain.last_shift_quality != "":
			_pending_shift_quality = _vehicle.drivetrain.last_shift_quality
	_accum += dt
	if _accum < SAMPLE_INTERVAL - 0.0005:
		return
	var sample_dt := _accum
	_accum = maxf(0.0, _accum - SAMPLE_INTERVAL)

	var tel := _vehicle.get_telemetry()
	var ws: Array = tel.get("wheels", [])
	if ws.size() < 4:
		return

	var local_vel := _vehicle.global_transform.basis.inverse() * _vehicle.linear_velocity
	var v_fwd := -local_vel.z
	var v_lat := local_vel.x
	var speed_kmh := float(tel.get("speed_kmh", 0.0))
	var body_slip_deg := rad_to_deg(atan2(v_lat, maxf(absf(v_fwd), 1.5))) if _vehicle.linear_velocity.length() > 1.5 else 0.0
	var pitch_deg := rad_to_deg(asin(clampf((-_vehicle.global_transform.basis.z).y, -1.0, 1.0)))
	var roll_deg := rad_to_deg(asin(clampf(_vehicle.global_transform.basis.x.y, -1.0, 1.0)))
	var steer_deg := rad_to_deg(_vehicle.wheels[0].steer_angle) if _vehicle.wheels.size() > 0 else 0.0
	var steer_fr_deg := rad_to_deg(_vehicle.wheels[1].steer_angle) if _vehicle.wheels.size() > 1 else steer_deg
	var steer_avg_deg := (steer_deg + steer_fr_deg) * 0.5
	var eff_max_steer_deg := float(tel.get("eff_max_steer_deg", 34.0))
	var caster_deg := rad_to_deg(_vehicle._caster_steer_rad)
	var yaw_rate := _vehicle.angular_velocity.y
	var yaw_acc := (yaw_rate - _prev_yaw_rate) / maxf(sample_dt, 0.004)
	var yaw_gain := rad_to_deg(absf(yaw_rate)) / maxf(absf(steer_avg_deg), 0.5) if absf(steer_avg_deg) > 1.0 else 0.0
	_prev_yaw_rate = yaw_rate

	var g_lat := float(tel.get("g_lat", 0.0))
	var brk := float(tel.get("brake", 0.0))
	var clt_in := float(tel.get("clutch", 0.0))
	var hb_act := bool(tel.get("handbrake", false))
	var hb_state := _vehicle._handbrake_state

	# Understeer gradient: positive = front sliding more (understeer), negative = rear sliding more (oversteer)
	var avg_front_sa := (absf(float(ws[0]["slip_angle_deg"])) + absf(float(ws[1]["slip_angle_deg"]))) * 0.5
	var avg_rear_sa := (absf(float(ws[2]["slip_angle_deg"])) + absf(float(ws[3]["slip_angle_deg"]))) * 0.5
	var us_deg := avg_front_sa - avg_rear_sa

	# Read raw gamepad state directly from active input manager / joypad
	var pad_src := "KB"
	var pad_lx := 0.0
	var pad_lt := 0.0
	var pad_rt := 0.0
	var steer_raw := float(tel.get("steer", 0.0))
	if _vehicle.input_mgr != null:
		var src_str := _vehicle.input_mgr.active_input_source
		pad_src = "PAD" if src_str == "Gamepad" else ("MOUSE" if src_str == "Mouse" else "KB")
		steer_raw = _vehicle.input_mgr.raw_steering
		var pid := _vehicle.input_mgr.active_device_id
		if pid >= 0:
			pad_lx = Input.get_joy_axis(pid, JOY_AXIS_LEFT_X)
			pad_lt = Input.get_joy_axis(pid, JOY_AXIS_TRIGGER_LEFT)
			pad_rt = Input.get_joy_axis(pid, JOY_AXIS_TRIGGER_RIGHT)

	# Detect handbrake pull/release transitions & handling anomalies for timeline
	if hb_act and not _prev_hb_active:
		_log_timeline("HB_PULL", speed_kmh, body_slip_deg, yaw_rate, yaw_acc, caster_deg, hb_state, us_deg)
	elif not hb_act and _prev_hb_active:
		_log_timeline("HB_REL", speed_kmh, body_slip_deg, yaw_rate, yaw_acc, caster_deg, hb_state, us_deg)
	_prev_hb_active = hb_act

	if speed_kmh > 15.0:
		if absf(yaw_acc) > 6.5:
			_log_timeline("SNAP_YAW", speed_kmh, body_slip_deg, yaw_rate, yaw_acc, caster_deg, hb_state, us_deg)
		elif absf(body_slip_deg) > 28.0:
			_log_timeline("SPIN", speed_kmh, body_slip_deg, yaw_rate, yaw_acc, caster_deg, hb_state, us_deg)
		elif us_deg > 7.5 and absf(g_lat) > 0.45:
			_log_timeline("UNDERSTR", speed_kmh, body_slip_deg, yaw_rate, yaw_acc, caster_deg, hb_state, us_deg)

	# Flag key driving events for fast visual snapshot capture
	if _pending_event_reason == "" and _event_cd <= 0.0:
		var grounded_cnt := 0
		for w in _vehicle.wheels:
			if w.is_grounded:
				grounded_cnt += 1
		var max_comp := maxf(maxf(float(ws[0]["comp_pct"]), float(ws[1]["comp_pct"])), maxf(float(ws[2]["comp_pct"]), float(ws[3]["comp_pct"])))
		var max_sa := maxf(maxf(absf(float(ws[0]["slip_angle_deg"])), absf(float(ws[1]["slip_angle_deg"]))), maxf(absf(float(ws[2]["slip_angle_deg"])), absf(float(ws[3]["slip_angle_deg"]))))
		if grounded_cnt < 3:
			_pending_event_reason = "air"
		elif hb_act or hb_state > 0.20:
			_pending_event_reason = "hb"
		elif absf(body_slip_deg) > 22.0 or absf(yaw_acc) > 6.0:
			_pending_event_reason = "spin"
		elif max_comp >= 0.96:
			_pending_event_reason = "bump"
		elif bool(tel.get("abs_active", false)):
			_pending_event_reason = "abs"
		elif clt_in > 0.35 or (_vehicle.drivetrain != null and _vehicle.drivetrain.clutch_kick_boost > 0.12):
			_pending_event_reason = "clutch"
		elif brk > 0.50:
			_pending_event_reason = "brake"
		elif absf(g_lat) > 0.38 or max_sa > 10.0:
			_pending_event_reason = "corner"

	var w0 := _vehicle.wheels[0]
	var w1 := _vehicle.wheels[1]
	var w2 := _vehicle.wheels[2]
	var w3 := _vehicle.wheels[3]

	var row := "%.3f,%.2f,%.2f,%.2f,%.2f,%.0f,%s,%s,%.3f,%.3f,%.3f,%.3f,%.3f,%.2f," % [
		_elapsed,
		speed_kmh,
		v_fwd,
		v_lat,
		body_slip_deg,
		float(tel.get("rpm", 0.0)),
		str(tel.get("gear", "1")),
		str(tel.get("shift_quality", "")),
		float(tel.get("throttle", 0.0)),
		brk,
		clt_in,
		float(tel.get("clutch_eng", 1.0)),
		_vehicle.drivetrain.clutch_kick_boost if _vehicle.drivetrain != null else 0.0,
		float(tel.get("boost_bar", 0.0)),
	]
	row += "%s,%.3f,%.3f,%.3f,%.3f,%.3f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.3f,%.3f,%.3f,%.2f,%.2f,%.2f," % [
		pad_src,
		pad_lx,
		pad_lt,
		pad_rt,
		steer_raw,
		float(tel.get("steer", 0.0)),
		steer_deg,
		steer_fr_deg,
		steer_avg_deg,
		eff_max_steer_deg,
		caster_deg,
		pitch_deg,
		roll_deg,
		float(tel.get("g_long", 0.0)),
		g_lat,
		yaw_rate,
		yaw_acc,
		yaw_gain,
		us_deg,
	]
	row += "%d,%d,%d,%.3f,%d,%s," % [
		1 if bool(tel.get("abs_active", false)) else 0,
		1 if bool(tel.get("tcs_active", false)) else 0,
		1 if hb_act else 0,
		hb_state,
		1 if _vehicle.speed_steer_enabled else 0,
		str(tel.get("tire_compound", "Street")),
	]
	row += "%.3f,%.3f,%.3f,%.3f," % [float(ws[0]["comp_pct"]), float(ws[1]["comp_pct"]), float(ws[2]["comp_pct"]), float(ws[3]["comp_pct"])]
	row += "%.3f,%.3f,%.3f,%.3f," % [w0.compression_vel, w1.compression_vel, w2.compression_vel, w3.compression_vel]
	row += "%.0f,%.0f,%.0f,%.0f," % [float(ws[0]["fz"]), float(ws[1]["fz"]), float(ws[2]["fz"]), float(ws[3]["fz"])]
	row += "%.0f,%.0f,%.0f,%.0f," % [w0.last_tire_output.force_long, w1.last_tire_output.force_long, w2.last_tire_output.force_long, w3.last_tire_output.force_long]
	row += "%.0f,%.0f,%.0f,%.0f," % [w0.last_tire_output.force_lat, w1.last_tire_output.force_lat, w2.last_tire_output.force_lat, w3.last_tire_output.force_lat]
	row += "%.1f,%.1f,%.1f,%.1f," % [w0.angular_velocity, w1.angular_velocity, w2.angular_velocity, w3.angular_velocity]
	row += "%.2f,%.2f,%.2f,%.2f," % [float(ws[0]["slip_angle_deg"]), float(ws[1]["slip_angle_deg"]), float(ws[2]["slip_angle_deg"]), float(ws[3]["slip_angle_deg"])]
	row += "%.3f,%.3f,%.3f,%.3f," % [float(ws[0]["slip_ratio"]), float(ws[1]["slip_ratio"]), float(ws[2]["slip_ratio"]), float(ws[3]["slip_ratio"])]
	row += "%.3f,%.3f,%.3f,%.3f," % [float(ws[0]["grip_util"]), float(ws[1]["grip_util"]), float(ws[2]["grip_util"]), float(ws[3]["grip_util"])]
	row += "%.1f,%.1f,%.1f,%.1f," % [
		float(ws[0].get("temp_c", 55.0)),
		float(ws[1].get("temp_c", 55.0)),
		float(ws[2].get("temp_c", 55.0)),
		float(ws[3].get("temp_c", 55.0)),
	]
	row += "%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f," % [
		float(ws[0].get("temp_i", 55.0)), float(ws[0].get("temp_o", 55.0)),
		float(ws[1].get("temp_i", 55.0)), float(ws[1].get("temp_o", 55.0)),
		float(ws[2].get("temp_i", 55.0)), float(ws[2].get("temp_o", 55.0)),
		float(ws[3].get("temp_i", 55.0)), float(ws[3].get("temp_o", 55.0)),
		float(ws[0].get("temp_core", 52.0)), float(ws[1].get("temp_core", 52.0)),
		float(ws[2].get("temp_core", 52.0)), float(ws[3].get("temp_core", 52.0)),
	]
	row += "%.2f,%.2f,%.2f,%.2f,%.0f,%.0f,%.0f,%.0f,%.2f,%.2f," % [
		float(ws[0].get("psi", 32.0)), float(ws[1].get("psi", 32.0)),
		float(ws[2].get("psi", 32.0)), float(ws[3].get("psi", 32.0)),
		float(ws[0].get("brake_temp_c", 140.0)), float(ws[1].get("brake_temp_c", 140.0)),
		float(ws[2].get("brake_temp_c", 140.0)), float(ws[3].get("brake_temp_c", 140.0)),
		float(ws[0].get("brake_fade", 1.0)), float(ws[1].get("brake_fade", 1.0)),
	]
	var lap_info := _get_lap_timer_info()
	var s_sens := _vehicle.input_mgr.steer_sensitivity if _vehicle.input_mgr != null else 1.0
	var s_custom := 1 if (_vehicle.input_mgr != null and _vehicle.input_mgr.use_custom_speed_curve) else 0
	row += "%.1f,%.1f,%.0f,%.0f,%.0f,%.0f,%.2f,%.1f,%.1f,%.1f,%.2f,%.1f,%.1f,%.1f,%.1f,%s,%d,%d,%.3f,%.3f,%.2f,%d,%s" % [
		float(ws[0].get("mz", 0.0)), float(ws[1].get("mz", 0.0)),
		float(tel.get("arb_front_n", 0.0)), float(tel.get("arb_rear_n", 0.0)),
		float(tel.get("aero_front_n", 0.0)), float(tel.get("aero_rear_n", 0.0)),
		float(tel.get("dccd_front", 0.35)),
		float(tel.get("oil_temp_c", 82.0)),
		float(tel.get("ic_temp_c", 35.0)),
		float(tel.get("clutch_temp_c", 55.0)),
		float(tel.get("fuel_l", 35.0)),
		float(ws[0].get("wear_pct", 100.0)),
		float(ws[1].get("wear_pct", 100.0)),
		float(ws[2].get("wear_pct", 100.0)),
		float(ws[3].get("wear_pct", 100.0)),
		str(tel.get("surface", "dry_asphalt")),
		int(lap_info["lap_num"]),
		int(lap_info["sector"]),
		float(lap_info["cur_lap_s"]),
		float(lap_info["best_lap_s"]),
		s_sens,
		s_custom,
		_last_frame_name,
	]

	_file.store_line(row)
	sample_count += 1
	_stats["steer_sens"] = s_sens
	_stats["custom_curve"] = (s_custom == 1)
	var b_lap := float(lap_info["best_lap_s"])
	if b_lap > 0.0 and (float(_stats.get("best_lap_s", -1.0)) < 0.0 or b_lap < float(_stats.get("best_lap_s", -1.0))):
		_stats["best_lap_s"] = b_lap

	# Track live session summary metrics
	_stats["max_speed_kmh"] = maxf(float(_stats["max_speed_kmh"]), speed_kmh)
	_stats["peak_lat_g"] = maxf(float(_stats["peak_lat_g"]), absf(g_lat))
	_stats["peak_long_g"] = maxf(float(_stats["peak_long_g"]), absf(float(tel.get("g_long", 0.0))))
	_stats["peak_body_slip_deg"] = maxf(float(_stats["peak_body_slip_deg"]), absf(body_slip_deg))
	_stats["peak_yaw_rate"] = maxf(float(_stats["peak_yaw_rate"]), absf(yaw_rate))
	_stats["peak_yaw_acc"] = maxf(float(_stats["peak_yaw_acc"]), absf(yaw_acc))
	_stats["peak_caster_deg"] = maxf(float(_stats["peak_caster_deg"]), absf(caster_deg))
	_stats["max_steer_deg"] = maxf(float(_stats["max_steer_deg"]), absf(steer_avg_deg))
	_stats["tire_compound"] = str(tel.get("tire_compound", "Street"))
	_stats["speed_steer_en"] = _vehicle.speed_steer_enabled
	var cur_surf := str(tel.get("surface", "dry_asphalt"))
	if cur_surf == "dry_asphalt":
		_stats["asphalt_rows"] = int(_stats["asphalt_rows"]) + 1
	else:
		_stats["offroad_rows"] = int(_stats["offroad_rows"]) + 1
	if speed_kmh > 30.0 and absf(steer_avg_deg) > 3.0 and absf(g_lat) < 2.5:
		_stats["corner_n"] = int(_stats["corner_n"]) + 1
		_stats["corner_us_sum"] = float(_stats["corner_us_sum"]) + us_deg
		_stats["corner_glat_sum"] = float(_stats["corner_glat_sum"]) + absf(g_lat)
		if us_deg > 5.0:
			_stats["us_gt5_rows"] = int(_stats["us_gt5_rows"]) + 1
		elif us_deg < -5.0:
			_stats["os_lt5_rows"] = int(_stats["os_lt5_rows"]) + 1
	_stats["max_oil_c"] = maxf(float(_stats["max_oil_c"]), float(tel.get("oil_temp_c", 82.0)))
	_stats["max_clutch_c"] = maxf(float(_stats["max_clutch_c"]), float(tel.get("clutch_temp_c", 55.0)))
	_stats["max_ic_c"] = maxf(float(_stats["max_ic_c"]), float(tel.get("ic_temp_c", 35.0)))
	_stats["max_arb_n"] = maxf(float(_stats["max_arb_n"]), maxf(absf(float(tel.get("arb_front_n", 0.0))), absf(float(tel.get("arb_rear_n", 0.0)))))
	if bool(tel.get("abs_active", false)):
		_stats["abs_rows"] = int(_stats["abs_rows"]) + 1
	if bool(tel.get("tcs_active", false)):
		_stats["tcs_rows"] = int(_stats["tcs_rows"]) + 1
	if hb_act:
		_stats["hb_rows"] = int(_stats["hb_rows"]) + 1
	if _vehicle.drivetrain != null and _vehicle.drivetrain.clutch_kick_boost > 0.05:
		_stats["kick_rows"] = int(_stats["kick_rows"]) + 1
	if _pending_shift_quality != "":
		var sh: Dictionary = _stats["shifts"]
		sh[_pending_shift_quality] = int(sh.get(_pending_shift_quality, 0)) + 1
		_pending_shift_quality = ""
	var any_bottom := false
	for wi in range(4):
		var wd: Dictionary = ws[wi]
		_stats["max_brake_temp_c"] = maxf(float(_stats["max_brake_temp_c"]), float(wd.get("brake_temp_c", 140.0)))
		_stats["max_tire_temp_c"] = maxf(float(_stats["max_tire_temp_c"]), float(wd.get("temp_c", 55.0)))
		_stats["max_tire_psi"] = maxf(float(_stats["max_tire_psi"]), float(wd.get("psi", 32.0)))
		if float(wd.get("comp_pct", 0.0)) >= 0.98:
			any_bottom = true
	if any_bottom:
		_stats["bottom_outs"] = int(_stats["bottom_outs"]) + 1


func _get_lap_timer_info() -> Dictionary:
	var out := {"lap_num": 0, "sector": 0, "cur_lap_s": 0.0, "best_lap_s": -1.0}
	if _vehicle == null or _vehicle.get_tree() == null:
		return out
	var scene_root := _vehicle.get_tree().current_scene
	if scene_root == null:
		return out
	var builder := scene_root.get_node_or_null("TsukubaTrackBuilder")
	if builder == null:
		return out
	out["lap_num"] = int(builder.get("_lap_number"))
	out["sector"] = int(builder.get("_sector_idx"))
	out["cur_lap_s"] = float(builder.get("_cur_lap_time"))
	out["best_lap_s"] = float(builder.get("_best_lap_time"))
	return out
