extends RigidBody3D
class_name JoltVehicleBody

## Data-driven 120 Hz Jolt RigidBody3D vehicle controller powered by car preset JSONs.
## Replaces Godot's legacy floaty VehicleBody3D with:
## - True mass, custom Center of Mass (weight distribution + CG height), and computed inertia tensor.
## - Per-wheel JoltVehicleWheel ShapeCast3D suspension (spring, bump/rebound dampers, bump stops, anti-roll bars).
## - Brush-inspired load-sensitive tire model with friction circle and low-speed stabilization.
## - Trigonometric Ackermann steering + speed-sensitive attenuation via VehicleInputManager.
## - Preset torque curve, gear ratios, final drive, FWD/RWD/AWD split, ABS, and aero drag/downforce.

const AIR_DENSITY := 1.225

@export var max_steer_deg: float = 34.0
@export var abs_enabled: bool = true
@export var auto_gearbox: bool = true

var wheels: Array[JoltVehicleWheel] = [] ## [FL, FR, RL, RR]
var config: Dictionary = {}
var torque_curve: Curve = null

# Drivetrain state
var gear: int = 1
var gear_ratios: Array = [3.2, 2.1, 1.4, 1.0, 0.8]
var final_drive: float = 3.55
var wheel_radius: float = 0.33
var idle_rpm: float = 750.0
var redline_rpm: float = 7000.0
var peak_torque_nm: float = 350.0
var drivetrain: String = "RWD"
var rpm: float = 800.0
var ignition: bool = true
var rev_limiter_active: bool = false
var abs_active: bool = false

# Chassis / Aero / Brake derived parameters
var wheelbase_m: float = 2.7
var track_front_m: float = 1.55
var track_rear_m: float = 1.55
var anti_roll_front: float = 16000.0
var anti_roll_rear: float = 12000.0
var max_brake_torque_nm: float = 4200.0
var brake_bias_front: float = 0.64
var drag_k: float = 0.40
var downforce_k: float = 0.0

# Live telemetry helpers
var local_accel: Vector3 = Vector3.ZERO
var _prev_local_vel: Vector3 = Vector3.ZERO
var _impact_g: float = 0.0
var _shift_cooldown: float = 0.0


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1 | 2
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 4
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.02
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.25
	_bind_wheel_nodes()


func _bind_wheel_nodes() -> void:
	wheels.clear()
	for n in ["WheelFL", "WheelFR", "WheelRL", "WheelRR"]:
		var w := get_node_or_null(n) as JoltVehicleWheel
		if w != null:
			wheels.append(w)


func apply_vehicle_preset(preset: Dictionary) -> void:
	if preset.is_empty():
		return
	_bind_wheel_nodes()
	config = JoltVehiclePresetLoader.extract_jolt_config(preset)
	torque_curve = config["torque_curve"]

	mass = maxf(float(config["mass_kg"]), 600.0)
	wheelbase_m = maxf(float(config["wheelbase_m"]), 1.8)
	var wt_f := clampf(float(preset.get("weight_distribution_front", 0.52)), 0.35, 0.68)
	var cg_h := clampf(float(config["cg_height_m"]), 0.32, 0.90)
	var tf := maxf(float(preset.get("track_front_m", 1.55)), 1.2)
	var tr := maxf(float(preset.get("track_rear_m", 1.55)), 1.2)
	track_front_m = tf
	track_rear_m = tr

	# Godot forward is -Z, so front-biased weight shifts CoM toward -Z
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, cg_h, -(wt_f - 0.5) * wheelbase_m)

	# Realistic box inertia tensor derived from vehicle mass and dimensions
	var body_len := wheelbase_m * 1.62
	var body_wid := (tf + tr) * 0.56
	var body_h := maxf(cg_h * 2.2, 1.15)
	inertia = Vector3(
		mass * (body_h * body_h + body_len * body_len) / 12.0,
		mass * (body_wid * body_wid + body_len * body_len) / 12.0,
		mass * (body_wid * body_wid + body_h * body_h) / 12.0
	) * 1.12

	gear_ratios = config["gear_ratios"]
	final_drive = float(config["final_drive"])
	wheel_radius = maxf(float(config["wheel_radius_m"]), 0.22)
	idle_rpm = float(config["idle_rpm"])
	redline_rpm = float(config["redline_rpm"])
	peak_torque_nm = float(config["peak_torque_nm"])
	drivetrain = str(config["drivetrain"])

	var drag_cd := float(config["drag_coeff"])
	var area := float(config["frontal_area_m2"])
	var df_cl := float(config["downforce_coeff"])
	drag_k = 0.5 * AIR_DENSITY * drag_cd * area
	downforce_k = 0.5 * AIR_DENSITY * df_cl * area

	var max_decel_g := clampf(float(config["max_brake_decel_g"]), 0.65, 1.5)
	brake_bias_front = clampf(float(config["brake_bias_front"]), 0.50, 0.78)
	max_brake_torque_nm = max_decel_g * mass * 9.81 * wheel_radius

	var k_front := float(config["front_spring_n_m"])
	var k_rear := float(config["rear_spring_n_m"])
	anti_roll_front = k_front * 0.34
	anti_roll_rear = k_rear * 0.28

	# Setup 4 JoltVehicleWheel nodes cleanly using preset dimensions & corner masses
	var half_wb := wheelbase_m * 0.5
	var front_corner_kg := mass * wt_f * 0.5
	var rear_corner_kg := mass * (1.0 - wt_f) * 0.5
	var ride_h := float(config["ride_height_m"])
	var mount_y := 0.28 + ride_h * 0.35

	var specs := [
		{"idx": 0, "pos": Vector3(-tf * 0.5, mount_y, -half_wb), "front": true, "left": true, "steer": true},
		{"idx": 1, "pos": Vector3(tf * 0.5, mount_y, -half_wb), "front": true, "left": false, "steer": true},
		{"idx": 2, "pos": Vector3(-tr * 0.5, mount_y, half_wb), "front": false, "left": true, "steer": false},
		{"idx": 3, "pos": Vector3(tr * 0.5, mount_y, half_wb), "front": false, "left": false, "steer": false},
	]

	for s in specs:
		var idx: int = s["idx"]
		if idx >= wheels.size():
			break
		var w: JoltVehicleWheel = wheels[idx]
		w.is_front = s["front"]
		w.is_left = s["left"]
		w.is_steerable = s["steer"]
		w.is_driven = (drivetrain == "AWD") or (drivetrain == "FWD" and s["front"]) or (drivetrain == "RWD" and not s["front"])
		w.position = s["pos"]
		var w_params := {
			"wheel_radius_m": wheel_radius,
			"tire_width_m": 0.245 if s["front"] else 0.255,
			"ride_height_m": ride_h,
			"suspension_travel_m": float(config["suspension_travel_m"]),
			"corner_mass_kg": front_corner_kg if s["front"] else rear_corner_kg,
			"spring_n_m": k_front if s["front"] else k_rear,
			"damper_ratio": float(config["front_damper_ratio"]) if s["front"] else float(config["rear_damper_ratio"]),
			"peak_grip_g": float(config["peak_grip_g"]),
			"cg_height_m": cg_h,
		}
		w.setup(self, w_params, true)

	# Keep chassis collider slightly raised so bottom clears ground under full compression
	var col := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col != null and col.shape is BoxShape3D:
		var box := col.shape as BoxShape3D
		box.size = Vector3((tf + tr) * 0.54, maxf(cg_h * 1.15, 0.58), wheelbase_m * 1.54)
		col.position = Vector3(0.0, cg_h + 0.14, 0.0)

	var body_mesh := get_node_or_null("BodyMesh") as MeshInstance3D
	if body_mesh != null and body_mesh.mesh is BoxMesh:
		var bm := body_mesh.mesh as BoxMesh
		bm.size = Vector3((tf + tr) * 0.55, maxf(cg_h * 1.12, 0.56), wheelbase_m * 1.56)
		body_mesh.position = Vector3(0.0, cg_h + 0.14, 0.0)

	gear = 1
	rpm = idle_rpm


