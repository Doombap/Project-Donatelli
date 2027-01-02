class_name BoluDagiBuilder
extends Node3D

## 1:1 Real-World Bolu Dagi Map Builder (Overhauled)
## - Seamless mitered ribbon meshes from Catmull-Rom stitched OSM polylines (zero curve cracks)
## - Exact 1:1 alignment with carved Terrain3D heightmap (vertex_spacing = 8.0)
## - Automatic Terrain3D hole punching at Bolu Dagi Tuneli portals (drivable through the mountain!)
## - Solid StaticBody3D trimesh collision on roads + tunnel walls
## - Road-tangent spawns & quick-teleport hotkeys: [1] D-100, [2] O-4 Tunel, [3] D-100 Zirve

const ROADS_JSON_PATH := "res://data/maps/bolu_dagi/bolu_dagi_roads.json"

@export var terrain_path: NodePath = NodePath("../Terrain3D")
@export var road_surface_lift_m: float = 1.50
@export var embankment_depth_m: float = 10.0
@export var tree_count: int = 1200
@export var build_custom_road_mesh: bool = false

var _roads_meta: Dictionary = {}
var _all_surface_pts_2d: PackedVector2Array = PackedVector2Array()
var _tp_d100_pos: Vector3 = Vector3.ZERO
var _tp_d100_yaw: float = 0.0
var _tp_o4_pos: Vector3 = Vector3.ZERO
var _tp_o4_yaw: float = 0.0
var _tp_summit_pos: Vector3 = Vector3.ZERO
var _tp_summit_yaw: float = 0.0
var _tp_hud_label: Label = null
var _terrain_node: Node = null
var _last_bound_car: Node3D = null


