class_name MenuPanel
extends Node3D
## Floating menus drawn into a SubViewport and shown on a quad. Hand pointers send
## pointer events through pointer_move / pointer_press / pointer_release.
##
## Three menus, kept apart:
## - The item menu (tap a piece): delete, fabric, colour and "Load from web".
##   Tapping a light's ball opens the light menu instead: delete, shadows, brightness, colour.
## - The room menu (tap on empty space): add furniture, add sun, add light.
## - The system menu (gear button on either of those, or the left menu button):
##   the empty room view, save and load named rooms, online rooms, share and live sync, and the servers.
##
## With screen_mode on (the phone version) the same menus are drawn flat across the
## bottom of the screen instead, and take touches directly. Typing then uses the
## phone's own keyboard, and the menu moves up out of its way. In the headset the
## pages have their own on-panel keyboards.

signal save_room_requested(room_name: String)
signal room_list_requested
signal room_chosen(room_id: String)
signal add_furniture_requested(type: String)
signal fabric_chosen(fabric: String)
signal color_chosen(color_name: String)
signal web_list_requested
signal web_material_chosen(entry: Dictionary)
signal server_url_changed(url: String)
signal delete_requested(piece: Node3D)
signal add_light_requested(kind: String)
signal light_shadows_changed(on: bool)
signal light_brightness_chosen(level: String)
signal light_color_chosen(color_name: String)
signal light_gizmos_toggled(on: bool)
signal empty_room_toggled(on: bool)
signal room_scan_requested
signal room_server_url_changed(url: String)
signal server_rooms_requested(code: String)  # "" for your own rooms
signal server_room_chosen(code: String, room_id: String)
signal upload_room_requested(with_scan: bool)
signal live_share_toggled(on: bool)
signal watch_requested(code: String)
signal stop_watching_requested
signal align_requested
signal align_reset_requested
signal match_requested
signal match_height_toggled(on: bool)
signal adjust_room_requested
signal adjust_room_finished(keep: bool)
signal closed

const LAYER := 16  # Physics layer 5, which the pointer ray looks for.
const SIZE_M := Vector2(0.48, 0.66)  # Size in the room, metres.
const SIZE_PX := Vector2i(600, 825)
const DRAG_START_PX := 14.0
const GEAR_ICON := preload("res://ui/gear.svg")
const SCREEN_WIDTH_PX := 640.0  # Screen mode: the menu is scaled so this many of its pixels fill the short side.

## Draw the menus flat on the screen instead of on a panel in the room.
@export var screen_mode := false

var _viewport: SubViewport
var _quad: MeshInstance3D
var _canvas: CanvasLayer  # Screen mode only.
var _root: Control
var _system_box: VBoxContainer
var _pages := {}
var _page_scrolls := {}  # page -> ScrollContainer
var _current_page := ""
var _title: Label
var _gear: Button
var _close_btn: Button
var _status: Label
var _share_code: Label
var _fabric_buttons := {}
var _color_buttons := {}
var _web_material_label: Label
var _web_list: VBoxContainer
var _web_status: Label
var _server_label: Label
var _server_edit_label: Label
var _system_back: Button
var _delete_question: Label
var _name_label: Label
var _name_draft := ""
var _name_shift := true
var _name_keys: Array[Button] = []
var _rooms_list: VBoxContainer
var _rooms_status: Label
var _current_room_name := ""
var _return_page := "room"  # Where the system menu's Back button goes.
var _selection: Node3D  # Furniture or RoomLight
var _light_shadows: CheckButton
var _light_brightness_buttons := {}
var _light_color_buttons := {}
var _gizmo_toggle: CheckButton
var _empty_room_box: VBoxContainer
var _empty_room_toggle: CheckButton
var _server_url := ""
var _server_draft := ""
var _server_mode := "materials"  # Which address the keyboard page is editing: materials or rooms.
var _server_hint: Label
var _room_server_url := ""
var _room_server_label: Label
var _server_rooms_code := ""  # Whose rooms the online rooms page lists; "" for your own.
var _server_rooms_list: VBoxContainer
var _server_rooms_status: Label
var _upload_btn: Button
var _upload_scan: CheckButton
var _upload_scan_hint: Label
var _can_scan := false
var _from_code_btn: Button
var _share_hint: Label
var _share_toggle: CheckButton
var _sync_status: Label
var _watch_btn: Button
var _stop_watch_btn: Button
var _align_reset_btn: Button
var _code_label: Label
var _code_draft := ""
var _code_purpose := "watch"  # What the code page's main button does: watch or rooms.
var _match_btn: Button
var _match_height: CheckButton
var _rewatch_btn: Button
var _last_code := ""
var _match_hint: Label
var _fields := {}  # Screen mode: page -> LineEdit that uses the phone's keyboard.
var _keyboard_px := 0

# Pointer state (one pointer at a time drives the panel).
var _pointer_owner: Object
var _last_px := Vector2.ZERO
var _press_px := Vector2.ZERO
var _pressed := false
var _dragging := false
var _drag_scroll_start := 0


func _ready() -> void:
	if screen_mode:
		_canvas = CanvasLayer.new()
		_canvas.layer = 10
		add_child(_canvas)
	else:
		_build_viewport()
		_build_quad()
	_build_ui()
	if screen_mode:
		get_viewport().size_changed.connect(_layout_screen)
		_layout_screen()
	set_process(screen_mode)
	_set_shown(false)
	_set_collision(false)


## Screen mode: keep the menu above the phone's keyboard while it's up.
func _process(_delta: float) -> void:
	var kb := DisplayServer.virtual_keyboard_get_height() if visible else 0
	if kb != _keyboard_px:
		_keyboard_px = kb
		_layout_screen()


# ---------------------------------------------------------------- public API

## Opens a menu in front of the viewer, off to one side of the line towards a point.
## page is "object" (needs a selection), "room" or "system".
func open_at(head: Transform3D, towards: Vector3, selection: Node3D, page := "object") -> void:
	if not screen_mode:
		_place_in_room(head, towards)
	set_selection(selection)
	_status.text = ""
	if page == "system":
		_open_system("object" if selection else "room")
	else:
		show_page("object" if page == "object" and selection else "room")
	_set_shown(true)
	_set_collision(true)


func _place_in_room(head: Transform3D, towards: Vector3) -> void:
	var dir := towards - head.origin
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = -head.basis.z
		dir.y = 0.0
	dir = dir.normalized()
	# Off to one side of the line of sight, so the piece stays visible behind it.
	var right := dir.cross(Vector3.UP).normalized()
	var pos := head.origin + dir * 0.6 - right * 0.28
	pos.y = head.origin.y - 0.15
	global_position = pos
	look_at(head.origin, Vector3.UP, true)  # +Z (the readable side) faces the viewer


func close() -> void:
	if not visible:
		return
	_set_shown(false)
	_set_collision(false)
	_pressed = false
	_dragging = false
	closed.emit()


func set_selection(selection: Node3D) -> void:
	_selection = selection
	var light := selection as RoomLight
	if light:
		_light_shadows.set_pressed_no_signal(light.shadows)
		for b in _light_brightness_buttons:
			_light_brightness_buttons[b].button_pressed = light.brightness == b
		for c in _light_color_buttons:
			_light_color_buttons[c].button_pressed = light.color_name == c
		_delete_question.text = "Delete this %s?" % light.label().to_lower()
		_update_header()
		return

	var piece := selection as Furniture
	var has := piece != null
	for f in _fabric_buttons:
		_fabric_buttons[f].button_pressed = has and piece.web_material.is_empty() and piece.fabric == f
	for c in _color_buttons:
		_color_buttons[c].button_pressed = has and piece.color_name == c
	if has and not piece.web_material.is_empty():
		_web_material_label.text = "Using: %s" % piece.web_material.get("name", "web material")
	else:
		_web_material_label.text = ""
	if has:
		_delete_question.text = "Delete this %s?" % Furniture.type_label(piece.type).to_lower()
	_update_header()


func show_status(text: String) -> void:
	_status.text = text


func show_page(page: String) -> void:
	# "object" means "the menu for whatever is selected".
	if page == "object" and _selection is RoomLight:
		page = "light"
	if page in ["object", "web"] and not _selection is Furniture:
		page = "room"
	if page in ["light", "confirm_delete"] and _selection == null:
		page = "room"
	_current_page = page
	for p in _pages:
		_pages[p].visible = p == page
	if _page_scrolls.has(page):
		_page_scrolls[page].scroll_vertical = 0
	_status.text = ""
	_update_header()
	if _fields.has(page):
		_focus_field.call_deferred(page)
	elif screen_mode:
		DisplayServer.virtual_keyboard_hide()
	if screen_mode:
		_layout_screen()


func set_server_url(url: String) -> void:
	_server_url = url
	_server_label.text = url if not url.is_empty() else "(not set)"


func set_web_status(text: String) -> void:
	_web_status.text = text


func set_web_entries(entries: Array) -> void:
	for child in _web_list.get_children():
		child.queue_free()
	for entry in entries:
		var e: Dictionary = entry
		_web_list.add_child(_button(e.name, func(): web_material_chosen.emit(e)))


## Adds a button to the system menu, above Back. Used for phone-only actions.
func add_system_action(text: String, on_pressed: Callable) -> void:
	var b := _button(text, on_pressed)
	_system_box.add_child(b)
	_system_box.move_child(b, _system_back.get_index())


## Screen mode: true if a screen position (viewport pixels) is on the open menu.
func covers_screen_point(point: Vector2) -> bool:
	if not screen_mode or not visible:
		return false
	return _root.get_global_rect().has_point(_canvas.transform.affine_inverse() * point)


func is_panel_collider(collider: Object) -> bool:
	return collider != null and collider.get_parent() == self


func _update_header() -> void:
	match _current_page:
		"object":
			_title.text = Furniture.type_label(_selection.type) if _selection is Furniture else ""
		"light":
			_title.text = _selection.label() if _selection is RoomLight else ""
		"web":
			_title.text = "Load from web"
		"room":
			_title.text = "Room"
		"confirm_delete":
			_title.text = "Delete item"
		"share":
			_title.text = "Share and live sync"
		"server":
			_title.text = "Room server" if _server_mode == "rooms" else "Material server"
		"server_rooms":
			_title.text = "Online rooms" if _server_rooms_code.is_empty() else "Rooms from %s" % _server_rooms_code
		"enter_code":
			_title.text = "Enter a share code"
		"adjust":
			_title.text = "Move the room"
		"save_room":
			_title.text = "Save room"
		"load_room":
			_title.text = "Load room"
		_:
			_title.text = "Menu"
	_gear.visible = _current_page in ["object", "web", "room", "light"]


func _open_system(return_page: String) -> void:
	_return_page = return_page
	show_page("system")


# ---------------------------------------------------------------- pointer input

