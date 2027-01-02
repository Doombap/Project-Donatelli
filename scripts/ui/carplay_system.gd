class_name CarPlaySystem
extends Node

## Orchestrates Project Donatelli CarPlay:
## - Safely loads Rust `CarPlayBridgeNode` via ClassDB (zero crash if DLL absent)
## - Renders `CarPlayScreenUI` into a single 854x480 SubViewport
## - Mounts the 3D `carplay_unit.glb` flush onto each vehicle's center console
## - Provides a toggleable [F7] Floating CarPlay Tablet window with full mouse interaction
## - Auto-pauses window capture & SubViewport rendering when outside COCKPIT & floating closed (0% GPU/CPU)

enum FloatMode { CLOSED, CENTERED, LEFT_FLOAT }

const CarPlayScreenUIScript := preload("res://scripts/ui/carplay_screen_ui.gd")
const CabinRadialMenuScript := preload("res://scripts/ui/cabin_radial_menu.gd")
const CARPLAY_GLB_PATH := "res://assets/props/carplay_unit.glb"
const MOUNT_CFG_PATH := "res://data/carplay_mounts.json"
const USER_MOUNT_CFG_PATH := "user://carplay_mounts.json"
const CAPTURE_W := 1280
const CAPTURE_H := 720
const CAPTURE_FPS := 30

var float_mode: FloatMode = FloatMode.CLOSED
var floating_open: bool = false

var _bridge: Node = null
var _bridge_available: bool = false
var _subviewport: SubViewport
var _screen_ui: Control
var _radial_menu: Node

var _floating_layer: CanvasLayer
var _floating_panel: PanelContainer
var _floating_display: TextureRect
var _resize_handle: Control

var _dragging: bool = false
var _drag_offset: Vector2 = Vector2.ZERO
var _resizing: bool = false
var _resize_start_mouse: Vector2 = Vector2.ZERO
var _resize_start_size: Vector2 = Vector2.ZERO
var _left_float_pos: Vector2 = Vector2(20.0, 140.0)
var _left_float_size: Vector2 = Vector2(460.0, 286.0)
var _has_custom_left_rect: bool = false
var _tel_accum: float = 0.0

var _active_vehicle: VehicleController = null
var _in_vehicle: bool = false
var _is_cockpit: bool = true
var _mounted_units: Dictionary = {} ## vehicle_instance_id -> Node3D
var _mount_states: Dictionary = {} ## vehicle_instance_id -> {pos, rot, scale, frameless}
var _mount_editor_layer: CanvasLayer = null
var _mount_editor_panel: PanelContainer = null
var _mount_editor_open: bool = false
var _mount_syncing: bool = false
var _editor_cam: Camera3D = null
var _prev_cam: Camera3D = null
var _editor_cam_yaw: float = 0.0
var _editor_cam_pitch: float = 0.0
var _editor_cam_rmb: bool = false
var _prev_vehicle_controlled: bool = false
var _mount_mode_btn: Button = null
var _mount_sliders: Dictionary = {}
var _mount_val_lbls: Dictionary = {}
var _mount_status_lbl: Label = null
var _stock_tuning_cache: Dictionary = {} ## vehicle_id -> Dictionary of original defaults
var _carplay_scene: PackedScene = null
var _screen_mat: StandardMaterial3D = null

# Cached versions to avoid unnecessary Godot allocations every frame
var _last_state_ver: int = -1
var _last_thumb_ver: int = -1
var _clock_accum: float = 0.0
var _video_img: Image = null
var _video_tex: ImageTexture = null
var _was_paused: bool = false
var _prev_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED
var _capture_cooldown_until_ms: int = 0


func _ready() -> void:
	# 1. Safely instantiate Rust GDExtension CarPlayBridgeNode
	if ClassDB.class_exists(&"CarPlayBridgeNode"):
		_bridge = ClassDB.instantiate(&"CarPlayBridgeNode")
		if _bridge != null:
			_bridge.name = "CarPlayBridgeNode"
			add_child(_bridge)
			_bridge_available = true

	# 2. Shared 854x480 SubViewport for both 3D console tablet & [F7] Floating Window
	_subviewport = SubViewport.new()
	_subviewport.name = "CarPlaySubViewport"
	_subviewport.size = Vector2i(CarPlayScreenUIScript.VIEW_W, CarPlayScreenUIScript.VIEW_H)
	_subviewport.transparent_bg = false
	_subviewport.gui_disable_input = false
	_subviewport.snap_2d_transforms_to_pixel = true
	_subviewport.snap_2d_vertices_to_pixel = true
	_subviewport.msaa_2d = Viewport.MSAA_2X
	_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_subviewport)

	_screen_ui = CarPlayScreenUIScript.new()
	_screen_ui.name = "CarPlayScreenUI"
	_subviewport.add_child(_screen_ui)
	_screen_ui.set_bridge_available(_bridge_available)
	_screen_ui.update_clock()

	_screen_ui.play_pause_requested.connect(_on_play_pause)
	_screen_ui.next_requested.connect(_on_next)
	_screen_ui.prev_requested.connect(_on_prev)
	_screen_ui.seek_requested.connect(_on_seek)
	_screen_ui.refresh_windows_requested.connect(_on_refresh_windows)
	_screen_ui.start_capture_requested.connect(_on_start_capture)
	_screen_ui.stop_capture_requested.connect(_on_stop_capture)
	_screen_ui.close_floating_requested.connect(func(): set_floating_open(false))
	_screen_ui.tuning_changed.connect(_on_tuning_changed)
	_screen_ui.tuning_reset_requested.connect(_on_tuning_reset)

	# 3. Shared emissive material for the 3D `CarPlay_Screen` mesh
	_screen_mat = StandardMaterial3D.new()
	_screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_screen_mat.albedo_texture = _subviewport.get_texture()
	_screen_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_screen_mat.roughness = 0.12

	if ResourceLoader.exists(CARPLAY_GLB_PATH):
		_carplay_scene = load(CARPLAY_GLB_PATH) as PackedScene

	# 4. Build [F7] Floating CarPlay Tablet overlay, [F8] Placement Editor & [Tab / D-Pad Up] Radial Cockpit Menu
	_build_floating_overlay()
	_build_mount_editor()
	_radial_menu = CabinRadialMenuScript.new()
	_radial_menu.name = "CabinRadialMenu"
	add_child(_radial_menu)
	_radial_menu.command_selected.connect(exec_cabin_command)
	_radial_menu.radial_state_changed.connect(func(is_open: bool):
		if _active_vehicle != null and is_instance_valid(_active_vehicle) and _active_vehicle.camera_rig != null:
			_active_vehicle.camera_rig.set("camera_locked", is_open or _mount_editor_open)
	)
	_on_refresh_windows()


