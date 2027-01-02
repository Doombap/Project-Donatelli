class_name BrushTireModel
extends RefCounted

## Pacejka Magic Formula (MF 5.2 / PAC2002) Combined-Slip Tire Model.
## Keeps class name `BrushTireModel` for 100% codebase compatibility while delivering:
## - Per-wheel OEM nominal load sensitivity (pDx2 / pDy2)
## - Surface-coupled asymptotic sliding friction C = 2 - (2/PI)*asin(sliding_grip_ratio)
## - Smooth cosine combined-slip weighting (G_xa, G_yk) — zero friction-ellipse cliff
## - Exact analytical longitudinal tangent stiffness dFx/dkappa for coupled 480 Hz wheel ODE
## - Symmetric dynamic camber thrust (0 straight-line pull) & Pacejka pneumatic trail Mz

const NOMINAL_LOAD_N := 3500.0
const LOW_SPEED_THRESHOLD := 1.25


class TireOutput:
	var force_long: float = 0.0
	var force_lat: float = 0.0
	var slip_ratio: float = 0.0
	var slip_angle: float = 0.0
	var combined_slip: float = 0.0
	var grip_utilization: float = 0.0
	var pneumatic_trail: float = 0.0
	var aligning_torque: float = 0.0
	var d_fx_d_kappa: float = 0.0

	func reset() -> void:
		force_long = 0.0
		force_lat = 0.0
		slip_ratio = 0.0
		slip_angle = 0.0
		combined_slip = 0.0
		grip_utilization = 0.0
		pneumatic_trail = 0.0
		aligning_torque = 0.0
		d_fx_d_kappa = 0.0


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
	temp_stiffness_mult: float = 1.0,
	nominal_load_n: float = NOMINAL_LOAD_N,
	side_sign: float = 0.0,
	override_slip_ratio: float = NAN,
	override_slip_angle: float = NAN,
	slide_bonus: float = 0.0,
	feel_plateau_bonus: float = 0.0
) -> TireOutput:
	if out == null:
		out = TireOutput.new()
	else:
		out.reset()

	if normal_load <= 1.0:
		return out

	# 1. OEM-normalized Pacejka vertical load sensitivity (pDx2 = 0.085, pDy2 = 0.095)
	var fz0 := maxf(nominal_load_n, 1200.0)
	var dfz := clampf((normal_load - fz0) / fz0, -0.82, 1.80)
	var mu_load_x := clampf(1.0 - 0.085 * dfz, 0.72, 1.16)
	var mu_load_y := clampf(1.0 - 0.095 * dfz, 0.70, 1.16)

	var surf_mu := surface.grip_multiplier
	var tw_mult := clampf(temp_grip_mult, 0.74, 1.08)

	# Dynamic camber peak-grip shaping (negative camber up to -2.5 deg aids loaded outer wheel; positive camber loses grip)
	var camber_deg := rad_to_deg(camber_rad)
	var camber_grip_mult := clampf(1.0 + clampf(-camber_deg, -2.5, 2.5) * 0.012, 0.94, 1.035)

	# Street/sport radial longitudinal peak is ~1.12x lateral skidpad grip
	var mu_x := base_mu * 1.12 * surf_mu * mu_load_x * tw_mult
	var mu_y := base_mu * surf_mu * mu_load_y * tw_mult * clampf(lateral_grip_mult * camber_grip_mult, 0.14, 1.18)

	var d_x := maxf(mu_x * normal_load, 1.0)
	var d_y := maxf(mu_y * normal_load, 1.0)

	# 2. Slip ratio (kappa) & slip angle (alpha) — use sub-stepped relaxation ODE values when provided
	var kappa := 0.0
	if not is_nan(override_slip_ratio):
		kappa = clampf(override_slip_ratio, -2.5, 2.5)
	else:
		var wheel_vel := wheel_omega * wheel_radius
		var v_denom_x := maxf(maxf(absf(v_long), absf(wheel_vel)), 0.75)
		kappa = clampf((wheel_vel - v_long) / v_denom_x, -2.5, 2.5)

	var alpha := 0.0
	if not is_nan(override_slip_angle):
		alpha = clampf(override_slip_angle, -1.45, 1.45)
	else:
		alpha = atan2(-v_lat, sqrt(v_long * v_long + LOW_SPEED_THRESHOLD * LOW_SPEED_THRESHOLD))

	out.slip_ratio = kappa
	out.slip_angle = alpha

	var patch_spd := sqrt(v_long * v_long + v_lat * v_lat)
	var low_speed_blend := clampf(patch_spd / 0.85, 0.0, 1.0)

	# 3. Surface-coupled Pacejka shape factors C & curvature E
	#    Street/sport radials have a broad progressive lateral shoulder (r_slide_y ~ 0.90 on dry asphalt)
	#    Drift compound passes slide_bonus > 0 to maintain a flat, predictable high-angle drift plateau
	#    feel_plateau_bonus widens the peak slip-angle shoulder WITHOUT inflating peak grip D_x / D_y!
	var r_slide_x := clampf(surface.sliding_grip_ratio + slide_bonus + feel_plateau_bonus * 0.025, 0.54, 0.96)
	var r_slide_y := clampf(surface.sliding_grip_ratio + 0.13 + slide_bonus + feel_plateau_bonus * 0.045, 0.68, 0.97)
	var c_x := 2.0 - (2.0 / PI) * asin(r_slide_x)
	var c_y := 2.0 - (2.0 / PI) * asin(r_slide_y)
	var e_x := -0.55 - slide_bonus * 3.0
	var e_y := -1.65 - slide_bonus * 6.0 - feel_plateau_bonus * 1.45

	var stiff_scale := surface.slip_stiffness_multiplier * clampf(temp_stiffness_mult, 0.72, 1.16)
	var k_x := maxf(stiffness_long * 1.25 * stiff_scale * normal_load, 1.0)
	var k_y := maxf(stiffness_lat * 1.08 * stiff_scale * normal_load, 1.0)
	var b_x := k_x / maxf(c_x * d_x, 1.0)
	var b_y := k_y / maxf(c_y * d_y, 1.0)

	# 4. Pure-slip Pacejka Magic Formula evaluation + exact analytical dFx0/dkappa
	var bx := b_x * kappa
	var atan_bx := atan(bx)
	var phi_x := bx - e_x * (bx - atan_bx)
	var atan_phi_x := atan(phi_x)
	var c_atan_phi_x := c_x * atan_phi_x
	var fx_0 := d_x * sin(c_atan_phi_x)
	var d_phi_dk := b_x * (1.0 - e_x + e_x / (1.0 + bx * bx))
	var d_fx0_dk := d_x * cos(c_atan_phi_x) * (c_x / (1.0 + phi_x * phi_x)) * d_phi_dk

	var tan_alpha := tan(clampf(alpha, -1.32, 1.32))
	var by := b_y * tan_alpha
	var atan_by := atan(by)
	var phi_y := by - e_y * (by - atan_by)
	var fy_0 := d_y * sin(c_y * atan(phi_y))

	# 5. Pacejka MF 5.2 Cosine Combined-Slip Weighting Functions:
	#    G = cos(atan(B * s)) == 1 / sqrt(1 + (B * s)^2)
	var b_xa := 6.5 / sqrt(1.0 + 2.2 * kappa * kappa)
	var u_xa := b_xa * alpha
	var g_xa := 1.0 / sqrt(1.0 + u_xa * u_xa)

	var b_yk := 8.0 / sqrt(1.0 + 2.8 * alpha * alpha)
	var u_yk := b_yk * kappa
	var g_yk := 1.0 / sqrt(1.0 + u_yk * u_yk)

	var fx := fx_0 * g_xa
	var fy := fy_0 * g_yk

	# Symmetric camber thrust (zero net straight-line pull; assists loaded outer wheel in corners)
	var camber_thrust := 0.0
	if absf(side_sign) > 0.5 and absf(camber_rad) > 0.0005:
		camber_thrust = side_sign * sin(clampf(camber_rad, -0.18, 0.18)) * normal_load * 0.48 * g_yk * clampf(lateral_grip_mult, 0.25, 1.15) * low_speed_blend
	fy += camber_thrust

	# Smooth standstill lateral damping (eliminates 0-5 km/h creep/chatter without hurting launch traction)
	if low_speed_blend < 1.0:
		var static_lat := clampf(-v_lat * normal_load * 0.65, -d_y * 0.55, d_y * 0.55)
		fy = lerpf(static_lat, fy, low_speed_blend)

	out.force_long = fx
	out.force_lat = fy
	out.d_fx_d_kappa = maxf(d_fx0_dk, 0.0) * g_xa

	# 6. Pacejka Pneumatic Trail & Self-Aligning Torque Mz (peaks before saturation, drops cleanly at limit)
	var patch_half := 0.056 * clampf(pow(normal_load / fz0, 0.35), 0.65, 1.45)
	var trail_t := patch_half * 0.56 * cos(1.55 * atan(6.5 * absf(alpha))) * g_yk * low_speed_blend
	out.pneumatic_trail = maxf(trail_t, -patch_half * 0.12)
	out.aligning_torque = fy * out.pneumatic_trail

	# Combined utilization metric (1.0 at friction-circle peak)
	var ux := absf(kappa) / 0.13
	var uy := absf(alpha) / 0.15
	out.combined_slip = sqrt(ux * ux + uy * uy)
	var nx := fx / d_x
	var ny := fy / d_y
	out.grip_utilization = clampf(sqrt(nx * nx + ny * ny) + maxf(out.combined_slip - 1.0, 0.0) * 0.25, 0.0, 1.5)
	return out
