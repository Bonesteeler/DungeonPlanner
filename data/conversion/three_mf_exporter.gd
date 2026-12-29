class_name ThreeMFExporter
extends RefCounted
## ThreeMFExporter
##
## [i]Converts a saved scene into a minimal millimeter-scale 3MF package with shared tile
## meshes.[/i][br]
## [b]Signals:[/b][br]
## - [code]export_completed(result: Dictionary)[/code]: Emitted when an asynchronous export
## finishes on the main thread.[br]
## [b]Properties:[/b][br]
## - [b]tile_resources[/b]: [TileResources] — resource manager used to resolve scene tile IDs.[br]

signal export_completed(result: Dictionary)

const MODEL_PATH = "3D/3dmodel.model"
const MODEL_RELATIONSHIPS_PATH = "3D/_rels/3dmodel.model.rels"
const OBJECTS_DIRECTORY = "3D/Objects"
const NUMBER_PRECISION = 9
const CANCELLATION_POLL_INTERVAL = 1024

const CONTENT_TYPES_XML = """<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
</Types>
"""

const ROOT_RELATIONSHIPS_XML = """<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rel0" Target="/3D/3dmodel.model"
    Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
</Relationships>
"""

var tile_resources: TileResources

var _cancellation_mutex := Mutex.new()
var _cancellation_requested: bool = false
var _export_in_progress: bool = false
var _export_thread: Thread


## Initialize the exporter with a tile resource manager.[br]
## [b]Parameters:[/b][br]
## [code]resources[/code] : [TileResources] — tile resource manager used for lookups.[br]
func _init(resources: TileResources = TileSets) -> void:
	tile_resources = resources


## Start an asynchronous scene export on an exporter-owned worker thread.[br]
## [b]Parameters:[/b][br]
## [code]scene[/code] : [Scene] — scene to export.[br]
## [code]output_path[/code] : [String] — destination filesystem path.[br]
## [b]Returns:[/b] [Error] — [code]OK[/code] when started, [code]ERR_BUSY[/code] when an
## export is active, or the thread start error.[br]
func start_export(scene: Scene, output_path: String) -> Error:
	if _export_in_progress:
		return ERR_BUSY
	reset_cancellation()
	var export_thread := Thread.new()
	_export_thread = export_thread
	_export_in_progress = true
	var start_error := export_thread.start(_run_export.bind(export_thread, scene, output_path))
	if start_error != OK:
		_export_thread = null
		_export_in_progress = false
	return start_error


## [b]Returns:[/b] [bool] — whether an asynchronous export is active or completing.[br]
func is_export_in_progress() -> bool:
	return _export_in_progress


## Run an export and schedule its completion callback on the main thread.[br]
## [b]Parameters:[/b][br]
## [code]export_thread[/code] : [Thread] — worker executing this export.[br]
## [code]scene[/code] : [Scene] — scene to export.[br]
## [code]output_path[/code] : [String] — destination filesystem path.[br]
func _run_export(export_thread: Thread, scene: Scene, output_path: String) -> void:
	var result := export_scene(scene, output_path)
	call_deferred("_finish_export", export_thread, result)


## Join a completed worker and publish its result unless the operation is stale.[br]
## [b]Parameters:[/b][br]
## [code]export_thread[/code] : [Thread] — worker that completed the export.[br]
## [code]result[/code] : [Dictionary] — export result to publish.[br]
## [b]Emits:[/b] [code]export_completed(result: Dictionary)[/code][br]
func _finish_export(export_thread: Thread, result: Dictionary) -> void:
	if export_thread != _export_thread:
		return
	export_thread.wait_to_finish()
	_export_thread = null
	_export_in_progress = false
	export_completed.emit(result)


## Cancel and join the active worker without publishing a stale completion result.[br]
func cancel_and_wait() -> void:
	if _export_thread == null:
		return
	var export_thread := _export_thread
	_export_thread = null
	_export_in_progress = false
	cancel_export()
	export_thread.wait_to_finish()


## Reset cancellation before starting a new export operation.[br]
func reset_cancellation() -> void:
	_cancellation_mutex.lock()
	_cancellation_requested = false
	_cancellation_mutex.unlock()


## Request that the active export stop at its next cancellation checkpoint.[br]
func cancel_export() -> void:
	_cancellation_mutex.lock()
	_cancellation_requested = true
	_cancellation_mutex.unlock()


## [b]Returns:[/b] [bool] — whether cancellation of the active export was requested.[br]
func _is_cancellation_requested() -> bool:
	_cancellation_mutex.lock()
	var requested := _cancellation_requested
	_cancellation_mutex.unlock()
	return requested


## [b]Returns:[/b] [Dictionary] — failed result for a canceled export.[br]
func _cancellation_result() -> Dictionary:
	return _failure("3MF export canceled.")


## Convert a scene and write it to a 3MF archive.[br]
## [b]Parameters:[/b][br]
## [code]scene[/code] : [Scene] — scene to export.[br]
## [code]output_path[/code] : [String] — destination filesystem path.[br]
## [b]Returns:[/b] [Dictionary] — result with [code]success[/code] and [code]message[/code]
## fields. Cancellation produces a failed result with a cancellation message.[br]
func export_scene(scene: Scene, output_path: String) -> Dictionary:
	if _is_cancellation_requested():
		return _cancellation_result()
	if output_path.strip_edges().is_empty():
		return _failure("Choose a destination file for the 3MF export.")
	var model_result := _build_model_xml(scene)
	if not model_result.success:
		return model_result
	return _write_archive(output_path, model_result.parts)


## Build the main model, external object models, and package relationships.[br]
## [b]Parameters:[/b][br]
## [code]scene[/code] : [Scene] — scene to convert.[br]
## [b]Returns:[/b] [Dictionary] — conversion result containing archive [code]parts[/code] on
## success.[br]
func _build_model_xml(scene: Scene) -> Dictionary:
	if scene == null or scene.data == null:
		return _failure("The scene has no data to export.")

	var objects: Array[Dictionary] = []
	var build_items: Array[Dictionary] = []
	var component_ids: Dictionary = {}
	var next_object_id = 1

	for layer in scene.data.layers:
		if _is_cancellation_requested():
			return _cancellation_result()
		if layer == null:
			return _failure("The scene contains an invalid layer.")
		for placed_tile in layer.tiles:
			if _is_cancellation_requested():
				return _cancellation_result()
			if placed_tile == null or placed_tile.id.is_empty():
				return _failure("The scene contains a placement with no tile ID.")
			var tile_id: String = placed_tile.id
			if not component_ids.has(tile_id):
				# Unconverted tile, add it.
				var tile: Tile = tile_resources.get_tile_from_id(tile_id)
				if tile == null:
					return _failure("The scene is missing tile: %s" % tile_id)
				var mesh_result := _load_tile_mesh(tile)
				if not mesh_result.success:
					return mesh_result
				var mesh: Mesh = mesh_result.mesh
				var vertices: Array[Vector3] = []
				var triangles: Array[Vector3i] = []
				var vertex_lookup: Dictionary = {}

				# Append surfaces.
				for surface_index in range(mesh.get_surface_count()):
					if _is_cancellation_requested():
						return _cancellation_result()
					if mesh.surface_get_primitive_type(surface_index) != Mesh.PRIMITIVE_TRIANGLES:
						return _failure("Tile %s contains a non-triangle mesh surface." % tile.id)
					var arrays = mesh.surface_get_arrays(surface_index)
					if arrays.size() < Mesh.ARRAY_MAX:
						return _failure("Tile %s contains malformed mesh data." % tile.id)
					var surface_vertices = arrays[Mesh.ARRAY_VERTEX]
					if surface_vertices == null or surface_vertices.is_empty():
						return _failure("Tile %s contains an empty mesh surface." % tile.id)
					var indices = arrays[Mesh.ARRAY_INDEX]
					if indices == null or indices.is_empty():
						# Non-indexed surfaces reference their vertices sequentially.
						if surface_vertices.size() % 3 != 0:
							return _failure("Tile %s contains an incomplete triangle." % tile.id)
						indices = PackedInt32Array()
						for index in range(surface_vertices.size()):
							indices.append(index)
					if indices.size() % 3 != 0:
						return _failure("Tile %s contains incomplete triangle indices." % tile.id)
					# Swap the last two corners to reverse winding for 3MF.
					for corner in range(0, indices.size(), 3):
						if corner % (CANCELLATION_POLL_INTERVAL * 3) == 0 and _is_cancellation_requested():
							return _cancellation_result()
						var first = indices[corner]
						var second = indices[corner + 2]
						var third = indices[corner + 1]
						if (
							first < 0
							or second < 0
							or third < 0
							or first >= surface_vertices.size()
							or second >= surface_vertices.size()
							or third >= surface_vertices.size()
						):
							return _failure("A mesh triangle references a vertex that does not exist.")
						var triangle := Vector3i(
							_vertex_index(surface_vertices[first], vertices, vertex_lookup),
							_vertex_index(surface_vertices[second], vertices, vertex_lookup),
							_vertex_index(surface_vertices[third], vertices, vertex_lookup)
						)
						triangles.append(triangle)

				if triangles.is_empty():
					return _failure("Tile %s has no triangles to export." % tile.id)

				# Store the mesh and a component object that placements can reference.
				var mesh_id = next_object_id
				next_object_id += 1
				var component_id = next_object_id
				next_object_id += 1
				var object_name = tile.name if not tile.name.is_empty() else tile.id
				(
					objects
					. append(
						{
							"id": mesh_id,
							"name": object_name,
							"vertices": vertices,
							"triangles": triangles,
						}
					)
				)
				(
					objects
					. append(
						{
							"id": component_id,
							"name": object_name,
							"mesh_id": mesh_id,
						}
					)
				)
				component_ids[tile_id] = component_id

			(
				build_items
				. append(
					{
						"object_id": component_ids[tile_id],
						"transform": "1 0 0 0 1 0 0 0 1 0 0 0",
					}
				)
			)

	# Write meshes to external object parts and reference them from the main model.
	var object_models: Dictionary = {}
	var relationship_lines = PackedStringArray()
	relationship_lines.append('<?xml version="1.0" encoding="UTF-8"?>')
	relationship_lines.append(
		'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
	)
	var lines = PackedStringArray()
	lines.append('<?xml version="1.0" encoding="UTF-8"?>')
	lines.append(
		(
			'<model unit="millimeter" xml:lang="en-US" '
			+ 'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" '
			+ 'xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06" '
			+ 'requiredextensions="p">'
		)
	)
	lines.append("  <resources>")
	var relationship_id = 1
	for object in objects:
		if _is_cancellation_requested():
			return _cancellation_result()
		var object_name: String = object.name.xml_escape(true)
		if object.has("mesh_id"):
			var object_path = "%s/object_%d.model" % [OBJECTS_DIRECTORY, object.mesh_id]
			lines.append(
				(
					'    <object id="%d" name="%s" type="model" p:UUID="%s">'
					% [object.id, object_name, UUID.v7()]
				)
			)
			lines.append("      <components>")
			lines.append(
				(
					'        <component objectid="%d" p:path="/%s" p:UUID="%s"/>'
					% [object.mesh_id, object_path, UUID.v7()]
				)
			)
			lines.append("      </components>")
			lines.append("    </object>")
			continue

		var object_path = "%s/object_%d.model" % [OBJECTS_DIRECTORY, object.id]
		relationship_lines.append(
			(
				'  <Relationship Id="rel-%d" Target="/%s" '
				+ 'Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>'
			)
			% [relationship_id, object_path]
		)
		relationship_id += 1
		var object_lines = PackedStringArray()
		object_lines.append('<?xml version="1.0" encoding="UTF-8"?>')
		object_lines.append(
			(
				'<model unit="millimeter" xml:lang="en-US" '
				+ 'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" '
				+ 'xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06" '
				+ 'requiredextensions="p">'
			)
		)
		object_lines.append("  <resources>")
		object_lines.append(
			(
				'    <object id="%d" name="%s" type="model" p:UUID="%s">'
				% [object.id, object_name, UUID.v7()]
			)
		)
		object_lines.append("      <mesh>")
		object_lines.append("        <vertices>")
		for vertex_index in range(object.vertices.size()):
			if vertex_index % CANCELLATION_POLL_INTERVAL == 0 and _is_cancellation_requested():
				return _cancellation_result()
			var vertex: Vector3 = object.vertices[vertex_index]
			object_lines.append(
				(
					'          <vertex x="%s" y="%s" z="%s"/>'
					% [
						_format_number(vertex.x),
						_format_number(vertex.y),
						_format_number(vertex.z)
					]
				)
			)
		object_lines.append("        </vertices>")
		object_lines.append("        <triangles>")
		for triangle_index in range(object.triangles.size()):
			if triangle_index % CANCELLATION_POLL_INTERVAL == 0 and _is_cancellation_requested():
				return _cancellation_result()
			var triangle: Vector3i = object.triangles[triangle_index]
			object_lines.append(
				(
					'          <triangle v1="%d" v2="%d" v3="%d"/>'
					% [triangle.x, triangle.y, triangle.z]
				)
			)
		object_lines.append("        </triangles>")
		object_lines.append("      </mesh>")
		object_lines.append("    </object>")
		object_lines.append("  </resources>")
		object_lines.append("  <build/>")
		object_lines.append("</model>")
		object_models[object_path] = "\n".join(object_lines) + "\n"
	lines.append("  </resources>")
	lines.append('  <build p:UUID="%s">' % UUID.v7())
	for item in build_items:
		if _is_cancellation_requested():
			return _cancellation_result()
		lines.append(
			(
				'    <item objectid="%d" transform="%s" p:UUID="%s"/>'
				% [item.object_id, item.transform, UUID.v7()]
			)
		)
	lines.append("  </build>")
	lines.append("</model>")
	relationship_lines.append("</Relationships>")
	var parts = {
		"[Content_Types].xml": CONTENT_TYPES_XML,
		"_rels/.rels": ROOT_RELATIONSHIPS_XML,
		MODEL_PATH: "\n".join(lines) + "\n",
		MODEL_RELATIONSHIPS_PATH: "\n".join(relationship_lines) + "\n",
	}
	parts.merge(object_models)
	if _is_cancellation_requested():
		return _cancellation_result()
	# gdlint: ignore=max-returns
	return {"success": true, "message": "", "parts": parts}


