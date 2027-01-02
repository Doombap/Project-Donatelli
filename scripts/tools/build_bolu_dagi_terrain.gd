extends SceneTree

## Headless generator: imports data/maps/bolu_dagi/bolu_dagi_heightmap.r32 (2560x1280 float32)
## into res://scenes/maps/bolu_dagi_terrain_data/ Terrain3D region files (region_size=256, vertex_spacing=8.0).

const R32_PATH := "res://data/maps/bolu_dagi/bolu_dagi_heightmap.r32"
const OUT_DIR := "res://scenes/maps/bolu_dagi_terrain_data"
const GRID_W := 2560
const GRID_H := 1280
const VERTEX_SPACING := 8.0


func _init() -> void:
	print("[BoluDagiTerrain] Starting Terrain3D region bake...")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	if not FileAccess.file_exists(R32_PATH):
		push_error("[BoluDagiTerrain] Missing heightmap: " + R32_PATH)
		quit(1)
		return

	var bytes := FileAccess.get_file_as_bytes(R32_PATH)
	var expected := GRID_W * GRID_H * 4
	if bytes.size() != expected:
		push_error("[BoluDagiTerrain] Bad R32 size: %d (expected %d)" % [bytes.size(), expected])
		quit(1)
		return

	var img := Image.create_from_data(GRID_W, GRID_H, false, Image.FORMAT_RF, bytes)
	if img == null or img.is_empty():
		push_error("[BoluDagiTerrain] Failed to create FORMAT_RF Image")
		quit(1)
		return

	var t3d := Terrain3D.new()
	t3d.region_size = Terrain3D.SIZE_256
	t3d.vertex_spacing = VERTEX_SPACING
	t3d.data_directory = OUT_DIR
	get_root().add_child(t3d)

	var mat := load("res://scenes/maps/tsukuba_terrain_data/material.tres")
	var assets := load("res://scenes/maps/tsukuba_terrain_data/assets.tres")
	if mat != null:
		t3d.material = mat
	if assets != null:
		t3d.assets = assets

	# Wait 2 frames so Terrain3D initializes its internal data & storage
	await process_frame
	await process_frame

	# Position centered at origin: X in [-10240, +10240], Z in [-5120, +5120]
	var origin_pos := Vector3(-float(GRID_W) * VERTEX_SPACING * 0.5, 0.0, -float(GRID_H) * VERTEX_SPACING * 0.5)
	var images: Array[Image] = [img, null, null]
	t3d.data.import_images(images, origin_pos, 0.0, 1.0)
	t3d.data.calc_height_range()
	t3d.data.save_directory(OUT_DIR)

	var rc := t3d.data.get_region_count()
	print("[BoluDagiTerrain] DONE! Saved %d regions to %s" % [rc, OUT_DIR])
	quit(0)
