class_name VehicleWheel
extends Node3D

## Custom Jolt ShapeCast3D wheel with Hooke's law suspension, digressive motorsport
## dampers, anti-roll bar coupling, anti-dive/anti-squat & roll-center force geometry,
## and 4x sub-stepped (480 Hz) coupled Pacejka MF5.2 tire + wheel-spin ODE integration.

@export var is_front: bool = true
@export var is_left: bool = true
@export var is_steerable: bool = false

var radius: float = 0.30
var width: float = 0.20
var rest_length: float = 0.34
var max_travel: float = 0.18
var spring_stiffness: float = 34000.0
var bump_damping: float = 3200.0
var rebound_damping: float = 4800.0
var tire_base_grip: float = 1.12
var tire_stiffness_long: float = 14.0
var tire_stiffness_lat: float = 11.5

# Live state
var is_grounded: bool = false
var compression: float = 0.0
var prev_compression: float = 0.0
var compression_vel: float = 0.0
var normal_load: float = 0.0
var angular_velocity: float = 0.0 ## rad/s
var steer_angle: float = 0.0 ## rad
var spin_angle: float = 0.0 ## rad
var current_surface: SurfaceData
var last_tire_output: BrushTireModel.TireOutput = BrushTireModel.TireOutput.new()
var contact_point: Vector3 = Vector3.ZERO
var contact_normal: Vector3 = Vector3.UP
var impact_thump: float = 0.0
var last_drive_torque: float = 0.0
var last_brake_torque: float = 0.0
var last_handbrake_torque: float = 0.0
var tire_temp_c: float = 55.0
var tire_temp_i: float = 55.0 ## Inner tread surface (C)
var tire_temp_m: float = 55.0 ## Middle tread surface (C)
var tire_temp_o: float = 55.0 ## Outer tread surface (C)
var tire_temp_core: float = 52.0 ## Carcass core temperature (C)
var tire_opt_temp_min: float = 60.0 ## Compound ideal window start (C)
var tire_opt_temp_max: float = 85.0 ## Compound ideal window end (C)
var tire_cold_grip_min: float = 0.88 ## Cold-tire grip floor at 30C
var tire_hot_grip_min: float = 0.86 ## Overheated grip floor (+35C above opt_max)
var tire_wear: float = 1.0 ## 1.0 = fresh (100%), 0.0 = worn out (0%)
var tire_wear_rate: float = 1.0 ## Compound wear multiplier (Street 0.55, Semi-Slick 1.0, Slick 1.45, Drift 0.75)
var tire_smoke_mult: float = 1.0 ## Compound smoke sensitivity (Drift = 1.35)
var tire_slide_bonus: float = 0.0
var feel_plateau_bonus: float = 0.45 ## Widens peak slip-angle plateau without inflating peak grip (0.0 in SIM)
var virtual_track_scale: float = 1.08 ## Teardown virtual track width multiplier for chassis stability (1.0 in SIM) ## Extra progressive sliding plateau for Drift compound
var tire_psi: float = 32.0 ## Live tire pressure (PSI, ideal-gas coupled to Core temp)
var tire_cold_psi: float = 31.0
var tire_opt_psi: float = 34.0
var brake_temp_c: float = 140.0 ## Brake disc/pad temperature (C)
var brake_fade_mult: float = 1.0 ## 1.0 nominal, drops >fade_temp_c
var _brake_opt_temp_c: float = 300.0
var _brake_fade_temp_c: float = 620.0
var _static_toe_rad: float = 0.0
var _air_ticks: int = 0

var _shape_cast: ShapeCast3D
var _wheel_visual: Node3D
var _glb_steer_pivot: Node3D
var _glb_spin_pivot: Node3D
var _glb_base_y: float = 0.0
var _particles: GPUParticles3D
var _particle_mat: ParticleProcessMaterial
var _body: RigidBody3D
var _wheel_inertia: float = 1.25
var _static_sag: float = 0.08
var _nominal_corner_load: float = 3500.0
var _com_height: float = 0.48
var _roll_center_height: float = 0.16
var _anti_dive: float = 0.22
var _anti_squat: float = 0.18
var _smoothed_v_lat: float = 0.0
var _patch_omega: float = 0.0
var _eff_slip_ratio: float = 0.0
var _eff_slip_angle: float = 0.0
var _visual_comp: float = 0.08
var _static_camber_deg: float = -1.2
var _axle_lat_grip_mult: float = 1.0
var _axle_lat_stiff_mult: float = 1.0

# Per-tick cached frame state shared across the 4x (480 Hz) substeps
var _tick_wheel_fwd: Vector3 = Vector3.FORWARD
var _tick_wheel_right: Vector3 = Vector3.RIGHT
var _tick_v_long: float = 0.0
var _tick_v_lat: float = 0.0
var _tick_camber_rad: float = 0.0
var _tick_combined_grip_mult: float = 1.0
var _tick_temp_stiff_mult: float = 1.0
var _tick_psi_err: float = 0.0
var _accum_fx: float = 0.0
var _accum_fy: float = 0.0
var _accum_mz: float = 0.0
var _accum_drive_t: float = 0.0
var _accum_brake_t: float = 0.0
var _accum_hb_t: float = 0.0
var _substep_count: int = 0


func apply_config_tire_bias(cfg: VehicleConfig) -> void:
	_axle_lat_grip_mult = cfg.front_lat_grip_mult if is_front else cfg.rear_lat_grip_mult
	_axle_lat_stiff_mult = cfg.front_lat_stiff_mult if is_front else cfg.rear_lat_stiff_mult


func attach_glb_wheel_pivots(steer_pivot: Node3D, spin_pivot: Node3D) -> void:
	_glb_steer_pivot = steer_pivot
	_glb_spin_pivot = spin_pivot
	if _glb_steer_pivot:
		_glb_base_y = _glb_steer_pivot.position.y


func setup(body: RigidBody3D, cfg: VehicleConfig, wheel_visual_node: Node3D = null, create_fallback_visual: bool = false) -> void:
	_body = body
	radius = cfg.front_radius_m if is_front else cfg.rear_radius_m
	width = cfg.front_width_m if is_front else cfg.rear_width_m
	rest_length = cfg.suspension_rest_length_m
	max_travel = cfg.suspension_travel_m
	spring_stiffness = cfg.spring_stiffness_front if is_front else cfg.spring_stiffness_rear
	bump_damping = cfg.bump_damping_front if is_front else cfg.bump_damping_rear
	rebound_damping = cfg.rebound_damping_front if is_front else cfg.rebound_damping_rear
	tire_base_grip = cfg.tire_base_grip
	tire_stiffness_long = cfg.tire_stiffness_long
	tire_stiffness_lat = cfg.tire_stiffness_lat
	apply_config_tire_bias(cfg)
	_static_camber_deg = cfg.static_camber_front_deg if is_front else cfg.static_camber_rear_deg
	var toe_deg := cfg.toe_front_deg if is_front else cfg.toe_rear_deg
	_static_toe_rad = deg_to_rad(toe_deg) * (1.0 if is_left else -1.0)
	_com_height = cfg.com_height_m
	_roll_center_height = cfg.com_height_m * (cfg.roll_center_front_ratio if is_front else cfg.roll_center_rear_ratio)
	_anti_dive = clampf(cfg.anti_dive_front, 0.0, 0.50)
	_anti_squat = clampf(cfg.anti_squat_rear, 0.0, 0.50)
	tire_cold_psi = cfg.cold_psi_front if is_front else cfg.cold_psi_rear
	tire_opt_psi = cfg.optimal_psi
	tire_psi = tire_cold_psi * ((tire_temp_core + 273.15) / (35.0 + 273.15))
	_brake_opt_temp_c = cfg.brake_opt_temp_c
	_brake_fade_temp_c = cfg.brake_fade_temp_c
	var corner_mass := cfg.curb_weight_kg * (cfg.weight_distribution_front if is_front else (1.0 - cfg.weight_distribution_front)) * 0.5
	_nominal_corner_load = maxf(corner_mass * 9.81, 1500.0)
	_static_sag = clampf(_nominal_corner_load / maxf(spring_stiffness, 1000.0), max_travel * 0.25, max_travel * 0.58)
	# Physical wheel + tire + rotor rotational inertia (~1.05 kg*m^2 on 15" Civic .. ~2.15 kg*m^2 on 19" Tucson)
	_wheel_inertia = clampf(15.5 * radius * radius, 0.95, 2.35)
	current_surface = SurfaceData.get_preset("dry_asphalt")

	_shape_cast = ShapeCast3D.new()
	_shape_cast.name = "WheelCast"
	var sphere := SphereShape3D.new()
	sphere.radius = radius * 0.94
	_shape_cast.shape = sphere
	_shape_cast.target_position = Vector3(0.0, -(rest_length + radius * 0.06), 0.0)
	_shape_cast.collision_mask = 1
	_shape_cast.exclude_parent = true
	_shape_cast.max_results = 2
	_shape_cast.add_exception(_body)
	add_child(_shape_cast)

	if wheel_visual_node:
		_wheel_visual = wheel_visual_node
	elif create_fallback_visual:
		_wheel_visual = _build_fallback_wheel_mesh()
		add_child(_wheel_visual)

	_build_tire_particles()


func _build_fallback_wheel_mesh() -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "WheelVisual"
	var mesh_inst := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = width
	cyl.radial_segments = 20
	mesh_inst.mesh = cyl
	mesh_inst.rotation_degrees.z = 90.0
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.12, 0.13)
	mat.roughness = 0.85
	mesh_inst.material_override = mat
	pivot.add_child(mesh_inst)

	var rim := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(width + 0.01, radius * 1.35, radius * 0.22)
	rim.mesh = box
	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.76, 0.78, 0.82)
	rim_mat.metallic = 0.75
	rim_mat.roughness = 0.30
	rim.material_override = rim_mat
	pivot.add_child(rim)
	return pivot


func _build_tire_particles() -> void:
	_particles = GPUParticles3D.new()
	_particles.name = "TireParticles"
	_particles.amount = 24
	_particles.lifetime = 0.55
	_particles.emitting = false
	_particles.local_coords = false
	_particles.layers = 2

	_particle_mat = ParticleProcessMaterial.new()
	var side_x := -0.45 if is_left else 0.45
	_particle_mat.direction = Vector3(side_x, 0.14, 1.0).normalized()
	_particle_mat.spread = 22.0
	_particle_mat.initial_velocity_min = 1.4
	_particle_mat.initial_velocity_max = 3.2
	_particle_mat.gravity = Vector3(0.0, 0.12, 0.0)
	_particle_mat.scale_min = 0.14
	_particle_mat.scale_max = 0.36
	_particle_mat.color = Color(0.85, 0.85, 0.88, 0.42)
	_particles.process_material = _particle_mat

	var quad := QuadMesh.new()
	quad.size = Vector2(0.42, 0.42)
	var draw_mat := StandardMaterial3D.new()
	draw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	draw_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	draw_mat.vertex_color_use_as_albedo = true
	draw_mat.albedo_color = Color(1, 1, 1, 0.42)
	var grad := Gradient.new()
	grad.colors = PackedColorArray([Color(1, 1, 1, 0.75), Color(1, 1, 1, 0.28), Color(1, 1, 1, 0.0)])
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill = GradientTexture2D.FILL_RADIAL
	grad_tex.fill_from = Vector2(0.5, 0.5)
	grad_tex.fill_to = Vector2(0.5, 0.0)
	grad_tex.width = 64
	grad_tex.height = 64
	draw_mat.albedo_texture = grad_tex
	quad.material = draw_mat
	_particles.draw_pass_1 = quad
	add_child(_particles)


func update_suspension(dt: float, anti_roll_force: float) -> void:
	prev_compression = compression
	impact_thump = 0.0
	_shape_cast.force_shapecast_update()

	if not _shape_cast.is_colliding():
		_air_ticks += 1
		if _air_ticks < 3:
			normal_load *= 0.88
			return
		is_grounded = false
		compression = lerpf(compression, 0.0, clampf(dt * 12.0, 0.0, 1.0))
		compression_vel = lerpf(compression_vel, 0.0, clampf(dt * 14.0, 0.0, 1.0))
		normal_load = 0.0
		return

	_air_ticks = 0

	var was_grounded := is_grounded
	is_grounded = true
	contact_point = _shape_cast.get_collision_point(0)
	contact_normal = _shape_cast.get_collision_normal(0)

	var collider := _shape_cast.get_collider(0)
	if collider and collider.has_meta("surface_id"):
		current_surface = SurfaceData.get_preset(str(collider.get_meta("surface_id")))
	elif collider and (collider.get_class() == "Terrain3D" or "terrain" in collider.name.to_lower()):
		current_surface = SurfaceData.get_preset("dirt")
	else:
		current_surface = SurfaceData.get_preset("dry_asphalt")

	var hit_fraction := _shape_cast.get_closest_collision_safe_fraction()
	var cast_len := rest_length + radius * 0.06
	var current_len := hit_fraction * cast_len
	# Guard against Godot ShapeCast3D returning safe_fraction=1.0 on ConcavePolygonShape3D
	# at large world coordinates or initial sphere overlap while is_colliding() is true:
	# derive geometric strut length directly from contact_point along the suspension down-axis.
	var sphere_r := radius * 0.94
	var down_axis := -global_transform.basis.y
	var geom_len := (contact_point - global_position).dot(down_axis) - sphere_r
	if hit_fraction >= 0.999 and geom_len < rest_length:
		current_len = maxf(geom_len, 0.0)
	else:
		current_len = minf(current_len, maxf(geom_len, 0.0))
	compression = clampf(rest_length - current_len, 0.0, max_travel)
	var raw_comp_vel := clampf((compression - prev_compression) / maxf(dt, 0.0001), -4.5, 4.5)
	compression_vel = lerpf(compression_vel, raw_comp_vel, clampf(dt * 28.0, 0.0, 1.0))

	if not was_grounded and compression_vel > 0.65:
		impact_thump = clampf(compression_vel / 4.0, 0.15, 1.0)
	elif compression_vel > 1.8:
		impact_thump = clampf((compression_vel - 1.5) / 4.5, 0.0, 0.9)

	# Hooke's law + digressive motorsport bump/rebound damping + progressive quadratic bump-stop + ARB
	var f_spring := spring_stiffness * compression
	var damp_coeff := bump_damping if compression_vel >= 0.0 else rebound_damping
	var abs_cv := absf(compression_vel)
	var eff_cv := abs_cv if abs_cv <= 0.85 else (0.85 + (abs_cv - 0.85) * 0.45)
	var f_damp := damp_coeff * signf(compression_vel) * eff_cv

	var bump_stop := 0.0
	var bs_start := max_travel * 0.78
	if compression > bs_start:
		var bs_u := clampf((compression - bs_start) / maxf(max_travel - bs_start, 0.01), 0.0, 1.5)
		bump_stop = (bs_u * bs_u) * spring_stiffness * (max_travel * 0.65)

	var nominal_corner_load := maxf(_static_sag * spring_stiffness, 1500.0)
	f_damp = clampf(f_damp, -nominal_corner_load * 0.95, nominal_corner_load * 1.15)
	var target_load := clampf(f_spring + f_damp + bump_stop + anti_roll_force, 0.0, nominal_corner_load * 3.0)
	normal_load = target_load if not was_grounded else lerpf(normal_load, target_load, clampf(dt * 52.0, 0.0, 1.0))

	var force_pos := global_position - _body.global_position
	# Teardown-inspired invisible virtual track width: widens vertical support lever arm slightly
	# without touching visual wheel alignment so SUVs & fast corners feel planted and composed.
	if absf(virtual_track_scale - 1.0) > 0.001:
		var lat_axis := _body.global_transform.basis.x
		var lat_off := force_pos.dot(lat_axis)
		force_pos += lat_axis * (lat_off * (virtual_track_scale - 1.0))
	_body.apply_force(contact_normal * normal_load, force_pos)


func prepare_tire_tick(dt: float, steer_rad: float, raw_brake_torque: float, handbrake_torque: float) -> void:
	## Runs once per 120 Hz tick before the 4x (480 Hz) coupled powertrain-wheel loop.
	steer_angle = (steer_rad if is_steerable else 0.0) + _static_toe_rad
	_accum_fx = 0.0
	_accum_fy = 0.0
	_accum_mz = 0.0
	_accum_drive_t = 0.0
	_accum_brake_t = 0.0
	_accum_hb_t = 0.0
	_substep_count = 0

	if not is_grounded:
		brake_temp_c = maxf(35.0, brake_temp_c - (brake_temp_c - 35.0) * 0.03 * dt)
		return

	# Wheel orientation rotated around chassis local UP (correct on hills & banked corners!)
	var wheel_basis := global_transform.basis.rotated(global_transform.basis.y, steer_angle)
	var wf := -wheel_basis.z
	var wr := wheel_basis.x
	wf = wf - contact_normal * wf.dot(contact_normal)
	wr = wr - contact_normal * wr.dot(contact_normal)
	_tick_wheel_fwd = wf.normalized() if wf.length_squared() > 1e-6 else -wheel_basis.z
	_tick_wheel_right = wr.normalized() if wr.length_squared() > 1e-6 else wheel_basis.x

	var r_vec := contact_point - _body.global_position
	var point_vel := _body.linear_velocity + _body.angular_velocity.cross(r_vec)
	_tick_v_long = point_vel.dot(_tick_wheel_fwd)
	_tick_v_lat = point_vel.dot(_tick_wheel_right)
	_smoothed_v_lat = _tick_v_lat

	# Brake disc temperature & fade
	var total_raw_brake := raw_brake_torque + handbrake_torque
	var brake_power_kw := (total_raw_brake * brake_fade_mult * absf(angular_velocity)) * 0.001
	var brake_airflow := 0.015 + clampf(absf(_tick_v_long) / 45.0, 0.0, 0.065)
	brake_temp_c = clampf(brake_temp_c + (brake_power_kw * 0.42 - (brake_temp_c - 35.0) * brake_airflow) * dt, 35.0, 900.0)
	if brake_temp_c < 90.0:
		brake_fade_mult = lerpf(0.93, 1.00, clampf((brake_temp_c - 35.0) / 55.0, 0.0, 1.0))
	elif brake_temp_c <= _brake_fade_temp_c:
		var opt_t := 1.0 - clampf(absf(brake_temp_c - _brake_opt_temp_c) / 300.0, 0.0, 1.0)
		brake_fade_mult = 1.00 + opt_t * 0.03
	else:
		brake_fade_mult = lerpf(1.00, 0.62, clampf((brake_temp_c - _brake_fade_temp_c) / 240.0, 0.0, 1.0))

	# Ideal-gas tire pressure + SETA thermal & wear modifiers
	tire_psi = tire_cold_psi * ((tire_temp_core + 273.15) / (35.0 + 273.15))
	_tick_psi_err = tire_psi - tire_opt_psi
	var psi_grip_mult := 1.0 - clampf((absf(_tick_psi_err) - 2.0) * 0.012, 0.0, 0.07)
	var psi_stiff_mult := clampf(1.0 + _tick_psi_err * 0.016, 0.86, 1.12)

	var temp_grip_mult := 1.02 * psi_grip_mult
	var temp_stiff_mult := 1.00 * psi_stiff_mult
	if tire_temp_c < tire_opt_temp_min:
		var cold_span := maxf(tire_opt_temp_min - 30.0, 15.0)
		var cold_t := clampf((tire_temp_c - 30.0) / cold_span, 0.0, 1.0)
		cold_t = cold_t * cold_t * (3.0 - 2.0 * cold_t)
		temp_grip_mult = lerpf(tire_cold_grip_min, 1.02, cold_t) * psi_grip_mult
		temp_stiff_mult = lerpf(1.09, 1.00, cold_t) * psi_stiff_mult
	elif tire_temp_c > tire_opt_temp_max:
		var hot_t := clampf((tire_temp_c - tire_opt_temp_max) / 35.0, 0.0, 1.0)
		temp_grip_mult = lerpf(1.02, tire_hot_grip_min, hot_t) * psi_grip_mult
		temp_stiff_mult = lerpf(1.00, 0.78, hot_t) * psi_stiff_mult

	var wear_grip_mult := lerpf(0.76, 1.0, sqrt(clampf(tire_wear, 0.0, 1.0)))
	_tick_combined_grip_mult = temp_grip_mult * wear_grip_mult
	_tick_temp_stiff_mult = temp_stiff_mult

	# Dynamic wheel camber (static + bump camber gain + caster steer gain + body roll inclination)
	var side_sign := -1.0 if is_left else 1.0
	var bump_gain_deg := -clampf(compression - _static_sag, -0.06, 0.10) * 14.0
	var caster_gain_deg := 0.0
	if is_front and absf(steer_angle) > 0.005:
		caster_gain_deg = -sin(deg_to_rad(5.8)) * rad_to_deg(steer_angle) * side_sign
	var roll_tilt_rad := asin(clampf(wheel_basis.y.dot(_tick_wheel_right), -0.35, 0.35)) * 0.58
	_tick_camber_rad = deg_to_rad(_static_camber_deg + bump_gain_deg + caster_gain_deg) + (roll_tilt_rad * side_sign)


func step_tire_substep(
	sub_dt: float,
	drive_torque: float,
	brake_torque: float,
	handbrake_torque: float,
	lateral_grip_mult: float = 1.0
) -> void:
	## 480 Hz coupled Pacejka MF5.2 + transient slip relaxation + true semi-implicit wheel ODE.
	_accum_drive_t += drive_torque
	_accum_brake_t += brake_torque
	_accum_hb_t += handbrake_torque
	_substep_count += 1

	if not is_grounded:
		var air_brake := (brake_torque + handbrake_torque) * brake_fade_mult + 3.0
		var om_next := angular_velocity + (drive_torque / _wheel_inertia) * sub_dt
		var d_brk := (air_brake / _wheel_inertia) * sub_dt
		angular_velocity = 0.0 if absf(om_next) <= d_brk else (om_next - signf(om_next) * d_brk)
		angular_velocity = clampf(angular_velocity, -260.0, 260.0)
		_patch_omega = angular_velocity
		_eff_slip_ratio = lerpf(_eff_slip_ratio, 0.0, clampf(sub_dt * 18.0, 0.0, 1.0))
		_eff_slip_angle = lerpf(_eff_slip_angle, 0.0, clampf(sub_dt * 18.0, 0.0, 1.0))
		last_tire_output.reset()
		return

	var side_sign := -1.0 if is_left else 1.0
	var v_long := _tick_v_long
	var v_lat := _tick_v_lat

	# 1. Exact exponential transient slip relaxation ODE (sigma_x = 0.08m, sigma_y = 0.16..0.22m)
	var wheel_vel := angular_velocity * radius
	var v_denom_x := maxf(maxf(absf(v_long), absf(wheel_vel)), 0.75)
	var kappa_kin := clampf((wheel_vel - v_long) / v_denom_x, -2.5, 2.5)
	var alpha_kin := atan2(-v_lat, sqrt(v_long * v_long + 1.25 * 1.25))

	var sigma_x := 0.055
	var sigma_y := 0.095 + 0.035 * clampf(normal_load / _nominal_corner_load, 0.5, 1.8)
	var v_relax_x := maxf(absf(v_long), 12.0)
	var v_relax_y := maxf(absf(v_long), 4.5)
	var rel_x := 1.0 - exp(-(v_relax_x / sigma_x) * sub_dt)
	var rel_y := 1.0 - exp(-(v_relax_y / sigma_y) * sub_dt)
	_eff_slip_ratio = lerpf(_eff_slip_ratio, kappa_kin, rel_x)
	_eff_slip_angle = lerpf(_eff_slip_angle, alpha_kin, rel_y)

	# 2. Evaluate Pacejka MF5.2 combined-slip forces + exact saturation-aware dFx/dkappa
	var axle_lat_stiff := tire_stiffness_lat * _axle_lat_stiff_mult
	var axle_bias := lerpf(1.0, _axle_lat_grip_mult, clampf((lateral_grip_mult - 0.70) / 0.30, 0.0, 1.0)) if not is_front else _axle_lat_grip_mult
	var axle_lat_grip := lateral_grip_mult * axle_bias

	BrushTireModel.compute_forces(
		normal_load,
		v_long,
		v_lat,
		angular_velocity,
		radius,
		tire_base_grip,
		tire_stiffness_long,
		axle_lat_stiff,
		current_surface,
		last_tire_output,
		axle_lat_grip,
		_tick_combined_grip_mult,
		_tick_camber_rad,
		_tick_temp_stiff_mult,
		_nominal_corner_load,
		side_sign,
		_eff_slip_ratio,
		_eff_slip_angle,
		tire_slide_bonus,
		feel_plateau_bonus
	)

	# 3. True Semi-Implicit Wheel Spin ODE with exact relaxed-slip Jacobian:
	#    d(Fx)/d(omega) = (dFx/dkappa) * rel_x * (R / v_denom_x).
	#    Eliminates phantom free-rolling wheel drag at low speeds while staying unconditionally stable!
	var fx := last_tire_output.force_long
	var t_road := fx * radius
	var k_omega := (last_tire_output.d_fx_d_kappa * rel_x * radius * radius) / v_denom_x
	var denom := _wheel_inertia + k_omega * sub_dt

	var omega_no_brake := angular_velocity + ((drive_torque - t_road) * sub_dt) / maxf(denom, 0.05)

	# Exact Coulomb static/dynamic braking clamp (locks smoothly to 0 with zero sign-flip chatter)
	var total_brake := (brake_torque + handbrake_torque) * brake_fade_mult
	if total_brake > 0.01:
		var d_omega_brake := (total_brake * sub_dt) / _wheel_inertia
		if absf(omega_no_brake) <= d_omega_brake:
			angular_velocity = 0.0
		else:
			angular_velocity = omega_no_brake - signf(omega_no_brake) * d_omega_brake
	else:
		angular_velocity = omega_no_brake

	angular_velocity = clampf(angular_velocity, -260.0, 260.0)
	_patch_omega = angular_velocity

	_accum_fx += fx
	_accum_fy += last_tire_output.force_lat
	_accum_mz += last_tire_output.aligning_torque


func finish_tire_tick(dt: float) -> void:
	## Runs once per 120 Hz tick after the 4 substeps: applies averaged forces with true anti-dive/anti-squat & roll-center geometry.
	var inv_n := 1.0 / float(maxi(_substep_count, 1))
	last_drive_torque = _accum_drive_t * inv_n
	last_brake_torque = _accum_brake_t * inv_n
	last_handbrake_torque = _accum_hb_t * inv_n

	if not is_grounded:
		last_tire_output.reset()
		_update_visuals(dt, 0.0)
		return

	var avg_fx := _accum_fx * inv_n
	var avg_fy := _accum_fy * inv_n
	var avg_mz := _accum_mz * inv_n
	last_tire_output.force_long = avg_fx
	last_tire_output.force_lat = avg_fy
	last_tire_output.aligning_torque = avg_mz

	# 1. 4-Zone SETA Thermal Model (I/M/O tread + Carcass Core) & Progressive Wear
	var patch_speed := sqrt(_tick_v_long * _tick_v_long + _tick_v_lat * _tick_v_lat)
	var load_norm := clampf(normal_load / _nominal_corner_load, 0.2, 1.8)
	var speed_norm := clampf(patch_speed / 18.0, 0.0, 2.0)
	var airflow := clampf(patch_speed / 50.0, 0.0, 1.0) * 0.026

	var long_heat := clampf(absf(last_tire_output.slip_ratio) * 2.5, 0.0, 1.6) * load_norm * speed_norm * 4.6
	var lat_heat := clampf(absf(last_tire_output.slip_angle) * 4.6, 0.0, 1.7) * load_norm * speed_norm * 4.4
	var flex_heat := clampf(patch_speed / 24.0, 0.0, 1.5) * load_norm * 1.05

	var c_deg := rad_to_deg(_tick_camber_rad)
	var shoulder_psi_bias := clampf(-_tick_psi_err * 0.018, -0.04, 0.08)
	var center_psi_bias := clampf(_tick_psi_err * 0.025, -0.04, 0.10)
	var w_i := clampf(0.34 - c_deg * 0.065 + shoulder_psi_bias, 0.10, 0.66)
	var w_o := clampf(0.34 + c_deg * 0.065 + shoulder_psi_bias, 0.10, 0.66)
	var w_m := clampf(0.36 + center_psi_bias, 0.22, 0.56)
	var w_sum := w_i + w_m + w_o
	w_i /= w_sum
	w_m /= w_sum
	w_o /= w_sum

	var h_i := long_heat * 0.33 + lat_heat * w_i + flex_heat * (0.28 + 0.16 * w_i)
	var h_m := long_heat * 0.34 + lat_heat * w_m + flex_heat * (0.28 + 0.16 * w_m)
	var h_o := long_heat * 0.33 + lat_heat * w_o + flex_heat * (0.28 + 0.16 * w_o)

	var surf_cool := 0.008 + airflow
	tire_temp_i = clampf(tire_temp_i + (h_i - (tire_temp_i - 35.0) * surf_cool + (tire_temp_core - tire_temp_i) * 0.08) * dt, 30.0, 145.0)
	tire_temp_m = clampf(tire_temp_m + (h_m - (tire_temp_m - 35.0) * surf_cool + (tire_temp_core - tire_temp_m) * 0.08) * dt, 30.0, 145.0)
	tire_temp_o = clampf(tire_temp_o + (h_o - (tire_temp_o - 35.0) * surf_cool + (tire_temp_core - tire_temp_o) * 0.08) * dt, 30.0, 145.0)

	var surf_avg := (tire_temp_i + tire_temp_m + tire_temp_o) / 3.0
	tire_temp_core = clampf(tire_temp_core + ((surf_avg - tire_temp_core) * 0.085 + flex_heat * 0.60 - (tire_temp_core - 35.0) * (0.0035 + airflow * 0.30)) * dt, 30.0, 125.0)
	tire_temp_c = lerpf(tire_temp_core, surf_avg, 0.45)

	if patch_speed > 2.0 and normal_load > 200.0:
		var slip_e := clampf(absf(last_tire_output.slip_ratio) * 1.4 + absf(last_tire_output.slip_angle) * 2.1, 0.0, 2.2)
		var over_heat_mult := 1.0 + clampf((tire_temp_c - tire_opt_temp_max) / 18.0, 0.0, 2.5)
		var wear_delta := (0.00018 + slip_e * 0.00145) * load_norm * clampf(patch_speed / 28.0, 0.1, 1.8) * over_heat_mult * tire_wear_rate * dt
		tire_wear = clampf(tire_wear - wear_delta, 0.0, 1.0)

	# 2. Geometric Force Application to Chassis RigidBody3D:
	#    - Longitudinal Fx + rolling resistance at contact patch adjusted for anti-dive / anti-squat
	#      (preserves authentic 75-82% dive/squat longitudinal weight transfer!)
	#    - Lateral Fy (including symmetric camber thrust) at Roll Center height
	var rolling_res := -signf(_tick_v_long) * current_surface.rolling_resistance * normal_load * clampf(absf(_tick_v_long) / 0.5, 0.0, 1.0)
	var anti_h := _com_height * (_anti_dive if avg_fx < 0.0 else _anti_squat)
	var long_r_vec := contact_point + _body.global_transform.basis.y * anti_h - _body.global_position
	var rc_r_vec := contact_point + _body.global_transform.basis.y * _roll_center_height - _body.global_position

	_body.apply_force(_tick_wheel_fwd * (avg_fx + rolling_res), long_r_vec)
	_body.apply_force(_tick_wheel_right * avg_fy, rc_r_vec)
	# Subtle real pneumatic-trail yaw aligning torque on chassis
	if absf(avg_mz) > 0.5:
		_body.apply_torque(contact_normal * clampf(avg_mz, -280.0, 280.0))

	_update_visuals(dt, last_tire_output.grip_utilization)


func update_tire_and_drive(
	dt: float,
	drive_torque: float,
	brake_torque: float,
	handbrake_torque: float,
	steer_rad: float,
	lateral_grip_mult: float = 1.0,
	_throttle_level: float = 0.0
) -> void:
	## Convenience single-tick wrapper (used by parked empty vehicles).
	prepare_tire_tick(dt, steer_rad, brake_torque, handbrake_torque)
	step_tire_substep(dt, drive_torque, brake_torque, handbrake_torque, lateral_grip_mult)
	finish_tire_tick(dt)


func _update_visuals(dt: float, slip_intensity: float) -> void:
	spin_angle = fmod(spin_angle + angular_velocity * dt, TAU)

	_visual_comp = lerpf(_visual_comp, compression, clampf(dt * 28.0, 0.0, 1.0))
	if _glb_steer_pivot and is_instance_valid(_glb_steer_pivot):
		_glb_steer_pivot.position.y = _glb_base_y + clampf((_visual_comp - _static_sag) * 1.0, -0.14, 0.14)
		_glb_steer_pivot.rotation.y = steer_angle if is_steerable else 0.0
		if _glb_spin_pivot and is_instance_valid(_glb_spin_pivot):
			_glb_spin_pivot.rotation.x = -spin_angle
	elif _wheel_visual and _wheel_visual.get_parent() == self:
		var susp_y := -(rest_length - _visual_comp)
		_wheel_visual.position = Vector3(0.0, susp_y, 0.0)
		_wheel_visual.rotation = Vector3(-spin_angle, steer_angle, 0.0)

	if _particles:
		var speed_mps := _body.linear_velocity.length()
		var smoke_thresh := maxf(current_surface.particle_slip_threshold * 0.85, 0.88) / maxf(tire_smoke_mult, 0.5)
		var spin_thresh := 0.28 / maxf(tire_smoke_mult, 0.5)
		var emit := is_grounded and (
			(slip_intensity > smoke_thresh and speed_mps > (4.5 if tire_smoke_mult > 1.1 else 6.5))
			or (absf(last_tire_output.slip_ratio) > spin_thresh and speed_mps > 1.5)
			or (current_surface.audio_profile in ["dirt", "gravel"] and speed_mps > 8.5)
		)
		_particles.emitting = emit
		if emit:
			var side_sign := -1.0 if is_left else 1.0
			var outward_offset := _body.global_transform.basis.x * (side_sign * (width * 0.65 + 0.08))
			var rearward_offset := _body.global_transform.basis.z * 0.28
			_particles.global_position = contact_point + contact_normal * 0.05 + outward_offset + rearward_offset
			var slide_alpha := clampf(lerpf(0.28, 0.62, clampf((slip_intensity - 0.85) * 1.3, 0.0, 1.0)), 0.28, 0.65)
			var pcol := current_surface.particle_color
			_particle_mat.color = Color(pcol.r, pcol.g, pcol.b, maxf(pcol.a, slide_alpha))
