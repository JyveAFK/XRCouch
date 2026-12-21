extends Node
## The Android phone version: camera passthrough with ARCore, finding the floor, and
## touch controls. Used by scenes/phone_main.tscn; main.gd does everything else
## (menus, furniture, lights, saving) the same way as on the headset.
##
## ARCore comes from the PocketAR addon, which is only added to the phone build
## (see tools/configure_phone.py). So this script reaches PocketAR by name instead of
## by type, and the headset build never loads it. On a computer, or if the addon is
## missing, it shows a plain 3D view instead so the screens can be tried out.
##
## Touch controls:
## - Tap a piece, or a light's ball: select it and open its menu.
## - Tap empty space: open the room menu, or close the open menu. Either way nothing
##   stays selected.
## - Drag a piece: slide it across the floor. Drag a light's ball: move it at its height.
##   Sectional sofa pieces snap together.
## - Twist two fingers: turn the selected piece or light (or the one under the first finger).
## - Pinch or spread two fingers with a light selected: lower or raise it.
## - With nothing selected, drag empty floor to slide the whole room into place, twist
##   two fingers to turn it, and slide two fingers up or down to raise or lower it.
## - Gear button (top right): the system menu (save, load, share, ...).
## - While marking (Line up on two marks): tap the floor at each mark. Nothing else
##   reacts to taps or drags until both are in.
## - While adjust_room is set (Move the room by hand): the same room gestures, starting
##   anywhere, even on a piece.

signal tapped(pointer: Node, target: Node3D, point: Vector3)
signal grab_started(pointer: Node, target: Node3D)
signal menu_button_pressed(pointer: Node)
## While marking (Line up on two marks): a tap on the floor, in world space.
signal floor_marked(point: Vector3)

const AR_VIEW_SCENE := "res://addons/pocketar/ar_view.tscn"
const PLANE_VISUALIZER := "res://addons/pocketar/ar_plane_visualizer.gd"
const UI_WIDTH_PX := 640.0  # The HUD is scaled so this many of its pixels fill the short side.
const DRAG_START := 0.025  # Fraction of the screen's short side a finger moves before it's a drag.
const RAY_LENGTH := 20.0
const PINCH_HEIGHT_GAIN := 2.0  # Metres a light rises for a spread the full height of the screen.
const ROOM_LIFT_GAIN := 1.5  # Metres the room rises for a two-finger slide the full height of the screen.
const LIGHT_MIN_Y := 0.1
const LIGHT_MAX_Y := 4.0
const HINT_SECONDS := 8.0

var main  # main.gd (untyped: it has no class name)
## Set while the whole room is being moved by hand; null otherwise.
var adjust_room: Node3D
var _room_drag_last = null  # Vector3 world floor point under the finger, or null.
var room: Node3D
var menu: MenuPanel
var ar: Control  # PocketAR's ARView, or null on a computer.
var desktop_camera: Camera3D

var _planes: Node3D  # PocketAR's ARPlaneVisualizer
var _anchor: Object  # PocketAR's ARAnchorTracker that the room hangs from, if any.
var _anchor_node: Node3D
var _room_placed := false
var _hint_until := 0.0
var _marking := false
var _mark_hit: Object  # PocketAR's raycast hit for mark 1, so the room can be anchored there.
var _note := ""  # A message from main.gd, shown in place of the usual hint.

var _hud: CanvasLayer
var _status_panel: PanelContainer
var _status: Label
var _retry: Button
var _gear: Button

# Touches, in pixels local to the AR view.
var _touches := {}  # index -> Vector2
var _press_index := -1
var _press_pos := Vector2.ZERO
var _press_target: Node3D
var _press_hit := Vector3.ZERO  # Room space.
var _dragging := false
var _multi := false  # A second finger came down during this press.
var _held: Node3D
var _grab_height := 0.0
var _grab_offset := Vector3.ZERO
var _twist_target: Node3D
var _twist_angle := 0.0
var _twist_dist := 0.0
var _room_drag := false  # This one-finger drag is sliding the whole room.
var _room_twist := false  # These two fingers are turning or lifting the whole room.
var _two_mode := ""  # "turn" or "lift" once a room gesture is clearly one or the other.
var _two_mid := Vector2.ZERO  # Midpoint of the two fingers, in pixels.
var _two_turn_px := 0.0  # How far the fingers have gone round and up/down since they came down.
var _two_lift_px := 0.0


