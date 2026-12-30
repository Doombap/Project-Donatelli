class_name TsukubaTrackBuilder
extends Node3D

## Tsukuba Circuit — TC2000 (1:1 Scale, ~2,045 m) Track Props, Kerbs, Landmarks & Live Lap Timer.
## Builds:
##  - Start/Finish Gantry + Checkered Line + Live Lap/Sector Timer HUD
##  - Iconic Yellow/Black Dunlop Arch Bridge over Dunlop Corner
##  - Low-profile Red/White Apex Kerbs (with physics collider)
##  - Braking Distance Boards (150m / 100m / 50m) before heavy braking zones
##  - Pit Wall, Pit Garages, Main Grandstand & Outer Tire Barriers
##  - Raycast-guarded perimeter trees (guaranteed 0 trees on asphalt or runoff)

@export var terrain_path: NodePath = NodePath("../Terrain3D")
@export var road_container_path: NodePath = NodePath("../RoadManager/Road_Tsukuba")
@export var start_finish_z: float = 30.0
@export var start_finish_x: float = -145.0
@export var track_half_width_m: float = 6.8
@export var tree_count: int = 340
@export var road_clearance_m: float = 28.0

var _debug_tree_positions: PackedVector3Array = PackedVector3Array()
var _road_pts: PackedVector3Array = PackedVector3Array()
var _road_length_m: float = 0.0

# Live Lap Timer state
var _lap_hud_layer: CanvasLayer = null
var _lbl_lap: Label = null
var _lbl_cur: Label = null
var _lbl_last: Label = null
var _lbl_best: Label = null
var _lbl_sectors: Label = null

var _timing_started: bool = false
var _lap_number: int = 0
var _cur_lap_time: float = 0.0
var _last_lap_time: float = -1.0
var _best_lap_time: float = -1.0
var _sector_idx: int = 0
var _sector_start_time: float = 0.0
var _sector_times: Array[float] = [-1.0, -1.0, -1.0]
var _prev_car_pos: Vector3 = Vector3.ZERO
var _has_prev_pos: bool = false
var _last_car_id: int = 0
var _s1_gate_pos: Vector3 = Vector3.ZERO
var _s2_gate_pos: Vector3 = Vector3.ZERO


func _ready() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame

	var road_rc: Node = get_node_or_null(road_container_path)
	if road_rc == null:
		return

	_road_pts = _sample_road_centerline(road_rc, 28)
	if _road_pts.size() < 8:
		return

	_road_length_m = _compute_loop_length(_road_pts)

	# Determine Sector 1 (~33%) and Sector 2 (~68%) gate positions along centerline
	_s1_gate_pos = _road_pts[int(_road_pts.size() * 0.36)]
	_s2_gate_pos = _road_pts[int(_road_pts.size() * 0.72)]

	var sf_pos: Vector3 = _find_closest_point_on_loop(Vector3(start_finish_x, 5.0, start_finish_z))
	_build_start_finish_gantry(sf_pos)
	_build_pit_complex_and_grandstand(sf_pos)
	_build_dunlop_bridge(road_rc)
	_build_track_edge_lines()
	_build_apex_kerbs()
	_build_braking_boards(road_rc)
	_build_outer_barriers()
	_build_lap_timer_hud()

	var terrain: Node = get_node_or_null(terrain_path)
	if terrain != null:
		var data = terrain.get("data")
		if data != null and data.get_region_count() > 0:
			_build_perimeter_trees(data)


func _physics_process(delta: float) -> void:
	var car: Node3D = _find_active_player_car()
	if car == null:
		return

	var cid: int = car.get_instance_id()
	var pos: Vector3 = car.global_position
	if cid != _last_car_id:
		_last_car_id = cid
		_timing_started = false
		_lap_number = 0
		_cur_lap_time = 0.0
		_sector_start_time = 0.0
		_sector_idx = 0
		_sector_times = [-1.0, -1.0, -1.0]
		_prev_car_pos = pos
		_has_prev_pos = true
		_update_lap_hud()
		return
	if not _has_prev_pos:
		_prev_car_pos = pos
		_has_prev_pos = true
		return

	if _timing_started:
		_cur_lap_time += delta

	# Check Sector 1 gate
	if _timing_started and _sector_idx == 0:
		if Vector2(pos.x - _s1_gate_pos.x, pos.z - _s1_gate_pos.z).length() < 16.0:
			_sector_times[0] = _cur_lap_time - _sector_start_time
			_sector_start_time = _cur_lap_time
			_sector_idx = 1

	# Check Sector 2 gate
	if _timing_started and _sector_idx == 1:
		if Vector2(pos.x - _s2_gate_pos.x, pos.z - _s2_gate_pos.z).length() < 16.0:
			_sector_times[1] = _cur_lap_time - _sector_start_time
			_sector_start_time = _cur_lap_time
			_sector_idx = 2

	# Check Start/Finish line crossing (heading North = -Z, X near start_finish_x)
	var near_sf_x: bool = absf(pos.x - start_finish_x) < 15.0
	var crossed_north: bool = _prev_car_pos.z >= start_finish_z and pos.z < start_finish_z
	if near_sf_x and crossed_north:
		if not _timing_started:
			_timing_started = true
			_lap_number = 1
			_cur_lap_time = 0.0
			_sector_start_time = 0.0
			_sector_idx = 0
			_sector_times = [-1.0, -1.0, -1.0]
		elif _cur_lap_time > 25.0:
			_sector_times[2] = _cur_lap_time - _sector_start_time
			_last_lap_time = _cur_lap_time
			if _best_lap_time < 0.0 or _last_lap_time < _best_lap_time:
				_best_lap_time = _last_lap_time
			_lap_number += 1
			_cur_lap_time = 0.0
			_sector_start_time = 0.0
			_sector_idx = 0

	_prev_car_pos = pos
	_update_lap_hud()


