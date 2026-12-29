class_name BrushTireModel
extends RefCounted

## Semi-analytical Brush Tire Model with Combined Slip (Friction Ellipse),
## Power-Law Load Sensitivity, per-surface sliding grip ratio, and zero per-tick allocation.

const NOMINAL_LOAD_N := 3500.0
const LOAD_SENSITIVITY_EXP := 0.14
const LOW_SPEED_THRESHOLD := 0.65


class TireOutput:
	var force_long: float = 0.0
	var force_lat: float = 0.0
	var slip_ratio: float = 0.0
	var slip_angle: float = 0.0
	var combined_slip: float = 0.0
	var grip_utilization: float = 0.0
	var pneumatic_trail: float = 0.0
	var aligning_torque: float = 0.0

	func reset() -> void:
		force_long = 0.0
		force_lat = 0.0
		slip_ratio = 0.0
		slip_angle = 0.0
		combined_slip = 0.0
		grip_utilization = 0.0
		pneumatic_trail = 0.0
		aligning_torque = 0.0


static func compute_forces(
	normal_load: float,
	v_long: float,
	v_lat: float,
	wheel_omega: float,
	wheel_radius: float,
	base_mu: float,
	stiffness_long: float,
	stiffness_lat: float,
	surface: SurfaceData,
	out: TireOutput = null,
	lateral_grip_mult: float = 1.0,
	temp_grip_mult: float = 1.0,
	camber_rad: float = 0.0,
	temp_stiffness_mult: float = 1.0
) -> TireOutput:
	if out == null:
		out = TireOutput.new()
	else:
		out.reset()

	if normal_load <= 1.0:
		return out

	# 1. Power-law load sensitivity + SETA-style thermal grip curve
	var load_ratio := clampf(normal_load / NOMINAL_LOAD_N, 0.25, 2.8)
	var mu_load_factor := clampf(pow(load_ratio, -LOAD_SENSITIVITY_EXP), 0.72, 1.22)
	var mu_peak := base_mu * surface.grip_multiplier * mu_load_factor * clampf(temp_grip_mult, 0.80, 1.08)
	var mu_slide := mu_peak * clampf(surface.sliding_grip_ratio, 0.50, 0.95)

	# 2. Low-speed stabilized slip computation (stable down to 0 km/h)
	var wheel_surface_vel := wheel_omega * wheel_radius
	var speed_abs := maxf(absf(v_long), absf(wheel_surface_vel))
	var v_denom := maxf(speed_abs, LOW_SPEED_THRESHOLD)

	var slip_ratio := (wheel_surface_vel - v_long) / v_denom
	var slip_angle := atan2(-v_lat, maxf(absf(v_long), LOW_SPEED_THRESHOLD))

	var low_speed_blend := clampf(Vector2(v_long, v_lat).length() / 0.6, 0.0, 1.0)
	var tan_alpha := tan(clampf(slip_angle, -1.35, 1.35))

	out.slip_ratio = clampf(slip_ratio, -2.5, 2.5)
	out.slip_angle = slip_angle

	# 3. Brush stiffness scaled for crisp ~7.5-9.0 deg peak lateral slip angle + dynamic camber + thermal stiffness
	var camber_deg := rad_to_deg(camber_rad) # Negative = top tilted inward (helpful), Positive = tilted outward
	var camber_grip_mult := clampf(1.0 + clampf(-camber_deg, -2.5, 2.5) * 0.015 - maxf(camber_deg, 0.0) * 0.012, 0.88, 1.04)
	var stiff_t := clampf(temp_stiffness_mult, 0.72, 1.15)
	var c_x := stiffness_long * surface.slip_stiffness_multiplier * stiff_t * normal_load
	var c_y := stiffness_lat * 1.55 * surface.slip_stiffness_multiplier * stiff_t * normal_load
	var lat_mult := clampf(lateral_grip_mult * camber_grip_mult, 0.15, 1.12)
	# Real street performance tires have ~1.14x higher peak longitudinal traction than lateral skidpad grip
	var f_max_long := maxf(mu_peak * 1.14 * normal_load, 1.0)
	var f_max_lat := maxf(mu_peak * normal_load * lat_mult, 1.0)
	var f_slide_long := mu_slide * 1.08 * normal_load
	var f_slide_lat := mu_slide * normal_load * lat_mult

	# Normalized theoretical slip vector inside the Friction Ellipse (handles handbrake naturally)
	var sig_x := (c_x * out.slip_ratio) / f_max_long
	var sig_y := (c_y * tan_alpha) / f_max_lat
	var sig_total := sqrt(sig_x * sig_x + sig_y * sig_y)

	out.combined_slip = sig_total

	if sig_total < 0.0001:
		out.force_lat = clampf(-v_lat * normal_load * 0.45, -f_max_lat, f_max_lat)
		return out

	# 4. True Friction-Ellipse Brush Model (prevents lateral slip from starving drive power in turns!)
	# Evaluate uncoupled longitudinal & lateral Brush demands first, then clamp smoothly ONLY when
	# the combined force exceeds the tire's friction ellipse.
	var fx_raw := _eval_brush_1d(sig_x, f_max_long, f_slide_long)
	var fy_raw := _eval_brush_1d(sig_y, f_max_lat, f_slide_lat)

	# Elliptical utilization check: (Fx / Fmax_x)^2 + (Fy / Fmax_y)^2
	var nx := fx_raw / f_max_long
	var ny := fy_raw / f_max_lat
	var ellipse_mag := sqrt(nx * nx + ny * ny)
	if ellipse_mag > 1.0:
		# Combined slip exceeds grip limit -> scale onto ellipse boundary, giving slightly more
		# priority to longitudinal drive when spinning under throttle so power-on drifts feel alive!
		var scale_e := 1.0 / ellipse_mag
		var excess := clampf((sig_total - 3.4) / 4.5, 0.0, 1.0)
		var drop_long := lerpf(1.0, f_slide_long / f_max_long, excess)
		var drop_lat := lerpf(1.0, f_slide_lat / f_max_lat, excess)
		out.force_long = fx_raw * scale_e * drop_long
		out.force_lat = fy_raw * scale_e * drop_lat
	else:
		out.force_long = fx_raw
		out.force_lat = fy_raw

	if low_speed_blend < 1.0:
		var static_lat := clampf(-v_lat * normal_load * 0.55, -f_max_lat * 0.5, f_max_lat * 0.5)
		out.force_lat = lerpf(static_lat, out.force_lat, low_speed_blend)

	# Pneumatic trail & self-aligning torque Mz (builds with grip, collapses near breakaway to warn driver)
	var patch_half := 0.055 * clampf(pow(load_ratio, 0.35), 0.65, 1.45)
	var trail_decay := maxf(1.0 - sig_total / 3.4, 0.0)
	out.pneumatic_trail = patch_half * 0.38 * pow(trail_decay, 1.35) * low_speed_blend
	out.aligning_torque = out.force_lat * out.pneumatic_trail

	out.grip_utilization = clampf(sig_total / 3.0, 0.0, 1.5)
	return out


static func _eval_brush_1d(sig: float, f_peak: float, f_slide: float) -> float:
	var a := absf(sig)
	if a < 0.0001:
		return 0.0
	var mag := 0.0
	if a < 2.2:
		var s := a / 2.2
		mag = f_peak * (3.0 * s - 3.0 * s * s + s * s * s) * 0.98
	elif a <= 4.2:
		var p := (a - 2.2) / 2.0
		mag = f_peak * (0.98 + 0.02 * sin(p * PI) - 0.02 * p)
	else:
		var excess := clampf((a - 4.2) / 5.5, 0.0, 1.0)
		mag = lerpf(f_peak * 0.96, f_slide, excess)
	return signf(sig) * mag
