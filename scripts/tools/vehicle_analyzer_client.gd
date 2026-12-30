class_name VehicleAnalyzerClient
extends Node

## Live bridge client connecting Godot's active VehicleController to the Rust
## `VehicleAnalyzerBridge` GDExtension (120 Hz ring buffer, background `.vtel` writer,
## rolling pathology detection, and localhost HTTP/JSON server on 127.0.0.1:47291).
##
## IMPORTANT: Keep the 64-float packing table below in EXACT sync with
## `crates/analyzer_core/src/schema.rs`:
##  0: t (s)                1: speed_kmh           2: v_fwd (m/s)         3: v_lat (m/s)
##  4: body_slip_deg        5: pos_x (m)           6: pos_y (m)           7: pos_z (m)
##  8: pitch_deg            9: roll_deg           10: g_long (G)         11: g_lat (G)
## 12: g_lat_kin (G)       13: yaw_rate (rad/s)   14: yaw_acc (rad/s^2)  15: throttle (0..1)
## 16: brake (0..1)        17: handbrake (0..1)   18: steer_cmd (-1..1)  19: steer_in (-1..1)
## 20: steer_fl_deg        21: steer_fr_deg       22: caster_deg         23: rpm
## 24: gear_num (-1=R,0=N) 25: flags (bitfield)   26: us_deg             27: wheel_radius_f (m)
## 28: wheel_radius_r (m)
## 29..33: comp_pct   [FL, FR, RL, RR] (0..1)
## 33..37: comp_vel   [FL, FR, RL, RR] (m/s)
## 37..41: fz         [FL, FR, RL, RR] (N)
## 41..45: fx         [FL, FR, RL, RR] (N)
## 45..49: fy         [FL, FR, RL, RR] (N)
## 49..53: omega      [FL, FR, RL, RR] (rad/s)
## 53..57: slip_angle [FL, FR, RL, RR] (deg)
## 57..61: slip_ratio [FL, FR, RL, RR]
## 61: drive_torque_front_avg (Nm)  62: drive_torque_rear_avg (Nm)  63: brake_torque_avg (Nm)

const FRAME_FLOATS := 64
const DEFAULT_PORT := 47291

const FLAG_ABS := 1 << 0
const FLAG_TCS := 1 << 1
const FLAG_ESC := 1 << 2
const FLAG_HANDBRAKE := 1 << 3
const FLAG_GROUNDED_FL := 1 << 4
const FLAG_HAS_DRIVE_TORQUE := 1 << 8
const FLAG_HAS_FX_FY := 1 << 9
const FLAG_HAS_GROUNDED := 1 << 10

var bridge: Node = null
var gizmo: Node3D = null
var _vehicle: VehicleController = null
var _packed := PackedFloat32Array()
var _elapsed: float = 0.0
var _prev_yaw_rate: float = 0.0
var _hz: int = 120
var _snapshot_in_progress: bool = false
var _snapshot_counter: int = 0


func _ready() -> void:
	_packed.resize(FRAME_FLOATS)
	_hz = int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))

	if ClassDB.class_exists("VehicleAnalyzerBridge") and ClassDB.can_instantiate("VehicleAnalyzerBridge"):
		bridge = ClassDB.instantiate("VehicleAnalyzerBridge")
		bridge.name = "VehicleAnalyzerBridge"
		add_child(bridge)
		if DisplayServer.get_name() != "headless":
			bridge.call("start_server", DEFAULT_PORT)
	else:
		push_warning("VehicleAnalyzerClient: VehicleAnalyzerBridge GDExtension not loaded (build addons/vehicle_analyzer/bin/vehicle_analyzer.dll).")


func _exit_tree() -> void:
	stop_recording()
	if bridge != null and is_instance_valid(bridge) and bridge.has_method("stop_server"):
		bridge.call("stop_server")


func set_vehicle(vehicle: VehicleController) -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		stop_recording()
	_vehicle = vehicle
	_elapsed = 0.0
	_prev_yaw_rate = 0.0
	if bridge != null and vehicle != null and is_instance_valid(vehicle):
		var preset := vehicle.vehicle_preset if vehicle.vehicle_preset != "" else "car"
		var vname := str(vehicle.config.display_name) if vehicle.config != null else preset
		bridge.call("set_vehicle_meta", preset, vname, _hz, "live")
	if gizmo != null and is_instance_valid(gizmo):
		gizmo.set_vehicle(vehicle)


func start_recording(vtel_path: String) -> bool:
	if bridge == null:
		return false
	return bool(bridge.call("start_recording", vtel_path))


func stop_recording() -> void:
	if bridge != null:
		bridge.call("stop_recording")


func _physics_process(dt: float) -> void:
	if bridge == null or _vehicle == null or not is_instance_valid(_vehicle):
		return
	if _vehicle.wheels.size() < 4:
		return
	_elapsed += dt
	_pack_vehicle_sample(dt)
	bridge.call("push_sample_packed", _packed)


func _process(_dt: float) -> void:
	if bridge == null:
		return
	var raw: String = str(bridge.call("poll_command_json"))
	while raw != "":
		_handle_command(raw)
		raw = str(bridge.call("poll_command_json"))


func _pack_vehicle_sample(dt: float) -> void:
	var v := _vehicle
	var lv := v.global_transform.basis.inverse() * v.linear_velocity
	var v_fwd := -lv.z
	var v_lat := lv.x
	var spd_mps := v.linear_velocity.length()
	var spd_kmh := spd_mps * 3.6
	var body_slip_deg := rad_to_deg(atan2(v_lat, maxf(absf(v_fwd), 0.5))) if spd_mps > 0.8 else 0.0
	var pitch_deg := rad_to_deg(asin(clampf((-v.global_transform.basis.z).y, -1.0, 1.0)))
	var roll_deg := rad_to_deg(asin(clampf(v.global_transform.basis.x.y, -1.0, 1.0)))
	var yr := v.angular_velocity.y
	var ya := (yr - _prev_yaw_rate) / maxf(dt, 0.001)
	_prev_yaw_rate = yr

	var g_long := -v.local_accel.z / 9.81
	var g_lat := v.local_accel.x / 9.81
	var g_lat_kin := (spd_mps * yr) / 9.81

	var ws := v.wheels
	var sa0 := rad_to_deg(ws[0].last_tire_output.slip_angle)
	var sa1 := rad_to_deg(ws[1].last_tire_output.slip_angle)
	var sa2 := rad_to_deg(ws[2].last_tire_output.slip_angle)
	var sa3 := rad_to_deg(ws[3].last_tire_output.slip_angle)
	var us_deg := ((absf(sa0) + absf(sa1)) * 0.5) - ((absf(sa2) + absf(sa3)) * 0.5)

	var gear_num := 0.0
	if v.drivetrain != null:
		gear_num = float(v.drivetrain.gear)

	var flags := FLAG_HAS_DRIVE_TORQUE | FLAG_HAS_FX_FY | FLAG_HAS_GROUNDED
	if v.abs_active:
		flags |= FLAG_ABS
	if v.tcs_active:
		flags |= FLAG_TCS
	if v.esc_active:
		flags |= FLAG_ESC
	if v.handbrake_active:
		flags |= FLAG_HANDBRAKE
	for wi in range(4):
		if ws[wi].is_grounded:
			flags |= (FLAG_GROUNDED_FL << wi)

	_packed[0] = _elapsed
	_packed[1] = spd_kmh
	_packed[2] = v_fwd
	_packed[3] = v_lat
	_packed[4] = body_slip_deg
	_packed[5] = v.global_position.x
	_packed[6] = v.global_position.y
	_packed[7] = v.global_position.z
	_packed[8] = pitch_deg
	_packed[9] = roll_deg
	_packed[10] = g_long
	_packed[11] = g_lat
	_packed[12] = g_lat_kin
	_packed[13] = yr
	_packed[14] = ya
	_packed[15] = v.input_throttle
	_packed[16] = v.input_brake
	_packed[17] = v.input_handbrake
	_packed[18] = v.input_mgr.raw_steering if v.input_mgr != null else v.input_steer
	_packed[19] = v.input_steer
	_packed[20] = rad_to_deg(ws[0].steer_angle)
	_packed[21] = rad_to_deg(ws[1].steer_angle)
	_packed[22] = rad_to_deg(v._caster_steer_rad)
	_packed[23] = v.drivetrain.rpm if v.drivetrain != null else 0.0
	_packed[24] = gear_num
	_packed[25] = float(flags)
	_packed[26] = us_deg
	_packed[27] = ws[0].radius
	_packed[28] = ws[2].radius

	for wi in range(4):
		var w := ws[wi]
		_packed[29 + wi] = w.compression / maxf(w.max_travel, 0.01)
		_packed[33 + wi] = w.compression_vel
		_packed[37 + wi] = w.normal_load
		_packed[41 + wi] = w.last_tire_output.force_long
		_packed[45 + wi] = w.last_tire_output.force_lat
		_packed[49 + wi] = w.angular_velocity
		_packed[57 + wi] = w.last_tire_output.slip_ratio

	_packed[53] = sa0
	_packed[54] = sa1
	_packed[55] = sa2
	_packed[56] = sa3
	_packed[61] = (ws[0].last_drive_torque + ws[1].last_drive_torque) * 0.5
	_packed[62] = (ws[2].last_drive_torque + ws[3].last_drive_torque) * 0.5
	_packed[63] = (ws[0].last_brake_torque + ws[1].last_brake_torque + ws[2].last_brake_torque + ws[3].last_brake_torque) * 0.25


