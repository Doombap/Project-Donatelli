class_name VehicleConfig
extends Resource

## Real-world vehicle data configuration loaded from JSON or .tres.

@export var id: String = "honda_civic_type_r_ek9_2000"
@export var display_name: String = "2000 Honda Civic Type R (EK9)"
@export var model_path: String = "res://assets/vehicles/fwd/2000_honda_civic_type_r_ek9.glb"

# Drivetrain (3 independent diffs: front, center, rear)
@export var drivetrain_layout: String = "FWD" ## FWD, RWD, AWD
@export var front_torque_split: float = 1.0
@export var rear_torque_split: float = 0.0
@export var differential_type: String = "helical_lsd" ## Legacy fallback
@export var front_diff_type: String = "helical_lsd" ## open, helical_lsd, clutch_lsd, locked
@export var center_diff_type: String = "none" ## none, viscous, dccd
@export var rear_diff_type: String = "open" ## open, helical_lsd, clutch_lsd, active_lsd, locked
@export var lsd_lock_ratio: float = 0.35
@export var front_lsd_lock: float = 0.35
@export var rear_lsd_lock: float = 0.45
@export var center_dccd_lock: float = 0.35
@export var auto_launch_clutch_min: float = 0.52

# Chassis
@export var curb_weight_kg: float = 1070.0
@export var weight_distribution_front: float = 0.62
@export var wheelbase_m: float = 2.620
@export var track_front_m: float = 1.480
@export var track_rear_m: float = 1.480
@export var length_m: float = 4.180
@export var width_m: float = 1.695
@export var height_m: float = 1.360
@export var com_height_m: float = 0.48

# Engine
@export var engine_code: String = "B16B"
@export var aspiration: String = "NA_VTEC"
@export var firing_order_preset: String = "" ## Optional override id from addons/firing_order_engine/presets/cars/
@export var idle_rpm: float = 850.0
@export var redline_rpm: float = 8400.0
@export var peak_power_kw: float = 136.0
@export var peak_torque_nm: float = 160.0
@export var flywheel_inertia_kgm2: float = 0.14
@export var torque_curve_points: Array = [] ## Array of [rpm, nm]
@export var turbo_spool_rpm: float = 2000.0
@export var turbo_full_rpm: float = 4200.0
@export var turbo_max_boost_bar: float = 1.35
@export var stock_turbo_max_boost_bar: float = 1.35
@export var turbo_spool_rate: float = 5.0
@export var fuel_capacity_l: float = 50.0

# Transmission
@export var final_drive: float = 4.400
@export var reverse_ratio: float = 3.000
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array([3.230, 2.105, 1.458, 1.107, 0.848])
@export var shift_time_s: float = 0.16

# Tires
@export var front_radius_m: float = 0.298
@export var rear_radius_m: float = 0.298
@export var front_width_m: float = 0.195
@export var rear_width_m: float = 0.195
@export var tire_base_grip: float = 1.12
@export var tire_stiffness_long: float = 14.0
@export var tire_stiffness_lat: float = 11.5
@export var front_lat_grip_mult: float = 1.00
@export var rear_lat_grip_mult: float = 1.00
@export var front_lat_stiff_mult: float = 1.00
@export var rear_lat_stiff_mult: float = 1.00
@export var static_camber_front_deg: float = -1.2
@export var static_camber_rear_deg: float = -1.0
@export var toe_front_deg: float = 0.0 ## Positive = toe-out, Negative = toe-in
@export var toe_rear_deg: float = -0.10 ## Slight negative = toe-in rear stability
@export var cold_psi_front: float = 31.0
@export var cold_psi_rear: float = 29.0
@export var optimal_psi: float = 34.0

# Brakes & Assists
@export var max_brake_torque_nm: float = 2800.0
@export var front_brake_bias: float = 0.68
@export var abs_equipped: bool = true
@export var abs_slip_threshold: float = -0.16
@export var tcs_slip_threshold: float = 0.24
@export var brake_opt_temp_c: float = 320.0
@export var brake_fade_temp_c: float = 640.0