func mount_on_vehicle(vehicle: VehicleController, force_rebuild: bool = false) -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		return
	var vid := vehicle.get_instance_id()
	if not force_rebuild and _mounted_units.has(vid) and is_instance_valid(_mounted_units[vid]):
		return
	if _mounted_units.has(vid) and is_instance_valid(_mounted_units[vid]):
		(_mounted_units[vid] as Node).queue_free()
		_mounted_units.erase(vid)

	var cfg := vehicle.config
	var vid_id := cfg.id if cfg != null else ""
	var m_state: Dictionary = _mount_states[vid] if (force_rebuild and _mount_states.has(vid)) else _load_saved_mount(vid_id, _get_default_mount(cfg))
	var frameless: bool = bool(m_state.get("frameless", false))

	var unit: Node3D = null
	if frameless or _carplay_scene == null:
		unit = _build_frameless_screen_node()
	else:
		unit = _carplay_scene.instantiate() as Node3D
		if unit == null:
			return
		_bind_screen_material(unit)
	unit.name = "CarPlayUnit3D"
	unit.position = m_state["pos"] as Vector3
	unit.rotation_degrees = m_state["rot"] as Vector3
	unit.scale = m_state["scale"] as Vector3

	vehicle.add_child(unit)
	_mounted_units[vid] = unit
	_mount_states[vid] = m_state


func _build_frameless_screen_node() -> Node3D:
	var root_n := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.name = "CarPlay_Screen"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.24, 0.135)
	mi.mesh = quad
	mi.material_override = _screen_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root_n.add_child(mi)
	return root_n


func _get_default_mount(cfg: VehicleConfig) -> Dictionary:
	var vid_id := cfg.id if cfg != null else ""
	var dash := cfg.dashboard_offset if cfg != null else Vector3(0.0, 0.75, -0.32)
	var is_rhd := cfg.is_rhd if cfg != null else true
	if "tucson" in vid_id:
		return {
			"frameless": true,
			"pos": Vector3(-0.025, 0.992, -0.575),
			"rot": Vector3(-4.0, -4.0, 0.0),
			"scale": Vector3(1.12, 0.86, 1.0),
		}
	elif "supra" in vid_id:
		return {
			"frameless": true,
			"pos": Vector3(0.0, dash.y - 0.035, dash.z + 0.035),
			"rot": Vector3(-8.0, -10.0, 0.0),
			"scale": Vector3(0.86, 0.72, 1.0),
		}
	elif "impreza" in vid_id:
		return {
			"frameless": false,
			"pos": Vector3(0.028, 0.684, -0.626),
			"rot": Vector3(-15.0, 1.0, 0.0),
			"scale": Vector3(0.83, 0.86, 0.80),
		}
	elif "civic" in vid_id:
		return {
			"frameless": false,
			"pos": Vector3(0.07, dash.y - 0.11, dash.z + 0.04),
			"rot": Vector3(-10.0, 14.0, 0.0),
			"scale": Vector3(0.76, 0.76, 0.76),
		}
	return {
		"frameless": false,
		"pos": Vector3(0.0, dash.y - 0.08, dash.z + 0.05),
		"rot": Vector3(-10.0, 12.0 if is_rhd else -12.0, 0.0),
		"scale": Vector3(0.80, 0.80, 0.80),
	}


func _load_saved_mount(vid_id: String, def_m: Dictionary) -> Dictionary:
	var out: Dictionary = def_m.duplicate()
	if vid_id == "":
		return out
	for cfg_path: String in [USER_MOUNT_CFG_PATH, MOUNT_CFG_PATH]:
		if not FileAccess.file_exists(cfg_path):
			continue
		var txt := FileAccess.get_file_as_string(cfg_path)
		var parsed = JSON.parse_string(txt)
		if typeof(parsed) == TYPE_DICTIONARY and (parsed as Dictionary).has(vid_id):
			var d: Dictionary = (parsed as Dictionary)[vid_id]
			out["frameless"] = bool(d.get("frameless", out["frameless"]))
			var p: Array = d.get("pos", [])
			var r: Array = d.get("rot", [])
			var s: Array = d.get("scale", [])
			if p.size() == 3:
				out["pos"] = Vector3(float(p[0]), float(p[1]), float(p[2]))
			if r.size() == 3:
				out["rot"] = Vector3(float(r[0]), float(r[1]), float(r[2]))
			if s.size() == 3:
				out["scale"] = Vector3(float(s[0]), float(s[1]), float(s[2]))
			return out
	return out


func _save_mount(vid_id: String, m: Dictionary) -> void:
	var all_data: Dictionary = {}
	for src_path: String in [MOUNT_CFG_PATH, USER_MOUNT_CFG_PATH]:
		if FileAccess.file_exists(src_path):
			var parsed = JSON.parse_string(FileAccess.get_file_as_string(src_path))
			if typeof(parsed) == TYPE_DICTIONARY:
				for k in (parsed as Dictionary).keys():
					all_data[k] = (parsed as Dictionary)[k]
	var p: Vector3 = m["pos"]
	var r: Vector3 = m["rot"]
	var s: Vector3 = m["scale"]
	all_data[vid_id] = {
		"frameless": bool(m["frameless"]),
		"pos": [snappedf(p.x, 0.001), snappedf(p.y, 0.001), snappedf(p.z, 0.001)],
		"rot": [snappedf(r.x, 0.1), snappedf(r.y, 0.1), snappedf(r.z, 0.1)],
		"scale": [snappedf(s.x, 0.01), snappedf(s.y, 0.01), snappedf(s.z, 0.01)],
	}
	var payload := JSON.stringify(all_data, "  ")
	# Always save to writable user:// so exported builds persist cleanly
	var uf := FileAccess.open(USER_MOUNT_CFG_PATH, FileAccess.WRITE)
	if uf != null:
		uf.store_string(payload)
		uf.close()
	# In editor/dev builds, also update res://data/carplay_mounts.json if writable
	if OS.has_feature("editor"):
		var f := FileAccess.open(MOUNT_CFG_PATH, FileAccess.WRITE)
		if f != null:
			f.store_string(payload)
			f.close()


func _delete_saved_mount(vid_id: String) -> void:
	for cfg_path: String in [USER_MOUNT_CFG_PATH, MOUNT_CFG_PATH]:
		if cfg_path == MOUNT_CFG_PATH and not OS.has_feature("editor"):
			continue
		if not FileAccess.file_exists(cfg_path):
			continue
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(cfg_path))
		if typeof(parsed) == TYPE_DICTIONARY and (parsed as Dictionary).has(vid_id):
			(parsed as Dictionary).erase(vid_id)
			var f := FileAccess.open(cfg_path, FileAccess.WRITE)
			if f != null:
				f.store_string(JSON.stringify(parsed, "  "))
				f.close()


func is_ui_modal_open() -> bool:
	return floating_open or _mount_editor_open


func _sync_parent_mouse_mode() -> void:
	var p := get_parent()
	if p != null and p.has_method("sync_mouse_mode"):
		p.sync_mouse_mode()
	elif DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if is_ui_modal_open() else Input.MOUSE_MODE_CAPTURED)


func _on_vehicle_state_changed() -> void:
	if _active_vehicle != null and is_instance_valid(_active_vehicle):
		_push_tuning_context(_active_vehicle)


func set_active_vehicle(vehicle: VehicleController) -> void:
	# Close mount editor cleanly BEFORE changing _active_vehicle so it never restores an exited car's camera
	if _mount_editor_open:
		set_mount_editor_open(false, vehicle != null and is_instance_valid(vehicle))
	if _active_vehicle != null and is_instance_valid(_active_vehicle):
		if _active_vehicle.has_signal("state_changed") and _active_vehicle.is_connected("state_changed", _on_vehicle_state_changed):
			_active_vehicle.disconnect("state_changed", _on_vehicle_state_changed)

	_active_vehicle = vehicle
	_in_vehicle = (vehicle != null and is_instance_valid(vehicle))
	_tel_accum = 0.0
	if _screen_ui != null and _screen_ui.has_method("reset_vehicle_session"):
		_screen_ui.reset_vehicle_session()

	if _in_vehicle:
		_is_cockpit = (vehicle.camera_rig.get_mode_name() == "COCKPIT") if vehicle.camera_rig != null else true
		if vehicle.has_signal("state_changed") and not vehicle.is_connected("state_changed", _on_vehicle_state_changed):
			vehicle.connect("state_changed", _on_vehicle_state_changed)
		mount_on_vehicle(vehicle)
		_push_tuning_context(vehicle)
		_sync_responsive_viewport_for_active()
		if _radial_menu != null and vehicle.input_mgr != null and _radial_menu.has_method("set_preferred_pad_id"):
			_radial_menu.set_preferred_pad_id(vehicle.input_mgr.active_device_id)
	else:
		_is_cockpit = false
		# Never allow CarPlay floating window or placement editor to remain open on foot
		set_float_mode(FloatMode.CLOSED)
	if _radial_menu != null:
		_radial_menu.call(&"set_in_vehicle", _in_vehicle)
	_sync_power_state()


func _push_tuning_context(vehicle: VehicleController) -> void:
	if _screen_ui == null or vehicle == null or vehicle.config == null:
		return
	var cfg := vehicle.config
	var has_dccd := (cfg.center_diff_type == "dccd")
	var has_turbo := ("turbo" in cfg.aspiration.to_lower())
	var supported := true
	if not _stock_tuning_cache.has(cfg.id):
		_stock_tuning_cache[cfg.id] = {
			"abs_enabled": vehicle.abs_enabled,
			"tcs_enabled": vehicle.tcs_enabled,
			"esc_enabled": vehicle.esc_enabled,
			"dccd_lock": cfg.center_dccd_lock,
			"max_boost_bar": cfg.turbo_max_boost_bar,
			"brake_bias": cfg.front_brake_bias,
			"tire_compound": vehicle.tire_compound,
		}
	var audio_st: Dictionary = {}
	if vehicle.audio_controller != null and vehicle.audio_controller.has_method("get_audio_state"):
		audio_st = vehicle.audio_controller.get_audio_state()
	var steer_sens: float = 1.0
	var use_custom_curve: bool = false
	var curve_ys: Array[float] = [1.0, 0.90, 0.72, 0.54, 0.40]
	if vehicle.input_mgr != null:
		steer_sens = vehicle.input_mgr.steer_sensitivity
		use_custom_curve = vehicle.input_mgr.use_custom_speed_curve
		curve_ys.clear()
		for pt in vehicle.input_mgr.speed_steer_curve:
			curve_ys.append(pt.y)
	_screen_ui.set_tuning_context({
		"supported": supported,
		"vehicle_name": cfg.display_name,
		"has_dccd": has_dccd,
		"has_turbo": has_turbo,
		"abs_enabled": vehicle.abs_enabled,
		"tcs_enabled": vehicle.tcs_enabled,
		"esc_enabled": vehicle.esc_enabled,
		"speed_steer_enabled": vehicle.speed_steer_enabled,
		"feel_mode": vehicle.feel_mode,
		"dynamic_camera_enabled": vehicle.dynamic_camera_enabled,
		"speed_vignette_enabled": vehicle.speed_vignette_enabled,
		"steer_sensitivity": steer_sens,
		"use_custom_speed_curve": use_custom_curve,
		"speed_steer_curve": curve_ys,
		"dccd_lock": cfg.center_dccd_lock,
		"max_boost_bar": cfg.turbo_max_boost_bar,
		"brake_bias": cfg.front_brake_bias,
		"tire_compound": vehicle.tire_compound,
		"audio_downpipe": int(audio_st.get("downpipe_mode", 0)),
		"audio_bov_mode": int(audio_st.get("turbo_bov_mode", 1 if has_turbo else 0)),
		"audio_gearbox_mode": int(audio_st.get("gearbox_mode", 0)),
		"audio_gearbox_whine": float(audio_st.get("gearbox_whine", 0.0)),
		"audio_volume": float(audio_st.get("master_volume", 0.95)),
	})