## Called by main.gd from its _ready. Sets main.camera and moves the Room where it belongs.
func setup(p_main) -> void:
	main = p_main
	room = main.room
	menu = main.menu
	_build_hud()
	if OS.get_name() == "Android" and ClassDB.class_exists("PocketAR") and ResourceLoader.exists(AR_VIEW_SCENE):
		_start_ar()
	else:
		_start_desktop()


## Drops any reference to a piece that is about to be deleted.
func forget(piece: Node3D) -> void:
	if _held == piece:
		_held = null
	if _press_target == piece:
		_press_target = null
	if _twist_target == piece:
		_twist_target = null


func _notification(what: int) -> void:
	# Android's back gesture closes the menu first, then leaves the app.
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if menu and menu.visible:
			menu.close()
		else:
			get_tree().quit()


func _process(_delta: float) -> void:
	if _hint_until > 0.0 and Time.get_ticks_msec() / 1000.0 > _hint_until:
		_hint_until = 0.0
		if not _marking:
			_note = ""
		_update_status()


# ---------------------------------------------------------------- AR session

func _start_ar() -> void:
	ar = (load(AR_VIEW_SCENE) as PackedScene).instantiate() as Control
	var backends: Dictionary = ar.get_script().get_script_constant_map()["Backend"]
	ar.set("backend", backends["ARCORE"])
	ar.set("plane_finding_mode", _pa("PLANE_FINDING_HORIZONTAL"))
	ar.set("handle_presses", false)
	ar.set("environment", _make_environment(false))
	add_child(ar)
	move_child(ar, 0)
	ar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ar.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var scene_root: Node3D = ar.get("scene_root")
	scene_root.add_child(_make_sun())
	room.reparent(scene_root, false)
	room.transform = Transform3D.IDENTITY
	room.visible = false
	main.camera = ar.get("camera")

	_planes = load(PLANE_VISUALIZER).new()
	_planes.set("ar_view", ar)
	scene_root.add_child(_planes)

	ar.connect("session_state_changed", func(_s): _update_status())
	ar.connect("tracking_reason_changed", func(_r): _update_status())
	ar.connect("session_generation_changed", _on_generation_changed)
	menu.add_system_action("Place room again", _restart_placing)
	_update_status()


## Tracking was reset, so the room's anchor is gone: ask for the floor again.
func _on_generation_changed(_generation: int) -> void:
	if _room_placed:
		_restart_placing()
		_status.text = "Tracking was reset. Tap the floor again to put the room back."


func is_room_placed() -> bool:
	return _room_placed


## Asks for the floor again, to line the room up with someone else's. False on a computer.
func place_room_again() -> bool:
	if not ar:
		return false
	_restart_placing()
	return true


func _restart_placing() -> void:
	menu.close()
	_drop()
	_clear_anchor()
	room.visible = false
	_room_placed = false
	if _planes:
		_planes.visible = true
	_update_status()


## Puts the room's origin on the floor where the user tapped, facing the way the phone faces.
func _place_room(view_pt: Vector2) -> void:
	var hits: Array = ar.call("raycast", view_pt, _pa("ALIGNMENT_MASK_HORIZONTAL_UPWARD"))
	if hits.is_empty():
		_status.text = "That isn't on a found part of the floor. Tap where the floor shows the pattern."
		_status_panel.visible = true
		return
	var hit: Object = hits[0]
	var hit_pose: Transform3D = hit.get("pose")
	var cam: Transform3D = (ar.get("camera") as Node3D).global_transform
	var fwd := -cam.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
	var desired := Transform3D(Basis(Vector3.UP, atan2(-fwd.x, -fwd.z)), hit_pose.origin)
	_note = ""
	_hang_room(desired, hit)


