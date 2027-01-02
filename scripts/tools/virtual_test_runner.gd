class_name VirtualTestRunner
extends Node3D

## Automated Motorsport Virtual Test-Driving & DIL Debug Engine
## Executes repeatable maneuvers with a scripted virtual driver, supports A/B setup
## overrides, computes handling/dynamics KPIs, grades against real-world benchmarks,
## and exports timestamped CSV + JSON logs.

signal sample_recorded(sample: Dictionary)
signal maneuver_started(maneuver_id: String, preset_key: String)
signal maneuver_completed(maneuver_id: String, result: Dictionary)
signal suite_completed(report: Dictionary)

const ALL_MANEUVERS: Array[String] = [
	"skidpad",
	"step_steer",
	"sine_sweep",
	"slalom",
	"lane_change",
	"braking",
	"acceleration",
	"straight_stability",
	"lift_off",
	"kerb_bump",
]

const MANEUVER_LABELS := {
	"skidpad": "Steady-State Skidpad (Ramp @ 65 & 85 km/h)",
	"step_steer": "ISO 7401 Step Steer (80 km/h)",
	"sine_sweep": "Sine Sweep Steer (0.25 -> 2.0 Hz @ 80 km/h)",
	"slalom": "Transient Slalom (0.55 Hz @ 75 km/h)",
	"lane_change": "ISO 3888-2 Double Lane Change (80 km/h)",
	"braking": "Multi-Speed Braking (60 / 100 / 140 km/h)",
	"acceleration": "Standing-Start Acceleration (0-100+ km/h)",
	"straight_stability": "High-Speed Straight Stability (140 km/h)",
	"lift_off": "Lift-Off Oversteer Torture (80 km/h -> Cut Throttle)",
	"kerb_bump": "Kerb / Speed-Bump Impact & Settle (70 km/h @ x=120)",
}

const BENCHMARKS_PATH := "res://data/vehicles/real_world_benchmarks.json"
const LOG_ROOT := "user://virtual_test_logs"

var active_car: VehicleController = null
var _ground_node: Node3D = null
var _benchmarks: Dictionary = {}
var _cancelled: bool = false
var _is_running: bool = false
var _hz: int = 120
var _prev_yaw_rate_sample: float = 0.0
var _prev_sample_t: float = -1.0
const VehicleDebugGizmoScript := preload("res://scripts/tools/vehicle_debug_gizmo.gd")

var _visual_capture: bool = false
var _visual_cam: Camera3D = null
var _visual_gizmo: Node3D = null


func _ready() -> void:
	_hz = int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))
	_load_benchmarks()
	setup_proving_ground()


func _load_benchmarks() -> void:
	if FileAccess.file_exists(BENCHMARKS_PATH):
		var txt := FileAccess.get_file_as_string(BENCHMARKS_PATH)
		var parsed = JSON.parse_string(txt)
		if typeof(parsed) == TYPE_DICTIONARY:
			_benchmarks = parsed


func is_running() -> bool:
	return _is_running


func cancel() -> void:
	_cancelled = true


