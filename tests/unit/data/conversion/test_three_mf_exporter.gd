extends GutTest

const TEST_MESH_DIR = "user://Meshes/test_three_mf_exporter"
const TEST_OUTPUT_DIR = "user://test_three_mf_exporter"
const OUTPUT_PATH = TEST_OUTPUT_DIR + "/scene.3mf"

var exporter: ThreeMFExporter
var resources: TileResources
var tile_set: DragonbiteTileSet


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(TEST_MESH_DIR)
	DirAccess.make_dir_recursive_absolute(TEST_OUTPUT_DIR)
	resources = TileResources.new(false)
	tile_set = DragonbiteTileSet.new()
	tile_set.name = "test_set"
	resources.add_set(tile_set)
	exporter = ThreeMFExporter.new(resources)


func after_each() -> void:
	exporter.cancel_and_wait()
	delete_directory(TEST_MESH_DIR)
	delete_directory(TEST_OUTPUT_DIR)
	resources.free()


func delete_directory(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null:
		return
	directory.list_dir_begin()
	var item = directory.get_next()
	while item != "":
		var full_path = path + "/" + item
		if FileAccess.file_exists(full_path):
			directory.remove(full_path)
		elif DirAccess.dir_exists_absolute(full_path):
			delete_directory(full_path)
			directory.remove(full_path)
		item = directory.get_next()
	directory.list_dir_end()


func _mesh(
	vertices: PackedVector3Array, indices: PackedInt32Array = PackedInt32Array()
) -> ArrayMesh:
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	if not indices.is_empty():
		arrays[Mesh.ARRAY_INDEX] = indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _register_tile(id: String, mesh: Mesh, tile_name: String = "Tile") -> Tile:
	var tile = Tile.new()
	tile.id = id
	tile.name = tile_name
	tile.x_size = 1
	tile.y_size = 1
	if mesh != null:
		tile.mesh_path = TEST_MESH_DIR + "/" + id + ".res"
		ResourceSaver.save(mesh, tile.mesh_path)
	tile_set.tiles.append(tile)
	return tile


func _scene() -> Scene:
	var scene = Scene.new()
	scene.scene_name = "Export test"
	var layer = TileLayer.new()
	layer.id = 0
	scene.data.layers.append(layer)
	return scene


func _place(
	scene: Scene, tile: Tile, position: Vector2, rotation: float, layer_index: int = 0
) -> void:
	var placed = PlacedTile.new(tile, position, Vector3(0, rotation, 0))
	scene.data.layers[layer_index].tiles.append(placed)


func _read_part(path: String, part_path: String) -> String:
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return ""
	var contents = reader.read_file(part_path).get_string_from_utf8()
	reader.close()
	return contents


func _object_path(object_id: int) -> String:
	return "%s/object_%d.model" % [ThreeMFExporter.OBJECTS_DIRECTORY, object_id]


func _elements(xml: String, element_name: String) -> Array[Dictionary]:
	var parser := XMLParser.new()
	parser.open_buffer(xml.to_utf8_buffer())
	var elements: Array[Dictionary] = []
	while parser.read() == OK:
		if parser.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		if parser.get_node_name() != element_name:
			continue
		var attributes: Dictionary = {}
		for index in range(parser.get_attribute_count()):
			attributes[parser.get_attribute_name(index)] = parser.get_attribute_value(index)
		elements.append(attributes)
	return elements


func _default_mesh() -> ArrayMesh:
	return _mesh(PackedVector3Array([Vector3.ZERO, Vector3(50, 0, 0), Vector3(0, 50, 10)]))


func test_export_writes_minimal_millimeter_package() -> void:
	var tile = _register_tile("tile_a", _default_mesh())
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_true(result.success, result.message)
	var reader := ZIPReader.new()
	assert_eq(reader.open(OUTPUT_PATH), OK)
	var files: Array = Array(reader.get_files())
	files.sort()
	assert_eq(
		files,
		[
			"3D/3dmodel.model",
			"3D/Objects/object_1.model",
			"3D/_rels/3dmodel.model.rels",
			"[Content_Types].xml",
			"_rels/.rels",
		]
	)
	reader.close()
	var content_types = _read_part(OUTPUT_PATH, "[Content_Types].xml")
	assert_string_contains(content_types, 'Extension="model"')
	assert_string_contains(content_types, "application/vnd.ms-package.3dmanufacturing-3dmodel+xml")
	var relationships = _read_part(OUTPUT_PATH, "_rels/.rels")
	assert_string_contains(relationships, 'Target="/3D/3dmodel.model"')
	var model = _read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_PATH)
	assert_eq(_elements(model, "model")[0].unit, "millimeter")
	assert_string_contains(
		model, 'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"'
	)
	assert_string_contains(
		model, 'xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06"'
	)
	assert_eq(_elements(model, "model")[0].requiredextensions, "p")
	assert_eq(_elements(model, "component")[0]["p:path"], "/" + _object_path(1))
	for element_name in ["object", "component", "build", "item"]:
		assert_true(_elements(model, element_name)[0].has("p:UUID"))
	var model_relationships = _elements(
		_read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_RELATIONSHIPS_PATH), "Relationship"
	)
	assert_eq(model_relationships.size(), 1)
	assert_eq(model_relationships[0].Target, "/" + _object_path(1))
	assert_eq(
		model_relationships[0].Type,
		"http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"
	)
	var object_model = _read_part(OUTPUT_PATH, _object_path(1))
	assert_eq(_elements(object_model, "model")[0].requiredextensions, "p")
	assert_eq(_elements(object_model, "object").size(), 1)
	assert_true(_elements(object_model, "object")[0].has("p:UUID"))
	assert_eq(_elements(object_model, "mesh").size(), 1)