func _find_active_player_car() -> Node3D:
	var vehicles: Array[Node] = get_tree().get_nodes_in_group("vehicles")
	for v: Node in vehicles:
		if v is Node3D and bool(v.get("is_player_controlled")):
			return v as Node3D
	# Fallback: check parent MainGame active_vehicle
	var parent_node: Node = get_parent()
	if parent_node != null:
		var active_v = parent_node.get("active_vehicle")
		if active_v is Node3D:
			return active_v as Node3D
	return null


func _sample_road_centerline(road_rc: Node, seg_steps: int) -> PackedVector3Array:
	var rps: Array[Node3D] = []
	for ch: Node in road_rc.get_children():
		if ch is Node3D and ch.name.begins_with("TP_"):
			rps.append(ch as Node3D)
	rps.sort_custom(func(a: Node3D, b: Node3D) -> bool: return String(a.name) < String(b.name))

	var out: PackedVector3Array = PackedVector3Array()
	var n: int = rps.size()
	if n < 2:
		return out

	for i: int in range(n):
		var a: Node3D = rps[i]
		var b: Node3D = rps[(i + 1) % n]
		var p0: Vector3 = a.global_position
		var p3: Vector3 = b.global_position
		var a_next_mag: float = float(a.get("next_mag"))
		var b_prior_mag: float = float(b.get("prior_mag"))
		var p1: Vector3 = p0 + a.global_transform.basis.z * a_next_mag
		var p2: Vector3 = p3 - b.global_transform.basis.z * b_prior_mag
		for s: int in range(seg_steps):
			var t: float = float(s) / float(seg_steps)
			out.append(_cubic_bezier(p0, p1, p2, p3, t))
	return out