## Puts the room at a world transform (from main.gd lining it up on two marks).
func place_room_at(desired: Transform3D) -> void:
	if not ar:
		room.global_transform = desired
		_hint_until = Time.get_ticks_msec() / 1000.0 + HINT_SECONDS
		_update_status()
		return
	_hang_room(desired, _mark_hit)
	_mark_hit = null


## Hangs the room from an ARCore anchor at the hit, if there is one, so it stays put
## as ARCore refines its map.
func _hang_room(desired: Transform3D, hit: Object) -> void:
	_clear_anchor()
	var holder: Node3D = ar.get("scene_root")
	var local := desired
	var anchor: Object = ar.call("create_anchor_from_hit", hit) if hit else null
	if anchor:
		var node: Node3D = ar.call("add_anchor_node", anchor)
		if node:
			_anchor = anchor
			_anchor_node = node
			holder = node
			local = (anchor.get("transform") as Transform3D).affine_inverse() * desired
		else:
			ar.call("remove_anchor", anchor)
	room.reparent(holder, false)
	room.transform = local
	room.visible = true
	_room_placed = true
	_planes.visible = false
	_hint_until = Time.get_ticks_msec() / 1000.0 + HINT_SECONDS
	_update_status()


## Starts taking floor marks for lining up. Taps then only set marks.
func start_marking() -> void:
	menu.close()
	_drop()
	_marking = true
	_mark_hit = null
	_note = ""
	if _planes:
		_planes.visible = true
	_update_status()


func stop_marking() -> void:
	_marking = false
	if _planes:
		_planes.visible = not _room_placed
	_update_status()


## Shows a message in the status box. It goes after a while once marking is over.
func show_hint(text: String) -> void:
	_note = text
	_hint_until = Time.get_ticks_msec() / 1000.0 + HINT_SECONDS
	_update_status()


## The node line-up markers go under, so they're in the camera's world.
func marker_parent() -> Node3D:
	return ar.get("scene_root") if ar else main


func _mark(view_pt: Vector2) -> void:
	if ar:
		var hits: Array = ar.call("raycast", view_pt, _pa("ALIGNMENT_MASK_HORIZONTAL_UPWARD"))
		if hits.is_empty():
			show_hint("That isn't on a found part of the floor. Move the phone slowly over the floor until it shows the pattern, then tap the mark.")
			return
		var hit: Object = hits[0]
		if _mark_hit == null:
			_mark_hit = hit
		floor_marked.emit((hit.get("pose") as Transform3D).origin)
		return
	var p = _floor_hit(view_pt)
	if p != null:
		floor_marked.emit(p)


func _clear_anchor() -> void:
	if ar and room.get_parent() != ar.get("scene_root"):
		room.reparent(ar.get("scene_root"), false)
	if _anchor:
		ar.call("remove_anchor", _anchor)
		_anchor = null
	if is_instance_valid(_anchor_node):
		_anchor_node.queue_free()
	_anchor_node = null


func _update_status() -> void:
	var text := ""
	var retry := false
	if ar:
		match _enum_name("SessionState", int(ar.get("session_state"))):
			"UNSUPPORTED":
				text = "This phone doesn't support ARCore, so XR Couch can't show furniture in the room."
			"NEEDS_INSTALL":
				text = "Google Play Services for AR needs installing or updating. Tap Retry."
				retry = true
			"INSTALLING":
				text = "Finish installing Google Play Services for AR, then come back."
			"PERMISSION_DENIED":
				text = "XR Couch needs the camera to see the room. Tap Retry, or allow Camera in the app's settings."
				retry = true
			"FAILED":
				text = "AR stopped working. Tap Retry."
				retry = true
			"PAUSED":
				text = "AR is paused."
			"TRACKING":
				text = _tracking_text()
			_:
				text = "Starting the camera..."
	elif _marking:
		text = _note if not _note.is_empty() else _marking_hint()
	elif _hint_until > 0.0:
		text = _note if not _note.is_empty() else _controls_hint()
	_status.text = text
	_status_panel.visible = not text.is_empty()
	_retry.visible = retry


