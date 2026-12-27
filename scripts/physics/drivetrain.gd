class_name VehicleDrivetrain
extends RefCounted

## Real-world engine, clutch, multi-gear transmission, AWD/FWD/RWD transfer,
## and Open / Locked / LSD differential simulation.

var config: VehicleConfig

var rpm: float = 850.0
var gear: int = 1 ## -1 = Reverse, 0 = Neutral, 1..N = Forward gears
var auto_shift: bool = true
var clutch_engagement: float = 1.0
var is_shifting: bool = false
var shift_timer: float = 0.0
var target_gear: int = 1
var rev_limiter_cut: float = 0.0
var throttle_load: float = 0.0
var shift_clunk_event: bool = false
var vtec_active: bool = false
var turbo_boost_bar: float = 0.0
var effective_brake_out: float = 0.0

var _shift_cooldown: float = 0.0


func _init(cfg: VehicleConfig) -> void:
	config = cfg
	rpm = cfg.idle_rpm


func get_gear_ratio(g: int = gear) -> float:
	if g == 0:
		return 0.0
	if g == -1:
		return -config.reverse_ratio
	var idx := clampi(g - 1, 0, config.gear_ratios.size() - 1)
	return config.gear_ratios[idx]


func get_gear_label() -> String:
	if gear == -1:
		return "R"
	if gear == 0:
		return "N"
	return str(gear)


func request_shift_up() -> void:
	if is_shifting:
		return
	var max_gear := config.gear_ratios.size()
	if gear < max_gear:
		_begin_shift(gear + 1)


func request_shift_down() -> void:
	if is_shifting:
		return
	if gear > -1:
		_begin_shift(gear - 1)


func _begin_shift(next_g: int) -> void:
	if next_g == gear:
		return
	is_shifting = true
	target_gear = next_g
	shift_timer = config.shift_time_s
	clutch_engagement = 0.0
	shift_clunk_event = true


