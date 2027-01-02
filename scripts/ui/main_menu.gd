class_name MainMenu
extends Control

## Modern dark motorsport Main Menu for Project Donatelli.
## Lets players pick a circuit/map, starting vehicle, or jump into Online/LAN before driving.

const MAPS: Array[Dictionary] = [
	{
		"name": "Bolu Dağı 1:1 (D-100 & O-4)",
		"sub": "Gerçek Uydu DEM + OSM · Tünel & Viyadükler",
		"path": "res://scenes/maps/bolu_dagi.tscn",
		"tag": "GERÇEK",
	},
	{
		"name": "Tsukuba Circuit TC2000",
		"sub": "1:1 Japon Pisti · 2,044 m · Canlı Tur Sayacı",
		"path": "res://scenes/maps/tsukuba_tc2000.tscn",
		"tag": "PİST",
	},
	{
		"name": "Alpine Touge",
		"sub": "Dağ Yolu Döngüsü · Terrain3D · Virajlı",
		"path": "res://scenes/maps/touge_sample_map.tscn",
		"tag": "TOUGE",
	},
	{
		"name": "Test Ground & Drift",
		"sub": "Geniş Test Alanı & Drift Pisti",
		"path": "res://scenes/main.tscn",
		"tag": "TEST",
	},
	{
		"name": "Virtual Test Bench",
		"sub": "Otomatik Telemetri & Fizik Doğrulama Aracı",
		"path": "res://scenes/tools/virtual_test_bench.tscn",
		"tag": "DEV",
	},
]

const CARS: Array[Dictionary] = [
	{
		"id": "impreza",
		"name": "1998 Subaru Impreza 22B STi",
		"sub": "AWD · EJ22G Turbo · 280 HP · DCCD",
		"tag": "AWD",
	},
	{
		"id": "supra",
		"name": "2025 Toyota GR Supra 3.0 (ADRO)",
		"sub": "RWD · B58 Turbo · 382 HP · Active LSD",
		"tag": "RWD",
	},
	{
		"id": "civic",
		"name": "2000 Honda Civic Type R (EK9)",
		"sub": "FWD · B16B VTEC · 185 HP · Helical LSD",
		"tag": "FWD",
	},
	{
		"id": "tucson",
		"name": "2025 Hyundai Tucson Plug-in Hybrid",
		"sub": "AWD · 1.6T PHEV · 282 HP · 6AT",
		"tag": "SUV",
	},
]

const ACCENT: Color = Color(0.96, 0.52, 0.14)
const BG_DARK: Color = Color(0.055, 0.065, 0.085)
const CARD_BG: Color = Color(0.10, 0.115, 0.145, 0.96)
const CARD_SEL: Color = Color(0.16, 0.125, 0.095, 0.98)
const BORDER_IDLE: Color = Color(0.22, 0.25, 0.31, 0.85)

var _selected_map_idx: int = 0
var _selected_car_idx: int = 0
var _map_btns: Array[Button] = []
var _car_btns: Array[Button] = []
var _online_panel: PanelContainer = null
var _ip_input: LineEdit = null
var _status_lbl: Label = null
var _start_btn: Button = null


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_refresh_selection_styles()
	if NetworkManager != null:
		if not NetworkManager.status_changed.is_connected(_on_net_status):
			NetworkManager.status_changed.connect(_on_net_status)
		if NetworkManager.is_online() and _status_lbl != null:
			_status_lbl.text = NetworkManager.get_status_text()


