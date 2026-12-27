extends Node3D
class_name JoltVehicleWheel

## Data-driven suspension & Brush tire wheel node for JoltVehicleBody (120 Hz Jolt Physics).
## - ShapeCast3D sphere sweep avoids snagging on seams and curbs.
## - Spring rate, asymmetric bump/rebound damping, bump stop, and anti-roll bar derived from car preset.
## - Brush-inspired combined-slip tire model with load sensitivity, friction circle, and low-speed stabilization.
## - Procedural tire + rim + spoke visual tracks exact compression, steering, dynamic camber, and spin.

@export var is_front: bool = true
@export var is_left: bool = true
@export var is_steerable: bool = false
@export var is_driven: bool = false

# Data-driven physical parameters (configured by JoltVehicleBody from preset JSON)
var wheel_radius: float = 0.33
var tire_width: float = 0.235
var max_travel: float = 0.145
var rest_length: float = 0.24
var corner_mass_kg: float = 380.0
var nominal_load_n: float = 3727.8
var spring_stiffness: float = 42000.0
var bump_damping: float = 2800.0
var rebound_damping: float = 4200.0
var bump_stop_stiffness: float = 160000.0
var peak_grip_g: float = 0.96
var roll_center_height_m: float = 0.18
var static_camber_deg: float = -1.0
var wheel_inertia: float = 1.1

# Live state & telemetry
var steer_angle: float = 0.0
var angular_velocity: float = 0.0
var spin_angle: float = 0.0
var compression: float = 0.0
var prev_compression: float = 0.0
var compression_vel: float = 0.0
var is_grounded: bool = false
var contact_point: Vector3 = Vector3.ZERO
var contact_normal: Vector3 = Vector3.UP

var spring_force_n: float = 0.0
var damper_force_n: float = 0.0
var arb_force_n: float = 0.0
var normal_load_n: float = 0.0
var slip_ratio: float = 0.0
var slip_angle_rad: float = 0.0
var tire_force_long_n: float = 0.0
var tire_force_lat_n: float = 0.0
var grip_utilization: float = 0.0
var bump_stop_hit: float = 0.0

var _body: RigidBody3D = null
var _shapecast: ShapeCast3D = null
var _visual_steer: Node3D = null
var _visual_camber: Node3D = null
var _visual_spin: Node3D = null
var _prev_contact_dist: float = 0.0


func setup(body: RigidBody3D, params: Dictionary, create_visual: bool = true) -> void:
	_body = body
	wheel_radius = float(params.get("wheel_radius_m", 0.33))
	tire_width = float(params.get("tire_width_m", 0.235))
	max_travel = clampf(float(params.get("suspension_travel_m", 0.145)), 0.08, 0.30)
	corner_mass_kg = maxf(float(params.get("corner_mass_kg", 380.0)), 120.0)
	nominal_load_n = corner_mass_kg * 9.81
	peak_grip_g = clampf(float(params.get("peak_grip_g", 0.96)), 0.55, 1.65)
	roll_center_height_m = float(params.get("cg_height_m", 0.49)) * 0.36
	static_camber_deg = -1.2 if is_front else -0.8
	wheel_inertia = maxf(0.5 * (corner_mass_kg * 0.045) * wheel_radius * wheel_radius, 0.85)

	# Derive spring rate from preset, keeping wheel-rate natural frequency realistic (1.25 - 2.15 Hz)
	var raw_k := float(params.get("spring_n_m", 42000.0))
	var k_min := corner_mass_kg * pow(TAU * 1.25, 2.0)
	var k_max := corner_mass_kg * pow(TAU * 2.15, 2.0)
	spring_stiffness = clampf(raw_k, k_min, k_max)

	var damp_ratio := clampf(float(params.get("damper_ratio", 0.40)), 0.25, 0.70)
	var critical_c := 2.0 * sqrt(spring_stiffness * corner_mass_kg)
	# Asymmetric real-world valving: softer bump (compliance), firmer rebound (body control)
	bump_damping = critical_c * damp_ratio * 0.82
	rebound_damping = critical_c * damp_ratio * 1.28
	bump_stop_stiffness = spring_stiffness * 3.8

	# Preload rest length by static sag so front & rear sit level at the preset's ride height
	var static_sag := clampf(nominal_load_n / spring_stiffness, max_travel * 0.25, max_travel * 0.50)
	var ride_height_m := clampf(float(params.get("ride_height_m", 0.13)), 0.08, 0.28)
	rest_length = wheel_radius + ride_height_m * 0.45 + static_sag
	_prev_contact_dist = rest_length - static_sag

	_build_shapecast()
	if create_visual:
		_build_procedural_wheel_visual()


