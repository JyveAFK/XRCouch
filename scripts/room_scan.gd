class_name RoomScan
extends Node
## The empty room view: a plain 3D copy of the real room without its furniture, built
## from the headset's own room scan (Space Setup). Shown, it covers the camera view;
## hidden, you see the real room again.
##
## The parts hang from anchors the headset keeps lined up with the real walls, so they
## don't depend on the Room node or on lining up with other people. The scan stays on
## the headset: it isn't saved with rooms or sent to the room server.
##
## Reaches the OpenXR Vendors classes by name, since phone builds don't have them.

## The empty room was shown or hidden.
signal shown_changed(on: bool)
## Something the person needs to know, such as a missing permission.
signal message(text: String)

const PERMISSION := "com.oculus.permission.USE_SCENE"
const MANAGER := &"OpenXRFbSceneManager"
const LOAD_TIMEOUT := 8.0  # Seconds to wait for the walls before giving up.

var shown := false

var _origin: Node3D
var _head: Node3D
var _hands: Array[Node] = []
var _manager: Node
var _surfaces: Array[RoomSurface] = []
var _wanted := false  # Show the room as soon as its parts arrive.
var _just_scanned := false
var _rescan := false  # Scan first, even if there's a scan already.
var _wait := 0.0


## origin is the XROrigin3D. Real furniture is outlined when head or a hand is near it.
func setup(origin: Node3D, head: Node3D, hands: Array[Node]) -> void:
	_origin = origin
	_head = head
	_hands = hands
	get_tree().on_request_permissions_result.connect(_on_permission_result)


func toggle() -> void:
	set_shown(not (shown or _wanted))


func set_shown(on: bool) -> void:
	if not on:
		_wanted = false
		_apply(false)
		return
	if _has_room():
		_apply(true)
		return
	_wanted = true
	_rescan = false
	_just_scanned = false
	if _ready_to_scan():
		_load_parts()


## Opens the headset's own room scan, to make a first scan or replace an old one.
func scan_again() -> void:
	_wanted = true
	_rescan = true
	if _ready_to_scan():
		_start_scan()


func _process(delta: float) -> void:
	if _wait > 0.0:
		_wait -= delta
		if _wait <= 0.0 and _wanted:
			_fail("The headset didn't send its room scan. Try Scan the room again.")
	if not shown:
		return
	var points: Array[Vector3] = []
	if _head:
		# From head height down to the floor, so a low table counts as near too.
		var p := _head.global_position
		for i in 5:
			points.append(Vector3(p.x, lerpf(p.y, _origin.global_position.y, i / 4.0), p.z))
	for hand in _hands:
		if hand is XRController3D and hand.get_has_tracking_data():
			points.append(hand.global_position)
	for s in _surfaces:
		if is_instance_valid(s) and s.is_obstacle():
			s.warn_near(points)


## True if the scan can be read now. Otherwise says why, or asks for permission first.
func _ready_to_scan() -> bool:
	if not _manager and not _make_manager():
		_fail("The empty room needs a headset that can scan rooms, like Quest 3.")
		return false
	if OS.get_name() == "Android" and not PERMISSION in OS.get_granted_permissions():
		OS.request_permission(PERMISSION)  # Carries on in _on_permission_result.
		return false
	return true


func _make_manager() -> bool:
	var xr := XRServer.find_interface("OpenXR")
	if not xr or not xr.is_initialized() or not ClassDB.can_instantiate(MANAGER):
		return false
	var surface := RoomSurface.new()
	surface.name = "RoomSurface"
	var scene := PackedScene.new()
	scene.pack(surface)
	surface.free()
	_manager = ClassDB.instantiate(MANAGER)
	_manager.name = "RoomScanAnchors"
	_manager.set("auto_create", false)
	_manager.set("default_scene", scene)
	_manager.set("scene_setup_method", &"setup_scene")
	_manager.connect("openxr_fb_scene_anchor_created", _on_part_created)
	_manager.connect("openxr_fb_scene_data_missing", _on_scan_missing)
	_manager.connect("openxr_fb_scene_capture_completed", _on_scan_completed)
	_origin.add_child(_manager)
	return true


func _load_parts() -> void:
	_wait = LOAD_TIMEOUT
	if _manager.call("are_scene_anchors_created"):
		return  # Asked for already; the parts are on their way.
	var err: Error = _manager.call("create_scene_anchors")
	if err != OK:
		_fail("Couldn't read the headset's room scan (%s)." % error_string(err))


func _start_scan() -> void:
	_wait = 0.0
	if not _manager.call("is_scene_capture_supported") or not _manager.call("request_scene_capture"):
		_fail("Couldn't start the room scan here. Set the room up in the headset's settings (Space Setup), then try again.")


func _on_permission_result(permission: String, granted: bool) -> void:
	if permission != PERMISSION or not _wanted:
		return
	if granted and _rescan:
		_start_scan()
	elif granted:
		_load_parts()
	else:
		_fail("The empty room needs the Spatial data permission. Allow it for XR Couch in the headset's app settings.")


## No room has been scanned on this headset yet, so scan it now.
func _on_scan_missing() -> void:
	if not _wanted:
		return
	if _just_scanned:
		_fail("The scan has no walls in it. Try Scan the room again.")
	else:
		_start_scan()


func _on_scan_completed(success: bool) -> void:
	if not success:
		_wanted = false
		shown_changed.emit(shown)
		message.emit("The room scan wasn't finished.")
		return
	_just_scanned = true
	_surfaces.clear()
	_manager.call("remove_scene_anchors")
	if _wanted or shown:
		_wanted = true
		_load_parts()


func _on_part_created(scene_node: Object, _entity: Object) -> void:
	var surface := scene_node as RoomSurface
	if not surface:
		return
	_surfaces.append(surface)
	surface.visible = shown
	if _wanted and _has_room():
		_apply(true)


## Whether there's enough of the room to show: a wall or floor.
func _has_room() -> bool:
	return _surfaces.any(func(s): return is_instance_valid(s) and s.is_floor_or_wall())


func _apply(on: bool) -> void:
	if on:
		_wanted = false
		_wait = 0.0
	shown = on
	for s in _surfaces:
		if is_instance_valid(s):
			s.visible = on
	shown_changed.emit(on)


func _fail(text: String) -> void:
	_wait = 0.0
	_apply(shown and _has_room())
	_wanted = false
	message.emit(text)