func pointer_move(by: Object, world_point: Vector3) -> void:
	var px := _to_px(world_point)
	_last_px = px
	if _pressed and by == _pointer_owner:
		if not _dragging and px.distance_to(_press_px) > DRAG_START_PX and _scroll_under(px):
			_dragging = true
			_drag_scroll_start = _active_scroll().scroll_vertical
		if _dragging:
			_active_scroll().scroll_vertical = _drag_scroll_start - int(px.y - _press_px.y)
			return
	var ev := InputEventMouseMotion.new()
	ev.position = px
	ev.global_position = px
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if _pressed else 0
	_viewport.push_input(ev)


func pointer_press(by: Object, world_point: Vector3) -> void:
	_pointer_owner = by
	_press_px = _to_px(world_point)
	_last_px = _press_px
	_pressed = true
	_dragging = false


## A click is sent on release, so a drag to scroll never presses a button by accident.
func pointer_release(by: Object, world_point: Vector3) -> void:
	if not _pressed or by != _pointer_owner:
		return
	_pressed = false
	if _dragging:
		_dragging = false
		return
	var px := _press_px
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = px
		ev.global_position = px
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		_viewport.push_input(ev)


## Scroll by thumbstick: amount is -1..1, positive scrolls down.
func pointer_scroll(amount: float, delta: float) -> void:
	var scroll := _active_scroll()
	if scroll:
		scroll.scroll_vertical += int(amount * 900.0 * delta)


# ---------------------------------------------------------------- building

func _build_viewport() -> void:
	_viewport = SubViewport.new()
	_viewport.size = SIZE_PX
	_viewport.disable_3d = true
	_viewport.transparent_bg = true
	_viewport.gui_embed_subwindows = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_viewport)


func _build_quad() -> void:
	_quad = MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = SIZE_M
	_quad.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = _viewport.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_quad.material_override = mat
	add_child(_quad)

	var body := StaticBody3D.new()
	body.name = "PanelBody"
	body.collision_layer = LAYER
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(SIZE_M.x, SIZE_M.y, 0.01)
	col.shape = shape
	body.add_child(col)
	add_child(body)


func _set_shown(on: bool) -> void:
	visible = on
	if _canvas:
		_canvas.visible = on


## Screen mode: a sheet across the bottom of the screen, scaled to suit the phone.
func _layout_screen() -> void:
	var px := get_viewport().get_visible_rect().size
	var s := maxf(minf(px.x, px.y) / SCREEN_WIDTH_PX, 0.5)
	_canvas.scale = Vector2(s, s)
	var logical := px / s
	var margin := 10.0
	var w := minf(logical.x - margin * 2.0, SCREEN_WIDTH_PX + 100.0)
	var h := clampf(logical.y * 0.55, 420.0, float(SIZE_PX.y))
	if _current_page == "adjust":
		h = 330.0  # Leave most of the screen free for dragging the room.
	var bottom := logical.y - margin
	if _keyboard_px > 0:
		bottom -= _keyboard_px / s
		h = minf(h, maxf(bottom - margin, 200.0))
	_root.size = Vector2(w, h)
	_root.position = Vector2((logical.x - w) * 0.5, bottom - h)


func _set_collision(on: bool) -> void:
	var body := get_node_or_null("PanelBody") as StaticBody3D
	if body:
		body.collision_layer = LAYER if on else 0


func _to_px(world_point: Vector3) -> Vector2:
	var local := global_transform.affine_inverse() * world_point
	var u := local.x / SIZE_M.x + 0.5
	var v := 0.5 - local.y / SIZE_M.y
	return Vector2(clampf(u, 0.0, 1.0) * SIZE_PX.x, clampf(v, 0.0, 1.0) * SIZE_PX.y)


func _active_scroll() -> ScrollContainer:
	return _page_scrolls.get(_current_page)


func _scroll_under(px: Vector2) -> bool:
	var scroll := _active_scroll()
	return scroll != null and scroll.get_global_rect().has_point(px)


func _build_ui() -> void:
	var theme := Theme.new()
	theme.default_font_size = 30
	theme.set_stylebox("normal", "Button", _box(Color(1, 1, 1, 0.08)))
	theme.set_stylebox("hover", "Button", _box(Color(0.45, 0.65, 1.0, 0.35)))
	theme.set_stylebox("pressed", "Button", _box(Color(0.45, 0.65, 1.0, 0.6)))
	theme.set_stylebox("hover_pressed", "Button", _box(Color(0.45, 0.65, 1.0, 0.7)))
	theme.set_stylebox("disabled", "Button", _box(Color(1, 1, 1, 0.03)))
	theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	theme.set_color("font_disabled_color", "Button", Color(1, 1, 1, 0.3))

	var root := PanelContainer.new()
	root.theme = theme
	root.size = SIZE_PX
	root.add_theme_stylebox_override("panel", _box(Color(0.08, 0.09, 0.12, 0.92), 28, 22))
	_root = root
	if screen_mode:
		_canvas.add_child(root)
	else:
		_viewport.add_child(root)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 12)
	root.add_child(outer)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 38)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	header.add_child(_title)
	_gear = _button("", func(): _open_system("room" if _current_page == "room" else "object"))
	_gear.icon = GEAR_ICON
	_gear.expand_icon = true
	_gear.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gear.custom_minimum_size = Vector2(62, 62)
	_gear.tooltip_text = "Menu"
	header.add_child(_gear)
	_close_btn = _button("Close", close)
	header.add_child(_close_btn)
	outer.add_child(header)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 24)
	_status.add_theme_color_override("font_color", Color(0.6, 0.9, 0.6))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(_status)

	var pages := Control.new()
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(pages)

	_pages["object"] = _build_object_page()
	_pages["web"] = _build_web_page()
	_pages["system"] = _build_system_page()
	_pages["room"] = _build_room_page()
	_pages["light"] = _build_light_page()
	_pages["confirm_delete"] = _build_confirm_delete_page()
	_pages["share"] = _build_share_page()
	_pages["server"] = _build_server_page()
	_pages["save_room"] = _build_save_room_page()
	_pages["load_room"] = _build_load_room_page()
	_pages["server_rooms"] = _build_server_rooms_page()
	_pages["enter_code"] = _build_enter_code_page()
	_pages["adjust"] = _build_adjust_page()
	for p in _pages.values():
		p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pages.add_child(p)
	show_page("room")


