class_name TougeDecorBuilder
extends Node3D

## Lightweight alpine environment builder for Terrain3D + RoadGenerator touge maps.
## Generates MultiMesh pine trees and roadside reflector guardposts for optic flow.

@export var terrain_path: NodePath = NodePath("../Terrain3D")
@export var road_container_path: NodePath = NodePath("../RoadManager/Road_TougeLoop")
@export var tree_count: int = 320
@export var road_clearance_m: float = 17.5
@export var max_scatter_radius_m: float = 165.0
@export var post_spacing_m: float = 18.0
@export var post_offset_m: float = 8.2

var _debug_tree_positions: PackedVector3Array = PackedVector3Array()


func _ready() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	var terrain := get_node_or_null(terrain_path)
	var road_rc := get_node_or_null(road_container_path)
	if terrain == null or road_rc == null:
		return
	var data = terrain.get("data")
	if data == null or data.get_region_count() == 0:
		return

	var road_pts := _sample_road_centerline(road_rc, 24)
	if road_pts.size() < 4:
		return

	_build_guard_posts(road_pts)
	_build_pine_trees(data, road_pts)


func _sample_road_centerline(road_rc: Node, seg_steps: int) -> PackedVector3Array:
	var rps: Array[Node3D] = []
	for ch in road_rc.get_children():
		if ch is Node3D and ch.name.begins_with("TP_"):
			rps.append(ch as Node3D)
	rps.sort_custom(func(a: Node3D, b: Node3D) -> bool: return a.name < b.name)

	var out := PackedVector3Array()
	var n := rps.size()
	if n < 2:
		return out

	for i in range(n):
		var a: Node3D = rps[i]
		var b: Node3D = rps[(i + 1) % n]
		var p0: Vector3 = a.global_position
		var p3: Vector3 = b.global_position
		var a_next_mag: float = float(a.get("next_mag"))
		var b_prior_mag: float = float(b.get("prior_mag"))
		var p1: Vector3 = p0 + a.global_transform.basis.z * a_next_mag
		var p2: Vector3 = p3 - b.global_transform.basis.z * b_prior_mag
		for s in range(seg_steps):
			var t := float(s) / float(seg_steps)
			out.append(_cubic_bezier(p0, p1, p2, p3, t))
	return out


func _cubic_bezier(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return (u * u * u) * p0 + (3.0 * u * u * t) * p1 + (3.0 * u * t * t) * p2 + (t * t * t) * p3


func _build_guard_posts(road_pts: PackedVector3Array) -> void:
	var post_xforms: Array[Transform3D] = []
	var refl_xforms: Array[Transform3D] = []
	var accum_dist := 0.0
	var count := road_pts.size()

	for i in range(count):
		var a := road_pts[i]
		var b := road_pts[(i + 1) % count]
		var seg := b - a
		var seg_len := Vector2(seg.x, seg.z).length()
		accum_dist += seg_len
		if accum_dist < post_spacing_m:
			continue
		accum_dist = 0.0

		var fwd := Vector3(seg.x, 0.0, seg.z).normalized()
		if fwd.length_squared() < 0.01:
			continue
		var right := Vector3(-fwd.z, 0.0, fwd.x)

		for side: float in [-1.0, 1.0]:
			var base_pos: Vector3 = a + right * (post_offset_m * side)
			post_xforms.append(Transform3D(Basis.IDENTITY, base_pos + Vector3(0.0, 0.48, 0.0)))
			refl_xforms.append(Transform3D(Basis.IDENTITY, base_pos + Vector3(0.0, 0.88, 0.0)))

	if post_xforms.is_empty():
		return

	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.06
	post_mesh.bottom_radius = 0.07
	post_mesh.height = 0.96
	post_mesh.radial_segments = 6

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.92, 0.92, 0.90)
	post_mat.roughness = 0.65

	var refl_mesh := BoxMesh.new()
	refl_mesh.size = Vector3(0.14, 0.14, 0.14)

	var refl_mat := StandardMaterial3D.new()
	refl_mat.albedo_color = Color(1.0, 0.45, 0.05)
	refl_mat.emission_enabled = true
	refl_mat.emission = Color(1.0, 0.42, 0.04)
	refl_mat.emission_energy_multiplier = 0.9

	_add_multimesh("GuardPosts", post_mesh, post_mat, post_xforms)
	_add_multimesh("GuardPostReflectors", refl_mesh, refl_mat, refl_xforms)


func _build_pine_trees(terrain_data, road_pts: PackedVector3Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 22042

	var trunk_xforms: Array[Transform3D] = []
	var lower_xforms: Array[Transform3D] = []
	var upper_xforms: Array[Transform3D] = []

	var space_state := get_world_3d().direct_space_state
	var check_offsets: Array[Vector2] = [
		Vector2(0.0, 0.0),
		Vector2(4.0, 0.0),
		Vector2(-4.0, 0.0),
		Vector2(0.0, 4.0),
		Vector2(0.0, -4.0),
	]

	_debug_tree_positions.clear()
	var attempts := 0
	var max_attempts := tree_count * 16
	while trunk_xforms.size() < tree_count and attempts < max_attempts:
		attempts += 1
		var x := rng.randf_range(-230.0, 230.0)
		var z := rng.randf_range(-230.0, 230.0)

		var min_d_sq := 999999.0
		for p in road_pts:
			var dx := x - p.x
			var dz := z - p.z
			var d_sq := dx * dx + dz * dz
			if d_sq < min_d_sq:
				min_d_sq = d_sq
		var min_d := sqrt(min_d_sq)
		if min_d < road_clearance_m or min_d > max_scatter_radius_m:
			continue

		var y: float = terrain_data.get_height(Vector3(x, 0.0, z))
		if is_nan(y):
			continue

		# Physics raycast guard: guarantee zero overlap with actual RoadSegment colliders
		var hits_road := false
		for off: Vector2 in check_offsets:
			var rq := PhysicsRayQueryParameters3D.create(
				Vector3(x + off.x, y + 35.0, z + off.y),
				Vector3(x + off.x, y - 35.0, z + off.y),
				1
			)
			var rh := space_state.intersect_ray(rq)
			if not rh.is_empty():
				var col: Object = rh.get("collider")
				if col is Node:
					var cpath := str((col as Node).get_path()).to_lower()
					if "road" in cpath:
						hits_road = true
						break
		if hits_road:
			continue

		var hx: float = terrain_data.get_height(Vector3(x + 2.0, 0.0, z))
		var hz: float = terrain_data.get_height(Vector3(x, 0.0, z + 2.0))
		if not is_nan(hx) and not is_nan(hz):
			var slope := maxf(absf(hx - y), absf(hz - y)) * 0.5
			if slope > 0.45:
				continue

		var sc := rng.randf_range(0.78, 1.55)
		var yaw := rng.randf_range(0.0, TAU)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc))
		var base := Vector3(x, y - 0.15, z)

		_debug_tree_positions.append(base)
		trunk_xforms.append(Transform3D(basis, base + Vector3(0.0, 2.2 * sc, 0.0)))
		lower_xforms.append(Transform3D(basis, base + Vector3(0.0, 4.8 * sc, 0.0)))
		upper_xforms.append(Transform3D(basis, base + Vector3(0.0, 7.6 * sc, 0.0)))

	if trunk_xforms.is_empty():
		return

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.18
	trunk_mesh.bottom_radius = 0.30
	trunk_mesh.height = 4.4
	trunk_mesh.radial_segments = 6

	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.28, 0.19, 0.12)
	trunk_mat.roughness = 0.95

	var cone_low := CylinderMesh.new()
	cone_low.top_radius = 0.08
	cone_low.bottom_radius = 2.6
	cone_low.height = 5.2
	cone_low.radial_segments = 7

	var cone_high := CylinderMesh.new()
	cone_high.top_radius = 0.05
	cone_high.bottom_radius = 1.85
	cone_high.height = 4.6
	cone_high.radial_segments = 7

	var pine_mat := StandardMaterial3D.new()
	pine_mat.albedo_color = Color(0.12, 0.28, 0.14)
	pine_mat.roughness = 0.90

	_add_multimesh("PineTrunks", trunk_mesh, trunk_mat, trunk_xforms)
	_add_multimesh("PineFoliageLower", cone_low, pine_mat, lower_xforms)
	_add_multimesh("PineFoliageUpper", cone_high, pine_mat, upper_xforms)


func _add_multimesh(node_name: String, mesh: Mesh, mat: Material, xforms: Array[Transform3D]) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