func step(
	dt: float,
	raw_throttle: float,
	raw_brake: float,
	forward_speed_mps: float,
	wheel_omegas: PackedFloat32Array, ## [FL, FR, RL, RR]
	tcs_cut: float,
	handbrake_factor: float = 0.0
) -> PackedFloat32Array:
	## Returns drive torque (Nm) for each of the 4 wheels: [FL, FR, RL, RR]
	shift_clunk_event = false
	_shift_cooldown = maxf(0.0, _shift_cooldown - dt)

	# 1. Handle ongoing shift timer
	if is_shifting:
		shift_timer -= dt
		if shift_timer <= 0.0:
			gear = target_gear
			is_shifting = false
			clutch_engagement = 1.0
			_shift_cooldown = 0.35
		else:
			clutch_engagement = 0.0

	# 2. Automatic transmission logic (driven by true ground speed — prevents wheelspin gear-hunting!)
	if auto_shift and not is_shifting and _shift_cooldown <= 0.0:
		var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
		var g_ratio := absf(get_gear_ratio(gear) * config.final_drive)
		var ground_rpm := absf(forward_speed_mps / wheel_r) * g_ratio * (60.0 / TAU)
		_update_auto_shift(raw_throttle, raw_brake, forward_speed_mps, ground_rpm)

	# In auto_shift Reverse, S (raw_brake) drives backwards and W (raw_throttle) brakes
	var drive_pedal := raw_throttle
	var brake_pedal := raw_brake
	if auto_shift and gear == -1:
		drive_pedal = raw_brake
		brake_pedal = raw_throttle
	effective_brake_out = brake_pedal

	# 3. Turbo spool / VTEC state
	var eff_throttle := clampf(drive_pedal * (1.0 - tcs_cut), 0.0, 1.0)
	if is_shifting:
		eff_throttle *= 0.15
	throttle_load = eff_throttle

	if config.aspiration.begins_with("turbo"):
		var target_boost := clampf((rpm - 2000.0) / 2200.0, 0.0, 1.0) * eff_throttle * 1.35
		turbo_boost_bar = lerpf(turbo_boost_bar, target_boost, clampf(dt * 5.0, 0.0, 1.0))
	else:
		turbo_boost_bar = 0.0
	vtec_active = (config.aspiration == "NA_VTEC" and rpm >= 5800.0 and eff_throttle > 0.55)

	# 4. Rev limiter
	if rev_limiter_cut > 0.0:
		rev_limiter_cut -= dt
	if rpm >= config.redline_rpm:
		rev_limiter_cut = 0.055

	# 5. Compute driven axle angular velocity from wheels
	var ratio := get_gear_ratio(gear)
	var total_ratio := ratio * config.final_drive
	var front_avg_omega := (wheel_omegas[0] + wheel_omegas[1]) * 0.5
	var rear_avg_omega := (wheel_omegas[2] + wheel_omegas[3]) * 0.5
	var driven_omega := front_avg_omega * config.front_torque_split + rear_avg_omega * config.rear_torque_split

	# Smooth launch clutch slip at low speeds so engine stays in torque band
	var wheel_rpm := absf(driven_omega * total_ratio) * (60.0 / TAU)
	if not is_shifting and gear != 0:
		if absf(forward_speed_mps) < 5.0 and eff_throttle > 0.05:
			clutch_engagement = lerpf(0.55, 1.0, clampf(absf(forward_speed_mps) / 4.5, 0.0, 1.0))
		else:
			clutch_engagement = lerpf(clutch_engagement, 1.0, clampf(dt * 12.0, 0.0, 1.0))
	elif gear == 0:
		clutch_engagement = 0.0

	# 6. Engine torque & RPM integration (turbo boost actively modulates torque delivery!)
	var raw_torque := config.sample_engine_torque(rpm)
	if config.aspiration.begins_with("turbo"):
		var boost_norm := clampf(turbo_boost_bar / 1.35, 0.0, 1.0)
		raw_torque *= lerpf(0.78, 1.08, boost_norm)
	var engine_torque := 0.0
	if rev_limiter_cut > 0.0:
		engine_torque = -raw_torque * 0.15
	else:
		var drive_t := raw_torque * eff_throttle
		# Stronger off-throttle engine braking enables natural lift-off weight transfer / turn-in
		var brake_t := -(16.0 + 0.013 * rpm) * (1.0 - eff_throttle)
		engine_torque = drive_t + brake_t

	# Idle governor
	if rpm < config.idle_rpm + 100.0 and eff_throttle < 0.05:
		engine_torque += (config.idle_rpm - rpm) * 0.3

	var free_rpm := rpm + (engine_torque / maxf(config.flywheel_inertia_kgm2, 0.10)) * dt * (60.0 / TAU) * 0.35
	if gear == 0:
		rpm = free_rpm
	elif is_shifting:
		# Crisp rev-match blip on downshifts so rear axle stays settled
		if target_gear < gear and target_gear >= 1:
			var next_ratio := absf(get_gear_ratio(target_gear) * config.final_drive)
			var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
			var match_rpm := clampf(absf(forward_speed_mps / wheel_r) * next_ratio * (60.0 / TAU), config.idle_rpm, config.redline_rpm * 0.96)
			rpm = lerpf(rpm, match_rpm, clampf(dt * 18.0, 0.0, 1.0))
		else:
			rpm = free_rpm
	else:
		# Couple engine RPM smoothly to real vehicle ground speed + gentle launch slip (no fake redline spikes at 19 km/h)
		var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
		var ground_rpm := absf(forward_speed_mps / wheel_r) * absf(total_ratio) * (60.0 / TAU)
		var launch_floor := config.idle_rpm + eff_throttle * 1800.0
		var ref_rpm := lerpf(ground_rpm, maxf(wheel_rpm, ground_rpm), 0.25)
		var coupled_rpm := maxf(ref_rpm, launch_floor if absf(forward_speed_mps) < 6.0 else config.idle_rpm)
		rpm = lerpf(rpm, coupled_rpm, clampf(dt * 12.0, 0.0, 1.0))
	rpm = clampf(rpm, config.idle_rpm * 0.88, config.redline_rpm + 180.0)

	# 7. Output torque at axles & differentials
	var out_torques := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if gear == 0 or is_shifting or absf(total_ratio) < 0.01:
		return out_torques

	# Never let idle governor push the car when driver is not pressing gas!
	if eff_throttle < 0.02 and absf(forward_speed_mps) < 3.0:
		return out_torques

	var driveline_eff := 0.92
	var total_wheel_torque := engine_torque * total_ratio * driveline_eff * maxf(clutch_engagement, 0.85)

	# Rally/AWD handbrake rear decoupling: release rear axle drive when handbrake is pulled
	# so the engine never fights the locked rear brakes (and front axle can pull out of turns on AWD!)
	var eff_front_split := config.front_torque_split
	var eff_rear_split := config.rear_torque_split
	if handbrake_factor > 0.05:
		var decouple := clampf(handbrake_factor * 1.4, 0.0, 1.0)
		eff_rear_split *= (1.0 - decouple)

	var front_axle_torque := total_wheel_torque * eff_front_split
	var rear_axle_torque := total_wheel_torque * eff_rear_split

	var front_split := _apply_differential(front_axle_torque, wheel_omegas[0], wheel_omegas[1])
	var rear_split := _apply_differential(rear_axle_torque, wheel_omegas[2], wheel_omegas[3])

	out_torques[0] = front_split.x
	out_torques[1] = front_split.y
	out_torques[2] = rear_split.x
	out_torques[3] = rear_split.y
	return out_torques


