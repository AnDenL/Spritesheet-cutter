@tool
extends Control

@onready var selection_layer = $SelectionLayer
@onready var file_dialog = FileDialog.new()
@onready var unsaved_dialog = ConfirmationDialog.new()
@onready var grid_toggle = $GridToggle
@onready var grid_size_x_spinbox = $GridToggle/GridSizeX
@onready var grid_size_y_spinbox = $GridToggle/GridSizeY

var sprite_texture: Texture2D
var selections: Array[Rect2] = []
var current_selection: Rect2

var use_grid: bool = true
var grid_size: Vector2i = Vector2i(16, 16)

var sprite_path: String
var is_drawing := false

var zoom: float = 1.0
var offset: Vector2 = Vector2.ZERO
var drag_offset: Vector2 = Vector2.ZERO
var min_zoom: float = 0.1
var max_zoom: float = 10.0
var is_panning := false
var is_dragging := false
var last_mouse_pos: Vector2
var active_selection_index: int = -1 

var resizing := false
var start_mouse_pos := Vector2.ZERO
var start_rect : Rect2

var undo_stack: Array = []
var redo_stack: Array = []

var drag_original_pos: Vector2 = Vector2.ZERO

var next_file_path: String = ""
var unsaved_changes := false

# Undo/Redo methods

func push_action(action: Dictionary) -> void:
	unsaved_changes = true
	undo_stack.append(action)
	redo_stack.clear()

func undo() -> void:
	if undo_stack.is_empty():
		return
	var action = undo_stack.pop_back()
	_apply_undo(action)
	redo_stack.append(action)
	active_selection_index = -1
	queue_redraw()

func redo() -> void:
	if redo_stack.is_empty():
		return
	var action = redo_stack.pop_back()
	_apply_redo(action)
	undo_stack.append(action)
	active_selection_index = -1
	queue_redraw()

func _apply_undo(action: Dictionary) -> void:
	match action.type:
		"add":
			if action.has("index") and action.index >= 0 and action.index < selections.size():
				selections.remove_at(action.index)
		"remove":
			if action.has("index") and action.has("rect"):
				selections.insert(action.index, action.rect)
		"move":
			if action.has("index") and action.has("from"):
				if action.index >= 0 and action.index < selections.size():
					var r = selections[action.index]
					r.position = action.from
					selections[action.index] = r
		"resize":
			if action.has("index") and action.has("from"):
				if action.index >= 0 and action.index < selections.size():
					var r = selections[action.index]
					r = action.from
					selections[action.index] = r
		"clear":
			if action.has("previous"):
				selections = action.previous.duplicate(true)
		_:
			pass

func _apply_redo(action: Dictionary) -> void:
	match action.type:
		"add":
			if action.has("index") and action.has("rect"):
				var idx = min(action.index, selections.size())
				selections.insert(idx, action.rect)
		"remove":
			if action.has("index"):
				if action.index >= 0 and action.index < selections.size():
					selections.remove_at(action.index)
		"move":
			if action.has("index") and action.has("to"):
				if action.index >= 0 and action.index < selections.size():
					var r = selections[action.index]
					r.position = action.to
					selections[action.index] = r
		"resize":
			if action.has("index") and action.has("to"):
				if action.index >= 0 and action.index < selections.size():
					var r = selections[action.index]
					r = action.to
					selections[action.index] = r
		"clear":
			selections.clear()
		_:
			pass

#Godot methods

