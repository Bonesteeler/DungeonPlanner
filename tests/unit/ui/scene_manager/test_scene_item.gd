extends GutTest

const SCENE_ITEM_SCENE = preload("res://ui/scene_manager/scene_item.tscn")
const UPLOAD_SCENES_SCENE = preload("res://ui/cloud/upload_scenes.tscn")


func test_details_and_export_visibility_follow_enabled_flags() -> void:
	var item: SceneItem = SCENE_ITEM_SCENE.instantiate()
	item.details_enabled = false
	item.export_enabled = false
	add_child_autofree(item)

	assert_false(item.get_node("%Details").visible)
	assert_false(item.get_node("%Export").visible)

	item.details_enabled = true
	item.export_enabled = true
	assert_true(item.get_node("%Details").visible)
	assert_true(item.get_node("%Export").visible)


func test_details_button_emits_details_pressed_with_scene_id() -> void:
	var item: SceneItem = SCENE_ITEM_SCENE.instantiate()
	item.set_id("scene_123")
	add_child_autofree(item)
	watch_signals(item)

	item.get_node("%Details").pressed.emit()

	assert_signal_emitted_with_parameters(item, "details_pressed", ["scene_123"])


func test_upload_scenes_panel_hides_export_and_keeps_details_visible() -> void:
	var panel: UploadScenesPanel = UPLOAD_SCENES_SCENE.instantiate()
	add_child_autofree(panel)
	var scene := Scene.new()
	scene.id = "scene_1"
	scene.scene_name = "Scene 1"

	panel.set_scenes([scene])

	var items = panel.upload_list_container.get_children()
	assert_eq(items.size(), 1)
	assert_true(items[0].get_node("%Details").visible)
	assert_false(items[0].get_node("%Export").visible)