# Aero
@export var drag_coefficient: float = 0.31
@export var frontal_area_m2: float = 1.98
@export var downforce_front_coeff: float = 0.02
@export var downforce_rear_coeff: float = 0.04

# Suspension (computed dynamically from weight/dimensions, can be overridden)
@export var suspension_rest_length_m: float = 0.34
@export var suspension_travel_m: float = 0.18
@export var spring_stiffness_front: float = 34000.0
@export var spring_stiffness_rear: float = 30000.0
@export var bump_damping_front: float = 3200.0
@export var rebound_damping_front: float = 4800.0
@export var bump_damping_rear: float = 2900.0
@export var rebound_damping_rear: float = 4300.0
@export var anti_roll_front: float = 14000.0
@export var anti_roll_rear: float = 11000.0
@export var arb_damping_ratio: float = 0.12
@export var roll_center_front_ratio: float = 0.30
@export var roll_center_rear_ratio: float = 0.46
@export var anti_dive_front: float = 0.22
@export var anti_squat_rear: float = 0.18
@export var steering_ratio: float = 15.0 ## Lower = quicker steering rack (13.0 quick rack)
@export var max_steer_deg: float = 34.0
@export var steer_high_speed_deg: float = 13.5
@export var steer_speed_start_kmh: float = 28.0
@export var steer_speed_ref_kmh: float = 125.0
@export var steer_countersteer_unlock: float = 1.0
@export var steer_gamma: float = 1.22
@export var steer_sensitivity: float = 1.0
@export var steer_smoothing: float = 8.2
@export var steer_return_smoothing: float = 11.0
@export var keyboard_steer_rate: float = 5.2

# Cabin & Seat
@export var is_rhd: bool = false
@export var driver_seat_offset: Vector3 = Vector3(-0.36, 0.78, 0.12)
@export var steering_wheel_offset: Vector3 = Vector3(-0.36, 0.86, -0.32)
@export var dashboard_offset: Vector3 = Vector3(-0.36, 0.88, -0.56)
@export var model_yaw_offset_deg: float = 180.0

const PRESET_PATHS := {
	"civic": "res://data/vehicles/honda_civic_ek9_type_r.json",
	"supra": "res://data/vehicles/toyota_gr_supra_2025.json",
	"impreza": "res://data/vehicles/subaru_impreza_22b_sti_1998.json",
	"tucson": "res://data/vehicles/hyundai_tucson_phev_2025.json",
}


static func load_preset(preset_key: String) -> VehicleConfig:
	var path: String = PRESET_PATHS.get(preset_key, PRESET_PATHS["civic"])
	return load_from_json(path)