func _tracking_text() -> String:
	match _enum_name("TrackingReason", int(ar.get("tracking_reason"))):
		"INSUFFICIENT_LIGHT":
			return "It's too dark to track the room. Turn on a light."
		"EXCESSIVE_MOTION":
			return "Move the phone more slowly."
		"INSUFFICIENT_FEATURES":
			return "Point the phone at something with more detail, like a rug or furniture."
		"CAMERA_UNAVAILABLE":
			return "Another app is using the camera."
	if _marking:
		return _note if not _note.is_empty() else _marking_hint()
	if _hint_until > 0.0 and not _note.is_empty():
		return _note
	if not _room_placed:
		return "Move the phone slowly over the floor. When the floor shows a pattern, tap it where the middle of the room should be. The room faces the way the phone points."
	if _hint_until > 0.0:
		return _controls_hint()
	return ""


func _marking_hint() -> String:
	return "Everyone picks the same two marks on the floor, at least a metre apart, like two corners of a rug. Tap mark 1 first, then mark 2."


func _controls_hint() -> String:
	return "Tap empty space for the room menu, or tap a piece to change it. Drag a piece to move it; twist two fingers to turn it. Drag empty floor to move the whole room; slide two fingers up or down to raise or lower it. The gear is for save and load."


func _on_retry() -> void:
	if Engine.has_singleton("PocketARPlugin"):
		Engine.get_singleton("PocketARPlugin").call("requestSession")


# ---------------------------------------------------------------- computer preview

## No ARCore: a fixed camera over a grey floor, so the menus and touch controls can be tried.
func _start_desktop() -> void:
	Input.emulate_touch_from_mouse = true
	var env := WorldEnvironment.new()
	env.environment = _make_environment(true)
	main.add_child(env)
	main.add_child(_make_sun())

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8, 8)
	floor_mesh.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.53, 0.5)
	floor_mesh.material_override = mat
	main.add_child(floor_mesh)

	desktop_camera = Camera3D.new()
	desktop_camera.fov = 65.0
	main.add_child(desktop_camera)
	desktop_camera.look_at_from_position(Vector3(0.5, 1.6, 1.6), Vector3(0, 0.3, -1.6))
	desktop_camera.make_current()
	main.camera = desktop_camera
	_room_placed = true
	_hint_until = Time.get_ticks_msec() / 1000.0 + HINT_SECONDS
	_update_status()


func _make_environment(with_background: bool) -> Environment:
	var env := Environment.new()
	if with_background:
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.32, 0.34, 0.38)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.85, 0.85, 0.9)
	env.ambient_light_energy = 0.6
	return env


## The same fixed light as the headset scene's Sun.
func _make_sun() -> DirectionalLight3D:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.transform = Transform3D(Basis(Vector3(0.866025, 0, -0.5), Vector3(-0.353553, 0.707107, -0.612372), Vector3(0.353553, 0.707107, 0.612372)), Vector3(0, 3, 0))
	return sun


# ---------------------------------------------------------------- HUD

func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.layer = 5
	add_child(_hud)

	var theme := Theme.new()
	theme.default_font_size = 26
	theme.set_stylebox("normal", "Button", _box(Color(0.08, 0.09, 0.12, 0.85)))
	theme.set_stylebox("hover", "Button", _box(Color(0.08, 0.09, 0.12, 0.85)))
	theme.set_stylebox("pressed", "Button", _box(Color(0.45, 0.65, 1.0, 0.6)))
	theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())

	_status_panel = PanelContainer.new()
	_status_panel.theme = theme
	_status_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_panel.add_theme_stylebox_override("panel", _box(Color(0.08, 0.09, 0.12, 0.8)))
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 10)
	_status_panel.add_child(col)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_status)
	_retry = Button.new()
	_retry.text = "Retry"
	_retry.custom_minimum_size = Vector2(0, 64)
	_retry.focus_mode = Control.FOCUS_NONE
	_retry.pressed.connect(_on_retry)
	_retry.visible = false
	col.add_child(_retry)
	_hud.add_child(_status_panel)

	_gear = Button.new()
	_gear.theme = theme
	_gear.icon = MenuPanel.GEAR_ICON
	_gear.expand_icon = true
	_gear.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gear.focus_mode = Control.FOCUS_NONE
	_gear.size = Vector2(84, 84)
	_gear.pressed.connect(func(): menu_button_pressed.emit(self))
	_hud.add_child(_gear)

	get_viewport().size_changed.connect(_layout_hud)
	_layout_hud()


