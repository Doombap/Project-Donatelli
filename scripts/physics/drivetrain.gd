class_name VehicleDrivetrain
extends RefCounted

## 1:1 Coupled Engine, Turbo/PHEV/VTEC, Regularized Coulomb Clutch, Multi-Gear
## Transmission, and 3-Diff (Front / Center DCCD-Viscous / Rear) Simulation.
## Designed for 4x sub-stepped (480 Hz) coupled integration with VehicleWheel.

var config: VehicleConfig

var rpm: float = 850.0
var gear: int = 1 ## -1 = Reverse, 0 = Neutral, 1..N = Forward gears
var auto_shift: bool = true
var feel_mode: int = 1 ## 0 = SIM (pure 1:1), 1 = PRO_FEEL (default), 2 = DRIFT_FUN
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
var turbo_boost_bar: float = 0.0 ## Positive turbo boost pressure (bar)
var manifold_pressure_bar: float = -0.55 ## Full intake manifold gauge pressure (vacuum .. boost bar)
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
var last_engine_torque_nm: float = 0.0
var last_clutch_torque_nm: float = 0.0

var _shift_cooldown: float = 0.0
var _prev_clutch_eng: float = 1.0
var _clutch_release_window: float = 0.0
var _shift_had_clutch: bool = false
var _auto_clutch_ramp: float = 1.0
var _driveline_torque: float = 0.0
var _driveline_vel: float = 0.0
var _eff_throttle: float = 0.0
var _tick_forward_speed: float = 0.0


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


func begin_physics_tick(
	dt: float,
	raw_throttle: float,
	raw_brake: float,
	forward_speed_mps: float,
	wheel_omegas: PackedFloat32Array,
	tcs_cut: float,
	driver_clutch: float = 0.0,
	total_speed_mps: float = -1.0,
	abs_g_lat: float = 0.0
) -> void:
	## Runs once per 120 Hz physics tick: shift state machine, auto gearbox, turbo/boost/vacuum, thermals, fuel.
	shift_clunk_event = false
	shift_finish_event = false
	_shift_cooldown = maxf(0.0, _shift_cooldown - dt)
	_tick_forward_speed = forward_speed_mps

	var front_avg_omega0 := (wheel_omegas[0] + wheel_omegas[1]) * 0.5
	var rear_avg_omega0 := (wheel_omegas[2] + wheel_omegas[3]) * 0.5
	var driven_omega0 := front_avg_omega0 * config.front_torque_split + rear_avg_omega0 * config.rear_torque_split

	# 1. Shift timer + mechanical synchro shift quality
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
			if auto_shift:
				# Smooth PDK/sport auto shift: complete rev-match & brief progressive clutch take-up (zero 1-tick shock spike!)
				rpm = clampf(sync_rpm, config.idle_rpm, config.redline_rpm * 0.96)
				_auto_clutch_ramp = 0.42 if is_downshift else 0.55
				clutch_engagement = _auto_clutch_ramp
			else:
				_auto_clutch_ramp = 1.0
				clutch_engagement = 1.0 if driver_clutch < 0.20 else clampf(1.0 - driver_clutch * 1.18, 0.0, 1.0)
			shift_finish_event = true
			_shift_cooldown = (0.30 if is_downshift else 0.32) if auto_shift else (0.12 if is_downshift else 0.32)
		else:
			clutch_engagement = 0.0
	elif _auto_clutch_ramp < 1.0:
		_auto_clutch_ramp = move_toward(_auto_clutch_ramp, 1.0, dt * 8.5)

	# 2. Automatic transmission (ground-speed driven — prevents wheelspin gear hunting)
	if auto_shift and not is_shifting and _shift_cooldown <= 0.0:
		var wheel_r := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
		var g_ratio := absf(get_gear_ratio(gear) * config.final_drive)
		var ground_rpm := absf(forward_speed_mps / wheel_r) * g_ratio * (60.0 / TAU)
		var net_spd := total_speed_mps if total_speed_mps >= 0.0 else absf(forward_speed_mps)
		_update_auto_shift(raw_throttle, raw_brake, forward_speed_mps, ground_rpm, net_spd, abs_g_lat)

	# Auto-Reverse pedal swap (S drives backwards, W brakes)
	var drive_pedal := raw_throttle
	var brake_pedal := raw_brake
	if auto_shift and gear == -1:
		drive_pedal = raw_brake
		brake_pedal = raw_throttle
	effective_brake_out = brake_pedal

	# 3. Effective throttle, Turbo spool, Intake Manifold Vacuum, VTEC, Thermals & Fuel
	_eff_throttle = clampf(drive_pedal * (1.0 - tcs_cut), 0.0, 1.0)
	if is_shifting:
		_eff_throttle *= 0.12
	throttle_load = _eff_throttle

	var rpm_frac := clampf(rpm / maxf(config.redline_rpm, 1000.0), 0.0, 1.1)
	var vacuum_bar := -(0.35 + 0.35 * rpm_frac) * (1.0 - clampf(_eff_throttle * 2.2, 0.0, 1.0))

	if config.aspiration.begins_with("turbo"):
		var span := maxf(config.turbo_full_rpm - config.turbo_spool_rpm, 400.0)
		var spool_t := clampf((rpm - config.turbo_spool_rpm) / span, 0.0, 1.0)
		var target_boost := spool_t * _eff_throttle * config.turbo_max_boost_bar
		var rate := config.turbo_spool_rate if target_boost >= turbo_boost_bar else (config.turbo_spool_rate * 1.55)
		turbo_boost_bar = lerpf(turbo_boost_bar, target_boost, clampf(dt * rate, 0.0, 1.0))
		manifold_pressure_bar = lerpf(manifold_pressure_bar, turbo_boost_bar + vacuum_bar, clampf(dt * 14.0, 0.0, 1.0))

		var stock_max := maxf(config.stock_turbo_max_boost_bar, 0.4)
		var ic_heat := clampf(turbo_boost_bar / stock_max, 0.0, 1.5) * 3.2
		var ic_cool := (intercooler_temp_c - 30.0) * (0.04 + clampf(absf(forward_speed_mps) / 40.0, 0.0, 0.14))
		intercooler_temp_c = clampf(intercooler_temp_c + (ic_heat - ic_cool) * dt, 28.0, 95.0)
	else:
		turbo_boost_bar = 0.0
		manifold_pressure_bar = lerpf(manifold_pressure_bar, vacuum_bar, clampf(dt * 14.0, 0.0, 1.0))
		intercooler_temp_c = 32.0

	vtec_active = (config.aspiration == "NA_VTEC" and rpm >= 5800.0 and _eff_throttle > 0.55)

	# Engine oil thermal state & fuel consumption
	var load_frac := clampf(rpm_frac * (0.25 + 0.75 * _eff_throttle), 0.0, 1.2)
	var oil_cool := (oil_temp_c - 75.0) * (0.012 + clampf(absf(forward_speed_mps) / 50.0, 0.0, 0.035))
	oil_temp_c = clampf(oil_temp_c + (load_frac * 2.2 - oil_cool) * dt, 65.0, 128.0)
	var fuel_rate_lps := (0.0005 + (rpm / 7500.0) * (0.0012 + 0.0085 * _eff_throttle)) * (config.peak_power_kw / 180.0)
	fuel_l = maxf(fuel_l - fuel_rate_lps * dt, 0.5)

	# 4. Clutch engagement schedule (driver pedal / auto-launch slip modulation) & clutch thermal fade
	var total_ratio := get_gear_ratio(gear) * config.final_drive
	var wheel_rpm := absf(driven_omega0 * total_ratio) * (60.0 / TAU)
	var pedal_engage := clampf(1.0 - driver_clutch * 1.18, 0.0, 1.0)

	if is_shifting or gear == 0:
		clutch_engagement = 0.0
	elif driver_clutch > 0.04:
		clutch_engagement = move_toward(clutch_engagement, pedal_engage, dt * 28.0)
	elif not auto_shift:
		clutch_engagement = move_toward(clutch_engagement, 1.0, dt * 26.0)
	else:
		# Physics-exact torque-reserve auto-launch clutch:
		# Reserves just enough engine torque (I_fly * d_omega / tau) to spin the flywheel cleanly up to
		# launch_target_rpm in ~0.18s while transmitting all remaining engine torque into forward acceleration!
		var launch_target_rpm := (
			maxf(config.turbo_full_rpm * 0.78, 1950.0) if "phev" in config.aspiration
			else (maxf(config.turbo_full_rpm * 1.15, 3100.0) if config.aspiration.begins_with("turbo")
			else clampf(config.redline_rpm * 0.62, 4800.0, 5600.0))
		)
		var launch_spd_limit := (14.5 if not config.aspiration.begins_with("turbo") else 9.5) if feel_mode == 0 else (6.0 if not config.aspiration.begins_with("turbo") else 5.2)
		if absf(forward_speed_mps) < launch_spd_limit and wheel_rpm < launch_target_rpm * (0.96 if feel_mode == 0 else 0.85):
			if _eff_throttle > 0.08:
				var i_fly_l := maxf(config.flywheel_inertia_kgm2, 0.07)
				var t_eng_est := config.sample_engine_torque(rpm) * _eff_throttle
				var omega_need := maxf((launch_target_rpm - rpm) * (TAU / 60.0), 0.0)
				# Reserve flywheel accel torque so RPM climbs cleanly without starving initial launch bite
				var t_reserve := i_fly_l * (omega_need / 0.16)
				var min_trans_frac := 0.24 if "phev" in config.aspiration else (0.36 if config.aspiration.begins_with("turbo") else 0.52)
				var t_want := maxf(t_eng_est - t_reserve, t_eng_est * min_trans_frac)
				# Once at/above launch_target_rpm, allow up to 1.25x engine torque to hold launch RPM & pull hard
				if rpm >= launch_target_rpm - 250.0:
					t_want = t_eng_est * lerpf(0.98, 1.28, clampf((rpm - (launch_target_rpm - 250.0)) / 500.0, 0.0, 1.0))
				var clutch_max_base := maxf(config.peak_torque_nm * 2.10, 420.0) * clutch_fade_mult
				var spd_lock := clampf(absf(forward_speed_mps) / launch_spd_limit, 0.0, 1.0)
				var target_launch := maxf(clampf(t_want / maxf(clutch_max_base, 100.0), 0.06, 0.98), spd_lock * spd_lock * spd_lock)
				clutch_engagement = move_toward(clutch_engagement, target_launch, dt * 36.0)
			else:
				clutch_engagement = move_toward(clutch_engagement, 0.0, dt * 16.0)
		else:
			clutch_engagement = move_toward(clutch_engagement, 1.0, dt * 20.0)

	if _auto_clutch_ramp < 1.0:
		clutch_engagement = minf(clutch_engagement, _auto_clutch_ramp)

	# Track genuine clutch release window (for clutch-kick telemetry / TCS yield)
	if _prev_clutch_eng < 0.72 and clutch_engagement > _prev_clutch_eng + 0.01:
		_clutch_release_window = 0.48
	else:
		_clutch_release_window = maxf(0.0, _clutch_release_window - dt)
	_prev_clutch_eng = clutch_engagement

	var rpm_slip := absf(rpm - wheel_rpm)
	var clutch_heat := 0.0
	if clutch_engagement > 0.06 and clutch_engagement < 0.94 and rpm_slip > 220.0:
		clutch_heat = clampf(rpm_slip / 3000.0, 0.0, 1.8) * clutch_engagement * (1.0 - clutch_engagement) * 4.0 * 48.0
	var clutch_cool := (clutch_temp_c - 50.0) * (0.045 + clampf(absf(forward_speed_mps) / 60.0, 0.0, 0.04))
	clutch_temp_c = clampf(clutch_temp_c + (clutch_heat - clutch_cool) * dt, 45.0, 460.0)
	clutch_fade_mult = 1.0 if clutch_temp_c < 260.0 else clampf(1.0 - (clutch_temp_c - 260.0) / 700.0, 0.78, 1.0)


func step_substep(
	sub_dt: float,
	wheel_omegas: PackedFloat32Array,
	wheel_inertias: PackedFloat32Array,
	wheel_road_torques: PackedFloat32Array,
	handbrake_factor: float = 0.0
) -> PackedFloat32Array:
	## Runs 4x per 120 Hz physics tick (480 Hz): exact coupled flywheel-clutch-diff ODE!
	if rev_limiter_cut > 0.0:
		rev_limiter_cut = maxf(0.0, rev_limiter_cut - sub_dt)
	if rpm >= config.redline_rpm:
		rev_limiter_cut = 0.052

	# 1. Sample dyno torque curve with real boost-pressure scaling (CarPlay Max Boost slider genuinely changes torque!)
	var raw_torque := config.sample_engine_torque(rpm)
	if config.aspiration.begins_with("turbo"):
		var stock_max := maxf(config.stock_turbo_max_boost_bar, 0.4)
		var boost_vs_stock := maxf(turbo_boost_bar, 0.0) / stock_max
		var ic_soak := 1.0 - clampf((intercooler_temp_c - 60.0) / 450.0, 0.0, 0.06)
		var off_boost := 0.94 if "phev" in config.aspiration else 0.80
		var boost_mult := 1.0
		if boost_vs_stock <= 1.0:
			boost_mult = lerpf(off_boost, 1.0, boost_vs_stock)
		else:
			# Raising max boost above stock in CarPlay scales torque realistically (~+32% per +100% boost)
			boost_mult = 1.0 + clampf(boost_vs_stock - 1.0, 0.0, 0.8) * 0.32
		raw_torque *= boost_mult * ic_soak

	var engine_torque := 0.0
	if rev_limiter_cut > 0.0:
		engine_torque = -raw_torque * 0.14
	else:
		# Smooth soft-limiter roll-off in last 100 RPM before redline
		var soft_lim := clampf((config.redline_rpm + 20.0 - rpm) / 110.0, 0.0, 1.0)
		var drive_t := raw_torque * _eff_throttle * soft_lim
		# Stronger overrun engine braking in PRO_FEEL/DRIFT_FUN for authentic lift-off weight transfer & apex tuck-in
		var brake_t := (-(6.5 + 0.0048 * rpm) if feel_mode == 0 else -(12.0 + 0.0115 * rpm)) * (1.0 - _eff_throttle)
		engine_torque = drive_t + brake_t
	last_engine_torque_nm = engine_torque

	# Proportional idle-air-control governor (holds idle cleanly, never pushes car forward)
	var idle_gov := 0.0
	if rpm < config.idle_rpm + 120.0 and _eff_throttle < 0.05:
		idle_gov = (config.idle_rpm - rpm) * 0.42

	# 2. Exact Two-Inertia Regularized Coulomb Clutch Coupler
	var total_ratio := get_gear_ratio(gear) * config.final_drive
	var abs_ratio := absf(total_ratio)
	var front_avg_omega := (wheel_omegas[0] + wheel_omegas[1]) * 0.5
	var rear_avg_omega := (wheel_omegas[2] + wheel_omegas[3]) * 0.5

	# Decouple rear axle on AWD when handbrake is pulled
	var eff_front_split := config.front_torque_split
	var eff_rear_split := config.rear_torque_split
	var hb_decouple := clampf(handbrake_factor * 1.45, 0.0, 1.0) if handbrake_factor > 0.05 else 0.0
	if hb_decouple > 0.0 and eff_front_split > 0.05 and eff_rear_split > 0.05:
		eff_rear_split *= (1.0 - hb_decouple)
	var split_sum := maxf(eff_front_split + eff_rear_split, 0.001)
	var driven_omega := (front_avg_omega * eff_front_split + rear_avg_omega * eff_rear_split) / split_sum

	var i_fly := maxf(config.flywheel_inertia_kgm2, 0.07)
	var omega_e := rpm * (TAU / 60.0)
	var omega_gb := clampf(driven_omega * total_ratio, -300.0, 1200.0)
	var t_clutch := 0.0

	if gear == 0 or abs_ratio < 0.01:
		omega_e += ((engine_torque + idle_gov) / i_fly) * sub_dt
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, sub_dt * 6.0)
	elif is_shifting:
		if target_gear >= 1 and (auto_shift or (target_gear < gear and not _shift_had_clutch)):
			var next_ratio := absf(get_gear_ratio(target_gear) * config.final_drive)
			var wr := maxf(config.rear_radius_m if config.rear_torque_split >= config.front_torque_split else config.front_radius_m, 0.22)
			var match_omega := clampf(absf(_tick_forward_speed / wr) * next_ratio, config.idle_rpm * (TAU / 60.0), config.redline_rpm * 0.96 * (TAU / 60.0))
			omega_e = lerpf(omega_e, match_omega, clampf(sub_dt * 26.0, 0.0, 1.0))
		else:
			omega_e += ((engine_torque + idle_gov) / i_fly) * sub_dt
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, sub_dt * 6.0)
	elif clutch_engagement < 0.03:
		# Clutch fully pressed: true Assetto Corsa free flywheel revving!
		omega_e += ((engine_torque + idle_gov) / i_fly) * sub_dt
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, sub_dt * 4.0)
	elif _eff_throttle < 0.02 and rpm <= config.idle_rpm + 260.0 and absf(_tick_forward_speed) < 2.2:
		# Zero idle creep when stopped off-throttle
		t_clutch = 0.0
		omega_e += ((engine_torque + idle_gov) / i_fly) * sub_dt
		clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, sub_dt * 6.0)
	else:
		# Reflected driven-wheel inertia & road reaction torque at the clutch output shaft
		var i_wheels := 0.0
		var road_t_wheels := 0.0
		if eff_front_split > 0.02:
			i_wheels += wheel_inertias[0] + wheel_inertias[1]
			road_t_wheels += (wheel_road_torques[0] + wheel_road_torques[1]) * (eff_front_split / split_sum)
		if eff_rear_split > 0.02:
			i_wheels += wheel_inertias[2] + wheel_inertias[3]
			road_t_wheels += (wheel_road_torques[2] + wheel_road_torques[3]) * (eff_rear_split / split_sum)
		var i_ref := maxf(i_wheels / (abs_ratio * abs_ratio), 0.015) + 0.035
		var i_eff := (i_fly * i_ref) / (i_fly + i_ref)
		var t_road_ref := road_t_wheels / total_ratio

		# Exact lockup torque over smooth 12 ms coupling horizon (unconditionally stable at 480 Hz!)
		var t_sync := ((i_ref * engine_torque + i_fly * t_road_ref) / (i_fly + i_ref)) + i_eff * ((omega_e - omega_gb) / 0.012)
		var clutch_cap := maxf(config.peak_torque_nm * 2.10, 420.0) * clutch_engagement * clutch_fade_mult
		var clutch_neg_cap := 0.0 if _eff_throttle > 0.15 else (config.peak_torque_nm * 0.38 * clutch_engagement * clutch_fade_mult)
		t_clutch = clampf(t_sync, -clutch_neg_cap, clutch_cap)

		# Conserve angular momentum: flywheel receives exact reaction (-t_clutch)
		omega_e += ((engine_torque + idle_gov - t_clutch) / i_fly) * sub_dt

		# Track real flywheel energy dump during clutch-kick release
		var dump_norm := clampf((t_clutch - maxf(engine_torque, 0.0)) / maxf(config.peak_torque_nm, 100.0), 0.0, 1.0)
		if _clutch_release_window > 0.0 and dump_norm > 0.14 and _eff_throttle > 0.15:
			clutch_kick_boost = maxf(clutch_kick_boost, dump_norm)
		else:
			clutch_kick_boost = move_toward(clutch_kick_boost, 0.0, sub_dt * 4.5)

	last_clutch_torque_nm = t_clutch
	rpm = clampf(omega_e * (60.0 / TAU), config.idle_rpm * 0.88, config.redline_rpm + 180.0)

	# 3. Output shaft torque -> half-shaft torsion -> Center Diff (working DCCD!) -> Front/Rear Diffs
	var out_torques := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if gear == 0 or is_shifting or clutch_engagement < 0.03 or abs_ratio < 0.01 or absf(t_clutch) < 0.01:
		_driveline_torque = lerpf(_driveline_torque, 0.0, clampf(sub_dt * 24.0, 0.0, 1.0))
		_driveline_vel = lerpf(_driveline_vel, 0.0, clampf(sub_dt * 24.0, 0.0, 1.0))
		return out_torques

	var driveline_eff := 0.89 if config.drivetrain_layout == "AWD" else (0.935 if config.drivetrain_layout == "FWD" else 0.92)
	var raw_wheel_torque := t_clutch * total_ratio * driveline_eff
	# Half-shaft compliance: critically damped in SIM; lively tactile driveline punch in PRO_FEEL/DRIFT_FUN
	var wn := 145.0 if feel_mode == 0 else 165.0
	var zeta := 0.98 if feel_mode == 0 else 0.74
	var accel_t := (raw_wheel_torque - _driveline_torque) * (wn * wn) - _driveline_vel * (2.0 * zeta * wn)
	_driveline_vel += accel_t * sub_dt
	_driveline_torque += _driveline_vel * sub_dt
	var total_wheel_torque := _driveline_torque

	# Center Diff (AWD DCCD / Viscous): uses config.center_dccd_lock directly + decouples rear on handbrake!
	var front_axle_torque := total_wheel_torque * eff_front_split
	var rear_axle_torque := total_wheel_torque * eff_rear_split

	if (config.center_diff_type == "dccd" or config.center_diff_type == "viscous") and hb_decouple < 0.10:
		var lock_setting := clampf(config.center_dccd_lock, 0.0, 1.0)
		var diff_center := front_avg_omega - rear_avg_omega
		var gain := (65.0 + 340.0 * lock_setting) * lock_setting
		var lock_cap := maxf(absf(total_wheel_torque) * (0.12 + 0.44 * lock_setting), 180.0 * lock_setting)
		var center_lock_t := clampf(diff_center * gain, -lock_cap, lock_cap)
		front_axle_torque -= center_lock_t
		rear_axle_torque += center_lock_t
		# Subtle overrun stability toward 50/50 when lifting off throttle at speed
		if _eff_throttle < 0.12 and absf(total_wheel_torque) > 10.0:
			var ov := clampf((0.12 - _eff_throttle) / 0.12, 0.0, 1.0) * (0.35 + 0.45 * lock_setting)
			var mid_t := total_wheel_torque * 0.5
			front_axle_torque = lerpf(front_axle_torque, mid_t, ov)
			rear_axle_torque = lerpf(rear_axle_torque, mid_t, ov)

	var abs_tot := absf(front_axle_torque) + absf(rear_axle_torque)
	if abs_tot > 1.0:
		active_front_split = clampf(absf(front_axle_torque) / abs_tot, 0.0, 1.0)
		active_rear_split = clampf(absf(rear_axle_torque) / abs_tot, 0.0, 1.0)
	else:
		active_front_split = eff_front_split
		active_rear_split = eff_rear_split

	var front_split := _apply_differential(front_axle_torque, wheel_omegas[0], wheel_omegas[1], config.front_diff_type, config.front_lsd_lock)
	var rear_split := _apply_differential(rear_axle_torque, wheel_omegas[2], wheel_omegas[3], config.rear_diff_type, config.rear_lsd_lock)

	out_torques[0] = front_split.x
	out_torques[1] = front_split.y
	out_torques[2] = rear_split.x
	out_torques[3] = rear_split.y
	return out_torques


func step(
	dt: float,
	raw_throttle: float,
	raw_brake: float,
	forward_speed_mps: float,
	wheel_omegas: PackedFloat32Array,
	tcs_cut: float,
	handbrake_factor: float = 0.0,
	driver_clutch: float = 0.0,
	total_speed_mps: float = -1.0,
	abs_g_lat: float = 0.0
) -> PackedFloat32Array:
	## Backwards-compatible single-step wrapper.
	begin_physics_tick(dt, raw_throttle, raw_brake, forward_speed_mps, wheel_omegas, tcs_cut, driver_clutch, total_speed_mps, abs_g_lat)
	var def_i := PackedFloat32Array([1.3, 1.3, 1.3, 1.3])
	var def_r := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	return step_substep(dt, wheel_omegas, def_i, def_r, handbrake_factor)


func _apply_differential(axle_torque: float, omega_left: float, omega_right: float, diff_type: String = "open", lock_setting: float = 0.45) -> Vector2:
	if absf(axle_torque) < 0.01:
		return Vector2.ZERO

	var diff_w := omega_left - omega_right
	var is_accel := axle_torque > 0.0

	match diff_type:
		"open":
			return Vector2(axle_torque * 0.5, axle_torque * 0.5)
		"locked":
			var lock_t := clampf(diff_w * 140.0, -absf(axle_torque) * 0.88, absf(axle_torque) * 0.88)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)
		"helical_lsd":
			# Torsen torque-sensing helical LSD: strong accel torque bias, 0 coast lock for crisp turn-in
			if not is_accel:
				return Vector2(axle_torque * 0.5, axle_torque * 0.5)
			var h_bias := clampf(diff_w * 0.25 * lock_setting, -0.40 * lock_setting, 0.40 * lock_setting)
			return Vector2(axle_torque * (0.5 - h_bias), axle_torque * (0.5 + h_bias))
		_:
			# 1.5-way Clutch / Active LSD: strong accel lock + preload for drifts, mild coast stability
			var lock_ratio := clampf(lock_setting, 0.15, 0.95)
			var preload_nm := 52.0 * clampf(absf(diff_w) / 1.5, 0.0, 1.0) * signf(diff_w)
			var vel_gain := (0.30 if is_accel else 0.11) * lock_ratio
			var max_bias := absf(axle_torque) * (0.45 * lock_ratio)
			var lock_t := clampf(diff_w * vel_gain * absf(axle_torque) * 0.22 + preload_nm, -max_bias, max_bias)
			return Vector2(axle_torque * 0.5 - lock_t, axle_torque * 0.5 + lock_t)


func _update_auto_shift(raw_throttle: float, raw_brake: float, forward_speed_mps: float, ground_rpm: float, net_speed_mps: float = 0.0, abs_g_lat: float = 0.0) -> void:
	if gear == -1:
		if raw_throttle > 0.15 and raw_brake < 0.05 and forward_speed_mps > -1.0:
			_begin_shift(1)
		return

	if gear >= 1:
		if raw_brake > 0.25 and raw_throttle < 0.05 and forward_speed_mps < 0.4 and net_speed_mps < 1.5:
			_begin_shift(-1)
			return

		var upshift_rpm := lerpf(config.redline_rpm * 0.62, config.redline_rpm * 0.990, clampf(raw_throttle, 0.0, 1.0))
		var downshift_rpm := lerpf(config.idle_rpm + 1150.0, config.redline_rpm * 0.44, clampf(raw_throttle, 0.0, 1.0))
		if raw_brake > 0.15:
			downshift_rpm = maxf(downshift_rpm, lerpf(config.redline_rpm * 0.34, config.redline_rpm * 0.48, clampf(raw_brake, 0.0, 1.0)))

		var high_g_corner := abs_g_lat > 0.65
		var allow_downshift := (not high_g_corner and (raw_brake > 0.15 or abs_g_lat <= 0.40)) or (ground_rpm < config.redline_rpm * 0.28)
		if (ground_rpm >= upshift_rpm or (rpm >= config.redline_rpm * 0.988 and ground_rpm >= config.redline_rpm * 0.92)) and raw_throttle > 0.08 and gear < config.gear_ratios.size():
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