func _scroll_page(page: String) -> Array:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 8)
	scroll.add_child(list)
	_page_scrolls[page] = scroll
	return [scroll, list]


## Changing the selected piece: fabric, colour and downloaded materials.
func _build_object_page() -> Control:
	var made := _scroll_page("object")
	var list: VBoxContainer = made[1]

	var delete := _button("Delete item", func(): show_page("confirm_delete"))
	delete.add_theme_color_override("font_color", Color(1.0, 0.55, 0.5))
	list.add_child(delete)

	list.add_child(_section("Fabric"))
	for f in FabricLibrary.FABRICS:
		var b := _button(FabricLibrary.fabric_label(f), func(): fabric_chosen.emit(f))
		b.toggle_mode = true
		_fabric_buttons[f] = b
		list.add_child(b)

	list.add_child(_section("From the web"))
	_web_material_label = _hint("")
	list.add_child(_web_material_label)
	list.add_child(_button("Load from web  ›", func():
		show_page("web")
		web_list_requested.emit()))

	list.add_child(_section("Colour"))
	for c in FabricLibrary.COLORS:
		var b := _button("      " + c, func(): color_chosen.emit(c))
		b.toggle_mode = true
		var swatch := ColorRect.new()
		swatch.color = FabricLibrary.COLORS[c]
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swatch.position = Vector2(14, 14)
		swatch.size = Vector2(34, 34)
		b.add_child(swatch)
		_color_buttons[c] = b
		list.add_child(b)
	return made[0]


func _build_web_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_web_status = _hint("")
	box.add_child(_web_status)
	var made := _scroll_page("web")
	var scroll: ScrollContainer = made[0]
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_web_list = made[1]
	box.add_child(scroll)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var back := _button("‹  Back", func(): show_page("object"))
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(back)
	var refresh := _button("Refresh", func(): web_list_requested.emit())
	refresh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(refresh)
	box.add_child(row)
	return box


## System actions, kept apart from changing pieces.
func _build_system_page() -> Control:
	var made := _scroll_page("system")
	var box: VBoxContainer = made[1]
	_system_box = box
	_empty_room_box = VBoxContainer.new()
	_empty_room_box.add_theme_constant_override("separation", 8)
	_empty_room_box.visible = false
	_empty_room_toggle = CheckButton.new()
	_empty_room_toggle.text = "Empty room"
	_empty_room_toggle.custom_minimum_size = Vector2(0, 62)
	_empty_room_toggle.focus_mode = Control.FOCUS_NONE
	_empty_room_toggle.toggled.connect(func(on): empty_room_toggled.emit(on))
	_empty_room_box.add_child(_empty_room_toggle)
	_empty_room_box.add_child(_hint("Shows your room without its furniture. B or Y switches too. Real furniture you've scanned shows in orange when you get close."))
	_empty_room_box.add_child(_button("Scan the room again", func(): room_scan_requested.emit()))
	box.add_child(_empty_room_box)
	box.add_child(_button("Save room  ›", func():
		_set_name_draft(_current_room_name)
		show_page("save_room")))
	box.add_child(_button("Load room  ›", func():
		show_page("load_room")
		room_list_requested.emit()))
	box.add_child(_button("Online rooms  ›", func(): open_server_rooms("")))
	box.add_child(_button("Share and live sync  ›", func(): show_page("share")))
	box.add_child(_button("Material server  ›", func(): _edit_server("materials")))
	_server_label = _hint("")
	box.add_child(_server_label)
	box.add_child(_button("Room server  ›", func(): _edit_server("rooms")))
	_room_server_label = _hint("")
	box.add_child(_room_server_label)
	_gizmo_toggle = CheckButton.new()
	_gizmo_toggle.text = "Show light balls"
	_gizmo_toggle.button_pressed = true
	_gizmo_toggle.custom_minimum_size = Vector2(0, 62)
	_gizmo_toggle.focus_mode = Control.FOCUS_NONE
	_gizmo_toggle.toggled.connect(func(on): light_gizmos_toggled.emit(on))
	box.add_child(_gizmo_toggle)
	_system_back = _button("‹  Back", func(): show_page(_return_page))
	box.add_child(_system_back)
	return made[0]


## Tap on empty space: things for the whole room, starting with adding furniture.
func _build_room_page() -> Control:
	var made := _scroll_page("room")
	var box: VBoxContainer = made[1]
	for group in Furniture.GROUPS:
		box.add_child(_section(group[0]))
		if group[0] == "Sectional sofa":
			box.add_child(_hint("Pieces snap together when you move one up against another. Left and right are as you face the sofa."))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 10)
		grid.add_theme_constant_override("v_separation", 10)
		for t in group[1]:
			var type: String = t
			var label := Furniture.type_label(type)
			if group[0] == "Sectional sofa":
				label = label.trim_prefix("Sectional ")
				label = label.left(1).to_upper() + label.substr(1)
			var b := _button(label, func(): add_furniture_requested.emit(type))
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(b)
		box.add_child(grid)

	box.add_child(_section("Lights"))
	var lights := HBoxContainer.new()
	lights.add_theme_constant_override("separation", 10)
	for pair in [["Add sun", "sun"], ["Add light", "light"]]:
		var kind: String = pair[1]
		var b := _button(pair[0], func(): add_light_requested.emit(kind))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lights.add_child(b)
	box.add_child(lights)
	return made[0]