func _on_tuning_changed(key: String, value: float) -> void:
	if _active_vehicle == null or not is_instance_valid(_active_vehicle) or _active_vehicle.config == null:
		return
	var cfg := _active_vehicle.config
	match key:
		"abs_enabled":
			_active_vehicle.abs_enabled = (value > 0.5)
			if _active_vehicle.has_signal("state_changed"):
				_active_vehicle.emit_signal("state_changed")
		"tcs_enabled":
			_active_vehicle.tcs_enabled = (value > 0.5)
			if _active_vehicle.has_signal("state_changed"):
				_active_vehicle.emit_signal("state_changed")
		"esc_enabled":
			_active_vehicle.esc_enabled = (value > 0.5)
			if _active_vehicle.has_signal("state_changed"):
				_active_vehicle.emit_signal("state_changed")
		"speed_steer_enabled":
			var ss_on := (value > 0.5)
			_active_vehicle.speed_steer_enabled = ss_on
			if not ss_on and _active_vehicle.input_mgr != null:
				_active_vehicle.input_mgr.use_custom_speed_curve = false
				_active_vehicle.input_mgr.save_config()
		"steer_sensitivity":
			if _active_vehicle.input_mgr != null:
				_active_vehicle.input_mgr.steer_sensitivity = clampf(value, 0.40, 1.60)
				_active_vehicle.input_mgr.save_config()
		"curve_reset":
			if _active_vehicle.input_mgr != null:
				_active_vehicle.input_mgr.reset_speed_steer_curve()
				_active_vehicle.input_mgr.save_config()
				_push_tuning_context(_active_vehicle)
		"curve_pt_0", "curve_pt_1", "curve_pt_2", "curve_pt_3", "curve_pt_4":
			if _active_vehicle.input_mgr != null:
				var idx := int(key.substr(9))
				_active_vehicle.input_mgr.set_speed_steer_curve_point(idx, value)
		"feel_mode":
			if _active_vehicle.has_method("set_feel_mode"):
				_active_vehicle.call("set_feel_mode", int(round(value)))
			if _active_vehicle.has_signal("state_changed"):
				_active_vehicle.emit_signal("state_changed")
		"dynamic_camera_enabled":
			var dcam_on := (value > 0.5)
			if _active_vehicle.has_method("set_dynamic_camera"):
				_active_vehicle.call("set_dynamic_camera", dcam_on)
			else:
				_active_vehicle.dynamic_camera_enabled = dcam_on
			if _active_vehicle.has_signal("state_changed"):
				_active_vehicle.emit_signal("state_changed")
		"speed_vignette_enabled":
			_active_vehicle.speed_vignette_enabled = (value > 0.5)
			if _active_vehicle.has_signal("state_changed"):
				_active_vehicle.emit_signal("state_changed")
				var was_off := not _active_vehicle.speed_steer_enabled
				_active_vehicle.speed_steer_enabled = true
				_active_vehicle.input_mgr.save_config()
				if was_off:
					_push_tuning_context(_active_vehicle)
		"dccd_lock":
			cfg.center_dccd_lock = clampf(value, 0.0, 1.0)
		"max_boost_bar":
			cfg.turbo_max_boost_bar = clampf(value, 0.6, 1.6)
			if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("set_turbo_tuning"):
				_active_vehicle.audio_controller.set_turbo_tuning(true, cfg.turbo_max_boost_bar)
		"brake_bias":
			cfg.front_brake_bias = clampf(value, 0.55, 0.75)
		"tire_compound":
			_active_vehicle.set_tire_compound(int(round(value)))
		"audio_downpipe":
			if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("set_downpipe_mode"):
				_active_vehicle.audio_controller.set_downpipe_mode(int(round(value)))
		"audio_bov_mode":
			if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("set_turbo_tuning"):
				_active_vehicle.audio_controller.set_turbo_tuning(true, cfg.turbo_max_boost_bar, -1.0, -1.0, int(round(value)))
		"audio_gearbox_mode":
			if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("set_gearbox_sound"):
				var st_gb: Dictionary = _active_vehicle.audio_controller.get_audio_state()
				_active_vehicle.audio_controller.set_gearbox_sound(int(round(value)), float(st_gb.get("gearbox_whine", 0.0)))
		"audio_gearbox_whine":
			if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("set_gearbox_sound"):
				var st_gw: Dictionary = _active_vehicle.audio_controller.get_audio_state()
				_active_vehicle.audio_controller.set_gearbox_sound(int(st_gw.get("gearbox_mode", 0)), clampf(value, 0.0, 2.0))
		"audio_volume":
			if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("set_master_volume"):
				_active_vehicle.audio_controller.set_master_volume(clampf(value, 0.0, 2.0))


func _on_tuning_reset() -> void:
	if _active_vehicle == null or not is_instance_valid(_active_vehicle) or _active_vehicle.config == null:
		return
	var cfg := _active_vehicle.config
	if not _stock_tuning_cache.has(cfg.id):
		return
	var def: Dictionary = _stock_tuning_cache[cfg.id]
	_active_vehicle.abs_enabled = bool(def["abs_enabled"])
	_active_vehicle.tcs_enabled = bool(def["tcs_enabled"])
	_active_vehicle.esc_enabled = bool(def["esc_enabled"])
	cfg.center_dccd_lock = float(def["dccd_lock"])
	cfg.turbo_max_boost_bar = float(def["max_boost_bar"])
	cfg.front_brake_bias = float(def["brake_bias"])
	_active_vehicle.set_tire_compound(int(def.get("tire_compound", 0)))
	if _active_vehicle.audio_controller != null and _active_vehicle.audio_controller.has_method("reset_audio_tuning"):
		_active_vehicle.audio_controller.reset_audio_tuning()
	_push_tuning_context(_active_vehicle)


func update_vehicle_telemetry(tel: Dictionary) -> void:
	var cam_mode := str(tel.get("camera_mode", "COCKPIT"))
	_is_cockpit = (cam_mode == "COCKPIT")
	_sync_power_state()
	if _screen_ui and (floating_open or (_in_vehicle and _is_cockpit)) and _tel_accum >= 0.06:
		_tel_accum = 0.0
		_screen_ui.update_vehicle_telemetry(tel)


func toggle_floating() -> void:
	# Cycle: CLOSED -> CENTERED -> LEFT_FLOAT (resizable/movable) -> CLOSED
	var next_mode := FloatMode.CENTERED
	if float_mode == FloatMode.CENTERED:
		next_mode = FloatMode.LEFT_FLOAT
	elif float_mode == FloatMode.LEFT_FLOAT:
		next_mode = FloatMode.CLOSED
	set_float_mode(next_mode)


func set_floating_open(open: bool) -> void:
	set_float_mode(FloatMode.CENTERED if open else FloatMode.CLOSED)


func set_float_mode(new_mode: FloatMode) -> void:
	if float_mode == new_mode:
		return
	float_mode = new_mode
	floating_open = (new_mode != FloatMode.CLOSED)
	_dragging = false
	_resizing = false

	if _floating_panel:
		_floating_panel.visible = floating_open
		if floating_open:
			_apply_float_layout(new_mode)

	if floating_open:
		_on_refresh_windows()
	elif _screen_ui != null and _screen_ui.has_method("reset_vehicle_session"):
		_screen_ui._swipe_active = false
		_screen_ui._music_seeking = false
		if _screen_ui._set_curve_graph != null:
			_screen_ui._set_curve_graph._drag_idx = -1
	_sync_parent_mouse_mode()
	_sync_responsive_viewport_for_active()
	_sync_power_state()


func _get_active_aspect() -> float:
	if _subviewport != null and _subviewport.size.y > 0:
		return clampf(float(_subviewport.size.x) / float(_subviewport.size.y), 1.0, 3.6)
	return float(CAPTURE_W) / float(CAPTURE_H)


func _apply_float_layout(mode: FloatMode) -> void:
	if _floating_panel == null:
		return
	_floating_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var vp_size := get_viewport().get_visible_rect().size
	if vp_size.x < 100.0 or vp_size.y < 100.0:
		vp_size = Vector2(1280.0, 720.0)
	var aspect := _get_active_aspect()
	var bezel2 := 20.0 # 10px margin on each side

	if mode == FloatMode.CENTERED:
		var inner_w := clampf(vp_size.x * 0.72, 640.0, vp_size.x - 100.0)
		var inner_h := inner_w / aspect
		var max_h := vp_size.y * 0.62
		if inner_h > max_h:
			inner_h = max_h
			inner_w = inner_h * aspect
		var sz := Vector2(inner_w + bezel2, inner_h + bezel2)
		_floating_panel.position = (vp_size - sz) * 0.5
		_floating_panel.size = sz
	elif mode == FloatMode.LEFT_FLOAT:
		if not _has_custom_left_rect:
			var inner_w := clampf(vp_size.x * 0.36, 380.0, 620.0)
			var inner_h := inner_w / aspect
			var sz := Vector2(inner_w + bezel2, inner_h + bezel2)
			_left_float_pos = Vector2(20.0, clampf(vp_size.y * 0.24, 130.0, maxf(vp_size.y - sz.y - 180.0, 130.0)))
			_left_float_size = sz
		else:
			# Preserve user's chosen width, re-fit height to active car's screen aspect (zero black bars)
			var inner_w := clampf(_left_float_size.x - bezel2, 360.0, vp_size.x - 60.0)
			_left_float_size = Vector2(inner_w + bezel2, (inner_w / aspect) + bezel2)
		_floating_panel.position = _left_float_pos
		_floating_panel.size = _left_float_size