func _cubic_bezier(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u: float = 1.0 - t
	return (u * u * u) * p0 + (3.0 * u * u * t) * p1 + (3.0 * u * t * t) * p2 + (t * t * t) * p3


func _compute_loop_length(pts: PackedVector3Array) -> float:
	var total: float = 0.0
	var n: int = pts.size()
	for i: int in range(n):
		total += pts[i].distance_to(pts[(i + 1) % n])
	return total


func _find_closest_point_on_loop(target: Vector3) -> Vector3:
	var best_pt: Vector3 = target
	var best_d2: float = 1e18
	for p: Vector3 in _road_pts:
		var dx: float = p.x - target.x
		var dz: float = p.z - target.z
		var d2: float = dx * dx + dz * dz
		if d2 < best_d2:
			best_d2 = d2
			best_pt = p
	return best_pt


func _build_start_finish_gantry(sf_pos: Vector3) -> void:
	var root: Node3D = Node3D.new()
	root.name = "StartFinishGantry"
	root.position = Vector3(start_finish_x, sf_pos.y, start_finish_z)
	add_child(root)

	var mat_steel: StandardMaterial3D = _make_mat(Color(0.85, 0.87, 0.90), 0.35, 0.6)
	var mat_red: StandardMaterial3D = _make_mat(Color(0.82, 0.12, 0.12), 0.45, 0.1)
	var mat_white: StandardMaterial3D = _make_mat(Color(0.95, 0.95, 0.95), 0.65, 0.0)
	var mat_black: StandardMaterial3D = _make_mat(Color(0.08, 0.08, 0.09), 0.75, 0.0)

	# Left & right gantry pillars
	var span_half: float = track_half_width_m + 2.2
	for side: float in [-1.0, 1.0]:
		_add_box(root, Vector3(0.7, 7.2, 0.7), Vector3(side * span_half, 3.6, 0.0), mat_steel)

	# Overhead bridge beam + red Tsukuba header board
	_add_box(root, Vector3(span_half * 2.0 + 1.2, 1.3, 1.1), Vector3(0.0, 6.8, 0.0), mat_red)
	_add_box(root, Vector3(span_half * 2.0 + 1.3, 0.22, 1.15), Vector3(0.0, 7.55, 0.0), mat_white)

	# Starting lights (5 red pods)
	var mat_light: StandardMaterial3D = _make_mat(Color(0.95, 0.15, 0.1), 0.2, 0.0)
	mat_light.emission_enabled = true
	mat_light.emission = Color(0.95, 0.12, 0.08)
	mat_light.emission_energy_multiplier = 1.6
	for k: int in range(-2, 3):
		_add_box(root, Vector3(0.55, 0.55, 0.35), Vector3(float(k) * 1.4, 5.85, 0.45), mat_black)
		_add_box(root, Vector3(0.32, 0.32, 0.12), Vector3(float(k) * 1.4, 5.85, 0.64), mat_light)

	# 3D Checkered Start/Finish line strip on asphalt
	var sq_size: float = 0.85
	var cols: int = int((track_half_width_m * 2.0) / sq_size)
	for r: int in range(2):
		for c: int in range(cols):
			var is_white: bool = ((r + c) % 2) == 0
			var x_off: float = -track_half_width_m + (float(c) + 0.5) * sq_size
			var z_off: float = (float(r) - 0.5) * sq_size
			_add_box(
				root,
				Vector3(sq_size, 0.02, sq_size),
				Vector3(x_off, 0.03, z_off),
				mat_white if is_white else mat_black
			)


func _build_pit_complex_and_grandstand(sf_pos: Vector3) -> void:
	var root: Node3D = Node3D.new()
	root.name = "PitComplex"
	root.position = Vector3(start_finish_x, sf_pos.y, start_finish_z)
	add_child(root)

	var mat_wall: StandardMaterial3D = _make_mat(Color(0.84, 0.84, 0.82), 0.82, 0.0)
	var mat_wall_red: StandardMaterial3D = _make_mat(Color(0.76, 0.14, 0.14), 0.72, 0.0)
	var mat_garage: StandardMaterial3D = _make_mat(Color(0.72, 0.74, 0.77), 0.75, 0.05)
	var mat_roof: StandardMaterial3D = _make_mat(Color(0.24, 0.28, 0.34), 0.6, 0.2)
	var mat_door: StandardMaterial3D = _make_mat(Color(0.16, 0.18, 0.21), 0.65, 0.15)
	var mat_stand: StandardMaterial3D = _make_mat(Color(0.62, 0.65, 0.68), 0.8, 0.0)
	var mat_seat_blue: StandardMaterial3D = _make_mat(Color(0.14, 0.34, 0.66), 0.65, 0.0)

	# Concrete Pit Wall on inside (+X) of Main Straight with collision
	_add_static_box(root, Vector3(0.55, 1.1, 145.0), Vector3(track_half_width_m + 3.2, 0.55, -15.0), mat_wall)
	_add_box(root, Vector3(0.60, 0.22, 145.0), Vector3(track_half_width_m + 3.2, 1.0, -15.0), mat_wall_red)

	# Pit Garages (8 bays) behind pit lane on +X side
	var garage_x: float = track_half_width_m + 18.5
	_add_static_box(root, Vector3(11.0, 5.4, 96.0), Vector3(garage_x, 2.7, -15.0), mat_garage)
	_add_box(root, Vector3(13.5, 0.6, 98.0), Vector3(garage_x - 0.8, 5.65, -15.0), mat_roof)
	for bay: int in range(8):
		var bz: float = -55.0 + float(bay) * 11.4
		_add_box(root, Vector3(0.2, 3.6, 6.2), Vector3(garage_x - 5.55, 1.8, bz), mat_door)

	# Control Tower at Start/Finish
	_add_static_box(root, Vector3(8.5, 11.5, 12.0), Vector3(garage_x - 1.0, 5.75, 4.0), mat_wall)
	_add_box(root, Vector3(9.0, 2.4, 12.5), Vector3(garage_x - 1.0, 9.5, 4.0), mat_door)

	# Main Grandstand on outside (-X) of Main Straight
	var stand_x: float = -(track_half_width_m + 15.5)
	_add_static_box(root, Vector3(0.6, 1.1, 145.0), Vector3(-(track_half_width_m + 4.5), 0.55, -15.0), mat_wall)
	for tier: int in range(5):
		var tx: float = stand_x - float(tier) * 1.6
		var ty: float = 1.2 + float(tier) * 1.15
		_add_box(root, Vector3(1.5, 0.9, 86.0), Vector3(tx, ty, -10.0), mat_stand)
		_add_box(root, Vector3(0.9, 0.35, 84.0), Vector3(tx + 0.25, ty + 0.55, -10.0), mat_seat_blue)
	# Grandstand canopy
	_add_box(root, Vector3(10.5, 0.45, 88.0), Vector3(stand_x - 3.2, 9.2, -10.0), mat_roof)


func _build_dunlop_bridge(road_rc: Node) -> void:
	# Iconic Yellow & Black Tire-Shaped Dunlop Arch Bridge over Dunlop Corner (near TP_09)
	var tp09: Node3D = road_rc.get_node_or_null("TP_09") as Node3D
	if tp09 == null:
		return

	var bridge_pos: Vector3 = tp09.global_position
	var fwd: Vector3 = tp09.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.01:
		fwd = Vector3(-1.0, 0.0, 0.5)
	fwd = fwd.normalized()

	var root: Node3D = Node3D.new()
	root.name = "DunlopArchBridge"
	root.position = bridge_pos
	root.basis = Basis.looking_at(fwd, Vector3.UP)
	add_child(root)

	var mat_yellow: StandardMaterial3D = _make_mat(Color(0.96, 0.78, 0.04), 0.42, 0.05)
	var mat_tire_black: StandardMaterial3D = _make_mat(Color(0.09, 0.09, 0.10), 0.85, 0.0)
	var mat_steel: StandardMaterial3D = _make_mat(Color(0.75, 0.77, 0.80), 0.45, 0.5)

	var span_half: float = track_half_width_m + 3.2
	# Arch support towers
	for side: float in [-1.0, 1.0]:
		_add_static_box(root, Vector3(1.6, 5.8, 3.6), Vector3(side * span_half, 2.9, 0.0), mat_steel)

	# Segmented semicircular tire arch spanning over the track
	var arch_segs: int = 12
	var arch_r: float = span_half
	for i: int in range(arch_segs):
		var a0: float = PI * (float(i) / float(arch_segs))
		var a1: float = PI * (float(i + 1) / float(arch_segs))
		var amid: float = 0.5 * (a0 + a1)
		var seg_len: float = arch_r * (a1 - a0) * 1.08
		var cx: float = cos(amid) * arch_r
		var cy: float = 4.2 + sin(amid) * 5.2

		var seg_node: Node3D = Node3D.new()
		seg_node.position = Vector3(cx, cy, 0.0)
		seg_node.rotation.z = amid - PI * 0.5
		root.add_child(seg_node)

		# Yellow outer Dunlop band + Black rubber tire sidewall/tread
		_add_box(seg_node, Vector3(seg_len, 1.65, 3.2), Vector3.ZERO, mat_yellow)
		_add_box(seg_node, Vector3(seg_len * 0.96, 0.45, 3.45), Vector3(0.0, 0.88, 0.0), mat_tire_black)
		_add_box(seg_node, Vector3(seg_len * 0.96, 0.35, 3.45), Vector3(0.0, -0.82, 0.0), mat_tire_black)


func _build_apex_kerbs() -> void:
	# Place red/white alternating kerb blocks along high-curvature corner insides
	var red_xforms: Array[Transform3D] = []
	var white_xforms: Array[Transform3D] = []
	var kerb_body: StaticBody3D = StaticBody3D.new()
	kerb_body.name = "ApexKerbsCollision"
	kerb_body.set_meta("surface_id", "kerb")
	add_child(kerb_body)

	var n: int = _road_pts.size()
	var toggle: int = 0
	var accum: float = 0.0

	for i: int in range(n):
		var p_prev: Vector3 = _road_pts[(i - 2 + n) % n]
		var p_cur: Vector3 = _road_pts[i]
		var p_next: Vector3 = _road_pts[(i + 2) % n]

		var v1: Vector3 = (p_cur - p_prev)
		v1.y = 0.0
		var v2: Vector3 = (p_next - p_cur)
		v2.y = 0.0
		var len1: float = v1.length()
		var len2: float = v2.length()
		if len1 < 0.2 or len2 < 0.2:
			continue

		var d1: Vector3 = v1 / len1
		var d2: Vector3 = v2 / len2
		var cross_y: float = d1.x * d2.z - d1.z * d2.x # >0 = right turn, <0 = left turn
		var curvature: float = absf(cross_y) / maxf(0.5 * (len1 + len2), 1.0)

		# Only place kerbs where track curves meaningfully (R < ~110 m)
		if curvature < 0.0085:
			accum = 0.0
			continue

		var seg_step: float = _road_pts[i].distance_to(_road_pts[(i + 1) % n])
		accum += seg_step
		if accum < 1.8:
			continue
		accum = 0.0

		var fwd: Vector3 = (d1 + d2).normalized()
		var right: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)
		# Inside of turn: if cross_y > 0 (right turn), inside is +right; if < 0 (left turn), inside is -right
		var inside_sign: float = 1.0 if cross_y > 0.0 else -1.0
		var kerb_pos: Vector3 = p_cur + right * (inside_sign * (track_half_width_m + 0.35)) + Vector3(0.0, 0.03, 0.0)
		var xform: Transform3D = Transform3D(Basis.looking_at(fwd, Vector3.UP), kerb_pos)

		if (toggle % 2) == 0:
			red_xforms.append(xform)
		else:
			white_xforms.append(xform)
		toggle += 1

		# Low bevel collision shape (height 0.055 m — smooth to ride over)
		var cs: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(1.15, 0.055, 1.85)
		cs.shape = box
		cs.transform = xform
		kerb_body.add_child(cs)

	var kerb_mesh: BoxMesh = BoxMesh.new()
	kerb_mesh.size = Vector3(1.15, 0.06, 1.85)
	_add_multimesh("ApexKerbsRed", kerb_mesh, _make_mat(Color(0.84, 0.12, 0.12), 0.72, 0.0), red_xforms)
	_add_multimesh("ApexKerbsWhite", kerb_mesh, _make_mat(Color(0.94, 0.94, 0.92), 0.72, 0.0), white_xforms)


