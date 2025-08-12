@tool
extends EditorPlugin

var dock
var button

func _enter_tree():
	dock = preload("res://addons/spritesheet_cutter/spritesheet_cutter.tscn").instantiate()
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, dock)
	dock.visible = false

	button = Button.new()
	button.text = "Sprite Cutter"
	button.toggle_mode = true
	button.set_pressed(false)
	button.connect("toggled", Callable(self, "_on_button_toggled"))
	add_control_to_container(CONTAINER_TOOLBAR, button)

	var fs_dock = EditorInterface.get_file_system_dock().get_child(3).get_child(0)
	fs_dock.connect("cell_selected", Callable(self, "_on_files_selected"))

func _exit_tree():
	remove_control_from_docks(dock)
	dock.free()
	remove_control_from_container(CONTAINER_TOOLBAR, button)
	button.free()
	button = null

func _on_button_toggled(pressed: bool) -> void:
	if pressed:
		if not dock:
			dock = preload("res://addons/spritesheet_cutter/spritesheet_cutter.tscn").instantiate()
			add_control_to_dock(DOCK_SLOT_RIGHT_UL, dock)
		dock.show()
	else:
		dock.hide()


func _on_files_selected():
	var paths = get_editor_interface().get_selected_paths()
	if dock.visible and paths.size() > 0:
		if is_texture2d_path(paths[0]):
			dock._on_file_selected(paths[0])

func is_texture2d_path(path: String) -> bool:
	if DirAccess.open(path) != null:
		return false
	
	var ext := path.get_extension().to_lower()
	if ext in ["png", "jpg", "jpeg", "webp", "bmp", "tga", "svg"]:
		return true
	
	# Перевірка .import
	var import_path = path + ".import"
	if FileAccess.file_exists(import_path):
		var text = FileAccess.get_file_as_string(import_path)
		return text.find("type=\"Texture2D\"") != -1 or text.find("type=\"CompressedTexture2D\"") != -1
	
	return false
