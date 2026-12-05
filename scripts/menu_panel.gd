class_name MenuPanel
extends Node3D
## A floating, scrollable menu. The UI is drawn into a SubViewport and shown on a quad;
## hand pointers send it pointer events through pointer_move / pointer_press / pointer_release.

signal save_requested
signal add_furniture_requested(type: String)
signal fabric_chosen(fabric: String)
signal color_chosen(color_name: String)
signal closed

const LAYER := 16  # Physics layer 5, which the pointer ray looks for.
const SIZE_M := Vector2(0.48, 0.66)  # Size in the room, metres.
const SIZE_PX := Vector2i(600, 825)
const DRAG_START_PX := 14.0

var _viewport: SubViewport
var _quad: MeshInstance3D
var _pages := {}
var _scroll: ScrollContainer
var _title: Label
var _status: Label
var _share_code: Label
var _fabric_buttons := {}
var _color_buttons := {}
var _selection_hint: Label

# Pointer state (one pointer at a time drives the panel).
var _pointer_owner: Object
var _last_px := Vector2.ZERO
var _press_px := Vector2.ZERO
var _pressed := false
var _dragging := false
var _drag_scroll_start := 0


func _ready() -> void:
	_build_viewport()
	_build_quad()
	_build_ui()
	visible = false
	_set_collision(false)


# ---------------------------------------------------------------- public API

## Opens the menu in front of the viewer, between their head and the given point.
func open_at(head: Transform3D, towards: Vector3, selection: Furniture) -> void:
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
	show_page("main")
	set_selection(selection)
	_status.text = ""
	visible = true
	_set_collision(true)


func close() -> void:
	if not visible:
		return
	visible = false
	_set_collision(false)
	_pressed = false
	_dragging = false
	closed.emit()


func set_selection(selection: Furniture) -> void:
	var has := selection != null
	_title.text = Furniture.type_label(selection.type) if has else "XR Couch"
	_selection_hint.visible = not has
	for f in _fabric_buttons:
		var b: Button = _fabric_buttons[f]
		b.disabled = not has
		b.button_pressed = has and selection.fabric == f
	for c in _color_buttons:
		var b: Button = _color_buttons[c]
		b.disabled = not has
		b.button_pressed = has and selection.color_name == c


func show_status(text: String) -> void:
	_status.text = text


func show_page(page: String) -> void:
	for p in _pages:
		_pages[p].visible = p == page
	if page == "main":
		_scroll.scroll_vertical = 0


func is_panel_collider(collider: Object) -> bool:
	return collider != null and collider.get_parent() == self


# ---------------------------------------------------------------- pointer input

func pointer_move(by: Object, world_point: Vector3) -> void:
	var px := _to_px(world_point)
	_last_px = px
	if _pressed and by == _pointer_owner:
		if not _dragging and px.distance_to(_press_px) > DRAG_START_PX and _scroll_under(px):
			_dragging = true
			_drag_scroll_start = _scroll.scroll_vertical
		if _dragging:
			_scroll.scroll_vertical = _drag_scroll_start - int(px.y - _press_px.y)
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
	_scroll.scroll_vertical += int(amount * 900.0 * delta)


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


func _set_collision(on: bool) -> void:
	var body := get_node_or_null("PanelBody") as StaticBody3D
	if body:
		body.collision_layer = LAYER if on else 0


func _to_px(world_point: Vector3) -> Vector2:
	var local := global_transform.affine_inverse() * world_point
	var u := local.x / SIZE_M.x + 0.5
	var v := 0.5 - local.y / SIZE_M.y
	return Vector2(clampf(u, 0.0, 1.0) * SIZE_PX.x, clampf(v, 0.0, 1.0) * SIZE_PX.y)


func _scroll_under(px: Vector2) -> bool:
	return _pages["main"].visible and _scroll.get_global_rect().has_point(px)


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
	_viewport.add_child(root)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 12)
	root.add_child(outer)

	var header := HBoxContainer.new()
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 38)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)
	var close_btn := _button("Close", close)
	header.add_child(close_btn)
	outer.add_child(header)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 24)
	_status.add_theme_color_override("font_color", Color(0.6, 0.9, 0.6))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(_status)

	var pages := Control.new()
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(pages)

	_pages["main"] = _build_main_page()
	_pages["add"] = _build_add_page()
	_pages["share"] = _build_share_page()
	for p in _pages.values():
		p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pages.add_child(p)


func _build_main_page() -> Control:
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 8)
	_scroll.add_child(list)

	list.add_child(_button("Save selections", func(): save_requested.emit()))
	list.add_child(_button("Share options", _on_share))
	list.add_child(_button("Add furniture  ›", func(): show_page("add")))

	_selection_hint = Label.new()
	_selection_hint.text = "Point at a piece and tap to change its fabric and colour."
	_selection_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_selection_hint.add_theme_font_size_override("font_size", 24)
	_selection_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	list.add_child(_selection_hint)

	list.add_child(_section("Fabric"))
	for f in FabricLibrary.FABRICS:
		var b := _button(FabricLibrary.fabric_label(f), func(): fabric_chosen.emit(f))
		b.toggle_mode = true
		_fabric_buttons[f] = b
		list.add_child(b)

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
	return _scroll


func _build_add_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.add_child(_section("Add furniture"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	for t in Furniture.TYPES:
		var b := _button(Furniture.type_label(t), func(): add_furniture_requested.emit(t))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(b)
	box.add_child(grid)
	box.add_child(_button("‹  Back", func(): show_page("main")))
	return box


func _build_share_page() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	box.add_child(_section("Share options"))
	_share_code = Label.new()
	_share_code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_share_code.add_theme_font_size_override("font_size", 96)
	box.add_child(_share_code)
	var note := Label.new()
	note.text = "Sharing isn't hooked up yet."
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_font_size_override("font_size", 24)
	note.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	box.add_child(note)
	box.add_child(_button("‹  Back", func(): show_page("main")))
	return box


func _on_share() -> void:
	const CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	var code := ""
	for i in 5:
		code += CHARS[randi() % CHARS.length()]
	_share_code.text = code
	show_page("share")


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


func _box(color: Color, radius := 12, margin := 14) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb
