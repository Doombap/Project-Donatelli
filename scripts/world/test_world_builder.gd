class_name TestWorldBuilder
extends Node3D

## Expanded High-Performance Test World (~2.5x linear size / ~6x drivable area):
## - 1,600m x 1,800m drivable arena with perimeter barriers
## - 1,100m (1.1 km) High-Speed Straight with batched MultiMesh distance poles
## - Wide Drift & Handbrake Arena (figure-8 drift islands + wide hairpins)
## - Skidpad (20m / 35m / 50m radius rings)
## - Slalom, Suspension Bump Strip & 4 Multi-Surface Pads (wet, dirt, gravel, ice)
## - Zero CSG overhead: native Jolt StaticBody3D + MultiMeshInstance3D batching

const TEX_BASE := "res://assets/textures/kenney_prototypeTextures/PNG/"


func _ready() -> void:
	_build_environment()
	_build_base_arena()
	_build_skidpad()
	_build_high_speed_straight()
	_build_drift_and_handbrake_arena()
	_build_multi_surface_pads()
	_build_suspension_bump_strip()
	_build_slalom_and_handling()
	_build_reference_circuit()


func _make_proto_mat(folder: String, file_name: String, tint: Color = Color.WHITE, roughness: float = 0.82, uv_scale: float = 0.25) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	var path := TEX_BASE + folder + "/" + file_name
	if ResourceLoader.exists(path):
		mat.albedo_texture = load(path)
	mat.albedo_color = tint
	mat.roughness = roughness
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * uv_scale
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return mat


func _add_surface_box(
	parent: Node3D,
	box_name: String,
	pos: Vector3,
	size: Vector3,
	mat: Material,
	surface_id: String = "dry_asphalt",
	rot_deg: Vector3 = Vector3.ZERO,
	cast_shadow: bool = false
) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = box_name
	body.position = pos
	body.rotation_degrees = rot_deg
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta("surface_id", surface_id)

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)

	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	if not cast_shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)

	parent.add_child(body)
	return body


func _add_multimesh(parent: Node3D, mm_name: String, mesh: Mesh, mat: Material, transforms: Array[Transform3D], cast_shadow: bool = false) -> void:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = mm_name
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
	mmi.multimesh = mm
	mmi.material_override = mat
	if not cast_shadow:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)


func _add_sign(parent: Node3D, text: String, pos: Vector3, rot_y_deg: float = 0.0) -> void:
	var lbl := Label3D.new()
	lbl.text = text
	lbl.position = pos
	lbl.rotation_degrees.y = rot_y_deg
	lbl.font_size = 76
	lbl.outline_size = 12
	lbl.modulate = Color(1.0, 0.96, 0.85)
	parent.add_child(lbl)


func _build_environment() -> void:
	var env_node := WorldEnvironment.new()
	env_node.name = "WorldEnvironment"
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.18, 0.36, 0.65)
	sky_mat.sky_horizon_color = Color(0.68, 0.78, 0.88)
	sky_mat.ground_bottom_color = Color(0.14, 0.16, 0.18)
	sky_mat.ground_horizon_color = Color(0.55, 0.62, 0.68)
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.70
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.78, 0.85)
	env.fog_density = 0.00055
	env.ssao_enabled = true
	env.ssao_radius = 0.65
	env.ssao_intensity = 1.1
	env.glow_enabled = true
	env.glow_intensity = 0.22
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.05
	env_node.environment = env
	add_child(env_node)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42.0, -35.0, 0.0)
	sun.light_energy = 1.45
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 120.0
	sun.directional_shadow_fade_start = 0.80
	add_child(sun)


func _build_base_arena() -> void:
	var arena := Node3D.new()
	arena.name = "Arena"
	add_child(arena)

	# 1,600m x 1,800m expanded proving ground (~6x previous playable area)
	var asphalt_mat := _make_proto_mat("Dark", "texture_01.png", Color(0.92, 0.92, 0.94), 0.86, 0.16)
	_add_surface_box(arena, "MainFloor", Vector3(0.0, -2.0, -350.0), Vector3(1600.0, 4.0, 1800.0), asphalt_mat, "dry_asphalt", Vector3.ZERO, false)

	var wall_mat := _make_proto_mat("Light", "texture_02.png", Color(0.85, 0.85, 0.88), 0.7, 0.30)
	_add_surface_box(arena, "WallNorth", Vector3(0.0, 2.0, -1250.0), Vector3(1600.0, 4.0, 3.0), wall_mat)
	_add_surface_box(arena, "WallSouth", Vector3(0.0, 2.0, 550.0), Vector3(1600.0, 4.0, 3.0), wall_mat)
	_add_surface_box(arena, "WallWest", Vector3(-800.0, 2.0, -350.0), Vector3(3.0, 4.0, 1800.0), wall_mat)
	_add_surface_box(arena, "WallEast", Vector3(800.0, 2.0, -350.0), Vector3(3.0, 4.0, 1800.0), wall_mat)

	# Sweeping high-speed perimeter road markers (wide corners connecting straight -> drift arena -> skidpad)
	var loop_mat := StandardMaterial3D.new()
	loop_mat.albedo_color = Color(0.95, 0.95, 0.95)
	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(0.45, 0.02, 7.0)
	var loop_xforms: Array[Transform3D] = []
	# Big oval/sweeper ring around radius X=520m, Z=680m centered at (0, -380)
	var segs := 96
	for i in range(segs):
		var a := (float(i) / float(segs)) * TAU
		var px := cos(a) * 520.0
		var pz := -380.0 + sin(a) * 680.0
		var tx := -sin(a) * 520.0
		var tz := cos(a) * 680.0
		var yaw := atan2(tx, tz)
		loop_xforms.append(Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)), Vector3(px, 0.03, pz)))
	_add_multimesh(arena, "PerimeterSweepLoopMM", dash_mesh, loop_mat, loop_xforms, false)

	_add_sign(arena, "PROJECT DONATELLI — EXPANDED PROVING GROUND (1.6 x 1.8 KM)\n[F] Enter/Exit  |  [Space] Handbrake  |  [C] Camera  |  [F3] Telemetry  |  [ESC] Online", Vector3(0.0, 4.8, -16.0))


func _build_skidpad() -> void:
	var skid := Node3D.new()
	skid.name = "Skidpad"
	skid.position = Vector3(-130.0, 0.0, -70.0)
	add_child(skid)

	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(1.0, 0.72, 0.15)
	ring_mat.roughness = 0.6
	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(1.8, 0.02, 0.4)

	var transforms: Array[Transform3D] = []
	for r in [20.0, 40.0, 65.0]:
		var segs := 44
		for i in range(segs):
			var a := (float(i) / float(segs)) * TAU
			var pos := Vector3(cos(a) * float(r), 0.015, sin(a) * float(r))
			var basis := Basis.from_euler(Vector3(0.0, -a + PI * 0.5, 0.0))
			transforms.append(Transform3D(basis, pos))
	_add_multimesh(skid, "SkidpadRingsMM", dash_mesh, ring_mat, transforms, false)

	_add_surface_box(skid, "CenterPylon", Vector3(0.0, 2.0, 0.0), Vector3(1.4, 4.0, 1.4), ring_mat, "dry_asphalt", Vector3.ZERO, true)
	_add_sign(skid, "SKIDPAD (R = 20m / 40m / 65m)", Vector3(0.0, 5.2, 0.0))


func _build_high_speed_straight() -> void:
	var straight := Node3D.new()
	straight.name = "HighSpeedStraight"
	straight.position = Vector3(110.0, 0.0, 180.0)
	add_child(straight)

	# 1,100m (1.1 km) straight runway for full 250+ km/h top-speed runs
	var runway_mat := _make_proto_mat("Dark", "texture_04.png", Color(0.75, 0.77, 0.82), 0.84, 0.22)
	_add_surface_box(straight, "Runway", Vector3(0.0, 0.01, -550.0), Vector3(24.0, 0.04, 1100.0), runway_mat, "dry_asphalt")

	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(1.0, 0.45, 0.08)
	pole_mat.roughness = 0.5
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.14
	pole_mesh.bottom_radius = 0.14
	pole_mesh.height = 3.2
	pole_mesh.radial_segments = 8

	var dash_mat := StandardMaterial3D.new()
	dash_mat.albedo_color = Color(0.95, 0.95, 0.95)
	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(0.30, 0.02, 6.0)

	var pole_xforms: Array[Transform3D] = []
	var dash_xforms: Array[Transform3D] = []
	for dist in range(0, 1100, 25):
		var z := -float(dist)
		pole_xforms.append(Transform3D(Basis.IDENTITY, Vector3(-13.5, 1.6, z)))
		pole_xforms.append(Transform3D(Basis.IDENTITY, Vector3(13.5, 1.6, z)))
		dash_xforms.append(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.04, z)))
		if dist > 0 and dist % 200 == 0:
			_add_sign(straight, "%dm" % dist, Vector3(15.5, 3.8, z), -25.0)

	_add_multimesh(straight, "DistancePolesMM", pole_mesh, pole_mat, pole_xforms, false)
	_add_multimesh(straight, "CenterDashesMM", dash_mesh, dash_mat, dash_xforms, false)
	_add_sign(straight, "HIGH-SPEED STRAIGHT (1.1 KM)", Vector3(0.0, 4.4, 8.0))


func _build_drift_and_handbrake_arena() -> void:
	# Wide open drift / handbrake gymkhana zone with figure-8 islands and wide hairpin kerbs
	var drift := Node3D.new()
	drift.name = "DriftHandbrakeArena"
	drift.position = Vector3(-280.0, 0.0, -420.0)
	add_child(drift)

	var pad_mat := _make_proto_mat("Dark", "texture_03.png", Color(0.82, 0.84, 0.88), 0.80, 0.20)
	_add_surface_box(drift, "DriftPad", Vector3(0.0, 0.015, 0.0), Vector3(280.0, 0.04, 240.0), pad_mat, "dry_asphalt")

	var kerb_mat := _make_proto_mat("Red", "texture_01.png", Color(0.95, 0.24, 0.20), 0.72, 0.5)
	var island_mat := StandardMaterial3D.new()
	island_mat.albedo_color = Color(1.0, 0.55, 0.10)

	# Two figure-8 drift islands spaced 95m apart for continuous handbrake transitions
	for side in [-48.0, 48.0]:
		_add_surface_box(drift, "DriftIsland_%d" % int(side), Vector3(side, 0.25, 0.0), Vector3(12.0, 0.5, 12.0), island_mat, "kerb", Vector3.ZERO, true)

	# Hairpin apex kerbs at north and south ends
	_add_surface_box(drift, "HairpinNorth", Vector3(0.0, 0.06, -95.0), Vector3(55.0, 0.14, 3.0), kerb_mat, "kerb")
	_add_surface_box(drift, "HairpinSouth", Vector3(0.0, 0.06, 95.0), Vector3(55.0, 0.14, 3.0), kerb_mat, "kerb")

	# Batched drift clipping-point cones
	var cone_mesh := CylinderMesh.new()
	cone_mesh.top_radius = 0.05
	cone_mesh.bottom_radius = 0.40
	cone_mesh.height = 0.95
	cone_mesh.radial_segments = 10
	var cone_xforms: Array[Transform3D] = []
	for cx in [-110.0, -55.0, 0.0, 55.0, 110.0]:
		cone_xforms.append(Transform3D(Basis.IDENTITY, Vector3(cx, 0.475, -75.0)))
		cone_xforms.append(Transform3D(Basis.IDENTITY, Vector3(cx, 0.475, 75.0)))
	_add_multimesh(drift, "DriftConesMM", cone_mesh, island_mat, cone_xforms, false)

	_add_sign(drift, "DRIFT & HANDBRAKE ARENA (FIGURE-8 + HAIRPINS)", Vector3(0.0, 4.8, 122.0))


func _build_multi_surface_pads() -> void:
	var pads := Node3D.new()
	pads.name = "MultiSurfacePads"
	pads.position = Vector3(-42.0, 0.0, -240.0)
	add_child(pads)

	var defs := [
		{"id": "wet_asphalt", "label": "WET ASPHALT", "folder": "Dark", "tex": "texture_05.png", "tint": Color(0.45, 0.58, 0.72), "rough": 0.18},
		{"id": "dirt", "label": "DIRT (RALLY)", "folder": "Orange", "tex": "texture_03.png", "tint": Color(0.55, 0.38, 0.24), "rough": 0.95},
		{"id": "gravel", "label": "GRAVEL (RALLY)", "folder": "Light", "tex": "texture_04.png", "tint": Color(0.62, 0.60, 0.56), "rough": 0.98},
		{"id": "ice", "label": "ICE", "folder": "Light", "tex": "texture_01.png", "tint": Color(0.76, 0.92, 1.0), "rough": 0.08},
	]

	for i in range(defs.size()):
		var d: Dictionary = defs[i]
		var x_off := float(i) * 38.0
		var mat := _make_proto_mat(d["folder"], d["tex"], d["tint"], d["rough"], 0.22)
		_add_surface_box(pads, "Pad_" + d["id"], Vector3(x_off, 0.02, 0.0), Vector3(32.0, 0.06, 140.0), mat, d["id"])
		_add_sign(pads, d["label"], Vector3(x_off, 3.2, 74.0))


func _build_suspension_bump_strip() -> void:
	var strip := Node3D.new()
	strip.name = "SuspensionBumpStrip"
	strip.position = Vector3(28.0, 0.0, -60.0)
	add_child(strip)

	var kerb_mat := _make_proto_mat("Red", "texture_02.png", Color(0.95, 0.28, 0.22), 0.75, 0.6)
	var bump_mat := _make_proto_mat("Orange", "texture_04.png", Color(0.95, 0.72, 0.18), 0.70, 0.5)

	for i in range(12):
		_add_surface_box(strip, "Washboard_%d" % i, Vector3(0.0, 0.05, -float(i) * 2.4), Vector3(8.0, 0.12, 0.75), kerb_mat, "kerb")

	for i in range(3):
		_add_surface_box(strip, "SpeedBump_%d" % i, Vector3(0.0, 0.09, -38.0 - float(i) * 9.0), Vector3(8.0, 0.20, 1.4), bump_mat, "kerb")

	var ramp_mat := _make_proto_mat("Green", "texture_02.png", Color(0.32, 0.78, 0.45), 0.78, 0.35)
	_add_surface_box(strip, "RampUp", Vector3(0.0, 0.55, -78.0), Vector3(8.0, 0.3, 12.0), ramp_mat, "dry_asphalt", Vector3(9.5, 0.0, 0.0))
	_add_surface_box(strip, "RampTable", Vector3(0.0, 1.50, -90.0), Vector3(8.0, 0.3, 12.0), ramp_mat, "dry_asphalt")
	_add_surface_box(strip, "RampDown", Vector3(0.0, 0.55, -102.0), Vector3(8.0, 0.3, 12.0), ramp_mat, "dry_asphalt", Vector3(-9.5, 0.0, 0.0))

	_add_sign(strip, "SUSPENSION & BUMP STRIP", Vector3(0.0, 3.2, 6.0))


func _build_reference_circuit() -> void:
	## Realistic 12m-wide reference handling loop ahead of the paddock:
	## edge lines, dashed centerline, low-profile red/white apex kerbs, braking boards, cones & speed poles.
	var circuit := Node3D.new()
	circuit.name = "ReferenceHandlingCircuit"
	add_child(circuit)

	var white_mat := StandardMaterial3D.new()
	white_mat.albedo_color = Color(0.95, 0.96, 0.98)
	white_mat.roughness = 0.72

	var red_mat := StandardMaterial3D.new()
	red_mat.albedo_color = Color(0.88, 0.16, 0.14)
	red_mat.roughness = 0.72

	var cone_mat := StandardMaterial3D.new()
	cone_mat.albedo_color = Color(1.0, 0.42, 0.06)
	cone_mat.roughness = 0.55

	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.82, 0.85, 0.90)
	pole_mat.roughness = 0.5

	# Closed reference loop waypoints (X, Z) clear of spawn (0, 0)
	var pts: Array[Vector2] = [
		Vector2(50.0, -70.0),
		Vector2(180.0, -70.0),   # Main braking straight
		Vector2(235.0, -105.0),  # T1 fast right sweeper
		Vector2(245.0, -195.0),
		Vector2(195.0, -245.0),  # T2 90° corner
		Vector2(125.0, -245.0),
		Vector2(105.0, -295.0),  # T3 chicane entry
		Vector2(55.0, -325.0),   # T4 tight hairpin
		Vector2(10.0, -280.0),
		Vector2(10.0, -130.0),   # Back straight toward paddock
		Vector2(25.0, -85.0),
	]

	var edge_xforms: Array[Transform3D] = []
	var dash_xforms: Array[Transform3D] = []
	var pole_xforms: Array[Transform3D] = []
	var cone_xforms: Array[Transform3D] = []
	var half_w := 6.0 # 12m wide realistic road

	for i in range(pts.size()):
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		var dir := (b - a)
		var seg_len := dir.length()
		var fwd := dir / maxf(seg_len, 0.01)
		var right := Vector2(-fwd.y, fwd.x)
		var yaw := atan2(-fwd.x, -fwd.y)

		var steps := maxi(int(seg_len / 8.0), 1)
		for s in range(steps):
			var t := (float(s) + 0.5) / float(steps)
			var p := a.lerp(b, t)
			var basis := Basis(Vector3.UP, yaw)

			# Left & right white edge strips
			edge_xforms.append(Transform3D(basis, Vector3(p.x - right.x * half_w, 0.012, p.y - right.y * half_w)))
			edge_xforms.append(Transform3D(basis, Vector3(p.x + right.x * half_w, 0.012, p.y + right.y * half_w)))

			# Centerline dashes every other step
			if s % 2 == 0:
				dash_xforms.append(Transform3D(basis, Vector3(p.x, 0.014, p.y)))

			# Roadside speed-reference poles every ~16m
			if s % 2 == 0:
				pole_xforms.append(Transform3D(Basis.IDENTITY, Vector3(p.x + right.x * (half_w + 2.2), 1.0, p.y + right.y * (half_w + 2.2))))
				pole_xforms.append(Transform3D(Basis.IDENTITY, Vector3(p.x - right.x * (half_w + 2.2), 1.0, p.y - right.y * (half_w + 2.2))))

		# Painted apex kerb + orange apex cone at every corner waypoint
		for k in range(5):
			var kp := a + fwd * (float(k - 2) * 1.8)
			var km := red_mat if (k % 2 == 0) else white_mat
			_add_surface_box(circuit, "Kerb_%d_%d" % [i, k], Vector3(kp.x - right.x * (half_w - 0.55), 0.015, kp.y - right.y * (half_w - 0.55)), Vector3(1.1, 0.03, 1.8), km, "kerb", Vector3(0.0, rad_to_deg(yaw), 0.0), false)
		cone_xforms.append(Transform3D(Basis.IDENTITY, Vector3(a.x - right.x * (half_w + 0.6), 0.32, a.y - right.y * (half_w + 0.6))))

	var edge_mesh := BoxMesh.new()
	edge_mesh.size = Vector3(0.28, 0.02, 8.2)
	_add_multimesh(circuit, "CircuitEdgeLines", edge_mesh, white_mat, edge_xforms, false)

	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(0.22, 0.02, 3.6)
	_add_multimesh(circuit, "CircuitCenterDashes", dash_mesh, white_mat, dash_xforms, false)

	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.07
	pole_mesh.bottom_radius = 0.07
	pole_mesh.height = 2.0
	_add_multimesh(circuit, "CircuitSpeedPoles", pole_mesh, pole_mat, pole_xforms, false)

	var cone_mesh := CylinderMesh.new()
	cone_mesh.top_radius = 0.06
	cone_mesh.bottom_radius = 0.22
	cone_mesh.height = 0.64
	_add_multimesh(circuit, "CircuitApexCones", cone_mesh, cone_mat, cone_xforms, false)

	# Braking distance markers approaching T1 along the main straight (Z = -70)
	_add_sign(circuit, "CIRCUIT ->", Vector3(32.0, 3.0, -70.0), -90.0)
	_add_sign(circuit, "150m", Vector3(85.0, 2.4, -79.0), -90.0)
	_add_sign(circuit, "100m", Vector3(120.0, 2.4, -79.0), -90.0)
	_add_sign(circuit, "50m", Vector3(155.0, 2.4, -79.0), -90.0)


func _build_slalom_and_handling() -> void:
	var slalom := Node3D.new()
	slalom.name = "SlalomAndHandling"
	slalom.position = Vector3(-24.0, 0.0, -40.0)
	add_child(slalom)

	var cone_mat := StandardMaterial3D.new()
	cone_mat.albedo_color = Color(1.0, 0.40, 0.06)
	var cone_mesh := CylinderMesh.new()
	cone_mesh.top_radius = 0.04
	cone_mesh.bottom_radius = 0.35
	cone_mesh.height = 0.85
	cone_mesh.radial_segments = 10

	var cone_xforms: Array[Transform3D] = []
	for i in range(10):
		cone_xforms.append(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.425, -float(i) * 16.0)))
	_add_multimesh(slalom, "SlalomConesMM", cone_mesh, cone_mat, cone_xforms, false)

	var kerb_mat := _make_proto_mat("Red", "texture_01.png", Color(0.92, 0.22, 0.22), 0.75, 0.5)
	for i in range(4):
		var side := -1.0 if i % 2 == 0 else 1.0
		_add_surface_box(slalom, "ApexKerb_%d" % i, Vector3(side * 7.5, 0.05, -16.0 - float(i) * 32.0), Vector3(1.6, 0.12, 12.0), kerb_mat, "kerb")

	_add_sign(slalom, "SLALOM & KERB COURSE", Vector3(0.0, 3.2, 8.0))