func setup_proving_ground() -> void:
	if _ground_node != null and is_instance_valid(_ground_node):
		return

	_ground_node = Node3D.new()
	_ground_node.name = "VirtualProvingGround"
	add_child(_ground_node)

	var body := StaticBody3D.new()
	body.name = "ProvingGroundFloor"
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta("surface_id", "dry_asphalt")

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(5000.0, 2.0, 5000.0)
	col.shape = box
	col.position = Vector3(0.0, -1.0, 0.0)
	body.add_child(col)

	if DisplayServer.get_name() != "headless":
		var mi := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(5000.0, 5000.0)
		mi.mesh = plane
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.20, 0.21, 0.23)
		mat.roughness = 0.85
		mi.material_override = mat
		body.add_child(mi)

		# Subtle lane markers along Z axis for visual speed cue in UI viewport
		var line_mm := MultiMesh.new()
		line_mm.transform_format = MultiMesh.TRANSFORM_3D
		var line_mesh := BoxMesh.new()
		line_mesh.size = Vector3(0.24, 0.015, 6.0)
		line_mm.mesh = line_mesh
		line_mm.instance_count = 160
		for i in range(80):
			var z_pos := 40.0 - float(i) * 16.0
			line_mm.set_instance_transform(i * 2, Transform3D(Basis.IDENTITY, Vector3(-4.5, 0.01, z_pos)))
			line_mm.set_instance_transform(i * 2 + 1, Transform3D(Basis.IDENTITY, Vector3(4.5, 0.01, z_pos)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = line_mm
		var lmat := StandardMaterial3D.new()
		lmat.albedo_color = Color(0.85, 0.87, 0.90)
		mmi.material_override = lmat
		_ground_node.add_child(mmi)

	_ground_node.add_child(body)

	# Isolated sloped kerb / speed-bump lane at x = 120.0 (zero effect on flat maneuvers at x = 0)
	var kerb_body := StaticBody3D.new()
	kerb_body.name = "ProvingGroundKerbBump"
	kerb_body.collision_layer = 1
	kerb_body.collision_mask = 0
	kerb_body.set_meta("surface_id", "kerb")
	var kcol := CollisionShape3D.new()
	var kbox := BoxShape3D.new()
	kbox.size = Vector3(12.0, 0.12, 1.4)
	kcol.shape = kbox
	kcol.position = Vector3(120.0, 0.0, -45.0)
	kcol.rotation_degrees.x = 6.0
	kerb_body.add_child(kcol)
	if DisplayServer.get_name() != "headless":
		var kmi := MeshInstance3D.new()
		var km := BoxMesh.new()
		km.size = Vector3(12.0, 0.12, 1.4)
		kmi.mesh = km
		kmi.position = Vector3(120.0, 0.0, -45.0)
		kmi.rotation_degrees.x = 6.0
		var kmat := StandardMaterial3D.new()
		kmat.albedo_color = Color(0.88, 0.24, 0.18)
		kmi.material_override = kmat
		kerb_body.add_child(kmi)
	_ground_node.add_child(kerb_body)


func spawn_test_car(preset_key: String, overrides: Dictionary = {}) -> VehicleController:
	if active_car != null and is_instance_valid(active_car):
		active_car.queue_free()
		active_car = null
		await get_tree().process_frame

	var car := VehicleController.new()
	car.name = "TestVehicle_" + preset_key
	car.vehicle_preset = preset_key
	car.position = Vector3(0.0, 0.45, 0.0)
	add_child(car)
	await get_tree().process_frame

	_apply_setup_overrides(car, overrides)
	car.set_controlled(true)
	if car.camera_rig and car.camera_rig.camera:
		car.camera_rig.set_active(false)
	active_car = car
	_setup_visual_capture_rig(car)
	return car


func _setup_visual_capture_rig(car: VehicleController) -> void:
	if _visual_gizmo != null and is_instance_valid(_visual_gizmo):
		_visual_gizmo.queue_free()
		_visual_gizmo = null
	if _visual_cam != null and is_instance_valid(_visual_cam):
		_visual_cam.queue_free()
		_visual_cam = null
	if not _visual_capture or DisplayServer.get_name() == "headless":
		return
	_visual_gizmo = VehicleDebugGizmoScript.new()
	_visual_gizmo.name = "VisualTestGizmo"
	_visual_gizmo.enabled = true
	add_child(_visual_gizmo)
	_visual_gizmo.set_vehicle(car)

	_visual_cam = Camera3D.new()
	_visual_cam.name = "VisualTestCamera"
	_visual_cam.fov = 58.0
	_visual_cam.current = true
	add_child(_visual_cam)
	_update_visual_cam(car)


func _update_visual_cam(car: VehicleController) -> void:
	if _visual_cam == null or not is_instance_valid(_visual_cam) or car == null or not is_instance_valid(car):
		return
	var offset := car.global_transform.basis * Vector3(3.6, 2.2, 5.8)
	_visual_cam.global_position = car.global_position + offset
	_visual_cam.look_at(car.global_position + Vector3(0.0, 0.7, 0.0), Vector3.UP)


func _save_visual_shot(log_dir: String, maneuver_id: String, label: String) -> void:
	if not _visual_capture or DisplayServer.get_name() == "headless" or log_dir.is_empty():
		return
	if active_car != null and is_instance_valid(active_car):
		_update_visual_cam(active_car)
	var vp := get_viewport()
	if vp == null or vp.get_texture() == null:
		return
	var img := vp.get_texture().get_image()
	if img == null or img.is_empty():
		return
	if img.get_width() > 960:
		var aspect := float(img.get_height()) / maxf(float(img.get_width()), 1.0)
		img.resize(960, int(round(960.0 * aspect)), Image.INTERPOLATE_BILINEAR)
	var abs_path := ProjectSettings.globalize_path("%s/shot_%s_%s.jpg" % [log_dir, maneuver_id, label])
	img.save_jpg(abs_path, 0.85)


func _apply_setup_overrides(car: VehicleController, overrides: Dictionary) -> void:
	if overrides.is_empty():
		return
	var cfg: VehicleConfig = car.config
	var rebuild_susp := false
	var freq_f := -1.0
	var freq_r := -1.0
	var arb_f := -1.0
	var arb_r := -1.0

	for raw_key in overrides.keys():
		var k := str(raw_key)
		var v = overrides[raw_key]
		match k:
			"tire_base_grip":
				cfg.tire_base_grip = float(v)
			"tire_stiffness_lat":
				cfg.tire_stiffness_lat = float(v)
			"tire_stiffness_long":
				cfg.tire_stiffness_long = float(v)
			"front_lat_grip_mult":
				if "front_lat_grip_mult" in cfg:
					cfg.set("front_lat_grip_mult", float(v))
			"rear_lat_grip_mult":
				if "rear_lat_grip_mult" in cfg:
					cfg.set("rear_lat_grip_mult", float(v))
			"front_lat_stiff_mult":
				if "front_lat_stiff_mult" in cfg:
					cfg.set("front_lat_stiff_mult", float(v))
			"rear_lat_stiff_mult":
				if "rear_lat_stiff_mult" in cfg:
					cfg.set("rear_lat_stiff_mult", float(v))
			"front_brake_bias":
				cfg.front_brake_bias = float(v)
			"max_brake_torque_nm":
				cfg.max_brake_torque_nm = float(v)
			"max_steer_deg":
				cfg.max_steer_deg = float(v)
			"steer_high_speed_deg":
				if "steer_high_speed_deg" in cfg:
					cfg.set("steer_high_speed_deg", float(v))
			"steer_gamma":
				if "steer_gamma" in cfg:
					cfg.set("steer_gamma", float(v))
				if car.input_mgr:
					car.input_mgr.steer_gamma = float(v)
			"steer_sensitivity":
				if "steer_sensitivity" in cfg:
					cfg.set("steer_sensitivity", float(v))
				if car.input_mgr:
					car.input_mgr.steer_sensitivity = float(v)
			"steer_smoothing":
				if car.input_mgr:
					car.input_mgr.steer_smoothing = float(v)
			"freq_front_hz":
				freq_f = float(v)
				rebuild_susp = true
			"freq_rear_hz":
				freq_r = float(v)
				rebuild_susp = true
			"arb_front_ratio":
				arb_f = float(v)
				rebuild_susp = true
			"arb_rear_ratio":
				arb_r = float(v)
				rebuild_susp = true
			"speed_steer_enabled":
				car.speed_steer_enabled = bool(v)
			"abs_enabled":
				car.abs_enabled = bool(v)
			"tcs_enabled":
				car.tcs_enabled = bool(v)
			"esc_enabled":
				car.esc_enabled = bool(v)
			"gamepad_countersteer_assist":
				car.gamepad_countersteer_assist = bool(v)

	if rebuild_susp:
		var front_m := cfg.curb_weight_kg * cfg.weight_distribution_front * 0.5
		var rear_m := cfg.curb_weight_kg * (1.0 - cfg.weight_distribution_front) * 0.5
		if freq_f > 0.5:
			var wf := TAU * freq_f
			cfg.spring_stiffness_front = front_m * wf * wf
			var cf := 2.0 * sqrt(cfg.spring_stiffness_front * front_m)
			cfg.bump_damping_front = cf * 0.28
			cfg.rebound_damping_front = cf * 0.46
		if freq_r > 0.5:
			var wr := TAU * freq_r
			cfg.spring_stiffness_rear = rear_m * wr * wr
			var cr := 2.0 * sqrt(cfg.spring_stiffness_rear * rear_m)
			cfg.bump_damping_rear = cr * 0.28
			cfg.rebound_damping_rear = cr * 0.46
		if arb_f >= 0.0:
			cfg.anti_roll_front = cfg.spring_stiffness_front * arb_f
		if arb_r >= 0.0:
			cfg.anti_roll_rear = cfg.spring_stiffness_rear * arb_r

	# Sync wheel parameters to updated config (including static sag and scales)
	var k_scale: float = car.spring_stiffness_scale
	var d_scale: float = car.damper_scale
	for w in car.wheels:
		w.spring_stiffness = (cfg.spring_stiffness_front if w.is_front else cfg.spring_stiffness_rear) * k_scale
		w.bump_damping = (cfg.bump_damping_front if w.is_front else cfg.bump_damping_rear) * d_scale
		w.rebound_damping = (cfg.rebound_damping_front if w.is_front else cfg.rebound_damping_rear) * d_scale
		var corner_m := cfg.curb_weight_kg * (cfg.weight_distribution_front if w.is_front else (1.0 - cfg.weight_distribution_front)) * 0.5
		w._static_sag = clampf((corner_m * 9.81) / maxf(w.spring_stiffness, 1000.0), w.max_travel * 0.25, w.max_travel * 0.58)
		w.tire_base_grip = cfg.tire_base_grip
		w.tire_stiffness_long = cfg.tire_stiffness_long
		w.tire_stiffness_lat = cfg.tire_stiffness_lat
		if w.has_method("apply_config_tire_bias"):
			w.apply_config_tire_bias(cfg)


func _reset_car(car: VehicleController, speed_mps: float) -> void:
	# Exact static equilibrium spawn height so cars don't slam down from the air on reset!
	var avg_r := (car.config.front_radius_m + car.config.rear_radius_m) * 0.5
	var avg_sag := 0.08
	if car.wheels.size() >= 4:
		avg_sag = (car.wheels[0]._static_sag + car.wheels[2]._static_sag) * 0.5
	var eq_y := maxf(avg_r * 0.94 - avg_sag - 0.06, 0.08)
	car.global_transform = Transform3D(Basis.IDENTITY, Vector3(0.0, eq_y, 0.0))
	car.linear_velocity = Vector3(0.0, 0.0, -speed_mps)
	car.angular_velocity = Vector3.ZERO
	car._prev_global_vel = car.linear_velocity
	car.local_accel = Vector3.ZERO

	var target_g := 1
	if speed_mps >= 32.0:
		target_g = mini(4, car.config.gear_ratios.size())
	elif speed_mps >= 21.0:
		target_g = mini(3, car.config.gear_ratios.size())
	elif speed_mps >= 12.0:
		target_g = mini(2, car.config.gear_ratios.size())

	car.drivetrain.auto_shift = true
	if car.has_method("set_feel_mode"):
		car.set_feel_mode(0) # Always benchmark pure 1:1 SIM physics!
	car.drivetrain.gear = target_g
	car.drivetrain.is_shifting = false
	car.drivetrain.shift_timer = 0.0
	car.drivetrain.clutch_engagement = 1.0
	car.drivetrain._shift_cooldown = 0.0
	car.drivetrain.rev_limiter_cut = 0.0
	car.drivetrain.clutch_kick_boost = 0.0
	car.drivetrain.oil_temp_c = 82.0
	car.drivetrain.clutch_temp_c = 55.0
	car.drivetrain.clutch_fade_mult = 1.0
	car.drivetrain.intercooler_temp_c = 32.0
	car.drivetrain.fuel_l = car.config.fuel_capacity_l * 0.70
	car.drivetrain._driveline_torque = 0.0
	car.drivetrain._driveline_vel = 0.0
	car.drivetrain.turbo_boost_bar = 0.0
	car.drivetrain.manifold_pressure_bar = -0.55
	var wr := maxf(car.config.rear_radius_m, 0.25)
	var ratio := absf(car.drivetrain.get_gear_ratio(target_g) * car.config.final_drive)
	car.drivetrain.rpm = clampf((speed_mps / wr) * ratio * (60.0 / TAU), car.config.idle_rpm, car.config.redline_rpm * 0.88)

	car.input_steer = 0.0
	car.input_throttle = 0.0
	car.input_brake = 0.0
	car.input_handbrake = 0.0
	car.input_clutch = 0.0
	car._handbrake_state = 0.0
	car._caster_steer_rad = 0.0
	car._hb_latched = false
	car._hb_prev_raw = false
	car._hb_tap_count = 0
	car._hb_tap_window = 0.0
	car._hb_flick_timer = 0.0
	car._hb_hold_full_time = 0.0
	car._hb_ignore_until_release = false
	car.handbrake_active = false
	car.abs_active = false
	car.tcs_active = false
	car.esc_active = false
	car._abs_hold = 0.0
	car._tcs_hold = 0.0
	car._esc_hold = 0.0
	car._tcs_cut_state = 0.0
	for ai in range(car._abs_pressure.size()):
		car._abs_pressure[ai] = 1.0

	for w in car.wheels:
		var om := speed_mps / maxf(w.radius, 0.1)
		w.angular_velocity = om
		w._patch_omega = om
		w._smoothed_v_lat = 0.0
		w._eff_slip_ratio = 0.0
		w._eff_slip_angle = 0.0
		w.compression = w._static_sag
		w.prev_compression = w._static_sag
		w.compression_vel = 0.0
		w.tire_wear = 1.0
		w.tire_temp_c = 78.0
		w.tire_temp_i = 78.0
		w.tire_temp_m = 78.0
		w.tire_temp_o = 78.0
		w.tire_temp_core = 76.0
		w.brake_temp_c = 180.0
		w.brake_fade_mult = 1.0
		w.last_tire_output = BrushTireModel.TireOutput.new()

	car.input_mgr.steering = 0.0
	car.input_mgr.raw_steering = 0.0
	car.input_mgr.throttle = 0.0
	car.input_mgr.brake = 0.0
	car.input_mgr.clutch = 0.0
	car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, 0.0)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)


