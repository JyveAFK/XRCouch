class_name HandPointer
extends XRController3D
## A faint pointer ray from a controller or a tracked hand.
##
## - Point at a piece to select it (it glows).
## - Hold the trigger (or pinch) on a piece, or squeeze grip (or make a fist), to move it.
##   Point at the floor where you want it; twist your wrist or push the thumbstick
##   left/right to turn it.
## - Tap the trigger (or pinch) quickly to open the menu.
## - The A and X buttons do everything the trigger does, including pressing menu buttons.
## - While adjust_room is set (Move the room by hand), holding the trigger or grip
##   drags the whole room across the floor, and the thumbstick turns it around the
##   spot the ray points at (left/right) or raises and lowers it (up/down).
## - The B and Y buttons switch between the empty room and the real one.
## With hand tracking, Quest maps pinch to "trigger" and grasp to "grip" through the
## hand interaction profile in the action map.

signal tapped(pointer: HandPointer, target: Node3D, point: Vector3)
signal grab_started(pointer: HandPointer, target: Node3D)
signal menu_button_pressed(pointer: HandPointer)
signal view_button_pressed(pointer: HandPointer)

const RAY_LENGTH := 12.0
const IDLE_RAY_LENGTH := 2.5
const HOLD_TIME := 0.25
const PRESS_THRESHOLD := 0.6
const RELEASE_THRESHOLD := 0.35
const TWIST_GAIN := 1.5
const STICK_TURN_SPEED := 2.0
const ROOM_TURN_SPEED := 0.6  # Radians a second at full thumbstick, when turning the room.
const ROOM_LIFT_SPEED := 0.25  # Metres a second at full thumbstick, when raising the room.

## Name of the matching hand tracker, used to hide the controller hand when the
## headset draws a tracked hand instead.
@export var hand_tracker_name: StringName = &"/user/hand_tracker/left"
## The simple hand shown on a controller when no tracked hand is available.
@export var controller_hand: Node3D

var menu: MenuPanel
## Set while the whole room is being moved by hand; null otherwise.
var adjust_room: Node3D
var _room_drag_last = null  # Vector3 floor point under the ray, or null.

var _ray: MeshInstance3D
var _ray_mat: StandardMaterial3D
var _dot: MeshInstance3D

var _trigger_down := false
var _grip_down := false
var _menu_down := false
var _view_down := false
var _press_time := 0.0
var _press_target: Object  # A piece or light, the menu panel, or null
var _press_point := Vector3.ZERO

var _hover: Node3D  # Furniture or RoomLight
var _held: Node3D
var _held_by_grip := false
var _grab_height := 0.0
var _grab_distance := 1.0
var _grab_offset := Vector3.ZERO
var _grab_offset_3d := Vector3.ZERO
var _grab_yaw := 0.0
var _grab_roll := 0.0


func _ready() -> void:
	_ray_mat = StandardMaterial3D.new()
	_ray_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ray_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ray_mat.albedo_color = Color(1, 1, 1, 0.22)
	_ray_mat.no_depth_test = false

	var box := BoxMesh.new()
	box.size = Vector3(0.0025, 0.0025, 1.0)
	_ray = MeshInstance3D.new()
	_ray.mesh = box
	_ray.material_override = _ray_mat
	_ray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ray)

	var sphere := SphereMesh.new()
	sphere.radius = 0.007
	sphere.height = 0.014
	_dot = MeshInstance3D.new()
	_dot.mesh = sphere
	var dot_mat := _ray_mat.duplicate() as StandardMaterial3D
	dot_mat.albedo_color = Color(1, 1, 1, 0.7)
	_dot.material_override = dot_mat
	_dot.top_level = true
	add_child(_dot)


