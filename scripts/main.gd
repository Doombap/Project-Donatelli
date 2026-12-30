class_name MainGame
extends Node3D

## Root orchestrator for Project Donatelli:
## - Loads the CSG Test World
## - Spawns all 4 real-world test vehicles in the paddock (Civic EK9 FWD, GR Supra RWD, Impreza 22B AWD, Tucson PHEV AWD)
## - Spawns the OnFootPlayer with seamless Enter/Exit vehicle transitions
## - Connects live telemetry to the 2D HUD, CarPlay, and 3D dashboards
## - Spawns & syncs remote player vehicles via NetworkManager (GodotSteam / ENet)
## - Provides centralized modal/mouse-capture coordination so overlays never fight over cursor or [ESC]

const CarPlaySystemScript := preload("res://scripts/ui/carplay_system.gd")

@export var load_test_world: bool = true
@export var spawn_origin: Vector3 = Vector3.ZERO
@export var spawn_yaw_deg: float = 0.0

var test_world: Node3D
var player: OnFootPlayer
var hud: HudOverlay
var mp_menu: MultiplayerMenu
var carplay: Node
var active_vehicle: VehicleController = null

var local_vehicles: Dictionary = {} ## preset_key -> VehicleController
var remote_vehicles: Dictionary = {} ## peer_id -> VehicleController
var _next_vehicle_id: int = 1


func _ready() -> void:
	# 1. Load CSG Test World (disabled on custom Terrain3D maps)
	if load_test_world:
		var world_scene := load("res://scenes/test_world/test_world.tscn") as PackedScene
		if world_scene:
			test_world = world_scene.instantiate()
			add_child(test_world)

	# 2. Spawn all 4 real-world test cars symmetrically centered inside track road width
	#    (Test World: 4.8 m spacing; Tsukuba 13.6 m / Touge 12.0 m: 3.05 m spacing => outer edges +-5.5 m)
	var spawn_basis := Basis(Vector3.UP, deg_to_rad(spawn_yaw_deg))
	var spacing := 4.8 if load_test_world else 3.05
	_spawn_paddock_vehicle("civic", spawn_origin + spawn_basis * Vector3(-1.5 * spacing, 0.55, 0.0), spawn_yaw_deg)
	_spawn_paddock_vehicle("supra", spawn_origin + spawn_basis * Vector3(-0.5 * spacing, 0.55, 0.0), spawn_yaw_deg)
	_spawn_paddock_vehicle("impreza", spawn_origin + spawn_basis * Vector3(0.5 * spacing, 0.55, 0.0), spawn_yaw_deg)
	_spawn_paddock_vehicle("tucson", spawn_origin + spawn_basis * Vector3(1.5 * spacing, 0.65, 0.0), spawn_yaw_deg)

	# 3. Spawn OnFootPlayer in front of the paddock cars
	player = OnFootPlayer.new()
	player.name = "OnFootPlayer"
	player.position = spawn_origin + spawn_basis * Vector3(0.0, 0.15, 6.0)
	player.rotation_degrees.y = spawn_yaw_deg
	add_child(player)

	# 4. Build 2D HUD & Multiplayer Menu
	hud = HudOverlay.new()
	hud.name = "HudOverlay"
	add_child(hud)

	mp_menu = MultiplayerMenu.new()
	mp_menu.name = "MultiplayerMenu"
	add_child(mp_menu)

	carplay = CarPlaySystemScript.new()
	carplay.name = "CarPlaySystem"
	add_child(carplay)
	for car_node in local_vehicles.values():
		carplay.mount_on_vehicle(car_node)

	# Wire signals
	player.interact_prompt_changed.connect(hud.set_interact_prompt)
	player.entered_vehicle.connect(_on_player_entered_vehicle)
	player.exited_vehicle.connect(_on_player_exited_vehicle)
	mp_menu.car_selected.connect(_on_menu_car_selected)

	NetworkManager.status_changed.connect(hud.set_network_status)
	NetworkManager.peer_joined_game.connect(_on_remote_peer_joined)
	NetworkManager.peer_left_game.connect(_on_remote_peer_left)
	NetworkManager.vehicle_state_received.connect(_on_remote_vehicle_state)

	# Sync existing lobby status & already-connected peers when transitioning from MainMenu
	hud.set_network_status(NetworkManager.get_status_text())
	if NetworkManager.is_online():
		var my_id := multiplayer.get_unique_id()
		for pid in NetworkManager.peers.keys():
			if int(pid) != my_id:
				_on_remote_peer_joined(int(pid), NetworkManager.peers[pid])

	# Auto-enter vehicle selected in Main Menu
	if NetworkManager.pending_auto_enter_car != "" and local_vehicles.has(NetworkManager.pending_auto_enter_car):
		var chosen_car: String = NetworkManager.pending_auto_enter_car
		NetworkManager.pending_auto_enter_car = ""
		call_deferred("_on_menu_car_selected", chosen_car)


func is_any_modal_open() -> bool:
	if mp_menu != null and mp_menu.is_open:
		return true
	if hud != null and hud.has_method("is_seat_panel_open") and hud.is_seat_panel_open():
		return true
	if carplay != null and carplay.has_method("is_ui_modal_open") and carplay.is_ui_modal_open():
		return true
	return false


func sync_mouse_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if is_any_modal_open():
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	else:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _spawn_paddock_vehicle(preset_key: String, spawn_pos: Vector3, yaw_deg: float = 0.0) -> VehicleController:
	var car := VehicleController.new()
	car.name = "Vehicle_" + preset_key
	car.vehicle_preset = preset_key
	car.vehicle_id = _next_vehicle_id
	_next_vehicle_id += 1
	car.position = spawn_pos
	car.rotation_degrees.y = yaw_deg
	car.add_to_group("vehicles")
	add_child(car)
	local_vehicles[preset_key] = car
	return car


func _on_player_entered_vehicle(vehicle: VehicleController) -> void:
	active_vehicle = vehicle
	hud.set_active_vehicle(vehicle)
	hud.set_in_vehicle(true)
	if not vehicle.telemetry_updated.is_connected(hud.update_vehicle_telemetry):
		vehicle.telemetry_updated.connect(hud.update_vehicle_telemetry)
	if carplay != null:
		carplay.set_active_vehicle(vehicle)
		if not vehicle.telemetry_updated.is_connected(carplay.update_vehicle_telemetry):
			vehicle.telemetry_updated.connect(carplay.update_vehicle_telemetry)
	NetworkManager.update_local_car_preset(vehicle.vehicle_preset)


func _on_player_exited_vehicle(vehicle: VehicleController) -> void:
	active_vehicle = null
	hud.set_active_vehicle(null)
	hud.set_in_vehicle(false)
	if vehicle.telemetry_updated.is_connected(hud.update_vehicle_telemetry):
		vehicle.telemetry_updated.disconnect(hud.update_vehicle_telemetry)
	if carplay != null:
		carplay.set_active_vehicle(null)
		if vehicle.telemetry_updated.is_connected(carplay.update_vehicle_telemetry):
			vehicle.telemetry_updated.disconnect(carplay.update_vehicle_telemetry)
	sync_mouse_mode()


func _on_menu_car_selected(preset_key: String) -> void:
	if not local_vehicles.has(preset_key):
		return
	var target: VehicleController = local_vehicles[preset_key]
	if player.current_vehicle == target:
		return
	if player.current_vehicle != null:
		player.exit_current_vehicle()
	player.enter_vehicle(target)


# --- Phase 5 Remote Peer Vehicle Spawning & Sync ---

func _on_remote_peer_joined(peer_id: int, info: Dictionary) -> void:
	if peer_id == multiplayer.get_unique_id():
		return
	var preset: String = str(info.get("car_preset", "civic"))
	if not VehicleConfig.PRESET_PATHS.has(preset):
		preset = "civic"
	if remote_vehicles.has(peer_id):
		var existing: VehicleController = remote_vehicles[peer_id]
		if is_instance_valid(existing) and existing.vehicle_preset != preset:
			var saved_xf := existing.global_transform
			existing.load_vehicle(preset)
			existing.is_remote = true
			existing.freeze = true
			existing.set_controlled(false)
			existing.global_transform = saved_xf
		return
	var spawn_basis := Basis(Vector3.UP, deg_to_rad(spawn_yaw_deg))
	var car := VehicleController.new()
	car.name = "RemoteVehicle_%d" % peer_id
	car.vehicle_preset = preset
	car.vehicle_id = peer_id
	car.is_remote = true
	car.freeze = true
	car.owner_peer_id = peer_id
	car.position = spawn_origin + spawn_basis * Vector3(float(remote_vehicles.size() - 1) * 3.5, 0.55, -7.0)
	car.rotation_degrees.y = spawn_yaw_deg
	add_child(car)
	car.set_controlled(false)
	remote_vehicles[peer_id] = car


func _on_remote_peer_left(peer_id: int) -> void:
	if remote_vehicles.has(peer_id):
		var car: VehicleController = remote_vehicles[peer_id]
		if is_instance_valid(car):
			car.queue_free()
		remote_vehicles.erase(peer_id)


func _on_remote_vehicle_state(peer_id: int, _vehicle_id: int, state: Dictionary) -> void:
	if not remote_vehicles.has(peer_id):
		_on_remote_peer_joined(peer_id, NetworkManager.peers.get(peer_id, {"car_preset": "civic"}))
	var car: VehicleController = remote_vehicles[peer_id]
	if is_instance_valid(car):
		car.push_network_state(state)