func _set_virtual_controls(car: VehicleController, steer_cmd: float, throttle_cmd: float, brake_cmd: float) -> void:
	# steer_cmd > 0 -> Left turn (JOY_AXIS_LEFT_X negative)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, clampf(-steer_cmd, -1.0, 1.0))
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, clampf(throttle_cmd, 0.0, 1.0))
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_LEFT, clampf(brake_cmd, 0.0, 1.0))


func _pitch_deg(car: VehicleController) -> float:
	return rad_to_deg(asin(clampf((-car.global_transform.basis.z).y, -1.0, 1.0)))


func _roll_deg(car: VehicleController) -> float:
	return rad_to_deg(asin(clampf(car.global_transform.basis.x.y, -1.0, 1.0)))


func _capture_sample(car: VehicleController, t_sec: float, steer_cmd: float) -> Dictionary:
	var local_v := car.global_transform.basis.inverse() * car.linear_velocity
	var v_fwd := -local_v.z
	var v_lat := local_v.x
	var spd_kmh := car.linear_velocity.length() * 3.6
	var body_slip_deg := rad_to_deg(atan2(v_lat, maxf(absf(v_fwd), 0.5))) if spd_kmh > 3.0 else 0.0
	var ws := car.wheels
	var sa_fl := rad_to_deg(ws[0].last_tire_output.slip_angle)
	var sa_fr := rad_to_deg(ws[1].last_tire_output.slip_angle)
	var sa_rl := rad_to_deg(ws[2].last_tire_output.slip_angle)
	var sa_rr := rad_to_deg(ws[3].last_tire_output.slip_angle)
	var front_sa := (absf(sa_fl) + absf(sa_fr)) * 0.5
	var rear_sa := (absf(sa_rl) + absf(sa_rr)) * 0.5
	var us_deg := front_sa - rear_sa
	var steer_avg_deg := (rad_to_deg(ws[0].steer_angle) + rad_to_deg(ws[1].steer_angle)) * 0.5
	var lat_g_kin := (car.linear_velocity.length() * car.angular_velocity.y) / 9.81
	var lat_g := car.local_accel.x / 9.81
	var long_g := -car.local_accel.z / 9.81
	var yr := car.angular_velocity.y
	var yaw_acc := 0.0
	if _prev_sample_t >= 0.0 and t_sec > _prev_sample_t and (t_sec - _prev_sample_t) < 0.2:
		yaw_acc = (yr - _prev_yaw_rate_sample) / (t_sec - _prev_sample_t)
	_prev_yaw_rate_sample = yr
	_prev_sample_t = t_sec

	if _visual_capture and DisplayServer.get_name() != "headless":
		_update_visual_cam(car)

	return {
		"t": t_sec,
		"speed_kmh": spd_kmh,
		"v_fwd": v_fwd,
		"v_lat": v_lat,
		"pos_x": car.global_position.x,
		"pos_y": car.global_position.y,
		"pos_z": car.global_position.z,
		"throttle": car.input_throttle,
		"brake": car.input_brake,
		"handbrake": car.input_handbrake,
		"steer_cmd": steer_cmd,
		"steer_in": car.input_steer,
		"steer_fl_deg": rad_to_deg(ws[0].steer_angle),
		"steer_fr_deg": rad_to_deg(ws[1].steer_angle),
		"steer_avg_deg": steer_avg_deg,
		"caster_deg": rad_to_deg(car._caster_steer_rad),
		"sa_fl": sa_fl,
		"sa_fr": sa_fr,
		"sa_rl": sa_rl,
		"sa_rr": sa_rr,
		"us_deg": us_deg,
		"body_slip_deg": body_slip_deg,
		"fz_fl": ws[0].normal_load,
		"fz_fr": ws[1].normal_load,
		"fz_rl": ws[2].normal_load,
		"fz_rr": ws[3].normal_load,
		"fx_fl": ws[0].last_tire_output.force_long,
		"fx_fr": ws[1].last_tire_output.force_long,
		"fx_rl": ws[2].last_tire_output.force_long,
		"fx_rr": ws[3].last_tire_output.force_long,
		"fy_fl": ws[0].last_tire_output.force_lat,
		"fy_fr": ws[1].last_tire_output.force_lat,
		"fy_rl": ws[2].last_tire_output.force_lat,
		"fy_rr": ws[3].last_tire_output.force_lat,
		"om_fl": ws[0].angular_velocity,
		"om_fr": ws[1].angular_velocity,
		"om_rl": ws[2].angular_velocity,
		"om_rr": ws[3].angular_velocity,
		"dt_fl": ws[0].last_drive_torque,
		"dt_fr": ws[1].last_drive_torque,
		"dt_rl": ws[2].last_drive_torque,
		"dt_rr": ws[3].last_drive_torque,
		"bt_fl": ws[0].last_brake_torque,
		"bt_fr": ws[1].last_brake_torque,
		"bt_rl": ws[2].last_brake_torque,
		"bt_rr": ws[3].last_brake_torque,
		"svel_fl": ws[0].compression_vel,
		"svel_fr": ws[1].compression_vel,
		"svel_rl": ws[2].compression_vel,
		"svel_rr": ws[3].compression_vel,
		"gnd_fl": 1 if ws[0].is_grounded else 0,
		"gnd_fr": 1 if ws[1].is_grounded else 0,
		"gnd_rl": 1 if ws[2].is_grounded else 0,
		"gnd_rr": 1 if ws[3].is_grounded else 0,
		"rad_f": ws[0].radius,
		"rad_r": ws[2].radius,
		"comp_fl": ws[0].compression / maxf(ws[0].max_travel, 0.01),
		"comp_fr": ws[1].compression / maxf(ws[1].max_travel, 0.01),
		"comp_rl": ws[2].compression / maxf(ws[2].max_travel, 0.01),
		"comp_rr": ws[3].compression / maxf(ws[3].max_travel, 0.01),
		"fy_front": ws[0].last_tire_output.force_lat + ws[1].last_tire_output.force_lat,
		"fy_rear": ws[2].last_tire_output.force_lat + ws[3].last_tire_output.force_lat,
		"sr_fl": ws[0].last_tire_output.slip_ratio,
		"sr_fr": ws[1].last_tire_output.slip_ratio,
		"sr_rl": ws[2].last_tire_output.slip_ratio,
		"sr_rr": ws[3].last_tire_output.slip_ratio,
		"g_lat": lat_g,
		"g_lat_kin": lat_g_kin,
		"g_long": long_g,
		"yaw_rate": yr,
		"yaw_acc": yaw_acc,
		"roll_deg": _roll_deg(car),
		"pitch_deg": _pitch_deg(car),
		"abs": 1 if car.abs_active else 0,
		"tcs": 1 if car.tcs_active else 0,
		"esc": 1 if car.esc_active else 0,
		"gear": car.drivetrain.get_gear_label(),
		"rpm": car.drivetrain.rpm,
	}