func exec_cabin_command(cmd: String) -> void:
	## Central cockpit command bus shared by keyboard shortcuts, gamepad radial menu,
	## CarPlay UI, and future BeamNG-style 3D clickable dashboard switches.
	match cmd:
		"media_play_pause":
			_on_play_pause()
		"media_next":
			_on_next()
		"media_prev":
			_on_prev()
		"carplay_toggle":
			if _in_vehicle:
				toggle_floating()
		"camera_cycle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				if _active_vehicle.has_method("toggle_camera_mode"):
					_active_vehicle.toggle_camera_mode()
				elif _active_vehicle.camera_rig and _active_vehicle.camera_rig.has_method("cycle_mode"):
					_active_vehicle.camera_rig.cycle_mode()
		"abs_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.abs_enabled = not _active_vehicle.abs_enabled
				if _active_vehicle.has_signal("state_changed"):
					_active_vehicle.emit_signal("state_changed")
				else:
					_push_tuning_context(_active_vehicle)
		"tcs_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.tcs_enabled = not _active_vehicle.tcs_enabled
				if _active_vehicle.has_signal("state_changed"):
					_active_vehicle.emit_signal("state_changed")
				else:
					_push_tuning_context(_active_vehicle)
		"esc_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.esc_enabled = not _active_vehicle.esc_enabled
				if _active_vehicle.has_signal("state_changed"):
					_active_vehicle.emit_signal("state_changed")
				else:
					_push_tuning_context(_active_vehicle)
		"speed_steer_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.speed_steer_enabled = not _active_vehicle.speed_steer_enabled
				if not _active_vehicle.speed_steer_enabled and _active_vehicle.input_mgr != null:
					_active_vehicle.input_mgr.use_custom_speed_curve = false
				_push_tuning_context(_active_vehicle)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		var kc := ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
		if kc == KEY_F7:
			exec_cabin_command("carplay_toggle")
			if _in_vehicle:
				get_viewport().set_input_as_handled()
		elif kc == KEY_F10 and _in_vehicle:
			set_mount_editor_open(not _mount_editor_open)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ESCAPE and _mount_editor_open:
			set_mount_editor_open(false)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ESCAPE and floating_open:
			set_floating_open(false)
			get_viewport().set_input_as_handled()
		elif kc == KEY_MEDIAPLAY or (ke.alt_pressed and kc == KEY_K and _in_vehicle):
			exec_cabin_command("media_play_pause")
			get_viewport().set_input_as_handled()
		elif kc == KEY_MEDIANEXT or (ke.alt_pressed and kc == KEY_L and _in_vehicle):
			exec_cabin_command("media_next")
			get_viewport().set_input_as_handled()
		elif kc == KEY_MEDIAPREVIOUS or (ke.alt_pressed and kc == KEY_J and _in_vehicle):
			exec_cabin_command("media_prev")
			get_viewport().set_input_as_handled()
	if _mount_editor_open and _editor_cam != null:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				_editor_cam_rmb = mb.pressed
				Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if mb.pressed else Input.MOUSE_MODE_VISIBLE)
		elif event is InputEventMouseMotion and _editor_cam_rmb:
			var mm := event as InputEventMouseMotion
			_editor_cam_yaw -= mm.relative.x * 0.0035
			_editor_cam_pitch = clampf(_editor_cam_pitch - mm.relative.y * 0.0035, -1.35, 1.35)
			_editor_cam.rotation = Vector3(_editor_cam_pitch, _editor_cam_yaw, 0.0)


func _process(dt: float) -> void:
	if _mount_editor_open and _editor_cam != null and is_instance_valid(_editor_cam):
		var move := Vector3.ZERO
		if Input.is_key_pressed(KEY_W): move.z -= 1.0
		if Input.is_key_pressed(KEY_S): move.z += 1.0
		if Input.is_key_pressed(KEY_A): move.x -= 1.0
		if Input.is_key_pressed(KEY_D): move.x += 1.0
		if Input.is_key_pressed(KEY_E): move.y += 1.0
		if Input.is_key_pressed(KEY_Q): move.y -= 1.0
		if move.length_squared() > 0.001:
			var spd: float = 1.6 if Input.is_key_pressed(KEY_SHIFT) else 0.55
			var basis := _editor_cam.basis
			var delta_v := (basis.x * move.x + Vector3.UP * move.y + basis.z * move.z).normalized() * spd * dt
			_editor_cam.position += delta_v
	var active_display := floating_open or (_in_vehicle and _is_cockpit)
	if not active_display:
		return

	_tel_accum += dt
	_clock_accum += dt
	if _clock_accum >= 5.0:
		_clock_accum = 0.0
		_screen_ui.update_clock()

	if not _bridge_available or _bridge == null:
		return

	# 1. Lock-free SMTC state polling (only allocates Dictionary when state changed!)
	var state_ver: int = _bridge.call(&"get_state_version")
	if state_ver != _last_state_ver:
		_last_state_ver = state_ver
		var np: Dictionary = _bridge.call(&"get_now_playing")
		_screen_ui.update_now_playing(np)

	var thumb_ver: int = _bridge.call(&"get_thumbnail_version")
	if thumb_ver != _last_thumb_ver:
		_last_thumb_ver = thumb_ver
		var bytes: PackedByteArray = _bridge.call(&"get_thumbnail_bytes")
		_screen_ui.update_thumbnail_bytes(bytes)

	# 2. Lock-free WGC video frame pull (only copies when a fresh 24 FPS frame arrived)
	if bool(_bridge.call(&"is_capturing")) and bool(_bridge.call(&"has_new_frame")):
		var w: int = _bridge.call(&"get_frame_width")
		var h: int = _bridge.call(&"get_frame_height")
		if w > 0 and h > 0:
			var rgba: PackedByteArray = _bridge.call(&"copy_frame_rgba")
			if rgba.size() == w * h * 4:
				if _video_img == null or _video_img.get_width() != w or _video_img.get_height() != h:
					_video_img = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rgba)
					_video_tex = ImageTexture.create_from_image(_video_img)
					_screen_ui.set_video_texture(_video_tex)
				else:
					_video_img.set_data(w, h, false, Image.FORMAT_RGBA8, rgba)
					_video_tex.update(_video_img)


func _sync_power_state() -> void:
	var need_render := floating_open or (_in_vehicle and _is_cockpit)
	if _subviewport:
		_subviewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if need_render else SubViewport.UPDATE_DISABLED
	if _bridge_available and _bridge != null:
		var want_paused := not need_render
		if want_paused != _was_paused:
			_was_paused = want_paused
			_bridge.call(&"set_capture_paused", want_paused)


