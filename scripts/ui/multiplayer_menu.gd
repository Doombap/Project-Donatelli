class_name MultiplayerMenu
extends CanvasLayer

## Phase 5 Online Lobby & Garage Switcher Overlay ([ESC])
## Supports GodotSteam P2P Lobbies + immediate ENet LAN / Direct-IP Host & Join.

signal car_selected(preset_key: String)
signal menu_closed()

var _panel: PanelContainer
var _status_label: Label
var _ip_edit: LineEdit
var _port_edit: LineEdit
var _steam_lobby_edit: LineEdit
var _players_label: Label
var is_open: bool = false


func _ready() -> void:
	layer = 20
	visible = false

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.03, 0.05, 0.65)
	add_child(dim)

	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.offset_left = -280
	_panel.offset_right = 280
	_panel.offset_top = -260
	_panel.offset_bottom = 260

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.13, 0.96)
	style.corner_radius_top_left = 14
	style.corner_radius_top_right = 14
	style.corner_radius_bottom_left = 14
	style.corner_radius_bottom_right = 14
	style.border_color = Color(0.20, 0.78, 0.96, 0.55)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.content_margin_left = 22
	style.content_margin_right = 22
	style.content_margin_top = 18
	style.content_margin_bottom = 18
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	_panel.add_child(vb)

	var title := Label.new()
	title.text = "PROJECT DONATELLI — ONLINE & GARAGE"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.28, 0.88, 1.0))
	vb.add_child(title)

	_status_label = Label.new()
	_status_label.text = "Mode: Offline Solo"
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", Color(0.50, 0.92, 0.65))
	vb.add_child(_status_label)

	vb.add_child(HSeparator.new())

	# Quick Car Switcher
	var car_hdr := Label.new()
	car_hdr.text = "Spawn / Enter Vehicle:"
	vb.add_child(car_hdr)

	var car_row := HBoxContainer.new()
	car_row.add_theme_constant_override("separation", 8)
	vb.add_child(car_row)

	for item in [
		{"key": "civic", "label": "Civic EK9 (FWD)"},
		{"key": "supra", "label": "GR Supra (RWD)"},
		{"key": "impreza", "label": "Impreza 22B (AWD)"},
		{"key": "tucson", "label": "Tucson PHEV (SUV)"},
	]:
		var btn := Button.new()
		btn.text = item["label"]
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var key: String = item["key"]
		btn.pressed.connect(func():
			NetworkManager.local_car_preset = key
			car_selected.emit(key)
			toggle_menu(false)
		)
		car_row.add_child(btn)

	vb.add_child(HSeparator.new())

	# ENet Direct IP / LAN Multiplayer
	var enet_hdr := Label.new()
	enet_hdr.text = "LAN / Direct-IP Multiplayer (ENet — Ready Now):"
	vb.add_child(enet_hdr)

	var ip_row := HBoxContainer.new()
	ip_row.add_theme_constant_override("separation", 8)
	vb.add_child(ip_row)

	_ip_edit = LineEdit.new()
	_ip_edit.text = "127.0.0.1"
	_ip_edit.placeholder_text = "Host IP"
	_ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ip_row.add_child(_ip_edit)

	_port_edit = LineEdit.new()
	_port_edit.text = str(NetworkManager.DEFAULT_PORT)
	_port_edit.custom_minimum_size = Vector2(80, 0)
	ip_row.add_child(_port_edit)

	var enet_btns := HBoxContainer.new()
	enet_btns.add_theme_constant_override("separation", 8)
	vb.add_child(enet_btns)

	var host_btn := Button.new()
	host_btn.text = "Host Server"
	host_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_btn.pressed.connect(_on_host_enet)
	enet_btns.add_child(host_btn)

	var join_btn := Button.new()
	join_btn.text = "Join Server"
	join_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_btn.pressed.connect(_on_join_enet)
	enet_btns.add_child(join_btn)

	vb.add_child(HSeparator.new())

	# GodotSteam P2P Section (lazy-connects on demand so Steam Input doesn't hijack solo gamepad)
	var steam_hdr := Label.new()
	var s_state := "CONNECTED (Spacewar 480)" if NetworkManager.steam_available else ("Ready (Click Host/Join to connect Steam)" if NetworkManager.steam_addon_present else "Addon Not Installed")
	steam_hdr.text = "Steam P2P Lobby (GodotSteam): %s" % s_state
	vb.add_child(steam_hdr)

	var steam_row := HBoxContainer.new()
	steam_row.add_theme_constant_override("separation", 8)
	vb.add_child(steam_row)

	var s_host := Button.new()
	s_host.text = "Host Steam Lobby"
	s_host.disabled = not NetworkManager.steam_addon_present
	s_host.pressed.connect(func(): _status_label.text = NetworkManager.host_steam_lobby())
	steam_row.add_child(s_host)

	_steam_lobby_edit = LineEdit.new()
	_steam_lobby_edit.placeholder_text = "Steam Lobby ID"
	_steam_lobby_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	steam_row.add_child(_steam_lobby_edit)

	var s_join := Button.new()
	s_join.text = "Join"
	s_join.disabled = not NetworkManager.steam_addon_present
	s_join.pressed.connect(func():
		var raw_id := _steam_lobby_edit.text.strip_edges()
		if not raw_id.is_valid_int():
			_status_label.text = "Invalid Steam Lobby ID (must be numeric)."
			return
		var lid := int(raw_id)
		_status_label.text = NetworkManager.join_steam_lobby(lid)
	)
	steam_row.add_child(s_join)

	var steam_actions := HBoxContainer.new()
	steam_actions.add_theme_constant_override("separation", 8)
	vb.add_child(steam_actions)

	var s_copy := Button.new()
	s_copy.text = "Copy Lobby ID"
	s_copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s_copy.disabled = not NetworkManager.steam_addon_present
	s_copy.pressed.connect(func():
		if NetworkManager.current_lobby_id != 0:
			DisplayServer.clipboard_set(str(NetworkManager.current_lobby_id))
			_status_label.text = "Copied Lobby ID: %d" % NetworkManager.current_lobby_id
		else:
			_status_label.text = "Host a Steam Lobby first."
	)
	steam_actions.add_child(s_copy)

	var s_inv := Button.new()
	s_inv.text = "Invite Friends"
	s_inv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s_inv.disabled = not NetworkManager.steam_addon_present
	s_inv.pressed.connect(func():
		NetworkManager.open_steam_invite_overlay()
	)
	steam_actions.add_child(s_inv)

	_players_label = Label.new()
	_players_label.text = "Connected Players: Solo"
	_players_label.add_theme_font_size_override("font_size", 12)
	_players_label.add_theme_color_override("font_color", Color(0.75, 0.80, 0.88))
	vb.add_child(_players_label)

	var bottom_row := HBoxContainer.new()
	bottom_row.add_theme_constant_override("separation", 8)
	vb.add_child(bottom_row)

	var disc_btn := Button.new()
	disc_btn.text = "Disconnect"
	disc_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	disc_btn.pressed.connect(func(): NetworkManager.disconnect_session())
	bottom_row.add_child(disc_btn)

	var menu_btn := Button.new()
	menu_btn.text = "Main Menu"
	menu_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu_btn.pressed.connect(func():
		NetworkManager.disconnect_session()
		toggle_menu(false)
		get_tree().change_scene_to_file("res://scenes/ui/main_menu.tscn")
	)
	bottom_row.add_child(menu_btn)

	var resume_btn := Button.new()
	resume_btn.text = "Resume [ESC]"
	resume_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resume_btn.pressed.connect(func(): toggle_menu(false))
	bottom_row.add_child(resume_btn)

	NetworkManager.status_changed.connect(_on_status_changed)
	_on_status_changed(NetworkManager.get_status_text())


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_menu"):
		toggle_menu(not is_open)
		get_viewport().set_input_as_handled()