static func load_from_json(json_path: String) -> VehicleConfig:
	var cfg := VehicleConfig.new()
	if not FileAccess.file_exists(json_path):
		push_warning("VehicleConfig: JSON not found at %s, using defaults." % json_path)
		cfg._compute_suspension_defaults()
		return cfg

	var text := FileAccess.get_file_as_string(json_path)
	var data = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("VehicleConfig: Invalid JSON at %s" % json_path)
		cfg._compute_suspension_defaults()
		return cfg

	cfg.id = str(data.get("id", cfg.id))
	cfg.display_name = str(data.get("display_name", cfg.display_name))
	cfg.model_path = str(data.get("model_path", cfg.model_path))
	cfg.firing_order_preset = str(data.get("firing_order_preset", cfg.firing_order_preset))

	var dt: Dictionary = data.get("drivetrain", {})
	cfg.drivetrain_layout = str(dt.get("layout", cfg.drivetrain_layout))
	cfg.front_torque_split = float(dt.get("front_torque_split", cfg.front_torque_split))
	cfg.rear_torque_split = float(dt.get("rear_torque_split", cfg.rear_torque_split))
	cfg.differential_type = str(dt.get("differential_type", cfg.differential_type))
	cfg.lsd_lock_ratio = float(dt.get("lsd_lock_ratio", cfg.lsd_lock_ratio))
	cfg.front_diff_type = str(dt.get("front_diff_type", "helical_lsd" if cfg.drivetrain_layout == "FWD" else ("open" if cfg.drivetrain_layout == "RWD" else "helical_lsd")))
	cfg.center_diff_type = str(dt.get("center_diff_type", "dccd" if cfg.drivetrain_layout == "AWD" else "none"))
	cfg.rear_diff_type = str(dt.get("rear_diff_type", "open" if cfg.drivetrain_layout == "FWD" else "clutch_lsd"))
	cfg.front_lsd_lock = float(dt.get("front_lsd_lock", cfg.lsd_lock_ratio if cfg.drivetrain_layout == "FWD" else 0.25))
	cfg.rear_lsd_lock = float(dt.get("rear_lsd_lock", cfg.lsd_lock_ratio))
	cfg.center_dccd_lock = float(dt.get("center_dccd_lock", 0.35))
	cfg.auto_launch_clutch_min = float(dt.get("auto_launch_clutch_min", cfg.auto_launch_clutch_min))

	var ch: Dictionary = data.get("chassis", {})
	cfg.curb_weight_kg = float(ch.get("curb_weight_kg", cfg.curb_weight_kg))
	cfg.weight_distribution_front = float(ch.get("weight_distribution_front", cfg.weight_distribution_front))
	cfg.wheelbase_m = float(ch.get("wheelbase_m", cfg.wheelbase_m))
	cfg.track_front_m = float(ch.get("track_front_m", cfg.track_front_m))
	cfg.track_rear_m = float(ch.get("track_rear_m", cfg.track_rear_m))
	cfg.length_m = float(ch.get("length_m", cfg.length_m))
	cfg.width_m = float(ch.get("width_m", cfg.width_m))
	cfg.height_m = float(ch.get("height_m", cfg.height_m))
	cfg.com_height_m = float(ch.get("com_height_m", cfg.com_height_m))

	var eng: Dictionary = data.get("engine", {})
	cfg.engine_code = str(eng.get("code", cfg.engine_code))
	cfg.aspiration = str(eng.get("aspiration", cfg.aspiration))
	cfg.idle_rpm = float(eng.get("idle_rpm", cfg.idle_rpm))
	cfg.redline_rpm = float(eng.get("redline_rpm", cfg.redline_rpm))
	cfg.peak_power_kw = float(eng.get("peak_power_kw", cfg.peak_power_kw))
	cfg.peak_torque_nm = float(eng.get("peak_torque_nm", cfg.peak_torque_nm))
	cfg.flywheel_inertia_kgm2 = float(eng.get("flywheel_inertia_kgm2", cfg.flywheel_inertia_kgm2))
	cfg.torque_curve_points = eng.get("torque_curve_nm", [])
	cfg.turbo_spool_rpm = float(eng.get("turbo_spool_rpm", cfg.turbo_spool_rpm))
	cfg.turbo_full_rpm = float(eng.get("turbo_full_rpm", cfg.turbo_full_rpm))
	cfg.turbo_max_boost_bar = float(eng.get("turbo_max_boost_bar", cfg.turbo_max_boost_bar))
	cfg.stock_turbo_max_boost_bar = cfg.turbo_max_boost_bar
	cfg.turbo_spool_rate = float(eng.get("turbo_spool_rate", cfg.turbo_spool_rate))
	cfg.fuel_capacity_l = float(eng.get("fuel_capacity_l", cfg.fuel_capacity_l))

	var tr: Dictionary = data.get("transmission", {})
	cfg.final_drive = float(tr.get("final_drive", cfg.final_drive))
	cfg.reverse_ratio = float(tr.get("reverse_ratio", cfg.reverse_ratio))
	cfg.shift_time_s = float(tr.get("shift_time_s", cfg.shift_time_s))
	var ratios_arr: Array = tr.get("gear_ratios", [])
	if ratios_arr.size() > 0:
		var packed := PackedFloat32Array()
		for r in ratios_arr:
			packed.append(float(r))
		cfg.gear_ratios = packed

	var ti: Dictionary = data.get("tires", {})
	cfg.front_radius_m = float(ti.get("front_radius_m", cfg.front_radius_m))
	cfg.rear_radius_m = float(ti.get("rear_radius_m", cfg.rear_radius_m))
	cfg.front_width_m = float(ti.get("front_width_m", cfg.front_width_m))
	cfg.rear_width_m = float(ti.get("rear_width_m", cfg.rear_width_m))

	var br: Dictionary = data.get("brakes", {})
	cfg.max_brake_torque_nm = float(br.get("max_brake_torque_nm", cfg.max_brake_torque_nm))
	cfg.front_brake_bias = float(br.get("front_bias", cfg.front_brake_bias))
	cfg.abs_equipped = bool(br.get("abs_equipped", cfg.abs_equipped))

	var ae: Dictionary = data.get("aero", {})
	cfg.drag_coefficient = float(ae.get("drag_coefficient", cfg.drag_coefficient))
	cfg.frontal_area_m2 = float(ae.get("frontal_area_m2", cfg.frontal_area_m2))
	cfg.downforce_front_coeff = float(ae.get("downforce_front_coeff", cfg.downforce_front_coeff))
	cfg.downforce_rear_coeff = float(ae.get("downforce_rear_coeff", cfg.downforce_rear_coeff))

	cfg._compute_suspension_defaults()

	# Optional per-car overrides (tires, brakes, drivetrain, suspension)
	cfg.tire_base_grip = float(ti.get("base_grip", cfg.tire_base_grip))
	cfg.tire_stiffness_long = float(ti.get("stiffness_long", cfg.tire_stiffness_long))
	cfg.tire_stiffness_lat = float(ti.get("stiffness_lat", cfg.tire_stiffness_lat))
	cfg.front_lat_grip_mult = float(ti.get("front_lat_grip_mult", cfg.front_lat_grip_mult))
	cfg.rear_lat_grip_mult = float(ti.get("rear_lat_grip_mult", cfg.rear_lat_grip_mult))
	cfg.front_lat_stiff_mult = float(ti.get("front_lat_stiff_mult", cfg.front_lat_stiff_mult))
	cfg.rear_lat_stiff_mult = float(ti.get("rear_lat_stiff_mult", cfg.rear_lat_stiff_mult))
	cfg.static_camber_front_deg = float(ti.get("static_camber_front_deg", cfg.static_camber_front_deg))
	cfg.static_camber_rear_deg = float(ti.get("static_camber_rear_deg", cfg.static_camber_rear_deg))
	cfg.toe_front_deg = float(ti.get("toe_front_deg", cfg.toe_front_deg))
	cfg.toe_rear_deg = float(ti.get("toe_rear_deg", cfg.toe_rear_deg))
	cfg.cold_psi_front = float(ti.get("cold_psi_front", cfg.cold_psi_front))
	cfg.cold_psi_rear = float(ti.get("cold_psi_rear", cfg.cold_psi_rear))
	cfg.optimal_psi = float(ti.get("optimal_psi", cfg.optimal_psi))
	cfg.abs_slip_threshold = float(br.get("abs_slip_threshold", cfg.abs_slip_threshold))
	cfg.brake_opt_temp_c = float(br.get("brake_opt_temp_c", cfg.brake_opt_temp_c))
	cfg.brake_fade_temp_c = float(br.get("brake_fade_temp_c", cfg.brake_fade_temp_c))
	cfg.tcs_slip_threshold = float(dt.get("tcs_slip_threshold", cfg.tcs_slip_threshold))

	var su: Dictionary = data.get("suspension", {})
	if not su.is_empty():
		var ff := float(su.get("freq_front_hz", 0.0))
		var fr := float(su.get("freq_rear_hz", 0.0))
		var trv := float(su.get("travel_m", cfg.suspension_travel_m))
		var arbf := float(su.get("arb_front_ratio", -1.0))
		var arbr := float(su.get("arb_rear_ratio", -1.0))
		cfg.arb_damping_ratio = float(su.get("arb_damping_ratio", cfg.arb_damping_ratio))
		cfg.roll_center_front_ratio = float(su.get("roll_center_front_ratio", cfg.roll_center_front_ratio))
		cfg.roll_center_rear_ratio = float(su.get("roll_center_rear_ratio", cfg.roll_center_rear_ratio))
		cfg.anti_dive_front = float(su.get("anti_dive_front", cfg.anti_dive_front))
		cfg.anti_squat_rear = float(su.get("anti_squat_rear", cfg.anti_squat_rear))
		cfg.steering_ratio = float(su.get("steering_ratio", cfg.steering_ratio))
		cfg._apply_custom_suspension(ff, fr, trv, arbf, arbr)

	var st: Dictionary = data.get("steering", {})
	if not st.is_empty():
		cfg.max_steer_deg = float(st.get("max_steer_deg", cfg.max_steer_deg))
		cfg.steer_high_speed_deg = float(st.get("high_speed_deg", cfg.steer_high_speed_deg))
		cfg.steer_speed_start_kmh = float(st.get("speed_start_kmh", cfg.steer_speed_start_kmh))
		cfg.steer_speed_ref_kmh = float(st.get("speed_ref_kmh", cfg.steer_speed_ref_kmh))
		cfg.steer_countersteer_unlock = float(st.get("countersteer_unlock", cfg.steer_countersteer_unlock))
		cfg.steer_gamma = float(st.get("gamma", cfg.steer_gamma))
		cfg.steer_sensitivity = float(st.get("sensitivity", cfg.steer_sensitivity))
		cfg.steer_smoothing = float(st.get("smoothing", cfg.steer_smoothing))
		cfg.steer_return_smoothing = float(st.get("return_smoothing", cfg.steer_return_smoothing))
		cfg.keyboard_steer_rate = float(st.get("keyboard_rate", cfg.keyboard_steer_rate))
	return cfg


