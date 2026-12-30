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

	# 4. Build [F7] Floating CarPlay Tablet overlay & [Tab / D-Pad Up] Radial Cockpit Menu
	_build_floating_overlay()
	_radial_menu = CabinRadialMenuScript.new()
	_radial_menu.name = "CabinRadialMenu"
	add_child(_radial_menu)
	_radial_menu.command_selected.connect(exec_cabin_command)
	_radial_menu.radial_state_changed.connect(func(is_open: bool):
		if _active_vehicle != null and is_instance_valid(_active_vehicle) and _active_vehicle.camera_rig != null:
			_active_vehicle.camera_rig.set("camera_locked", is_open)
	)
	_on_refresh_windows()


func mount_on_vehicle(vehicle: VehicleController) -> void:
	if vehicle == null or not is_instance_valid(vehicle) or _carplay_scene == null:
		return
	var vid := vehicle.get_instance_id()
	if _mounted_units.has(vid) and is_instance_valid(_mounted_units[vid]):
		return

	var unit := _carplay_scene.instantiate() as Node3D
	if unit == null:
		return
	unit.name = "CarPlayUnit3D"

	# Place flush on each car's center console, angled slightly toward the driver
	var cfg := vehicle.config
	var vid_id := cfg.id if cfg != null else ""
	var dash := cfg.dashboard_offset if cfg != null else Vector3(0.0, 0.75, -0.32)
	var is_rhd := cfg.is_rhd if cfg != null else true
	if "impreza" in vid_id:
		# GC8: centered squarely over the dual center AC vents, flush with dash
		unit.position = Vector3(0.105, dash.y + 0.025, dash.z - 0.065)
		unit.rotation_degrees = Vector3(-5.0, 0.0, 0.0)
		unit.scale = Vector3(0.80, 0.80, 0.80)
	elif "civic" in vid_id:
		# EK9 2-DIN center stack
		unit.position = Vector3(0.07, dash.y - 0.11, dash.z + 0.04)
		unit.rotation_degrees = Vector3(-10.0, 14.0, 0.0)
		unit.scale = Vector3(0.76, 0.76, 0.76)
	elif "supra" in vid_id:
		# GR Supra upper center dash (LHD)
		unit.position = Vector3(0.0, dash.y - 0.04, dash.z + 0.04)
		unit.rotation_degrees = Vector3(-8.0, -12.0, 0.0)
		unit.scale = Vector3(0.82, 0.82, 0.82)
	elif "tucson" in vid_id:
		# 2025 Tucson PHEV panoramic right-hand infotainment display (LHD)
		unit.position = Vector3(-0.025, 0.992, -0.575)
		unit.rotation_degrees = Vector3(-4.0, -4.0, 0.0)
		unit.scale = Vector3(0.96, 0.72, 0.80)
	else:
		unit.position = Vector3(0.0, dash.y - 0.08, dash.z + 0.05)
		unit.rotation_degrees = Vector3(-10.0, 12.0 if is_rhd else -12.0, 0.0)
		unit.scale = Vector3(0.80, 0.80, 0.80)

	vehicle.add_child(unit)
	_bind_screen_material(unit)
	_mounted_units[vid] = unit


func set_active_vehicle(vehicle: VehicleController) -> void:
	_active_vehicle = vehicle
	_in_vehicle = (vehicle != null and is_instance_valid(vehicle))
	if _in_vehicle:
		mount_on_vehicle(vehicle)
		_push_tuning_context(vehicle)
	else:
		# Never allow CarPlay floating window to remain open on foot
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
		"steer_sensitivity": steer_sens,
		"use_custom_speed_curve": use_custom_curve,
		"speed_steer_curve": curve_ys,
		"dccd_lock": cfg.center_dccd_lock,
		"max_boost_bar": cfg.turbo_max_boost_bar,
		"brake_bias": cfg.front_brake_bias,
		"tire_compound": vehicle.tire_compound,
	})