func test_repeated_tiles_share_one_mesh_and_one_component() -> void:
	var tile_a = _register_tile("tile_a", _default_mesh(), "A")
	var tile_b = _register_tile("tile_b", _default_mesh(), "B")
	var scene = _scene()
	_place(scene, tile_a, Vector2(0, 0), 0)
	_place(scene, tile_a, Vector2(1, 0), 90)
	var second_layer = TileLayer.new()
	second_layer.id = 1
	second_layer.height = 2.5
	scene.data.layers.append(second_layer)
	_place(scene, tile_b, Vector2(2, 3), 180, 1)
	_place(scene, tile_a, Vector2(4, 5), 270, 1)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_true(result.success, result.message)
	var model = _read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_PATH)
	assert_eq(_elements(model, "object").size(), 2)
	assert_eq(_elements(model, "mesh").size(), 0)
	assert_eq(_elements(model, "components").size(), 2)
	assert_eq(_elements(model, "component").size(), 2)
	assert_eq(_elements(model, "item").size(), 4)
	var component_ids: Array = []
	var component_paths: Array = []
	for component in _elements(model, "component"):
		component_ids.append(component.objectid)
		component_paths.append(component["p:path"])
	assert_eq(component_ids, ["1", "3"])
	assert_eq(component_paths, ["/" + _object_path(1), "/" + _object_path(3)])
	var relationships = _elements(
		_read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_RELATIONSHIPS_PATH), "Relationship"
	)
	assert_eq(relationships.size(), 2)
	assert_eq(relationships[0].Target, "/" + _object_path(1))
	assert_eq(relationships[1].Target, "/" + _object_path(3))
	for object_id in [1, 3]:
		var object_model = _read_part(OUTPUT_PATH, _object_path(object_id))
		assert_eq(_elements(object_model, "object").size(), 1)
		assert_eq(_elements(object_model, "mesh").size(), 1)
	var build_object_ids: Array = []
	for item in _elements(model, "item"):
		build_object_ids.append(item.objectid)
	assert_eq(build_object_ids, ["2", "2", "4", "2"])


func test_build_items_use_identity_transforms() -> void:
	var tile = _register_tile("tile_a", _default_mesh())
	var scene = _scene()
	scene.data.layers[0].height = 1.5
	_place(scene, tile, Vector2(0, 0), 0)
	_place(scene, tile, Vector2(1, 0), 90)
	_place(scene, tile, Vector2(2, 3), 180)
	_place(scene, tile, Vector2(4, 5), 270)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_true(result.success, result.message)
	var items = _elements(_read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_PATH), "item")
	for item in items:
		assert_eq(item.transform, "1 0 0 0 1 0 0 0 1 0 0 0")


func test_non_indexed_surfaces_deduplicate_vertices_and_reverse_winding() -> void:
	var a = Vector3(0, 0, 0)
	var b = Vector3(50, 0, 0)
	var c = Vector3(0, 50, 10)
	var d = Vector3(0, 0, 10)
	var mesh = _mesh(PackedVector3Array([a, b, c]))
	var second_arrays = []
	second_arrays.resize(Mesh.ARRAY_MAX)
	second_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([a, c, d])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, second_arrays)
	var tile = _register_tile("tile_a", mesh)
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_true(result.success, result.message)
	var model = _read_part(OUTPUT_PATH, _object_path(1))
	var vertices = _elements(model, "vertex")
	assert_eq(vertices.size(), 4)
	assert_eq(vertices[0], {"x": "0", "y": "0", "z": "0"})
	assert_eq(vertices[1], {"x": "0", "y": "50", "z": "10"})
	assert_eq(vertices[2], {"x": "50", "y": "0", "z": "0"})
	assert_eq(vertices[3], {"x": "0", "y": "0", "z": "10"})
	var triangles = _elements(model, "triangle")
	assert_eq(triangles[0], {"v1": "0", "v2": "1", "v3": "2"})
	assert_eq(triangles[1], {"v1": "0", "v2": "3", "v3": "1"})


func test_indexed_mesh_reuses_indices_and_restores_winding() -> void:
	var mesh = _mesh(
		PackedVector3Array([Vector3.ZERO, Vector3(50, 0, 0), Vector3(0, 50, 0)]),
		PackedInt32Array([0, 1, 2, 0, 2, 1])
	)
	var tile = _register_tile("tile_a", mesh)
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_true(result.success, result.message)
	var model = _read_part(OUTPUT_PATH, _object_path(1))
	assert_eq(_elements(model, "vertex").size(), 3)
	var triangles = _elements(model, "triangle")
	assert_eq(triangles[0], {"v1": "0", "v2": "1", "v3": "2"})
	assert_eq(triangles[1], {"v1": "0", "v2": "2", "v3": "1"})


func test_tile_names_are_xml_escaped_and_geometry_is_deterministic() -> void:
	var tile_name = 'Floor & <Wall> "A"'
	var tile = _register_tile("tile_a", _default_mesh(), tile_name)
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)

	var first_result = exporter.export_scene(scene, OUTPUT_PATH)
	var second_path = TEST_OUTPUT_DIR + "/second.3mf"
	var second_result = exporter.export_scene(scene, second_path)

	assert_true(first_result.success, first_result.message)
	assert_true(second_result.success, second_result.message)
	var first_model = _read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_PATH)
	var second_model = _read_part(second_path, ThreeMFExporter.MODEL_PATH)
	var uuid_regex = RegEx.create_from_string(' p:UUID="[^"]+"')
	assert_eq(uuid_regex.sub(first_model, "", true), uuid_regex.sub(second_model, "", true))
	var first_object = _read_part(OUTPUT_PATH, _object_path(1))
	var second_object = _read_part(second_path, _object_path(1))
	assert_eq(uuid_regex.sub(first_object, "", true), uuid_regex.sub(second_object, "", true))
	assert_string_contains(first_model, "Floor &amp; &lt;Wall&gt; &quot;A&quot;")
	assert_string_contains(first_object, "Floor &amp; &lt;Wall&gt; &quot;A&quot;")
	assert_eq(_elements(first_model, "object")[0].name, tile_name)