## Load a tile's cached mesh and validate the resource.[br]
## [b]Parameters:[/b][br]
## [code]tile[/code] : [Tile] — imported tile to load.[br]
## [b]Returns:[/b] [Dictionary] — result containing a [code]mesh[/code] on success.[br]
func _load_tile_mesh(tile: Tile) -> Dictionary:
	if tile.mesh_path.is_empty() or not Tile.is_valid_mesh_path(tile.mesh_path):
		return _failure("Tile %s has an invalid mesh path." % tile.id)
	if not FileAccess.file_exists(tile.mesh_path):
		return _failure("The mesh for tile %s is missing." % tile.id)
	var resource = ResourceLoader.load(tile.mesh_path)
	var mesh := resource as Mesh
	if mesh == null:
		return _failure("The cached resource for tile %s is not a mesh." % tile.id)
	if mesh.get_surface_count() == 0:
		return _failure("Tile %s has no mesh surfaces." % tile.id)
	return {"success": true, "message": "", "mesh": mesh}


## Return a shared output index for a vertex coordinate.[br]
## [b]Parameters:[/b][br]
## [code]vertex[/code] : [Vector3] — coordinate to add or look up.[br]
## [code]vertices[/code] : [Array] — output vertex list, modified in place.[br]
## [code]vertex_lookup[/code] : [Dictionary] — coordinate-to-index cache, modified in place.[br]
## [b]Returns:[/b] [int] — index of the coordinate in the output vertex list.[br]
func _vertex_index(vertex: Vector3, vertices: Array[Vector3], vertex_lookup: Dictionary) -> int:
	if vertex_lookup.has(vertex):
		return vertex_lookup[vertex]
	var index = vertices.size()
	vertices.append(vertex)
	vertex_lookup[vertex] = index
	return index


## Write generated parts into a 3MF ZIP archive.[br]
## [b]Parameters:[/b][br]
## [code]output_path[/code] : [String] — destination filesystem path.[br]
## [code]parts[/code] : [Dictionary] — archive paths and their generated contents.[br]
## [b]Returns:[/b] [Dictionary] — package write result.[br]
func _write_archive(output_path: String, parts: Dictionary) -> Dictionary:
	if _is_cancellation_requested():
		return _cancellation_result()
	var packer := ZIPPacker.new()
	var open_error = packer.open(output_path)
	if open_error != OK:
		return _failure("Could not open the export destination: %s" % error_string(open_error))

	for part_path in parts:
		if _is_cancellation_requested():
			packer.close()
			_remove_incomplete_archive(output_path)
			return _cancellation_result()
		var write_error = packer.start_file(part_path)
		if write_error == OK:
			write_error = packer.write_file(parts[part_path].to_utf8_buffer())
		if write_error == OK:
			write_error = packer.close_file()
		if write_error != OK:
			packer.close()
			_remove_incomplete_archive(output_path)
			return _failure("Could not write the 3MF archive: %s" % error_string(write_error))

	var close_error = packer.close()
	if close_error != OK:
		_remove_incomplete_archive(output_path)
		return _failure("Could not finish the 3MF archive: %s" % error_string(close_error))
	return {"success": true, "message": "3MF exported successfully."}


## Delete an archive that failed or was canceled during package generation.[br]
## [b]Parameters:[/b][br]
## [code]output_path[/code] : [String] — incomplete archive path.[br]
func _remove_incomplete_archive(output_path: String) -> void:
	if FileAccess.file_exists(output_path):
		DirAccess.remove_absolute(output_path)


## Format a number using fixed-point, locale-independent decimal notation.[br]
## [b]Parameters:[/b][br]
## [code]value[/code] : [float] — number to format.[br]
## [b]Returns:[/b] [String] — decimal value without insignificant trailing zeroes.[br]
func _format_number(value: float) -> String:
	if abs(value) < pow(10, -NUMBER_PRECISION) / 2.0:
		return "0"
	var formatted = String.num(value, NUMBER_PRECISION)
	while formatted.ends_with("0"):
		formatted = formatted.trim_suffix("0")
	return formatted.trim_suffix(".")


## Create a failed operation result and record its message.[br]
## [b]Parameters:[/b][br]
## [code]message[/code] : [String] — user-readable failure description.[br]
## [b]Returns:[/b] [Dictionary] — failed result dictionary.[br]
func _failure(message: String) -> Dictionary:
	return {"success": false, "message": message}