func _physics_process(delta: float) -> void:
	_update_controller_hand()

	if not get_has_tracking_data():
		_ray.visible = false
		_dot.visible = false
		if _held:
			_drop()
		_set_hover(null)
		return

	var origin := global_position
	var dir := -global_basis.z

	var click := maxf(get_float("trigger"), 1.0 if is_button_pressed("ax_button") else 0.0)
	var trigger_now := _edge(click, _trigger_down)
	var grip_now := _edge(get_float("grip"), _grip_down)
	var trigger_pressed := trigger_now and not _trigger_down
	var trigger_released := not trigger_now and _trigger_down
	var grip_pressed := grip_now and not _grip_down
	var grip_released := not grip_now and _grip_down
	_trigger_down = trigger_now
	_grip_down = grip_now

	var menu_now := is_button_pressed("menu_button")
	if menu_now and not _menu_down:
		menu_button_pressed.emit(self)
	_menu_down = menu_now

	var view_now := is_button_pressed("by_button")
	if view_now and not _view_down:
		view_button_pressed.emit(self)
	_view_down = view_now

	# Moving a piece.
	if _held:
		if (_held_by_grip and grip_released) or (not _held_by_grip and trigger_released):
			_drop()
		else:
			_update_move(origin, dir, delta)
			var grab_point := _held.global_position - _grab_offset_3d if _held.has_method("moves_freely") \
					else _held.global_position + Vector3(0, _grab_height, 0) - _grab_offset
			_draw_ray(origin, grab_point)
			return

	# What are we pointing at?
	var hit := _raycast(origin, dir)
	var collider: Object = hit.get("collider")
	var on_panel := menu != null and menu.is_panel_collider(collider)
	var piece := _selectable(collider)
	var hit_point: Vector3 = hit.get("position", origin + dir * IDLE_RAY_LENGTH)

	_set_hover(piece)
	_draw_ray(origin, hit_point, not hit.is_empty())

	if on_panel:
		menu.pointer_move(self, hit_point)
		var stick := get_vector2("primary")
		if absf(stick.y) > 0.2:
			menu.pointer_scroll(-stick.y, delta)
	elif _press_target == menu and _trigger_down and menu:
		# Keep a scroll drag going if the ray slips off the panel edge.
		var plane := Plane(menu.global_basis.z, menu.global_position)
		var p = plane.intersects_ray(origin, dir)
		if p != null:
			menu.pointer_move(self, p)

	if adjust_room and not on_panel and _press_target != menu:
		_update_room_adjust(origin, dir, delta)
		return

	# Grip (or a fist) grabs straight away.
	if grip_pressed and piece:
		_grab(piece, hit_point, true)
		return

	if trigger_pressed:
		_press_time = 0.0
		_press_point = hit_point
		if on_panel:
			_press_target = menu
			menu.pointer_press(self, hit_point)
		else:
			_press_target = piece

	if _trigger_down:
		_press_time += delta
		if _selectable(_press_target) and _press_time >= HOLD_TIME:
			_grab(_press_target as Node3D, _press_point, false)
			_press_target = null
			return

	if trigger_released:
		if _press_target == menu and menu:
			menu.pointer_release(self, hit_point)
		elif _press_time < HOLD_TIME:
			tapped.emit(self, _selectable(_press_target), hit_point)
		_press_target = null


## Moves the whole room: drag with the trigger or grip held, turn with the thumbstick.
func _update_room_adjust(origin: Vector3, dir: Vector3, delta: float) -> void:
	_set_hover(null)
	_press_target = null
	var floor_y := adjust_room.global_position.y
	var hit = null
	if dir.y < -0.02:
		var t := (floor_y - origin.y) / dir.y
		if t > 0.0 and t < RAY_LENGTH:
			hit = origin + dir * t
	_draw_ray(origin, hit if hit != null else origin + dir * IDLE_RAY_LENGTH, hit != null)

	# The thumbstick turns the room (left/right) or raises and lowers it (up/down),
	# whichever way it's pushed further.
	var stick := get_vector2("primary")
	if absf(stick.x) > 0.2 and absf(stick.x) >= absf(stick.y):
		var pivot: Vector3 = hit if hit != null else adjust_room.global_position
		turn_room_about(adjust_room, pivot, -stick.x * ROOM_TURN_SPEED * delta)
	elif absf(stick.y) > 0.2:
		adjust_room.global_position.y += stick.y * ROOM_LIFT_SPEED * delta
		_room_drag_last = null

	if (_trigger_down or _grip_down) and hit != null:
		if _room_drag_last != null:
			var d: Vector3 = hit - _room_drag_last
			d.y = 0.0
			adjust_room.global_position += d
		_room_drag_last = hit
	else:
		_room_drag_last = null


## Turns a node about a vertical axis through pivot (world space).
static func turn_room_about(node: Node3D, pivot: Vector3, angle: float) -> void:
	var t := node.global_transform
	t.origin -= pivot
	t = Transform3D(Basis(Vector3.UP, angle), Vector3.ZERO) * t
	t.origin += pivot
	node.global_transform = t


## Drops any reference to a piece that is about to be deleted.
func forget(piece: Node3D) -> void:
	if _hover == piece:
		_hover = null
	if _held == piece:
		_held = null
	if _press_target == piece:
		_press_target = null


## Furniture and room lights can be pointed at, selected and moved.
static func _selectable(obj: Object) -> Node3D:
	if Furniture.locked:
		return null
	if obj is Furniture or obj is RoomLight:
		return obj as Node3D
	return null