func _write_maneuver_csv(csv_path: String, samples: Array[Dictionary]) -> void:
	if csv_path.is_empty() or samples.is_empty():
		return
	var f := FileAccess.open(csv_path, FileAccess.WRITE)
	if f == null:
		return
	var cols: Array[String] = [
		"t", "speed_kmh", "v_fwd", "v_lat", "pos_x", "pos_y", "pos_z", "throttle", "brake", "handbrake",
		"steer_cmd", "steer_in", "steer_fl_deg", "steer_fr_deg", "steer_avg_deg", "caster_deg",
		"sa_fl", "sa_fr", "sa_rl", "sa_rr", "us_deg", "body_slip_deg",
		"fz_fl", "fz_fr", "fz_rl", "fz_rr",
		"fx_fl", "fx_fr", "fx_rl", "fx_rr",
		"fy_fl", "fy_fr", "fy_rl", "fy_rr",
		"om_fl", "om_fr", "om_rl", "om_rr",
		"dt_fl", "dt_fr", "dt_rl", "dt_rr",
		"bt_fl", "bt_fr", "bt_rl", "bt_rr",
		"svel_fl", "svel_fr", "svel_rl", "svel_rr",
		"gnd_fl", "gnd_fr", "gnd_rl", "gnd_rr",
		"comp_fl", "comp_fr", "comp_rl", "comp_rr",
		"fy_front", "fy_rear", "sr_fl", "sr_fr", "sr_rl", "sr_rr",
		"g_lat", "g_lat_kin", "g_long",
		"yaw_rate", "yaw_acc", "roll_deg", "pitch_deg", "rad_f", "rad_r",
		"abs", "tcs", "esc", "gear", "rpm",
	]
	f.store_line(",".join(cols))
	for s in samples:
		var vals: PackedStringArray = []
		for col in cols:
			var v = s.get(col, 0)
			if v is float:
				vals.append("%.4f" % v)
			else:
				vals.append(str(v))
		f.store_line(",".join(vals))
	f.close()


func _make_timestamp_folder(preset_key: String, tag: String) -> String:
	var dt := Time.get_datetime_dict_from_system()
	var ts := "%04d-%02d-%02d_%02d-%02d-%02d" % [dt.year, dt.month, dt.day, dt.hour, dt.minute, dt.second]
	var suffix := ("_" + tag) if not tag.is_empty() else ""
	var folder := "%s/%s_%s%s" % [LOG_ROOT, ts, preset_key, suffix]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	return folder


func run_suite(preset_key: String, maneuvers: Array[String] = [], overrides: Dictionary = {}, tag: String = "", visual_capture: bool = false) -> Dictionary:
	_cancelled = false
	_is_running = true
	_visual_capture = visual_capture
	var list: Array[String] = maneuvers if not maneuvers.is_empty() else ALL_MANEUVERS.duplicate()
	var log_dir := _make_timestamp_folder(preset_key, tag)
	var car := await spawn_test_car(preset_key, overrides)

	var results: Dictionary = {}
	for m_id in list:
		if _cancelled:
			break
		results[m_id] = await _execute_maneuver(car, preset_key, m_id, log_dir)

	if is_instance_valid(car):
		car.input_mgr.clear_simulated_axes()

	var summary_metrics := _extract_summary_metrics(results)
	var benchmark_eval := _evaluate_benchmarks(preset_key, summary_metrics)
	var report := {
		"timestamp": Time.get_datetime_string_from_system(),
		"preset": preset_key,
		"vehicle_name": car.config.display_name if is_instance_valid(car) else preset_key,
		"tag": tag,
		"log_dir": ProjectSettings.globalize_path(log_dir),
		"overrides": overrides.duplicate(true),
		"maneuvers": results,
		"summary": summary_metrics,
		"benchmarks": benchmark_eval,
		"cancelled": _cancelled,
	}

	var json_path := log_dir + "/report.json"
	var jf := FileAccess.open(json_path, FileAccess.WRITE)
	if jf:
		jf.store_string(JSON.stringify(report, "  "))
		jf.close()

	_is_running = false
	suite_completed.emit(report)
	return report


func _execute_maneuver(car: VehicleController, preset_key: String, maneuver_id: String, log_dir: String) -> Dictionary:
	maneuver_started.emit(maneuver_id, preset_key)
	_prev_sample_t = -1.0
	_prev_yaw_rate_sample = 0.0
	var samples: Array[Dictionary] = []
	var res: Dictionary = {}
	match maneuver_id:
		"skidpad":
			res = await _run_skidpad(car, samples)
		"step_steer":
			res = await _run_step_steer(car, samples)
		"sine_sweep":
			res = await _run_sine_sweep(car, samples)
		"slalom":
			res = await _run_slalom(car, samples)
		"lane_change":
			res = await _run_lane_change(car, samples)
		"braking":
			res = await _run_braking(car, samples)
		"acceleration":
			res = await _run_acceleration(car, samples)
		"straight_stability":
			res = await _run_straight_stability(car, samples)
		"lift_off":
			res = await _run_lift_off(car, samples)
		"kerb_bump":
			res = await _run_kerb_bump(car, samples)
		_:
			res = {"error": "Unknown maneuver: " + maneuver_id}

	if _visual_capture:
		_save_visual_shot(log_dir, maneuver_id, "peak")
	if not log_dir.is_empty():
		_write_maneuver_csv("%s/%s.csv" % [log_dir, maneuver_id], samples)
	maneuver_completed.emit(maneuver_id, res)
	return res


# ------------------------------------------------------------------------------
# 1. STEADY-STATE SKIDPAD (Slow Steering Ramp @ 65 km/h + Full-Stick @ 85 km/h)
# ------------------------------------------------------------------------------
func _run_skidpad(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 65.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.25)):
		await get_tree().physics_frame

	var peak_lat_g := 0.0
	var steady_lat_samples: Array[float] = []
	var max_roll := 0.0
	var max_sa_f := 0.0
	var max_sa_r := 0.0
	var full_stick_lat_g_65 := 0.0
	var full_stick_us_65 := 0.0

	# Linear regression arrays for Understeer Gradient (deg/G) & Roll Gradient (deg/G) in 0.25..0.85 G
	var lin_g: Array[float] = []
	var lin_us: Array[float] = []
	var lin_roll: Array[float] = []

	var peak_reached := false
	var total_steps := int(_hz * 5.5)
	for i in range(total_steps):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		# Ramp steering smoothly 0.0 -> 1.0 over 4.2s, hold 1.0 for 1.3s
		var steer_cmd := clampf(t / 4.2, 0.0, 1.0)
		var spd := car.linear_velocity.length()
		var thr := clampf(0.24 + (target_mps - spd) * 0.22, 0.0, 0.85)
		_set_virtual_controls(car, steer_cmd, thr, 0.0)
		await get_tree().physics_frame

		if i % 2 == 0:
			var s := _capture_sample(car, t, steer_cmd)
			samples.append(s)
			sample_recorded.emit(s)
			var lg := absf(float(s["g_lat_kin"]))
			var rl := absf(float(s["roll_deg"]))
			var saf := (absf(float(s["sa_fl"])) + absf(float(s["sa_fr"]))) * 0.5
			var sar := (absf(float(s["sa_rl"])) + absf(float(s["sa_rr"]))) * 0.5
			if t > 0.35:
				if lg < peak_lat_g - 0.04 and peak_lat_g > 0.70:
					peak_reached = true
				peak_lat_g = maxf(peak_lat_g, lg)
				max_roll = maxf(max_roll, rl)
				max_sa_f = maxf(max_sa_f, saf)
				max_sa_r = maxf(max_sa_r, sar)
				# SAE J266 linear region (0.20..0.82 G pre-peak, before tire saturation)
				if not peak_reached and lg >= 0.20 and lg <= 0.82 and saf < 11.0 and t < 3.6:
					lin_g.append(lg)
					lin_us.append(saf - sar)
					lin_roll.append(rl)
				if t >= 4.4:
					steady_lat_samples.append(lg)
					full_stick_lat_g_65 = maxf(full_stick_lat_g_65, lg)
					full_stick_us_65 = saf - sar

	# Part B: High-speed full-stick check @ 90 km/h (directly tests the 90 km/h plow bug!)
	var hs_mps := 90.0 / 3.6
	_reset_car(car, hs_mps)
	for _i in range(int(_hz * 0.2)):
		await get_tree().physics_frame
	var hs_lat_sum := 0.0
	var hs_us_sum := 0.0
	var hs_yaw_sum := 0.0
	var hs_steer_deg := 0.0
	var hs_n := 0
	for i in range(int(_hz * 2.2)):
		if _cancelled:
			break
		var t := 5.5 + float(i) / float(_hz)
		var spd := car.linear_velocity.length()
		var thr := clampf(0.28 + (hs_mps - spd) * 0.20, 0.0, 0.80)
		_set_virtual_controls(car, 1.0, thr, 0.0)
		await get_tree().physics_frame
		if i % 2 == 0:
			var s := _capture_sample(car, t, 1.0)
			samples.append(s)
			sample_recorded.emit(s)
			if i >= int(_hz * 0.8):
				hs_lat_sum += absf(float(s["g_lat_kin"]))
				hs_us_sum += float(s["us_deg"])
				hs_yaw_sum += absf(float(s["yaw_rate"]))
				hs_steer_deg = absf(float(s["steer_avg_deg"]))
				hs_n += 1

	var steady_lat_g := 0.0
	if not steady_lat_samples.is_empty():
		for v in steady_lat_samples:
			steady_lat_g += v
		steady_lat_g /= float(steady_lat_samples.size())

	var us_grad := _linear_slope(lin_g, lin_us)
	var roll_grad := _linear_slope(lin_g, lin_roll)

	return {
		"peak_lat_g": snappedf(peak_lat_g, 0.001),
		"steady_full_stick_65_g": snappedf(steady_lat_g, 0.001),
		"full_stick_90_lat_g": snappedf(hs_lat_sum / maxf(float(hs_n), 1.0), 0.001),
		"full_stick_90_us_deg": snappedf(hs_us_sum / maxf(float(hs_n), 1.0), 0.01),
		"full_stick_90_yaw_rads": snappedf(hs_yaw_sum / maxf(float(hs_n), 1.0), 0.001),
		"full_stick_90_steer_deg": snappedf(hs_steer_deg, 0.01),
		"understeer_gradient_deg_per_g": snappedf(us_grad, 0.01),
		"roll_gradient_deg_per_g": snappedf(roll_grad, 0.01),
		"max_roll_deg": snappedf(max_roll, 0.01),
		"max_front_slip_deg": snappedf(max_sa_f, 0.01),
		"max_rear_slip_deg": snappedf(max_sa_r, 0.01),
		"full_stick_65_us_deg": snappedf(full_stick_us_65, 0.01),
	}


# ------------------------------------------------------------------------------
# 2. ISO 7401 STEP STEER (@ 80 km/h)
# ------------------------------------------------------------------------------
func _run_step_steer(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 80.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.25)):
		await get_tree().physics_frame

	var step_t0 := 0.30
	var step_cmd := 0.70
	var total_steps := int(_hz * 2.8)
	var yaw_trace: Array[Vector2] = [] # (t_since_step, abs_yaw)
	var steer_trace: Array[Vector2] = [] # (t_since_step, abs_steer_avg_deg)
	var steady_yaw_vals: Array[float] = []
	var steady_steer_vals: Array[float] = []
	var steady_in_vals: Array[float] = []
	var peak_yaw := 0.0
	var peak_lat_g := 0.0
	var steady_us_vals: Array[float] = []

	for i in range(total_steps):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		var scmd := step_cmd if t >= step_t0 else 0.0
		var spd := car.linear_velocity.length()
		var thr := clampf(0.24 + (target_mps - spd) * 0.20, 0.0, 0.75)
		_set_virtual_controls(car, scmd, thr, 0.0)
		await get_tree().physics_frame

		var s := _capture_sample(car, t, scmd)
		if i % 2 == 0:
			samples.append(s)
			sample_recorded.emit(s)

		if t >= step_t0:
			var dt_s := t - step_t0
			var ay := absf(float(s["yaw_rate"]))
			var ast := absf(float(s["steer_avg_deg"]))
			yaw_trace.append(Vector2(dt_s, ay))
			steer_trace.append(Vector2(dt_s, ast))
			peak_yaw = maxf(peak_yaw, ay)
			peak_lat_g = maxf(peak_lat_g, absf(float(s["g_lat_kin"])))
			if dt_s >= 1.2 and dt_s <= 2.3:
				steady_yaw_vals.append(ay)
				steady_steer_vals.append(ast)
				steady_in_vals.append(absf(float(s["steer_in"])))
				steady_us_vals.append(float(s["us_deg"]))

	var steady_yaw := _mean(steady_yaw_vals)
	var steady_steer_deg := _mean(steady_steer_vals)
	var steady_in := _mean(steady_in_vals)
	var steady_us := _mean(steady_us_vals)

	var t63_ms := -1.0
	var t90_ms := -1.0
	var wheel_lag_90_ms := -1.0
	for p in yaw_trace:
		if t63_ms < 0.0 and steady_yaw > 0.05 and p.y >= steady_yaw * 0.632:
			t63_ms = p.x * 1000.0
		if t90_ms < 0.0 and steady_yaw > 0.05 and p.y >= steady_yaw * 0.90:
			t90_ms = p.x * 1000.0
	for p in steer_trace:
		if wheel_lag_90_ms < 0.0 and steady_steer_deg > 1.0 and p.y >= steady_steer_deg * 0.90:
			wheel_lag_90_ms = p.x * 1000.0

	var yaw_gain := (rad_to_deg(steady_yaw)) / maxf(steady_steer_deg, 0.5)
	var overshoot_pct := maxf(0.0, ((peak_yaw - steady_yaw) / maxf(steady_yaw, 0.05)) * 100.0)

	return {
		"steer_cmd": step_cmd,
		"steady_steer_in": snappedf(steady_in, 0.001),
		"steady_wheel_angle_deg": snappedf(steady_steer_deg, 0.01),
		"input_to_wheel_90_ms": snappedf(wheel_lag_90_ms, 0.1),
		"steer_response_63_ms": snappedf(t63_ms, 0.1),
		"yaw_response_90_ms": snappedf(t90_ms, 0.1),
		"steady_yaw_rate_rads": snappedf(steady_yaw, 0.001),
		"yaw_rate_gain_deg_per_deg": snappedf(yaw_gain, 0.01),
		"yaw_overshoot_pct": snappedf(overshoot_pct, 0.1),
		"peak_lat_g": snappedf(peak_lat_g, 0.001),
		"steady_us_deg": snappedf(steady_us, 0.01),
	}