func step_vehicle(dt: float, throttle_in: float, brake_in: float, steer_norm: float, clutch_in: float, handbrake_in: bool) -> Dictionary:
	if wheels.size() < 4:
		return {"max_tire_slip": 0.0, "max_bump_hit": 0.0, "impact_g": 0.0, "shift_triggered": false}

	_shift_cooldown = maxf(0.0, _shift_cooldown - dt)
	_impact_g = maxf(0.0, _impact_g - dt * 10.0)

	var local_vel := global_transform.basis.inverse() * linear_velocity
	var fwd_speed := -local_vel.z # Godot forward = -Z
	var speed_ms := linear_velocity.length()
	var speed_kmh := speed_ms * 3.6

	var raw_accel := (local_vel - _prev_local_vel) / maxf(dt, 0.0001)
	local_accel = local_accel.lerp(raw_accel, clampf(dt * 14.0, 0.0, 1.0))
	_prev_local_vel = local_vel

	# 1. Anti-roll bar coupling + per-wheel suspension
	var arb_f := (wheels[0].compression - wheels[1].compression) * anti_roll_front
	var arb_r := (wheels[2].compression - wheels[3].compression) * anti_roll_rear
	wheels[0].update_suspension(dt, arb_f)
	wheels[1].update_suspension(dt, -arb_f)
	wheels[2].update_suspension(dt, arb_r)
	wheels[3].update_suspension(dt, -arb_r)

	# 2. Engine, Gearbox & Torque Distribution
	var ratio := float(gear_ratios[clampi(gear - 1, 0, gear_ratios.size() - 1)]) * final_drive
	var driven_omega := 0.0
	var driven_count := 0
	for w in wheels:
		if w.is_driven:
			driven_omega += maxf(0.0, w.angular_velocity)
			driven_count += 1
	if driven_count > 0:
		driven_omega /= float(driven_count)
	var coupled_rpm := (driven_omega * 60.0 / TAU) * ratio
	var clutch_open := clutch_in > 0.5
	var shift_triggered := false

	if ignition:
		var free_rev := lerpf(idle_rpm, redline_rpm, throttle_in)
		if clutch_open:
			rpm = move_toward(rpm, maxf(idle_rpm, free_rev), dt * 6800.0)
		else:
			var target_rpm := maxf(idle_rpm, maxf(coupled_rpm, free_rev * (0.42 if speed_kmh < 6.0 else 0.12)))
			rpm = move_toward(rpm, target_rpm, dt * 6200.0)
	else:
		rpm = move_toward(rpm, 0.0, dt * 2800.0)

	rev_limiter_active = ignition and rpm >= redline_rpm * 0.99
	if rev_limiter_active:
		rpm = redline_rpm * 0.985

	if auto_gearbox and ignition and not clutch_open and _shift_cooldown <= 0.0:
		if rpm > redline_rpm * 0.92 and gear < gear_ratios.size() and throttle_in > 0.15:
			gear += 1
			_shift_cooldown = 0.25
			shift_triggered = true
		elif gear > 1 and coupled_rpm < redline_rpm * 0.34 and fwd_speed > 2.0:
			gear -= 1
			_shift_cooldown = 0.25
			shift_triggered = true

	var engine_torque := 0.0
	if ignition and not rev_limiter_active and not clutch_open:
		if torque_curve != null:
			engine_torque = torque_curve.sample(rpm) * throttle_in
		else:
			engine_torque = peak_torque_nm * throttle_in
	var total_wheel_torque := engine_torque * ratio * 0.88

	var drive_torques := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if drivetrain == "FWD":
		drive_torques[0] = total_wheel_torque * 0.5
		drive_torques[1] = total_wheel_torque * 0.5
	elif drivetrain == "RWD":
		drive_torques[2] = total_wheel_torque * 0.5
		drive_torques[3] = total_wheel_torque * 0.5
	else: # AWD (40/60 sport bias)
		drive_torques[0] = total_wheel_torque * 0.20
		drive_torques[1] = total_wheel_torque * 0.20
		drive_torques[2] = total_wheel_torque * 0.30
		drive_torques[3] = total_wheel_torque * 0.30

	# 3. Brakes + ABS + Rear Handbrake
	var f_brake := brake_in * max_brake_torque_nm * brake_bias_front * 0.5
	var r_brake := brake_in * max_brake_torque_nm * (1.0 - brake_bias_front) * 0.5
	var hb_torque := (max_brake_torque_nm * 0.95) if handbrake_in else 0.0
	var rear_lat_mult := 0.32 if handbrake_in else 1.0

	abs_active = false
	var brakes := PackedFloat32Array([f_brake, f_brake, r_brake + hb_torque, r_brake + hb_torque])
	if abs_enabled and brake_in > 0.15 and speed_ms > 3.0:
		for i in range(4):
			if wheels[i].slip_ratio < -0.18:
				abs_active = true
				var pulse := 0.30 if fmod(Time.get_ticks_msec() * 0.001 * 15.0, 1.0) > 0.45 else 0.78
				brakes[i] *= pulse

	# 4. Trigonometric Ackermann Steering
	var steer_rad := steer_norm * deg_to_rad(max_steer_deg)
	var steer_fl := steer_rad
	var steer_fr := steer_rad
	if absf(steer_rad) > 0.005:
		var half_w := track_front_m * 0.5
		var turn_r := wheelbase_m / maxf(tan(absf(steer_rad)), 0.001)
		var inner := atan2(wheelbase_m, maxf(turn_r - half_w, 0.35))
		var outer := atan2(wheelbase_m, turn_r + half_w)
		if steer_rad > 0.0:
			steer_fl = inner
			steer_fr = outer
		else:
			steer_fl = -outer
			steer_fr = -inner

	wheels[0].update_tire_and_drive(dt, drive_torques[0], brakes[0], steer_fl, 1.0)
	wheels[1].update_tire_and_drive(dt, drive_torques[1], brakes[1], steer_fr, 1.0)
	wheels[2].update_tire_and_drive(dt, drive_torques[2], brakes[2], 0.0, rear_lat_mult)
	wheels[3].update_tire_and_drive(dt, drive_torques[3], brakes[3], 0.0, rear_lat_mult)

	# Subtle anti-creep static hold when parked with zero pedal input
	if throttle_in < 0.02 and brake_in < 0.02 and speed_ms < 0.4:
		linear_velocity = linear_velocity.lerp(Vector3(0.0, linear_velocity.y, 0.0), clampf(dt * 12.0, 0.0, 1.0))

	# 5. Aerodynamic Drag & Downforce
	if speed_ms > 0.5:
		var drag_force := -linear_velocity.normalized() * (drag_k * speed_ms * speed_ms)
		apply_central_force(drag_force)
		if downforce_k > 0.001:
			apply_central_force(-global_transform.basis.y * (downforce_k * speed_ms * speed_ms))

	var max_slip := 0.0
	var max_bump := 0.0
	for w in wheels:
		if w.is_grounded:
			max_slip = maxf(max_slip, maxf(0.0, w.grip_utilization - 0.55) / 0.45)
			max_bump = maxf(max_bump, w.bump_stop_hit)
	if handbrake_in and speed_kmh > 8.0:
		max_slip = maxf(max_slip, 0.85)

	return {
		"max_tire_slip": clampf(max_slip, 0.0, 1.0),
		"max_bump_hit": max_bump,
		"impact_g": _impact_g,
		"shift_triggered": shift_triggered,
	}