func _layout_hud() -> void:
	var px := get_viewport().get_visible_rect().size
	var s := maxf(minf(px.x, px.y) / UI_WIDTH_PX, 0.5)
	_hud.scale = Vector2(s, s)
	var logical := px / s
	# Keep clear of the camera cut-out and status bar.
	var safe := DisplayServer.get_display_safe_area()
	var top := 12.0
	if safe.size.y > 0 and OS.get_name() == "Android":
		top += safe.position.y / s
	_gear.position = Vector2(logical.x - _gear.size.x - 12.0, top)
	_status_panel.position = Vector2(12.0, top)
	_status_panel.size = Vector2(logical.x - _gear.size.x - 36.0, 0)
	_status_panel.custom_minimum_size.x = _status_panel.size.x


func _over_ui(screen_pos: Vector2) -> bool:
	if menu.covers_screen_point(screen_pos):
		return true
	var local := _hud.transform.affine_inverse() * screen_pos
	if _gear.get_rect().has_point(local):
		return true
	return _retry.is_visible_in_tree() and _retry.get_global_rect().has_point(local)


# ---------------------------------------------------------------- touch input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var pt := _view_point(touch.position)
		if touch.pressed:
			if _over_ui(touch.position):
				return
			_touches[touch.index] = pt
			if _touches.size() == 1:
				_begin_press(touch.index, pt)
			elif _touches.size() == 2:
				_begin_twist()
		else:
			if not _touches.has(touch.index):
				return
			_touches.erase(touch.index)
			if touch.index == _press_index:
				_end_press(pt)
			if _touches.size() == 2:
				_begin_twist()  # Back to two fingers from three.
			elif _touches.size() < 2:
				_twist_target = null
				_room_twist = false
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if not _touches.has(drag.index):
			return
		var pt := _view_point(drag.position)
		_touches[drag.index] = pt
		if _touches.size() >= 2:
			_update_twist()
		elif drag.index == _press_index:
			_update_drag(pt)
		get_viewport().set_input_as_handled()


func _begin_press(index: int, pt: Vector2) -> void:
	_press_index = index
	_press_pos = pt
	_dragging = false
	_multi = false
	_press_target = null
	_room_drag = false
	_room_drag_last = null
	if _marking:
		return
	if adjust_room:
		_room_drag = true
		_room_drag_last = _floor_hit(pt)
		return
	if _room_placed:
		var hit := _pick(pt)
		_press_target = hit.get("piece")
		_press_hit = hit.get("point", Vector3.ZERO)
		if _press_target == null:
			_room_drag_last = _floor_hit(pt)


func _update_drag(pt: Vector2) -> void:
	if _multi:
		return
	if _marking:
		_dragging = _dragging or pt.distance_to(_press_pos) > DRAG_START * _short_side()
		return
	if not _dragging and pt.distance_to(_press_pos) > DRAG_START * _short_side():
		_dragging = true
		if is_instance_valid(_press_target):
			_grab(_press_target)
		elif _room_placed and not is_instance_valid(main.selected):
			_room_drag = true
	if _room_drag:
		_slide_room(pt)
	elif _held:
		_move_held(pt)


## Slides the whole room so the floor spot under the finger stays under it.
func _slide_room(pt: Vector2) -> void:
	var hit = _floor_hit(pt)
	if hit != null and _room_drag_last != null:
		var d: Vector3 = hit - _room_drag_last
		d.y = 0.0
		room.global_position += d
	_room_drag_last = hit


func _end_press(pt: Vector2) -> void:
	var was_tap := not _dragging and not _multi
	_press_index = -1
	_room_drag = false
	_drop()
	if adjust_room:
		return
	if not was_tap:
		return
	if _marking:
		_mark(pt)
		return
	if not _room_placed:
		if ar:
			_place_room(pt)
		return
	var target: Node3D = _press_target if is_instance_valid(_press_target) else null
	var point := room.to_global(_press_hit) if target else _floor_point(pt)
	tapped.emit(self, target, point)


func _grab(piece: Node3D) -> void:
	_held = piece
	_grab_height = _press_hit.y
	_grab_offset = piece.position - _press_hit
	if not piece.has_method("moves_freely"):
		_grab_offset.y = 0.0
	grab_started.emit(self, piece)


func _drop() -> void:
	_held = null


## Slides the held piece so the spot under the finger stays under the finger.
func _move_held(pt: Vector2) -> void:
	var ray := _room_ray(pt)
	if ray.is_empty():
		return
	var o: Vector3 = ray.origin
	var d: Vector3 = ray.direction
	if absf(d.y) < 0.001:
		return
	var t := (_grab_height - o.y) / d.y
	if t <= 0.0 or t > RAY_LENGTH:
		return  # The finger is above the horizon.
	var target := o + d * t + _grab_offset
	if not _held.has_method("moves_freely"):
		target.y = 0.0
	if _held is Furniture:
		var snap: Array = (_held as Furniture).snap_to_neighbours(target, _held.rotation.y)
		_held.position = snap[0]
		_held.rotation.y = snap[1]
	else:
		_held.position = target


func _begin_twist() -> void:
	_multi = true
	_room_drag = false
	_room_drag_last = null
	if _marking:
		_twist_target = null
		_room_twist = false
		return
	var target: Node3D = _held if is_instance_valid(_held) else main.selected
	if not is_instance_valid(target) and is_instance_valid(_press_target):
		target = _press_target
	_drop()
	_twist_target = target if is_instance_valid(target) and not adjust_room else null
	_room_twist = adjust_room != null or (_twist_target == null and _room_placed)
	_two_mode = ""
	_two_turn_px = 0.0
	_two_lift_px = 0.0
	var pair := _two_touches()
	_twist_angle = (pair[1] - pair[0]).angle()
	_twist_dist = pair[0].distance_to(pair[1])
	_two_mid = (pair[0] + pair[1]) * 0.5


## Turning follows the fingers: a clockwise twist on screen turns the piece clockwise
## seen from above. For lights, spreading the fingers raises them.
func _update_twist() -> void:
	if _room_twist:
		_update_room_twist()
		return
	if not is_instance_valid(_twist_target):
		return
	var pair := _two_touches()
	var angle := (pair[1] - pair[0]).angle()
	var dist := pair[0].distance_to(pair[1])
	_twist_target.rotation.y -= wrapf(angle - _twist_angle, -PI, PI)
	if _twist_target.has_method("moves_freely"):
		var dy := (dist - _twist_dist) / maxf(_view_size().y, 1.0) * PINCH_HEIGHT_GAIN
		_twist_target.position.y = clampf(_twist_target.position.y + dy, LIGHT_MIN_Y, LIGHT_MAX_Y)
	_twist_angle = angle
	_twist_dist = dist


## Two fingers with nothing selected (or while moving the room by hand): twist to turn
## the room, or slide both up or down to raise or lower it. Whichever the fingers do
## more of at the start is what the gesture does until they lift.
func _update_room_twist() -> void:
	var two := _two_touches()
	var a := (two[1] - two[0]).angle()
	var dist := two[0].distance_to(two[1])
	var mid := (two[0] + two[1]) * 0.5
	var turn := wrapf(a - _twist_angle, -PI, PI)
	var lift := mid.y - _two_mid.y
	_twist_angle = a
	_two_mid = mid
	if _two_mode.is_empty():
		_two_turn_px += absf(turn) * dist * 0.5
		_two_lift_px += absf(lift)
		if maxf(_two_turn_px, _two_lift_px) < DRAG_START * _short_side():
			return
		_two_mode = "turn" if _two_turn_px > _two_lift_px else "lift"
	if _two_mode == "turn":
		var pivot = _floor_hit(mid)
		if pivot == null:
			pivot = room.global_position
		HandPointer.turn_room_about(room, pivot, -turn)
	else:
		# Fingers moving up the screen raise the room.
		room.global_position.y -= lift / maxf(_view_size().y, 1.0) * ROOM_LIFT_GAIN


func _two_touches() -> Array[Vector2]:
	var keys := _touches.keys()
	keys.sort()
	return [_touches[keys[0]], _touches[keys[1]]]


## The piece or light under a point on the screen: {piece, point (room space)}, or {}.
func _pick(pt: Vector2) -> Dictionary:
	var ray := _world_ray(pt)
	if ray.is_empty():
		return {}
	var query := PhysicsRayQueryParameters3D.create(ray.origin, ray.origin + ray.direction * RAY_LENGTH)
	query.collision_mask = Furniture.LAYER
	var hit := _world().direct_space_state.intersect_ray(query)
	var collider: Object = hit.get("collider")
	if Furniture.locked:
		return {}
	if collider is Furniture or collider is RoomLight:
		return {"piece": collider, "point": room.to_local(hit.position)}
	return {}


## Where a point on the screen meets the room's floor, in world space, or null.
func _floor_hit(pt: Vector2):
	var ray := _world_ray(pt)
	if ray.is_empty():
		return null
	var o: Vector3 = ray.origin
	var d: Vector3 = ray.direction
	var floor_y := room.global_position.y
	if d.y > -0.001:
		return null
	var t := (floor_y - o.y) / d.y
	return o + d * t if t > 0.0 and t < RAY_LENGTH else null


## Where a point on the screen meets the floor, in world space (straight ahead if it doesn't).
func _floor_point(pt: Vector2) -> Vector3:
	var ray := _room_ray(pt)
	if ray.is_empty():
		return Vector3.ZERO
	var o: Vector3 = ray.origin
	var d: Vector3 = ray.direction
	var t := 2.0
	if d.y < -0.001:
		t = minf(-o.y / d.y, RAY_LENGTH)
	return room.to_global(o + d * t)


func _world_ray(pt: Vector2) -> Dictionary:
	if ar:
		var r: Dictionary = ar.call("screen_to_ray", pt)
		if r.is_empty():
			return {}
		return {"origin": r.origin, "direction": r.direction}
	if desktop_camera:
		return {"origin": desktop_camera.project_ray_origin(pt), "direction": desktop_camera.project_ray_normal(pt)}
	return {}


## A screen ray in the Room's space, where the floor is y = 0.
func _room_ray(pt: Vector2) -> Dictionary:
	var ray := _world_ray(pt)
	if ray.is_empty():
		return {}
	var inv := room.global_transform.affine_inverse()
	return {"origin": inv * (ray.origin as Vector3), "direction": (inv.basis * (ray.direction as Vector3)).normalized()}


func _world() -> World3D:
	return ar.get("world_3d") if ar else main.get_world_3d()


func _view_point(screen_pos: Vector2) -> Vector2:
	return ar.call("view_point", screen_pos) if ar else screen_pos


func _view_size() -> Vector2:
	return ar.size if ar else get_viewport().get_visible_rect().size


func _short_side() -> float:
	var s := _view_size()
	return minf(s.x, s.y)


# ---------------------------------------------------------------- helpers

static func _pa(constant: String) -> int:
	return ClassDB.class_get_integer_constant("PocketAR", constant)


## The name of a PocketAR enum value, such as "TRACKING" for SessionState.
static func _enum_name(enum_name: String, value: int) -> String:
	for n in ClassDB.class_get_enum_constants("PocketAR", enum_name):
		if ClassDB.class_get_integer_constant("PocketAR", n) == value:
			return n
	return ""


static func _box(color: Color, radius := 14, margin := 16) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb
