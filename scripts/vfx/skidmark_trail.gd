class_name SkidmarkTrail
extends MeshInstance3D

## Lightweight Ring-Buffer Tire Skidmark Renderer (max MAX_QUADS = 400 quads per car).
## Tracks up to 4 wheels; builds zero allocations during idle frames and smoothly
## overwrites oldest marks in place without leaking memory or bloating FPS.

const MAX_QUADS := 400
const MIN_SEG_DIST := 0.45
const MAX_SEG_DIST := 6.5

var _verts: PackedVector3Array = PackedVector3Array()
var _colors: PackedColorArray = PackedColorArray()
var _normals: PackedVector3Array = PackedVector3Array()
var _array_mesh: ArrayMesh = null
var _head: int = 0
var _active_count: int = 0
var _dirty: bool = false

# Per-wheel ribbon continuity state
var _prev_has: Array[bool] = [false, false, false, false]
var _prev_left: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _prev_right: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _prev_center: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _prev_alpha: Array[float] = [0.0, 0.0, 0.0, 0.0]


func _ready() -> void:
	_ensure_init()


func _ensure_init() -> void:
	if _array_mesh != null:
		return
	top_level = true
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_verts.resize(MAX_QUADS * 6)
	_colors.resize(MAX_QUADS * 6)
	_normals.resize(MAX_QUADS * 6)
	_normals.fill(Vector3.UP)
	_colors.fill(Color(0.04, 0.04, 0.045, 0.0))

	_array_mesh = ArrayMesh.new()
	mesh = _array_mesh

	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	mat.roughness = 0.94
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material_override = mat


func clear_marks() -> void:
	_head = 0
	_active_count = 0
	for i in range(4):
		_prev_has[i] = false
	if _array_mesh != null:
		_array_mesh.clear_surfaces()
	_dirty = false


func update_wheels(wheels: Array[VehicleWheel], speed_mps: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var n := mini(wheels.size(), 4)
	for i in range(n):
		var w := wheels[i]
		var util := w.last_tire_output.grip_utilization
		var sr := absf(w.last_tire_output.slip_ratio)
		var should_draw := w.is_grounded and speed_mps > 2.0 and (util > 0.85 or sr > 0.22)
		if not should_draw:
			_prev_has[i] = false
			continue

		var slip_strength := clampf(maxf((util - 0.85) * 1.45, (sr - 0.22) * 1.8), 0.0, 1.0)
		var alpha := clampf(slip_strength * 0.72, 0.08, 0.74)
		if w.current_surface != null and w.current_surface.surface_id in ["dirt", "gravel"]:
			alpha *= 0.65

		var nrm := w.contact_normal.normalized() if w.contact_normal.length_squared() > 0.1 else Vector3.UP
		var right := w.global_transform.basis.x
		right = (right - nrm * right.dot(nrm)).normalized()
		if right.length_squared() < 0.1:
			right = Vector3.RIGHT
		var half_w := clampf(w.width * 0.44, 0.08, 0.18)
		var base_pos := w.contact_point + nrm * 0.025
		var cur_l := base_pos - right * half_w
		var cur_r := base_pos + right * half_w

		if not _prev_has[i]:
			_prev_has[i] = true
			_prev_left[i] = cur_l
			_prev_right[i] = cur_r
			_prev_center[i] = base_pos
			_prev_alpha[i] = alpha
			continue

		var dist := _prev_center[i].distance_to(base_pos)
		if dist < MIN_SEG_DIST:
			continue
		if dist > MAX_SEG_DIST:
			_prev_left[i] = cur_l
			_prev_right[i] = cur_r
			_prev_center[i] = base_pos
			_prev_alpha[i] = alpha
			continue

		var base_tint := Color(0.18, 0.14, 0.10) if (w.current_surface != null and w.current_surface.surface_id in ["dirt", "gravel"]) else Color(0.035, 0.035, 0.04)
		var c0 := Color(base_tint.r, base_tint.g, base_tint.b, _prev_alpha[i])
		var c1 := Color(base_tint.r, base_tint.g, base_tint.b, alpha)
		_push_quad(_prev_left[i], _prev_right[i], cur_l, cur_r, nrm, c0, c1)

		_prev_left[i] = cur_l
		_prev_right[i] = cur_r
		_prev_center[i] = base_pos
		_prev_alpha[i] = alpha

	if _dirty:
		_commit_mesh()


func _push_quad(pl: Vector3, pr: Vector3, cl: Vector3, cr: Vector3, nrm: Vector3, c0: Color, c1: Color) -> void:
	_ensure_init()
	var idx := _head * 6
	_verts[idx] = pl
	_verts[idx + 1] = pr
	_verts[idx + 2] = cr
	_verts[idx + 3] = pl
	_verts[idx + 4] = cr
	_verts[idx + 5] = cl

	_colors[idx] = c0
	_colors[idx + 1] = c0
	_colors[idx + 2] = c1
	_colors[idx + 3] = c0
	_colors[idx + 4] = c1
	_colors[idx + 5] = c1

	for k in range(6):
		_normals[idx + k] = nrm

	_head = (_head + 1) % MAX_QUADS
	_active_count = mini(_active_count + 1, MAX_QUADS)
	_dirty = true


func _commit_mesh() -> void:
	_dirty = false
	if _active_count <= 0:
		return
	var vert_count := _active_count * 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _verts.slice(0, vert_count)
	arrays[Mesh.ARRAY_NORMAL] = _normals.slice(0, vert_count)
	arrays[Mesh.ARRAY_COLOR] = _colors.slice(0, vert_count)
	_array_mesh.clear_surfaces()
	_array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
