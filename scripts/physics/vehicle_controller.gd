class_name VehicleController
extends RigidBody3D

## Custom Jolt RigidBody3D Vehicle Controller (120 Hz)
## Supports FWD/RWD/AWD, Brush tires, ABS/TCS, aero, speed-sensitive controls,
## gamepad haptics, first-person/chase cameras, driver IK, 3D dashboard, and network sync.

signal telemetry_updated(telemetry: Dictionary)
signal state_changed()
signal shift_clunk_triggered(strength: float)

const PHYSICS_SUBSTEPS := 4

@export var vehicle_preset: String = "civic" ## civic, supra, impreza, tucson
@export var is_player_controlled: bool = false
@export var owner_peer_id: int = 1
@export var vehicle_id: int = 0

@export_group("Rally Handbrake Tuning")
@export var handbrake_rear_brake_torque_mult: float = 1.40 ## Heavy rear lock/brake multiplier
@export var handbrake_rear_lat_grip_mult: float = 0.58 ## Mild dynamic-friction trim (Pacejka G_yk already drops lateral grip on lock!)
@export var handbrake_engage_rate: float = 14.0 ## Fast progressive engagement (no uncontrollable snap)
@export var handbrake_recovery_time_s: float = 0.42 ## Smooth grip recovery duration on release

@export_group("Chassis & Body Roll Tuning")
@export var com_height_scale: float = 0.94 ## Near-real CoM height sells physical weight transfer, dive, squat, and roll
@export var anti_roll_scale: float = 0.62 ## Allows grounded 2.5-3.5 deg body roll so car feels heavy & keeps inside wheels planted
@export var spring_stiffness_scale: float = 1.0 ## Multiplier for suspension spring stiffness
@export var damper_scale: float = 1.0 ## Multiplier for bump & rebound damping
@export var gamepad_countersteer_assist: bool = true ## Subtle caster self-aligning torque on gamepad during real slides (>8 deg)

var config: VehicleConfig
var drivetrain: VehicleDrivetrain
var wheels: Array[VehicleWheel] = [] ## [FL, FR, RL, RR]
var _handbrake_state: float = 0.0 ## Smoothed 0..1 handbrake engagement / grip recovery state
var _caster_steer_rad: float = 0.0 ## Damped passive caster self-aligning rack angle
var _hb_prev_raw: bool = false
var _hb_tap_count: int = 0
var _hb_tap_window: float = 0.0
var _hb_flick_timer: float = 0.0
var _hb_hold_full_time: float = 0.0
var _hb_latched: bool = false
var _hb_ignore_until_release: bool = false

# Assists & state (ESC off by default so true FWD/RWD/AWD handling shines through; toggle with [V])
var abs_enabled: bool = true
var tcs_enabled: bool = true
var esc_enabled: bool = false
var speed_steer_enabled: bool = true
enum FeelMode { SIM, PRO_FEEL, DRIFT_FUN }
const FEEL_MODE_NAMES := ["SIM", "PRO_FEEL", "DRIFT_FUN"]
@export var feel_mode: int = FeelMode.PRO_FEEL ## 0=SIM (pure 1:1), 1=PRO_FEEL (default), 2=DRIFT_FUN
var tire_compound: int = 0 ## 0=Street, 1=Semi-Slick, 2=Slick, 3=Drift
const TIRE_COMPOUND_NAMES := ["Street", "Semi-Slick", "Slick", "Drift"]
const TIRE_COMPOUND_GRIP := [1.00, 1.16, 1.32, 0.86]
const TIRE_COMPOUND_FRONT_GRIP := [1.00, 1.16, 1.32, 0.94]
const TIRE_COMPOUND_STIFF := [1.00, 1.20, 1.28, 0.88]
var last_eff_max_steer_deg: float = 34.0
var abs_active: bool = false
var tcs_active: bool = false
var esc_active: bool = false
var _abs_hold: float = 0.0
var _tcs_hold: float = 0.0
var _esc_hold: float = 0.0
var _abs_pressure: PackedFloat32Array = PackedFloat32Array([1.0, 1.0, 1.0, 1.0])
var _tcs_cut_state: float = 0.0
var headlights_on: bool = false
var handbrake_active: bool = false
var brake_lights_on: bool = false

# Smoothed inputs
var input_throttle: float = 0.0
var input_brake: float = 0.0
var input_steer: float = 0.0
var input_handbrake: float = 0.0
var input_clutch: float = 0.0

# G-force tracking for camera & telemetry
var local_accel: Vector3 = Vector3.ZERO
var _prev_global_vel: Vector3 = Vector3.ZERO
const SkidmarkTrailScript := preload("res://scripts/vfx/skidmark_trail.gd")
const ExhaustBackfireScript := preload("res://scripts/vfx/exhaust_backfire_fx.gd")

var _impact_g: float = 0.0
var _airborne_timer: float = 0.0
var _prev_limiter_active: bool = false
var dynamic_camera_enabled: bool = true
var speed_vignette_enabled: bool = true
var _skidmark_trail: MeshInstance3D = null
var _backfire_fx: Node3D = null
var _shift_rumble_timer: float = 0.0
var _shift_rumble_amp: float = 0.0
var _shift_quality_timer: float = 0.0
var last_arb_force_front: float = 0.0
var last_arb_force_rear: float = 0.0
var last_aero_front_n: float = 0.0
var last_aero_rear_n: float = 0.0
var _spawn_transform: Transform3D

# Subsystems
var model_root: Node3D
var steering_wheel_node: Node3D
var _steering_wheel_base_rot: Vector3 = Vector3.ZERO
var _visual_steer: float = 0.0
var _rpm_needle_pivot: Node3D
var _rpm_needle_base_rot: Vector3 = Vector3.ZERO
var _speed_needle_pivot: Node3D
var _speed_needle_base_rot: Vector3 = Vector3.ZERO
var grip_left_marker: Marker3D
var grip_right_marker: Marker3D
var driver_seat_marker: Marker3D
var camera_rig: Node3D
var audio_controller: Node
var input_mgr: VehicleInputManager
var dashboard_viewport: SubViewport
var dashboard_cluster: Control
var driver_controller: Node3D
var _headlights: Array[SpotLight3D] = []
var _brake_light_meshes: Array[MeshInstance3D] = []

# Network interpolation state (used when not locally owned)
var is_remote: bool = false
var _net_snapshots: Array[Dictionary] = []
var _net_send_accum: float = 0.0
var _remote_rpm: float = 850.0
var _remote_speed_kmh: float = 0.0
var _remote_gear: String = "1"
var _remote_steer: float = 0.0
var _remote_wheel_rpm: float = 0.0

const AIR_DENSITY := 1.225


func _ready() -> void:
	_spawn_transform = global_transform
	collision_layer = 2 # vehicle_chassis
	collision_mask = 1 | 2 # world_static + other vehicles
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 4
	body_entered.connect(_on_body_entered)

	load_vehicle(vehicle_preset)


func load_vehicle(preset_key: String) -> void:
	vehicle_preset = preset_key
	config = VehicleConfig.load_preset(preset_key)
	drivetrain = VehicleDrivetrain.new(config)
	abs_enabled = config.abs_equipped

	# Configure RigidBody3D mass (curb + fuel) and tuned Center of Mass height
	mass = config.curb_weight_kg + drivetrain.get_fuel_mass_kg()
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var com_z := (0.5 - config.weight_distribution_front) * config.wheelbase_m
	center_of_mass = Vector3(0.0, config.com_height_m * com_height_scale, com_z)
	# Realistic inertia tensor: tighter polar yaw moment in PRO_FEEL/DRIFT_FUN gives crisp turn-in bite
	# while SUVs stay naturally heavier (1:1 SIM mode preserves original box-scaled inertia).
	var yaw_factor := 0.92
	if feel_mode != FeelMode.SIM:
		yaw_factor = 0.94 if (config.height_m > 1.55 or config.curb_weight_kg > 1750.0) else 0.84
	inertia = Vector3(
		mass * (config.height_m * config.height_m + config.length_m * config.length_m) / 12.0 * 0.95,
		mass * (config.width_m * config.width_m + config.length_m * config.length_m) / 12.0 * yaw_factor,
		mass * (config.width_m * config.width_m + config.height_m * config.height_m) / 12.0 * 1.00
	)
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.01
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.22

	# Clear previous dynamic children if reloading
	for child in get_children():
		child.queue_free()
	wheels.clear()
	_headlights.clear()
	_brake_light_meshes.clear()

	_build_chassis_collider()
	_build_wheels()
	_load_visual_model()
	_build_steering_and_dashboard()
	_build_lights()
	_build_camera_and_audio()
	_build_driver_rig()
	input_mgr = VehicleInputManager.new()
	input_mgr.name = "VehicleInputManager"
	input_mgr.auto_load_config = false
	input_mgr.enabled = not is_remote
	add_child(input_mgr)
	# Apply per-car rack defaults FIRST, then overlay user-saved preferences so user sensitivity/curve persist!
	var rack_ratio := clampf(15.0 / maxf(config.steering_ratio, 10.0), 0.85, 1.35)
	input_mgr.stick_deadzone = 0.08
	input_mgr.steer_sensitivity = config.steer_sensitivity
	input_mgr.steer_gamma = config.steer_gamma
	input_mgr.speed_steer_min_scale = 1.0
	input_mgr.speed_steer_max_kmh = 185.0
	input_mgr.keyboard_steer_rate = config.keyboard_steer_rate
	input_mgr.steer_smoothing = config.steer_smoothing * rack_ratio
	input_mgr.steer_return_smoothing = config.steer_return_smoothing * rack_ratio
	if not is_remote and FileAccess.file_exists(input_mgr.config_path):
		input_mgr.load_user_preferences(input_mgr.config_path)
	set_tire_compound(tire_compound)
	set_feel_mode(feel_mode)


func _build_chassis_collider() -> void:
	var col := CollisionShape3D.new()
	col.name = "ChassisCollider"
	var box := BoxShape3D.new()
	# Full chassis body box with bottom at y=0.26m so bumpers/rear can NEVER sink into the floor on wall impacts
	var box_h := config.height_m * 0.68
	box.size = Vector3(config.width_m * 0.92, box_h, config.length_m * 0.94)
	col.shape = box
	col.position = Vector3(0.0, 0.26 + box_h * 0.5, 0.0)
	add_child(col)