func _handle_command(raw_json: String) -> void:
	var parsed = JSON.parse_string(raw_json)
	if not (parsed is Dictionary):
		return
	var cmd: Dictionary = parsed
	var action := str(cmd.get("action", "")).to_lower()
	match action:
		"toggle_gizmo":
			if gizmo != null and is_instance_valid(gizmo):
				gizmo.toggle()
		"reload_config":
			if _vehicle != null and is_instance_valid(_vehicle):
				_vehicle.hot_reload_config()
		"reset_car":
			if _vehicle != null and is_instance_valid(_vehicle):
				_vehicle.reset_upright()
		"snapshot":
			var with_gizmo := bool(cmd.get("with_gizmo", true))
			_capture_live_snapshot(with_gizmo)
		"override":
			var params = cmd.get("params", {})
			if params is Dictionary and _vehicle != null and is_instance_valid(_vehicle):
				_apply_live_override(params)


func _capture_live_snapshot(with_gizmo: bool) -> void:
	if DisplayServer.get_name() == "headless" or _snapshot_in_progress or not is_inside_tree():
		return
	_snapshot_in_progress = true
	var prev_gizmo := false
	if with_gizmo and gizmo != null and is_instance_valid(gizmo):
		prev_gizmo = gizmo.enabled
		gizmo.set_enabled(true)
	await get_tree().process_frame
	if not is_inside_tree():
		_snapshot_in_progress = false
		return
	await get_tree().process_frame
	if not is_inside_tree():
		_snapshot_in_progress = false
		return
	var vp := get_viewport()
	if vp != null and vp.get_texture() != null:
		var img := vp.get_texture().get_image()
		if img != null and not img.is_empty():
			var out_dir := "user://live_snapshots"
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
			_snapshot_counter += 1
			var dt := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
			var fp := ProjectSettings.globalize_path("%s/snap_%s_%03d.jpg" % [out_dir, dt, _snapshot_counter])
			img.save_jpg(fp, 0.88)
	if with_gizmo and gizmo != null and is_instance_valid(gizmo):
		gizmo.set_enabled(prev_gizmo)
	_snapshot_in_progress = false


func _apply_live_override(overrides: Dictionary) -> void:
	var cfg := _vehicle.config
	if cfg == null:
		return
	for raw_k in overrides.keys():
		var k := str(raw_k)
		var val = overrides[raw_k]
		if k in cfg:
			cfg.set(k, val)
		elif k in _vehicle:
			_vehicle.set(k, val)
	var k_scale: float = _vehicle.spring_stiffness_scale
	var d_scale: float = _vehicle.damper_scale
	for w in _vehicle.wheels:
		w.spring_stiffness = (cfg.spring_stiffness_front if w.is_front else cfg.spring_stiffness_rear) * k_scale
		w.bump_damping = (cfg.bump_damping_front if w.is_front else cfg.bump_damping_rear) * d_scale
		w.rebound_damping = (cfg.rebound_damping_front if w.is_front else cfg.rebound_damping_rear) * d_scale
		var corner_m := cfg.curb_weight_kg * (cfg.weight_distribution_front if w.is_front else (1.0 - cfg.weight_distribution_front)) * 0.5
		w._static_sag = clampf((corner_m * 9.81) / maxf(w.spring_stiffness, 1000.0), w.max_travel * 0.25, w.max_travel * 0.58)
		w.tire_stiffness_long = cfg.tire_stiffness_long
		w.tire_stiffness_lat = cfg.tire_stiffness_lat
		if w.has_method("apply_config_tire_bias"):
			w.apply_config_tire_bias(cfg)
	if _vehicle.has_method("reapply_tire_compound_grip"):
		_vehicle.reapply_tire_compound_grip()
	if _vehicle.has_signal("state_changed"):
		_vehicle.emit_signal("state_changed")
