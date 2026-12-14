extends GutTest

const SPACE_SCENE = preload("res://scene_builder/board/space.tscn")
const TEST_MESH_PATH = "res://tests/test_data/test_mesh.tres"

var board: Board
var occupied_space: Space
var origin_space: Space
var other_occupied_space: Space
var outside_space: Space
var tile: Tile
var view_model: SceneBuilderViewModel


func before_each() -> void:
	board = Board.new()
	add_child_autofree(board)
	view_model = SceneBuilderViewModel.new()
	board.vm = view_model
	board.layer_vm = view_model.selected_layer
	board.current_tool = CustomEnums.ToolType.REMOVE_TILE

	var spaces = []
	for x in 3:
		var row = []
		for z in 3:
			row.append(_create_space(x, z))
		spaces.append(row)
	board.board_nodes = spaces
	origin_space = spaces[0][0]
	occupied_space = spaces[1][0]
	other_occupied_space = spaces[1][1]
	outside_space = spaces[2][2]

	tile = Tile.new()
	tile.id = "test_tile"
	tile.name = "Test Tile"
	tile.mesh_path = TEST_MESH_PATH
	tile.x_size = 2
	tile.y_size = 2
	var tile_vm = SceneTileViewModel.new()
	tile_vm.set_tile(tile)
	board.layer_vm.set_tile_at(0, 0, tile_vm)
	origin_space.set_view_model(tile_vm.duplicate())


func _create_space(x: int, z: int) -> Space:
	var space = SPACE_SCENE.instantiate() as Space
	space.x = x
	space.z = z
	board.add_child(space)
	space.set_preview_vm(view_model.selected_tile)
	return space


func _press(space: Space) -> void:
	board.on_space_hover_enter(space)
	board.on_space_clicked(space, space.x, space.z)


func _release() -> void:
	var event = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = false
	board._input(event)


func test_delete_on_release_from_non_origin_space() -> void:
	_press(occupied_space)

	assert_not_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.ERROR_MATERIAL)
	assert_eq(board.pending_remove_space, origin_space)

	_release()

	assert_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_eq(origin_space.mesh_node.mesh, SpaceMesh.EMPTY_SPACE_MESH)
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.SPACE_MATERIAL)
	assert_null(board.pending_remove_space)
	assert_null(board.hovered_space)

	board.on_space_hover_exit(occupied_space)
	assert_eq(origin_space.mesh_node.mesh, SpaceMesh.EMPTY_SPACE_MESH)
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.SPACE_MATERIAL)


func test_deleted_tile_is_hidden_when_layer_is_deselected() -> void:
	for x in Board.START_ROWS:
		if x == board.board_nodes.size():
			board.board_nodes.append([])
		while board.board_nodes[x].size() < Board.START_COLS:
			board.board_nodes[x].append(outside_space)

	board.layer_vm.set_selected(true)
	board.update_board_selected()
	_press(occupied_space)
	_release()

	board.layer_vm.set_selected(false)
	board.update_board_selected()

	assert_false(origin_space.mesh_node.visible)

	board.layer_vm.set_selected(true)
	board.update_board_selected()
	assert_true(origin_space.mesh_node.visible)


func test_moving_off_tile_before_release_cancels_delete() -> void:
	_press(occupied_space)
	board.on_space_hover_exit(occupied_space)

	assert_not_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_eq(origin_space.mesh_node.mesh, origin_space.vm.mesh)
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.DEFAULT_MATERIAL)
	assert_null(board.hovered_space)

	_release()

	assert_not_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.DEFAULT_MATERIAL)
	assert_null(board.pending_remove_space)


func test_moving_within_tile_still_deletes_on_release() -> void:
	_press(occupied_space)
	board.on_space_hover_exit(occupied_space)
	board.on_space_hover_enter(other_occupied_space)

	assert_eq(board.hovered_space, origin_space)
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.ERROR_MATERIAL)

	_release()

	assert_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_eq(origin_space.mesh_node.mesh, SpaceMesh.EMPTY_SPACE_MESH)
	assert_null(board.hovered_space)


func test_release_after_entering_empty_space_does_not_delete() -> void:
	_press(occupied_space)
	board.on_space_hover_exit(occupied_space)
	board.on_space_hover_enter(outside_space)
	_release()

	assert_not_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_eq(origin_space.mesh_node.get_active_material(0), SpaceMesh.DEFAULT_MATERIAL)
	assert_null(board.pending_remove_space)


func test_select_still_selects_on_mouse_down() -> void:
	board.current_tool = CustomEnums.ToolType.SELECT_TILE
	watch_signals(board)

	_press(occupied_space)

	assert_signal_emitted(board, "tile_selected")
	assert_not_null(board.layer_vm.get_origin_tile(Vector2(0, 0)))
	assert_null(board.pending_remove_space)