func _build_wheels() -> void:
	var half_wb := config.wheelbase_m * 0.5
	var half_tf := config.track_front_m * 0.5
	var half_tr := config.track_rear_m * 0.5
	var mount_y := config.suspension_rest_length_m + 0.06
	var has_glb := ResourceLoader.exists(config.model_path) or FileAccess.file_exists(ProjectSettings.globalize_path(config.model_path))

	var specs := [
		{"name": "WheelFL", "pos": Vector3(-half_tf, mount_y, -half_wb), "front": true, "left": true, "steer": true},
		{"name": "WheelFR", "pos": Vector3(half_tf, mount_y, -half_wb), "front": true, "left": false, "steer": true},
		{"name": "WheelRL", "pos": Vector3(-half_tr, mount_y, half_wb), "front": false, "left": true, "steer": false},
		{"name": "WheelRR", "pos": Vector3(half_tr, mount_y, half_wb), "front": false, "left": false, "steer": false},
	]

	for s in specs:
		var w := VehicleWheel.new()
		w.name = s["name"]
		w.is_front = s["front"]
		w.is_left = s["left"]
		w.is_steerable = s["steer"]
		w.position = s["pos"]
		add_child(w)
		# Never spawn placeholder black cylinder wheels when real GLB model is loaded
		w.setup(self, config, null, not has_glb)
		wheels.append(w)


func _load_visual_model() -> void:
	model_root = Node3D.new()
	model_root.name = "ModelRoot"
	add_child(model_root)

	var inst: Node3D = null
	if ResourceLoader.exists(config.model_path):
		var scene_res = load(config.model_path)
		if scene_res is PackedScene:
			inst = scene_res.instantiate() as Node3D
	if inst == null:
		var abs_glb: String = ProjectSettings.globalize_path(config.model_path)
		if FileAccess.file_exists(abs_glb):
			var gltf := GLTFDocument.new()
			var state := GLTFState.new()
			if gltf.append_from_file(abs_glb, state) == OK:
				inst = gltf.generate_scene(state) as Node3D
	if inst != null:
		model_root.add_child(inst)
		_normalize_model_bounds(inst)
		_bind_glb_steering_wheel(inst)
		_bind_glb_wheels(inst)
		_bind_glb_gauges(inst)
		return

	# Fallback stylized chassis block if GLB missing
	var fallback := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(config.width_m, config.height_m * 0.52, config.length_m)
	fallback.mesh = box
	fallback.position = Vector3(0.0, config.com_height_m + 0.16, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.85, 0.14, 0.16)
	mat.metallic = 0.5
	mat.roughness = 0.25
	fallback.material_override = mat
	model_root.add_child(fallback)


func _normalize_model_bounds(inst: Node3D) -> void:
	# Compute combined AABB of all MeshInstance3D children to auto-scale & ground the GLB
	var aabb := AABB()
	var has_mesh := false
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n.mesh:
			var local_aabb: AABB = n.mesh.get_aabb()
			var xform := _get_relative_transform(inst, n)
			var transformed := xform * local_aabb
			if not has_mesh:
				aabb = transformed
				has_mesh = true
			else:
				aabb = aabb.merge(transformed)
		for c in n.get_children():
			stack.append(c)

	if not has_mesh or aabb.size.length() < 0.01:
		return

	# Standard glTF vehicles face +Z; rotate 180 deg so front faces Godot's -Z forward axis
	var sz := aabb.size
	var cur_len := sz.z
	var yaw_deg := config.model_yaw_offset_deg
	if sz.x > sz.z * 1.15:
		yaw_deg = 90.0
		cur_len = sz.x
	inst.rotation_degrees.y = yaw_deg

	# Scale uniformly to match real-world length_m
	var scale_factor := config.length_m / maxf(cur_len, 0.01)
	inst.scale = Vector3.ONE * scale_factor

	# Align bottom of GLB tires flush with ground at static suspension ride height
	var front_corner_mass := config.curb_weight_kg * config.weight_distribution_front * 0.5
	var static_sag := clampf((front_corner_mass * 9.81) / maxf(config.spring_stiffness_front, 1000.0), 0.04, config.suspension_travel_m * 0.65)
	var static_ground_offset := (config.suspension_rest_length_m - static_sag) + config.front_radius_m * 0.85 - (config.suspension_rest_length_m + 0.06)
	var center := aabb.get_center() * scale_factor
	var min_y := aabb.position.y * scale_factor
	var rot_rad := deg_to_rad(yaw_deg)
	var rotated_center := Vector3(
		center.x * cos(rot_rad) + center.z * sin(rot_rad),
		center.y,
		-center.x * sin(rot_rad) + center.z * cos(rot_rad)
	)
	inst.position = Vector3(-rotated_center.x, -min_y - static_ground_offset, -rotated_center.z)

	# Optimize GPU shadow pass: disable shadow casting on small interior/badge/glass sub-meshes
	var opt_stack: Array[Node] = [inst]
	while not opt_stack.is_empty():
		var onode: Node = opt_stack.pop_back()
		if onode is MeshInstance3D:
			var mi := onode as MeshInstance3D
			if mi.mesh:
				var lname := mi.name.to_lower()
				var world_diag: float = mi.mesh.get_aabb().size.length() * scale_factor
				if world_diag < 0.45 or "int" in lname or "badge" in lname or "glass" in lname or "needle" in lname:
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for ch in onode.get_children():
			opt_stack.append(ch)


