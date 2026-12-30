class_name VehicleWheel
extends Node3D

## Custom Jolt ShapeCast3D wheel with Hooke's law suspension, asymmetric bump/rebound
## damping, anti-roll bar coupling, Brush tire model, and surface-aware tire particles.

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
var tire_wear_rate: float = 1.0 ## Compound wear multiplier (Street 0.55, Semi-Slick 1.0, Slick 1.45)
var tire_psi: float = 32.0 ## Live tire pressure (PSI, ideal-gas coupled to Core temp)
var tire_cold_psi: float = 31.0
var tire_opt_psi: float = 34.0
var brake_temp_c: float = 140.0 ## Brake disc/pad temperature (C)
var brake_fade_mult: float = 1.0 ## 1.0 nominal, drops >fade_temp_c
var _brake_opt_temp_c: float = 300.0
var _brake_fade_temp_c: float = 620.0
var _static_toe_rad: float = 0.0

var _shape_cast: ShapeCast3D
var _wheel_visual: Node3D
var _glb_steer_pivot: Node3D
var _glb_spin_pivot: Node3D
var _glb_base_y: float = 0.0
var _particles: GPUParticles3D
var _particle_mat: ParticleProcessMaterial
var _body: RigidBody3D
var _wheel_inertia: float = 1.15
var _static_sag: float = 0.08
var _roll_center_height: float = 0.16
var _smoothed_v_lat: float = 0.0
var _patch_omega: float = 0.0
var _visual_comp: float = 0.08
var _static_camber_deg: float = -1.2
var _axle_lat_grip_mult: float = 1.0
var _axle_lat_stiff_mult: float = 1.0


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
	# Positive toe_deg = toe-out: Left turns +deg (left), Right turns -deg (right)
	_static_toe_rad = deg_to_rad(toe_deg) * (1.0 if is_left else -1.0)
	_roll_center_height = cfg.com_height_m * (cfg.roll_center_front_ratio if is_front else cfg.roll_center_rear_ratio)
	tire_cold_psi = cfg.cold_psi_front if is_front else cfg.cold_psi_rear
	tire_opt_psi = cfg.optimal_psi
	tire_psi = tire_cold_psi * ((tire_temp_core + 273.15) / (35.0 + 273.15))
	_brake_opt_temp_c = cfg.brake_opt_temp_c
	_brake_fade_temp_c = cfg.brake_fade_temp_c
	var corner_mass := cfg.curb_weight_kg * (cfg.weight_distribution_front if is_front else (1.0 - cfg.weight_distribution_front)) * 0.5
	_static_sag = clampf((corner_mass * 9.81) / maxf(spring_stiffness, 1000.0), max_travel * 0.25, max_travel * 0.58)
	# Effective reflected wheel + half-shaft inertia for smooth 120 Hz integration
	_wheel_inertia = maxf(2.2 * radius * radius * 6.5, 1.4)
	current_surface = SurfaceData.get_preset("dry_asphalt")

	# Create ShapeCast3D sweep (sphere slightly smaller than radius to roll smoothly over CSG seams)
	_shape_cast = ShapeCast3D.new()
	_shape_cast.name = "WheelCast"
	var sphere := SphereShape3D.new()
	sphere.radius = radius * 0.94
	_shape_cast.shape = sphere
	_shape_cast.target_position = Vector3(0.0, -(rest_length + radius * 0.06), 0.0)
	_shape_cast.collision_mask = 1 # world_static layer only (never hits vehicle_chassis layer 2)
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

	# Rim spoke indicator so spin is clearly visible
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
	# Put tire smoke on Visual Layer 2 so interior cockpit cameras can cull it cleanly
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
	# Soft radial gradient smoke texture (replaces blocky white square quads)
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
		is_grounded = false
		compression = lerpf(compression, 0.0, clampf(dt * 12.0, 0.0, 1.0))
		compression_vel = lerpf(compression_vel, 0.0, clampf(dt * 14.0, 0.0, 1.0))
		normal_load = 0.0
		return

	var was_grounded := is_grounded
	is_grounded = true
	contact_point = _shape_cast.get_collision_point(0)
	contact_normal = _shape_cast.get_collision_normal(0)

	# Detect surface material metadata on the collider (Terrain3D off-road -> dirt)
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
	compression = clampf(rest_length - current_len, 0.0, max_travel)
	# Smoothed suspension velocity to prevent 120 Hz ShapeCast chatter & kerb spikes
	var raw_comp_vel := clampf((compression - prev_compression) / maxf(dt, 0.0001), -4.5, 4.5)
	compression_vel = lerpf(compression_vel, raw_comp_vel, clampf(dt * 28.0, 0.0, 1.0))

	if not was_grounded and compression_vel > 0.65:
		impact_thump = clampf(compression_vel / 4.0, 0.15, 1.0)
	elif compression_vel > 1.8:
		impact_thump = clampf((compression_vel - 1.5) / 4.5, 0.0, 0.9)

	# Hooke's law + digressive motorsport bump/rebound damping (blow-off knee at 0.85 m/s) + ARB
	var f_spring := spring_stiffness * compression
	var damp_coeff := bump_damping if compression_vel >= 0.0 else rebound_damping
	var abs_cv := absf(compression_vel)
	var eff_cv := abs_cv if abs_cv <= 0.85 else (0.85 + (abs_cv - 0.85) * 0.45)
	var f_damp := damp_coeff * signf(compression_vel) * eff_cv
	# Smooth progressive quadratic rubber bump-stop (eliminates harsh single-tick load spikes!)
	var bump_stop := 0.0
	var bs_start := max_travel * 0.78
	if compression > bs_start:
		var bs_u := clampf((compression - bs_start) / maxf(max_travel - bs_start, 0.01), 0.0, 1.5)
		bump_stop = (bs_u * bs_u) * spring_stiffness * (max_travel * 0.65)

	var nominal_corner_load := maxf(_static_sag * spring_stiffness, 1500.0)
	# Cap high-speed damper force to realistic motorsport blow-off limit (prevents sharp kerb edge spikes)
	f_damp = clampf(f_damp, -nominal_corner_load * 0.95, nominal_corner_load * 1.15)
	normal_load = clampf(f_spring + f_damp + bump_stop + anti_roll_force, 0.0, nominal_corner_load * 3.0)

	# Apply suspension force at the strut mount (global_position) so pitch & roll act cleanly on the chassis
	var force_pos := global_position - _body.global_position
	var susp_force := contact_normal * normal_load
	_body.apply_force(susp_force, force_pos)


func update_tire_and_drive(
	dt: float,
	drive_torque: float,
	brake_torque: float,
	handbrake_torque: float,
	steer_rad: float,
	lateral_grip_mult: float = 1.0,
	throttle_level: float = 0.0
) -> void:
	last_drive_torque = drive_torque
	last_brake_torque = brake_torque
	last_handbrake_torque = handbrake_torque
	steer_angle = (steer_rad if is_steerable else 0.0) + _static_toe_rad

	if not is_grounded:
		# Free wheel spin in air + brake disc cooling
		var air_brake := brake_torque + handbrake_torque
		var net_air_t := drive_torque - signf(angular_velocity) * (air_brake + 4.0)
		angular_velocity += (net_air_t / _wheel_inertia) * dt
		if absf(angular_velocity) < 0.2 and absf(drive_torque) < 5.0:
			angular_velocity = 0.0
		_patch_omega = angular_velocity
		brake_temp_c = maxf(35.0, brake_temp_c - (brake_temp_c - 35.0) * 0.03 * dt)
		last_tire_output.reset()
		_update_visuals(dt, 0.0)
		return

	# Wheel frame in world space (rotated by steer_angle around chassis up)
	var wheel_basis := global_transform.basis.rotated(Vector3.UP, steer_angle)
	var wheel_forward := -wheel_basis.z # Godot forward is -Z
	var wheel_right := wheel_basis.x

	# Project onto contact plane
	wheel_forward = (wheel_forward - contact_normal * wheel_forward.dot(contact_normal)).normalized()
	wheel_right = (wheel_right - contact_normal * wheel_right.dot(contact_normal)).normalized()

	# Contact patch velocity including body angular velocity
	var r_vec := contact_point - _body.global_position
	var point_vel := _body.linear_velocity + _body.angular_velocity.cross(r_vec)
	var v_long := point_vel.dot(wheel_forward)
	var v_lat := point_vel.dot(wheel_right)
	# SETA-inspired load-dependent carcass/sidewall relaxation length (0.11m..0.22m)
	var dyn_relax_m := 0.11 + 0.06 * clampf(normal_load / 4000.0, 0.5, 1.8)
	var relax_rate := clampf(maxf(absf(v_long), 4.0) / dyn_relax_m, 22.0, 120.0)
	_smoothed_v_lat = lerpf(_smoothed_v_lat, v_lat, clampf(dt * relax_rate, 0.0, 1.0))

	# 1. Update brake disc temperature & fade, then integrate wheel angular velocity
	var free_omega := v_long / maxf(radius, 0.1)
	var raw_brake := brake_torque + handbrake_torque
	var brake_power_kw := (raw_brake * brake_fade_mult * absf(angular_velocity)) * 0.001
	var brake_airflow := 0.015 + clampf(absf(v_long) / 45.0, 0.0, 0.065)
	brake_temp_c = clampf(brake_temp_c + (brake_power_kw * 0.42 - (brake_temp_c - 35.0) * brake_airflow) * dt, 35.0, 900.0)
	if brake_temp_c < 90.0:
		brake_fade_mult = lerpf(0.93, 1.00, clampf((brake_temp_c - 35.0) / 55.0, 0.0, 1.0))
	elif brake_temp_c <= _brake_fade_temp_c:
		var opt_t := 1.0 - clampf(absf(brake_temp_c - _brake_opt_temp_c) / 300.0, 0.0, 1.0)
		brake_fade_mult = 1.00 + opt_t * 0.03
	else:
		brake_fade_mult = lerpf(1.00, 0.62, clampf((brake_temp_c - _brake_fade_temp_c) / 240.0, 0.0, 1.0))

	var total_brake := raw_brake * brake_fade_mult
	# True physical wheel-road coupling matched to BrushTireModel's effective slope:
	# - Delivers 100% of real engine/gearbox wheel torque up to the surface's grip limit (no torque starvation!)
	# - On dry asphalt: wheelspin breaks loose cleanly at 70-100% throttle when torque exceeds grip (e.g. Supra 1st, Rev->1st snap)
	# - On slick surfaces (wet/dirt/gravel/ice): breaks loose naturally at lower throttle proportional to surface grip!
	var surf_mu := tire_base_grip * current_surface.grip_multiplier
	var max_road_torque := surf_mu * 1.14 * normal_load * radius
	var surf_stiff := tire_stiffness_long * current_surface.slip_stiffness_multiplier
	# Match BrushTireModel's real cubic slope (~0.85x effective secant) so Fx == drive_torque / radius!
	var k_tire := (0.85 * surf_stiff * normal_load * radius * radius) / maxf(absf(v_long), 3.5)
	var k_imp := (k_tire * dt) / _wheel_inertia
	var brake_sign := signf(angular_velocity) if absf(angular_velocity) > 0.05 else signf(v_long)
	var applied_t := drive_torque - brake_sign * total_brake

	# Pure free-rolling undriven wheels track ground speed cleanly once near free_omega
	# (prevents 0 -> 68 rad/s single-tick teleport when releasing a locked handbrake!)
	if absf(drive_torque) < 0.5 and total_brake < 0.5 and handbrake_torque < 0.5 and absf(angular_velocity - free_omega) < 4.5:
		angular_velocity = free_omega
		_patch_omega = free_omega
	# True mechanical handbrake lock only when brake torque actually overcomes road grip (or at crawl speed);
	# partial pull slows wheels progressively via the implicit tire-brake solver instead of snapping to 0!
	elif handbrake_torque > maxf(max_road_torque * 0.85, 450.0) and absf(drive_torque) < handbrake_torque * 0.9:
		angular_velocity = move_toward(angular_velocity, 0.0, (handbrake_torque / _wheel_inertia) * dt * 1.5)
		if absf(angular_velocity) < 1.5:
			angular_velocity = 0.0
			_patch_omega = 0.0
	elif absf(v_long) < 1.2 and handbrake_torque > 350.0 and absf(drive_torque) < handbrake_torque:
		angular_velocity = move_toward(angular_velocity, 0.0, (handbrake_torque / _wheel_inertia) * dt * 1.8)
		if absf(angular_velocity) < 1.5:
			angular_velocity = 0.0
			_patch_omega = 0.0
	elif total_brake > 0.5 and absf(drive_torque) < total_brake and absf(v_long) < 0.35 and absf(angular_velocity) < (total_brake / _wheel_inertia) * dt:
		angular_velocity = 0.0
		_patch_omega = 0.0
	else:
		# Semi-implicit Newton-linearized wheel integrator coupled directly to BrushTireModel's
		# actual Fx reaction torque (T_road = Fx * radius), eliminating torque-vs-Fx mismatch
		# while staying unconditionally stable at 120 Hz:
		#   I * (w_new - w) / dt = applied_t - (T_road_prev + k_lin * (w_new - w))
		var t_road_prev := last_tire_output.force_long * radius
		var k_lin := (1.30 * surf_stiff * normal_load * radius * radius) / maxf(absf(v_long), 2.5)
		var denom := _wheel_inertia + k_lin * dt
		angular_velocity += ((applied_t - t_road_prev) * dt) / maxf(denom, 0.1)
		if total_brake > 10.0 and absf(drive_torque) < total_brake and signf(angular_velocity) != brake_sign and absf(v_long) < 1.5:
			angular_velocity = 0.0

	angular_velocity = clampf(angular_velocity, -260.0, 260.0)
	# Longitudinal carcass compliance (~0.075m relaxation length smooths launch/shift wind-up without starving torque)
	var long_relax_rate := clampf(maxf(absf(v_long), 7.5) / 0.075, 75.0, 180.0)
	_patch_omega = lerpf(_patch_omega, angular_velocity, clampf(dt * long_relax_rate, 0.0, 1.0))

	# Live ideal-gas tire pressure + SETA thermal grip & stiffness curve
	tire_psi = tire_cold_psi * ((tire_temp_core + 273.15) / (35.0 + 273.15))
	var psi_err := tire_psi - tire_opt_psi
	var psi_grip_mult := 1.0 - clampf((absf(psi_err) - 2.0) * 0.012, 0.0, 0.07)
	var psi_stiff_mult := clampf(1.0 + psi_err * 0.016, 0.86, 1.12)

	var temp_grip_mult := 1.02 * psi_grip_mult
	var temp_stiff_mult := 1.00 * psi_stiff_mult
	if tire_temp_c < tire_opt_temp_min:
		var cold_span := maxf(tire_opt_temp_min - 30.0, 15.0)
		var cold_t := clampf((tire_temp_c - 30.0) / cold_span, 0.0, 1.0)
		# Smooth S-curve: cold tires noticeably lack grip, ramping smoothly into ideal window
		cold_t = cold_t * cold_t * (3.0 - 2.0 * cold_t)
		temp_grip_mult = lerpf(tire_cold_grip_min, 1.02, cold_t) * psi_grip_mult
		temp_stiff_mult = lerpf(1.09, 1.00, cold_t) * psi_stiff_mult
	elif tire_temp_c > tire_opt_temp_max:
		var hot_t := clampf((tire_temp_c - tire_opt_temp_max) / 35.0, 0.0, 1.0)
		temp_grip_mult = lerpf(1.02, tire_hot_grip_min, hot_t) * psi_grip_mult
		temp_stiff_mult = lerpf(1.00, 0.78, hot_t) * psi_stiff_mult

	# Dynamic suspension camber from per-car static setup + bump gain + steering caster + body roll
	var side_sign := -1.0 if is_left else 1.0
	var bump_gain_deg := -clampf(compression - _static_sag, -0.06, 0.10) * 14.0
	var caster_gain_deg := 0.0
	if is_front and absf(steer_angle) > 0.005:
		# 5.5 deg steering caster adds negative camber on outer wheel and positive on inner wheel
		caster_gain_deg = -sin(deg_to_rad(5.5)) * rad_to_deg(steer_angle) * side_sign
	# True wheel inclination relative to road normal (left turn -> car rolls right -> wheel_basis.y.dot(wheel_right) > 0 -> +camber on outer right wheel)
	var roll_tilt_rad := asin(clampf(wheel_basis.y.dot(wheel_right), -0.35, 0.35))
	var wheel_camber_rad := deg_to_rad(_static_camber_deg + bump_gain_deg + caster_gain_deg) + (roll_tilt_rad * side_sign)

	# 2. Compute Brush tire forces in-place using data-driven per-axle tire balance from VehicleConfig
	var axle_lat_stiff := tire_stiffness_lat * _axle_lat_stiff_mult
	var axle_bias := lerpf(1.0, _axle_lat_grip_mult, clampf((lateral_grip_mult - 0.70) / 0.30, 0.0, 1.0)) if not is_front else _axle_lat_grip_mult
	var axle_lat_grip := lateral_grip_mult * axle_bias
	# Realistic progressive tire wear grip curve (fresh 100% -> 1.00x, 50% -> 0.93x, worn 0% -> 0.76x)
	var wear_grip_mult := lerpf(0.76, 1.0, sqrt(clampf(tire_wear, 0.0, 1.0)))
	var combined_grip_mult := temp_grip_mult * wear_grip_mult

	var tire_out := BrushTireModel.compute_forces(
		normal_load,
		v_long,
		_smoothed_v_lat,
		_patch_omega,
		radius,
		tire_base_grip,
		tire_stiffness_long,
		axle_lat_stiff,
		current_surface,
		last_tire_output,
		axle_lat_grip,
		combined_grip_mult,
		wheel_camber_rad,
		temp_stiff_mult
	)

	# 4-Zone SETA Thermal Model: Inner / Middle / Outer tread surface + Carcass Core
	var patch_speed := sqrt(v_long * v_long + v_lat * v_lat)
	var load_norm := clampf(normal_load / 3500.0, 0.2, 1.8)
	var speed_norm := clampf(patch_speed / 18.0, 0.0, 2.0)
	var airflow := clampf(patch_speed / 50.0, 0.0, 1.0) * 0.026

	# Split heat between longitudinal slip (uniform) and lateral slip (camber-weighted across I / M / O)
	var long_heat := clampf(absf(tire_out.slip_ratio) * 2.5, 0.0, 1.6) * load_norm * speed_norm * 4.6
	var lat_heat := clampf(absf(tire_out.slip_angle) * 4.6, 0.0, 1.7) * load_norm * speed_norm * 4.4
	var flex_heat := clampf(patch_speed / 24.0, 0.0, 1.5) * load_norm * 1.05

	var c_deg := rad_to_deg(wheel_camber_rad)
	# High PSI balloons center tread (M); low PSI overworks shoulders (I & O)
	var shoulder_psi_bias := clampf(-psi_err * 0.018, -0.04, 0.08)
	var center_psi_bias := clampf(psi_err * 0.025, -0.04, 0.10)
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
	# Blend Core (55%) + Surface (45%) so short spin flashes don't destroy carcass grip memory
	tire_temp_c = lerpf(tire_temp_core, surf_avg, 0.45)

	# Progressive tire wear driven by sliding energy, load, speed, and overheating
	if patch_speed > 2.0 and normal_load > 200.0:
		var slip_e := clampf(absf(tire_out.slip_ratio) * 1.4 + absf(tire_out.slip_angle) * 2.1, 0.0, 2.2)
		var over_heat_mult := 1.0 + clampf((tire_temp_c - tire_opt_temp_max) / 18.0, 0.0, 2.5)
		var wear_delta := (0.00018 + slip_e * 0.00145) * load_norm * clampf(patch_speed / 28.0, 0.1, 1.8) * over_heat_mult * tire_wear_rate * dt
		tire_wear = clampf(tire_wear - wear_delta, 0.0, 1.0)

	# Rolling resistance
	var rolling_res := -signf(v_long) * current_surface.rolling_resistance * normal_load * clampf(absf(v_long) / 0.5, 0.0, 1.0)

	# Apply longitudinal + lateral tire force + camber thrust at roll-center height
	var camber_thrust := clampf(sin(wheel_camber_rad) * side_sign, -0.18, 0.18) * normal_load * 0.32 * lateral_grip_mult
	var rc_r_vec := contact_point + _body.global_transform.basis.y * _roll_center_height - _body.global_position
	var force_world := wheel_forward * (tire_out.force_long + rolling_res) + wheel_right * (tire_out.force_lat + camber_thrust)
	_body.apply_force(force_world, rc_r_vec)

	_update_visuals(dt, tire_out.grip_utilization)


func _update_visuals(dt: float, slip_intensity: float) -> void:
	spin_angle = fmod(spin_angle + angular_velocity * dt, TAU)

	_visual_comp = lerpf(_visual_comp, compression, clampf(dt * 28.0, 0.0, 1.0))
	if _glb_steer_pivot and is_instance_valid(_glb_steer_pivot):
		# Smooth visual suspension travel centered around true static sag + steering yaw + 4-wheel spin
		_glb_steer_pivot.position.y = _glb_base_y + clampf((_visual_comp - _static_sag) * 1.0, -0.14, 0.14)
		_glb_steer_pivot.rotation.y = steer_angle if is_steerable else 0.0
		if _glb_spin_pivot and is_instance_valid(_glb_spin_pivot):
			_glb_spin_pivot.rotation.x = -spin_angle
	elif _wheel_visual and _wheel_visual.get_parent() == self:
		var susp_y := -(rest_length - _visual_comp)
		_wheel_visual.position = Vector3(0.0, susp_y, 0.0)
		_wheel_visual.rotation = Vector3(-spin_angle, steer_angle, 0.0)

	# Surface-aware particles (spawned strictly outside the wheel outer edge & behind contact patch)
	if _particles:
		var speed_mps := _body.linear_velocity.length()
		var emit := is_grounded and (
			(slip_intensity > maxf(current_surface.particle_slip_threshold, 1.35) and speed_mps > 10.0)
			or (current_surface.audio_profile in ["dirt", "gravel"] and speed_mps > 8.5)
		)
		_particles.emitting = emit
		if emit:
			var side_sign := -1.0 if is_left else 1.0
			var outward_offset := _body.global_transform.basis.x * (side_sign * (width * 0.65 + 0.08))
			var rearward_offset := _body.global_transform.basis.z * 0.28
			_particles.global_position = contact_point + contact_normal * 0.05 + outward_offset + rearward_offset
			_particle_mat.color = current_surface.particle_color
