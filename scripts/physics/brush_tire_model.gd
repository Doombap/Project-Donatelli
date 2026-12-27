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

	func reset() -> void:
		force_long = 0.0
		force_lat = 0.0
		slip_ratio = 0.0
		slip_angle = 0.0
		combined_slip = 0.0
		grip_utilization = 0.0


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
	lateral_grip_mult: float = 1.0
) -> TireOutput:
	if out == null:
		out = TireOutput.new()
	else:
		out.reset()

	if normal_load <= 1.0:
		return out

	# 1. Power-law load sensitivity: mu_eff = mu_0 * (Fz / Fz_ref)^(-k_load)
	var load_ratio := clampf(normal_load / NOMINAL_LOAD_N, 0.25, 2.8)
	var mu_load_factor := clampf(pow(load_ratio, -LOAD_SENSITIVITY_EXP), 0.72, 1.22)
	var mu_peak := base_mu * surface.grip_multiplier * mu_load_factor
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

	# 3. Brush stiffness scaled by surface & load
	var c_x := stiffness_long * surface.slip_stiffness_multiplier * normal_load
	var c_y := stiffness_lat * surface.slip_stiffness_multiplier * normal_load
	var f_max := maxf(mu_peak * normal_load, 1.0)
	var f_slide := mu_slide * normal_load

	# Normalized theoretical slip vector (Friction Ellipse)
	var sig_x := (c_x * out.slip_ratio) / f_max
	var sig_y := (c_y * tan_alpha) / f_max
	var sig_total := sqrt(sig_x * sig_x + sig_y * sig_y)

	out.combined_slip = sig_total

	if sig_total < 0.0001:
		out.force_lat = clampf(-v_lat * normal_load * 0.45, -f_max, f_max)
		return out

	# 4. Analytical Brush force curve: cubic adhesion up to sig = 3.0, progressive breakaway past peak
	var f_mag := 0.0
	if sig_total < 3.0:
		var s := sig_total / 3.0
		var brush_factor := 3.0 * s - 3.0 * s * s + s * s * s
		f_mag = f_max * brush_factor
	else:
		var excess := clampf((sig_total - 3.0) / 4.0, 0.0, 1.0)
		f_mag = lerpf(f_max, f_slide, excess)

	# Project total force onto longitudinal and lateral axes (combined slip)
	var inv_sig := 1.0 / sig_total
	out.force_long = f_mag * (sig_x * inv_sig)
	out.force_lat = f_mag * (sig_y * inv_sig) * clampf(lateral_grip_mult, 0.15, 1.0)

	if low_speed_blend < 1.0:
		var static_lat := clampf(-v_lat * normal_load * 0.55, -f_max * 0.5, f_max * 0.5)
		out.force_lat = lerpf(static_lat, out.force_lat, low_speed_blend)

	out.grip_utilization = clampf(sig_total / 3.0, 0.0, 1.5)
	return out