func _ready() -> void:
	await get_tree().physics_frame
	if not FileAccess.file_exists(ROADS_JSON_PATH):
		push_error("[BoluDagiBuilder] Missing roads JSON: " + ROADS_JSON_PATH)
		return

	var parsed = JSON.parse_string(FileAccess.get_file_as_string(ROADS_JSON_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("[BoluDagiBuilder] Failed to parse roads JSON")
		return
	_roads_meta = parsed

	# Enforce exact 1:1 vertex_spacing & DYNAMIC_GAME collision on Terrain3D
	var terrain: Node = get_node_or_null(terrain_path)
	_terrain_node = terrain
	if terrain != null:
		terrain.set("vertex_spacing", float(_roads_meta.get("vertex_spacing_m", 8.0)))
		terrain.set("collision_mode", 1) # Terrain3DCollision.DYNAMIC_GAME
		terrain.set("collision_radius", 128)
		terrain.set("collision_shape_size", 32)
		var init_car := _find_active_player_car()
		if init_car != null:
			_bind_terrain_target(init_car)

	_parse_spawns()
	_enable_road_backface_collision()
	_build_roads_and_structures(terrain)
	_build_road_generator_barriers()
	_build_forest(terrain)
	_build_quick_tp_hud()
	_arrange_paddock_grid_on_road()

	print("[BoluDagiBuilder] Built Bolu Dagi 1:1 (%d polylines, D-100 %.1f km, O-4 %.1f km)" % [
		(_roads_meta.get("ways", []) as Array).size(),
		float(_roads_meta.get("d100_total_km", 0.0)),
		float(_roads_meta.get("o4_total_km", 0.0)),
	])


func _parse_spawns() -> void:
	var s1: Dictionary = _roads_meta.get("spawn_d100", {})
	var p1: Array = s1.get("pos", [-4502.0, 304.33, -906.41])
	_tp_d100_pos = Vector3(float(p1[0]), float(p1[1]) + road_surface_lift_m, float(p1[2]))
	_tp_d100_yaw = float(s1.get("yaw", 0.0))

	var s2: Dictionary = _roads_meta.get("spawn_o4", {})
	var p2: Array = s2.get("pos", [3559.55, 604.71, 1535.75])
	_tp_o4_pos = Vector3(float(p2[0]), float(p2[1]) + road_surface_lift_m, float(p2[2]))
	_tp_o4_yaw = float(s2.get("yaw", 0.0))

	var s3: Dictionary = _roads_meta.get("spawn_summit", {})
	var p3: Array = s3.get("pos", [786.78, 702.54, 482.75])
	_tp_summit_pos = Vector3(float(p3[0]), float(p3[1]) + road_surface_lift_m, float(p3[2]))
	_tp_summit_yaw = float(s3.get("yaw", 0.0))


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var kc := (event as InputEventKey).physical_keycode if (event as InputEventKey).physical_keycode != 0 else (event as InputEventKey).keycode
	if kc == KEY_1:
		_teleport_active_car(_tp_d100_pos, _tp_d100_yaw)
	elif kc == KEY_2:
		_teleport_active_car(_tp_o4_pos, _tp_o4_yaw)
	elif kc == KEY_3:
		_teleport_active_car(_tp_summit_pos, _tp_summit_yaw)


func _process(_delta: float) -> void:
	var car := _find_active_player_car()
	if car != null and car != _last_bound_car:
		_bind_terrain_target(car)


func _bind_terrain_target(car: Node3D) -> void:
	_last_bound_car = car
	if _terrain_node == null or not is_instance_valid(_terrain_node):
		return
	if _terrain_node.has_method("set_collision_target"):
		_terrain_node.call("set_collision_target", car)
	if _terrain_node.has_method("set_clipmap_target"):
		_terrain_node.call("set_clipmap_target", car)


func _teleport_active_car(target: Vector3, yaw_rad: float) -> void:
	var car := _find_active_player_car()
	if car == null:
		return
	if car is RigidBody3D:
		var rb := car as RigidBody3D
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	car.global_transform = Transform3D(Basis(Vector3.UP, yaw_rad), target + Vector3(0.0, 1.4, 0.0))
	_bind_terrain_target(car)


func _find_active_player_car() -> Node3D:
	for v in get_tree().get_nodes_in_group("vehicles"):
		if v is Node3D and bool(v.get("is_player_controlled")):
			return v as Node3D
	var parent_node := get_parent()
	if parent_node != null:
		var av = parent_node.get("active_vehicle")
		if av is Node3D:
			return av as Node3D
	return null


func _road_half_width(hw: String, lanes: int) -> float:
	match hw:
		"motorway":
			return maxf(float(lanes) * 3.75 * 0.5 + 1.2, 6.5)
		"trunk":
			return maxf(float(lanes) * 3.55 * 0.5 + 1.0, 5.5)
		"motorway_link", "trunk_link":
			return 3.8
		_:
			return 4.2


func _punch_terrain_hole_circle(terrain: Node, center: Vector3, radius_m: float) -> void:
	if terrain == null:
		return
	var data = terrain.get("data")
	if data == null or not data.has_method("set_control_hole"):
		return
	var step := 8.0
	var steps := int(ceil(radius_m / step))
	for ix in range(-steps, steps + 1):
		for iz in range(-steps, steps + 1):
			var p := Vector3(center.x + float(ix) * step, 0.0, center.z + float(iz) * step)
			if Vector2(p.x - center.x, p.z - center.z).length() <= radius_m:
				data.set_control_hole(p, true)


func _build_roads_and_structures(terrain: Node) -> void:
	var asphalt_mat: Material = load("res://scenes/maps/tsukuba_terrain_data/tsukuba_asphalt.tres")
	if asphalt_mat == null:
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.14, 0.145, 0.155)
		sm.roughness = 0.88
		asphalt_mat = sm

	var concrete_mat := StandardMaterial3D.new()
	concrete_mat.albedo_color = Color(0.42, 0.41, 0.39)
	concrete_mat.roughness = 0.92

	var tunnel_mat := StandardMaterial3D.new()
	tunnel_mat.albedo_color = Color(0.24, 0.24, 0.26)
	tunnel_mat.roughness = 0.85
	tunnel_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color(0.70, 0.72, 0.75)
	rail_mat.metallic = 0.65
	rail_mat.roughness = 0.42

	var portal_mat := StandardMaterial3D.new()
	portal_mat.albedo_color = Color(0.08, 0.38, 0.22)
	portal_mat.roughness = 0.6

	var st_road := SurfaceTool.new()
	st_road.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_skirt := SurfaceTool.new()
	st_skirt.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_rail := SurfaceTool.new()
	st_rail.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_tunnel := SurfaceTool.new()
	st_tunnel.begin(Mesh.PRIMITIVE_TRIANGLES)

	var tunnel_light_xforms: Array[Transform3D] = []
	var pier_xforms: Array[Transform3D] = []
	var ways: Array = _roads_meta.get("ways", [])

	for w_var in ways:
		var w: Dictionary = w_var
		var raw_pts: Array = w.get("pts", [])
		if raw_pts.size() < 2:
			continue
		var hw: String = String(w.get("highway", "trunk"))
		var lanes: int = int(w.get("lanes", 2))
		var is_tunnel: bool = bool(w.get("tunnel", false))
		var is_bridge: bool = bool(w.get("bridge", false))
		var half_w: float = _road_half_width(hw, lanes)

		var pts: PackedVector3Array = PackedVector3Array()
		for p_arr in raw_pts:
			var pa: Array = p_arr
			var v := Vector3(float(pa[0]), float(pa[1]) + road_surface_lift_m, float(pa[2]))
			pts.append(v)
			if not is_tunnel:
				_all_surface_pts_2d.append(Vector2(v.x, v.z))

		var n := pts.size()
		# Precompute smooth vertex-averaged right vectors for seamless mitered curves!
		var rights: PackedVector3Array = PackedVector3Array()
		rights.resize(n)
		for i in range(n):
			var fwd := Vector3.ZERO
			if i > 0:
				var d0 := pts[i] - pts[i - 1]
				d0.y = 0.0
				if d0.length_squared() > 0.01:
					fwd += d0.normalized()
			if i < n - 1:
				var d1 := pts[i + 1] - pts[i]
				d1.y = 0.0
				if d1.length_squared() > 0.01:
					fwd += d1.normalized()
			if fwd.length_squared() < 0.001:
				fwd = Vector3.FORWARD
			else:
				fwd = fwd.normalized()
			rights[i] = Vector3(-fwd.z, 0.0, fwd.x).normalized()

		# Punch Terrain3D holes at tunnel portals so the car drives cleanly into the mountain
		if is_tunnel:
			_punch_terrain_hole_circle(terrain, pts[0], 26.0)
			_punch_terrain_hole_circle(terrain, pts[n - 1], 26.0)

		var u_dist := 0.0
		var pier_accum := 0.0
		var light_accum := 0.0
		for i in range(n - 1):
			var a := pts[i]
			var b := pts[i + 1]
			var seg_len := Vector2(b.x - a.x, b.z - a.z).length()
			if seg_len < 0.3:
				continue
			var ra := rights[i]
			var rb := rights[i + 1]

			var al := a - ra * half_w
			var ar := a + ra * half_w
			var bl := b - rb * half_w
			var br := b + rb * half_w

			var v0 := u_dist * 0.08
			var v1 := (u_dist + seg_len) * 0.08
			u_dist += seg_len

			# Seamless mitered asphalt quad
			st_road.set_normal(Vector3.UP)
			st_road.set_uv(Vector2(0.0, v0))
			st_road.add_vertex(al)
			st_road.set_uv(Vector2(1.0, v0))
			st_road.add_vertex(ar)
			st_road.set_uv(Vector2(1.0, v1))
			st_road.add_vertex(br)

			st_road.set_uv(Vector2(0.0, v0))
			st_road.add_vertex(al)
			st_road.set_uv(Vector2(1.0, v1))
			st_road.add_vertex(br)
			st_road.set_uv(Vector2(0.0, v1))
			st_road.add_vertex(bl)

			if is_tunnel:
				var arch_h := 6.8
				var arch_segs := 6
				var r_x := half_w + 0.8
				for s in range(arch_segs):
					var ang0 := lerpf(PI, 0.0, float(s) / float(arch_segs))
					var ang1 := lerpf(PI, 0.0, float(s + 1) / float(arch_segs))
					var p0a := a + ra * (cos(ang0) * r_x) + Vector3.UP * (sin(ang0) * arch_h)
					var p1a := a + ra * (cos(ang1) * r_x) + Vector3.UP * (sin(ang1) * arch_h)
					var p0b := b + rb * (cos(ang0) * r_x) + Vector3.UP * (sin(ang0) * arch_h)
					var p1b := b + rb * (cos(ang1) * r_x) + Vector3.UP * (sin(ang1) * arch_h)
					st_tunnel.set_normal(Vector3.DOWN)
					st_tunnel.add_vertex(p0a)
					st_tunnel.add_vertex(p0b)
					st_tunnel.add_vertex(p1b)
					st_tunnel.add_vertex(p0a)
					st_tunnel.add_vertex(p1b)
					st_tunnel.add_vertex(p1a)
				light_accum += seg_len
				if light_accum >= 65.0:
					light_accum = 0.0
					var lpos := (a + b) * 0.5 + Vector3.UP * (arch_h - 0.35)
					tunnel_light_xforms.append(Transform3D(Basis.IDENTITY, lpos))
			else:
				var skirt_d := 3.0 if is_bridge else embankment_depth_m
				var al_b := al - Vector3.UP * skirt_d
				var ar_b := ar - Vector3.UP * skirt_d
				var bl_b := bl - Vector3.UP * skirt_d
				var br_b := br - Vector3.UP * skirt_d
				st_skirt.set_normal(-ra)
				st_skirt.add_vertex(al)
				st_skirt.add_vertex(bl)
				st_skirt.add_vertex(bl_b)
				st_skirt.add_vertex(al)
				st_skirt.add_vertex(bl_b)
				st_skirt.add_vertex(al_b)
				st_skirt.set_normal(ra)
				st_skirt.add_vertex(ar)
				st_skirt.add_vertex(ar_b)
				st_skirt.add_vertex(br_b)
				st_skirt.add_vertex(ar)
				st_skirt.add_vertex(br_b)
				st_skirt.add_vertex(br)

				if hw in ["motorway", "trunk"] or is_bridge:
					var rh := 0.90
					for side: float in [-1.0, 1.0]:
						var r0: Vector3 = a + ra * (side * (half_w + 0.15))
						var r1: Vector3 = b + rb * (side * (half_w + 0.15))
						var r0u: Vector3 = r0 + Vector3.UP * rh
						var r1u: Vector3 = r1 + Vector3.UP * rh
						st_rail.set_normal(ra * (-side))
						st_rail.add_vertex(r0)
						st_rail.add_vertex(r1)
						st_rail.add_vertex(r1u)
						st_rail.add_vertex(r0)
						st_rail.add_vertex(r1u)
						st_rail.add_vertex(r0u)

				if is_bridge:
					pier_accum += seg_len
					if pier_accum >= 52.0:
						pier_accum = 0.0
						pier_xforms.append(Transform3D(Basis.IDENTITY, (a + b) * 0.5 - Vector3.UP * 22.0))

		if is_tunnel:
			for end_idx in [0, n - 1]:
				var ep := pts[end_idx]
				var portal := MeshInstance3D.new()
				var pbox := BoxMesh.new()
				pbox.size = Vector3(half_w * 2.4, 2.2, 1.4)
				portal.mesh = pbox
				portal.material_override = portal_mat
				portal.position = ep + Vector3.UP * 7.2
				add_child(portal)

	if build_custom_road_mesh:
		var road_mi := MeshInstance3D.new()
		road_mi.name = "Road_BoluDagi"
		road_mi.mesh = st_road.commit()
		road_mi.material_override = asphalt_mat
		add_child(road_mi)
		road_mi.create_trimesh_collision()
		for ch in road_mi.get_children():
			if ch is StaticBody3D:
				ch.name = "Road_BoluDagi_Body"

		var skirt_mi := MeshInstance3D.new()
		skirt_mi.name = "RoadEmbankments"
		skirt_mi.mesh = st_skirt.commit()
		skirt_mi.material_override = concrete_mat
		add_child(skirt_mi)

		var rail_mi := MeshInstance3D.new()
		rail_mi.name = "Guardrails"
		rail_mi.mesh = st_rail.commit()
		rail_mi.material_override = rail_mat
		add_child(rail_mi)

	var tun_mi := MeshInstance3D.new()
	tun_mi.name = "BoluDagiTuneliShell"
	tun_mi.mesh = st_tunnel.commit()
	tun_mi.material_override = tunnel_mat
	add_child(tun_mi)
	tun_mi.create_trimesh_collision()

	if not tunnel_light_xforms.is_empty():
		var lmm := MultiMesh.new()
		lmm.transform_format = MultiMesh.TRANSFORM_3D
		lmm.instance_count = tunnel_light_xforms.size()
		var lbox := BoxMesh.new()
		lbox.size = Vector3(2.8, 0.25, 0.55)
		var lmat := StandardMaterial3D.new()
		lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		lmat.albedo_color = Color(1.0, 0.78, 0.38)
		lbox.material = lmat
		lmm.mesh = lbox
		for i in range(tunnel_light_xforms.size()):
			lmm.set_instance_transform(i, tunnel_light_xforms[i])
		var lmi := MultiMeshInstance3D.new()
		lmi.name = "TunnelSodiumLights"
		lmi.multimesh = lmm
		add_child(lmi)

	if not pier_xforms.is_empty():
		var pmm := MultiMesh.new()
		pmm.transform_format = MultiMesh.TRANSFORM_3D
		pmm.instance_count = pier_xforms.size()
		var pbox := BoxMesh.new()
		pbox.size = Vector3(4.5, 42.0, 2.2)
		pbox.material = concrete_mat
		pmm.mesh = pbox
		for i in range(pier_xforms.size()):
			pmm.set_instance_transform(i, pier_xforms[i])
		var pmi := MultiMeshInstance3D.new()
		pmi.name = "ViaductPiers"
		pmi.multimesh = pmm
		add_child(pmi)


func _enable_road_backface_collision() -> void:
	var rm: Node = get_node_or_null("../RoadManager")
	if rm == null:
		return
	var patched := 0
	for cs in rm.find_children("*", "CollisionShape3D", true, false):
		var cshape := cs as CollisionShape3D
		if cshape != null and cshape.shape is ConcavePolygonShape3D:
			(cshape.shape as ConcavePolygonShape3D).backface_collision = true
			patched += 1
	print("[BoluDagiBuilder] Enabled backface_collision on %d road trimesh shapes" % patched)


func _build_road_generator_barriers() -> void:
	var rm: Node = get_node_or_null("../RoadManager")
	if rm == null:
		return

	var concrete_mat := StandardMaterial3D.new()
	concrete_mat.albedo_color = Color(0.68, 0.67, 0.64)
	concrete_mat.roughness = 0.90
	concrete_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var armco_mat := StandardMaterial3D.new()
	armco_mat.albedo_color = Color(0.76, 0.78, 0.81)
	armco_mat.metallic = 0.70
	armco_mat.roughness = 0.38
	armco_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.45, 0.47, 0.50)
	post_mat.metallic = 0.65
	post_mat.roughness = 0.55

	var st_o4 := SurfaceTool.new()
	st_o4.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_o4 := false

	var st_d100 := SurfaceTool.new()
	st_d100.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_d100 := false

	var post_xforms: Array[Transform3D] = []
	var refl_xforms: Array[Transform3D] = []
	var edge_count := 0

	for rc in rm.get_children():
		var is_o4: bool = "O4" in String(rc.name)
		var paths: Array[Node] = rc.find_children("*", "Path3D", true, false)
		for pnode in paths:
			if not (pnode is Path3D):
				continue
			var pname := String(pnode.name)
			if pname != "edge_R" and pname != "edge_F":
				continue
			var p3d := pnode as Path3D
			var c := p3d.curve
			if c == null:
				continue
			var clen := c.get_baked_length()
			if clen < 2.0:
				continue
			edge_count += 1

			var step := 6.0 if not is_o4 else 8.0
			var steps := maxi(2, int(ceil(clen / step)))
			var xform := p3d.global_transform

			var prev_p := Vector3.ZERO
			var prev_valid := false
			var post_accum := 0.0
			var refl_accum := 0.0
			var out_sign := -1.0 if pname == "edge_R" else 1.0
			var out_off := 0.20
			var space := get_world_3d().direct_space_state
			for s in range(steps + 1):
				var dist := minf(float(s) * step, clen)
				var raw_pt := xform * c.sample_baked(dist)
				var d_next := minf(dist + 1.0, clen)
				var d_prev := maxf(dist - 1.0, 0.0)
				var tang := (xform * c.sample_baked(d_next)) - (xform * c.sample_baked(d_prev))
				tang.y = 0.0
				var perp := Vector3(-tang.z, 0.0, tang.x).normalized() if tang.length_squared() > 0.001 else Vector3.RIGHT
				var pt := raw_pt + perp * (out_sign * out_off)
				# Skip barriers that would cross onto an overlapping/adjacent road deck!
				var on_other_road := false
				if s % 2 == 0 or s == steps:
					var rq := PhysicsRayQueryParameters3D.create(pt + Vector3(0.0, 3.0, 0.0), pt + Vector3(0.0, -0.35, 0.0))
					var rh := space.intersect_ray(rq)
					if rh and rh.collider != null and rh.collider.name == "road_mesh_col":
						if not rc.is_ancestor_of(rh.collider as Node):
							on_other_road = true
				if on_other_road:
					prev_valid = false
					prev_p = pt
					continue
				if s > 0 and prev_valid:
					var seg := pt - prev_p
					var seg_len := Vector2(seg.x, seg.z).length()
					if seg_len >= 0.4:
						if is_o4:
							# Concrete New Jersey barrier (0.95m tall)
							var h := 0.95
							var a0 := prev_p
							var a1 := prev_p + Vector3.UP * h
							var b0 := pt
							var b1 := pt + Vector3.UP * h
							st_o4.set_normal(Vector3.UP)
							st_o4.add_vertex(a0)
							st_o4.add_vertex(b0)
							st_o4.add_vertex(b1)
							st_o4.add_vertex(a0)
							st_o4.add_vertex(b1)
							st_o4.add_vertex(a1)
							has_o4 = true
						else:
							# Armco W-beam steel guardrail band (0.42m .. 0.82m above road edge)
							var y_bot := 0.42
							var y_top := 0.82
							var a0 := prev_p + Vector3.UP * y_bot
							var a1 := prev_p + Vector3.UP * y_top
							var b0 := pt + Vector3.UP * y_bot
							var b1 := pt + Vector3.UP * y_top
							st_d100.set_normal(Vector3.UP)
							st_d100.add_vertex(a0)
							st_d100.add_vertex(b0)
							st_d100.add_vertex(b1)
							st_d100.add_vertex(a0)
							st_d100.add_vertex(b1)
							st_d100.add_vertex(a1)
							has_d100 = true
							post_accum += seg_len
							if post_accum >= 6.0:
								post_accum = 0.0
								post_xforms.append(Transform3D(Basis.IDENTITY, pt + Vector3.UP * 0.42))
					refl_accum += seg_len
					if refl_accum >= 35.0:
						refl_accum = 0.0
						var r_basis := Basis(Vector3.UP, atan2(tang.x, tang.z))
						refl_xforms.append(Transform3D(r_basis, pt + Vector3.UP * 1.05))
				prev_p = pt
				prev_valid = true

	if has_o4:
		var o4_mi := MeshInstance3D.new()
		o4_mi.name = "BoluDagi_O4_ConcreteBarriers"
		o4_mi.mesh = st_o4.commit()
		o4_mi.material_override = concrete_mat
		add_child(o4_mi)
		o4_mi.create_trimesh_collision()

	if has_d100:
		var d100_mi := MeshInstance3D.new()
		d100_mi.name = "BoluDagi_D100_ArmcoBarriers"
		d100_mi.mesh = st_d100.commit()
		d100_mi.material_override = armco_mat
		add_child(d100_mi)
		d100_mi.create_trimesh_collision()

	if not post_xforms.is_empty():
		var pmm := MultiMesh.new()
		pmm.transform_format = MultiMesh.TRANSFORM_3D
		pmm.instance_count = post_xforms.size()
		var pbox := BoxMesh.new()
		pbox.size = Vector3(0.10, 0.90, 0.10)
		pbox.material = post_mat
		pmm.mesh = pbox
		for i in range(post_xforms.size()):
			pmm.set_instance_transform(i, post_xforms[i])
		var pmi := MultiMeshInstance3D.new()
		pmi.name = "ArmcoPosts"
		pmi.multimesh = pmm
		add_child(pmi)

	if not refl_xforms.is_empty():
		var rmm := MultiMesh.new()
		rmm.transform_format = MultiMesh.TRANSFORM_3D
		rmm.instance_count = refl_xforms.size()
		var rbox := BoxMesh.new()
		rbox.size = Vector3(0.14, 0.24, 0.08)
		var rmat := StandardMaterial3D.new()
		rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		rmat.albedo_color = Color(1.0, 0.68, 0.18)
		rbox.material = rmat
		rmm.mesh = rbox
		for i in range(refl_xforms.size()):
			rmm.set_instance_transform(i, refl_xforms[i])
		var rmi := MultiMeshInstance3D.new()
		rmi.name = "RoadsideDelineators"
		rmi.multimesh = rmm
		add_child(rmi)

	print("[BoluDagiBuilder] Built road-generator edge barriers from %d Path3D edges (%d posts, %d reflectors)" % [edge_count, post_xforms.size(), refl_xforms.size()])