func _build_shapecast() -> void:
	if _shapecast != null:
		_shapecast.queue_free()
	_shapecast = ShapeCast3D.new()
	_shapecast.name = "WheelShapeCast"
	var sphere := SphereShape3D.new()
	sphere.radius = wheel_radius * 0.88
	_shapecast.shape = sphere
	_shapecast.target_position = Vector3(0.0, -(rest_length), 0.0)
	_shapecast.collision_mask = 1 # world_static
	_shapecast.exclude_parent = true
	if _body != null:
		_shapecast.add_exception(_body)
	_shapecast.max_results = 2
	add_child(_shapecast)


func _build_procedural_wheel_visual() -> void:
	if _visual_steer != null:
		_visual_steer.queue_free()

	_visual_steer = Node3D.new()
	_visual_steer.name = "WheelSteerPivot"
	add_child(_visual_steer)

	_visual_camber = Node3D.new()
	_visual_camber.name = "WheelCamberPivot"
	_visual_steer.add_child(_visual_camber)

	_visual_spin = Node3D.new()
	_visual_spin.name = "WheelSpinPivot"
	_visual_camber.add_child(_visual_spin)

	# Tire cylinder (rotated so cylinder axis aligns with local X axle)
	var tire_mesh := CylinderMesh.new()
	tire_mesh.top_radius = wheel_radius
	tire_mesh.bottom_radius = wheel_radius
	tire_mesh.height = tire_width
	tire_mesh.radial_segments = 20
	var tire_mat := StandardMaterial3D.new()
	tire_mat.albedo_color = Color(0.11, 0.11, 0.12)
	tire_mat.roughness = 0.88
	var tire_inst := MeshInstance3D.new()
	tire_inst.mesh = tire_mesh
	tire_inst.material_override = tire_mat
	tire_inst.rotation_degrees.z = 90.0
	_visual_spin.add_child(tire_inst)

	# Rim cylinder
	var rim_mesh := CylinderMesh.new()
	rim_mesh.top_radius = wheel_radius * 0.66
	rim_mesh.bottom_radius = wheel_radius * 0.66
	rim_mesh.height = tire_width * 1.03
	rim_mesh.radial_segments = 16
	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.76, 0.78, 0.82)
	rim_mat.metallic = 0.85
	rim_mat.roughness = 0.28
	var rim_inst := MeshInstance3D.new()
	rim_inst.mesh = rim_mesh
	rim_inst.material_override = rim_mat
	rim_inst.rotation_degrees.z = 90.0
	_visual_spin.add_child(rim_inst)

	# Visual spoke bar so rotation speed is immediately readable
	var spoke_mesh := BoxMesh.new()
	spoke_mesh.size = Vector3(tire_width * 1.08, wheel_radius * 1.18, wheel_radius * 0.14)
	var spoke_mat := StandardMaterial3D.new()
	spoke_mat.albedo_color = Color(0.18, 0.20, 0.24)
	spoke_mat.metallic = 0.7
	spoke_mat.roughness = 0.35
	var spoke_inst := MeshInstance3D.new()
	spoke_inst.mesh = spoke_mesh
	spoke_inst.material_override = spoke_mat
	_visual_spin.add_child(spoke_inst)


