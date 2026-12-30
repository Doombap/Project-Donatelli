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
var intercooler_temp_c: float = 35.0
var oil_temp_c: float = 82.0
var clutch_temp_c: float = 55.0
var clutch_fade_mult: float = 1.0
var fuel_l: float = 35.0
var fuel_max_l: float = 50.0
var active_front_split: float = 0.35
var active_rear_split: float = 0.65
var effective_brake_out: float = 0.0
var clutch_kick_boost: float = 0.0

var _shift_cooldown: float = 0.0
var _prev_clutch_eng: float = 1.0
var _clutch_release_window: float = 0.0
var _shift_had_clutch: bool = false
var _auto_clutch_ramp: float = 1.0
var _driveline_torque: float = 0.0
var _driveline_vel: float = 0.0


func _init(cfg: VehicleConfig) -> void:
	config = cfg
	rpm = cfg.idle_rpm
	fuel_max_l = maxf(cfg.fuel_capacity_l, 10.0)
	fuel_l = fuel_max_l * 0.70
	active_front_split = cfg.front_torque_split
	active_rear_split = cfg.rear_torque_split


func get_fuel_mass_kg() -> float:
	return fuel_l * 0.74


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
	total_speed_mps: float = -1.0,
	abs_g_lat: float = 0.0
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
			elif (is_downshift and sync_rpm > config.redline_rpm * 1.04) or (is_downshift and not _shift_had_clutch and rpm_diff > 2000.0):
				last_shift_quality = "GRIND"
				last_shift_severity = 0.85
			elif not _shift_had_clutch and raw_throttle > 0.55:
				last_shift_quality = "ROUGH"
				last_shift_severity = 0.36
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
			if auto_shift and is_downshift:
				# Smooth PDK-style auto downshift: complete rev-match and ramp clutch engagement smoothly
				rpm = clampf(sync_rpm, config.idle_rpm, config.redline_rpm * 0.96)
				_auto_clutch_ramp = 0.35
				clutch_engagement = _auto_clutch_ramp
			else:
				_auto_clutch_ramp = 1.0
				clutch_engagement = 1.0 if driver_clutch < 0.20 else clampf(1.0 - driver_clutch * 1.18, 0.0, 1.0)
			shift_finish_event = true
			if auto_shift:
				_shift_cooldown = 0.30 if is_downshift else 0.35
			else:
				_shift_cooldown = 0.12 if is_downshift else 0.35
		else:
			clutch_engagement = 0.0
	elif _auto_clutch_ramp < 1.0:
		_auto_clutch_ramp = move_toward(_auto_clutch_ramp, 1.0, dt * 4.5)
		clutch_engagement = minf(clutch_engagement, _auto_clutch_ramp)

	# 2. Automatic transmission logic (driven by true ground speed — prevents wheelspin gear-hunting!)
	if auto_shift and not is_shifting and _shift_cooldown <= 0.0:
		var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
		var g_ratio := absf(get_gear_ratio(gear) * config.final_drive)
		var ground_rpm := absf(forward_speed_mps / wheel_r) * g_ratio * (60.0 / TAU)
		var net_spd := total_speed_mps if total_speed_mps >= 0.0 else absf(forward_speed_mps)
		_update_auto_shift(raw_throttle, raw_brake, forward_speed_mps, ground_rpm, net_spd, abs_g_lat)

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
		var span := maxf(config.turbo_full_rpm - config.turbo_spool_rpm, 400.0)
		var spool_t := clampf((rpm - config.turbo_spool_rpm) / span, 0.0, 1.0)
		var target_boost := spool_t * eff_throttle * config.turbo_max_boost_bar
		var rate := config.turbo_spool_rate if target_boost >= turbo_boost_bar else (config.turbo_spool_rate * 1.4)
		turbo_boost_bar = lerpf(turbo_boost_bar, target_boost, clampf(dt * rate, 0.0, 1.0))
		# Intercooler heat soak under sustained high boost vs airflow cooling
		var ic_heat := clampf(turbo_boost_bar / maxf(config.turbo_max_boost_bar, 0.5), 0.0, 1.2) * 3.2
		var ic_cool := (intercooler_temp_c - 30.0) * (0.04 + clampf(absf(forward_speed_mps) / 40.0, 0.0, 0.14))
		intercooler_temp_c = clampf(intercooler_temp_c + (ic_heat - ic_cool) * dt, 28.0, 95.0)
	else:
		turbo_boost_bar = 0.0
		intercooler_temp_c = 32.0
	vtec_active = (config.aspiration == "NA_VTEC" and rpm >= 5800.0 and eff_throttle > 0.55)

	# Engine oil thermal state & realistic fuel consumption
	var load_frac := clampf((rpm / maxf(config.redline_rpm, 1000.0)) * (0.25 + 0.75 * eff_throttle), 0.0, 1.2)
	var oil_cool := (oil_temp_c - 75.0) * (0.012 + clampf(absf(forward_speed_mps) / 50.0, 0.0, 0.035))
	oil_temp_c = clampf(oil_temp_c + (load_frac * 2.2 - oil_cool) * dt, 65.0, 128.0)
	var fuel_rate_lps := (0.0005 + (rpm / 7500.0) * (0.0012 + 0.0085 * eff_throttle)) * (config.peak_power_kw / 180.0)
	fuel_l = maxf(fuel_l - fuel_rate_lps * dt, 0.5)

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
	var pedal_engage := clampf(1.0 - driver_clutch * 1.15, 0.0, 1.0)

	if is_shifting or gear == 0:
		clutch_engagement = 0.0
	elif driver_clutch > 0.04:
		clutch_engagement = move_toward(clutch_engagement, pedal_engage, dt * 24.0)
	elif not auto_shift:
		# Manual mode: direct full clutch engagement when pedal is released
		clutch_engagement = move_toward(clutch_engagement, 1.0, dt * 24.0)
	else:
		# Auto mode: RPM-coupled launch clutch slip keeps engine in its torque/boost band off the line
		var launch_target_rpm := maxf(config.turbo_full_rpm, 3200.0) if config.aspiration.begins_with("turbo") else clampf(config.redline_rpm * 0.45, 2800.0, 4600.0)
		if absf(forward_speed_mps) < 8.5 and eff_throttle > 0.25 and wheel_rpm < launch_target_rpm:
			var rpm_ready := clampf((rpm - (launch_target_rpm - 1100.0)) / 1200.0, 0.0, 1.0)
			var spd_lock := clampf(absf(forward_speed_mps) / 7.5, 0.0, 1.0)
			var target_launch := maxf(lerpf(0.06, config.auto_launch_clutch_min, rpm_ready), spd_lock)
			var cl_rate := 10.0 if target_launch > clutch_engagement else 20.0
			clutch_engagement = move_toward(clutch_engagement, target_launch, dt * cl_rate)
		else:
			clutch_engagement = move_toward(clutch_engagement, 1.0, dt * 18.0)

	# Genuine clutch-release window: prevents normal acceleration from falsely firing clutch_kick_boost!
	if _prev_clutch_eng < 0.72 and clutch_engagement > _prev_clutch_eng + 0.01:
		_clutch_release_window = 0.45
	else:
		_clutch_release_window = maxf(0.0, _clutch_release_window - dt)

	# Clutch disc friction heating & high-temp slip fade
	var rpm_slip := absf(rpm - wheel_rpm)
	var clutch_heat := 0.0
	if clutch_engagement > 0.06 and clutch_engagement < 0.94 and rpm_slip > 220.0:
		clutch_heat = clampf(rpm_slip / 3000.0, 0.0, 1.8) * clutch_engagement * (1.0 - clutch_engagement) * 4.0 * 48.0
	var clutch_cool := (clutch_temp_c - 50.0) * (0.045 + clampf(absf(forward_speed_mps) / 60.0, 0.0, 0.04))
	clutch_temp_c = clampf(clutch_temp_c + (clutch_heat - clutch_cool) * dt, 45.0, 460.0)
	clutch_fade_mult = 1.0 if clutch_temp_c < 260.0 else clampf(1.0 - (clutch_temp_c - 260.0) / 700.0, 0.78, 1.0)

	# 6. Engine torque (dyno curve + turbo boost + intercooler heat soak + rev limiter + idle governor)
	var raw_torque := config.sample_engine_torque(rpm)
	if config.aspiration.begins_with("turbo"):
		var boost_norm := clampf(turbo_boost_bar / maxf(config.turbo_max_boost_bar, 0.5), 0.0, 1.0)
		var ic_soak := 1.0 - clampf((intercooler_temp_c - 60.0) / 450.0, 0.0, 0.06)
		raw_torque *= lerpf(0.82, 1.05, boost_norm) * ic_soak
	var engine_torque := 0.0
	if rev_limiter_cut > 0.0:
		engine_torque = -raw_torque * 0.15
	else:
		var drive_t := raw_torque * eff_throttle
		# Realistic petrol engine pumping/friction braking (~12-38 Nm crank -> ~0.07-0.11 G coasting decel)
		var brake_t := -(6.0 + 0.0045 * rpm) * (1.0 - eff_throttle)
		engine_torque = drive_t + brake_t

	# Idle governor (keeps engine smoothly at idle_rpm without pushing car forward)
	var idle_gov := 0.0
	if rpm < config.idle_rpm + 120.0 and eff_throttle < 0.05:
		idle_gov = (config.idle_rpm - rpm) * 0.35

	# 7. Unified Physical Clutch Plate Torque Coupler (true conservation of angular momentum!)
	# - Clutch pressed (0.0): t_clutch = 0 -> engine revs freely into turbo/VTEC band
	# - Partial clutch (0.2-0.7): t_clutch capped by clutch_capacity -> RPM floats up while feeding smooth torque!
	# - Clutch dump / kick (1.0): t_clutch hits up to 1.55x peak_torque -> flywheel kinetic energy transfers cleanly into wheels!
	var i_fly := maxf(config.flywheel_inertia_kgm2, 0.14)
	var omega_e := rpm * (TAU / 60.0)
	var omega_gb := maxf(driven_omega * total_ratio, 0.0)
	var t_clutch := 0.0

	if gear == 0 or absf(total_ratio) < 0.01:
		omega_e += ((engine_torque + idle_gov) / i_fly) * dt * 0.72
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, dt * 6.0)
	elif is_shifting:
		# ECU rev-match blip on auto/no-clutch downshifts; manual clutch-in lets driver heel-toe blip freely
		if target_gear < gear and target_gear >= 1 and (auto_shift or not _shift_had_clutch):
			var next_ratio := absf(get_gear_ratio(target_gear) * config.final_drive)
			var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
			var match_omega := clampf(absf(forward_speed_mps / wheel_r) * next_ratio, config.idle_rpm * (TAU / 60.0), config.redline_rpm * 0.96 * (TAU / 60.0))
			omega_e = lerpf(omega_e, match_omega, clampf(dt * 28.0, 0.0, 1.0))
		else:
			omega_e += ((engine_torque + idle_gov) / i_fly) * dt * 0.72
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, dt * 6.0)
	elif clutch_engagement < 0.04:
		omega_e += ((engine_torque + idle_gov) / i_fly) * dt * 0.72
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, dt * 4.0)
	else:
		# Zero idle creep when off throttle at standstill
		if eff_throttle < 0.02 and rpm <= config.idle_rpm + 280.0 and absf(forward_speed_mps) < 2.5:
			t_clutch = 0.0
			omega_e += ((engine_torque + idle_gov) / i_fly) * dt * 0.72
			clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, dt * 6.0)
		else:
			var clutch_cap := config.peak_torque_nm * 1.55 * clutch_engagement * clutch_fade_mult
			# Realistic overrun/downshift negative torque cap (~35% of peak torque) so rough downshifts
			# give authentic engine braking without locking driven wheels to -50..-100% slip (bypassing ABS)
			var clutch_neg_cap := config.peak_torque_nm * 0.35 * clutch_engagement * clutch_fade_mult
			var k_cl := (i_fly * 30.0) * clutch_engagement
			t_clutch = clampf(engine_torque * clutch_engagement + k_cl * (omega_e - omega_gb), -clutch_neg_cap, clutch_cap)
			# Engine flywheel reacts to the exact opposite torque (-t_clutch): true angular momentum conservation!
			var net_eng_t := (engine_torque + idle_gov) - t_clutch
			omega_e += (net_eng_t / i_fly) * dt * 0.85
			# Track real flywheel energy dump ONLY during an actual clutch release (no false triggers!)
			var dump_norm := clampf((t_clutch - maxf(engine_torque, 0.0)) / maxf(config.peak_torque_nm, 100.0), 0.0, 1.0)
			if _clutch_release_window > 0.0 and dump_norm > 0.12 and eff_throttle > 0.15:
				clutch_kick_boost = maxf(clutch_kick_boost, dump_norm)
			else:
				clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, dt * 4.5)

	_prev_clutch_eng = clutch_engagement
	rpm = clampf(omega_e * (60.0 / TAU), config.idle_rpm * 0.88, config.redline_rpm + 180.0)

	# 8. Output torque through half-shaft torsional spring-damper & differentials
	var out_torques := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if gear == 0 or is_shifting or clutch_engagement < 0.04 or absf(total_ratio) < 0.01 or absf(t_clutch) < 0.01:
		_driveline_torque = lerpf(_driveline_torque, 0.0, clampf(dt * 18.0, 0.0, 1.0))
		_driveline_vel = lerpf(_driveline_vel, 0.0, clampf(dt * 18.0, 0.0, 1.0))
		return out_torques

	var driveline_eff := 0.92
	var raw_wheel_torque := t_clutch * total_ratio * driveline_eff
	# 2nd-order half-shaft torsion / lash compliance (85 rad/s ~13.5 Hz snappy shaft flex, zeta 0.68)
	var wn := 85.0
	var zeta := 0.68
	var accel_t := (raw_wheel_torque - _driveline_torque) * (wn * wn) - _driveline_vel * (2.0 * zeta * wn)
	_driveline_vel += accel_t * dt
	_driveline_torque += _driveline_vel * dt
	var total_wheel_torque := _driveline_torque

	# 3-Diff Architecture: Center Diff / DCCD active slip-based torque transfer + handbrake rear decoupling
	var eff_front_split := config.front_torque_split
	var eff_rear_split := config.rear_torque_split
	if config.center_diff_type == "dccd" and handbrake_factor < 0.10:
		if eff_throttle > 0.25:
			# Real Subaru DCCD: shifts slightly rearward when front washes out,
			# and locks toward 50/50 when rear spins faster than front so AWD pulls straight!
			var front_spin := maxf(absf(front_avg_omega) - absf(rear_avg_omega), 0.0)
			var rear_spin := maxf(absf(rear_avg_omega) - absf(front_avg_omega), 0.0)
			var slip_rear := clampf(front_spin * 0.04, 0.0, 0.12)
			var slip_front := clampf(rear_spin * 0.14, 0.0, 0.25)
			eff_front_split = clampf(eff_front_split - slip_rear + slip_front, 0.25, 0.55)
			eff_rear_split = 1.0 - eff_front_split
		elif eff_throttle <= 0.15:
			# Overrun / engine braking: stabilize toward 50/50 so off-throttle deceleration doesn't overload rear axle
			var overrun_blend := clampf((0.15 - eff_throttle) / 0.15, 0.0, 1.0)
			eff_front_split = lerpf(eff_front_split, 0.50, overrun_blend)
			eff_rear_split = 1.0 - eff_front_split
	if handbrake_factor > 0.05:
		var decouple := clampf(handbrake_factor * 1.4, 0.0, 1.0)
		eff_rear_split *= (1.0 - decouple)
	active_front_split = eff_front_split
	active_rear_split = eff_rear_split

	var front_axle_torque := total_wheel_torque * eff_front_split
	var rear_axle_torque := total_wheel_torque * eff_rear_split

	var front_split := _apply_differential(front_axle_torque, wheel_omegas[0], wheel_omegas[1], config.front_diff_type, config.front_lsd_lock)
	var rear_split := _apply_differential(rear_axle_torque, wheel_omegas[2], wheel_omegas[3], config.rear_diff_type, config.rear_lsd_lock)

	out_torques[0] = front_split.x
	out_torques[1] = front_split.y
	out_torques[2] = rear_split.x
	out_torques[3] = rear_split.y
	return out_torques


func _apply_differential(axle_torque: float, omega_left: float, omega_right: float, diff_type: String = "open", lock_setting: float = 0.45) -> Vector2:
	if absf(axle_torque) < 0.01:
		return Vector2.ZERO

	var diff_w := omega_left - omega_right
	var is_accel := axle_torque > 0.0

	match diff_type:
		"open":
			return Vector2(axle_torque * 0.5, axle_torque * 0.5)
		"locked":
			var lock_t := clampf(diff_w * 120.0, -absf(axle_torque) * 0.85, absf(axle_torque) * 0.85)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)
		"helical_lsd":
			# Torque-sensing helical LSD: pulls cleanly on power, ZERO coast lock so front turns in effortlessly
			if not is_accel:
				return Vector2(axle_torque * 0.5, axle_torque * 0.5)
			var h_bias := clampf(diff_w * 0.24 * lock_setting, -0.38 * lock_setting, 0.38 * lock_setting)
			return Vector2(axle_torque * (0.5 - h_bias), axle_torque * (0.5 + h_bias))
		_:
			# 1.5-way Clutch / Active LSD: strong accel lock + preload for drifts/donuts, gentle coast stability
			var lock_ratio := clampf(lock_setting, 0.2, 0.95)
			var preload_nm := 48.0 * clampf(absf(diff_w) / 1.5, 0.0, 1.0) * signf(diff_w)
			var vel_gain := (0.28 if is_accel else 0.11) * lock_ratio
			var max_bias := absf(axle_torque) * (0.44 * lock_ratio)
			var lock_t := clampf(diff_w * vel_gain * absf(axle_torque) * 0.22 + preload_nm, -max_bias, max_bias)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)


func _update_auto_shift(raw_throttle: float, raw_brake: float, forward_speed_mps: float, ground_rpm: float, net_speed_mps: float = 0.0, abs_g_lat: float = 0.0) -> void:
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

		# Use true ground-speed RPM with wide hysteresis; full throttle revs cleanly near redline (0.965x)
		var upshift_rpm := lerpf(config.redline_rpm * 0.62, config.redline_rpm * 0.965, clampf(raw_throttle, 0.0, 1.0))
		var downshift_rpm := lerpf(config.idle_rpm + 1150.0, config.redline_rpm * 0.44, clampf(raw_throttle, 0.0, 1.0))
		if raw_brake > 0.15:
			downshift_rpm = maxf(downshift_rpm, lerpf(config.redline_rpm * 0.34, config.redline_rpm * 0.48, clampf(raw_brake, 0.0, 1.0)))

		var high_g_corner := abs_g_lat > 0.65
		var allow_downshift := (not high_g_corner and (raw_brake > 0.15 or abs_g_lat <= 0.40)) or (ground_rpm < config.redline_rpm * 0.28)
		if (ground_rpm >= upshift_rpm or (rpm >= config.redline_rpm * 0.96 and ground_rpm >= config.redline_rpm * 0.72)) and raw_throttle > 0.08 and gear < config.gear_ratios.size():
			_begin_shift(gear + 1)
		elif ground_rpm <= downshift_rpm and gear > 1 and allow_downshift:
			var cur_r := maxf(absf(get_gear_ratio(gear)), 0.01)
			var next_r := absf(get_gear_ratio(gear - 1))
			if ground_rpm * (next_r / cur_r) < config.redline_rpm * 0.85:
				_begin_shift(gear - 1)
	elif gear == 0:
		if raw_throttle > 0.15:
			_begin_shift(1)
		elif raw_brake > 0.25 and forward_speed_mps < 0.4:
			_begin_shift(-1)