func _edge(value: float, was_down: bool) -> bool:
	return value > (RELEASE_THRESHOLD if was_down else PRESS_THRESHOLD)


func _raycast(origin: Vector3, dir: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * RAY_LENGTH)
	query.collision_mask = Furniture.LAYER | MenuPanel.LAYER
	return get_world_3d().direct_space_state.intersect_ray(query)


func _draw_ray(origin: Vector3, end: Vector3, show_dot := true) -> void:
	var length := maxf(origin.distance_to(end), 0.01)
	_ray.visible = true
	_ray.position = Vector3(0, 0, -length * 0.5)
	_ray.scale = Vector3(1, 1, length)
	_ray_mat.albedo_color.a = 0.4 if (_hover or _held) else 0.22
	_dot.visible = show_dot
	_dot.global_position = end


func _set_hover(piece: Node3D) -> void:
	if piece == _hover:
		return
	if is_instance_valid(_hover):
		_hover.set_hovered(false)
	_hover = piece
	if _hover:
		_hover.set_hovered(true)
		trigger_haptic_pulse("haptic", 0.0, 0.2, 0.03, 0.0)


func _grab(piece: Node3D, hit_point: Vector3, by_grip: bool) -> void:
	_held = piece
	_held_by_grip = by_grip
	_grab_height = hit_point.y - piece.global_position.y
	_grab_distance = global_position.distance_to(hit_point)
	_grab_offset_3d = piece.global_position - hit_point
	_grab_offset = _grab_offset_3d
	_grab_offset.y = 0.0
	_grab_yaw = piece.rotation.y
	_grab_roll = _roll()
	trigger_haptic_pulse("haptic", 0.0, 0.5, 0.06, 0.0)
	grab_started.emit(self, piece)


func _drop() -> void:
	_held = null
	_press_target = null
	trigger_haptic_pulse("haptic", 0.0, 0.3, 0.04, 0.0)


func _update_move(origin: Vector3, dir: Vector3, delta: float) -> void:
	if _held.has_method("moves_freely"):
		_update_free_move(origin, dir, delta)
		return
	# Where the ray meets a flat plane at the height we grabbed the piece. The floor is
	# the Room's, which can be raised or lowered by hand.
	var room := _held.get_parent() as Node3D
	var floor_y := room.global_position.y if room else 0.0
	var point := origin + dir * _grab_distance
	if dir.y < -0.05:
		var t := (floor_y + _grab_height - origin.y) / dir.y
		if t > 0.0 and t < RAY_LENGTH:
			point = origin + dir * t
	var target := point + _grab_offset
	target.y = floor_y

	# Turn with a wrist twist and/or the thumbstick.
	_grab_yaw -= get_vector2("primary").x * STICK_TURN_SPEED * delta
	var twist := wrapf(_roll() - _grab_roll, -PI, PI)
	var yaw := _grab_yaw - twist * TWIST_GAIN

	# Sectional sofa pieces snap against each other.
	if _held is Furniture and room:
		var snap: Array = (_held as Furniture).snap_to_neighbours(room.to_local(target), yaw)
		target = room.to_global(snap[0])
		yaw = snap[1]

	var w := minf(1.0, delta * 18.0)
	_held.global_position = _held.global_position.lerp(target, w)
	_held.rotation.y = lerp_angle(_held.rotation.y, yaw, w)


## Lights: held at the end of the ray. Thumbstick up/down pushes it away or pulls it in.
func _update_free_move(origin: Vector3, dir: Vector3, delta: float) -> void:
	var stick := get_vector2("primary")
	_grab_distance = clampf(_grab_distance + stick.y * 2.0 * delta, 0.3, RAY_LENGTH)
	var target := origin + dir * _grab_distance + _grab_offset_3d
	target.y = maxf(target.y, 0.1)
	_grab_yaw -= stick.x * STICK_TURN_SPEED * delta
	var twist := wrapf(_roll() - _grab_roll, -PI, PI)
	var w := minf(1.0, delta * 18.0)
	_held.global_position = _held.global_position.lerp(target, w)
	_held.rotation.y = lerp_angle(_held.rotation.y, _grab_yaw - twist * TWIST_GAIN, w)


func _roll() -> float:
	return atan2(global_basis.x.y, global_basis.y.y)


func _update_controller_hand() -> void:
	if not controller_hand:
		return
	var tracker := XRServer.get_tracker(hand_tracker_name) as XRHandTracker
	var tracked_hand_shown := tracker != null and tracker.has_tracking_data
	controller_hand.visible = get_has_tracking_data() and not tracked_hand_shown