func _apply_custom_suspension(freq_front: float, freq_rear: float, travel: float, arb_f_ratio: float, arb_r_ratio: float) -> void:
	suspension_travel_m = travel
	var front_corner_mass := curb_weight_kg * weight_distribution_front * 0.5
	var rear_corner_mass := curb_weight_kg * (1.0 - weight_distribution_front) * 0.5
	if freq_front > 0.5:
		var wf := TAU * freq_front
		spring_stiffness_front = front_corner_mass * wf * wf
		var crit_f := 2.0 * sqrt(spring_stiffness_front * front_corner_mass)
		bump_damping_front = crit_f * 0.28
		rebound_damping_front = crit_f * 0.46
	if freq_rear > 0.5:
		var wr := TAU * freq_rear
		spring_stiffness_rear = rear_corner_mass * wr * wr
		var crit_r := 2.0 * sqrt(spring_stiffness_rear * rear_corner_mass)
		bump_damping_rear = crit_r * 0.28
		rebound_damping_rear = crit_r * 0.46
	if arb_f_ratio >= 0.0:
		anti_roll_front = spring_stiffness_front * arb_f_ratio
	if arb_r_ratio >= 0.0:
		anti_roll_rear = spring_stiffness_rear * arb_r_ratio


func _compute_suspension_defaults() -> void:
	# Grounded Sim street/sport ride frequencies (1.46-1.60 Hz) with generous bump travel
	# so static sag sits cleanly at ~44-50% of travel instead of bottoming out on kerbs.
	var front_corner_mass := curb_weight_kg * weight_distribution_front * 0.5
	var rear_corner_mass := curb_weight_kg * (1.0 - weight_distribution_front) * 0.5
	var freq_front := 1.48
	var freq_rear := 1.52
	suspension_rest_length_m = 0.38
	suspension_travel_m = 0.24

	if drivetrain_layout == "RWD":
		freq_front = 1.56
		freq_rear = 1.60
		suspension_travel_m = 0.22
		tire_base_grip = 0.96
		tire_stiffness_long = 16.0
		tire_stiffness_lat = 15.0
	elif drivetrain_layout == "AWD":
		freq_front = 1.46
		freq_rear = 1.50
		suspension_travel_m = 0.25
		tire_base_grip = 0.93
		tire_stiffness_long = 16.0
		tire_stiffness_lat = 15.0
	else:
		tire_base_grip = 0.90
		tire_stiffness_long = 15.0
		tire_stiffness_lat = 14.5

	var omega_f := TAU * freq_front
	var omega_r := TAU * freq_rear
	spring_stiffness_front = front_corner_mass * omega_f * omega_f
	spring_stiffness_rear = rear_corner_mass * omega_r * omega_r

	# Real street/sport asymmetric damping (0.28 bump for visible dive/squat, 0.46 rebound for control)
	var crit_f := 2.0 * sqrt(spring_stiffness_front * front_corner_mass)
	var crit_r := 2.0 * sqrt(spring_stiffness_rear * rear_corner_mass)
	bump_damping_front = crit_f * 0.28
	rebound_damping_front = crit_f * 0.46
	bump_damping_rear = crit_r * 0.28
	rebound_damping_rear = crit_r * 0.46

	# Balanced layout-specific anti-roll bars (crisp turn-in, minimal understeer)
	if drivetrain_layout == "FWD":
		anti_roll_front = spring_stiffness_front * 0.34
		anti_roll_rear = spring_stiffness_rear * 0.46
	elif drivetrain_layout == "RWD":
		anti_roll_front = spring_stiffness_front * 0.42
		anti_roll_rear = spring_stiffness_rear * 0.34
	else:
		# AWD Impreza 22B: slightly stiffer rear ARB fights 58/42 front-heavy understeer
		anti_roll_front = spring_stiffness_front * 0.34
		anti_roll_rear = spring_stiffness_rear * 0.44

	# Interior eye & seat placement relative to ground-aligned GLB (JDM RHD for EK9 & 22B, LHD for GR Supra)
	is_rhd = ("civic" in id or "impreza" in id)
	var side_sign := 1.0 if is_rhd else -1.0
	var seat_x := side_sign * width_m * 0.20
	var eye_y_local := height_m * 0.78 - 0.19
	var seat_z := 0.34
	if "supra" in id:
		# Supra has a lower roofline & deeper Recaro bucket; raise eyes slightly and sit further back
		eye_y_local = height_m * 0.84 - 0.19
		seat_z = 0.46
	elif "tucson" in id:
		# LHD SUV seating position (higher eye point, slightly further forward)
		eye_y_local = height_m * 0.76 - 0.16
		seat_z = 0.22
	driver_seat_offset = Vector3(seat_x, eye_y_local, seat_z)
	steering_wheel_offset = Vector3(seat_x, eye_y_local - 0.18, seat_z - 0.44)
	dashboard_offset = Vector3(seat_x, eye_y_local - 0.14, seat_z - 0.66)
	model_yaw_offset_deg = 180.0


func sample_engine_torque(rpm: float) -> float:
	if torque_curve_points.is_empty():
		return peak_torque_nm
	if rpm <= float(torque_curve_points[0][0]):
		return float(torque_curve_points[0][1])
	var last_idx := torque_curve_points.size() - 1
	if rpm >= float(torque_curve_points[last_idx][0]):
		return float(torque_curve_points[last_idx][1]) * 0.85

	for i in range(last_idx):
		var r0 := float(torque_curve_points[i][0])
		var r1 := float(torque_curve_points[i + 1][0])
		if rpm >= r0 and rpm <= r1:
			var t := (rpm - r0) / maxf(r1 - r0, 1.0)
			return lerpf(float(torque_curve_points[i][1]), float(torque_curve_points[i + 1][1]), t)
	return peak_torque_nm
