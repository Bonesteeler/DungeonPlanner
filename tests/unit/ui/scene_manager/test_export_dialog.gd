extends GutTest

const EXPORT_DIALOG_SCENE = preload("res://ui/scene_manager/export_dialog.tscn")
const TEST_DIR = "user://Meshes/test_export_dialog"
const OUTPUT_PATH = "user://test_export_dialog.3mf"

var dialog: ExportDialog
var resources: TileResources
var tile: Tile


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3.ZERO, Vector3(50, 0, 0), Vector3(0, 50, 0)]
	)
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mesh_path = TEST_DIR + "/tile.res"
	ResourceSaver.save(mesh, mesh_path)

	tile = Tile.new()
	tile.id = "tile_a"
	tile.name = "Tile A"
	tile.mesh_path = mesh_path
	tile.x_size = 1
	tile.y_size = 1
	var tile_set = DragonbiteTileSet.new()
	tile_set.tiles.append(tile)
	resources = TileResources.new(false)
	autofree(resources)
	resources.add_set(tile_set)

	dialog = EXPORT_DIALOG_SCENE.instantiate()
	add_child_autofree(dialog)
	dialog.exporter = ThreeMFExporter.new(resources)
	dialog.export_3mf_dialog.use_native_dialog = false


func after_each() -> void:
	delete_directory(TEST_DIR)
	if FileAccess.file_exists(OUTPUT_PATH):
		DirAccess.remove_absolute(OUTPUT_PATH)


func delete_directory(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null:
		return
	directory.list_dir_begin()
	var item = directory.get_next()
	while item != "":
		directory.remove(item)
		item = directory.get_next()
	directory.list_dir_end()
	DirAccess.remove_absolute(path)


func _scene() -> Scene:
	var scene = Scene.new()
	scene.scene_name = 'Floor: "Demo"'
	var layer = TileLayer.new()
	layer.tiles.append(PlacedTile.new(tile, Vector2(2, 3), Vector3(0, 90, 0)))
	scene.data.layers.append(layer)
	return scene


func test_dialog_exports_selected_file_and_shows_success() -> void:
	dialog.open(_scene())
	dialog.hide()

	dialog._on_export_3mf_pressed()

	assert_true(dialog.export_3mf_dialog.visible)
	assert_true(dialog.export_3mf_dialog.current_file.ends_with(".3mf"))
	assert_false(dialog.export_3mf_dialog.current_file.contains(":"))
	dialog.export_3mf_dialog.hide()

	dialog._on_export_3mf_file_selected(OUTPUT_PATH)

	assert_true(FileAccess.file_exists(OUTPUT_PATH))
	assert_eq(dialog.export_status_label.text, "3MF exported successfully.")
	assert_true(dialog.export_status_label.visible)
	var reader := ZIPReader.new()
	assert_eq(reader.open(OUTPUT_PATH), OK)
	reader.close()


func test_dialog_shows_missing_tile_error_after_selecting_file() -> void:
	var scene = _scene()
	var missing_tile = Tile.new()
	missing_tile.id = "missing"
	scene.data.layers[0].tiles[0] = PlacedTile.new(missing_tile)
	dialog.open(scene)
	dialog.hide()
	dialog.export_3mf_dialog.hide()

	dialog._on_export_3mf_pressed()

	assert_true(dialog.export_3mf_dialog.visible)
	dialog.export_3mf_dialog.hide()
	dialog._on_export_3mf_file_selected(OUTPUT_PATH)

	assert_string_contains(dialog.export_status_label.text, "missing")
	assert_true(dialog.export_status_label.visible)
	assert_false(FileAccess.file_exists(OUTPUT_PATH))