func _on_body_entered(body: Node) -> void:
	if body == self:
		return
	_impact_g = maxf(_impact_g, clampf(linear_velocity.length() * 0.28, 0.25, 5.0))


func get_telemetry() -> Dictionary:
	var fwd := -global_transform.basis.z
	var right := global_transform.basis.x
	var pitch_deg := rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))
	var roll_deg := rad_to_deg(asin(clampf(right.y, -1.0, 1.0)))

	var wheel_list: Array = []
	for w in wheels:
		wheel_list.append({
			"compression_m": w.compression,
			"compression_pct": (w.compression / maxf(w.max_travel, 0.01)) * 100.0,
			"spring_force_n": w.spring_force_n,
			"damper_force_n": w.damper_force_n,
			"arb_force_n": w.arb_force_n,
			"normal_load_n": w.normal_load_n,
			"slip_ratio": w.slip_ratio,
			"slip_angle_deg": rad_to_deg(w.slip_angle_rad),
			"tire_force_long_n": w.tire_force_long_n,
			"tire_force_lat_n": w.tire_force_lat_n,
			"grip_utilization": w.grip_utilization,
			"is_grounded": w.is_grounded,
		})

	return {
		"speed_kmh": linear_velocity.length() * 3.6,
		"rpm": rpm,
		"gear": gear,
		"pitch_deg": pitch_deg,
		"roll_deg": roll_deg,
		"g_long": local_accel.z / 9.81,
		"g_lat": local_accel.x / 9.81,
		"mass_kg": mass,
		"com_local": center_of_mass,
		"abs_active": abs_active,
		"rev_limiter": rev_limiter_active,
		"wheels": wheel_list,
	}
