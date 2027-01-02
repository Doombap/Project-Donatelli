class_name OnFootPlayer
extends CharacterBody3D

## Phase 3 First-Person On-Foot Controller + Vehicle Enter/Exit State Machine.
## Press [F] near a car to enter; press [F] inside a car to exit safely with door clearance raycast.

signal entered_vehicle(vehicle: VehicleController)
signal exited_vehicle(vehicle: VehicleController)
signal interact_prompt_changed(prompt_text: String)

const WALK_SPEED := 4.8
const SPRINT_SPEED := 7.6
const JUMP_VELOCITY := 4.6
const GRAVITY := 12.0
const INTERACT_RANGE := 4.0

var camera: Camera3D
var head_pivot: Node3D
var interact_ray: RayCast3D
var current_vehicle: VehicleController = null
var active_on_foot: bool = true

var _yaw: float = 0.0
var _pitch: float = 0.0
var _nearby_vehicle: VehicleController = null


func _ready() -> void:
	_yaw = rotation.y
	collision_layer = 4 # player_on_foot
	collision_mask = 1 | 2 # world_static + vehicle_chassis

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34
	cap.height = 1.75
	col.shape = cap
	col.position = Vector3(0.0, 0.875, 0.0)
	add_child(col)

	head_pivot = Node3D.new()
	head_pivot.name = "HeadPivot"
	head_pivot.position = Vector3(0.0, 1.62, 0.0)
	add_child(head_pivot)

	camera = Camera3D.new()
	camera.name = "OnFootCamera"
	camera.fov = 72.0
	camera.current = true
	head_pivot.add_child(camera)

	interact_ray = RayCast3D.new()
	interact_ray.name = "InteractRay"
	interact_ray.target_position = Vector3(0.0, 0.0, -INTERACT_RANGE)
	interact_ray.collision_mask = 2 # vehicle_chassis
	camera.add_child(interact_ray)

	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _is_ui_blocking_input() -> bool:
	var p := get_parent()
	if p != null and p.has_method("is_any_modal_open") and p.is_any_modal_open():
		return true
	return DisplayServer.get_name() != "headless" and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED and active_on_foot:
		_yaw -= event.relative.x * 0.0025
		_pitch = clampf(_pitch - event.relative.y * 0.0022, -1.35, 1.35)
		rotation.y = _yaw
		head_pivot.rotation.x = _pitch

	# Never let Ctrl+key shortcuts (e.g. Ctrl+F FeelMode, Ctrl+M Mouse Steering) exit/enter the car
	if event is InputEventKey and (event as InputEventKey).ctrl_pressed:
		return
	if event.is_action_pressed("interact"):
		if _is_ui_blocking_input():
			return
		if current_vehicle != null:
			exit_current_vehicle()
			get_viewport().set_input_as_handled()
		elif _nearby_vehicle != null:
			enter_vehicle(_nearby_vehicle)
			get_viewport().set_input_as_handled()


func _physics_process(dt: float) -> void:
	if not active_on_foot:
		return
	if _is_ui_blocking_input():
		velocity.x = lerpf(velocity.x, 0.0, clampf(dt * 12.0, 0.0, 1.0))
		velocity.z = lerpf(velocity.z, 0.0, clampf(dt * 12.0, 0.0, 1.0))
		if not is_on_floor():
			velocity.y -= GRAVITY * dt
		move_and_slide()
		return

	var pads := Input.get_connected_joypads()

	if not is_on_floor():
		velocity.y -= GRAVITY * dt
	elif Input.is_action_just_pressed("jump"):
		velocity.y = JUMP_VELOCITY

	# Gamepad radial-deadzone Right Stick camera look + Left Stick walk
	var joy_move_x := 0.0
	var joy_move_z := 0.0
	var joy_sprint := false
	if not pads.is_empty():
		var pid := pads[0]
		var r_vec := _apply_radial_deadzone(Vector2(
			Input.get_joy_axis(pid, JOY_AXIS_RIGHT_X),
			Input.get_joy_axis(pid, JOY_AXIS_RIGHT_Y)
		), 0.14, 1.45)
		if r_vec.length_squared() > 0.0:
			_yaw -= r_vec.x * dt * 2.6
			_pitch = clampf(_pitch - r_vec.y * dt * 2.0, -1.35, 1.35)
			rotation.y = _yaw
			head_pivot.rotation.x = _pitch
		var l_vec := _apply_radial_deadzone(Vector2(
			Input.get_joy_axis(pid, JOY_AXIS_LEFT_X),
			Input.get_joy_axis(pid, JOY_AXIS_LEFT_Y)
		), 0.14, 1.25)
		joy_move_x = l_vec.x
		joy_move_z = l_vec.y
		joy_sprint = Input.is_joy_button_pressed(pid, JOY_BUTTON_LEFT_STICK)

	var kb_x := 0.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		kb_x += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		kb_x -= 1.0
	var kb_z := 0.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		kb_z += 1.0
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		kb_z -= 1.0

	var move_x := joy_move_x if absf(joy_move_x) > absf(kb_x) else kb_x
	var move_z := joy_move_z if absf(joy_move_z) > absf(kb_z) else kb_z
	var wish_dir := (global_transform.basis * Vector3(move_x, 0.0, move_z))
	wish_dir.y = 0.0
	if wish_dir.length_squared() > 1.0:
		wish_dir = wish_dir.normalized()

	var spd := SPRINT_SPEED if (Input.is_action_pressed("sprint") or joy_sprint) else WALK_SPEED
	velocity.x = lerpf(velocity.x, wish_dir.x * spd, clampf(dt * 12.0, 0.0, 1.0))
	velocity.z = lerpf(velocity.z, wish_dir.z * spd, clampf(dt * 12.0, 0.0, 1.0))
	move_and_slide()

	_update_vehicle_interact_detection()


func _update_vehicle_interact_detection() -> void:
	var found: VehicleController = null
	interact_ray.force_raycast_update()
	if interact_ray.is_colliding():
		var col := interact_ray.get_collider()
		if col is VehicleController and not col.is_remote:
			found = col

	# Fallback proximity check within 3.2m so entering from the side feels effortless
	if found == null:
		var best_dist := 3.2
		for v in get_tree().get_nodes_in_group("vehicles"):
			if v is VehicleController and not v.is_remote:
				var d := global_position.distance_to(v.global_position)
				if d < best_dist:
					best_dist = d
					found = v

	if found != _nearby_vehicle:
		_nearby_vehicle = found
		if _nearby_vehicle:
			interact_prompt_changed.emit("[F / Y] Enter %s (%s)" % [_nearby_vehicle.config.display_name, _nearby_vehicle.config.drivetrain_layout])
		else:
			interact_prompt_changed.emit("")


func enter_vehicle(vehicle: VehicleController) -> void:
	if vehicle == null or vehicle.is_remote:
		return
	current_vehicle = vehicle
	active_on_foot = false
	visible = false
	set_collision_layer_value(3, false)
	camera.current = false

	vehicle.set_controlled(true)
	interact_prompt_changed.emit("")
	entered_vehicle.emit(vehicle)


func exit_current_vehicle() -> void:
	if current_vehicle == null:
		return
	var vehicle := current_vehicle
	vehicle.set_controlled(false)
	current_vehicle = null

	# Raycast driver-side door (RHD right / LHD left) for clearance, falling back to opposite door or roof (+Y)
	var exit_pos := _find_safe_exit_position(vehicle)
	global_position = exit_pos
	var fwd_flat := -vehicle.global_transform.basis.z
	fwd_flat.y = 0.0
	_yaw = atan2(-fwd_flat.x, -fwd_flat.z) if fwd_flat.length_squared() > 0.001 else vehicle.global_rotation.y
	rotation.y = _yaw
	_pitch = 0.0
	head_pivot.rotation.x = 0.0
	velocity = Vector3.ZERO

	active_on_foot = true
	visible = true
	set_collision_layer_value(3, true)
	exited_vehicle.emit(vehicle)
	camera.current = true


func _find_safe_exit_position(vehicle: VehicleController) -> Vector3:
	var space := get_world_3d().direct_space_state
	var half_w := vehicle.config.width_m * 0.5 + 0.85
	var center := vehicle.global_position + Vector3(0.0, 0.9, 0.0)
	var flat_right := vehicle.global_transform.basis.x
	flat_right.y = 0.0
	if flat_right.length_squared() < 0.001:
		flat_right = Vector3.RIGHT
	else:
		flat_right = flat_right.normalized()

	var primary_side := 1.0 if vehicle.config.is_rhd else -1.0
	var candidates := [
		vehicle.global_position + flat_right * (primary_side * half_w) + Vector3(0.0, 0.25, 0.0),
		vehicle.global_position - flat_right * (primary_side * half_w) + Vector3(0.0, 0.25, 0.0),
		vehicle.global_position + Vector3(0.0, vehicle.config.height_m + 0.65, 0.0),
	]

	for i in range(2):
		var target: Vector3 = candidates[i]
		# Check both world_static (1) and adjacent vehicle_chassis (2)
		var query := PhysicsRayQueryParameters3D.create(center, target + Vector3(0.0, 0.65, 0.0), 1 | 2)
		query.exclude = [vehicle.get_rid(), get_rid()]
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return target

	return candidates[2]


static func _apply_radial_deadzone(v: Vector2, dz: float, gamma: float) -> Vector2:
	var mag := v.length()
	if mag <= dz:
		return Vector2.ZERO
	var scaled := pow(clampf((mag - dz) / maxf(1.0 - dz, 0.001), 0.0, 1.0), gamma)
	return (v / mag) * scaled