# ------------------------------------------------------------------------------
# 3. SINE SWEEP STEER (0.25 Hz -> 2.0 Hz @ 80 km/h)
# ------------------------------------------------------------------------------
func _run_sine_sweep(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 80.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.2)):
		await get_tree().physics_frame

	var dur := 6.0
	var f0 := 0.25
	var f1 := 2.0
	var phase := 0.0
	var dt := 1.0 / float(_hz)

	var low_yaw_peak := 0.0
	var low_str_peak := 0.0
	var high_yaw_peak := 0.0
	var high_str_peak := 0.0
	var max_roll := 0.0
	var peak_lat_g := 0.0
	var max_slip := 0.0

	for i in range(int(_hz * dur)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		var freq := lerpf(f0, f1, t / dur)
		phase += TAU * freq * dt
		var scmd := sin(phase) * 0.55
		var spd := car.linear_velocity.length()
		var thr := clampf(0.24 + (target_mps - spd) * 0.18, 0.0, 0.70)
		_set_virtual_controls(car, scmd, thr, 0.0)
		await get_tree().physics_frame

		if i % 2 == 0:
			var s := _capture_sample(car, t, scmd)
			samples.append(s)
			sample_recorded.emit(s)
			var ay := absf(float(s["yaw_rate"]))
			var astr := absf(float(s["steer_avg_deg"]))
			max_roll = maxf(max_roll, absf(float(s["roll_deg"])))
			peak_lat_g = maxf(peak_lat_g, absf(float(s["g_lat_kin"])))
			max_slip = maxf(max_slip, absf(float(s["body_slip_deg"])))
			if freq < 0.7:
				low_yaw_peak = maxf(low_yaw_peak, ay)
				low_str_peak = maxf(low_str_peak, astr)
			elif freq > 1.35:
				high_yaw_peak = maxf(high_yaw_peak, ay)
				high_str_peak = maxf(high_str_peak, astr)

	var low_gain := rad_to_deg(low_yaw_peak) / maxf(low_str_peak, 0.5)
	var high_gain := rad_to_deg(high_yaw_peak) / maxf(high_str_peak, 0.5)
	return {
		"low_freq_yaw_gain": snappedf(low_gain, 0.01),
		"high_freq_yaw_gain": snappedf(high_gain, 0.01),
		"gain_ratio_high_low": snappedf(high_gain / maxf(low_gain, 0.01), 0.01),
		"peak_lat_g": snappedf(peak_lat_g, 0.001),
		"max_roll_deg": snappedf(max_roll, 0.01),
		"max_body_slip_deg": snappedf(max_slip, 0.01),
	}


# ------------------------------------------------------------------------------
# 4. TRANSIENT SLALOM (0.55 Hz @ 75 km/h)
# ------------------------------------------------------------------------------
func _run_slalom(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 75.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.2)):
		await get_tree().physics_frame

	var dur := 4.5
	var r_min := 0.0
	var r_max := 0.0
	var peak_lat_g := 0.0
	var max_slip := 0.0
	var flipped := false

	for i in range(int(_hz * dur)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		var scmd := sin(t * TAU * 0.55) * 0.65
		var spd := car.linear_velocity.length()
		var thr := clampf(0.24 + (target_mps - spd) * 0.18, 0.0, 0.70)
		_set_virtual_controls(car, scmd, thr, 0.0)
		await get_tree().physics_frame

		if i % 2 == 0:
			var s := _capture_sample(car, t, scmd)
			samples.append(s)
			sample_recorded.emit(s)
			var r := float(s["roll_deg"])
			r_min = minf(r_min, r)
			r_max = maxf(r_max, r)
			peak_lat_g = maxf(peak_lat_g, absf(float(s["g_lat_kin"])))
			max_slip = maxf(max_slip, absf(float(s["body_slip_deg"])))
			if car.global_transform.basis.y.y < 0.45:
				flipped = true

	return {
		"peak_lat_g": snappedf(peak_lat_g, 0.001),
		"roll_min_deg": snappedf(r_min, 0.01),
		"roll_max_deg": snappedf(r_max, 0.01),
		"roll_asymmetry_deg": snappedf(absf(absf(r_max) - absf(r_min)), 0.01),
		"max_body_slip_deg": snappedf(max_slip, 0.01),
		"end_speed_kmh": snappedf(car.linear_velocity.length() * 3.6, 0.1),
		"flipped": flipped,
	}


# ------------------------------------------------------------------------------
# 5. ISO 3888-2 DOUBLE LANE CHANGE (Moose Test @ 80 km/h, Closed-Loop Driver)
# ------------------------------------------------------------------------------
func _run_lane_change(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 80.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.2)):
		await get_tree().physics_frame

	var start_z := car.global_position.z
	var max_err := 0.0
	var peak_lat_g := 0.0
	var max_slip := 0.0
	var max_yaw := 0.0
	var end_yaw := 0.0
	var end_err := 0.0

	var dur := 5.2
	for i in range(int(_hz * dur)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		var dist := start_z - car.global_position.z # forward travel along -Z
		var target_x := _iso_lane_change_x(dist)
		var look_x := _iso_lane_change_x(dist + 9.5)
		var cur_x := car.global_position.x
		var err := cur_x - target_x

		# Heading angle relative to -Z (left turn = +yaw, moves toward -X)
		var fwd := -car.global_transform.basis.z
		var heading := atan2(-fwd.x, -fwd.z) # + when pointing toward -X
		var desired_heading := atan2(-(look_x - cur_x), 9.5)
		var heading_err := desired_heading - heading
		# Closed-loop Stanley/PD virtual driver
		var steer_cmd := clampf(heading_err * 2.4 + (cur_x - look_x) * 0.14 - car.angular_velocity.y * 0.18, -1.0, 1.0)

		var spd := car.linear_velocity.length()
		var thr := clampf(0.18 + (target_mps - spd) * 0.15, 0.0, 0.55) if dist < 115.0 else 0.0
		_set_virtual_controls(car, steer_cmd, thr, 0.0)
		await get_tree().physics_frame

		if i % 2 == 0:
			var s := _capture_sample(car, t, steer_cmd)
			samples.append(s)
			sample_recorded.emit(s)
			if dist > 12.0 and dist < 120.0:
				max_err = maxf(max_err, absf(err))
			peak_lat_g = maxf(peak_lat_g, absf(float(s["g_lat_kin"])))
			max_slip = maxf(max_slip, absf(float(s["body_slip_deg"])))
			max_yaw = maxf(max_yaw, absf(float(s["yaw_rate"])))
			end_yaw = absf(float(s["yaw_rate"]))
			end_err = absf(err)

	return {
		"max_path_error_m": snappedf(max_err, 0.01),
		"end_path_error_m": snappedf(end_err, 0.01),
		"passed_corridor": max_err < 1.65 and max_slip < 35.0,
		"peak_lat_g": snappedf(peak_lat_g, 0.001),
		"max_body_slip_deg": snappedf(max_slip, 0.01),
		"max_yaw_rate_rads": snappedf(max_yaw, 0.001),
		"settled_end_yaw_rads": snappedf(end_yaw, 0.001),
	}


func _iso_lane_change_x(dist_m: float) -> float:
	# Standard smooth S-shift left to X=-3.5m and back to X=0.0m
	if dist_m < 15.0:
		return 0.0
	elif dist_m < 42.0:
		var u := (dist_m - 15.0) / 27.0
		return -3.5 * (u * u * (3.0 - 2.0 * u))
	elif dist_m < 66.0:
		return -3.5
	elif dist_m < 93.0:
		var u := (dist_m - 66.0) / 27.0
		return -3.5 * (1.0 - (u * u * (3.0 - 2.0 * u)))
	return 0.0


# ------------------------------------------------------------------------------
# 6. MULTI-SPEED BRAKING (60 / 100 / 140 km/h -> 0)
# ------------------------------------------------------------------------------
func _run_braking(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var speeds := [60.0, 100.0, 140.0]
	var out: Dictionary = {}
	var t_accum := 0.0

	for spd_kmh: float in speeds:
		if _cancelled:
			break
		var v0 := spd_kmh / 3.6
		_reset_car(car, v0)
		for _i in range(int(_hz * 0.15)):
			await get_tree().physics_frame
		# Re-pin exact initial velocity after suspension settle so unpowered coasting doesn't shorten braking distance
		car.linear_velocity = Vector3(0.0, car.linear_velocity.y, -v0)
		for w in car.wheels:
			var om0 := v0 / maxf(w.radius, 0.1)
			w.angular_velocity = om0
			w._patch_omega = om0

		var p_start := car.global_position
		var v_start := car.linear_velocity.length()
		var max_dive := 0.0
		var abs_frames := 0
		var total_f := 0
		var stop_dist := 0.0
		var stop_time := 0.0
		var max_pull := 0.0
		var max_dur := 6.5

		for i in range(int(_hz * max_dur)):
			if _cancelled:
				break
			_set_virtual_controls(car, 0.0, 0.0, 1.0)
			await get_tree().physics_frame
			total_f += 1
			if car.abs_active:
				abs_frames += 1
			var pitch := _pitch_deg(car)
			max_dive = minf(max_dive, pitch)
			max_pull = maxf(max_pull, absf(car.global_position.x - p_start.x))

			if i % 2 == 0:
				var s := _capture_sample(car, t_accum + float(i) / float(_hz), 0.0)
				samples.append(s)
				sample_recorded.emit(s)

			if car.linear_velocity.length() < 0.35:
				stop_dist = car.global_position.distance_to(p_start)
				stop_time = float(i) / float(_hz)
				t_accum += stop_time + 0.25
				break

		if stop_dist <= 0.0:
			stop_dist = car.global_position.distance_to(p_start)
			stop_time = max_dur
			t_accum += max_dur

		var key_i := int(spd_kmh)
		var avg_dec_g := (v_start * v_start) / (2.0 * maxf(stop_dist, 0.1) * 9.81)
		out["stop_dist_%d_m" % key_i] = snappedf(stop_dist, 0.01)
		out["stop_time_%d_s" % key_i] = snappedf(stop_time, 0.01)
		out["avg_decel_%d_g" % key_i] = snappedf(avg_dec_g, 0.01)
		if key_i == 100:
			out["max_dive_100_deg"] = snappedf(max_dive, 0.01)
			out["abs_duty_100_pct"] = snappedf((float(abs_frames) / maxf(float(total_f), 1.0)) * 100.0, 0.1)
			out["lateral_pull_100_m"] = snappedf(max_pull, 0.01)

	return out


# ------------------------------------------------------------------------------
# 7. STANDING-START ACCELERATION (0 -> 60 / 100 / 140 km/h)
# ------------------------------------------------------------------------------
func _run_acceleration(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	_reset_car(car, 0.0)
	for _i in range(int(_hz * 0.25)):
		await get_tree().physics_frame

	var t_60 := -1.0
	var t_100 := -1.0
	var t_140 := -1.0
	var max_squat := 0.0
	var peak_sr := 0.0
	var tcs_frames := 0
	var max_dur := 11.5
	var total_f := 0

	for i in range(int(_hz * max_dur)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		_set_virtual_controls(car, 0.0, 1.0, 0.0)
		await get_tree().physics_frame
		total_f += 1
		if car.tcs_active:
			tcs_frames += 1

		var spd_kmh := car.linear_velocity.length() * 3.6
		max_squat = maxf(max_squat, _pitch_deg(car))
		for w in car.wheels:
			peak_sr = maxf(peak_sr, w.last_tire_output.slip_ratio)

		if t_60 < 0.0 and spd_kmh >= 60.0:
			t_60 = t
		if t_100 < 0.0 and spd_kmh >= 100.0:
			t_100 = t
		if t_140 < 0.0 and spd_kmh >= 140.0:
			t_140 = t

		if i % 2 == 0:
			var s := _capture_sample(car, t, 0.0)
			samples.append(s)
			sample_recorded.emit(s)

		if t_140 > 0.0 and t > t_140 + 0.3:
			break

	return {
		"t_0_60_s": snappedf(t_60, 0.01),
		"t_0_100_s": snappedf(t_100, 0.01),
		"t_0_140_s": snappedf(t_140, 0.01),
		"max_squat_deg": snappedf(max_squat, 0.01),
		"peak_wheelspin_sr": snappedf(peak_sr, 0.01),
		"tcs_duty_pct": snappedf((float(tcs_frames) / maxf(float(total_f), 1.0)) * 100.0, 0.1),
		"end_speed_kmh": snappedf(car.linear_velocity.length() * 3.6, 0.1),
	}


# ------------------------------------------------------------------------------
# 8. HIGH-SPEED STRAIGHT-LINE STABILITY (140 km/h + Small Impulse Recovery)
# ------------------------------------------------------------------------------
func _run_straight_stability(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 140.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.25)):
		await get_tree().physics_frame

	var x0 := car.global_position.x
	var max_yaw_post := 0.0
	var max_roll_post := 0.0
	var steer_err_end := 0.0

	for i in range(int(_hz * 3.2)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		# Tiny 0.10 steer pulse at t=0.40..0.52s, then completely hands-off for 2.68s
		var scmd := 0.10 if (t >= 0.40 and t < 0.52) else 0.0
		var spd := car.linear_velocity.length()
		var thr := clampf(0.32 + (target_mps - spd) * 0.16, 0.0, 0.65)
		_set_virtual_controls(car, scmd, thr, 0.0)
		await get_tree().physics_frame

		if i % 2 == 0:
			var s := _capture_sample(car, t, scmd)
			samples.append(s)
			sample_recorded.emit(s)
			if t >= 1.2:
				max_yaw_post = maxf(max_yaw_post, absf(float(s["yaw_rate"])))
				max_roll_post = maxf(max_roll_post, absf(float(s["roll_deg"])))
			steer_err_end = absf(float(s["steer_avg_deg"]))

	var fwd := -car.global_transform.basis.z
	var heading_deg := absf(rad_to_deg(atan2(fwd.x, -fwd.z)))
	var lat_drift := absf(car.global_position.x - x0)

	return {
		"lateral_drift_m": snappedf(lat_drift, 0.01),
		"heading_drift_deg": snappedf(heading_deg, 0.01),
		"post_pulse_max_yaw_rads": snappedf(max_yaw_post, 0.001),
		"post_pulse_max_roll_deg": snappedf(max_roll_post, 0.01),
		"end_steer_center_err_deg": snappedf(steer_err_end, 0.01),
		"stable": max_yaw_post < 0.08 and heading_deg < 4.5,
	}


# ------------------------------------------------------------------------------
# 9. LIFT-OFF OVERSTEER TORTURE (80 km/h Cornering -> Abrupt Throttle Cut)
# ------------------------------------------------------------------------------
func _run_lift_off(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 80.0 / 3.6
	_reset_car(car, target_mps)
	for _i in range(int(_hz * 0.25)):
		await get_tree().physics_frame

	var peak_yaw_acc := 0.0
	var peak_body_slip := 0.0
	var max_os_deg := 0.0
	var spun_out := false

	for i in range(int(_hz * 3.8)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		var scmd := clampf(t / 0.85, 0.0, 0.55)
		var thr := 0.0
		if t < 2.0:
			var spd := car.linear_velocity.length()
			thr = clampf(0.32 + (target_mps - spd) * 0.22, 0.15, 0.85)
		else:
			# Abrupt throttle lift mid-corner while holding steady steering
			thr = 0.0
		_set_virtual_controls(car, scmd, thr, 0.0)
		await get_tree().physics_frame

		if i % 2 == 0:
			var s := _capture_sample(car, t, scmd)
			samples.append(s)
			sample_recorded.emit(s)
			if t >= 1.9:
				peak_yaw_acc = maxf(peak_yaw_acc, absf(float(s["yaw_acc"])))
				var bslip := absf(float(s["body_slip_deg"]))
				peak_body_slip = maxf(peak_body_slip, bslip)
				max_os_deg = maxf(max_os_deg, -float(s["us_deg"]))
				if bslip > 35.0:
					spun_out = true

	return {
		"peak_yaw_acc_rads2": snappedf(peak_yaw_acc, 0.01),
		"peak_body_slip_deg": snappedf(peak_body_slip, 0.01),
		"max_os_deg": snappedf(max_os_deg, 0.01),
		"spun_out": spun_out,
	}


# ------------------------------------------------------------------------------
# 10. KERB / SPEED-BUMP IMPACT & SETTLE (70 km/h @ isolated lane x=120)
# ------------------------------------------------------------------------------
func _run_kerb_bump(car: VehicleController, samples: Array[Dictionary]) -> Dictionary:
	var target_mps := 70.0 / 3.6
	_reset_car(car, target_mps)
	car.global_position.x = 120.0
	for _i in range(int(_hz * 0.25)):
		await get_tree().physics_frame

	var prev_fz := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for wi in range(4):
		prev_fz[wi] = car.wheels[wi].normal_load
	var max_fz_spike := 0.0
	var bump_stop_hits := 0
	var cur_air := 0.0
	var max_air := 0.0
	var peak_pitch := 0.0
	var last_unsettled_t := 0.0
	var bump_cross_t := -1.0
	var passed_bump := false

	for i in range(int(_hz * 4.5)):
		if _cancelled:
			break
		var t := float(i) / float(_hz)
		var thr := 0.28 if t < 2.2 else 0.0
		_set_virtual_controls(car, 0.0, thr, 0.0)
		await get_tree().physics_frame

		var any_air := false
		for wi in range(4):
			var w := car.wheels[wi]
			var dfz := absf(w.normal_load - prev_fz[wi])
			prev_fz[wi] = w.normal_load
			if t > 0.3:
				max_fz_spike = maxf(max_fz_spike, dfz)
			if (w.compression / maxf(w.max_travel, 0.01)) >= 0.96:
				bump_stop_hits += 1
			if not w.is_grounded or w.normal_load < 10.0:
				any_air = true
		if any_air and t > 0.3:
			cur_air += 1.0 / float(_hz)
			max_air = maxf(max_air, cur_air)
		else:
			cur_air = 0.0

		var pitch := absf(_pitch_deg(car))
		peak_pitch = maxf(peak_pitch, pitch)
		if not passed_bump and car.global_position.z < -45.5:
			passed_bump = true
			bump_cross_t = t
		if passed_bump and pitch > 0.65:
			last_unsettled_t = t

		if i % 2 == 0:
			var s := _capture_sample(car, t, 0.0)
			samples.append(s)
			sample_recorded.emit(s)

	var settle_time := maxf(0.0, last_unsettled_t - bump_cross_t) if bump_cross_t >= 0.0 else 0.0
	return {
		"max_fz_spike_n": snappedf(max_fz_spike, 1.0),
		"bump_stop_hits": bump_stop_hits,
		"max_air_time_s": snappedf(max_air, 0.001),
		"settle_time_s": snappedf(settle_time, 0.02),
		"peak_pitch_deg": snappedf(peak_pitch, 0.02),
	}


# ------------------------------------------------------------------------------
# METRIC AGGREGATION, BENCHMARK GRADING & A/B DIFF
# ------------------------------------------------------------------------------
func _extract_summary_metrics(results: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	if results.has("skidpad"):
		var sk: Dictionary = results["skidpad"]
		out["skidpad_lat_g"] = sk.get("peak_lat_g", 0.0)
		out["full_stick_90_lat_g"] = sk.get("full_stick_90_lat_g", 0.0)
		out["full_stick_90_us_deg"] = sk.get("full_stick_90_us_deg", 0.0)
		out["understeer_gradient_deg_per_g"] = sk.get("understeer_gradient_deg_per_g", 0.0)
		out["roll_gradient_deg_per_g"] = sk.get("roll_gradient_deg_per_g", 0.0)
		out["corner_roll_deg"] = sk.get("max_roll_deg", 0.0)
	if results.has("step_steer"):
		var st: Dictionary = results["step_steer"]
		out["steer_response_63_ms"] = st.get("steer_response_63_ms", -1.0)
		out["input_to_wheel_90_ms"] = st.get("input_to_wheel_90_ms", -1.0)
		out["yaw_rate_gain_deg_per_deg"] = st.get("yaw_rate_gain_deg_per_deg", 0.0)
		out["yaw_overshoot_pct"] = st.get("yaw_overshoot_pct", 0.0)
		out["step_wheel_angle_deg"] = st.get("steady_wheel_angle_deg", 0.0)
	if results.has("braking"):
		var br: Dictionary = results["braking"]
		out["brake_60_to_0_m"] = br.get("stop_dist_60_m", 0.0)
		out["brake_100_to_0_m"] = br.get("stop_dist_100_m", 0.0)
		out["brake_140_to_0_m"] = br.get("stop_dist_140_m", 0.0)
		out["brake_dive_deg"] = br.get("max_dive_100_deg", 0.0)
	if results.has("acceleration"):
		var ac: Dictionary = results["acceleration"]
		out["zero_to_60_s"] = ac.get("t_0_60_s", -1.0)
		out["zero_to_100_s"] = ac.get("t_0_100_s", -1.0)
		out["launch_squat_deg"] = ac.get("max_squat_deg", 0.0)
	if results.has("lane_change"):
		var lc: Dictionary = results["lane_change"]
		out["lane_change_err_m"] = lc.get("max_path_error_m", 0.0)
		out["lane_change_passed"] = lc.get("passed_corridor", false)
	if results.has("straight_stability"):
		var ss: Dictionary = results["straight_stability"]
		out["straight_stable"] = ss.get("stable", false)
		out["straight_drift_m"] = ss.get("lateral_drift_m", 0.0)
	return out


func _evaluate_benchmarks(preset_key: String, summary: Dictionary) -> Dictionary:
	var eval: Dictionary = {}
	if not _benchmarks.has(preset_key):
		return eval
	var bm: Dictionary = _benchmarks[preset_key]
	var check_keys: Array[String] = [
		"zero_to_100_s", "zero_to_60_s", "brake_60_to_0_m", "brake_100_to_0_m", "brake_140_to_0_m",
		"skidpad_lat_g", "understeer_gradient_deg_per_g", "roll_gradient_deg_per_g",
		"steer_response_63_ms", "yaw_rate_gain_deg_per_deg", "corner_roll_deg",
		"brake_dive_deg", "launch_squat_deg",
	]
	for k in check_keys:
		if not summary.has(k) or not bm.has(k):
			continue
		var rng = bm[k]
		if not (rng is Array) or rng.size() < 2:
			continue
		var val := float(summary[k])
		var lo := float(rng[0])
		var hi := float(rng[1])
		var mid := (lo + hi) * 0.5
		var status := "PASS"
		var delta_pct := 0.0
		if val < lo or val > hi:
			var edge := lo if val < lo else hi
			delta_pct = ((val - edge) / maxf(absf(mid), 0.01)) * 100.0
			status = "WARN" if absf(delta_pct) <= 15.0 else "FAIL"
		eval[k] = {
			"value": snappedf(val, 0.01),
			"min": lo,
			"max": hi,
			"status": status,
			"delta_pct": snappedf(delta_pct, 0.1),
		}
	return eval


static func compare_reports(report_a: Dictionary, report_b: Dictionary) -> Dictionary:
	var diff: Dictionary = {}
	var sum_a: Dictionary = report_a.get("summary", {})
	var sum_b: Dictionary = report_b.get("summary", {})
	for k in sum_a.keys():
		if not sum_b.has(k):
			continue
		var va = sum_a[k]
		var vb = sum_b[k]
		if (va is float or va is int) and (vb is float or vb is int):
			var fa := float(va)
			var fb := float(vb)
			var d := fb - fa
			var pct := (d / maxf(absf(fa), 0.001)) * 100.0
			diff[k] = {"a": snappedf(fa, 0.01), "b": snappedf(fb, 0.01), "delta": snappedf(d, 0.01), "pct": snappedf(pct, 0.1)}
		else:
			diff[k] = {"a": va, "b": vb}
	return diff


func _mean(arr: Array[float]) -> float:
	if arr.is_empty():
		return 0.0
	var s := 0.0
	for v in arr:
		s += v
	return s / float(arr.size())


func _linear_slope(xs: Array[float], ys: Array[float]) -> float:
	var n := mini(xs.size(), ys.size())
	if n < 4:
		return 0.0
	var mx := 0.0
	var my := 0.0
	for i in range(n):
		mx += xs[i]
		my += ys[i]
	mx /= float(n)
	my /= float(n)
	var num := 0.0
	var den := 0.0
	for i in range(n):
		var dx := xs[i] - mx
		num += dx * (ys[i] - my)
		den += dx * dx
	return num / den if absf(den) > 0.0001 else 0.0