func _on_tuning_changed(key: String, value: float) -> void:
	if _active_vehicle == null or not is_instance_valid(_active_vehicle) or _active_vehicle.config == null:
		return
	var cfg := _active_vehicle.config
	match key:
		"abs_enabled":
			_active_vehicle.abs_enabled = (value > 0.5)
		"tcs_enabled":
			_active_vehicle.tcs_enabled = (value > 0.5)
		"esc_enabled":
			_active_vehicle.esc_enabled = (value > 0.5)
		"speed_steer_enabled":
			_active_vehicle.speed_steer_enabled = (value > 0.5)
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
				_active_vehicle.speed_steer_enabled = true
				_active_vehicle.input_mgr.save_config()
		"dccd_lock":
			cfg.center_dccd_lock = clampf(value, 0.0, 1.0)
		"max_boost_bar":
			cfg.turbo_max_boost_bar = clampf(value, 0.6, 1.6)
		"brake_bias":
			cfg.front_brake_bias = clampf(value, 0.55, 0.75)
		"tire_compound":
			_active_vehicle.set_tire_compound(int(round(value)))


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
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			_prev_mouse_mode = Input.MOUSE_MODE_CAPTURED
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		_on_refresh_windows()
	else:
		if Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE and _prev_mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_sync_power_state()


func _apply_float_layout(mode: FloatMode) -> void:
	if _floating_panel == null:
		return
	_floating_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var vp_size := get_viewport().get_visible_rect().size
	if vp_size.x < 100.0 or vp_size.y < 100.0:
		vp_size = Vector2(1280.0, 720.0)

	if mode == FloatMode.CENTERED:
		var w := clampf(vp_size.x * 0.62, 640.0, 960.0)
		var h := w * (9.0 / 16.0)
		_floating_panel.position = (vp_size - Vector2(w, h)) * 0.5
		_floating_panel.size = Vector2(w, h)
	elif mode == FloatMode.LEFT_FLOAT:
		if not _has_custom_left_rect:
			var w := clampf(vp_size.x * 0.34, 380.0, 540.0)
			var h := w * (9.0 / 16.0)
			_left_float_pos = Vector2(20.0, clampf(vp_size.y * 0.22, 130.0, vp_size.y - h - 180.0))
			_left_float_size = Vector2(w, h)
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
				if _active_vehicle.has_method("cycle_camera"):
					_active_vehicle.call("cycle_camera")
				elif _active_vehicle.camera_rig and _active_vehicle.camera_rig.has_method("cycle_mode"):
					_active_vehicle.camera_rig.cycle_mode()
		"abs_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.abs_enabled = not _active_vehicle.abs_enabled
				_push_tuning_context(_active_vehicle)
		"tcs_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.tcs_enabled = not _active_vehicle.tcs_enabled
				_push_tuning_context(_active_vehicle)
		"esc_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.esc_enabled = not _active_vehicle.esc_enabled
				_push_tuning_context(_active_vehicle)
		"speed_steer_toggle":
			if _active_vehicle != null and is_instance_valid(_active_vehicle):
				_active_vehicle.speed_steer_enabled = not _active_vehicle.speed_steer_enabled
				_push_tuning_context(_active_vehicle)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode if (event as InputEventKey).physical_keycode != 0 else (event as InputEventKey).keycode
		if kc == KEY_F7:
			exec_cabin_command("carplay_toggle")
			if _in_vehicle:
				get_viewport().set_input_as_handled()
		elif kc == KEY_ESCAPE and floating_open:
			set_floating_open(false)
			get_viewport().set_input_as_handled()
		elif kc == KEY_MEDIAPLAY or (kc == KEY_K and _in_vehicle):
			exec_cabin_command("media_play_pause")
		elif kc == KEY_MEDIANEXT or (kc == KEY_L and _in_vehicle):
			exec_cabin_command("media_next")
		elif kc == KEY_MEDIAPREVIOUS or (kc == KEY_J and _in_vehicle):
			exec_cabin_command("media_prev")


func _process(dt: float) -> void:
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
	top_zone.mouse_filter = Control.MOUSE_FILTER_PASS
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
		var new_w := clampf(_resize_start_size.x + delta.x, 384.0, 1280.0)
		var new_h := new_w * (9.0 / 16.0)
		_floating_panel.size = Vector2(new_w, new_h)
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
			var scale_v := Vector2(float(CarPlayScreenUIScript.VIEW_W) / sz.x, float(CarPlayScreenUIScript.VIEW_H) / sz.y)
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