func _apply_differential(axle_torque: float, omega_left: float, omega_right: float) -> Vector2:
	if absf(axle_torque) < 0.01:
		return Vector2.ZERO

	match config.differential_type:
		"open":
			return Vector2(axle_torque * 0.5, axle_torque * 0.5)
		"locked":
			var diff_w := omega_left - omega_right
			var lock_t := clampf(diff_w * 120.0, -absf(axle_torque) * 0.85, absf(axle_torque) * 0.85)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)
		_:
			var diff_w := omega_left - omega_right
			var bias := clampf(diff_w * 0.12 * config.lsd_lock_ratio, -0.40 * config.lsd_lock_ratio, 0.40 * config.lsd_lock_ratio)
			return Vector2(axle_torque * (0.5 - bias), axle_torque * (0.5 + bias))


func _update_auto_shift(raw_throttle: float, raw_brake: float, forward_speed_mps: float, ground_rpm: float) -> void:
	if gear == -1:
		# Only shift out of Reverse when player presses forward throttle and is nearly stopped
		if raw_throttle > 0.15 and raw_brake < 0.05 and forward_speed_mps > -1.0:
			_begin_shift(1)
		return

	if gear >= 1:
		# Only engage Reverse when nearly stopped and pressing brake without throttle
		if raw_brake > 0.25 and raw_throttle < 0.05 and forward_speed_mps < 0.4:
			_begin_shift(-1)
			return

		# Use true ground-speed RPM with wide hysteresis so gears never hunt 1->3->2->4 at 20 km/h
		var upshift_rpm := lerpf(config.redline_rpm * 0.62, config.redline_rpm * 0.92, clampf(raw_throttle, 0.0, 1.0))
		var downshift_rpm := lerpf(config.idle_rpm + 900.0, config.redline_rpm * 0.44, clampf(raw_throttle, 0.0, 1.0))

		if ground_rpm >= upshift_rpm and raw_throttle > 0.08 and gear < config.gear_ratios.size():
			_begin_shift(gear + 1)
		elif ground_rpm <= downshift_rpm and gear > 1:
			_begin_shift(gear - 1)
	elif gear == 0:
		if raw_throttle > 0.15:
			_begin_shift(1)
		elif raw_brake > 0.25 and forward_speed_mps < 0.4:
			_begin_shift(-1)