func toggle_menu(open: bool) -> void:
	is_open = open
	visible = open
	var p := get_parent()
	if p != null and p.has_method("sync_mouse_mode"):
		p.sync_mouse_mode()
	elif DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED)
	if not open:
		menu_closed.emit()


func _on_host_enet() -> void:
	var raw_port := _port_edit.text.strip_edges()
	var port := clampi(int(raw_port), 1024, 65535) if raw_port.is_valid_int() else NetworkManager.DEFAULT_PORT
	_port_edit.text = str(port)
	var res := NetworkManager.host_enet(port)
	if res != "OK":
		_status_label.text = res


func _on_join_enet() -> void:
	var ip := _ip_edit.text.strip_edges()
	if ip.is_empty():
		ip = "127.0.0.1"
	var raw_port := _port_edit.text.strip_edges()
	var port := clampi(int(raw_port), 1024, 65535) if raw_port.is_valid_int() else NetworkManager.DEFAULT_PORT
	_port_edit.text = str(port)
	var res := NetworkManager.join_enet(ip, port)
	if res != "OK":
		_status_label.text = res


func _on_status_changed(text: String) -> void:
	_status_label.text = text
	var names: Array[String] = []
	for pid in NetworkManager.peers:
		names.append(str(NetworkManager.peers[pid].get("name", "Peer")))
	_players_label.text = "Connected Players: " + (", ".join(names) if not names.is_empty() else "Solo")