func _build_ui() -> void:
	var bg: ColorRect = ColorRect.new()
	bg.color = BG_DARK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# Subtle top amber accent line
	var accent_bar: ColorRect = ColorRect.new()
	accent_bar.color = ACCENT
	accent_bar.anchor_left = 0.0
	accent_bar.anchor_right = 1.0
	accent_bar.offset_top = 0.0
	accent_bar.offset_bottom = 4.0
	add_child(accent_bar)

	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 64)
	margin.add_theme_constant_override("margin_right", 64)
	margin.add_theme_constant_override("margin_top", 44)
	margin.add_theme_constant_override("margin_bottom", 38)
	add_child(margin)

	var root_vb: VBoxContainer = VBoxContainer.new()
	root_vb.add_theme_constant_override("separation", 26)
	margin.add_child(root_vb)

	# Header
	var header_vb: VBoxContainer = VBoxContainer.new()
	header_vb.add_theme_constant_override("separation", 4)
	root_vb.add_child(header_vb)

	var title_lbl: Label = Label.new()
	title_lbl.text = "PROJECT DONATELLI"
	title_lbl.add_theme_font_size_override("font_size", 46)
	title_lbl.add_theme_color_override("font_color", Color(0.97, 0.98, 1.0))
	header_vb.add_child(title_lbl)

	var sub_lbl: Label = Label.new()
	sub_lbl.text = "Jolt 120 Hz Fizik  ·  Firing Order 96 kHz Ses  ·  Gerçek Zamanlı Telemetri"
	sub_lbl.add_theme_font_size_override("font_size", 16)
	sub_lbl.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	header_vb.add_child(sub_lbl)

	# Main 2-column selector
	var cols: HBoxContainer = HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 34)
	root_vb.add_child(cols)

	# Left Column: Maps
	var map_col: VBoxContainer = VBoxContainer.new()
	map_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_col.add_theme_constant_override("separation", 12)
	cols.add_child(map_col)

	var map_hdr: Label = Label.new()
	map_hdr.text = "HARİTA SEÇİMİ"
	map_hdr.add_theme_font_size_override("font_size", 14)
	map_hdr.add_theme_color_override("font_color", ACCENT)
	map_col.add_child(map_hdr)

	for i: int in range(MAPS.size()):
		var m: Dictionary = MAPS[i]
		var btn: Button = _make_card_button(str(m["tag"]), str(m["name"]), str(m["sub"]))
		var idx: int = i
		btn.pressed.connect(func():
			_selected_map_idx = idx
			_refresh_selection_styles()
		)
		map_col.add_child(btn)
		_map_btns.append(btn)

	# Right Column: Cars + Online collapsible panel
	var car_col: VBoxContainer = VBoxContainer.new()
	car_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	car_col.add_theme_constant_override("separation", 12)
	cols.add_child(car_col)

	var car_hdr: Label = Label.new()
	car_hdr.text = "BAŞLANGIÇ ARACI"
	car_hdr.add_theme_font_size_override("font_size", 14)
	car_hdr.add_theme_color_override("font_color", ACCENT)
	car_col.add_child(car_hdr)

	for i: int in range(CARS.size()):
		var c: Dictionary = CARS[i]
		var btn: Button = _make_card_button(str(c["tag"]), str(c["name"]), str(c["sub"]))
		var idx: int = i
		btn.pressed.connect(func():
			_selected_car_idx = idx
			_refresh_selection_styles()
		)
		car_col.add_child(btn)
		_car_btns.append(btn)

	# Online / LAN Quick Panel (initially hidden)
	_online_panel = PanelContainer.new()
	_online_panel.visible = false
	var op_sb: StyleBoxFlat = StyleBoxFlat.new()
	op_sb.bg_color = Color(0.085, 0.10, 0.13, 0.96)
	op_sb.border_color = BORDER_IDLE
	op_sb.set_border_width_all(1)
	op_sb.set_corner_radius_all(12)
	op_sb.content_margin_left = 14
	op_sb.content_margin_right = 14
	op_sb.content_margin_top = 10
	op_sb.content_margin_bottom = 10
	_online_panel.add_theme_stylebox_override("panel", op_sb)
	car_col.add_child(_online_panel)

	var op_vb: VBoxContainer = VBoxContainer.new()
	op_vb.add_theme_constant_override("separation", 8)
	_online_panel.add_child(op_vb)

	var op_row: HBoxContainer = HBoxContainer.new()
	op_row.add_theme_constant_override("separation", 8)
	op_vb.add_child(op_row)

	_ip_input = LineEdit.new()
	_ip_input.text = "127.0.0.1"
	_ip_input.placeholder_text = "Host IP (ör. 127.0.0.1)"
	_ip_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	op_row.add_child(_ip_input)

	var host_b: Button = Button.new()
	host_b.text = "Sunucu Kur"
	host_b.custom_minimum_size = Vector2(118, 36)
	_style_flat_btn(host_b, Color(0.18, 0.42, 0.28), Color(0.24, 0.56, 0.36))
	host_b.pressed.connect(func():
		var res: String = NetworkManager.host_enet()
		_status_lbl.text = res if res != "OK" else "LAN Sunucu Kuruldu (Port 7777)"
	)
	op_row.add_child(host_b)

	var join_b: Button = Button.new()
	join_b.text = "Katıl"
	join_b.custom_minimum_size = Vector2(88, 36)
	_style_flat_btn(join_b, Color(0.18, 0.32, 0.54), Color(0.24, 0.42, 0.68))
	join_b.pressed.connect(func():
		var res: String = NetworkManager.join_enet(_ip_input.text.strip_edges())
		_status_lbl.text = res if res != "OK" else ("Bağlanılıyor: %s..." % _ip_input.text.strip_edges())
	)
	op_row.add_child(join_b)

	var steam_b: Button = Button.new()
	steam_b.text = "Steam Lobi Kur"
	steam_b.custom_minimum_size = Vector2(132, 36)
	_style_flat_btn(steam_b, Color(0.14, 0.22, 0.34), Color(0.22, 0.34, 0.50))
	steam_b.pressed.connect(func():
		var res: String = NetworkManager.host_steam_lobby()
		if res != "OK":
			_status_lbl.text = res
	)
	op_row.add_child(steam_b)

	# Bottom action bar
	var bot_hb: HBoxContainer = HBoxContainer.new()
	bot_hb.add_theme_constant_override("separation", 14)
	root_vb.add_child(bot_hb)

	_status_lbl = Label.new()
	_status_lbl.text = "Hazır · Offline Solo"
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_lbl.add_theme_font_size_override("font_size", 14)
	_status_lbl.add_theme_color_override("font_color", Color(0.60, 0.67, 0.77))
	bot_hb.add_child(_status_lbl)

	var online_btn: Button = Button.new()
	online_btn.text = "Online / LAN"
	online_btn.custom_minimum_size = Vector2(150, 52)
	online_btn.add_theme_font_size_override("font_size", 16)
	_style_flat_btn(online_btn, Color(0.14, 0.17, 0.22), BORDER_IDLE)
	online_btn.pressed.connect(func():
		_online_panel.visible = not _online_panel.visible
	)
	bot_hb.add_child(online_btn)

	var quit_btn: Button = Button.new()
	quit_btn.text = "Çıkış"
	quit_btn.custom_minimum_size = Vector2(110, 52)
	quit_btn.add_theme_font_size_override("font_size", 16)
	_style_flat_btn(quit_btn, Color(0.16, 0.13, 0.14), Color(0.45, 0.24, 0.26))
	quit_btn.pressed.connect(func(): get_tree().quit())
	bot_hb.add_child(quit_btn)

	_start_btn = Button.new()
	_start_btn.text = "SÜRÜŞE BAŞLA"
	_start_btn.custom_minimum_size = Vector2(240, 52)
	_start_btn.add_theme_font_size_override("font_size", 18)
	_style_flat_btn(_start_btn, ACCENT.darkened(0.08), ACCENT.lightened(0.22))
	_start_btn.pressed.connect(_on_start_pressed)
	bot_hb.add_child(_start_btn)


func _make_card_button(tag: String, title: String, subtitle: String) -> Button:
	var btn: Button = Button.new()
	btn.custom_minimum_size = Vector2(0, 74)
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.text = "  [%s]   %s\n              %s" % [tag, title, subtitle]
	btn.add_theme_font_size_override("font_size", 16)
	btn.add_theme_color_override("font_color", Color(0.93, 0.95, 0.98))
	return btn


func _refresh_selection_styles() -> void:
	for i: int in range(_map_btns.size()):
		var sel: bool = (i == _selected_map_idx)
		_style_flat_btn(_map_btns[i], CARD_SEL if sel else CARD_BG, ACCENT if sel else BORDER_IDLE)
	for i: int in range(_car_btns.size()):
		var sel: bool = (i == _selected_car_idx)
		_style_flat_btn(_car_btns[i], CARD_SEL if sel else CARD_BG, ACCENT if sel else BORDER_IDLE)
	if _start_btn != null:
		var map_tag: String = str(MAPS[_selected_map_idx]["tag"])
		_start_btn.text = "TESTİ AÇ" if map_tag == "DEV" else "SÜRÜŞE BAŞLA"


func _style_flat_btn(btn: Button, bg: Color, border: Color) -> void:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(2 if border == ACCENT else 1)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	var hover_sb: StyleBoxFlat = sb.duplicate() as StyleBoxFlat
	hover_sb.bg_color = bg.lightened(0.08)
	hover_sb.border_color = ACCENT if border != Color(0.45, 0.24, 0.26) else Color(0.85, 0.35, 0.35)
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", hover_sb)
	btn.add_theme_stylebox_override("pressed", hover_sb)
	btn.add_theme_stylebox_override("focus", sb)


func _on_start_pressed() -> void:
	var m_info: Dictionary = MAPS[_selected_map_idx]
	var target_path: String = str(m_info["path"])
	var car_id: String = str(CARS[_selected_car_idx]["id"])
	if NetworkManager != null:
		if str(m_info["tag"]) != "DEV":
			NetworkManager.pending_auto_enter_car = car_id
			NetworkManager.update_local_car_preset(car_id)
		else:
			NetworkManager.pending_auto_enter_car = ""
	get_tree().change_scene_to_file(target_path)


func _on_net_status(txt: String) -> void:
	if _status_lbl != null:
		_status_lbl.text = txt