func update_suspension(dt: float, extra_arb_force_n: float) -> void:
	prev_compression = compression
	arb_force_n = extra_arb_force_n
	bump_stop_hit = 0.0

	if _shapecast == null or _body == null:
		return

	_shapecast.force_shapecast_update()
	if not _shapecast.is_colliding():
		is_grounded = false
		compression = move_toward(compression, 0.0, dt * 1.8)
		compression_vel = 0.0
		spring_force_n = 0.0
		damper_force_n = 0.0
		normal_load_n = 0.0
		return

	is_grounded = true
	contact_point = _shapecast.get_collision_point(0)
	contact_normal = _shapecast.get_collision_normal(0).normalized()

	var mount_pos := global_position
	var up_dir := global_transform.basis.y
	var dist_along_leg := (mount_pos - contact_point).dot(up_dir)
	var raw_comp := rest_length - dist_along_leg
	compression = clampf(raw_comp, 0.0, max_travel * 1.08)

	var raw_vel := clampf((compression - prev_compression) / maxf(dt, 0.0001), -4.5, 4.5)
	compression_vel = lerpf(compression_vel, raw_vel, clampf(dt * 45.0, 0.0, 1.0))

	# Hooke's Law spring + asymmetric bump/rebound damper + progressive bump stop
	spring_force_n = maxf(0.0, compression * spring_stiffness)
	var c := bump_damping if compression_vel >= 0.0 else rebound_damping
	damper_force_n = clampf(compression_vel * c, -nominal_load_n * 2.0, nominal_load_n * 2.2)

	var bump_start := max_travel * 0.82
	var bump_force := 0.0
	if compression > bump_start:
		var pen := compression - bump_start
		bump_force = bump_stop_stiffness * pen * (1.0 + pen * 6.0)
		bump_stop_hit = clampf(pen / maxf(max_travel * 0.25, 0.01), 0.0, 1.0)

	var total_n := maxf(0.0, spring_force_n + damper_force_n + bump_force + arb_force_n)
	# Clamp extreme spike on sudden spawn/teleport
	total_n = minf(total_n, nominal_load_n * 3.2)
	normal_load_n = total_n

	var force_pos := mount_pos - _body.global_position
	_body.apply_force(contact_normal * normal_load_n, force_pos)


func update_tire_and_drive(dt: float, drive_torque_nm: float, brake_torque_nm: float, in_steer_rad: float, lat_grip_mult: float = 1.0) -> void:
	steer_angle = in_steer_rad

	if not is_grounded or _body == null or normal_load_n <= 1.0:
		slip_ratio = 0.0
		slip_angle_rad = 0.0
		tire_force_long_n = 0.0
		tire_force_lat_n = 0.0
		grip_utilization = 0.0
		# Spin down gently in the air
		var free_alpha := (drive_torque_nm - signf(angular_velocity) * brake_torque_nm) / wheel_inertia
		angular_velocity = clampf(angular_velocity + free_alpha * dt, -260.0, 260.0)
		if absf(angular_velocity) < 0.05 and absf(drive_torque_nm) < 5.0:
			angular_velocity = 0.0
		_update_visuals(dt)
		return

	# Local contact basis aligned with steering angle (Godot forward = -Z)
	var wheel_basis := _body.global_transform.basis * Basis(Vector3.UP, steer_angle)
	var fwd_dir := (-wheel_basis.z).slide(contact_normal).normalized()
	var right_dir := wheel_basis.x.slide(contact_normal).normalized()
	if fwd_dir.length_squared() < 0.01:
		fwd_dir = (-_body.global_transform.basis.z).normalized()
	if right_dir.length_squared() < 0.01:
		right_dir = _body.global_transform.basis.x.normalized()

	var r_vec := contact_point - _body.global_position
	var point_vel := _body.linear_velocity + _body.angular_velocity.cross(r_vec)
	var v_long := point_vel.dot(fwd_dir)
	var v_lat := point_vel.dot(right_dir)
	var speed_abs := Vector2(v_long, v_lat).length()

	# Load-sensitive friction coefficient (Grip drops slightly under heavy vertical load -> rewards weight balance)
	var load_ratio := clampf(normal_load_n / maxf(nominal_load_n, 400.0), 0.25, 2.2)
	var mu := peak_grip_g * pow(load_ratio, -0.14) * clampf(lat_grip_mult, 0.15, 1.5)
	var max_force := mu * normal_load_n

	# Slip ratio & slip angle with smooth low-speed stabilization (prevents 0 km/h jitter)
	var wheel_speed := angular_velocity * wheel_radius
	var denom_long := maxf(absf(v_long), 1.6)
	slip_ratio = clampf((wheel_speed - v_long) / denom_long, -2.5, 2.5)
	var denom_lat := maxf(absf(v_long), 1.8)
	slip_angle_rad = atan2(v_lat, denom_lat)

	# Brush-inspired progressive stiffness curves (peak around 0.12-0.16 slip ratio / 7-9 deg slip angle)
	var long_stiffness := 11.5
	var lat_stiffness := 9.2
	var fx_raw := max_force * tanh(slip_ratio * long_stiffness)
	var fy_raw := -max_force * tanh(slip_angle_rad * lat_stiffness)

	# Smooth low-speed damping & static brake hold
	if speed_abs < 1.6:
		var damp_blend := clampf(1.0 - speed_abs / 1.6, 0.0, 1.0)
		fx_raw -= v_long * nominal_load_n * 0.45 * damp_blend
		fy_raw -= v_lat * nominal_load_n * 0.55 * damp_blend
		if absf(drive_torque_nm) < 8.0 and brake_torque_nm > 15.0 and speed_abs < 0.35:
			angular_velocity = 0.0

	# Combined-slip Friction Circle
	var total_mag := Vector2(fx_raw, fy_raw).length()
	if total_mag > max_force and total_mag > 0.001:
		var scale := max_force / total_mag
		fx_raw *= scale
		fy_raw *= scale

	tire_force_long_n = fx_raw
	tire_force_lat_n = fy_raw
	grip_utilization = clampf(Vector2(fx_raw, fy_raw).length() / maxf(max_force, 1.0), 0.0, 1.25)

	# Integrate wheel rotation from drive torque, tire reaction torque, and brake torque
	var net_torque := drive_torque_nm - (fx_raw * wheel_radius)
	var next_omega := angular_velocity + (net_torque / wheel_inertia) * dt
	# Apply brake torque cleanly without reversing spin direction
	var brake_delta := (brake_torque_nm / wheel_inertia) * dt
	if absf(next_omega) <= brake_delta:
		next_omega = 0.0
	else:
		next_omega -= signf(next_omega) * brake_delta
	angular_velocity = clampf(next_omega, -260.0, 260.0)

	# Apply tire force slightly raised toward roll center so body rolls realistically without tripping/flipping
	var rc_offset := contact_point + _body.global_transform.basis.y * roll_center_height_m - _body.global_position
	var world_tire_force := fwd_dir * fx_raw + right_dir * fy_raw
	_body.apply_force(world_tire_force, rc_offset)

	_update_visuals(dt)


func _update_visuals(dt: float) -> void:
	spin_angle = fmod(spin_angle - angular_velocity * dt, TAU)
	if _visual_steer == null:
		return

	# Place wheel center smoothly inside travel range so it never clips through ground or fenders
	var hub_y := -(rest_length - wheel_radius) + clampf(compression, 0.0, max_travel)
	_visual_steer.position = Vector3(0.0, hub_y, 0.0)
	_visual_steer.rotation = Vector3(0.0, steer_angle, 0.0)

	# Subtle static + dynamic compression camber gain
	var camber_deg := static_camber_deg - (compression / maxf(max_travel, 0.01)) * 1.4
	var camber_rad := deg_to_rad(camber_deg) * (-1.0 if is_left else 1.0)
	_visual_camber.rotation = Vector3(0.0, 0.0, camber_rad)
	_visual_spin.rotation = Vector3(spin_angle, 0.0, 0.0)
