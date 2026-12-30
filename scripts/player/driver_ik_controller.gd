class_name DriverIKController
extends Node3D

## Hosts the rigged humanoid driver (driver_rigged.glb) in the car seat
## with a seated driving posture and 2-bone Arm IK targeting the 9-and-3 steering wheel grips.

const DRIVER_MODEL_PATH := "res://assets/character/driver_rigged.glb"

var _skeleton: Skeleton3D
var _left_ik: TwoBoneArmIKModifier
var _right_ik: TwoBoneArmIKModifier


func setup(_vehicle: VehicleController, seat_marker: Marker3D, grip_left: Marker3D, grip_right: Marker3D) -> void:
	# Start hidden until a player actually enters the car
	visible = false

	if seat_marker:
		# Lower hips onto the seat cushion so head stays cleanly below the roof
		position = seat_marker.position + Vector3(0.0, -0.78, 0.06)

	if not ResourceLoader.exists(DRIVER_MODEL_PATH):
		return

	var scene_res = load(DRIVER_MODEL_PATH)
	if not (scene_res is PackedScene):
		return

	var driver_inst: Node3D = scene_res.instantiate()
	driver_inst.name = "DriverModel"
	driver_inst.rotation_degrees.y = 180.0 # Face forward (-Z)
	driver_inst.scale = Vector3.ONE * 0.74
	add_child(driver_inst)

	_skeleton = _find_skeleton(driver_inst)
	if _skeleton == null:
		return

	_apply_seated_leg_pose()

	# Attach 2-bone Arm IK modifiers using exact CesiumMan joint names.
	# Note: driver_inst is rotated 180 deg around Y, so skeleton-local +X is driver-left and -Z is driver-back!
	_left_ik = TwoBoneArmIKModifier.new()
	_left_ik.name = "LeftArmIK"
	_left_ik.shoulder_bone_name = "Skeleton_arm_joint_L__4_"
	_left_ik.elbow_bone_name = "Skeleton_arm_joint_L__3_"
	_left_ik.wrist_bone_name = "Skeleton_arm_joint_L__2_"
	_left_ik.target_node = grip_left
	_left_ik.pole_offset_local = Vector3(0.35, -0.25, -0.20)
	_left_ik.active = visible
	_skeleton.add_child(_left_ik)

	_right_ik = TwoBoneArmIKModifier.new()
	_right_ik.name = "RightArmIK"
	_right_ik.shoulder_bone_name = "Skeleton_arm_joint_R"
	_right_ik.elbow_bone_name = "Skeleton_arm_joint_R__2_"
	_right_ik.wrist_bone_name = "Skeleton_arm_joint_R__3_"
	_right_ik.target_node = grip_right
	_right_ik.pole_offset_local = Vector3(-0.35, -0.25, -0.20)
	_right_ik.active = visible
	_skeleton.add_child(_right_ik)


func set_driver_visible(vis: bool) -> void:
	visible = vis
	if _left_ik != null:
		_left_ik.active = vis
	if _right_ik != null:
		_right_ik.active = vis


func update_grip_targets(grip_left: Marker3D, grip_right: Marker3D) -> void:
	if _left_ik != null:
		_left_ik.target_node = grip_left
	if _right_ik != null:
		_right_ik.target_node = grip_right


func _apply_seated_leg_pose() -> void:
	# Bend thighs forward and knees down so driver sits cleanly inside the cabin
	for hip_name in ["leg_joint_L_1", "leg_joint_R_1"]:
		var idx := _skeleton.find_bone(hip_name)
		if idx != -1:
			var q := Quaternion.from_euler(Vector3(deg_to_rad(-82.0), 0.0, 0.0))
			_skeleton.set_bone_pose_rotation(idx, _skeleton.get_bone_rest(idx).basis.get_rotation_quaternion() * q)

	for knee_name in ["leg_joint_L_2", "leg_joint_R_2"]:
		var idx := _skeleton.find_bone(knee_name)
		if idx != -1:
			var q := Quaternion.from_euler(Vector3(deg_to_rad(78.0), 0.0, 0.0))
			_skeleton.set_bone_pose_rotation(idx, _skeleton.get_bone_rest(idx).basis.get_rotation_quaternion() * q)


func _find_skeleton(root: Node) -> Skeleton3D:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Skeleton3D:
			return n
		for c in n.get_children():
			stack.append(c)
	return null