func _bind_screen_material(root_node: Node) -> void:
	if root_node is MeshInstance3D and root_node.name == "CarPlay_Screen":
		(root_node as MeshInstance3D).material_override = _screen_mat
		return
	for child in root_node.get_children():
		_bind_screen_material(child)


func _build_floating_overlay() -> void:
	_floating_layer = CanvasLayer.new()
	_floating_layer.name = "CarPlayFloatingLayer"
	_floating_layer.layer = 15
	add_child(_floating_layer)

	_floating_panel = PanelContainer.new()
	_floating_panel.visible = false
	_floating_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var bezel := 10.0

	# Clean frameless real-tablet glossy black bezel (no clunky title bar)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.022, 0.024, 0.028, 0.99)
	sb.border_color = Color(0.18, 0.20, 0.24, 0.85)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(20)
	sb.content_margin_left = bezel
	sb.content_margin_right = bezel
	sb.content_margin_top = bezel
	sb.content_margin_bottom = bezel
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.62)
	sb.shadow_size = 24
	_floating_panel.add_theme_stylebox_override("panel", sb)
	_floating_layer.add_child(_floating_panel)

	var disp_wrap := Control.new()
	disp_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	disp_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	disp_wrap.clip_contents = true
	_floating_panel.add_child(disp_wrap)

	_floating_display = TextureRect.new()
	_floating_display.texture = _subviewport.get_texture()
	_floating_display.set_anchors_preset(Control.PRESET_FULL_RECT)
	_floating_display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_floating_display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_floating_display.mouse_filter = Control.MOUSE_FILTER_STOP
	_floating_display.gui_input.connect(_on_floating_gui_input)
	disp_wrap.add_child(_floating_display)

	# Invisible top drag zone (28px, zero visible UI — close with ESC or F7)
	var top_zone := Control.new()
	top_zone.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_zone.offset_bottom = 28.0
	top_zone.mouse_filter = Control.MOUSE_FILTER_STOP
	top_zone.mouse_default_cursor_shape = Control.CURSOR_MOVE
	top_zone.gui_input.connect(_on_header_gui_input)
	disp_wrap.add_child(top_zone)

	# Invisible bottom-right resize corner (clean, no ugly text)
	_resize_handle = Control.new()
	_resize_handle.custom_minimum_size = Vector2(20, 20)
	_resize_handle.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_resize_handle.offset_left = -20
	_resize_handle.offset_top = -20
	_resize_handle.offset_right = 0
	_resize_handle.offset_bottom = 0
	_resize_handle.mouse_filter = Control.MOUSE_FILTER_STOP
	_resize_handle.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	_resize_handle.gui_input.connect(_on_resize_gui_input)
	disp_wrap.add_child(_resize_handle)


func _on_header_gui_input(event: InputEvent) -> void:
	if _floating_panel == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			_drag_offset = get_viewport().get_mouse_position() - _floating_panel.position
		else:
			_dragging = false
	elif event is InputEventMouseMotion and _dragging:
		var vp_size := get_viewport().get_visible_rect().size
		var new_pos := get_viewport().get_mouse_position() - _drag_offset
		new_pos.x = clampf(new_pos.x, 0.0, maxf(vp_size.x - _floating_panel.size.x, 0.0))
		new_pos.y = clampf(new_pos.y, 0.0, maxf(vp_size.y - _floating_panel.size.y, 0.0))
		_floating_panel.position = new_pos
		if float_mode == FloatMode.LEFT_FLOAT:
			_left_float_pos = new_pos
			_has_custom_left_rect = true


func _on_resize_gui_input(event: InputEvent) -> void:
	if _floating_panel == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_resizing = true
			_resize_start_mouse = get_viewport().get_mouse_position()
			_resize_start_size = _floating_panel.size
		else:
			_resizing = false
	elif event is InputEventMouseMotion and _resizing:
		var delta := get_viewport().get_mouse_position() - _resize_start_mouse
		var vp_size := get_viewport().get_visible_rect().size
		var aspect := _get_active_aspect()
		var bezel2 := 20.0
		var max_w_from_h := maxf((vp_size.y - _floating_panel.position.y - bezel2 - 16.0) * aspect, 360.0)
		var max_w := minf(minf(1260.0, vp_size.x - _floating_panel.position.x - bezel2 - 16.0), max_w_from_h)
		var inner_w := clampf((_resize_start_size.x - bezel2) + delta.x, 360.0, maxf(max_w, 360.0))
		var inner_h := inner_w / aspect
		_floating_panel.size = Vector2(inner_w + bezel2, inner_h + bezel2)
		if float_mode == FloatMode.LEFT_FLOAT:
			_left_float_size = _floating_panel.size
			_has_custom_left_rect = true


func _on_floating_gui_input(event: InputEvent) -> void:
	if _subviewport == null or _floating_display == null:
		return
	if event is InputEventMouse:
		var ev_copy := event.duplicate() as InputEventMouse
		var sz := _floating_display.size
		if sz.x > 1.0 and sz.y > 1.0:
			var scale_v := Vector2(float(_subviewport.size.x) / sz.x, float(_subviewport.size.y) / sz.y)
			ev_copy.position = event.position * scale_v
			ev_copy.global_position = ev_copy.position
			if ev_copy is InputEventMouseMotion and event is InputEventMouseMotion:
				(ev_copy as InputEventMouseMotion).relative = (event as InputEventMouseMotion).relative * scale_v
			_subviewport.push_input(ev_copy)


func _on_play_pause() -> void:
	if _bridge_available and _bridge != null:
		_bridge.call(&"media_play_pause")


func _on_next() -> void:
	if _bridge_available and _bridge != null:
		_bridge.call(&"media_next")


func _on_prev() -> void:
	if _bridge_available and _bridge != null:
		_bridge.call(&"media_prev")


func _on_seek(position_s: float) -> void:
	if _bridge_available and _bridge != null:
		_bridge.call(&"media_seek", position_s)


func _on_refresh_windows() -> void:
	if not _bridge_available or _bridge == null:
		_screen_ui.populate_windows([])
		return
	var wins: Array = _bridge.call(&"list_windows")
	_screen_ui.populate_windows(wins)


func _on_start_capture(hwnd: int) -> void:
	var now_ms := Time.get_ticks_msec()
	if now_ms < _capture_cooldown_until_ms:
		return
	_capture_cooldown_until_ms = now_ms + 500
	if not _bridge_available or _bridge == null:
		_screen_ui.set_capture_state(false, "carplay_bridge.dll yüklü değil")
		return
	if bool(_bridge.call(&"is_capturing")):
		_bridge.call(&"stop_capture")
	var ok: bool = _bridge.call(&"start_capture", hwnd, CAPTURE_W, CAPTURE_H, CAPTURE_FPS)
	var active_now: bool = ok and bool(_bridge.call(&"is_capturing"))
	if active_now:
		_screen_ui.set_capture_state(true)
	else:
		_screen_ui.set_capture_state(false, "Pencere yakalanamadı (küçültülmüş olabilir)")


func _on_stop_capture() -> void:
	var now_ms := Time.get_ticks_msec()
	if now_ms < _capture_cooldown_until_ms:
		return
	_capture_cooldown_until_ms = now_ms + 400
	if _bridge_available and _bridge != null:
		_bridge.call(&"stop_capture")
	_screen_ui.set_capture_state(false)


func _exit_tree() -> void:
	if _bridge_available and _bridge != null and is_instance_valid(_bridge):
		_bridge.call(&"stop_capture")
	if _editor_cam != null and is_instance_valid(_editor_cam):
		_editor_cam.queue_free()
		_editor_cam = null


# ==============================================================================
# [F8] LIVE PER-CAR CARPLAY SCREEN PLACEMENT EDITOR
# ==============================================================================

func _build_mount_editor() -> void:
	_mount_editor_layer = CanvasLayer.new()
	_mount_editor_layer.name = "CarPlayMountEditorLayer"
	_mount_editor_layer.layer = 24
	add_child(_mount_editor_layer)

	_mount_editor_panel = PanelContainer.new()
	_mount_editor_panel.visible = false
	_mount_editor_panel.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	_mount_editor_panel.offset_left = 22.0
	_mount_editor_panel.offset_right = 376.0
	_mount_editor_panel.offset_top = -255.0
	_mount_editor_panel.offset_bottom = 255.0

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.055, 0.062, 0.078, 0.94)
	sb.border_color = Color(0.95, 0.52, 0.14, 0.85)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	_mount_editor_panel.add_theme_stylebox_override("panel", sb)
	_mount_editor_layer.add_child(_mount_editor_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_mount_editor_panel.add_child(vb)

	var hdr := Label.new()
	hdr.text = "CARPLAY EKRAN EDİTÖRÜ [F10]"
	hdr.add_theme_font_size_override("font_size", 15)
	hdr.add_theme_color_override("font_color", Color(0.98, 0.62, 0.24))
	vb.add_child(hdr)

	_mount_mode_btn = Button.new()
	_mount_mode_btn.text = "Mod: Çerçevesiz OEM"
	_mount_mode_btn.pressed.connect(func():
		if _active_vehicle == null or not is_instance_valid(_active_vehicle):
			return
		var vid := _active_vehicle.get_instance_id()
		if not _mount_states.has(vid):
			return
		var m: Dictionary = _mount_states[vid]
		m["frameless"] = not bool(m.get("frameless", false))
		_mount_states[vid] = m
		mount_on_vehicle(_active_vehicle, true)
		_sync_responsive_viewport_for_active()
		_refresh_mount_editor_ui()
	)
	vb.add_child(_mount_mode_btn)

	var defs := [
		{"k": "px", "lbl": "Pos X", "min": -0.60, "max": 0.60, "step": 0.002},
		{"k": "py", "lbl": "Pos Y", "min": 0.40, "max": 1.35, "step": 0.002},
		{"k": "pz", "lbl": "Pos Z", "min": -1.10, "max": 0.20, "step": 0.002},
		{"k": "rx", "lbl": "Rot X", "min": -45.0, "max": 45.0, "step": 0.5},
		{"k": "ry", "lbl": "Rot Y", "min": -45.0, "max": 45.0, "step": 0.5},
		{"k": "rz", "lbl": "Rot Z", "min": -45.0, "max": 45.0, "step": 0.5},
		{"k": "sx", "lbl": "Scale X", "min": 0.30, "max": 2.00, "step": 0.01},
		{"k": "sy", "lbl": "Scale Y", "min": 0.30, "max": 2.00, "step": 0.01},
	]
	for d: Dictionary in defs:
		var k: String = str(d["k"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 5)
		vb.add_child(row)

		var lbl := Label.new()
		lbl.text = str(d["lbl"])
		lbl.custom_minimum_size = Vector2(54, 0)
		lbl.add_theme_font_size_override("font_size", 12)
		row.add_child(lbl)

		var sl := HSlider.new()
		sl.min_value = float(d["min"])
		sl.max_value = float(d["max"])
		sl.step = float(d["step"])
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.value_changed.connect(func(v: float): _on_mount_slider_changed(k, v))
		row.add_child(sl)
		_mount_sliders[k] = sl

		var step_v: float = float(d["step"])
		var bm := Button.new()
		bm.text = "-"
		bm.custom_minimum_size = Vector2(24, 24)
		bm.pressed.connect(func(): sl.value -= step_v)
		row.add_child(bm)

		var bp := Button.new()
		bp.text = "+"
		bp.custom_minimum_size = Vector2(24, 24)
		bp.pressed.connect(func(): sl.value += step_v)
		row.add_child(bp)

		var vl := Label.new()
		vl.text = "0.000"
		vl.custom_minimum_size = Vector2(52, 0)
		vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		vl.add_theme_font_size_override("font_size", 12)
		row.add_child(vl)
		_mount_val_lbls[k] = vl

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	vb.add_child(btn_row)

	var save_b := Button.new()
	save_b.text = "Kaydet"
	save_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_b.pressed.connect(func():
		if _active_vehicle == null or not is_instance_valid(_active_vehicle):
			return
		var vid := _active_vehicle.get_instance_id()
		if _mount_states.has(vid) and _active_vehicle.config != null:
			_save_mount(_active_vehicle.config.id, _mount_states[vid])
			_mount_status_lbl.text = "Kaydedildi -> res://data/carplay_mounts.json"
	)
	btn_row.add_child(save_b)

	var copy_b := Button.new()
	copy_b.text = "Kopyala"
	copy_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy_b.pressed.connect(func():
		if _active_vehicle == null or not is_instance_valid(_active_vehicle):
			return
		var vid := _active_vehicle.get_instance_id()
		if _mount_states.has(vid):
			var m: Dictionary = _mount_states[vid]
			var p: Vector3 = m["pos"]
			var r: Vector3 = m["rot"]
			var s: Vector3 = m["scale"]
			var txt := '"frameless": %s, "pos": Vector3(%.3f, %.3f, %.3f), "rot": Vector3(%.1f, %.1f, %.1f), "scale": Vector3(%.2f, %.2f, %.2f)' % [
				str(m["frameless"]).to_lower(), p.x, p.y, p.z, r.x, r.y, r.z, s.x, s.y, s.z
			]
			DisplayServer.clipboard_set(txt)
			_mount_status_lbl.text = "Koordinatlar panoya kopyalandı!"
	)
	btn_row.add_child(copy_b)

	var reset_b := Button.new()
	reset_b.text = "Sıfırla"
	reset_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_b.pressed.connect(func():
		if _active_vehicle == null or not is_instance_valid(_active_vehicle) or _active_vehicle.config == null:
			return
		_delete_saved_mount(_active_vehicle.config.id)
		_mount_states.erase(_active_vehicle.get_instance_id())
		mount_on_vehicle(_active_vehicle, true)
		_sync_responsive_viewport_for_active()
		_refresh_mount_editor_ui()
		_mount_status_lbl.text = "Varsayılana döndürüldü."
	)
	btn_row.add_child(reset_b)

	_mount_status_lbl = Label.new()
	_mount_status_lbl.text = "Freecam: WASD + Q/E + Sağ Tık · [F10]/[ESC] Kapat"
	_mount_status_lbl.add_theme_font_size_override("font_size", 11)
	_mount_status_lbl.add_theme_color_override("font_color", Color(0.68, 0.75, 0.85))
	vb.add_child(_mount_status_lbl)


func set_mount_editor_open(open: bool, restore_prev_cam: bool = true) -> void:
	var target_open := open and _in_vehicle
	if target_open == _mount_editor_open:
		return
	_mount_editor_open = target_open
	if _mount_editor_panel:
		_mount_editor_panel.visible = _mount_editor_open
	if _active_vehicle != null and is_instance_valid(_active_vehicle) and _active_vehicle.camera_rig != null:
		_active_vehicle.camera_rig.set("camera_locked", _mount_editor_open)
	if _mount_editor_open:
		_refresh_mount_editor_ui()
		_enable_editor_freecam(true, true)
	else:
		_enable_editor_freecam(false, restore_prev_cam)
	_sync_parent_mouse_mode()


func _enable_editor_freecam(enable: bool, restore_prev_cam: bool = true) -> void:
	_editor_cam_rmb = false
	if enable and _active_vehicle != null and is_instance_valid(_active_vehicle):
		_prev_cam = get_viewport().get_camera_3d()
		if _editor_cam == null or not is_instance_valid(_editor_cam):
			_editor_cam = Camera3D.new()
			_editor_cam.name = "CarPlayEditorFreecam"
			_editor_cam.near = 0.02
			_editor_cam.fov = 60.0
		if _editor_cam.get_parent() != _active_vehicle:
			if _editor_cam.get_parent() != null:
				_editor_cam.get_parent().remove_child(_editor_cam)
			_active_vehicle.add_child(_editor_cam)
		if _prev_cam != null and is_instance_valid(_prev_cam):
			_editor_cam.global_transform = _prev_cam.global_transform
			_editor_cam.fov = _prev_cam.fov
		var eul := _editor_cam.rotation
		_editor_cam_pitch = eul.x
		_editor_cam_yaw = eul.y
		_editor_cam.current = true
		# Freeze vehicle driving inputs while in [F10] freecam
		_prev_vehicle_controlled = _active_vehicle.is_player_controlled
		_active_vehicle.is_player_controlled = false
		_active_vehicle.input_throttle = 0.0
		_active_vehicle.input_brake = 0.0
		_active_vehicle.input_steer = 0.0
	else:
		if _active_vehicle != null and is_instance_valid(_active_vehicle) and _prev_vehicle_controlled and restore_prev_cam:
			_active_vehicle.is_player_controlled = true
		_prev_vehicle_controlled = false
		if _editor_cam != null and is_instance_valid(_editor_cam):
			_editor_cam.current = false
			if _editor_cam.get_parent() != null:
				_editor_cam.get_parent().remove_child(_editor_cam)
		if restore_prev_cam and _prev_cam != null and is_instance_valid(_prev_cam):
			_prev_cam.current = true
		_prev_cam = null


func _refresh_mount_editor_ui() -> void:
	if _active_vehicle == null or not is_instance_valid(_active_vehicle):
		return
	var vid := _active_vehicle.get_instance_id()
	if not _mount_states.has(vid):
		mount_on_vehicle(_active_vehicle)
	if not _mount_states.has(vid):
		return
	var m: Dictionary = _mount_states[vid]
	var p: Vector3 = m["pos"]
	var r: Vector3 = m["rot"]
	var s: Vector3 = m["scale"]
	_mount_syncing = true
	if _mount_mode_btn:
		_mount_mode_btn.text = "Mod: Çerçevesiz OEM" if bool(m["frameless"]) else "Mod: 3D Tablet"
	var vals := {"px": p.x, "py": p.y, "pz": p.z, "rx": r.x, "ry": r.y, "rz": r.z, "sx": s.x, "sy": s.y}
	for k: String in vals.keys():
		if _mount_sliders.has(k):
			(_mount_sliders[k] as HSlider).value = float(vals[k])
		if _mount_val_lbls.has(k):
			var fmt: String = "%.3f" if k.begins_with("p") else ("%.1f°" if k.begins_with("r") else "%.2f")
			(_mount_val_lbls[k] as Label).text = fmt % float(vals[k])
	_mount_syncing = false


func _on_mount_slider_changed(k: String, v: float) -> void:
	if _mount_syncing or _active_vehicle == null or not is_instance_valid(_active_vehicle):
		return
	var vid := _active_vehicle.get_instance_id()
	if not _mount_states.has(vid):
		return
	var m: Dictionary = _mount_states[vid]
	var p: Vector3 = m["pos"]
	var r: Vector3 = m["rot"]
	var s: Vector3 = m["scale"]
	match k:
		"px": p.x = v
		"py": p.y = v
		"pz": p.z = v
		"rx": r.x = v
		"ry": r.y = v
		"rz": r.z = v
		"sx": s.x = v
		"sy": s.y = v
	m["pos"] = p
	m["rot"] = r
	m["scale"] = s
	_mount_states[vid] = m
	if _mounted_units.has(vid) and is_instance_valid(_mounted_units[vid]):
		var u: Node3D = _mounted_units[vid]
		u.position = p
		u.rotation_degrees = r
		u.scale = s
	if k == "sx" or k == "sy":
		_sync_responsive_viewport_for_active()
	if _mount_val_lbls.has(k):
		var fmt: String = "%.3f" if k.begins_with("p") else ("%.1f°" if k.begins_with("r") else "%.2f")
		(_mount_val_lbls[k] as Label).text = fmt % v


func _sync_responsive_viewport_for_active() -> void:
	if _subviewport == null:
		return
	var target_w: int = CAPTURE_W
	var target_h: int = CAPTURE_H
	# Keep _subviewport ALWAYS matched to the active car's native OEM screen aspect ratio
	# so BOTH the 3D cockpit screen AND the [F7] floating mirror stay distortion-free at the same time.
	if _active_vehicle != null and is_instance_valid(_active_vehicle):
		var vid := _active_vehicle.get_instance_id()
		if _mount_states.has(vid):
			var m: Dictionary = _mount_states[vid]
			if bool(m.get("frameless", false)):
				var s: Vector3 = m["scale"]
				# ALWAYS keep full 720px vertical height so NO app/icon/slider ever clips vertically,
				# and expand width dynamically to match the physical screen aspect ratio (zero stretch!).
				var phys_aspect: float = (16.0 / 9.0) * (maxf(s.x, 0.05) / maxf(s.y, 0.05))
				phys_aspect = clampf(phys_aspect, 1.0, 3.6)
				target_h = CAPTURE_H
				target_w = clampi(int(round(float(target_h) * phys_aspect)), 720, 2560)
	var desired := Vector2i(target_w, target_h)
	if _subviewport.size != desired:
		_subviewport.size = desired
		if _screen_ui != null:
			_screen_ui.size = Vector2(target_w, target_h)
	if floating_open and _floating_panel != null:
		_apply_float_layout(float_mode)