func _build_braking_boards(road_rc: Node) -> void:
	# Place 150m / 100m / 50m marker boards before Turn 1 (TP_02), 1st Hairpin (TP_07), and 2nd Hairpin (TP_12)
	var zones: Array[Dictionary] = [
		{"node": "TP_02", "side": -1.0}, # Turn 1 braking on left outside
		{"node": "TP_07", "side": -1.0}, # 1st Hairpin braking on left outside
		{"node": "TP_12", "side": -1.0}, # 2nd Hairpin braking on left outside
	]

	var mat_post: StandardMaterial3D = _make_mat(Color(0.25, 0.25, 0.27), 0.6, 0.3)
	var mat_150: StandardMaterial3D = _make_mat(Color(0.95, 0.95, 0.95), 0.55, 0.0)
	var mat_100: StandardMaterial3D = _make_mat(Color(0.96, 0.80, 0.08), 0.55, 0.0)
	var mat_50: StandardMaterial3D = _make_mat(Color(0.88, 0.16, 0.14), 0.55, 0.0)
	var mats: Array[StandardMaterial3D] = [mat_150, mat_100, mat_50]
	var dists: Array[float] = [135.0, 90.0, 45.0]

	var root: Node3D = Node3D.new()
	root.name = "BrakingBoards"
	add_child(root)

	for z: Dictionary in zones:
		var tp: Node3D = road_rc.get_node_or_null(str(z["node"])) as Node3D
		if tp == null:
			continue
		var side: float = float(z["side"])
		var tp_idx: int = _find_closest_index(tp.global_position)
		var n: int = _road_pts.size()
		for k: int in range(3):
			var target_back: float = dists[k]
			var walked: float = 0.0
			var idx: int = tp_idx
			while walked < target_back:
				var prev_idx: int = (idx - 1 + n) % n
				walked += _road_pts[idx].distance_to(_road_pts[prev_idx])
				idx = prev_idx
			var p: Vector3 = _road_pts[idx]
			var p_next: Vector3 = _road_pts[(idx + 1) % n]
			var fwd: Vector3 = (p_next - p)
			fwd.y = 0.0
			if fwd.length_squared() < 0.01:
				continue
			fwd = fwd.normalized()
			var right: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)
			var board_pos: Vector3 = p + right * (side * (track_half_width_m + 3.2))

			var bnode: Node3D = Node3D.new()
			bnode.position = board_pos
			bnode.basis = Basis.looking_at(fwd, Vector3.UP)
			root.add_child(bnode)

			_add_box(bnode, Vector3(0.08, 1.3, 0.08), Vector3(0.0, 0.65, 0.0), mat_post)
			_add_box(bnode, Vector3(1.1, 0.72, 0.08), Vector3(0.0, 1.35, 0.0), mats[k])


func _build_track_edge_lines() -> void:
	# Crisp white FIA racing track-limit edge lines on both sides of the entire circuit
	var line_xforms: Array[Transform3D] = []
	var n: int = _road_pts.size()
	var line_offset: float = track_half_width_m - 0.55

	for i: int in range(n):
		var a: Vector3 = _road_pts[i]
		var b: Vector3 = _road_pts[(i + 1) % n]
		var seg: Vector3 = b - a
		seg.y = 0.0
		var seg_len: float = seg.length()
		if seg_len < 0.2:
			continue
		var fwd: Vector3 = seg / seg_len
		var right: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)
		var mid: Vector3 = 0.5 * (a + b)
		var basis: Basis = Basis.looking_at(fwd, Vector3.UP).scaled(Vector3(1.0, 1.0, seg_len * 1.04))

		for side: float in [-1.0, 1.0]:
			var pos: Vector3 = mid + right * (side * line_offset) + Vector3(0.0, 0.025, 0.0)
			line_xforms.append(Transform3D(basis, pos))

	if line_xforms.is_empty():
		return
	var line_mesh: BoxMesh = BoxMesh.new()
	line_mesh.size = Vector3(0.18, 0.015, 1.0)
	_add_multimesh("TrackEdgeWhiteLines", line_mesh, _make_mat(Color(0.93, 0.94, 0.95), 0.72, 0.0), line_xforms)


func _build_outer_barriers() -> void:
	# Real-world Tsukuba TC2000 perimeter Armco guardrails + tire barrier stacks with physics collision.
	var rail_xforms: Array[Transform3D] = []
	var post_xforms: Array[Transform3D] = []
	var tire_red_xforms: Array[Transform3D] = []
	var tire_white_xforms: Array[Transform3D] = []

	var barrier_body: StaticBody3D = StaticBody3D.new()
	barrier_body.name = "PerimeterBarriersCollision"
	barrier_body.set_meta("surface_id", "metal")
	add_child(barrier_body)

	var n: int = _road_pts.size()
	var accum_outer: float = 0.0
	var accum_inner: float = 0.0
	var tire_toggle: int = 0

	for i: int in range(n):
		var p_prev: Vector3 = _road_pts[(i - 2 + n) % n]
		var p_cur: Vector3 = _road_pts[i]
		var p_next: Vector3 = _road_pts[(i + 2) % n]
		var v1: Vector3 = p_cur - p_prev
		v1.y = 0.0
		var v2: Vector3 = p_next - p_cur
		v2.y = 0.0
		if v1.length() < 0.2 or v2.length() < 0.2:
			continue
		var d1: Vector3 = v1.normalized()
		var d2: Vector3 = v2.normalized()
		var cross_y: float = d1.x * d2.z - d1.z * d2.x
		var curv: float = absf(cross_y) / maxf(0.5 * (v1.length() + v2.length()), 1.0)
		var seg_step: float = p_cur.distance_to(_road_pts[(i + 1) % n])

		var fwd: Vector3 = (d1 + d2).normalized()
		var right: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)

		# Skip Main Straight where Pit Wall (+X) and Grandstand Wall (-X) already exist
		var on_main_straight: bool = absf(p_cur.x - start_finish_x) < 22.0 and p_cur.z > -105.0 and p_cur.z < 120.0

		# Outer continuous Armco guardrail (placed further back in high-curvature gravel runoff zones)
		accum_outer += seg_step
		if not on_main_straight and accum_outer >= 5.2:
			accum_outer = 0.0
			var outside_dist: float = track_half_width_m + (16.5 if curv > 0.008 else 9.5)
			# Left side of clockwise loop is ALWAYS the outside perimeter (-right)
			var bar_pos: Vector3 = p_cur - right * outside_dist
			var basis: Basis = Basis.looking_at(fwd, Vector3.UP)
			rail_xforms.append(Transform3D(basis, bar_pos + Vector3(0.0, 0.72, 0.0)))
			post_xforms.append(Transform3D(basis, bar_pos + Vector3(0.0, 0.45, 0.0)))

			var cs: CollisionShape3D = CollisionShape3D.new()
			var box: BoxShape3D = BoxShape3D.new()
			box.size = Vector3(0.55, 1.15, 5.4)
			cs.shape = box
			cs.transform = Transform3D(basis, bar_pos + Vector3(0.0, 0.58, 0.0))
			barrier_body.add_child(cs)

			# Tire wall stack in front of guardrail on heavy braking / high-speed outside corners
			if curv > 0.0072:
				var tire_pos: Vector3 = p_cur - right * (outside_dist - 1.15) + Vector3(0.0, 0.58, 0.0)
				if (tire_toggle % 2) == 0:
					tire_red_xforms.append(Transform3D(basis, tire_pos))
				else:
					tire_white_xforms.append(Transform3D(basis, tire_pos))
				tire_toggle += 1

		# Inner Armco guardrail separating the infield (skips Main Straight pit lane)
		accum_inner += seg_step
		if not on_main_straight and accum_inner >= 6.0:
			accum_inner = 0.0
			var inside_dist: float = track_half_width_m + 6.8
			var in_pos: Vector3 = p_cur + right * inside_dist
			var in_basis: Basis = Basis.looking_at(fwd, Vector3.UP)
			rail_xforms.append(Transform3D(in_basis, in_pos + Vector3(0.0, 0.68, 0.0)))
			post_xforms.append(Transform3D(in_basis, in_pos + Vector3(0.0, 0.42, 0.0)))

			var cs_in: CollisionShape3D = CollisionShape3D.new()
			var box_in: BoxShape3D = BoxShape3D.new()
			box_in.size = Vector3(0.45, 1.05, 6.2)
			cs_in.shape = box_in
			cs_in.transform = Transform3D(in_basis, in_pos + Vector3(0.0, 0.52, 0.0))
			barrier_body.add_child(cs_in)

	var rail_mesh: BoxMesh = BoxMesh.new()
	rail_mesh.size = Vector3(0.24, 0.46, 5.6)
	_add_multimesh("ArmcoGuardrails", rail_mesh, _make_mat(Color(0.76, 0.78, 0.80), 0.42, 0.55), rail_xforms)

	var post_mesh: BoxMesh = BoxMesh.new()
	post_mesh.size = Vector3(0.18, 0.95, 0.18)
	_add_multimesh("ArmcoPosts", post_mesh, _make_mat(Color(0.38, 0.40, 0.43), 0.6, 0.5), post_xforms)

	var tire_mesh: BoxMesh = BoxMesh.new()
	tire_mesh.size = Vector3(0.85, 1.05, 4.6)
	_add_multimesh("OuterTireBarriersRed", tire_mesh, _make_mat(Color(0.82, 0.14, 0.14), 0.82, 0.0), tire_red_xforms)
	_add_multimesh("OuterTireBarriersWhite", tire_mesh, _make_mat(Color(0.92, 0.92, 0.90), 0.82, 0.0), tire_white_xforms)


func _build_perimeter_trees(data: Variant) -> void:
	# Japanese cedar/pine perimeter trees, strictly outside track + gravel runoff, raycast-guarded!
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20002045

	var trunk_xforms: Array[Transform3D] = []
	var crown1_xforms: Array[Transform3D] = []
	var crown2_xforms: Array[Transform3D] = []
	_debug_tree_positions.clear()

	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var attempts: int = 0
	var max_attempts: int = tree_count * 20

	while trunk_xforms.size() < tree_count and attempts < max_attempts:
		attempts += 1
		var rx: float = rng.randf_range(-440.0, 440.0)
		var rz: float = rng.randf_range(-440.0, 440.0)

		# Keep pit complex & main grandstand clear
		if rx > -185.0 and rx < -95.0 and rz > -85.0 and rz < 95.0:
			continue

		var min_d2: float = _min_dist_sq_to_road(rx, rz)
		if min_d2 < road_clearance_m * road_clearance_m:
			continue
		if min_d2 > 220.0 * 220.0:
			continue

		var h: float = float(data.get_height(Vector3(rx, 0.0, rz)))
		if is_nan(h) or h < 1.0 or h > 45.0:
			continue

		var hx: float = float(data.get_height(Vector3(rx + 2.0, 0.0, rz)))
		var hz: float = float(data.get_height(Vector3(rx, 0.0, rz + 2.0)))
		if is_nan(hx) or is_nan(hz):
			continue
		var slope: float = maxf(absf(hx - h), absf(hz - h)) * 0.5
		if slope > 0.45:
			continue

		# 5-point physics raycast cross to guarantee ZERO trees on asphalt/kerbs/buildings
		var hits_road_or_prop: bool = false
		var offsets: Array[Vector2] = [
			Vector2(0.0, 0.0),
			Vector2(4.0, 0.0),
			Vector2(-4.0, 0.0),
			Vector2(0.0, 4.0),
			Vector2(0.0, -4.0),
		]
		for off: Vector2 in offsets:
			var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
				Vector3(rx + off.x, h + 20.0, rz + off.y),
				Vector3(rx + off.x, h - 10.0, rz + off.y)
			)
			var hit: Dictionary = space_state.intersect_ray(q)
			if not hit.is_empty():
				var col: Object = hit.get("collider")
				if col is Node:
					var cpath: String = str((col as Node).get_path()).to_lower()
					if "road" in cpath or "kerb" in cpath or "pit" in cpath or "dunlop" in cpath:
						hits_road_or_prop = true
						break
		if hits_road_or_prop:
			continue

		var sc: float = rng.randf_range(0.85, 1.55)
		var yaw: float = rng.randf_range(0.0, TAU)
		var rot: Basis = Basis(Vector3.UP, yaw)
		var base_pos: Vector3 = Vector3(rx, h - 0.2, rz)
		_debug_tree_positions.append(base_pos)

		trunk_xforms.append(Transform3D(rot.scaled(Vector3(sc, sc, sc)), base_pos + Vector3(0.0, 1.8 * sc, 0.0)))
		crown1_xforms.append(Transform3D(rot.scaled(Vector3(sc, sc, sc)), base_pos + Vector3(0.0, 5.2 * sc, 0.0)))
		crown2_xforms.append(Transform3D(rot.scaled(Vector3(sc * 0.8, sc * 0.85, sc * 0.8)), base_pos + Vector3(0.0, 8.2 * sc, 0.0)))

	if trunk_xforms.is_empty():
		return

	var trunk_mesh: CylinderMesh = CylinderMesh.new()
	trunk_mesh.top_radius = 0.20
	trunk_mesh.bottom_radius = 0.34
	trunk_mesh.height = 3.8
	trunk_mesh.radial_segments = 6

	var crown_mesh: CylinderMesh = CylinderMesh.new()
	crown_mesh.top_radius = 0.05
	crown_mesh.bottom_radius = 2.4
	crown_mesh.height = 5.4
	crown_mesh.radial_segments = 7

	_add_multimesh("TsukubaTreeTrunks", trunk_mesh, _make_mat(Color(0.28, 0.19, 0.12), 0.92, 0.0), trunk_xforms)
	_add_multimesh("TsukubaTreeCrownsLow", crown_mesh, _make_mat(Color(0.11, 0.28, 0.14), 0.88, 0.0), crown1_xforms)
	_add_multimesh("TsukubaTreeCrownsTop", crown_mesh, _make_mat(Color(0.15, 0.34, 0.17), 0.86, 0.0), crown2_xforms)


func _build_lap_timer_hud() -> void:
	_lap_hud_layer = CanvasLayer.new()
	_lap_hud_layer.name = "TsukubaLapTimerHUD"
	_lap_hud_layer.layer = 12
	add_child(_lap_hud_layer)

	var panel: PanelContainer = PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	# Place top-center so Lap Timer never overlaps top-right [F3] DebugTelemetryOverlay
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.offset_left = -130.0
	panel.offset_right = 130.0
	panel.offset_top = 14.0
	panel.offset_bottom = 148.0

	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.09, 0.82)
	sb.border_color = Color(0.85, 0.16, 0.16, 0.9)
	sb.border_width_left = 3
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.corner_radius_top_left = 6
	sb.corner_radius_top_right = 6
	sb.corner_radius_bottom_left = 6
	sb.corner_radius_bottom_right = 6
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", sb)
	_lap_hud_layer.add_child(panel)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	panel.add_child(vbox)

	var title: Label = Label.new()
	title.text = "TSUKUBA TC2000 (%.0f m)" % _road_length_m
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(0.96, 0.78, 0.12))
	vbox.add_child(title)

	_lbl_lap = Label.new()
	_lbl_lap.text = "LAP 0  |  Cross Start/Finish"
	_lbl_lap.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_lbl_lap)

	_lbl_cur = Label.new()
	_lbl_cur.text = "CUR:   --:--.---"
	_lbl_cur.add_theme_font_size_override("font_size", 16)
	_lbl_cur.add_theme_color_override("font_color", Color(0.98, 0.98, 0.98))
	vbox.add_child(_lbl_cur)

	_lbl_last = Label.new()
	_lbl_last.text = "LAST:  --:--.---"
	_lbl_last.add_theme_font_size_override("font_size", 12)
	_lbl_last.add_theme_color_override("font_color", Color(0.75, 0.80, 0.85))
	vbox.add_child(_lbl_last)

	_lbl_best = Label.new()
	_lbl_best.text = "BEST:  --:--.---"
	_lbl_best.add_theme_font_size_override("font_size", 12)
	_lbl_best.add_theme_color_override("font_color", Color(0.78, 0.48, 0.98))
	vbox.add_child(_lbl_best)

	_lbl_sectors = Label.new()
	_lbl_sectors.text = "S1 --.-  |  S2 --.-  |  S3 --.-"
	_lbl_sectors.add_theme_font_size_override("font_size", 11)
	_lbl_sectors.add_theme_color_override("font_color", Color(0.60, 0.88, 0.65))
	vbox.add_child(_lbl_sectors)


func _update_lap_hud() -> void:
	if _lbl_cur == null:
		return
	if _timing_started:
		_lbl_lap.text = "LAP %d" % _lap_number
		_lbl_cur.text = "CUR:   %s" % _fmt_time(_cur_lap_time)
	if _last_lap_time > 0.0:
		_lbl_last.text = "LAST:  %s" % _fmt_time(_last_lap_time)
	if _best_lap_time > 0.0:
		_lbl_best.text = "BEST:  %s" % _fmt_time(_best_lap_time)

	var s1: String = ("%.1f" % _sector_times[0]) if _sector_times[0] > 0.0 else "--.-"
	var s2: String = ("%.1f" % _sector_times[1]) if _sector_times[1] > 0.0 else "--.-"
	var s3: String = ("%.1f" % _sector_times[2]) if _sector_times[2] > 0.0 else "--.-"
	_lbl_sectors.text = "S1 %s  |  S2 %s  |  S3 %s" % [s1, s2, s3]


func _fmt_time(sec: float) -> String:
	var mins: int = int(sec / 60.0)
	var rem: float = sec - float(mins) * 60.0
	return "%d:%06.3f" % [mins, rem]


func _find_closest_index(target: Vector3) -> int:
	var best_i: int = 0
	var best_d2: float = 1e18
	for i: int in range(_road_pts.size()):
		var dx: float = _road_pts[i].x - target.x
		var dz: float = _road_pts[i].z - target.z
		var d2: float = dx * dx + dz * dz
		if d2 < best_d2:
			best_d2 = d2
			best_i = i
	return best_i


func _min_dist_sq_to_road(x: float, z: float) -> float:
	var best: float = 1e18
	for p: Vector3 in _road_pts:
		var dx: float = p.x - x
		var dz: float = p.z - z
		var d2: float = dx * dx + dz * dz
		if d2 < best:
			best = d2
	return best


func _make_mat(col: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


func _add_box(parent: Node3D, sz: Vector3, pos: Vector3, mat: Material) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	var bm: BoxMesh = BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)


func _add_static_box(parent: Node3D, sz: Vector3, pos: Vector3, mat: Material) -> void:
	var sb: StaticBody3D = StaticBody3D.new()
	sb.position = pos
	parent.add_child(sb)
	var mi: MeshInstance3D = MeshInstance3D.new()
	var bm: BoxMesh = BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	sb.add_child(mi)
	var cs: CollisionShape3D = CollisionShape3D.new()
	var bs: BoxShape3D = BoxShape3D.new()
	bs.size = sz
	cs.shape = bs
	sb.add_child(cs)


func _add_multimesh(node_name: String, mesh: Mesh, mat: Material, xforms: Array[Transform3D]) -> void:
	if xforms.is_empty():
		return
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i: int in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)