func test_empty_scene_exports_without_dangling_references() -> void:
	var result = exporter.export_scene(_scene(), OUTPUT_PATH)

	assert_true(result.success, result.message)
	var model = _read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_PATH)
	assert_eq(_elements(model, "object").size(), 0)
	assert_eq(_elements(model, "component").size(), 0)
	assert_eq(_elements(model, "item").size(), 0)
	var relationships = _elements(
		_read_part(OUTPUT_PATH, ThreeMFExporter.MODEL_RELATIONSHIPS_PATH), "Relationship"
	)
	assert_eq(relationships.size(), 0)


func test_missing_tile_returns_error() -> void:
	var scene = _scene()
	var tile = Tile.new()
	tile.id = "missing"
	_place(scene, tile, Vector2.ZERO, 0)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_false(result.success)
	assert_string_contains(result.message, "missing")
	assert_false(FileAccess.file_exists(OUTPUT_PATH))


func test_invalid_or_empty_mesh_returns_error() -> void:
	var no_path_tile = _register_tile("no_path", null)
	var scene = _scene()
	_place(scene, no_path_tile, Vector2.ZERO, 0)
	var no_path_result = exporter.export_scene(scene, OUTPUT_PATH)
	assert_false(no_path_result.success)
	assert_string_contains(no_path_result.message, "invalid mesh path")

	var empty_tile = _register_tile("empty", ArrayMesh.new())
	scene.data.layers[0].tiles[0] = PlacedTile.new(empty_tile)
	var empty_result = exporter.export_scene(scene, OUTPUT_PATH)
	assert_false(empty_result.success)
	assert_string_contains(empty_result.message, "no mesh surfaces")


func test_non_mesh_resource_returns_error() -> void:
	var tile = Tile.new()
	tile.id = "resource"
	tile.mesh_path = TEST_MESH_DIR + "/resource.res"
	ResourceSaver.save(Resource.new(), tile.mesh_path)
	tile_set.tiles.append(tile)
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_false(result.success)
	assert_string_contains(result.message, "not a mesh")


func test_invalid_triangle_indices_return_error() -> void:
	var mesh = _mesh(
		PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP]), PackedInt32Array([0, 1, 5])
	)
	var tile = _register_tile("tile_a", mesh)
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_false(result.success)
	assert_string_contains(result.message, "does not exist")


func test_output_open_failure_returns_error() -> void:
	var tile = _register_tile("tile_a", _default_mesh())
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)
	var invalid_path = TEST_OUTPUT_DIR + "/missing/scene.3mf"

	var result = exporter.export_scene(scene, invalid_path)

	assert_false(result.success)
	assert_string_contains(result.message, "destination")
	assert_false(FileAccess.file_exists(invalid_path))


func test_cancellation_stops_export_without_creating_archive() -> void:
	var tile = _register_tile("tile_a", _default_mesh())
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)
	exporter.cancel_export()

	var result = exporter.export_scene(scene, OUTPUT_PATH)

	assert_false(result.success)
	assert_eq(result.message, "3MF export canceled.")
	assert_false(FileAccess.file_exists(OUTPUT_PATH))


func test_start_export_owns_worker_and_emits_completion() -> void:
	var tile = _register_tile("tile_a", _default_mesh())
	var scene = _scene()
	_place(scene, tile, Vector2.ZERO, 0)
	watch_signals(exporter)

	var start_error := exporter.start_export(scene, OUTPUT_PATH)

	assert_eq(start_error, OK)
	assert_true(exporter.is_export_in_progress())
	assert_eq(exporter.start_export(scene, OUTPUT_PATH), ERR_BUSY)
	await wait_until(func(): return not exporter.is_export_in_progress(), 5.0)

	assert_signal_emitted(exporter, "export_completed")
	var result: Dictionary = get_signal_parameters(exporter, "export_completed")[0]
	assert_true(result.success, result.message)
	assert_eq(result.message, "3MF exported successfully.")
	assert_true(FileAccess.file_exists(OUTPUT_PATH))
	var reader := ZIPReader.new()
	assert_eq(reader.open(OUTPUT_PATH), OK)
	reader.close()