## Tap a light's ball: delete, shadows, brightness and colour.
func _build_light_page() -> Control:
	var made := _scroll_page("light")
	var list: VBoxContainer = made[1]

	var delete := _button("Delete item", func(): show_page("confirm_delete"))
	delete.add_theme_color_override("font_color", Color(1.0, 0.55, 0.5))
	list.add_child(delete)

	_light_shadows = CheckButton.new()
	_light_shadows.text = "Shadows"
	_light_shadows.custom_minimum_size = Vector2(0, 62)
	_light_shadows.focus_mode = Control.FOCUS_NONE
	_light_shadows.toggled.connect(func(on): light_shadows_changed.emit(on))
	list.add_child(_light_shadows)

	list.add_child(_section("Brightness"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	for level in RoomLight.BRIGHTNESS:
		var lvl: String = level
		var b := _button(lvl, func(): light_brightness_chosen.emit(lvl))
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_light_brightness_buttons[lvl] = b
		row.add_child(b)
	list.add_child(row)

	list.add_child(_section("Colour"))
	for c in RoomLight.COLORS:
		var cname: String = c
		var b := _button("      " + cname, func(): light_color_chosen.emit(cname))
		b.toggle_mode = true
		var swatch := ColorRect.new()
		swatch.color = RoomLight.COLORS[cname]
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swatch.position = Vector2(14, 14)
		swatch.size = Vector2(34, 34)
		b.add_child(swatch)
		_light_color_buttons[cname] = b
		list.add_child(b)
	return made[0]


func set_light_gizmos(on: bool) -> void:
	_gizmo_toggle.set_pressed_no_signal(on)


## Shows the empty room controls. Only the headset can scan the room.
func set_empty_room_available(on: bool) -> void:
	_empty_room_box.visible = on
	_can_scan = on


func set_empty_room(on: bool) -> void:
	_empty_room_toggle.set_pressed_no_signal(on)


func _build_confirm_delete_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	_delete_question = Label.new()
	_delete_question.add_theme_font_size_override("font_size", 34)
	_delete_question.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_delete_question)
	box.add_child(_hint("This can't be undone. Your saved file only changes when you save again."))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var yes := _button("Delete", func():
		var piece := _selection
		close()
		if piece:
			delete_requested.emit(piece))
	yes.add_theme_color_override("font_color", Color(1.0, 0.55, 0.5))
	var no := _button("Cancel", func(): show_page("object"))
	for b in [yes, no]:
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(b)
	box.add_child(row)
	return box


## Your share code, live sync, watching someone else, and lining the room up.
func _build_share_page() -> Control:
	var made := _scroll_page("share")
	var box: VBoxContainer = made[1]
	box.add_theme_constant_override("separation", 10)
	_share_code = Label.new()
	_share_code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_share_code.add_theme_font_size_override("font_size", 88)
	box.add_child(_share_code)
	_share_hint = _hint("Your share code. It stays the same on this device. With it, others can load your online rooms and watch you live, but can't change anything.")
	box.add_child(_share_hint)

	_share_toggle = CheckButton.new()
	_share_toggle.text = "Share live"
	_share_toggle.custom_minimum_size = Vector2(0, 62)
	_share_toggle.focus_mode = Control.FOCUS_NONE
	_share_toggle.toggled.connect(func(on): live_share_toggled.emit(on))
	box.add_child(_share_toggle)
	_sync_status = _hint("")
	_sync_status.add_theme_color_override("font_color", Color(0.6, 0.9, 0.6))
	box.add_child(_sync_status)

	_rewatch_btn = _button("", func():
		_code_draft = _last_code
		_use_code("watch"))
	_rewatch_btn.visible = false
	box.add_child(_rewatch_btn)
	_watch_btn = _button("Watch someone live  ›", func(): _open_code_page("watch"))
	box.add_child(_watch_btn)
	_stop_watch_btn = _button("Stop watching", func(): stop_watching_requested.emit())
	_stop_watch_btn.visible = false
	box.add_child(_stop_watch_btn)

	box.add_child(_section("Line up with the other person"))
	box.add_child(_hint("In the same real room, the easiest way: everyone picks the same two marks on the floor, like two corners of a rug, and uses Line up on two marks, tapping mark 1 then mark 2. Or, while watching, hold your device against theirs and use Match."))
	_match_hint = _hint("Hold this device right next to theirs, facing the same way, keep both still for two seconds, then tap Match.")
	box.add_child(_match_hint)
	_match_btn = _button("Match their view", func(): match_requested.emit())
	box.add_child(_match_btn)
	_match_height = CheckButton.new()
	_match_height.text = "Match height too"
	_match_height.button_pressed = true
	_match_height.custom_minimum_size = Vector2(0, 62)
	_match_height.focus_mode = Control.FOCUS_NONE
	_match_height.toggled.connect(func(on): match_height_toggled.emit(on))
	box.add_child(_match_height)
	box.add_child(_button("Move the room by hand", func(): adjust_room_requested.emit()))
	box.add_child(_button("Line up on two marks", func(): align_requested.emit()))
	_align_reset_btn = _button("Undo line-up", func(): align_reset_requested.emit())
	box.add_child(_align_reset_btn)
	box.add_child(_button("‹  Back", func(): show_page("system")))
	return made[0]


## Online rooms: yours (with upload), or someone else's from their share code.
func _build_server_rooms_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_server_rooms_status = _hint("")
	box.add_child(_server_rooms_status)
	_upload_btn = _button("Save and upload this room", func(): upload_room_requested.emit(_can_scan and _upload_scan.button_pressed))
	box.add_child(_upload_btn)
	_upload_scan = CheckButton.new()
	_upload_scan.text = "Include room scan"
	_upload_scan.custom_minimum_size = Vector2(0, 62)
	_upload_scan.focus_mode = Control.FOCUS_NONE
	_upload_scan.toggled.connect(func(on): _upload_scan_hint.visible = on)
	box.add_child(_upload_scan)
	_upload_scan_hint = _hint("Adds this room's walls, floor, doors, windows and where your real furniture is. Anyone with your share code can then see its floor plan. Upload again with this off to remove it.")
	_upload_scan_hint.visible = false
	box.add_child(_upload_scan_hint)
	var made := _scroll_page("server_rooms")
	var scroll: ScrollContainer = made[0]
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_server_rooms_list = made[1]
	box.add_child(scroll)
	_from_code_btn = _button("Rooms from a share code  ›", func(): _open_code_page("rooms"))
	box.add_child(_from_code_btn)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var back := _button("‹  Back", func():
		if _server_rooms_code.is_empty():
			show_page("system")
		else:
			open_server_rooms(""))
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(back)
	var refresh := _button("Refresh", func(): open_server_rooms(_server_rooms_code))
	refresh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(refresh)
	box.add_child(row)
	return box


## A keyboard with only the letters share codes use.
func _build_enter_code_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.add_child(_hint("Type the other person's 5-character share code:"))
	_code_label = Label.new()
	_code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_code_label.add_theme_font_size_override("font_size", 64)
	_code_label.custom_minimum_size = Vector2(0, 90)
	box.add_child(_code_label)
	var keys_from := box.get_child_count()
	var chars := RoomServer.CODE_CHARS
	for r in 4:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		for i in 8:
			var key: String = chars[r * 8 + i]
			row.add_child(_key_button(key, func():
				if _code_draft.length() < 5:
					_set_code_draft(_code_draft + key)))
		box.add_child(row)
	var extras := HBoxContainer.new()
	extras.add_theme_constant_override("separation", 4)
	extras.add_child(_key_button("Del", func(): _set_code_draft(_code_draft.left(-1))))
	extras.add_child(_key_button("Clear", func(): _set_code_draft("")))
	box.add_child(extras)
	_use_phone_keyboard("enter_code", box, _code_label, keys_from, LineEdit.KEYBOARD_TYPE_DEFAULT, 5,
		func(t: String):
			var clean := ""
			for c in t.to_upper():
				if RoomServer.CODE_CHARS.contains(c):
					clean += c
			_code_draft = clean.left(5)
			return _code_draft,
		func(): _use_code(_code_purpose))

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	var watch := _button("Watch live", func(): _use_code("watch"))
	var rooms := _button("Their rooms", func(): _use_code("rooms"))
	var cancel := _button("Cancel", func(): show_page("share" if _code_purpose == "watch" else "server_rooms"))
	for b in [watch, rooms, cancel]:
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_child(b)
	box.add_child(actions)
	return box


## Shown while the whole room is being moved by hand.
func _build_adjust_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var how := "Drag anywhere to slide the room. Twist two fingers to turn it, or slide two fingers up or down to raise or lower it." if screen_mode \
			else "Hold the trigger and point across the floor to slide the room. Push the thumbstick left or right to turn it around the spot you point at, or up or down to raise or lower it."
	box.add_child(_hint(how + " Line it up with what you see, then tap Done."))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var done := _button("Done", func(): adjust_room_finished.emit(true))
	var cancel := _button("Cancel", func(): adjust_room_finished.emit(false))
	for b in [done, cancel]:
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(b)
	box.add_child(row)
	return box


func _open_code_page(purpose: String) -> void:
	_code_purpose = purpose
	show_page("enter_code")
	_set_code_draft(_code_draft)


func _set_code_draft(text: String) -> void:
	_code_draft = text
	_code_label.text = text + "_".repeat(maxi(5 - text.length(), 0))
	_set_field_text("enter_code", text)


func _use_code(what: String) -> void:
	var code := RoomServer.clean_code(_code_draft)
	if code.is_empty():
		show_status("A share code has 5 letters and numbers.")
		return
	if what == "watch":
		show_page("share")
		watch_requested.emit(code)
	else:
		open_server_rooms(code)


## Shows the online rooms page and asks for its list. code "" means your own rooms.
func open_server_rooms(code: String) -> void:
	_server_rooms_code = code
	show_page("server_rooms")
	_upload_btn.visible = code.is_empty()
	_upload_scan.visible = code.is_empty() and _can_scan
	_upload_scan_hint.visible = _upload_scan.visible and _upload_scan.button_pressed
	_from_code_btn.visible = code.is_empty()
	for child in _server_rooms_list.get_children():
		child.queue_free()
	_server_rooms_status.text = "Loading..."
	server_rooms_requested.emit(code)


## entries: [{id, name, detail}]. Ignored if the page has moved on to another code.
func set_server_rooms(code: String, entries: Array) -> void:
	if code != _server_rooms_code:
		return
	for child in _server_rooms_list.get_children():
		child.queue_free()
	for entry in entries:
		var e: Dictionary = entry
		var b := _button("%s\n%s" % [e.name, e.get("detail", "")], func(): server_room_chosen.emit(code, e.id))
		b.custom_minimum_size = Vector2(0, 92)
		_server_rooms_list.add_child(b)
	if entries.is_empty():
		_server_rooms_status.text = "No rooms uploaded yet." if code.is_empty() else "%s hasn't uploaded any rooms." % code
	else:
		_server_rooms_status.text = "Pick a room to load it. Unsaved changes to this room are lost."


## The scan is chosen for one upload at a time, so it's never sent by accident.
func clear_upload_scan() -> void:
	_upload_scan.button_pressed = false


func set_server_rooms_status(text: String) -> void:
	_server_rooms_status.text = text


func set_share_code(code: String) -> void:
	_share_code.text = code


func set_room_server_url(url: String) -> void:
	_room_server_url = url
	_room_server_label.text = url if not url.is_empty() else "(not set)"


## sharing: this device is sharing live. watching: the code being watched, or "".
func set_sync_state(sharing: bool, watching: String) -> void:
	_share_toggle.set_pressed_no_signal(sharing)
	_share_toggle.disabled = not watching.is_empty()
	_watch_btn.visible = watching.is_empty()
	_stop_watch_btn.visible = not watching.is_empty()
	_stop_watch_btn.text = "Stop watching %s" % watching
	_match_btn.visible = not watching.is_empty()
	_match_hint.visible = not watching.is_empty()
	_match_height.visible = not watching.is_empty()
	_rewatch_btn.visible = watching.is_empty() and not _last_code.is_empty()


## The code typed last time: offered as a one-tap button, and filled in on the code page.
func set_last_code(code: String) -> void:
	_last_code = code
	if code.is_empty():
		return
	_rewatch_btn.text = "Watch %s again" % code
	_rewatch_btn.visible = _stop_watch_btn != null and not _stop_watch_btn.visible
	if _code_draft.is_empty() or _current_page != "enter_code":
		_set_code_draft(code)


func set_match_height(on: bool) -> void:
	_match_height.set_pressed_no_signal(on)


func set_sync_status(text: String) -> void:
	_sync_status.text = text


func set_align_reset_visible(on: bool) -> void:
	_align_reset_btn.visible = on


func _edit_server(mode: String) -> void:
	_server_mode = mode
	_server_draft = _room_server_url if mode == "rooms" else _server_url
	_server_edit_label.text = _server_draft
	_set_field_text("server", _server_draft)
	_server_hint.text = "The room server's address, like https://ssgtech.net/mobileSync/:" if mode == "rooms" \
			else "The folder that holds materials.txt:"
	show_page("server")


## A small on-panel keyboard, since there's no text field keyboard in the headset here.
func _build_server_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_server_hint = _hint("The folder that holds materials.txt:")
	box.add_child(_server_hint)
	_server_edit_label = Label.new()
	_server_edit_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_server_edit_label.add_theme_font_size_override("font_size", 22)
	_server_edit_label.custom_minimum_size = Vector2(0, 64)
	box.add_child(_server_edit_label)
	var keys_from := box.get_child_count()

	for row_keys in ["1234567890", "qwertyuiop", "asdfghjkl-", "zxcvbnm_.:", "/~?=&%#@+"]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		for k in row_keys:
			var key: String = k
			var b := _button(key, func(): _type(key))
			b.alignment = HORIZONTAL_ALIGNMENT_CENTER
			b.custom_minimum_size = Vector2(51, 54)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.add_theme_font_size_override("font_size", 24)
			row.add_child(b)
		box.add_child(row)

	var extras := HBoxContainer.new()
	extras.add_theme_constant_override("separation", 4)
	for pair in [["https://", "https://"], ["http://", "http://"], [".com", ".com"], ["Del", ""], ["Clear", ""]]:
		var label: String = pair[0]
		var text: String = pair[1]
		var b := _button(label, func():
			if label == "Del":
				_server_draft = _server_draft.left(-1)
			elif label == "Clear":
				_server_draft = ""
			else:
				_server_draft += text
			_server_edit_label.text = _server_draft)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.custom_minimum_size = Vector2(0, 54)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 22)
		extras.add_child(b)
	box.add_child(extras)
	_use_phone_keyboard("server", box, _server_edit_label, keys_from, LineEdit.KEYBOARD_TYPE_URL, 200,
		func(t: String):
			_server_draft = t
			return t,
		func(): _server_chosen(_server_draft.strip_edges()))

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	var use := _button("Use this", func(): _server_chosen(_server_draft.strip_edges()))
	var reset := _button("Default", func(): _server_chosen(""))
	var cancel := _button("Cancel", func(): show_page("system"))
	for b in [use, reset, cancel]:
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_child(b)
	box.add_child(actions)
	return box