func _arrange_paddock_grid_on_road() -> void:
	## Park all spawned vehicles cleanly in a 2x2 grid INSIDE the D-100 asphalt lanes
	## (never straddling the Armco guardrails).
	await get_tree().physics_frame
	var vehicles := get_tree().get_nodes_in_group("vehicles")
	if vehicles.is_empty():
		return
	var grid_basis := Basis(Vector3.UP, _tp_d100_yaw)
	var fwd := -grid_basis.z
	var right := grid_basis.x
	var space := get_world_3d().direct_space_state
	# Single-file motorsport line dead center inside the 2-lane (7.0m) D-100 carriageway
	# Generous 11m spacing so cars never touch or clip each other!
	var slots: Array[Vector2] = [
		Vector2(0.0, 4.0),
		Vector2(0.0, -7.0),
		Vector2(0.0, -18.0),
		Vector2(0.0, -29.0),
	]
	for i in range(vehicles.size()):
		var v := vehicles[i] as Node3D
		if v == null:
			continue
		var sl: Vector2 = slots[i % slots.size()]
		var wp := _tp_d100_pos + right * sl.x + fwd * sl.y
		var q := PhysicsRayQueryParameters3D.create(wp + Vector3(0.0, 12.0, 0.0), wp + Vector3(0.0, -12.0, 0.0))
		var hit := space.intersect_ray(q)
		var ground_y := float(hit.position.y) if hit else _tp_d100_pos.y
		if v is RigidBody3D:
			var rb := v as RigidBody3D
			rb.linear_velocity = Vector3.ZERO
			rb.angular_velocity = Vector3.ZERO
		v.global_transform = Transform3D(grid_basis, Vector3(wp.x, ground_y + 0.90, wp.z))
	# Place the on-foot player cleanly behind the line on the right lane asphalt
	var player := get_parent().get_node_or_null("OnFootPlayer") as Node3D
	if player != null:
		var pp := _tp_d100_pos + right * 0.0 + fwd * -35.0
		var pq := PhysicsRayQueryParameters3D.create(pp + Vector3(0.0, 12.0, 0.0), pp + Vector3(0.0, -12.0, 0.0))
		var ph := space.intersect_ray(pq)
		var py := float(ph.position.y) if ph else _tp_d100_pos.y
		player.global_transform = Transform3D(grid_basis, Vector3(pp.x, py + 0.2, pp.z))


func _build_forest(terrain: Node) -> void:
	if terrain == null or _all_surface_pts_2d.is_empty():
		return
	var data = terrain.get("data")
	if data == null or data.get_region_count() == 0:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = 40750314

	var xforms: Array[Transform3D] = []
	var pt_count := _all_surface_pts_2d.size()
	var attempts := 0
	while xforms.size() < tree_count and attempts < tree_count * 6:
		attempts += 1
		var anchor := _all_surface_pts_2d[rng.randi() % pt_count]
		var ang := rng.randf() * TAU
		var dist := rng.randf_range(34.0, 220.0)
		var tx := anchor.x + cos(ang) * dist
		var tz := anchor.y + sin(ang) * dist
		var ty: float = data.get_height(Vector3(tx, 0.0, tz))
		if is_nan(ty) or ty < -20.0:
			continue
		var too_close := false
		var check_step := maxi(1, pt_count / 320)
		for k in range(0, pt_count, check_step):
			var rp := _all_surface_pts_2d[k]
			if rp.distance_squared_to(Vector2(tx, tz)) < 28.0 * 28.0:
				too_close = true
				break
		if too_close:
			continue
		var s := rng.randf_range(0.85, 1.85)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.9, 1.25), s))
		xforms.append(Transform3D(b, Vector3(tx, ty - 0.5, tz)))

	if xforms.is_empty():
		return

	var tmm := MultiMesh.new()
	tmm.transform_format = MultiMesh.TRANSFORM_3D
	tmm.instance_count = xforms.size()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 3.2
	cone.height = 11.5
	cone.radial_segments = 6
	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = Color(0.11, 0.24, 0.13)
	leaf_mat.roughness = 0.94
	cone.material = leaf_mat
	tmm.mesh = cone
	for i in range(xforms.size()):
		tmm.set_instance_transform(i, xforms[i])

	var tmi := MultiMeshInstance3D.new()
	tmi.name = "BoluPineForest"
	tmi.multimesh = tmm
	add_child(tmi)


func _build_quick_tp_hud() -> void:
	var cl := CanvasLayer.new()
	cl.layer = 5
	add_child(cl)

	var pc := PanelContainer.new()
	pc.position = Vector2(20, 128)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.08, 0.11, 0.72)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	pc.add_theme_stylebox_override("panel", sb)
	cl.add_child(pc)

	_tp_hud_label = Label.new()
	_tp_hud_label.text = "BOLU DAĞI 1:1 (Copernicus DEM + OSM)\n[1] D-100 Kaynaşlı  [2] O-4 Tünel  [3] D-100 Zirve"
	_tp_hud_label.add_theme_font_size_override("font_size", 12)
	_tp_hud_label.modulate = Color(0.88, 0.94, 0.98)
	pc.add_child(_tp_hud_label)