func _get_relative_transform(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur and cur != root:
		if cur is Node3D:
			xf = cur.transform * xf
		cur = cur.get_parent()
	return xf


func _bind_glb_steering_wheel(inst: Node3D) -> void:
	# Collect ALL steering wheel mesh nodes in the GLB (many cars split the wheel into 2-6 material meshes)
	var sw_meshes: Array[MeshInstance3D] = []
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var lname := n.name.to_lower()
		var is_tucson_sw := (
			"tucson" in config.id
			and (
				"sk_body_bones_101_mi_exhaust1" in lname
				or "sk_body_bones_101_mi_exhaust2" in lname
				or "sk_body_bones_101_mi_exhaust3" in lname
				or "sk_body_bones_101_mi_exhaust4" in lname
			)
		)
		if n is MeshInstance3D and n.mesh and ("steeringwheel" in lname or "steering_wheel" in lname or "steer_wheel" in lname or is_tucson_sw):
			sw_meshes.append(n)
		for c in n.get_children():
			stack.append(c)

	if sw_meshes.is_empty():
		return

	# Compute combined center in VehicleController local space so the wheel spins cleanly around its hub
	var combined := AABB()
	var first := true
	for m in sw_meshes:
		var rel := _get_relative_transform(self, m)
		var b := rel * m.mesh.get_aabb()
		if first:
			combined = b
			first = false
		else:
			combined = combined.merge(b)

	var hub_pos := combined.get_center()
	if "tucson" in config.id:
		for m in sw_meshes:
			if "sk_body_bones_101_mi_exhaust3" in m.name.to_lower():
				var pad_rel := _get_relative_transform(self, m)
				hub_pos = (pad_rel * m.mesh.get_aabb()).get_center()
				break

	var hub_pivot := Node3D.new()
	hub_pivot.name = "GLBSteeringWheelHub"
	hub_pivot.position = hub_pos
	# Tilt hub axis to match typical 22-degree steering column angle
	hub_pivot.rotation_degrees.x = -22.0
	add_child(hub_pivot)

	for m in sw_meshes:
		var saved_global := m.global_transform
		m.get_parent().remove_child(m)
		hub_pivot.add_child(m)
		m.global_transform = saved_global

	steering_wheel_node = hub_pivot
	_steering_wheel_base_rot = hub_pivot.rotation


func _bind_glb_wheels(inst: Node3D) -> void:
	# Group all GLB wheel/tire/rim/brake-disc meshes by nearest VehicleWheel corner [FL, FR, RL, RR]
	var buckets: Array = [[], [], [], []]
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n.mesh and n.skin == null:
			var lname := n.name.to_lower()
			var pname := n.get_parent().name.to_lower() if n.get_parent() else ""
			var combined_name := lname + " " + pname
			# Skip skinned/armature wheel rigs (e.g. Supra Skeleton3D) so reparenting never detaches wheels
			var under_skeleton := false
			var anc := n.get_parent()
			while anc and anc != inst:
				if anc is Skeleton3D:
					under_skeleton = true
					break
				anc = anc.get_parent()
			var is_wheel_part := (
				not under_skeleton
				and ("wheel" in combined_name or "tyre" in combined_name or "tire" in combined_name
				or "rim" in combined_name or "brakedisc" in combined_name or "rotor" in combined_name
				or "ani_disc" in combined_name)
				and not ("steering" in combined_name or "steer_wheel" in combined_name
				or "calliper" in combined_name or "caliper" in combined_name)
			)
			if is_wheel_part:
				var rel: Transform3D = _get_relative_transform(self, n)
				var local_box: AABB = rel * n.mesh.get_aabb()
				var c: Vector3 = local_box.get_center()
				var best_idx := -1
				var best_dist := 0.85
				for i in range(wheels.size()):
					var wp := wheels[i].position
					var d := Vector2(c.x - wp.x, c.z - wp.z).length()
					if d < best_dist:
						best_dist = d
						best_idx = i
				if best_idx != -1:
					buckets[best_idx].append(n)
		for ch in n.get_children():
			stack.append(ch)

	for i in range(4):
		var corner_meshes: Array = buckets[i]
		if corner_meshes.is_empty():
			continue
		var aabb := AABB()
		var first := true
		for item in corner_meshes:
			var m := item as MeshInstance3D
			var b: AABB = _get_relative_transform(self, m) * m.mesh.get_aabb()
			if first:
				aabb = b
				first = false
			else:
				aabb = aabb.merge(b)

		var steer_pivot := Node3D.new()
		steer_pivot.name = "GLBWheelSteer_%d" % i
		steer_pivot.position = aabb.get_center()
		add_child(steer_pivot)

		var spin_pivot := Node3D.new()
		spin_pivot.name = "GLBWheelSpin_%d" % i
		steer_pivot.add_child(spin_pivot)

		for item in corner_meshes:
			var m := item as MeshInstance3D
			var saved_global: Transform3D = m.global_transform
			m.get_parent().remove_child(m)
			spin_pivot.add_child(m)
			m.global_transform = saved_global

		wheels[i].attach_glb_wheel_pivots(steer_pivot, spin_pivot)


func _bind_glb_gauges(inst: Node3D) -> void:
	# Bind native 3D needle parent nodes directly (preserving their native GLB dial pivot origin!)
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Node3D:
			var lname := n.name.to_lower()
			if "needle" in lname and not (n is MeshInstance3D):
				if ("rpm" in lname or "tach" in lname) and _rpm_needle_pivot == null:
					_rpm_needle_pivot = n
					_rpm_needle_base_rot = n.rotation
				elif ("speed" in lname or "kmh" in lname or "mph" in lname) and _speed_needle_pivot == null:
					_speed_needle_pivot = n
					_speed_needle_base_rot = n.rotation
		for ch in n.get_children():
			stack.append(ch)


func _build_steering_and_dashboard() -> void:
	driver_seat_marker = Marker3D.new()
	driver_seat_marker.name = "DriverSeat"
	driver_seat_marker.position = config.driver_seat_offset
	add_child(driver_seat_marker)

	# Attach 9-and-3 IK grip markers directly onto the actual GLBSteeringWheelHub when available
	# (fixes SUV/sport rim misalignment like Hyundai Tucson); fall back to SteeringWheelPivot otherwise.
	var wheel_pivot := Node3D.new()
	wheel_pivot.name = "SteeringWheelPivot"
	wheel_pivot.position = config.steering_wheel_offset
	wheel_pivot.rotation_degrees.x = -22.0
	add_child(wheel_pivot)

	var grip_parent: Node3D = steering_wheel_node if (steering_wheel_node != null and is_instance_valid(steering_wheel_node)) else wheel_pivot
	grip_left_marker = Marker3D.new()
	grip_left_marker.name = "GripLeft_9oclock"
	grip_left_marker.position = Vector3(-0.155, 0.0, 0.02)
	grip_parent.add_child(grip_left_marker)

	grip_right_marker = Marker3D.new()
	grip_right_marker.name = "GripRight_3oclock"
	grip_right_marker.position = Vector3(0.155, 0.0, 0.02)
	grip_parent.add_child(grip_right_marker)


func _build_lights() -> void:
	# Headlight/taillight meshes removed so GLB bodies stay clean.
	pass


func _build_camera_and_audio() -> void:
	var cam_script := load("res://scripts/camera/vehicle_camera_rig.gd")
	if cam_script:
		camera_rig = cam_script.new()
		camera_rig.name = "VehicleCameraRig"
		add_child(camera_rig)
		camera_rig.setup(self, config)
		camera_rig.set("dynamic_camera_enabled", dynamic_camera_enabled)

	_skidmark_trail = SkidmarkTrailScript.new()
	_skidmark_trail.name = "SkidmarkTrail"
	add_child(_skidmark_trail)

	_backfire_fx = ExhaustBackfireScript.new()
	_backfire_fx.name = "ExhaustBackfireFX"
	add_child(_backfire_fx)
	_backfire_fx.call("setup", config)

	var audio_script := load("res://scripts/audio/vehicle_audio_controller.gd")
	if audio_script:
		audio_controller = audio_script.new()
		audio_controller.name = "VehicleAudioController"
		add_child(audio_controller)
		audio_controller.setup(self, config)


func _build_driver_rig() -> void:
	var driver_script := load("res://scripts/player/driver_ik_controller.gd")
	if driver_script:
		driver_controller = driver_script.new()
		driver_controller.name = "DriverIKController"
		add_child(driver_controller)
		driver_controller.setup(self, driver_seat_marker, grip_left_marker, grip_right_marker)


func set_controlled(active: bool) -> void:
	is_player_controlled = active
	if input_mgr != null:
		input_mgr.enabled = active and not is_remote
		if active and not is_remote and FileAccess.file_exists(input_mgr.config_path):
			input_mgr.load_user_preferences(input_mgr.config_path)
		if not active:
			input_mgr.set_mouse_steering(false)
	if camera_rig and camera_rig.has_method("set_active"):
		camera_rig.set_active(active)
	_sync_driver_visibility()


func is_mouse_steering_active() -> bool:
	return is_player_controlled and input_mgr != null and input_mgr.mouse_steering_enabled


func toggle_camera_mode() -> void:
	if camera_rig and camera_rig.has_method("cycle_mode"):
		camera_rig.cycle_mode()
	_sync_driver_visibility()


func _sync_driver_visibility() -> void:
	if driver_controller == null:
		return
	var show_driver := false
	if is_remote:
		show_driver = true
	elif is_player_controlled:
		show_driver = not (camera_rig != null and camera_rig.mode == VehicleCameraRig.CamMode.FIRST_PERSON)
	if driver_controller.has_method("set_driver_visible"):
		driver_controller.set_driver_visible(show_driver)
	else:
		driver_controller.visible = show_driver


func hot_reload_config() -> void:
	## Hot-reloads the current vehicle's JSON physics parameters in-place without restarting!
	config = VehicleConfig.load_preset(vehicle_preset)
	drivetrain.config = config
	mass = config.curb_weight_kg + drivetrain.get_fuel_mass_kg()
	var com_z := (0.5 - config.weight_distribution_front) * config.wheelbase_m
	center_of_mass = Vector3(0.0, config.com_height_m * com_height_scale, com_z)
	for w in wheels:
		w.spring_stiffness = (config.spring_stiffness_front if w.is_front else config.spring_stiffness_rear) * spring_stiffness_scale
		w.bump_damping = (config.bump_damping_front if w.is_front else config.bump_damping_rear) * damper_scale
		w.rebound_damping = (config.rebound_damping_front if w.is_front else config.rebound_damping_rear) * damper_scale
		var corner_m := config.curb_weight_kg * (config.weight_distribution_front if w.is_front else (1.0 - config.weight_distribution_front)) * 0.5
		w._nominal_corner_load = maxf(corner_m * 9.81, 1500.0)
		w._static_sag = clampf(w._nominal_corner_load / maxf(w.spring_stiffness, 1000.0), w.max_travel * 0.25, w.max_travel * 0.58)
		w._com_height = config.com_height_m
		w._roll_center_height = config.com_height_m * (config.roll_center_front_ratio if w.is_front else config.roll_center_rear_ratio)
		w._anti_dive = clampf(config.anti_dive_front, 0.0, 0.50)
		w._anti_squat = clampf(config.anti_squat_rear, 0.0, 0.50)
		w.apply_config_tire_bias(config)
	reapply_tire_compound_grip()
	if input_mgr != null:
		var rack_ratio := clampf(15.0 / maxf(config.steering_ratio, 10.0), 0.85, 1.35)
		input_mgr.steer_gamma = config.steer_gamma
		input_mgr.keyboard_steer_rate = config.keyboard_steer_rate
		input_mgr.steer_smoothing = config.steer_smoothing * rack_ratio
		input_mgr.steer_return_smoothing = config.steer_return_smoothing * rack_ratio
	if camera_rig != null and camera_rig.has_method("sync_config"):
		camera_rig.sync_config(config)
	if audio_controller != null and audio_controller.has_method("sync_config"):
		audio_controller.sync_config(config)
	state_changed.emit()


func _is_ui_modal_blocking() -> bool:
	var p := get_parent()
	return p != null and p.has_method("is_any_modal_open") and p.is_any_modal_open()


func reset_upright() -> void:
	var pos := global_position + Vector3(0.0, 1.2, 0.0)
	var yaw := global_rotation.y
	global_transform = Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)), pos)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if not is_player_controlled or _is_ui_modal_blocking():
		return
	# Assetto Corsa-style Ctrl+M toggle for Mouse Steering (checked BEFORE bare 'M' Auto/Man toggle)
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		var kc := ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
		if ke.ctrl_pressed and kc == KEY_M and input_mgr != null:
			var next_state := not input_mgr.mouse_steering_enabled
			input_mgr.set_mouse_steering(next_state)
			if next_state:
				Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
			get_viewport().set_input_as_handled()
			return
		elif ke.ctrl_pressed and kc == KEY_F:
			set_feel_mode((feel_mode + 1) % 3)
			state_changed.emit()
			print("[VehicleController] FeelMode -> %s" % get_feel_mode_name())
			get_viewport().set_input_as_handled()
			return
		elif kc == KEY_F5:
			hot_reload_config()
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("shift_up"):
		drivetrain.request_shift_up()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("shift_down"):
		drivetrain.request_shift_down()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_transmission"):
		drivetrain.auto_shift = not drivetrain.auto_shift
		state_changed.emit()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_abs"):
		abs_enabled = not abs_enabled
		state_changed.emit()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_tcs"):
		tcs_enabled = not tcs_enabled
		state_changed.emit()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_esc"):
		esc_enabled = not esc_enabled
		state_changed.emit()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("headlights_toggle"):
		headlights_on = not headlights_on
		for l in _headlights:
			l.visible = headlights_on
		state_changed.emit()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("camera_toggle"):
		toggle_camera_mode()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("reset_vehicle"):
		reset_upright()
		get_viewport().set_input_as_handled()


func _process(_dt: float) -> void:
	if is_player_controlled:
		telemetry_updated.emit(get_telemetry())