func _server_chosen(url: String) -> void:
	show_page("system")
	if _server_mode == "rooms":
		room_server_url_changed.emit(url)
	else:
		server_url_changed.emit(url)


## The name of the room that was last saved or loaded, offered when saving again.
func set_current_room_name(room_name: String) -> void:
	_current_room_name = room_name


## entries: [{id, name, detail}]
func set_room_list(entries: Array) -> void:
	for child in _rooms_list.get_children():
		child.queue_free()
	for entry in entries:
		var e: Dictionary = entry
		var b := _button("%s\n%s" % [e.name, e.get("detail", "")], func(): room_chosen.emit(e.id))
		b.custom_minimum_size = Vector2(0, 92)
		_rooms_list.add_child(b)
	_rooms_status.text = "No saved rooms yet." if entries.is_empty() else "Pick a room to load it. Unsaved changes to this room are lost."


func set_rooms_status(text: String) -> void:
	_rooms_status.text = text


func _build_save_room_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.add_child(_hint("Room name (saving with an existing name replaces it):"))
	_name_label = Label.new()
	_name_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_name_label.add_theme_font_size_override("font_size", 32)
	_name_label.custom_minimum_size = Vector2(0, 56)
	box.add_child(_name_label)
	var keys_from := box.get_child_count()

	for row_keys in ["1234567890", "qwertyuiop", "asdfghjkl'", "zxcvbnm-.&"]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		for k in row_keys:
			var key: String = k
			var b := _key_button(key, func(): _name_type(b_text_for(key)))
			_name_keys.append(b)
			row.add_child(b)
		box.add_child(row)

	var extras := HBoxContainer.new()
	extras.add_theme_constant_override("separation", 4)
	var shift := _key_button("Shift", func():
		_name_shift = not _name_shift
		_refresh_name_keys())
	var space := _key_button("Space", func(): _name_type(" "))
	space.size_flags_stretch_ratio = 2.5
	var del := _key_button("Del", func(): _set_name_draft(_name_draft.left(-1)))
	var clear := _key_button("Clear", func(): _set_name_draft(""))
	for b in [shift, space, del, clear]:
		extras.add_child(b)
	box.add_child(extras)
	_use_phone_keyboard("save_room", box, _name_label, keys_from, LineEdit.KEYBOARD_TYPE_DEFAULT, 40,
		func(t: String):
			_name_draft = t
			return t,
		_save_named_room)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	var save := _button("Save", _save_named_room)
	var cancel := _button("Cancel", func(): show_page("system"))
	for b in [save, cancel]:
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_child(b)
	box.add_child(actions)
	_refresh_name_keys()
	return box