func _ready():
	add_child(file_dialog)
	clip_contents = true
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.filters = ["*.png ; PNG Images"]
	file_dialog.connect("file_selected", Callable(self, "_on_file_selected"))
	texture_filter = 1 + ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter")
	#texture_filter in Control has 1 additional option "Inherit"
	
	grid_toggle.connect("toggled", Callable(self, "_on_grid_toggled"))
	grid_size_x_spinbox.connect("value_changed", Callable(self, "_on_grid_size_x_changed"))
	grid_size_y_spinbox.connect("value_changed", Callable(self, "_on_grid_size_y_changed"))
	
	unsaved_dialog.dialog_text = "You have unsaved changes. Export before clearing?"
	unsaved_dialog.get_ok_button().text = "Yes"
	unsaved_dialog.get_cancel_button().text = "Discard"
	var no_button = unsaved_dialog.add_button("No", false, "Discard")
	
	no_button.connect("pressed", Callable(self, "_on_unsaved_no_pressed"))
	unsaved_dialog.connect("confirmed", Callable(self, "_on_unsaved_yes_pressed")) 
	unsaved_dialog.connect("canceled", Callable(self, "_on_unsaved_discard_pressed")) 
	add_child(unsaved_dialog)

	grid_toggle.button_pressed = use_grid
	grid_size_x_spinbox.value = grid_size.x
	grid_size_y_spinbox.value = grid_size.y
	set_focus_mode(Control.FOCUS_ALL)
	grab_focus()

func _on_file_selected(path):
	if unsaved_changes and not selections.is_empty():
		next_file_path = path
		unsaved_dialog.popup_centered()
	else:
		_load_new_file(path)
func _load_new_file(path):
	sprite_path = path
	set_texture(load(path))

func _gui_input(event):
	if not sprite_texture:
		return

	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_DELETE:
			delete()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_Z and event.ctrl_pressed:
			# Ctrl+Z -> Undo; Ctrl+Shift+Z -> Redo
			if event.shift_pressed:
				redo()
			else:
				undo()
			get_viewport().set_input_as_handled()
			return

	var mouse_pos = _to_texture_coords(get_local_mouse_position())

	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					var zoom_factor = 1.1
					if event.button_index == MOUSE_BUTTON_WHEEL_UP:
						zoom = clamp(zoom * zoom_factor, min_zoom, max_zoom)
					else:
						zoom = clamp(zoom / zoom_factor, min_zoom, max_zoom)
					queue_redraw()

			MOUSE_BUTTON_MIDDLE:
				if event.pressed:
					is_panning = true
					last_mouse_pos = event.position
				else:
					is_panning = false

			MOUSE_BUTTON_LEFT:
				if event.pressed:
					# Check if selection exists
					active_selection_index = -1
					for i in range(selections.size()):
						if selections[i].has_point(mouse_pos):
							active_selection_index = i
							break

					if active_selection_index != -1:
						drag_original_pos = selections[active_selection_index].position
						is_dragging = true
						drag_offset = mouse_pos - selections[active_selection_index].position
						is_drawing = false
					else:
						# start new selection
						is_drawing = true
						is_dragging = false
						var pos = mouse_pos
						pos = _snap_to_grid(pos)
						current_selection.position = pos
						current_selection.size = Vector2.ZERO
					queue_redraw()

				else:
					# On lmb up
					if is_drawing:
						is_drawing = false
						var normalized = normalize_rect(current_selection)
						if _is_valid_selection(normalized):
							selections.append(normalized)
							var idx = selections.size() - 1
							push_action({"type":"add", "index": idx, "rect": Rect2(normalized)})
						current_selection = Rect2()
						queue_redraw()
					if is_dragging:
						is_dragging = false
						var new_pos = selections[active_selection_index].position
						push_action({"type":"move", "index": active_selection_index, "from": drag_original_pos, "to": new_pos})
						queue_redraw()

			MOUSE_BUTTON_RIGHT:
				if event.pressed:
					# Початок зміни розміру
					active_selection_index = -1
					for i in range(selections.size()):
						if selections[i].has_point(mouse_pos):
							active_selection_index = i
							break
					
					if active_selection_index != -1:
						var to_resize = selections[active_selection_index]
						var inverse = _detect_side(mouse_pos, selections[active_selection_index])
						
						if inverse.x == 1:
							to_resize.size.x *= -1 
							to_resize.position.x -= to_resize.size.x
						if inverse.y == 1:
							to_resize.size.y *= -1 
							to_resize.position.y -= to_resize.size.y
							
						resizing = true
						start_mouse_pos = get_local_mouse_position()
						start_rect = to_resize
						selections[active_selection_index].position = to_resize.position
				else:
					# Кінець зміни розміру
					selections[active_selection_index] = normalize_rect(selections[active_selection_index])
					resizing = false

	elif event is InputEventMouseMotion:
		if is_panning:
			var delta = event.position - last_mouse_pos
			offset += delta
			last_mouse_pos = event.position
			queue_redraw()
			return

		if is_dragging and active_selection_index != -1:
			var new_pos = mouse_pos - drag_offset
			new_pos = _snap_to_grid(new_pos)
			selections[active_selection_index].position = new_pos
			queue_redraw()
			return

		if is_drawing and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			var end_pos = mouse_pos
			end_pos = _snap_to_grid(end_pos)
			current_selection.size = end_pos - current_selection.position
			queue_redraw()

		elif resizing:
			var delta = get_local_mouse_position() - start_mouse_pos
			delta = delta / zoom
			selections[active_selection_index].size = _snap_to_grid(start_rect.size + delta)
			queue_redraw()

func _draw():
	if sprite_texture:
		var tex_size = sprite_texture.get_size()
		var draw_size = tex_size * zoom
		var draw_pos = offset + (size - draw_size) / 2

		draw_texture_rect(sprite_texture, Rect2(draw_pos, draw_size), false)

		draw_rect(Rect2(draw_pos, draw_size), Color(1, 1, 1, 0.2), false, 2)

		if use_grid and grid_size.x > 0 and grid_size.y > 0:
			for x in range(0, int(tex_size.x), grid_size.x):
				var x_pos = draw_pos.x + x * zoom
				draw_line(Vector2(x_pos, draw_pos.y), Vector2(x_pos, draw_pos.y + draw_size.y), Color(0.8, 0.8, 0.8, 0.2))
			for y in range(0, int(tex_size.y), grid_size.y):
				var y_pos = draw_pos.y + y * zoom
				draw_line(Vector2(draw_pos.x, y_pos), Vector2(draw_pos.x + draw_size.x, y_pos), Color(0.8, 0.8, 0.8, 0.2))

		var font = get_theme_default_font()
		var font_size = 14

		for i in range(selections.size()):
			var color = Color(0, 1, 0)
			var size = 2
			if i == active_selection_index:
				color = Color(1, 1, 0)
				size = 4
			var rect = _to_screen_rect(selections[i])	
			draw_rect(_to_screen_rect(selections[i]), color, false, size)
			var text_color = Color(1, 1, 1)
			var padding_x = 4
			var padding_y = font_size  # або щось менше, якщо треба вище
			draw_string(font, rect.position + Vector2(padding_x, padding_y), str(i + 1),
				HORIZONTAL_ALIGNMENT_LEFT, rect.size.x, font_size, text_color)

		if is_drawing:
			var current_rect = Rect2(draw_pos + current_selection.position * zoom, current_selection.size * zoom)
			draw_rect(current_rect, Color(1,0,0,1), false, 4)

func delete():
	if selections.size() > 0 and active_selection_index != -1:
		var removed = selections[active_selection_index]
		push_action({"type":"remove", "index": active_selection_index, "rect": Rect2(removed)})
		selections.remove_at(active_selection_index)
		is_dragging = false
		active_selection_index = -1
		queue_redraw()

func _detect_side(mouse_pos: Vector2, rect: Rect2) -> Vector2:
	var center = rect.position + rect.size * 0.5
	var invert_x = mouse_pos.x < center.x
	var invert_y = mouse_pos.y < center.y
	return Vector2(invert_x, invert_y)

#Button methods

func _on_clear_button_pressed():
	var prev = selections.duplicate(true)
	push_action({"type":"clear", "previous": prev})
	selections.clear()
	active_selection_index = -1
	queue_redraw()
	
func _on_load_button_pressed():
	file_dialog.popup_centered()

func _on_export_button_pressed():
	if not sprite_texture or sprite_path.is_empty():
		push_warning("No regions selected")
		return

	unsaved_changes = false
	var base_dir = sprite_path.get_base_dir()
	var file_name = sprite_path.get_file().get_basename()
	var save_path = "%s/%s" % [base_dir, file_name]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(save_path))

	for i in range(selections.size()):
		var atlas = AtlasTexture.new()
		atlas.atlas = sprite_texture
		atlas.region = selections[i]
		ResourceSaver.save(atlas, "%s/sprite_%d.tres" % [save_path, i])

	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()

func _on_slice_button_pressed():
	var img: Image = sprite_texture.get_image()
	for cell_y in range(0, img.get_height(), grid_size.y):
		for cell_x in range(0, img.get_width(), grid_size.x):
			var rect = Rect2(cell_x, cell_y, grid_size.x, grid_size.y)
			if has_pixels_in_cell(img, rect) and _is_valid_selection(rect):
				selections.append(rect)
	queue_redraw()

func _on_grid_toggled(pressed: bool):
	use_grid = pressed
	grid_size_x_spinbox.visible = pressed
	grid_size_y_spinbox.visible = pressed
	queue_redraw()

func _on_grid_size_x_changed(value: int):
	grid_size.x = max(1, value)
	queue_redraw()

func _on_grid_size_y_changed(value: int):
	grid_size.y = max(1, value)
	queue_redraw()

func _on_unsaved_yes_pressed():
	_on_export_button_pressed()
	_load_new_file(next_file_path)
	next_file_path = ""
	unsaved_changes = false

func _on_unsaved_no_pressed():
	_load_new_file(next_file_path)
	next_file_path = ""
	unsaved_changes = false
	unsaved_dialog.hide()

func _on_unsaved_discard_pressed():
	next_file_path = ""

#Utility methods

func _to_texture_coords(screen_pos: Vector2) -> Vector2:
	var tex_size = sprite_texture.get_size()
	var draw_size = tex_size * zoom
	var draw_pos = offset + (size - draw_size) / 2
	return (screen_pos - draw_pos) / zoom

func _to_screen_rect(tex_rect: Rect2) -> Rect2:
	var tex_size = sprite_texture.get_size()
	var draw_size = tex_size * zoom
	var draw_pos = offset + (size - draw_size) / 2
	return Rect2(draw_pos + tex_rect.position * zoom, tex_rect.size * zoom)

func has_pixels_in_cell(image: Image, rect: Rect2) -> bool:
	var start_x = int(rect.position.x)
	var start_y = int(rect.position.y)
	var cell_width = int(rect.size.x)
	var cell_height = int(rect.size.y)
	
	for y in range(start_y, min(start_y + cell_height, image.get_height())):
		for x in range(start_x, min(start_x + cell_width, image.get_width())):
			var color = image.get_pixel(x, y)
			if color.a > 0.0:
				return true
	return false

func _is_valid_selection(new_rect: Rect2) -> bool:
	if new_rect.size.x <= 0 or new_rect.size.y <= 0:
		return false
	
	for r in selections:
		if r.position == new_rect.position and r.size == new_rect.size:
			return false
	
	return true

func normalize_rect(r: Rect2) -> Rect2:
	var pos = r.position
	var size = r.size
	if size.x < 0:
		pos.x += size.x
		size.x = -size.x
	if size.y < 0:
		pos.y += size.y
		size.y = -size.y
	return Rect2(pos, size)

func _snap_to_grid(pos: Vector2) -> Vector2:
	if not use_grid:
		pos.x = round(pos.x)
		pos.y = round(pos.y)
		return pos
	if grid_size.x > 0:
		pos.x = round(pos.x / grid_size.x) * grid_size.x
	if grid_size.y > 0:
		pos.y = round(pos.y / grid_size.y) * grid_size.y
	return pos

func set_texture(tex: Texture2D) -> void:
	sprite_texture = tex
	selections.clear()
	current_selection = Rect2()
	undo_stack.clear()
	redo_stack.clear()
	queue_redraw()

func clear_texture() -> void:
	sprite_texture = null
	active_selection_index = -1
	selections.clear()
	current_selection = Rect2()
	undo_stack.clear()
	redo_stack.clear()
	queue_redraw()
