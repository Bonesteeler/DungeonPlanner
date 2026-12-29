extends GutTest

const EXPORT_DIALOG_SCENE = preload("res://ui/scene_manager/export_dialog.tscn")

var dialog: ExportDialog


func before_each() -> void:
	dialog = EXPORT_DIALOG_SCENE.instantiate()
	add_child_autofree(dialog)


func _scene_with_tile_ids(tile_ids: Array) -> Scene:
	var scene = Scene.new()
	scene.scene_name = 'Floor: "Demo"'
	var layer = TileLayer.new()
	for tile_id in tile_ids:
		var tile = Tile.new()
		tile.id = tile_id
		layer.tiles.append(PlacedTile.new(tile))
	scene.data.layers.append(layer)
	return scene


func test_dialog_lists_tile_counts() -> void:
	dialog.open(_scene_with_tile_ids(["tile_a", "tile_a", "tile_b"]))

	assert_true(dialog.visible)
	assert_eq(dialog.title, 'Details: Floor: "Demo"')
	assert_eq(dialog.rows.get_child_count(), 2)
	assert_false(dialog.empty_label.visible)
	


func test_dialog_shows_empty_label_for_scene_without_tiles() -> void:
	dialog.open(_scene_with_tile_ids([]))

	assert_true(dialog.empty_label.visible)
	assert_eq(dialog.rows.get_child_count(), 0)


func test_view_model_builds_payload_for_copy_all() -> void:
	dialog.open(_scene_with_tile_ids(["tile_a", "tile_a"]))

	assert_true(dialog.copy_all_button.visible)
	assert_eq(
		dialog.view_model.build_export_payload(), [{"tile_id": "tile_a", "count": 2}]
	)