func _build_load_room_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_rooms_status = _hint("")
	box.add_child(_rooms_status)
	var made := _scroll_page("load_room")
	var scroll: ScrollContainer = made[0]
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rooms_list = made[1]
	box.add_child(scroll)
	box.add_child(_button("‹  Back", func(): show_page("system")))
	return box


## Screen mode: swaps a page's on-panel keyboard (its label and the rows from keys_from
## up to the last one added) for a text field that brings up the phone's keyboard.
## on_change gets the typed text and returns it cleaned up; on_submit runs on Enter.
func _use_phone_keyboard(page: String, box: VBoxContainer, label: Label, keys_from: int,
		type: LineEdit.VirtualKeyboardType, max_len: int, on_change: Callable, on_submit: Callable) -> void:
	if not screen_mode:
		return
	label.visible = false
	for i in range(keys_from, box.get_child_count()):
		(box.get_child(i) as Control).visible = false
	var field := LineEdit.new()
	field.virtual_keyboard_type = type
	field.max_length = max_len
	field.custom_minimum_size = Vector2(0, 72)
	field.add_theme_font_size_override("font_size", 30)
	field.add_theme_stylebox_override("normal", _box(Color(1, 1, 1, 0.1)))
	field.add_theme_stylebox_override("focus", _box(Color(1, 1, 1, 0.14)))
	field.text_changed.connect(func(t: String):
		var clean: String = on_change.call(t)
		if clean != t:
			field.text = clean
			field.caret_column = clean.length())
	field.text_submitted.connect(func(_t): on_submit.call())
	box.add_child(field)
	box.move_child(field, label.get_index() + 1)
	_fields[page] = field


func _set_field_text(page: String, text: String) -> void:
	var field: LineEdit = _fields.get(page)
	if field and field.text != text:
		field.text = text
		field.caret_column = text.length()


func _focus_field(page: String) -> void:
	var field: LineEdit = _fields.get(page)
	if field and field.is_visible_in_tree():
		field.grab_focus()
		field.caret_column = field.text.length()
		field.edit()


func _key_button(label: String, on_pressed: Callable) -> Button:
	var b := _button(label, on_pressed)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(51, 54)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 24)
	return b


func b_text_for(k: String) -> String:
	return k.to_upper() if _name_shift else k


func _name_type(text: String) -> void:
	if _name_draft.length() >= 40:
		return
	_set_name_draft(_name_draft + text)
	# Like a phone keyboard: capital after a space or at the start, lower case otherwise.
	_name_shift = text == " "
	_refresh_name_keys()


func _save_named_room() -> void:
	var room_name := _name_draft.strip_edges()
	if room_name.is_empty():
		show_status("Type a name first.")
		return
	show_page("system")
	save_room_requested.emit(room_name)


func _set_name_draft(text: String) -> void:
	_name_draft = text
	_name_label.text = text + "|"
	_set_field_text("save_room", text)
	if text.is_empty():
		_name_shift = true
		_refresh_name_keys()


func _refresh_name_keys() -> void:
	for b in _name_keys:
		b.text = b.text.to_upper() if _name_shift else b.text.to_lower()


func _type(key: String) -> void:
	_server_draft += key
	_server_edit_label.text = _server_draft


func _button(text: String, on_pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, 62)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(on_pressed)
	return b


func _section(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 26)
	l.add_theme_color_override("font_color", Color(0.6, 0.75, 1.0))
	return l


func _hint(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 22)
	l.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	return l


func _box(color: Color, radius := 12, margin := 14) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb
