class_name SceneManager
extends MarginContainer
## SceneManager
##
## [i]UI component for managing scenes, allowing users to view, select, and create scenes.[/i][br]

const DELETE_CONFIRMATION_STRING_TEMPLATE = "Are you sure you want to delete %s?"
const ERROR_STRING_TEMPLATE = 'The scene "%s" is missing the following tiles:\n\n%s'

signal scene_selected(vm: SceneBuilderViewModel)

var confirmation_dialog_target_id: String
var view_model: SceneManagerViewModel

@onready var confirmation_dialog: ConfirmationDialog = $%ConfirmationDialog
@onready var error_dialog: AcceptDialog = $%ErrorDialog
@onready var export_dialog: ExportDialog = $%ExportDialog
@onready var export_progress_dialog: ExportProgressDialog = $%ExportProgressDialog
@onready var scene_selector: SceneSelector = $%SceneSelector
@onready var recent_scenes: RecentScenes = $%RecentScenes


func _ready() -> void:
	view_model = SceneManagerViewModel.new(LocalSceneService, TileSets)

	scene_selector.set_vm(view_model)
	scene_selector.scene_selected.connect(_on_scene_selected)
	scene_selector.new_scene_requested.connect(_on_new_scene_requested)
	scene_selector.delete_scene_requested.connect(_on_delete_scene_requested)
	scene_selector.details_scene.connect(_on_details_scene_request)
	scene_selector.export_scene.connect(_on_export_scene_request)
	scene_selector.show_error.connect(_on_show_error)

	recent_scenes.set_vm(view_model)
	recent_scenes.scene_selected.connect(_on_scene_selected)
	recent_scenes.delete_scene_requested.connect(_on_delete_scene_requested)
	recent_scenes.upload_scene.connect(_on_upload_scene_request)
	recent_scenes.details_scene.connect(_on_details_scene_request)
	recent_scenes.export_scene.connect(_on_export_scene_request)
	recent_scenes.show_error.connect(_on_show_error)


func _on_scene_selected(scene_id: String) -> void:
	var scene_data = LocalSceneService.find_scene_by_id(scene_id)
	view_model.mark_scene_as_recent(scene_data)
	if scene_data != null:
		var new_scene_vm = SceneBuilderViewModel.new(scene_data)
		scene_selected.emit(new_scene_vm)


func _on_new_scene_requested() -> void:
	var scene_view_model = SceneBuilderViewModel.new()
	scene_selected.emit(scene_view_model)


## Show confirmation dialog before deleting a recent scene[br]
## [b]Parameters:[/b][br]
## [code]scene_id[/code] : [String] — ID of the scene to delete.[br]
## [b]Returns:[/b] [void][br]
func _on_delete_scene_requested(scene_id: String) -> void:
	confirmation_dialog_target_id = scene_id
	confirmation_dialog.confirmed.connect(delete_scene_confirmed)
	var scene := LocalSceneService.find_scene_by_id(scene_id)
	var display_name := scene.scene_name if scene != null else scene_id
	confirmation_dialog.dialog_text = DELETE_CONFIRMATION_STRING_TEMPLATE % display_name
	confirmation_dialog.popup_centered()


## Callback for confirmed scene deletion[br]
## [b]Returns:[/b] [void][br]
func delete_scene_confirmed() -> void:
	confirmation_dialog.confirmed.disconnect(delete_scene_confirmed)
	LocalSceneService.delete_scene(confirmation_dialog_target_id)
	view_model.refresh_scenes()


## Send upload request[br]
## [b]Parameters:[/b][br]## [code]scene_id[/code] : [String] — ID of the scene to upload
## [b]Returns:[/b] [void][br]
func _on_upload_scene_request(scene_id: String) -> void:
	if scene_id != "":
		view_model.upload_scene(scene_id)


## Open the details dialog for a scene[br]
## [b]Parameters:[/b][br]
## [code]scene_id[/code] : [String] — ID of the scene to show details for.[br]
## [b]Returns:[/b] [void][br]
func _on_details_scene_request(scene_id: String) -> void:
	if scene_id != "":
		var scene = LocalSceneService.find_scene_by_id(scene_id)
		if scene != null:
			export_dialog.open(scene)


## Open the simple 3MF export dialog for a scene[br]
## [b]Parameters:[/b][br]
## [code]scene_id[/code] : [String] — ID of the scene to export.[br]
## [b]Returns:[/b] [void][br]
func _on_export_scene_request(scene_id: String) -> void:
	if scene_id != "":
		var scene = LocalSceneService.find_scene_by_id(scene_id)
		if scene != null:
			export_progress_dialog.open(scene)


## Show dialog listing tiles that are missing from a scene[br]
## [b]Parameters:[/b][br]
## [code]scene_name[/code] : [String] — name of the scene with missing tiles.[br]
## [code]missing_tile_ids[/code] : [Array] — tile ids referenced by the scene that are not imported.[br]
## [b]Returns:[/b] [void][br]
func _on_show_error(scene_name: String, missing_tile_ids: Array) -> void:
	error_dialog.dialog_text = ERROR_STRING_TEMPLATE % [scene_name, "\n".join(missing_tile_ids)]
	error_dialog.popup_centered()
