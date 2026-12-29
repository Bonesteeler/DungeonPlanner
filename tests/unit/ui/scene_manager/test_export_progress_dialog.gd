extends GutTest

const EXPORT_PROGRESS_DIALOG_SCENE = preload("res://ui/scene_manager/export_progress_dialog.tscn")
const TEST_DIR = "user://Meshes/test_export_progress_dialog"
const OUTPUT_PATH = "user://test_export_progress_dialog.3mf"


class BlockingExporter extends ThreeMFExporter:
	var export_started := Semaphore.new()
	var finish_export := Semaphore.new()

	func export_scene(_scene: Scene, _output_path: String) -> Dictionary:
		export_started.post()
		finish_export.wait()
		return _cancellation_result()

	func cancel_export() -> void:
		super.cancel_export()
		finish_export.post()


class FailingStartExporter extends ThreeMFExporter:
	func start_export(_scene: Scene, _output_path: String) -> Error:
		return ERR_BUSY


var dialog: ExportProgressDialog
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

	dialog = EXPORT_PROGRESS_DIALOG_SCENE.instantiate()
	add_child_autofree(dialog)
	dialog.set_exporter(ThreeMFExporter.new(resources))
	dialog.export_file_dialog.use_native_dialog = false


func after_each() -> void:
	if FileAccess.file_exists(OUTPUT_PATH):
		DirAccess.remove_absolute(OUTPUT_PATH)
	DirAccess.remove_absolute(TEST_DIR.path_join("tile.res"))
	DirAccess.remove_absolute(TEST_DIR)


func _scene() -> Scene:
	var scene = Scene.new()
	scene.scene_name = 'Floor: "Demo"'
	var layer = TileLayer.new()
	layer.tiles.append(PlacedTile.new(tile, Vector2(2, 3), Vector3(0, 90, 0)))
	scene.data.layers.append(layer)
	return scene


func test_open_shows_export_label_cancel_button_and_file_selector() -> void:
	var scene := _scene()
	dialog.open(scene)

	assert_true(dialog.visible)
	assert_eq(dialog.export_label.text, "Export Floor: \"Demo\"")
	assert_eq(dialog.cancel_button.text, "Cancel")
	assert_false(dialog.cancel_button.disabled)
	assert_true(dialog.export_file_dialog.visible)
	assert_true(dialog.export_file_dialog.current_file.ends_with(".3mf"))
	assert_false(dialog.export_file_dialog.current_file.contains(":"))
	dialog.export_file_dialog.hide()


func test_successful_export_closes_dialog_and_writes_archive() -> void:
	dialog.open(_scene())
	dialog._on_export_file_selected(OUTPUT_PATH)

	assert_true(dialog.export_in_progress)
	await wait_until(func(): return not dialog.export_in_progress, 5.0)

	assert_false(dialog.visible)
	assert_true(FileAccess.file_exists(OUTPUT_PATH))


func test_failed_export_shows_error_and_ok_button_closes_dialog() -> void:
	var scene := _scene()
	var missing_tile = Tile.new()
	missing_tile.id = "missing"
	scene.data.layers[0].tiles[0] = PlacedTile.new(missing_tile)
	dialog.open(scene)

	dialog._on_export_file_selected(OUTPUT_PATH)
	await wait_until(func(): return not dialog.export_in_progress, 5.0)

	assert_true(dialog.visible)
	assert_string_contains(dialog.export_label.text, "missing")
	assert_eq(dialog.cancel_button.text, "Ok")
	assert_false(dialog.cancel_button.disabled)
	assert_false(FileAccess.file_exists(OUTPUT_PATH))

	dialog._on_cancel_button_pressed()
	assert_false(dialog.visible)


func test_failed_thread_start_shows_error_and_ok_button() -> void:
	dialog.set_exporter(FailingStartExporter.new(resources))
	dialog.open(_scene())

	dialog._on_export_file_selected(OUTPUT_PATH)

	assert_false(dialog.export_in_progress)
	assert_true(dialog.visible)
	assert_string_contains(dialog.export_label.text, "Could not start")
	assert_eq(dialog.cancel_button.text, "Ok")


func test_cancel_button_stops_export_thread_and_shows_ok() -> void:
	var blocking_exporter := BlockingExporter.new(resources)
	dialog.set_exporter(blocking_exporter)
	dialog.open(_scene())

	dialog._on_export_file_selected(OUTPUT_PATH)
	await wait_until(func(): return blocking_exporter.export_started.try_wait(), 1.0)

	dialog._on_cancel_button_pressed()

	assert_true(dialog.export_in_progress)
	assert_true(dialog.cancel_button.disabled)
	await wait_until(func(): return not dialog.export_in_progress, 5.0)

	assert_true(dialog.visible)
	assert_eq(dialog.export_label.text, "3MF export canceled.")
	assert_eq(dialog.cancel_button.text, "Ok")
	assert_false(dialog.cancel_button.disabled)
	assert_false(FileAccess.file_exists(OUTPUT_PATH))

	dialog._on_cancel_button_pressed()
	assert_false(dialog.visible)


func test_canceling_file_selector_closes_dialog_without_exporting() -> void:
	dialog.open(_scene())

	dialog._on_export_file_dialog_canceled()

	assert_false(dialog.visible)
	assert_false(dialog.export_in_progress)
	assert_false(FileAccess.file_exists(OUTPUT_PATH))
