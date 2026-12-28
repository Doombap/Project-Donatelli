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
var shift_finish_event: bool = false
var last_shift_quality: String = "" ## PERFECT, GOOD, ROUGH, GRIND
var last_shift_severity: float = 0.0 ## 0.12 (clean) .. 0.85 (grind/money-shift)
var vtec_active: bool = false
var turbo_boost_bar: float = 0.0
var effective_brake_out: float = 0.0
var clutch_kick_boost: float = 0.0

var _shift_cooldown: float = 0.0
var _prev_clutch_eng: float = 1.0
var _shift_had_clutch: bool = false
var _driveline_torque: float = 0.0
var _driveline_vel: float = 0.0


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
	_shift_had_clutch = false


func step(
	dt: float,
	raw_throttle: float,
	raw_brake: float,
	forward_speed_mps: float,
	wheel_omegas: PackedFloat32Array, ## [FL, FR, RL, RR]
	tcs_cut: float,
	handbrake_factor: float = 0.0,
	driver_clutch: float = 0.0,
	total_speed_mps: float = -1.0
) -> PackedFloat32Array:
	## Returns drive torque (Nm) for each of the 4 wheels: [FL, FR, RL, RR]
	shift_clunk_event = false
	shift_finish_event = false
	_shift_cooldown = maxf(0.0, _shift_cooldown - dt)

	var front_avg_omega0 := (wheel_omegas[0] + wheel_omegas[1]) * 0.5
	var rear_avg_omega0 := (wheel_omegas[2] + wheel_omegas[3]) * 0.5
	var driven_omega0 := front_avg_omega0 * config.front_torque_split + rear_avg_omega0 * config.rear_torque_split

	# 1. Handle ongoing shift timer + mechanical synchro shift quality evaluation
	if is_shifting:
		if driver_clutch > 0.25:
			_shift_had_clutch = true
		shift_timer -= dt
		if shift_timer <= 0.0:
			var target_ratio := absf(get_gear_ratio(target_gear) * config.final_drive)
			var sync_rpm := absf(driven_omega0 * target_ratio) * (60.0 / TAU)
			var rpm_diff := absf(rpm - sync_rpm)
			var is_downshift := (target_gear < gear and target_gear >= 1)

			if auto_shift:
				last_shift_quality = "GOOD"
				last_shift_severity = 0.16
			elif target_gear <= 0:
				last_shift_quality = "GOOD"
				last_shift_severity = 0.14
			elif (not _shift_had_clutch and raw_throttle > 0.55) or (is_downshift and sync_rpm > config.redline_rpm * 1.04):
				last_shift_quality = "GRIND"
				last_shift_severity = 0.85
			elif rpm_diff <= 480.0:
				last_shift_quality = "PERFECT"
				last_shift_severity = 0.12
			elif rpm_diff <= 1400.0 or _shift_had_clutch:
				last_shift_quality = "GOOD"
				last_shift_severity = 0.28
			else:
				last_shift_quality = "ROUGH"
				last_shift_severity = 0.60

			gear = target_gear
			is_shifting = false
			clutch_engagement = 1.0 if driver_clutch < 0.20 else clampf(1.0 - driver_clutch * 1.18, 0.0, 1.0)
			shift_finish_event = true
			_shift_cooldown = 0.12 if is_downshift else 0.35
		else:
			clutch_engagement = 0.0

	# 2. Automatic transmission logic (driven by true ground speed — prevents wheelspin gear-hunting!)
	if auto_shift and not is_shifting and _shift_cooldown <= 0.0:
		var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
		var g_ratio := absf(get_gear_ratio(gear) * config.final_drive)
		var ground_rpm := absf(forward_speed_mps / wheel_r) * g_ratio * (60.0 / TAU)
		var net_spd := total_speed_mps if total_speed_mps >= 0.0 else absf(forward_speed_mps)
		_update_auto_shift(raw_throttle, raw_brake, forward_speed_mps, ground_rpm, net_spd)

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

	# 5. Compute driven axle angular velocity & physical clutch / clutch-kick state
	var ratio := get_gear_ratio(gear)
	var total_ratio := ratio * config.final_drive
	var front_avg_omega := (wheel_omegas[0] + wheel_omegas[1]) * 0.5
	var rear_avg_omega := (wheel_omegas[2] + wheel_omegas[3]) * 0.5
	var driven_omega := front_avg_omega * config.front_torque_split + rear_avg_omega * config.rear_torque_split

	var wheel_rpm := absf(driven_omega * total_ratio) * (60.0 / TAU)
	var pedal_engage := clampf(1.0 - driver_clutch * 1.18, 0.0, 1.0)
	clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, dt * 4.8)

	if is_shifting or gear == 0:
		clutch_engagement = 0.0
	elif driver_clutch > 0.04:
		clutch_engagement = move_toward(clutch_engagement, pedal_engage, dt * 18.0)
	else:
		if absf(forward_speed_mps) < 4.5 and eff_throttle > 0.05 and wheel_rpm < 2800.0:
			var target_launch := lerpf(0.60, 1.0, clampf(absf(forward_speed_mps) / 4.2, 0.0, 1.0))
			clutch_engagement = move_toward(clutch_engagement, target_launch, dt * 18.0)
		else:
			clutch_engagement = move_toward(clutch_engagement, 1.0, dt * 18.0)

	# Real flywheel kinetic energy dump when popping the clutch above wheel speed (clutch-kick!)
	if not is_shifting and gear != 0 and (clutch_engagement - _prev_clutch_eng) > 0.015 and rpm > wheel_rpm + 850.0:
		var rpm_excess := clampf((rpm - wheel_rpm - 650.0) / 3600.0, 0.0, 0.65)
		clutch_kick_boost = maxf(clutch_kick_boost, rpm_excess)
	_prev_clutch_eng = clutch_engagement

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
		# Stronger high-RPM engine braking gives natural lift-off nose weight transfer & corner turn-in
		var brake_t := -(22.0 + 0.020 * rpm) * (1.0 - eff_throttle)
		engine_torque = drive_t + brake_t

	# Idle governor
	if rpm < config.idle_rpm + 100.0 and eff_throttle < 0.05:
		engine_torque += (config.idle_rpm - rpm) * 0.3

	var free_rpm := rpm + (engine_torque / maxf(config.flywheel_inertia_kgm2, 0.10)) * dt * (60.0 / TAU) * 0.42
	if gear == 0:
		rpm = free_rpm
	elif is_shifting:
		# ECU rev-match blip on auto/no-clutch downshifts; manual clutch-in lets driver heel-toe blip freely
		if target_gear < gear and target_gear >= 1 and (auto_shift or not _shift_had_clutch):
			var next_ratio := absf(get_gear_ratio(target_gear) * config.final_drive)
			var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
			var match_rpm := clampf(absf(forward_speed_mps / wheel_r) * next_ratio * (60.0 / TAU), config.idle_rpm, config.redline_rpm * 0.96)
			rpm = lerpf(rpm, match_rpm, clampf(dt * 18.0, 0.0, 1.0))
		else:
			rpm = free_rpm
	elif clutch_engagement < 0.25:
		# Disengaged clutch lets engine rev freely & spool turbo for launches or clutch-kicks
		rpm = free_rpm
	else:
		# Spin-aware coupling: tracks driven wheel_rpm (72%) so burnouts & drifts climb naturally,
		# while _update_auto_shift stays pinned to ground_rpm to prevent gear hunting.
		var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
		var ground_rpm := absf(forward_speed_mps / wheel_r) * absf(total_ratio) * (60.0 / TAU)
		var launch_floor := config.idle_rpm + eff_throttle * 1800.0
		var ref_rpm := lerpf(ground_rpm, maxf(wheel_rpm, ground_rpm), 0.72)
		var coupled_rpm := maxf(ref_rpm, launch_floor if absf(forward_speed_mps) < 5.0 and wheel_rpm < 2400.0 else config.idle_rpm)
		var blend := clampf((clutch_engagement - 0.20) / 0.65, 0.0, 1.0)
		rpm = lerpf(free_rpm, lerpf(rpm, coupled_rpm, clampf(dt * 14.0, 0.0, 1.0)), blend)
	rpm = clampf(rpm, config.idle_rpm * 0.88, config.redline_rpm + 180.0)

	# 7. Output torque through half-shaft torsional spring-damper (7.2 Hz) & differentials
	var out_torques := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if gear == 0 or is_shifting or clutch_engagement < 0.05 or absf(total_ratio) < 0.01:
		_driveline_torque = lerpf(_driveline_torque, 0.0, clampf(dt * 18.0, 0.0, 1.0))
		_driveline_vel = lerpf(_driveline_vel, 0.0, clampf(dt * 18.0, 0.0, 1.0))
		return out_torques

	# Never let idle governor push the car when driver is not pressing gas!
	if eff_throttle < 0.02 and absf(forward_speed_mps) < 3.0:
		_driveline_torque = lerpf(_driveline_torque, 0.0, clampf(dt * 18.0, 0.0, 1.0))
		_driveline_vel = 0.0
		return out_torques

	var driveline_eff := 0.92
	var raw_wheel_torque := engine_torque * total_ratio * driveline_eff * clutch_engagement * (1.0 + clutch_kick_boost)
	# 2nd-order half-shaft torsion / lash compliance (85 rad/s ~13.5 Hz snappy shaft flex, zeta 0.68)
	var wn := 85.0
	var zeta := 0.68
	var accel_t := (raw_wheel_torque - _driveline_torque) * (wn * wn) - _driveline_vel * (2.0 * zeta * wn)
	_driveline_vel += accel_t * dt
	_driveline_torque += _driveline_vel * dt
	var total_wheel_torque := _driveline_torque

	# Rally/AWD handbrake rear decoupling + dynamic DCCD rear bias on throttle
	var eff_front_split := config.front_torque_split
	var eff_rear_split := config.rear_torque_split
	if config.differential_type == "dccd_lsd" and eff_throttle > 0.60 and handbrake_factor < 0.10:
		var shift_rear := clampf((eff_throttle - 0.60) * 0.14, 0.0, 0.05)
		eff_front_split = maxf(0.0, eff_front_split - shift_rear)
		eff_rear_split = minf(1.0, eff_rear_split + shift_rear)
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

	var diff_w := omega_left - omega_right
	var is_accel := axle_torque > 0.0

	match config.differential_type:
		"open":
			return Vector2(axle_torque * 0.5, axle_torque * 0.5)
		"locked":
			var lock_t := clampf(diff_w * 120.0, -absf(axle_torque) * 0.85, absf(axle_torque) * 0.85)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)
		"helical_lsd":
			# Torque-sensing FWD helical LSD: crisp accel lock without mid-corner lift-off binding
			var h_gain := 0.24 if is_accel else 0.08
			var h_bias := clampf(diff_w * h_gain * config.lsd_lock_ratio, -0.38 * config.lsd_lock_ratio, 0.38 * config.lsd_lock_ratio)
			return Vector2(axle_torque * (0.5 - h_bias), axle_torque * (0.5 + h_bias))
		_:
			# 1.5-way Clutch / Active / DCCD LSD: strong on-power lock for clean slides & donuts, gentle coast stability
			var lock_ratio := clampf(config.lsd_lock_ratio, 0.2, 0.95)
			var preload_nm := 48.0 * clampf(absf(diff_w) / 1.5, 0.0, 1.0) * signf(diff_w)
			var vel_gain := (0.28 if is_accel else 0.11) * lock_ratio
			var max_bias := absf(axle_torque) * (0.44 * lock_ratio)
			var lock_t := clampf(diff_w * vel_gain * absf(axle_torque) * 0.22 + preload_nm, -max_bias, max_bias)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)


func _update_auto_shift(raw_throttle: float, raw_brake: float, forward_speed_mps: float, ground_rpm: float, net_speed_mps: float = 0.0) -> void:
	if gear == -1:
		# Only shift out of Reverse when player presses forward throttle and is nearly stopped
		if raw_throttle > 0.15 and raw_brake < 0.05 and forward_speed_mps > -1.0:
			_begin_shift(1)
		return

	if gear >= 1:
		# Only engage Reverse when truly near a stop in ALL axes (never while drifting sideways or airborne!)
		if raw_brake > 0.25 and raw_throttle < 0.05 and forward_speed_mps < 0.4 and net_speed_mps < 1.5:
			_begin_shift(-1)
			return

		# Use true ground-speed RPM with wide hysteresis; under braking, downshift proactively like a sport DSG
		var upshift_rpm := lerpf(config.redline_rpm * 0.62, config.redline_rpm * 0.92, clampf(raw_throttle, 0.0, 1.0))
		var downshift_rpm := lerpf(config.idle_rpm + 1150.0, config.redline_rpm * 0.44, clampf(raw_throttle, 0.0, 1.0))
		if raw_brake > 0.15:
			downshift_rpm = maxf(downshift_rpm, lerpf(config.redline_rpm * 0.34, config.redline_rpm * 0.48, clampf(raw_brake, 0.0, 1.0)))

		if ground_rpm >= upshift_rpm and raw_throttle > 0.08 and gear < config.gear_ratios.size():
			_begin_shift(gear + 1)
		elif ground_rpm <= downshift_rpm and gear > 1:
			var cur_r := maxf(absf(get_gear_ratio(gear)), 0.01)
			var next_r := absf(get_gear_ratio(gear - 1))
			if ground_rpm * (next_r / cur_r) < config.redline_rpm * 0.88:
				_begin_shift(gear - 1)
	elif gear == 0:
		if raw_throttle > 0.15:
			_begin_shift(1)
		elif raw_brake > 0.25 and forward_speed_mps < 0.4:
			_begin_shift(-1)