func _physics_process(dt: float) -> void:
	if is_remote:
		_process_remote_interpolation(dt)
		return

	_read_player_inputs(dt)

	var local_vel := global_transform.basis.inverse() * linear_velocity
	var forward_speed := -local_vel.z # Godot forward is -Z
	var speed_mps := linear_velocity.length()

	# True chassis-frame acceleration (global velocity derivative projected to body frame,
	# preserving real centripetal cornering G without rotating-frame yaw-snap artifacts)
	var world_accel := (linear_velocity - _prev_global_vel) / maxf(dt, 0.0001)
	var raw_accel := global_transform.basis.inverse() * world_accel
	local_accel = local_accel.lerp(raw_accel, clampf(dt * 14.0, 0.0, 1.0))
	_prev_global_vel = linear_velocity
	_impact_g = maxf(0.0, _impact_g - dt * 12.0)

	# Anti-sink floor guard: if a hard wall impact ever clips a corner below ground, recover cleanly
	if global_position.y < 0.04:
		global_position.y = 0.22
		linear_velocity.y = maxf(linear_velocity.y, 0.0)
		angular_velocity *= 0.5

	# Dynamic vehicle mass tracking fuel burn
	mass = config.curb_weight_kg + drivetrain.get_fuel_mass_kg()

	# 1. Anti-roll bar torsional spring + rate damping (handles inside-wheel lift cleanly)
	var arb_f := ((wheels[0].compression - wheels[1].compression) + (wheels[0].compression_vel - wheels[1].compression_vel) * config.arb_damping_ratio * 0.18) * config.anti_roll_front * anti_roll_scale
	var arb_r := ((wheels[2].compression - wheels[3].compression) + (wheels[2].compression_vel - wheels[3].compression_vel) * config.arb_damping_ratio * 0.18) * config.anti_roll_rear * anti_roll_scale
	if wheels[0].is_grounded != wheels[1].is_grounded:
		arb_f *= 0.55
	if wheels[2].is_grounded != wheels[3].is_grounded:
		arb_r *= 0.55
	last_arb_force_front = arb_f
	last_arb_force_rear = arb_r

	wheels[0].update_suspension(dt, arb_f)
	wheels[1].update_suspension(dt, -arb_f)
	wheels[2].update_suspension(dt, arb_r)
	wheels[3].update_suspension(dt, -arb_r)

	# Parked empty cars stay dead-still with parking brake (never shift into Reverse!)
	if not is_player_controlled:
		var hold_brake := config.max_brake_torque_nm * 0.85
		for i in range(4):
			wheels[i].update_tire_and_drive(dt, 0.0, hold_brake * 0.5, hold_brake * 0.5, 0.0)
		if speed_mps < 0.35:
			linear_velocity = linear_velocity.lerp(Vector3(0.0, linear_velocity.y, 0.0), clampf(dt * 18.0, 0.0, 1.0))
			angular_velocity = angular_velocity.lerp(Vector3.ZERO, clampf(dt * 18.0, 0.0, 1.0))
		return

	# 2. Closed-loop Smooth TCS (Traction Control System)
	# Handles longitudinal wheelspin + corner-exit power oversteer; yields during clutch-kick & handbrake.
	_tcs_hold = maxf(0.0, _tcs_hold - dt)
	var target_tcs_cut := 0.0
	if tcs_enabled and input_throttle > 0.20 and speed_mps > 0.25 and input_handbrake < 0.2 and drivetrain.clutch_kick_boost < 0.05 and input_clutch < 0.1:
		var max_driven_slip := 0.0
		var rear_lat_excess := 0.0
		var tcs_v_ref := maxf(absf(forward_speed), 5.5)
		if config.front_torque_split > 0.05:
			var sr0 := maxf((wheels[0].angular_velocity * wheels[0].radius - forward_speed) / tcs_v_ref, 0.0)
			var sr1 := maxf((wheels[1].angular_velocity * wheels[1].radius - forward_speed) / tcs_v_ref, 0.0)
			max_driven_slip = maxf(max_driven_slip, maxf(sr0, sr1))
		if config.rear_torque_split > 0.05:
			var sr2 := maxf((wheels[2].angular_velocity * wheels[2].radius - forward_speed) / tcs_v_ref, 0.0)
			var sr3 := maxf((wheels[3].angular_velocity * wheels[3].radius - forward_speed) / tcs_v_ref, 0.0)
			max_driven_slip = maxf(max_driven_slip, maxf(sr2, sr3))
			var max_rear_sa_deg := maxf(absf(rad_to_deg(wheels[2].last_tire_output.slip_angle)), absf(rad_to_deg(wheels[3].last_tire_output.slip_angle)))
			# Corner-exit power-oversteer contribution when rear tires slide sideways under throttle
			if max_rear_sa_deg > 6.5 and input_throttle > 0.35:
				rear_lat_excess = clampf((max_rear_sa_deg - 6.5) * 0.018, 0.0, 0.28)
		var eff_tcs_slip := max_driven_slip + rear_lat_excess
		var surf_id := wheels[2].current_surface.surface_id
		var tcs_thresh := config.tcs_slip_threshold * (1.35 if surf_id in ["dirt", "gravel", "ice"] else 1.0)
		if eff_tcs_slip > tcs_thresh:
			_tcs_hold = 0.06
			target_tcs_cut = clampf((eff_tcs_slip - tcs_thresh) * 2.80, 0.0, 0.62)
	# Smooth proportional motorsport TCS: holds slip right at Pacejka peak without low-speed sawtooth chop
	var tcs_rate := 16.0 if target_tcs_cut > _tcs_cut_state else 15.0
	_tcs_cut_state = move_toward(_tcs_cut_state, target_tcs_cut, dt * tcs_rate)
	var tcs_cut := _tcs_cut_state
	tcs_active = (_tcs_hold > 0.0) or (_tcs_cut_state > 0.04)

	# 3. Progressive Rally Handbrake engagement + smooth grip recovery & AWD rear decoupling
	if input_handbrake > 0.05:
		_handbrake_state = move_toward(_handbrake_state, clampf(input_handbrake, 0.0, 1.0), dt * handbrake_engage_rate)
	else:
		var rec_rate := 1.0 / maxf(handbrake_recovery_time_s, 0.08)
		_handbrake_state = move_toward(_handbrake_state, 0.0, dt * rec_rate)

	# Drivetrain tick setup (shift state machine, auto-shift, turbo spool, thermals, fuel)
	var wheel_omegas := PackedFloat32Array([
		wheels[0].angular_velocity,
		wheels[1].angular_velocity,
		wheels[2].angular_velocity,
		wheels[3].angular_velocity,
	])
	_shift_rumble_timer = maxf(0.0, _shift_rumble_timer - dt)
	_shift_quality_timer = maxf(0.0, _shift_quality_timer - dt)
	drivetrain.begin_physics_tick(dt, input_throttle, input_brake, forward_speed, wheel_omegas, tcs_cut, input_clutch, speed_mps, absf(local_accel.x / 9.81))
	if drivetrain.shift_clunk_event:
		shift_clunk_triggered.emit(7.5 if feel_mode == FeelMode.SIM else 9.0)
		_shift_rumble_timer = 0.055 if feel_mode == FeelMode.SIM else 0.065
		_shift_rumble_amp = 0.16 if feel_mode == FeelMode.SIM else 0.28
		if speed_mps > 2.0:
			var kick_clunk := 0.14 if feel_mode == FeelMode.SIM else 0.28
			apply_torque_impulse(global_transform.basis.x * (-mass * kick_clunk))
		if camera_rig != null and camera_rig.has_method("trigger_shift_kick"):
			camera_rig.call("trigger_shift_kick", 1.0)
		if _backfire_fx != null and config != null and drivetrain.rpm > config.redline_rpm * 0.72:
			_backfire_fx.call("trigger", 0.95)
	if drivetrain.shift_finish_event:
		_shift_quality_timer = 1.25
		var sev := drivetrain.last_shift_severity
		_shift_rumble_timer = lerpf(0.06, 0.18, sev)
		_shift_rumble_amp = sev
		if speed_mps > 2.0:
			var kick_fin := lerpf(0.10, 0.58, sev) if feel_mode == FeelMode.SIM else lerpf(0.22, 0.72, sev)
			apply_torque_impulse(global_transform.basis.x * (-mass * kick_fin))
		if camera_rig != null and camera_rig.has_method("trigger_shift_kick"):
			camera_rig.call("trigger_shift_kick", 0.65 + sev * 0.55)

	# 4. Braking + ABS + Rear-Only Rally Handbrake
	var eff_brake := drivetrain.effective_brake_out
	brake_lights_on = eff_brake > 0.08 or handbrake_active
	_update_brake_lights()

	var front_brake_t := eff_brake * config.max_brake_torque_nm * config.front_brake_bias
	var rear_brake_t := eff_brake * config.max_brake_torque_nm * (1.0 - config.front_brake_bias)
	# Progressive & latching handbrake caliper torque; _handbrake_state smooths rear lateral grip recovery
	var hb_torque := (input_handbrake * config.max_brake_torque_nm * handbrake_rear_brake_torque_mult) if input_handbrake > 0.05 else 0.0
	var rear_lat_grip_mult := lerpf(1.0, handbrake_rear_lat_grip_mult, _handbrake_state)

	# Closed-loop per-wheel ABS (release / hold / reapply) with cornering slip-angle awareness
	_abs_hold = maxf(0.0, _abs_hold - dt)
	var brake_per_wheel := PackedFloat32Array([front_brake_t * 0.5, front_brake_t * 0.5, rear_brake_t * 0.5, rear_brake_t * 0.5])
	var abs_micro := sin(Time.get_ticks_msec() * 0.001 * TAU * 15.0) * 0.04
	if abs_enabled and eff_brake > 0.12 and speed_mps > 2.5:
		for i in range(4):
			var w = wheels[i]
			var sr: float = w.last_tire_output.slip_ratio
			var sa_deg: float = absf(rad_to_deg(w.last_tire_output.slip_angle))
			# In a corner, tighten ABS threshold slightly to preserve steering authority during trail-braking
			var corner_w: float = clampf((sa_deg - 4.0) / 8.0, 0.0, 1.0)
			var eff_thresh: float = config.abs_slip_threshold * lerpf(1.0, 0.72, corner_w)
			var p: float = _abs_pressure[i]

			if not w.is_grounded:
				p = move_toward(p, 0.20, dt * 12.0)
			elif sr < eff_thresh:
				# Deep lockup drops pressure down to 0.08 so the wheel actually unlocks!
				var floor_p: float = 0.08 if sr < (eff_thresh - 0.14) else 0.18
				var release_rate: float = clampf((eff_thresh - sr) * 14.0, 3.0, 18.0)
				p = maxf(p - release_rate * dt, floor_p)
				_abs_hold = 0.09
			elif sr < (eff_thresh + 0.04):
				# Inside optimal peak braking band -> hold pressure steadily
				pass
			else:
				# Wheel recovered -> smoothly reapply brake pressure
				p = minf(p + 5.5 * dt, 1.0)

			_abs_pressure[i] = p
			if p < 0.96:
				_abs_hold = maxf(_abs_hold, 0.05)
				brake_per_wheel[i] *= clampf(p + abs_micro, 0.06, 1.0)
	else:
		for i in range(4):
			_abs_pressure[i] = move_toward(_abs_pressure[i], 1.0, dt * 12.0)
	abs_active = _abs_hold > 0.0

	# 5. Slip-angle-aware speed-sensitive Ackermann steering (data-driven from VehicleConfig;
	# keeps high-speed front tires right at peak grip instead of scrubbing at 38 deg,
	# while unlocking full max_steer_deg immediately during low-speed turns or countersteering!)
	var speed_kmh_steer := speed_mps * 3.6
	if input_mgr != null:
		input_mgr.speed_steer_min_scale = 1.0
	var is_drift_tire := (tire_compound == 3)
	var drift_lock_bonus_deg := 14.0 if is_drift_tire else 0.0
	var full_lock_rad := deg_to_rad(config.max_steer_deg + drift_lock_bonus_deg)
	var max_steer_rad := full_lock_rad
	# Continuous body slip angle through 0..180 deg (never snaps to 0.0 when forward_speed dips below 1 m/s!)
	var body_slip_rad := atan2(local_vel.x, maxf(forward_speed, -2.0)) if speed_mps > 3.0 else 0.0
	if speed_steer_enabled:
		if feel_mode == FeelMode.SIM:
			var spd_span := maxf(config.steer_speed_ref_kmh - config.steer_speed_start_kmh, 30.0)
			var spd_t := clampf((speed_kmh_steer - config.steer_speed_start_kmh) / spd_span, 0.0, 1.0)
			var curve_t := 1.0 - pow(1.0 - spd_t, 1.85)
			var eff_deg := lerpf(config.max_steer_deg + drift_lock_bonus_deg * 0.45, config.steer_high_speed_deg + drift_lock_bonus_deg * 0.20, curve_t)
			max_steer_rad = deg_to_rad(eff_deg)
		else:
			# Forza/GT7 Optimal Front Slip-Angle Envelope:
			# Full stick input targets peak front grip at EVERY speed without choking mid-speed corners
			# or scrubbing into dead understeer at highway speeds!
			var alpha_opt_deg := lerpf(13.5, 6.8, clampf((speed_kmh_steer - 30.0) / 180.0, 0.0, 1.0))
			if feel_mode == FeelMode.DRIFT_FUN:
				alpha_opt_deg += 4.5
			var kinematic_deg := rad_to_deg(atan2(config.wheelbase_m * 0.11, maxf(speed_mps, 4.0)))
			var opt_deg := clampf(alpha_opt_deg + kinematic_deg + absf(rad_to_deg(body_slip_rad)) * 0.95, 7.5, config.max_steer_deg + drift_lock_bonus_deg)
			max_steer_rad = deg_to_rad(opt_deg)
		# Countersteer unlock: when steering opposite to body slip, expand limit smoothly up to full lock
		if (input_steer * body_slip_rad) < -0.01:
			var cs_gain := maxf(config.steer_countersteer_unlock, 1.15) if (is_drift_tire or feel_mode == FeelMode.DRIFT_FUN) else config.steer_countersteer_unlock
			var cs_unlock := absf(body_slip_rad) * cs_gain
			max_steer_rad = minf(max_steer_rad + cs_unlock, full_lock_rad)
	last_eff_max_steer_deg = rad_to_deg(max_steer_rad)
	var steer_rad := input_steer * max_steer_rad

	# Damped mechanical caster + real Pacejka Mz (pneumatic trail self-aligning torque) hint
	var target_caster := 0.0
	var max_caster_deg := 26.0 if (is_drift_tire or feel_mode == FeelMode.DRIFT_FUN) else (16.5 if feel_mode == FeelMode.PRO_FEEL else 13.0)
	var max_caster := minf(maxf(max_steer_rad, deg_to_rad(10.0)), deg_to_rad(max_caster_deg))
	var hb_clear_w := clampf(1.0 - _handbrake_state * 1.15, 0.0, 1.0)
	if gamepad_countersteer_assist and hb_clear_w > 0.05 and speed_mps > 4.5 and forward_speed > -1.0:
		var slip_deg := absf(rad_to_deg(body_slip_rad))
		var hands_off_limit := 0.58 if (is_drift_tire or feel_mode == FeelMode.DRIFT_FUN) else (0.48 if feel_mode == FeelMode.PRO_FEEL else 0.40)
		var slip_thresh := 5.5 if feel_mode != FeelMode.SIM else 7.5
		if slip_deg > slip_thresh and absf(input_steer) < hands_off_limit:
			var hands_off_w := pow(1.0 - clampf(absf(input_steer) / hands_off_limit, 0.0, 1.0), 1.3 if feel_mode != FeelMode.SIM else 1.6)
			var slip_w := clampf((slip_deg - slip_thresh) / 13.0, 0.0, 1.0)
			var align_k := 0.78 if (is_drift_tire or feel_mode == FeelMode.DRIFT_FUN) else (0.68 if feel_mode == FeelMode.PRO_FEEL else 0.62)
			var yaw_damp_k := 0.16 if (is_drift_tire or feel_mode == FeelMode.DRIFT_FUN) else 0.13
			var mz_hint := 0.0
			if feel_mode != FeelMode.SIM and wheels.size() >= 2:
				var mz_sum := wheels[0].last_tire_output.aligning_torque + wheels[1].last_tire_output.aligning_torque
				mz_hint = clampf(mz_sum / maxf(mass * 0.45, 500.0), -0.09, 0.09)
			var desired_align := -body_slip_rad * align_k - angular_velocity.y * yaw_damp_k + mz_hint
			target_caster = clampf(desired_align, -max_caster, max_caster) * hands_off_w * slip_w * hb_clear_w
	var rack_rate := (3.6 if (is_drift_tire or feel_mode == FeelMode.DRIFT_FUN) else 2.6) if absf(target_caster) > absf(_caster_steer_rad) else 3.0
	_caster_steer_rad = move_toward(_caster_steer_rad, target_caster, dt * rack_rate)
	steer_rad = clampf(steer_rad + _caster_steer_rad, -full_lock_rad, full_lock_rad)

	# Subtle yaw-rate reversal damping in PRO_FEEL/DRIFT_FUN to suppress artificial pendulum tank-slappers
	if feel_mode != FeelMode.SIM and speed_mps > 10.0 and absf(body_slip_rad) > 0.14:
		var counter_dir := (input_steer * angular_velocity.y) < -0.04
		if counter_dir and absf(angular_velocity.y) > 0.45:
			var damp_t := clampf((absf(angular_velocity.y) - 0.45) * 0.55, 0.0, 0.65)
			apply_torque(Vector3.UP * (-angular_velocity.y * mass * damp_t * 1.15))

	# True trigonometric Ackermann geometry from wheelbase L and front track W
	var steer_fl := steer_rad
	var steer_fr := steer_rad
	if absf(steer_rad) > 0.005:
		var L := config.wheelbase_m
		var half_W := config.track_front_m * 0.5
		var turn_r := L / maxf(tan(absf(steer_rad)), 0.001)
		var inner_ang := atan2(L, maxf(turn_r - half_W, 0.35))
		var outer_ang := atan2(L, turn_r + half_W)
		if steer_rad > 0.0: # Turning left (+steer_rad): FL is inner, FR is outer
			steer_fl = inner_ang
			steer_fr = outer_ang
		else: # Turning right (-steer_rad): FR is inner, FL is outer
			steer_fl = -outer_ang
			steer_fr = -inner_ang

	# ESC (Electronic Stability Control): catches unintended spinouts without killing deliberate throttle drifts
	_esc_hold = maxf(0.0, _esc_hold - dt)
	if esc_enabled and speed_mps > 11.0 and absf(input_handbrake) < 0.2 and input_throttle < 0.75:
		var desired_yaw := (forward_speed * tan(steer_rad)) / maxf(config.wheelbase_m, 1.5)
		var yaw_error := angular_velocity.y - desired_yaw
		if absf(yaw_error) > 0.72:
			_esc_hold = 0.16
			var esc_brake := clampf((absf(yaw_error) - 0.65) * 1400.0, 0.0, config.max_brake_torque_nm * 0.35)
			if yaw_error > 0.0:
				# Spinning left -> brake front-right (outer) wheel to pull nose straight
				brake_per_wheel[1] += esc_brake
			else:
				# Spinning right -> brake front-left (outer) wheel
				brake_per_wheel[0] += esc_brake
	esc_active = _esc_hold > 0.0

	# 5b. 4x Sub-Stepped (480 Hz) Coupled Powertrain -> Clutch -> 3-Diff -> Pacejka Tire -> Wheel ODE
	var active_drive_pedal := drivetrain.throttle_load
	wheels[0].prepare_tire_tick(dt, steer_fl, brake_per_wheel[0], 0.0)
	wheels[1].prepare_tire_tick(dt, steer_fr, brake_per_wheel[1], 0.0)
	wheels[2].prepare_tire_tick(dt, 0.0, brake_per_wheel[2], hb_torque)
	wheels[3].prepare_tire_tick(dt, 0.0, brake_per_wheel[3], hb_torque)

	var sub_dt := dt / float(PHYSICS_SUBSTEPS)
	var w_inertias := PackedFloat32Array([
		wheels[0]._wheel_inertia,
		wheels[1]._wheel_inertia,
		wheels[2]._wheel_inertia,
		wheels[3]._wheel_inertia,
	])
	for _sub in range(PHYSICS_SUBSTEPS):
		var sub_omegas := PackedFloat32Array([
			wheels[0].angular_velocity,
			wheels[1].angular_velocity,
			wheels[2].angular_velocity,
			wheels[3].angular_velocity,
		])
		var sub_road_t := PackedFloat32Array([
			wheels[0].last_tire_output.force_long * wheels[0].radius,
			wheels[1].last_tire_output.force_long * wheels[1].radius,
			wheels[2].last_tire_output.force_long * wheels[2].radius,
			wheels[3].last_tire_output.force_long * wheels[3].radius,
		])
		var sub_drive := drivetrain.step_substep(sub_dt, sub_omegas, w_inertias, sub_road_t, _handbrake_state)
		wheels[0].step_tire_substep(sub_dt, sub_drive[0], brake_per_wheel[0], 0.0, 1.0)
		wheels[1].step_tire_substep(sub_dt, sub_drive[1], brake_per_wheel[1], 0.0, 1.0)
		wheels[2].step_tire_substep(sub_dt, sub_drive[2], brake_per_wheel[2], hb_torque, rear_lat_grip_mult)
		wheels[3].step_tire_substep(sub_dt, sub_drive[3], brake_per_wheel[3], hb_torque, rear_lat_grip_mult)

	for wi in range(4):
		wheels[wi].finish_tire_tick(dt)

	if _skidmark_trail != null and is_player_controlled:
		_skidmark_trail.call("update_wheels", wheels, speed_mps)

	# Airborne cat-physics stabilization (PRO_FEEL/DRIFT_FUN): keeps mid-air jumps level
	var any_wheel_grounded := wheels[0].is_grounded or wheels[1].is_grounded or wheels[2].is_grounded or wheels[3].is_grounded
	if not any_wheel_grounded:
		_airborne_timer += dt
		if feel_mode != FeelMode.SIM and _airborne_timer > 0.15:
			var b := global_transform.basis
			var up_err := b.y.cross(Vector3.UP)
			apply_torque(up_err * mass * 4.2 - angular_velocity * Vector3(1.0, 0.2, 1.0) * mass * 0.65)
	else:
		_airborne_timer = 0.0

	var lim_on := (drivetrain.rev_limiter_cut > 0.0)
	if lim_on and not _prev_limiter_active and _backfire_fx != null and input_throttle > 0.45:
		_backfire_fx.call("trigger", 1.15)
	_prev_limiter_active = lim_on

	# Full-stop static handbrake hold: brings car to a complete 0.0 km/h stop when holding handbrake
	if handbrake_active and active_drive_pedal < 0.08:
		if speed_mps < 2.2:
			var stop_rate := lerpf(6.5, 22.0, clampf(1.0 - speed_mps / 2.2, 0.0, 1.0))
			linear_velocity = linear_velocity.lerp(Vector3(0.0, linear_velocity.y, 0.0), clampf(dt * stop_rate, 0.0, 1.0))
			angular_velocity = angular_velocity.lerp(Vector3.ZERO, clampf(dt * stop_rate, 0.0, 1.0))
			if speed_mps < 0.08:
				linear_velocity.x = 0.0
				linear_velocity.z = 0.0
	# Static hold when stopped with brake held or no pedal input (eliminates 0-1.5 km/h brake chatter & creep)
	elif (eff_brake > 0.15 or active_drive_pedal < 0.02) and drivetrain.rpm < config.idle_rpm + 350.0 and speed_mps < 0.55:
		var hold_rate := 24.0 if eff_brake > 0.15 else 14.0
		linear_velocity = linear_velocity.lerp(Vector3(0.0, linear_velocity.y, 0.0), clampf(dt * hold_rate, 0.0, 1.0))
		if speed_mps < 0.12 and eff_brake > 0.15:
			linear_velocity.x = 0.0
			linear_velocity.z = 0.0

	# 6. Pitch-sensitive Aerodynamics (Drag + Front/Rear Downforce)
	last_aero_front_n = 0.0
	last_aero_rear_n = 0.0
	if speed_mps > 0.5:
		var q := 0.5 * AIR_DENSITY * speed_mps * speed_mps * config.frontal_area_m2
		var drag_force := -linear_velocity.normalized() * (q * config.drag_coefficient)
		apply_central_force(drag_force)

		var pitch_rad := asin(clampf((-global_transform.basis.z).y, -0.45, 0.45))
		var front_pitch_mult := clampf(1.0 - pitch_rad * 3.2, 0.65, 1.45)
		var rear_pitch_mult := clampf(1.0 + pitch_rad * 1.4, 0.75, 1.25)
		var df_front_n := q * config.downforce_front_coeff * front_pitch_mult
		var df_rear_n := q * config.downforce_rear_coeff * rear_pitch_mult
		if feel_mode != FeelMode.SIM:
			var glue_n := q * 0.22
			df_front_n += glue_n * 0.45
			df_rear_n += glue_n * 0.55
		last_aero_front_n = df_front_n
		last_aero_rear_n = df_rear_n
		apply_force(-global_transform.basis.y * df_front_n, global_transform.basis * Vector3(0.0, 0.0, -config.wheelbase_m * 0.45))
		apply_force(-global_transform.basis.y * df_rear_n, global_transform.basis * Vector3(0.0, 0.0, config.wheelbase_m * 0.45))

	# 7. Smooth visual steering wheel so thumbstick flicks never teleport the cockpit wheel
	var speed_kmh := speed_mps * 3.6
	var raw_vis := input_mgr.raw_steering if input_mgr != null else input_steer
	var vis_rate := 5.2 if absf(raw_vis) >= absf(_visual_steer) else 7.0
	_visual_steer = move_toward(_visual_steer, raw_vis, dt * vis_rate)
	_update_steering_wheel_visual(_visual_steer)
	_update_glb_gauge_needles(drivetrain.rpm, speed_kmh)

	# 8. Gamepad dual-motor haptics (Phase 2)
	if is_player_controlled:
		_update_haptics(speed_kmh)

	# 9. Only emit UI telemetry at render rate for the actively controlled vehicle (saves 360 allocs/sec!)
	# (handled in _process below)

	# 10. Broadcast network state at 25 Hz when in multiplayer
	if NetworkManager and NetworkManager.is_online():
		_net_send_accum += dt
		if _net_send_accum >= 0.04:
			_net_send_accum = 0.0
			NetworkManager.broadcast_vehicle_state(vehicle_id, get_network_state())


func _read_player_inputs(dt: float) -> void:
	if not is_player_controlled:
		input_throttle = 0.0
		input_brake = 0.65 # Parked brake
		input_steer = move_toward(input_steer, 0.0, dt * 4.0)
		input_handbrake = 1.0
		input_clutch = 0.0
		handbrake_active = true
		return

	if _is_ui_modal_blocking():
		input_throttle = move_toward(input_throttle, 0.0, dt * 12.0)
		input_brake = move_toward(input_brake, 0.0, dt * 12.0)
		input_steer = move_toward(input_steer, 0.0, dt * 8.0)
		input_clutch = move_toward(input_clutch, 0.0, dt * 12.0)
		if input_mgr != null:
			input_mgr.center_mouse_steering()
		return

	var speed_kmh := linear_velocity.length() * 3.6
	if input_mgr != null:
		input_mgr.update_input(dt, speed_kmh)
		input_steer = input_mgr.steering
		# Crisp throttle tip-in in PRO_FEEL/DRIFT_FUN (instant torque response with zero mush)
		var thr_rate := 12.0 if feel_mode == FeelMode.SIM else (26.0 if input_mgr.throttle > input_throttle else 18.0)
		var brk_rate := 14.0 if feel_mode == FeelMode.SIM else 20.0
		input_throttle = move_toward(input_throttle, input_mgr.throttle, dt * thr_rate)
		input_brake = move_toward(input_brake, input_mgr.brake, dt * brk_rate)
		var clt_rate := 26.0 if input_mgr.clutch > input_clutch else 18.0
		input_clutch = move_toward(input_clutch, input_mgr.clutch, dt * clt_rate)
		_update_handbrake_gesture(input_mgr.handbrake, dt, speed_kmh)
		return

	# Fallback if input_mgr is absent: smooth keyboard ramp vs analog gamepad
	var raw_throttle := Input.get_action_strength("throttle")
	var raw_brake := Input.get_action_strength("brake")
	var raw_steer := Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
	var raw_clutch := Input.get_action_strength("clutch") if InputMap.has_action("clutch") else 0.0
	input_clutch = move_toward(input_clutch, raw_clutch, dt * (26.0 if raw_clutch > input_clutch else 18.0))
	_update_handbrake_gesture(Input.is_action_pressed("handbrake"), dt, speed_kmh)
	var steer_rate := lerpf(5.5, 2.6, clampf(speed_kmh / 180.0, 0.0, 1.0))
	var return_rate := lerpf(7.5, 4.5, clampf(speed_kmh / 180.0, 0.0, 1.0))
	if absf(raw_steer) > 0.01:
		input_steer = move_toward(input_steer, raw_steer, dt * steer_rate)
	else:
		input_steer = move_toward(input_steer, 0.0, dt * return_rate)

	input_throttle = move_toward(input_throttle, raw_throttle, dt * 8.0)
	input_brake = move_toward(input_brake, raw_brake, dt * 10.0)


func _update_handbrake_gesture(raw_pressed: bool, dt: float, speed_kmh: float = 0.0) -> void:
	## Fixed Multi-Gesture Rally + Parking Handbrake:
	## - Hold: smooth progressive pull 0 -> 1 (~0.42s) so wheel lock builds gradually
	## - 2x tap: instant 1.0 full yank & auto-release (~0.24s drift flick; never chains into latch!)
	## - Hold at 1.0 for >= 1.0s while nearly stopped (< 12 km/h): latches parking brake ON
	## - 1x tap while latched: releases latch cleanly back to 0.0
	var just_pressed := raw_pressed and not _hb_prev_raw
	_hb_prev_raw = raw_pressed

	if _hb_tap_window > 0.0:
		_hb_tap_window = maxf(0.0, _hb_tap_window - dt)
		if _hb_tap_window <= 0.0:
			_hb_tap_count = 0

	if _hb_latched:
		if just_pressed:
			_hb_latched = false
			_hb_tap_count = 0
			_hb_tap_window = 0.0
			_hb_flick_timer = 0.0
			_hb_hold_full_time = 0.0
			_hb_ignore_until_release = true
			input_handbrake = move_toward(input_handbrake, 0.0, dt * 8.5)
		else:
			input_handbrake = 1.0
		handbrake_active = input_handbrake > 0.15 or _hb_latched
		return

	if _hb_ignore_until_release:
		input_handbrake = move_toward(input_handbrake, 0.0, dt * 8.5)
		if not raw_pressed:
			_hb_ignore_until_release = false
		handbrake_active = input_handbrake > 0.15
		return

	if just_pressed:
		_hb_tap_count += 1
		_hb_tap_window = 0.36
		if _hb_tap_count >= 2:
			_hb_flick_timer = 0.24
			_hb_tap_count = 0
			_hb_tap_window = 0.0
			_hb_hold_full_time = 0.0
			input_handbrake = 1.0

	if _hb_flick_timer > 0.0:
		_hb_flick_timer = maxf(0.0, _hb_flick_timer - dt)
		input_handbrake = 1.0
		if _hb_flick_timer <= 0.0 and raw_pressed:
			# Prevent a slightly long 2nd tap from staying stuck or chaining into parking latch
			_hb_ignore_until_release = true
	elif raw_pressed:
		input_handbrake = move_toward(input_handbrake, 1.0, dt * 2.4)
		# Only latch parking brake when car is nearly stopped (< 12 km/h); never trap during fast drifts!
		if input_handbrake >= 0.99 and speed_kmh < 12.0:
			_hb_hold_full_time += dt
			if _hb_hold_full_time >= 1.0:
				_hb_latched = true
				_hb_tap_count = 0
				_hb_tap_window = 0.0
		else:
			_hb_hold_full_time = 0.0
	else:
		_hb_hold_full_time = 0.0
		input_handbrake = move_toward(input_handbrake, 0.0, dt * 7.5)

	handbrake_active = input_handbrake > 0.15 or _hb_latched


func _update_steering_wheel_visual(steer_norm: float) -> void:
	# Realistic lock-to-lock angle from each car's actual steering geometry (max_steer_deg * steering_ratio)
	# Clamped to [180°, 540°] per side (1.0 to 3.0 turns lock-to-lock)
	var max_wheel_rad := PI
	if config != null:
		var max_wheel_deg := clampf(config.max_steer_deg * config.steering_ratio, 180.0, 540.0)
		max_wheel_rad = deg_to_rad(max_wheel_deg)
	var wheel_rot_z := steer_norm * max_wheel_rad
	var pivot := get_node_or_null("SteeringWheelPivot") as Node3D
	if pivot:
		pivot.rotation.z = wheel_rot_z
	if steering_wheel_node and steering_wheel_node != pivot:
		steering_wheel_node.rotation = Vector3(_steering_wheel_base_rot.x, _steering_wheel_base_rot.y, wheel_rot_z)


func _update_glb_gauge_needles(rpm_val: float, speed_kmh: float) -> void:
	# GLB needle 0 deg = 12 o'clock (4500 RPM / 90 km/h); -130 deg = 7:30 (0 mark); +130 deg = 4:30 (max).
	if _rpm_needle_pivot and is_instance_valid(_rpm_needle_pivot):
		var is_22b := "impreza" in config.id
		var is_tucson := "tucson" in config.id
		var max_dial_rpm := 9000.0 if is_22b else (7000.0 if is_tucson else maxf(config.redline_rpm, 8000.0))
		var rpm_zero := deg_to_rad(-130.0)
		var rpm_sweep := deg_to_rad(260.0) if is_22b else deg_to_rad(250.0)
		var rpm_frac := clampf(rpm_val / max_dial_rpm, 0.0, 1.0)
		_rpm_needle_pivot.rotation = _rpm_needle_base_rot + Vector3(0.0, 0.0, rpm_zero + rpm_frac * rpm_sweep)
	if _speed_needle_pivot and is_instance_valid(_speed_needle_pivot):
		var max_dial_kmh := 180.0 if "impreza" in config.id else 240.0
		var spd_frac := clampf(speed_kmh / max_dial_kmh, 0.0, 1.05)
		_speed_needle_pivot.rotation = _speed_needle_base_rot + Vector3(0.0, 0.0, deg_to_rad(-126.0) + spd_frac * deg_to_rad(252.0))


func _update_brake_lights() -> void:
	var energy := 3.5 if brake_lights_on else 0.0
	for bl in _brake_light_meshes:
		var mat := bl.material_override as StandardMaterial3D
		if mat:
			mat.emission_energy_multiplier = energy


func _update_haptics(speed_kmh: float) -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		return
	var pad_id: int = pads[0]
	if input_mgr != null and input_mgr.active_device_id in pads:
		pad_id = input_mgr.active_device_id

	var vib_strength := input_mgr.vibration_strength if input_mgr != null else 1.0
	var vib_enabled := input_mgr.vibration_enabled if input_mgr != null else true
	if not vib_enabled:
		Input.stop_joy_vibration(pad_id)
		return
	var road_s := input_mgr.vib_road_scale if input_mgr != null else 1.0
	var slip_s := input_mgr.vib_slip_scale if input_mgr != null else 1.0
	var rev_s := input_mgr.vib_rev_limiter_scale if input_mgr != null else 1.0
	var col_s := input_mgr.vib_collision_scale if input_mgr != null else 1.0

	var weak := 0.0
	var strong := 0.0
	var max_slip := 0.0
	var max_rough := 0.0
	var max_thump := 0.0
	var on_kerb := false
	for w in wheels:
		if w.is_grounded:
			max_slip = maxf(max_slip, w.last_tire_output.grip_utilization)
			if w.current_surface.surface_id == "kerb":
				on_kerb = true
			elif w.current_surface.surface_id != "dry_asphalt":
				max_rough = maxf(max_rough, w.current_surface.roughness_amplitude)
			max_thump = maxf(max_thump, w.impact_thump)

	# Distinct 18 Hz rumble-strip buzz when riding apex kerbs
	if on_kerb and speed_kmh > 12.0:
		var kerb_pulse := 1.0 if fmod(Time.get_ticks_msec() * 0.001 * 18.0, 1.0) > 0.40 else 0.25
		var kerb_spd := clampf(speed_kmh / 80.0, 0.25, 1.0)
		weak = maxf(weak, 0.42 * kerb_pulse * kerb_spd * road_s)
		strong = maxf(strong, 0.30 * kerb_pulse * kerb_spd * road_s)

	# Tactile rumble on off-road / gravel / dirt; smooth dry asphalt stays calm
	weak += clampf(max_rough * 10.5 * clampf(speed_kmh / 65.0, 0.0, 1.0), 0.0, 0.36) * road_s
	# Differentiated front understeer scrub (weak motor) vs rear oversteer slide (strong motor)
	if wheels.size() >= 4 and speed_kmh > 20.0:
		var f_util := maxf(wheels[0].last_tire_output.grip_utilization, wheels[1].last_tire_output.grip_utilization)
		var r_util := maxf(wheels[2].last_tire_output.grip_utilization, wheels[3].last_tire_output.grip_utilization)
		var f_start := 0.88 if feel_mode == FeelMode.SIM else 0.78
		var r_start := 0.90 if feel_mode == FeelMode.SIM else 0.80
		if f_util > f_start:
			weak += clampf((f_util - f_start) * 0.68, 0.0, 0.34) * slip_s
		if r_util > r_start:
			var ch_pulse := 1.0 if feel_mode == FeelMode.SIM else (0.72 + 0.28 * sin(Time.get_ticks_msec() * 0.001 * TAU * 11.0))
			strong = maxf(strong, clampf((r_util - r_start) * 0.85, 0.0, 0.52) * ch_pulse * slip_s)
	elif max_slip > 0.94 and speed_kmh > 20.0:
		weak += clampf((max_slip - 0.94) * 0.42, 0.0, 0.24) * slip_s
		strong = maxf(strong, clampf((max_slip - 0.94) * 0.65, 0.0, 0.40) * slip_s)
	# Crisp rev-limiter buzz
	if drivetrain.rev_limiter_cut > 0.0:
		weak += 0.35 * rev_s
	# Light 18 Hz ABS pulse rumble when actively intervening
	if abs_active and input_brake > 0.15:
		var abs_pulse := 1.0 if fmod(Time.get_ticks_msec() * 0.001 * 18.0, 1.0) > 0.45 else 0.18
		weak = maxf(weak, 0.26 * abs_pulse)
		strong = maxf(strong, 0.20 * abs_pulse)
	# Gearbox shift-quality rumble (crisp light click on PERFECT, harsh multi-pulse crunch on ROUGH/GRIND)
	if _shift_rumble_timer > 0.0:
		var grind_pulse := 1.0
		if _shift_rumble_amp > 0.50:
			grind_pulse = 1.0 if fmod(Time.get_ticks_msec() * 0.001 * 24.0, 1.0) > 0.35 else 0.25
		weak = maxf(weak, _shift_rumble_amp * 0.55 * grind_pulse * col_s)
		strong = maxf(strong, _shift_rumble_amp * 0.85 * grind_pulse * col_s)
	# Suspension thump / collision
	strong = maxf(strong, clampf(max_thump * 0.45 + _impact_g * 0.22, 0.0, 0.85) * col_s)

	weak = clampf(weak * vib_strength, 0.0, 0.85)
	strong = clampf(strong * vib_strength, 0.0, 1.0)

	if weak > 0.03 or strong > 0.03:
		Input.start_joy_vibration(pad_id, weak, strong, 0.08)
	else:
		Input.stop_joy_vibration(pad_id)


func get_feel_mode_name() -> String:
	return FEEL_MODE_NAMES[clampi(feel_mode, 0, FEEL_MODE_NAMES.size() - 1)]


func set_feel_mode(mode: int) -> void:
	feel_mode = clampi(mode, 0, 2)
	if drivetrain != null:
		drivetrain.feel_mode = feel_mode
	var plateau: float = 0.0 if feel_mode == FeelMode.SIM else (0.45 if feel_mode == FeelMode.PRO_FEEL else 1.0)
	var is_suv := (config != null and (config.height_m > 1.55 or config.curb_weight_kg > 1750.0))
	var vtrack: float = 1.0 if feel_mode == FeelMode.SIM else (1.14 if is_suv else 1.08)
	for w in wheels:
		w.feel_plateau_bonus = plateau
		w.virtual_track_scale = vtrack
	if input_mgr != null:
		input_mgr.initial_bite_boost = 1.0 if feel_mode == FeelMode.SIM else (1.85 if feel_mode == FeelMode.PRO_FEEL else 2.05)
	if config != null:
		var yaw_factor := 0.92
		if feel_mode != FeelMode.SIM:
			yaw_factor = 0.94 if is_suv else 0.84
		inertia = Vector3(
			mass * (config.height_m * config.height_m + config.length_m * config.length_m) / 12.0 * 0.95,
			mass * (config.width_m * config.width_m + config.length_m * config.length_m) / 12.0 * yaw_factor,
			mass * (config.width_m * config.width_m + config.height_m * config.height_m) / 12.0 * 1.00
		)


func set_dynamic_camera(enabled: bool) -> void:
	dynamic_camera_enabled = enabled
	if camera_rig != null:
		camera_rig.set("dynamic_camera_enabled", enabled)


func get_tire_compound_name() -> String:
	return TIRE_COMPOUND_NAMES[clampi(tire_compound, 0, TIRE_COMPOUND_NAMES.size() - 1)]


func reapply_tire_compound_grip() -> void:
	## Re-applies active tire compound grip/stiffness/thermal curves without wiping current tire_wear.
	if config == null:
		return
	var g_mult_rear: float = float(TIRE_COMPOUND_GRIP[tire_compound])
	var g_mult_front: float = float(TIRE_COMPOUND_FRONT_GRIP[tire_compound])
	var s_mult: float = float(TIRE_COMPOUND_STIFF[tire_compound])
	var opt_min: float = [60.0, 72.0, 82.0, 50.0][tire_compound]
	var opt_max: float = [85.0, 95.0, 105.0, 165.0][tire_compound]
	var cold_min: float = [0.88, 0.82, 0.74, 0.92][tire_compound]
	var hot_min: float = [0.86, 0.88, 0.87, 0.94][tire_compound]
	var wear_mult: float = [0.55, 1.00, 1.45, 0.75][tire_compound]
	var smoke_mult: float = [1.00, 1.00, 1.00, 1.35][tire_compound]
	var slide_bonus: float = [0.00, 0.00, 0.00, 0.08][tire_compound]
	for w in wheels:
		var g_mult: float = g_mult_front if w.is_front else g_mult_rear
		w.tire_base_grip = config.tire_base_grip * g_mult
		w.tire_stiffness_lat = config.tire_stiffness_lat * s_mult
		w.tire_stiffness_long = config.tire_stiffness_long * lerpf(1.0, s_mult, 0.55)
		w.tire_opt_temp_min = opt_min
		w.tire_opt_temp_max = opt_max
		w.tire_cold_grip_min = cold_min
		w.tire_hot_grip_min = hot_min
		w.tire_wear_rate = wear_mult
		w.tire_smoke_mult = smoke_mult
		w.tire_slide_bonus = slide_bonus


func set_tire_compound(idx: int) -> void:
	tire_compound = clampi(idx, 0, TIRE_COMPOUND_NAMES.size() - 1)
	if tire_compound == 3:
		tcs_enabled = false # Drift mode: disable TCS automatically so throttle holds drift angle (re-enable with [X])
	reapply_tire_compound_grip()
	for w in wheels:
		w.tire_wear = 1.0 # Fitting a compound mounts a fresh set of tires
	state_changed.emit()


func _on_body_entered(body: Node) -> void:
	if body == self:
		return
	_impact_g = clampf(linear_velocity.length() * 0.25, 0.2, 4.0)


func get_telemetry() -> Dictionary:
	var speed_kmh := _remote_speed_kmh if is_remote else (linear_velocity.length() * 3.6)
	var max_slip := 0.0
	var max_thump := 0.0
	var dominant_surface := "dry_asphalt"
	for w in wheels:
		if w.is_grounded:
			max_slip = maxf(max_slip, w.last_tire_output.grip_utilization)
			max_thump = maxf(max_thump, w.impact_thump)
			dominant_surface = w.current_surface.surface_id

	var wheel_tel: Array = []
	for w in wheels:
		wheel_tel.append({
			"comp_pct": w.compression / maxf(w.max_travel, 0.01),
			"fz": w.normal_load,
			"fx": w.last_tire_output.force_long,
			"fy": w.last_tire_output.force_lat,
			"omega": w.angular_velocity,
			"drive_torque": w.last_drive_torque,
			"brake_torque": w.last_brake_torque,
			"grounded": w.is_grounded,
			"radius": w.radius,
			"slip_ratio": w.last_tire_output.slip_ratio,
			"slip_angle_deg": rad_to_deg(w.last_tire_output.slip_angle),
			"grip_util": w.last_tire_output.grip_utilization,
			"temp_c": w.tire_temp_c,
			"temp_i": w.tire_temp_i,
			"temp_m": w.tire_temp_m,
			"temp_o": w.tire_temp_o,
			"temp_core": w.tire_temp_core,
			"psi": w.tire_psi,
			"wear_pct": w.tire_wear * 100.0,
			"brake_temp_c": w.brake_temp_c,
			"brake_fade": w.brake_fade_mult,
			"mz": w.last_tire_output.aligning_torque,
			"surface": w.current_surface.surface_id,
		})

	return {
		"vehicle_name": config.display_name,
		"layout": config.drivetrain_layout,
		"tire_compound": get_tire_compound_name(),
		"speed_steer_enabled": speed_steer_enabled,
		"eff_max_steer_deg": last_eff_max_steer_deg,
		"speed_kmh": speed_kmh,
		"rpm": _remote_rpm if is_remote else drivetrain.rpm,
		"redline_rpm": config.redline_rpm,
		"engine_torque_nm": drivetrain.last_engine_torque_nm,
		"gear": _remote_gear if is_remote else drivetrain.get_gear_label(),
		"auto_shift": drivetrain.auto_shift,
		"feel_mode": get_feel_mode_name(),
		"dynamic_camera_enabled": dynamic_camera_enabled,
		"speed_vignette_enabled": speed_vignette_enabled,
		"throttle": input_throttle,
		"brake": input_brake,
		"clutch": input_clutch,
		"clutch_eng": drivetrain.clutch_engagement,
		"steer": _remote_steer if is_remote else input_steer,
		"abs_enabled": abs_enabled,
		"abs_active": abs_active,
		"tcs_enabled": tcs_enabled,
		"tcs_active": tcs_active,
		"esc_enabled": esc_enabled,
		"esc_active": esc_active,
		"handbrake": handbrake_active,
		"handbrake_latched": _hb_latched,
		"handbrake_pct": input_handbrake,
		"headlights": headlights_on,
		"vtec": drivetrain.vtec_active,
		"boost_bar": drivetrain.manifold_pressure_bar,
		"ic_temp_c": drivetrain.intercooler_temp_c,
		"oil_temp_c": drivetrain.oil_temp_c,
		"clutch_temp_c": drivetrain.clutch_temp_c,
		"clutch_fade": drivetrain.clutch_fade_mult,
		"fuel_l": drivetrain.fuel_l,
		"fuel_max_l": drivetrain.fuel_max_l,
		"dccd_front": drivetrain.active_front_split,
		"dccd_rear": drivetrain.active_rear_split,
		"arb_front_n": last_arb_force_front,
		"arb_rear_n": last_arb_force_rear,
		"aero_front_n": last_aero_front_n,
		"aero_rear_n": last_aero_rear_n,
		"slip": max_slip,
		"impact_thump": max_thump,
		"shift_clunk": drivetrain.shift_clunk_event,
		"shift_quality": drivetrain.last_shift_quality if _shift_quality_timer > 0.0 else "",
		"shift_severity": drivetrain.last_shift_severity,
		"surface": dominant_surface,
		"camera_mode": camera_rig.get_mode_name() if camera_rig and camera_rig.has_method("get_mode_name") else "COCKPIT",
		"g_long": -local_accel.z / 9.81,
		"g_lat": local_accel.x / 9.81,
		"wheels": wheel_tel,
	}


# --- Phase 5: Owner-Authoritative Network State Sync ---

func get_network_state() -> Dictionary:
	var avg_wheel_rpm := 0.0
	for w in wheels:
		avg_wheel_rpm += w.angular_velocity
	avg_wheel_rpm *= 0.25
	return {
		"t": Time.get_ticks_msec() * 0.001,
		"p": global_position,
		"q": global_transform.basis.get_rotation_quaternion(),
		"lv": linear_velocity,
		"av": angular_velocity,
		"st": input_steer,
		"wr": avg_wheel_rpm,
		"bl": brake_lights_on,
		"rpm": drivetrain.rpm,
		"g": drivetrain.get_gear_label(),
		"spd": linear_velocity.length() * 3.6,
	}


func push_network_state(state: Dictionary) -> void:
	is_remote = true
	freeze = true
	state["recv_t"] = Time.get_ticks_msec() * 0.001
	_net_snapshots.append(state)
	while _net_snapshots.size() > 6:
		_net_snapshots.pop_front()


func _process_remote_interpolation(dt: float) -> void:
	if _net_snapshots.is_empty():
		return
	var latest: Dictionary = _net_snapshots[-1]
	var age := (Time.get_ticks_msec() * 0.001) - float(latest["recv_t"])
	# Velocity extrapolation capped at 120ms for smooth gliding without overshooting
	var extrap_t := clampf(age, 0.0, 0.12)
	var target_pos: Vector3 = latest["p"] + latest["lv"] * extrap_t
	var target_q: Quaternion = latest["q"]

	global_position = global_position.lerp(target_pos, clampf(dt * 14.0, 0.0, 1.0))
	var cur_q := global_transform.basis.get_rotation_quaternion()
	global_transform.basis = Basis(cur_q.slerp(target_q, clampf(dt * 14.0, 0.0, 1.0)))

	_remote_steer = lerpf(_remote_steer, float(latest.get("st", 0.0)), clampf(dt * 12.0, 0.0, 1.0))
	_remote_wheel_rpm = float(latest.get("wr", 0.0))
	_remote_rpm = lerpf(_remote_rpm, float(latest.get("rpm", 850.0)), clampf(dt * 10.0, 0.0, 1.0))
	_remote_speed_kmh = float(latest.get("spd", 0.0))
	_remote_gear = str(latest.get("g", "1"))
	brake_lights_on = bool(latest.get("bl", false))
	_update_brake_lights()
	_update_steering_wheel_visual(_remote_steer)

	for w in wheels:
		w.angular_velocity = _remote_wheel_rpm
		w.steer_angle = _remote_steer * deg_to_rad(config.max_steer_deg) if w.is_steerable else 0.0
		w._update_visuals(dt, 0.0)
