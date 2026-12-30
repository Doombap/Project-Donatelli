class_name TwoBoneArmIKModifier
extends SkeletonModifier3D

## Analytical 2-Bone Arm IK SkeletonModifier3D for Godot 4.4+
## Drives shoulder -> elbow -> wrist to lock driver hands onto 9-and-3 steering wheel grips.

@export var shoulder_bone_name: String = ""
@export var elbow_bone_name: String = ""
@export var wrist_bone_name: String = ""
@export var target_node: Node3D
@export var pole_offset_local: Vector3 = Vector3(0.0, -0.35, 0.25)

var _shoulder_idx: int = -1
var _elbow_idx: int = -1
var _wrist_idx: int = -1
var _len_upper: float = 0.28
var _len_lower: float = 0.26
var _rest_cached: bool = false


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null or target_node == null or not is_instance_valid(target_node):
		return

	if not _rest_cached:
		_shoulder_idx = skel.find_bone(shoulder_bone_name)
		_elbow_idx = skel.find_bone(elbow_bone_name)
		_wrist_idx = skel.find_bone(wrist_bone_name)
		if _shoulder_idx == -1 or _elbow_idx == -1 or _wrist_idx == -1:
			return
		var r_sh := skel.get_bone_global_rest(_shoulder_idx).origin
		var r_el := skel.get_bone_global_rest(_elbow_idx).origin
		var r_wr := skel.get_bone_global_rest(_wrist_idx).origin
		_len_upper = maxf(r_sh.distance_to(r_el), 0.01)
		_len_lower = maxf(r_el.distance_to(r_wr), 0.01)
		_rest_cached = true

	var sh_pose := skel.get_bone_global_pose(_shoulder_idx)
	var p_shoulder := sh_pose.origin
	var len_upper := _len_upper
	var len_lower := _len_lower

	var target_skel_pos := skel.to_local(target_node.global_position)
	var to_target := target_skel_pos - p_shoulder
	if to_target.length_squared() < 1e-6:
		return
	var dist := clampf(to_target.length(), 0.02, (len_upper + len_lower) * 0.995)
	var dir := to_target.normalized()

	# Law of cosines for elbow bend angle
	var cos_a := clampf((len_upper * len_upper + dist * dist - len_lower * len_lower) / (2.0 * len_upper * dist), -1.0, 1.0)
	var angle_a := acos(cos_a)

	# Pole vector determines elbow bend plane (outward and slightly downward in skeleton space)
	var pole_dir := pole_offset_local.normalized() if pole_offset_local.length_squared() > 1e-6 else Vector3(0.0, -1.0, 0.0)
	var bend_normal := dir.cross(pole_dir)
	if bend_normal.length_squared() < 0.0001:
		bend_normal = Vector3.UP
	else:
		bend_normal = bend_normal.normalized()

	var upper_dir := dir.rotated(bend_normal, angle_a).normalized()
	var new_elbow := p_shoulder + upper_dir * len_upper
	var to_wrist := target_skel_pos - new_elbow
	var lower_dir := to_wrist.normalized() if to_wrist.length_squared() > 1e-6 else upper_dir

	# Apply new global bone poses cleanly using Godot 4.4+ SkeletonModifier3D API (non-persistent)
	sh_pose.basis = _aim_basis(sh_pose.basis, upper_dir, bend_normal)
	skel.set_bone_global_pose(_shoulder_idx, sh_pose)

	var el_pose := skel.get_bone_global_pose(_elbow_idx)
	el_pose.origin = new_elbow
	el_pose.basis = _aim_basis(el_pose.basis, lower_dir, bend_normal)
	skel.set_bone_global_pose(_elbow_idx, el_pose)

	var wr_pose := skel.get_bone_global_pose(_wrist_idx)
	wr_pose.origin = new_elbow + lower_dir * len_lower
	skel.set_bone_global_pose(_wrist_idx, wr_pose)


func _aim_basis(orig: Basis, forward_dir: Vector3, up_hint: Vector3) -> Basis:
	var y_axis := forward_dir.normalized()
	var x_axis := up_hint.cross(y_axis)
	if x_axis.length_squared() < 0.0001:
		x_axis = Vector3.RIGHT
	else:
		x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(y_axis).normalized()
	var scale_vec := orig.get_scale()
	return Basis(x_axis, y_axis, z_axis).scaled(scale_vec)
