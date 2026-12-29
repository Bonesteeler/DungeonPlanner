class_name ExportDialog
extends AcceptDialog
## ExportDialog
##
## [i]Dialog listing scene tile counts, copying tile data as JSON, and exporting the assembled
## scene as a 3MF archive. Imported tiles are shown by their source path; unimported tiles
## fall back to their tile id.[/i]

const EXPORT_TILE_ROW_SCENE = preload("res://ui/scene_manager/export_tile_row.tscn")

const COPY_ALL_TEXT = "Copy All Tiles to Clipboard"
const COPIED_TEXT = "Copied"
const COPIED_REVERT_SECONDS = 1.5
const MAX_SCROLL_HEIGHT = 300
const EXPORTING_TEXT = "Exporting 3MF..."
const CANCELING_TEXT = "Canceling 3MF export..."

var current_scene: Scene
var exporter: ThreeMFExporter
var export_in_progress: bool = false
var view_model: ExportDialogViewModel

@onready var copy_all_button: Button = $%CopyAllButton
@onready var empty_label: Label = $%EmptyLabel
@onready var cancel_export_button: Button = $%CancelExportButton
@onready var export_3mf_button: Button = $%Export3MFButton
@onready var export_3mf_dialog: FileDialog = $%Export3MFDialog
@onready var export_status_label: Label = $%ExportStatusLabel
@onready var scroll_container: ScrollContainer = $%ScrollContainer
@onready var rows: VBoxContainer = $%Rows


func _ready() -> void:
	view_model = ExportDialogViewModel.new()
	set_exporter(ThreeMFExporter.new(TileSets))


## Set the exporter and connect its asynchronous completion signal.[br]
## [b]Parameters:[/b][br]
## [code]new_exporter[/code] : [ThreeMFExporter] — exporter to use for subsequent jobs.[br]
func set_exporter(new_exporter: ThreeMFExporter) -> void:
	if exporter != null and exporter.export_completed.is_connected(_on_export_completed):
		exporter.export_completed.disconnect(_on_export_completed)
	exporter = new_exporter
	exporter.export_completed.connect(_on_export_completed)


func _set_export_in_progress(in_progress: bool) -> void:
	export_in_progress = in_progress
	export_3mf_button.visible = not in_progress
	cancel_export_button.visible = in_progress


## Count the tiles in the scene, rebuild the row list, and show the dialog.[br]
## [b]Parameters:[/b][br]
## [code]scene[/code] : [Scene] — the scene to export tile data for.[br]
func open(scene: Scene) -> void:
	current_scene = scene
	view_model.open(scene)
	title = "Export: %s" % scene.scene_name
	if not export_in_progress:
		export_status_label.visible = false
	_rebuild_rows()
	popup_centered()


func _rebuild_rows() -> void:
	for child in rows.get_children():
		child.free()
	empty_label.visible = view_model.is_empty()
	for entry in view_model.get_entries():
		var row: ExportTileRow = EXPORT_TILE_ROW_SCENE.instantiate()
		row.set_label_text(entry.display_text())
		row.set_count(entry.count)
		row.copy_pressed.connect(_on_row_copy_pressed.bind(row))
		rows.add_child(row)
	_fit_scroll_to_rows()


## Size the scroll container, capping the height so long tile lists scroll.[br]
func _fit_scroll_to_rows() -> void:
	scroll_container.custom_minimum_size.y = min(
		rows.get_combined_minimum_size().y, MAX_SCROLL_HEIGHT
	)


func _on_row_copy_pressed(label_text: String, row: ExportTileRow) -> void:
	DisplayServer.clipboard_set(label_text)
	row.flash_copied()


func _on_copy_all_pressed() -> void:
	DisplayServer.clipboard_set(JSON.stringify(view_model.build_export_payload(), "  "))
	_flash_copied(copy_all_button)


func _on_export_3mf_pressed() -> void:
	if current_scene == null:
		return
	export_3mf_dialog.current_file = _default_3mf_filename()
	export_3mf_dialog.popup_centered()


func _on_cancel_export_pressed() -> void:
	exporter.cancel_export()
	cancel_export_button.hide()
	_show_export_status(CANCELING_TEXT)


func _on_export_3mf_file_selected(path: String) -> void:
	if current_scene == null or export_in_progress:
		return
	_set_export_in_progress(true)
	_show_export_status(EXPORTING_TEXT)
	var start_error := exporter.start_export(current_scene, path)
	if start_error != OK:
		_set_export_in_progress(false)
		_show_export_status("Could not start the 3MF export: %s" % error_string(start_error))


func _on_export_completed(result: Dictionary) -> void:
	_set_export_in_progress(false)
	_show_export_status(result.message)


func _exit_tree() -> void:
	if exporter == null:
		return
	if exporter.export_completed.is_connected(_on_export_completed):
		exporter.export_completed.disconnect(_on_export_completed)
	exporter.cancel_and_wait()


func _default_3mf_filename() -> String:
	var base_name = current_scene.scene_name.strip_edges().validate_filename()
	if base_name.is_empty() or base_name == "." or base_name == "..":
		base_name = "scene"
	return base_name + ".3mf"


func _show_export_status(message: String) -> void:
	export_status_label.text = message
	export_status_label.visible = true


## Swap a copy button's text to "Copied" and revert it after a short delay.[br]
func _flash_copied(button: Button) -> void:
	var original_text = button.text
	button.text = COPIED_TEXT
	var timer = get_tree().create_timer(COPIED_REVERT_SECONDS)
	timer.timeout.connect(
		func():
			if is_instance_valid(button):
				button.text = original_text
	)
