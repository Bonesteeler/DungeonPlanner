class_name ExportProgressDialog
extends AcceptDialog
## ExportProgressDialog
##
## [i]Simple dialog for exporting a scene as 3MF. Contains a label and a cancel button that
## stops the export thread. If the export fails, shows the error message and changes the
## cancel button to Ok.[/i]

const EXPORT_TEXT = "Export %s"
const CANCEL_TEXT = "Cancel"
const OK_TEXT = "Ok"

var current_scene: Scene
var exporter: ThreeMFExporter
var export_in_progress: bool = false
var _file_selected: bool = false

@onready var export_label: Label = $%ExportLabel
@onready var cancel_button: Button = $%CancelButton
@onready var export_file_dialog: FileDialog = $%ExportFileDialog


func _ready() -> void:
	get_ok_button().hide()
	set_exporter(ThreeMFExporter.new(TileSets))
	close_requested.connect(_on_window_close_requested)
	canceled.connect(_on_window_close_requested)


## Set the exporter and connect its asynchronous completion signal.[br]
## [b]Parameters:[/b][br]
## [code]new_exporter[/code] : [ThreeMFExporter] — exporter to use for subsequent jobs.[br]
func set_exporter(new_exporter: ThreeMFExporter) -> void:
	if exporter != null and exporter.export_completed.is_connected(_on_export_completed):
		exporter.export_completed.disconnect(_on_export_completed)
	exporter = new_exporter
	exporter.export_completed.connect(_on_export_completed)


## Reset the dialog, show it, and open the save file selector for the scene.[br]
## [b]Parameters:[/b][br]
## [code]scene[/code] : [Scene] — the scene to export.[br]
func open(scene: Scene) -> void:
	if export_in_progress and exporter != null:
		exporter.cancel_and_wait()
	current_scene = scene
	export_in_progress = false
	_file_selected = false
	export_label.text = EXPORT_TEXT % scene.scene_name if scene != null else "Export"
	cancel_button.text = CANCEL_TEXT
	cancel_button.disabled = false
	popup_centered()
	export_file_dialog.current_file = _default_3mf_filename()
	export_file_dialog.popup_centered()


func _on_export_file_selected(path: String) -> void:
	_file_selected = true
	if current_scene == null or export_in_progress:
		return
	export_in_progress = true
	var start_error := exporter.start_export(current_scene, path)
	if start_error != OK:
		_show_failure("Could not start the 3MF export: %s" % error_string(start_error))


func _on_export_file_dialog_canceled() -> void:
	if not export_in_progress and not _file_selected:
		hide()


func _on_cancel_button_pressed() -> void:
	if export_in_progress:
		exporter.cancel_export()
		cancel_button.disabled = true
		return
	hide()


func _on_export_completed(result: Dictionary) -> void:
	export_in_progress = false
	if result.success:
		hide()
		return
	_show_failure(result.message)


func _on_window_close_requested() -> void:
	if export_in_progress and exporter != null:
		exporter.cancel_export()
	hide()


func _exit_tree() -> void:
	if exporter == null:
		return
	if exporter.export_completed.is_connected(_on_export_completed):
		exporter.export_completed.disconnect(_on_export_completed)
	exporter.cancel_and_wait()


func _show_failure(message: String) -> void:
	export_in_progress = false
	export_label.text = message
	cancel_button.text = OK_TEXT
	cancel_button.disabled = false


func _default_3mf_filename() -> String:
	if current_scene == null:
		return "scene.3mf"
	var base_name := current_scene.scene_name.strip_edges().validate_filename()
	if base_name.is_empty() or base_name == "." or base_name == "..":
		base_name = "scene"
	return base_name + ".3mf"
