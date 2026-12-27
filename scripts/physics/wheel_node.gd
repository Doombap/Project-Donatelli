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
	_roll_center_height = cfg.com_height_m * 0.32
	var corner_mass := cfg.curb_weight_kg * (cfg.weight_distribution_front if is_front else (1.0 - cfg.weight_distribution_front)) * 0.5
	_static_sag = clampf((corner_mass * 9.81) / maxf(spring_stiffness, 1000.0), max_travel * 0.25, max_travel * 0.45)
	# Effective reflected wheel + half-shaft inertia for smooth 120 Hz integration
	_wheel_inertia = maxf(2.2 * radius * radius * 6.5, 1.4)
	current_surface = SurfaceData.get_preset("dry_asphalt")

	# Create ShapeCast3D sweep (sphere slightly smaller than radius to roll smoothly over CSG seams)
	_shape_cast = ShapeCast3D.new()
	_shape_cast.name = "WheelCast"
	var sphere := SphereShape3D.new()
	sphere.radius = radius * 0.85
	_shape_cast.shape = sphere
	_shape_cast.target_position = Vector3(0.0, -(rest_length + radius * 0.15), 0.0)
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
		compression_vel = 0.0
		normal_load = 0.0
		return

	var was_grounded := is_grounded
	is_grounded = true
	contact_point = _shape_cast.get_collision_point(0)
	contact_normal = _shape_cast.get_collision_normal(0)

	# Detect surface material metadata on the collider
	var collider := _shape_cast.get_collider(0)
	if collider and collider.has_meta("surface_id"):
		current_surface = SurfaceData.get_preset(str(collider.get_meta("surface_id")))
	else:
		current_surface = SurfaceData.get_preset("dry_asphalt")

	var hit_fraction := _shape_cast.get_closest_collision_safe_fraction()
	var cast_len := rest_length + radius * 0.15
	var current_len := hit_fraction * cast_len
	compression = clampf(rest_length - current_len, 0.0, max_travel)
	# Smoothed suspension velocity to prevent kerb spike oscillations
	var raw_comp_vel := clampf((compression - prev_compression) / maxf(dt, 0.0001), -5.0, 5.0)
	compression_vel = lerpf(compression_vel, raw_comp_vel, clampf(dt * 45.0, 0.0, 1.0))

	if not was_grounded and compression_vel > 0.65:
		impact_thump = clampf(compression_vel / 4.0, 0.15, 1.0)
	elif compression_vel > 1.8:
		impact_thump = clampf((compression_vel - 1.5) / 4.5, 0.0, 0.9)

	# Hooke's law + asymmetric bump/rebound damping + anti-roll bar
	var f_spring := spring_stiffness * compression
	var damp_coeff := bump_damping if compression_vel >= 0.0 else rebound_damping
	var f_damp := damp_coeff * compression_vel
	# Bump-stop progressive stiffness near full travel
	var bump_stop := 0.0
	if compression > max_travel * 0.85:
		bump_stop = (compression - max_travel * 0.85) * spring_stiffness * 3.5

	var nominal_corner_load := maxf(_static_sag * spring_stiffness, 1500.0)
	normal_load = clampf(f_spring + f_damp + bump_stop + anti_roll_force, 0.0, nominal_corner_load * 3.4)

	# Apply suspension force at contact offset so Jolt generates natural pitch & roll
	var force_pos := contact_point - _body.global_position
	var susp_force := contact_normal * normal_load
	_body.apply_force(susp_force, force_pos)


func update_tire_and_drive(
	dt: float,
	drive_torque: float,
	brake_torque: float,
	handbrake_torque: float,
	steer_rad: float,
	lateral_grip_mult: float = 1.0
) -> void:
	steer_angle = steer_rad if is_steerable else 0.0

	if not is_grounded:
		# Free wheel spin in air
		var net_air_t := drive_torque - signf(angular_velocity) * (brake_torque + handbrake_torque + 4.0)
		angular_velocity += (net_air_t / _wheel_inertia) * dt
		if absf(angular_velocity) < 0.2 and absf(drive_torque) < 5.0:
			angular_velocity = 0.0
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
	# Tire sidewall relaxation length (~0.32m) for organic rubbery turn-in build-up
	var relax_rate := clampf(maxf(absf(v_long), 4.0) / 0.32, 10.0, 90.0)
	_smoothed_v_lat = lerpf(_smoothed_v_lat, v_lat, clampf(dt * relax_rate, 0.0, 1.0))

	# 1. Update wheel angular velocity FIRST with unconditionally stable semi-implicit integration
	var free_omega := v_long / maxf(radius, 0.1)
	var total_brake := brake_torque + handbrake_torque
	if absf(drive_torque) < 0.5 and total_brake < 0.5:
		# Free-rolling undriven wheel matches ground speed cleanly (zero parasitic drag or oscillation)
		angular_velocity = free_omega
	else:
		var k_tire := (tire_stiffness_long * normal_load * radius * radius) / maxf(absf(v_long), 2.5)
		var k_imp := (k_tire * dt) / _wheel_inertia
		var brake_sign := signf(angular_velocity) if absf(angular_velocity) > 0.05 else signf(v_long)
		var applied_t := drive_torque - brake_sign * total_brake

		if total_brake > 0.5 and absf(drive_torque) < total_brake and absf(angular_velocity) < (total_brake / _wheel_inertia) * dt:
			angular_velocity = 0.0
		else:
			angular_velocity = (angular_velocity + (applied_t / _wheel_inertia) * dt + k_imp * free_omega) / (1.0 + k_imp)

	angular_velocity = clampf(angular_velocity, -260.0, 260.0)

	# 2. Compute Brush tire forces in-place (zero per-tick heap allocation)
	var tire_out := BrushTireModel.compute_forces(
		normal_load,
		v_long,
		_smoothed_v_lat,
		angular_velocity,
		radius,
		tire_base_grip,
		tire_stiffness_long,
		tire_stiffness_lat,
		current_surface,
		last_tire_output,
		lateral_grip_mult
	)

	# Rolling resistance
	var rolling_res := -signf(v_long) * current_surface.rolling_resistance * normal_load * clampf(absf(v_long) / 0.5, 0.0, 1.0)

	# Apply longitudinal + lateral tire force at roll-center height so body pitches/rolls naturally without tripping
	var rc_r_vec := contact_point + _body.global_transform.basis.y * _roll_center_height - _body.global_position
	var force_world := wheel_forward * (tire_out.force_long + rolling_res) + wheel_right * tire_out.force_lat
	_body.apply_force(force_world, rc_r_vec)

	_update_visuals(dt, tire_out.grip_utilization)


func _update_visuals(dt: float, slip_intensity: float) -> void:
	spin_angle = fmod(spin_angle + angular_velocity * dt, TAU)

	if _glb_steer_pivot and is_instance_valid(_glb_steer_pivot):
		# Live suspension vertical travel centered around true static sag + front steering yaw + 4-wheel spin
		_glb_steer_pivot.position.y = _glb_base_y + clampf((compression - _static_sag) * 1.0, -0.14, 0.14)
		_glb_steer_pivot.rotation.y = steer_angle if is_steerable else 0.0
		if _glb_spin_pivot and is_instance_valid(_glb_spin_pivot):
			_glb_spin_pivot.rotation.x = -spin_angle
	elif _wheel_visual and _wheel_visual.get_parent() == self:
		var susp_y := -(rest_length - compression)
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
