extends Node3D
## Starts OpenXR with passthrough and wires the pointers, furniture and menu together.
##
## The same script runs the Android phone version (scenes/phone_main.tscn). There a
## PhoneAR node (scripts/phone_ar.gd) supplies the camera and the touch controls, and
## the menu is drawn flat on the screen.
##
## Positions in saved rooms are relative to the Room node, with y = 0 on the floor.
## On the headset Room sits at the play area's origin, or where you lined it up; on a
## phone it sits where you tapped the floor.
##
## Online rooms and live sync go through the room server (scripts/room_server.gd and
## server/). While sharing live, the room is uploaded whenever it changes. While
## watching someone, their room is downloaded about once a second, pieces glide to
## where they are now, and nothing here can be changed.

const ROOMS_DIR := "user://rooms"
const OLD_SAVE_PATH := "user://xrcouch_selections.json"  # Single save from before named rooms.
const PACKAGE := "com.jyveafk.xrcouch"  # Must match the export preset.
const SETTINGS_PATH := "user://xrcouch_settings.json"
const DEFAULT_SERVER_SETTING := "xrcouch/materials_server_url"
const DEFAULT_ROOM_SERVER_SETTING := "xrcouch/room_server_url"
const PUSH_INTERVAL := 0.5  # Seconds between uploads while sharing live, at most.
const POLL_INTERVAL := 0.75  # Seconds between checks while watching.
const GLIDE_RATE := 8.0  # How quickly watched pieces catch up; higher is snappier.
const ALIGN_MIN_GAP := 0.5  # Metres between the two line-up marks, at least.
const ALIGN_MARKER_SECONDS := 6.0  # How long the line-up marks stay shown afterwards.
const ALIGN_HINT := "Everyone picks the same two marks on the floor, at least a metre apart, like two corners of a rug, and taps mark 1 first, then mark 2."

@onready var camera: Camera3D = get_node_or_null("XROrigin3D/XRCamera3D")
@onready var room: Node3D = $Room
@onready var menu: MenuPanel = $MenuPanel
@onready var phone: Node = get_node_or_null("PhoneAR")

## Whatever drives selection: the two hand pointers, or the phone's touch controls.
## Each has the signals tapped, grab_started and menu_button_pressed, and forget().
var pointers: Array[Node] = []

var xr_interface: XRInterface
var selected: Node3D  # Furniture or RoomLight
var web: WebMaterials
var rooms_server: RoomServer
var scan: RoomScan  # Headset only.
var _uploading := false
var _settings := {}

var _sharing := false
var _push_busy := false
var _push_wait := 0.0
var _last_pushed := ""
var _watch_code := ""
var _watch_version := 0
var _watch_started := false  # The first live room has arrived and replaced ours.
var _poll_busy := false
var _poll_wait := 0.0
var _aligning := false  # Waiting for the floor marks that line the room up.
var _align_points: Array[Vector3] = []  # Marks tapped so far, in world space.
var _align_markers: Array[Node3D] = []
var _last_room_json := ""  # The room part of the last upload, without the viewer's pose.
var _last_push_ms := 0
var _adjusting := false
var _adjust_start := Transform3D()
var _host_view := {}  # While watching: where the other person's device is, in room space.


func _ready() -> void:
	if phone:
		phone.setup(self)  # Sets camera and moves Room into the AR world.
		pointers.append(phone)
		phone.floor_marked.connect(_on_floor_marked)
	else:
		for path in ["XROrigin3D/LeftController", "XROrigin3D/RightController"]:
			pointers.append(get_node(path))
		_start_xr()
		_style_tracked_hands()

	for p in pointers:
		p.menu = menu
		p.tapped.connect(_on_tapped)
		p.grab_started.connect(_on_grab_started)
		p.menu_button_pressed.connect(_on_menu_button)

	menu.save_room_requested.connect(_on_save_room)
	menu.room_list_requested.connect(_on_room_list_requested)
	menu.room_chosen.connect(_on_room_chosen)
	menu.add_furniture_requested.connect(_on_add_furniture)
	menu.fabric_chosen.connect(_on_fabric_chosen)
	menu.color_chosen.connect(_on_color_chosen)
	menu.web_list_requested.connect(_on_web_list_requested)
	menu.web_material_chosen.connect(_on_web_material_chosen)
	menu.server_url_changed.connect(_on_server_url_changed)
	menu.delete_requested.connect(_on_delete_requested)
	menu.add_light_requested.connect(_on_add_light)
	menu.light_shadows_changed.connect(_on_light_shadows_changed)
	menu.light_brightness_chosen.connect(_on_light_brightness_chosen)
	menu.light_color_chosen.connect(_on_light_color_chosen)
	menu.light_gizmos_toggled.connect(_on_light_gizmos_toggled)
	menu.room_server_url_changed.connect(_on_room_server_url_changed)
	menu.server_rooms_requested.connect(_on_server_rooms_requested)
	menu.server_room_chosen.connect(_on_server_room_chosen)
	menu.upload_room_requested.connect(_on_upload_room)
	menu.live_share_toggled.connect(_on_live_share_toggled)
	menu.watch_requested.connect(_on_watch_requested)
	menu.stop_watching_requested.connect(_stop_watching)
	menu.align_requested.connect(_on_align_requested)
	menu.align_reset_requested.connect(_on_align_reset)
	menu.match_requested.connect(_on_match_requested)
	menu.adjust_room_requested.connect(_start_adjusting_room)
	menu.adjust_room_finished.connect(_finish_adjusting_room)
	menu.closed.connect(func():
		if _adjusting:
			_finish_adjusting_room(true))

	web = WebMaterials.new()
	web.name = "WebMaterials"
	add_child(web)
	_load_settings()
	_apply_server_url()
	rooms_server = RoomServer.new()
	rooms_server.name = "RoomServer"
	add_child(rooms_server)
	_setup_device_identity()
	_apply_room_server_url()
	menu.set_sync_state(false, "")
	menu.set_align_reset_visible(phone == null)
	if not phone:
		_apply_saved_room_origin()
		_setup_room_scan()
	RoomLight.gizmos_visible = bool(_settings.get("show_light_gizmos", true))
	menu.set_light_gizmos(RoomLight.gizmos_visible)

	_migrate_old_save()
	var last_room: String = _settings.get("last_room", "")
	if last_room.is_empty() or not _load_room(last_room):
		_spawn("sofa", Vector3(0, 0, -2.2), 0.0)
		_spawn("armchair", Vector3(1.6, 0, -1.4), deg_to_rad(-60))
		_spawn("coffee_table", Vector3(0, 0, -1.2), 0.0)


# ---------------------------------------------------------------- XR

func _start_xr() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	if not xr_interface or not xr_interface.is_initialized():
		push_warning("OpenXR is not running. Run this on a headset or with an OpenXR runtime.")
		return

	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	get_viewport().use_xr = true

	if XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in xr_interface.get_supported_environment_blend_modes():
		get_viewport().transparent_bg = true
		xr_interface.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
	else:
		push_warning("Passthrough (alpha blend) is not supported on this device.")

	if xr_interface is OpenXRInterface:
		(xr_interface as OpenXRInterface).session_begun.connect(_on_session_begun)


func _on_session_begun() -> void:
	var openxr := xr_interface as OpenXRInterface
	if 90.0 in openxr.get_available_display_refresh_rates():
		openxr.display_refresh_rate = 90.0


## Plain, light-grey hands so they read clearly against the room.
func _style_tracked_hands() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.88, 0.87, 0.86)
	mat.roughness = 0.8
	for path in ["XROrigin3D/LeftHandTracker/HandMesh", "XROrigin3D/RightHandTracker/HandMesh"]:
		var mesh := get_node_or_null(path)
		if mesh and "material" in mesh:
			mesh.set("material", mat)


# ---------------------------------------------------------------- selection and menu

func _select(piece: Node3D) -> void:
	if is_instance_valid(selected):
		selected.set_selected(false)
	selected = piece
	if selected:
		selected.set_selected(true)
	if menu.visible:
		menu.set_selection(selected)


func _on_tapped(pointer: Node, target: Node3D, point: Vector3) -> void:
	if _aligning and not phone:
		_finish_align(pointer)
		return
	if is_watching():
		# Read-only: tapping anywhere brings up the live sync page.
		if menu.visible:
			menu.close()
		else:
			menu.open_at(camera.global_transform, point, null, "system")
			menu.show_page("share")
		return
	if target:
		_select(target)
		menu.open_at(camera.global_transform, target.global_position, target, "object")
		return
	if phone:
		# Nothing stays selected, so two fingers on empty floor move the room.
		_select(null)
	if menu.visible:
		menu.close()
	else:
		menu.open_at(camera.global_transform, point, selected, "room")


func _on_grab_started(_pointer: Node, target: Node3D) -> void:
	_select(target)


func _on_menu_button(_pointer: Node) -> void:
	if menu.visible:
		menu.close()
	else:
		menu.open_at(camera.global_transform, camera.global_position - camera.global_basis.z, selected, "system")


func _on_delete_requested(piece: Node3D) -> void:
	if not is_instance_valid(piece):
		return
	if piece == selected:
		_select(null)
	for p in pointers:
		p.forget(piece)
	piece.queue_free()


func _on_fabric_chosen(fabric: String) -> void:
	if selected is Furniture:
		selected.set_fabric(fabric)
		menu.set_selection(selected)


func _on_color_chosen(color_name: String) -> void:
	if selected is Furniture:
		selected.set_color(color_name)
		menu.set_selection(selected)


func _on_add_furniture(type: String) -> void:
	if is_watching():
		return
	# Put it on the floor about 1.3 m in front of the viewer, facing them.
	var view := _view_in_room()
	var forward := -view.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var pos := view.origin + forward * (1.3 if not phone else 1.6)
	pos.y = 0.0
	var piece := _spawn(type, pos, 0.0)
	piece.face_towards(view.origin)
	_select(piece)
	menu.show_page("object")
	if phone:
		menu.show_status("Added a %s. Drag it to move it; twist two fingers to turn it." % Furniture.type_label(type).to_lower())
	else:
		menu.show_status("Added a %s. Hold the trigger on it to move it." % Furniture.type_label(type).to_lower())


## The camera's pose in the Room's space (on a phone the room can be anywhere).
func _view_in_room() -> Transform3D:
	if not camera:
		return Transform3D(Basis(), Vector3(0, 1.6, 0))
	return room.global_transform.affine_inverse() * camera.global_transform


# ---------------------------------------------------------------- lights

func _on_add_light(kind: String) -> void:
	if is_watching():
		return
	# In front of the viewer and up high: about 1.5 m ahead, above head height.
	var view := _view_in_room()
	var forward := -view.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var pos := view.origin + forward * 1.5
	pos.y = 2.4 if kind == "sun" else 2.0
	var light := _spawn_light(kind, pos, atan2(-forward.x, -forward.z))
	_select(light)
	menu.show_page("object")
	if RoomLight.gizmos_visible and phone:
		menu.show_status("Added a %s. Drag its ball to move it; pinch or spread two fingers to lower or raise it." % RoomLight.kind_label(kind).to_lower())
	elif RoomLight.gizmos_visible:
		menu.show_status("Added a %s. Hold the trigger on its ball to move it." % RoomLight.kind_label(kind).to_lower())
	else:
		menu.show_status("Added a %s. Light balls are hidden; turn them on in the gear menu to move it." % RoomLight.kind_label(kind).to_lower())


func _spawn_light(kind: String, pos: Vector3, yaw: float, color_name := "", brightness := "", shadows := false) -> RoomLight:
	var light := RoomLight.create(kind)
	if not color_name.is_empty():
		light.color_name = color_name
	if not brightness.is_empty():
		light.brightness = brightness
	light.shadows = shadows
	room.add_child(light, true)
	light.position = pos
	light.rotation.y = yaw
	return light


func _on_light_shadows_changed(on: bool) -> void:
	if selected is RoomLight:
		selected.set_shadows(on)


func _on_light_brightness_chosen(level: String) -> void:
	if selected is RoomLight:
		selected.set_brightness(level)
		menu.set_selection(selected)


func _on_light_color_chosen(color_name: String) -> void:
	if selected is RoomLight:
		selected.set_color(color_name)
		menu.set_selection(selected)


func _on_light_gizmos_toggled(on: bool) -> void:
	RoomLight.gizmos_visible = on
	for light in get_tree().get_nodes_in_group(&"room_lights"):
		(light as RoomLight).apply_gizmo_visibility()
	if not on and selected is RoomLight:
		_select(null)
	_settings["show_light_gizmos"] = on
	_write(SETTINGS_PATH, JSON.stringify(_settings, "  "))


# ---------------------------------------------------------------- empty room

func _setup_room_scan() -> void:
	scan = RoomScan.new()
	scan.name = "RoomScan"
	add_child(scan)
	scan.setup($XROrigin3D, camera, pointers)
	scan.shown_changed.connect(menu.set_empty_room)
	scan.message.connect(_on_scan_message)
	menu.set_empty_room_available(true)
	menu.empty_room_toggled.connect(scan.set_shown)
	menu.room_scan_requested.connect(scan.scan_again)
	for p in pointers:
		p.view_button_pressed.connect(func(_pointer): scan.toggle())


## The B/Y button works with the menu closed, so open it to show what went wrong.
func _on_scan_message(text: String) -> void:
	if not menu.visible:
		_on_menu_button(null)
	menu.show_status(text)


# ---------------------------------------------------------------- web materials

func _on_web_list_requested() -> void:
	menu.set_web_entries([])
	menu.set_web_status("Loading the list from %s ..." % web.base_url)
	var res := await web.fetch_list()
	if not res.ok:
		menu.set_web_status("Couldn't load the list. %s" % res.error)
		return
	menu.set_web_entries(res.entries)
	menu.set_web_status("%d materials. Pick one to download it and apply it." % res.entries.size())


func _on_web_material_chosen(entry: Dictionary) -> void:
	var piece := selected as Furniture
	if not is_instance_valid(piece):
		return
	menu.set_web_status("Downloading %s ..." % entry.name)
	var server := web.base_url  # It can be changed in the menu while this downloads.
	var res := await web.fetch_material(entry.path, false, server)
	if not res.ok:
		menu.set_web_status("Couldn't load %s. %s" % [entry.name, res.error])
		return
	if not is_instance_valid(piece):
		return
	piece.set_web_material(res.material, {"name": entry.name, "path": entry.path, "server": server})
	menu.set_selection(selected)
	menu.set_web_status("Applied %s." % entry.name)


## Re-applies a saved web material, using the downloaded copy when there is one.
func _restore_web_material(piece: Furniture, info: Dictionary) -> void:
	var res := await web.fetch_material(str(info.get("path", "")), true, str(info.get("server", "")))
	if res.ok and is_instance_valid(piece):
		var color_name := piece.color_name
		piece.set_web_material(res.material, info)
		piece.set_color(color_name)
	elif not res.ok:
		push_warning("Couldn't restore web material %s: %s" % [info.get("name", "?"), res.error])


func _on_server_url_changed(url: String) -> void:
	if url.is_empty():
		_settings.erase("materials_server_url")
	else:
		if not url.contains("://"):
			url = "https://" + url
		_settings["materials_server_url"] = url
	_write(SETTINGS_PATH, JSON.stringify(_settings, "  "))
	_apply_server_url()
	menu.show_status("Material server set to %s" % web.base_url)


func _apply_server_url() -> void:
	var url: String = _settings.get("materials_server_url", "")
	if url.is_empty():
		url = str(ProjectSettings.get_setting(DEFAULT_SERVER_SETTING, ""))
	web.base_url = url
	menu.set_server_url(url)


func _load_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		var data = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
		if typeof(data) == TYPE_DICTIONARY:
			_settings = data


func _spawn(type: String, pos: Vector3, yaw: float, fabric := "", color_name := "") -> Furniture:
	var piece := Furniture.create(type, fabric, color_name)
	room.add_child(piece, true)
	piece.position = pos
	piece.rotation.y = yaw
	return piece


# ---------------------------------------------------------------- save / load

## Rooms are saved one per file in user://rooms/<id>.json, where the id comes from
## the name. A copy also goes to the app's shared-storage folder on Android, which
## you can reach over USB.
## Returns the saved JSON, or "" if it couldn't be saved.
func _on_save_room(room_name: String) -> String:
	var data := _room_dict(room_name)
	data["saved_at"] = Time.get_datetime_string_from_system(false, true)
	var pieces: Array = data.pieces
	var lights: Array = data.lights
	var id := _room_id(room_name)
	var replaced := FileAccess.file_exists(_room_path(id))
	var json := JSON.stringify(data, "  ")

	DirAccess.make_dir_recursive_absolute(ROOMS_DIR)
	if not _write(_room_path(id), json):
		menu.show_status("Couldn't save. Check the log for details.")
		return ""
	if OS.get_name() == "Android":
		var ext_dir := "/storage/emulated/0/Android/data/%s/files/rooms" % PACKAGE
		DirAccess.make_dir_recursive_absolute(ext_dir)
		_write(ext_dir.path_join(id + ".json"), json)

	_set_current_room(id, room_name)
	var what := _pieces_text(pieces.size())
	if not lights.is_empty():
		what += " and %s" % ("1 light" if lights.size() == 1 else "%d lights" % lights.size())
	menu.show_status("%s \"%s\" with %s." % ["Updated" if replaced else "Saved", room_name, what])
	return json


## Everything in the room: {app, version, name, pieces, lights}.
func _room_dict(room_name: String) -> Dictionary:
	var pieces := []
	var lights := []
	for node in room.get_children():
		if node.is_queued_for_deletion():
			continue
		if node is Furniture:
			pieces.append(node.to_dict())
		elif node is RoomLight:
			lights.append(node.to_dict())
	return {"app": "XR Couch", "version": 2, "name": room_name, "pieces": pieces, "lights": lights}


func _on_room_list_requested() -> void:
	var entries := []
	for room_info in _list_rooms():
		entries.append({
			"id": room_info.id,
			"name": room_info.name,
			"detail": "%s · %s" % [_pieces_text(room_info.pieces), room_info.saved_at.replace("T", " ").left(16)] if room_info.saved_at else _pieces_text(room_info.pieces),
		})
	menu.set_room_list(entries)


func _on_room_chosen(id: String) -> void:
	if _load_room(id):
		menu.show_page("system")
		menu.show_status("Loaded \"%s\"." % _settings.get("last_room_name", id))
	else:
		menu.set_rooms_status("Couldn't load that room.")


## Saved rooms, newest first: [{id, name, pieces, saved_at}]
func _list_rooms() -> Array:
	var rooms := []
	var dir := DirAccess.open(ROOMS_DIR)
	if dir == null:
		return rooms
	for file in dir.get_files():
		if file.get_extension() != "json":
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(ROOMS_DIR.path_join(file)))
		if typeof(data) != TYPE_DICTIONARY:
			continue
		rooms.append({
			"id": file.get_basename(),
			"name": str(data.get("name", file.get_basename())),
			"pieces": (data.get("pieces", []) as Array).size(),
			"saved_at": str(data.get("saved_at", "")),
		})
	rooms.sort_custom(func(a, b): return a.saved_at > b.saved_at)
	return rooms


## Clears the room and fills it from a saved room. Returns false if it can't be read.
func _load_room(id: String) -> bool:
	var path := _room_path(id)
	if not FileAccess.file_exists(path):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("pieces")) != TYPE_ARRAY:
		return false
	if is_watching():
		_stop_watching()
	_fill_room(data)
	_set_current_room(id, str(data.get("name", id)))
	return true


func _clear_room() -> void:
	_select(null)
	for node in room.get_children():
		for p in pointers:
			p.forget(node)
		room.remove_child(node)
		node.queue_free()


## Clears the room and builds everything in a room dictionary.
func _fill_room(data: Dictionary) -> void:
	_clear_room()

	for item in data["pieces"]:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var p: Array = item.get("position", [0, 0, -1.5])
		var piece := _spawn(
			str(item.get("type", "sofa")),
			Vector3(float(p[0]), float(p[1]), float(p[2])) if p.size() == 3 else Vector3(0, 0, -1.5),
			deg_to_rad(float(item.get("rotation_y_degrees", 0.0))),
			str(item.get("fabric", "")),
			str(item.get("color", "")),
		)
		piece.uid = str(item.get("uid", piece.uid))
		var web_info = item.get("web_material", {})
		if typeof(web_info) == TYPE_DICTIONARY and not web_info.is_empty():
			_restore_web_material(piece, web_info)

	var lights = data.get("lights", [])
	if typeof(lights) == TYPE_ARRAY:
		for item in lights:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var p: Array = item.get("position", [0, 2, -1.5])
			var light := _spawn_light(
				str(item.get("kind", "light")),
				Vector3(float(p[0]), float(p[1]), float(p[2])) if p.size() == 3 else Vector3(0, 2, -1.5),
				deg_to_rad(float(item.get("rotation_y_degrees", 0.0))),
				str(item.get("color", "")),
				str(item.get("brightness", "")),
				bool(item.get("shadows", false)),
			)
			light.uid = str(item.get("uid", light.uid))


func _set_current_room(id: String, room_name: String) -> void:
	_settings["last_room"] = id
	_settings["last_room_name"] = room_name
	_write(SETTINGS_PATH, JSON.stringify(_settings, "  "))
	menu.set_current_room_name(room_name)


## Turns the single save from older versions into a room called "My room".
func _migrate_old_save() -> void:
	if not FileAccess.file_exists(OLD_SAVE_PATH):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(OLD_SAVE_PATH))
	if typeof(data) == TYPE_DICTIONARY:
		data["name"] = "My room"
		DirAccess.make_dir_recursive_absolute(ROOMS_DIR)
		if _write(_room_path("my_room"), JSON.stringify(data, "  ")):
			if not _settings.has("last_room"):
				_settings["last_room"] = "my_room"
				_settings["last_room_name"] = "My room"
				_write(SETTINGS_PATH, JSON.stringify(_settings, "  "))
	DirAccess.rename_absolute(OLD_SAVE_PATH, OLD_SAVE_PATH + ".migrated")


static func _pieces_text(n: int) -> String:
	return "1 piece" if n == 1 else "%d pieces" % n


func _room_id(room_name: String) -> String:
	var id := ""
	for c in room_name.strip_edges().to_lower():
		id += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "_"
	while id.contains("__"):
		id = id.replace("__", "_")
	id = id.trim_prefix("_").trim_suffix("_")
	return id if not id.is_empty() else "room"


func _room_path(id: String) -> String:
	return ROOMS_DIR.path_join(id + ".json")


func _write(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("Couldn't write %s: %s" % [path, error_string(FileAccess.get_open_error())])
		return false
	f.store_string(text)
	f.close()
	return true


# ---------------------------------------------------------------- room server

## Makes this device's secret key and share code the first time the app runs.
func _setup_device_identity() -> void:
	var changed := false
	if str(_settings.get("device_key", "")).length() < 32:
		_settings["device_key"] = RoomServer.new_key()
		changed = true
	if RoomServer.clean_code(str(_settings.get("share_code", ""))).is_empty():
		_settings["share_code"] = RoomServer.new_share_code()
		changed = true
	if changed:
		_save_settings()
	rooms_server.device_key = _settings.device_key
	rooms_server.share_code = _settings.share_code
	rooms_server.share_code_changed.connect(func(code: String):
		_settings["share_code"] = code
		_save_settings()
		menu.set_share_code(code))
	menu.set_share_code(_settings.share_code)
	menu.set_last_code(RoomServer.clean_code(str(_settings.get("last_code", ""))))
	menu.set_match_height(bool(_settings.get("match_height", true)))
	menu.match_height_toggled.connect(func(on: bool):
		_settings["match_height"] = on
		_save_settings())


func _on_room_server_url_changed(url: String) -> void:
	if url.is_empty():
		_settings.erase("room_server_url")
	else:
		if not url.contains("://"):
			url = "http://" + url
		_settings["room_server_url"] = url
	_save_settings()
	_apply_room_server_url()
	menu.show_status("Room server set to %s" % (rooms_server.base_url if rooms_server.is_configured() else "nothing"))


func _apply_room_server_url() -> void:
	var url: String = _settings.get("room_server_url", "")
	if url.is_empty():
		url = str(ProjectSettings.get_setting(DEFAULT_ROOM_SERVER_SETTING, ""))
	if url != rooms_server.base_url:
		rooms_server.registered = false
	rooms_server.base_url = url
	menu.set_room_server_url(url)


func _on_server_rooms_requested(code: String) -> void:
	if not rooms_server.is_configured():
		menu.set_server_rooms_status("Set the room server in the gear menu first.")
		return
	var res: Dictionary
	if code.is_empty():
		res = await rooms_server.list_rooms()
	else:
		_remember_code(code)
		res = await rooms_server.list_shared_rooms(code)
	if not res.ok:
		menu.set_server_rooms_status("Couldn't get the list. %s" % res.error)
		return
	var entries := []
	for r in res.rooms:
		if typeof(r) != TYPE_DICTIONARY:
			continue
		var when := str(r.get("updatedAt", "")).replace("T", " ").left(16)
		entries.append({
			"id": str(r.get("id", "")),
			"name": str(r.get("name", r.get("id", "?"))),
			"detail": "%s · %s UTC" % [_pieces_text(int(r.get("pieces", 0))), when],
		})
	menu.set_server_rooms(code, entries)


## Your own rooms are kept on the device too, so they show in Load room and open next
## time. Someone else's room is only shown; save it under a name to keep it.
func _on_server_room_chosen(code: String, id: String) -> void:
	menu.set_server_rooms_status("Downloading...")
	var res: Dictionary
	if code.is_empty():
		res = await rooms_server.download_room(id)
	else:
		res = await rooms_server.download_shared_room(code, id)
	if not res.ok:
		menu.set_server_rooms_status("Couldn't download it. %s" % res.error)
		return
	var data: Dictionary = res.room
	data.erase("scan")  # Only for the web page, so it isn't kept on the device.
	var room_name := str(data.get("name", id))
	if is_watching():
		_stop_watching()
	if code.is_empty():
		DirAccess.make_dir_recursive_absolute(ROOMS_DIR)
		_write(_room_path(_room_id(room_name)), JSON.stringify(data, "  "))
		_fill_room(data)
		_set_current_room(_room_id(room_name), room_name)
		menu.show_page("system")
		menu.show_status("Downloaded and loaded \"%s\"." % room_name)
	else:
		_fill_room(data)
		menu.set_current_room_name(room_name)
		menu.show_page("system")
		menu.show_status("Loaded \"%s\" from %s. Save it to keep a copy." % [room_name, code])


## with_scan adds the headset's scan of this room to the uploaded copy only. The copy saved
## on the device never has it.
func _on_upload_room(with_scan := false) -> void:
	if _uploading:
		return
	_uploading = true
	await _upload_room(with_scan)
	_uploading = false


func _upload_room(with_scan: bool) -> void:
	if not rooms_server.is_configured():
		menu.set_server_rooms_status("Set the room server in the gear menu first.")
		return
	var room_name: String = _settings.get("last_room_name", "")
	if is_watching() or room_name.is_empty():
		menu.set_server_rooms_status("Save the room with a name first (Save room in the gear menu), then upload it.")
		return
	var room_scan := {}
	if with_scan and scan:
		menu.set_server_rooms_status("Reading the room scan...")
		var got := await scan.capture(room)
		if not got.ok:
			menu.set_server_rooms_status("Not uploaded. %s Or turn off Include room scan." % got.error)
			return
		if is_watching() or _settings.get("last_room_name", "") != room_name:
			menu.set_server_rooms_status("Not uploaded, because the room changed. Try again.")
			return
		room_scan = got.scan
	var json := _on_save_room(room_name)
	if json.is_empty():
		menu.set_server_rooms_status("Couldn't save the room on this device.")
		return
	if not room_scan.is_empty():
		var data: Dictionary = JSON.parse_string(json)
		data["scan"] = room_scan
		json = JSON.stringify(data)
	menu.set_server_rooms_status("Uploading \"%s\"..." % room_name)
	var res := await rooms_server.upload_room(_room_id(room_name), json)
	if not res.ok:
		menu.set_server_rooms_status("Couldn't upload it. %s" % res.error)
		return
	menu.clear_upload_scan()
	menu.open_server_rooms("")
	menu.show_status("Uploaded \"%s\"%s." % [room_name, " with its room scan" if not room_scan.is_empty() else ""])


# ---------------------------------------------------------------- live sync

func is_watching() -> bool:
	return not _watch_code.is_empty()


func _on_live_share_toggled(on: bool) -> void:
	if on:
		if not rooms_server.is_configured():
			menu.set_sync_state(false, _watch_code)
			menu.set_sync_status("Set the room server in the gear menu first.")
			return
		_sharing = true
		_last_pushed = ""
		_last_room_json = ""
		_push_wait = 0.0
		menu.set_sync_status("Starting...")
	else:
		_sharing = false
		menu.set_sync_status("Stopped sharing live.")
		await rooms_server.sync_stop()
	menu.set_sync_state(_sharing, _watch_code)


func _on_watch_requested(code: String) -> void:
	if not rooms_server.is_configured():
		menu.set_sync_status("Set the room server in the gear menu first.")
		return
	if code == rooms_server.share_code:
		menu.set_sync_status("That's this device's own code. Type the other person's code.")
		return
	if _sharing:
		_sharing = false
		rooms_server.sync_stop()
	_remember_code(code)
	_watch_code = code
	_watch_version = 0
	_watch_started = false
	_poll_wait = 0.0
	Furniture.locked = true
	_select(null)
	menu.set_sync_state(false, code)
	menu.set_sync_status("Connecting to %s..." % code)


## The last code typed in is offered first next time, so reconnecting is one tap.
func _remember_code(code: String) -> void:
	if str(_settings.get("last_code", "")) == code:
		return
	_settings["last_code"] = code
	_save_settings()
	menu.set_last_code(code)


func _stop_watching() -> void:
	if not is_watching():
		return
	_watch_code = ""
	Furniture.locked = false
	for node in room.get_children():
		node.remove_meta(&"sync_target")
	menu.set_sync_state(_sharing, "")
	menu.set_sync_status("Stopped watching. Their room stays here until you load another; save it to keep it.")


func _process(delta: float) -> void:
	if _sharing and not _push_busy:
		_push_wait -= delta
		if _push_wait <= 0.0:
			_push_wait = PUSH_INTERVAL
			_push_live()
	if is_watching() and not _poll_busy:
		_poll_wait -= delta
		if _poll_wait <= 0.0:
			_poll_wait = POLL_INTERVAL
			_poll_live()
	_glide(delta)


## Uploads the room if anything changed since the last upload. Letting go of a piece
## is caught too, since its final spot differs from the last one sent. Where this
## device is ("viewer") goes along too, for Match, but on its own it's only sent
## once a second.
func _push_live() -> void:
	var data := _room_dict(str(_settings.get("last_room_name", "")))
	var room_json := JSON.stringify(data)
	data["viewer"] = _view_pose()
	var json := JSON.stringify(data)
	if json == _last_pushed:
		return
	if room_json == _last_room_json and Time.get_ticks_msec() - _last_push_ms < 1000:
		return
	_push_busy = true
	_last_push_ms = Time.get_ticks_msec()
	var res := await rooms_server.sync_push(json)
	_push_busy = false
	if not _sharing:
		return
	if res.ok:
		_last_pushed = json
		_last_room_json = room_json
		menu.set_sync_status("Sharing live as %s. Others can watch with this code." % rooms_server.share_code)
	else:
		_push_wait = 2.0  # Back off a little, then try again.
		menu.set_sync_status("Couldn't upload. %s Trying again..." % res.error)


func _poll_live() -> void:
	var code := _watch_code
	_poll_busy = true
	var res := await rooms_server.sync_poll(code, _watch_version)
	_poll_busy = false
	if code != _watch_code:
		return  # Stopped or switched while waiting.
	if not res.ok:
		menu.set_sync_status("%s. Still trying..." % res.error.trim_suffix("."))
		return
	if not res.changed:
		return
	_watch_version = res.version
	if not res.active:
		menu.set_sync_status("%s stopped sharing live. Waiting in case they start again." % code)
		return
	var data: Dictionary = res.room
	var viewer = data.get("viewer", {})
	_host_view = viewer if typeof(viewer) == TYPE_DICTIONARY else {}
	if not _watch_started:
		_watch_started = true
		_fill_room(data)
	else:
		_apply_live(data)
	menu.set_current_room_name(str(data.get("name", "")))
	menu.set_sync_status("Watching %s live. You can look but not change anything." % code)


## Matches the room to a newer copy: moves pieces that are already here, adds new
## ones, removes ones that are gone, and changes fabrics, colours and lights.
func _apply_live(data: Dictionary) -> void:
	var here := {}
	for node in room.get_children():
		if (node is Furniture or node is RoomLight) and not node.is_queued_for_deletion():
			here[node.uid] = node
	var seen := {}

	var pieces = data.get("pieces", [])
	for item in (pieces if typeof(pieces) == TYPE_ARRAY else []):
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var uid := str(item.get("uid", ""))
		var type := str(item.get("type", "sofa"))
		var pos := _vec(item.get("position"), Vector3.ZERO)
		var yaw := deg_to_rad(float(item.get("rotation_y_degrees", 0.0)))
		var piece := here.get(uid) as Furniture
		if piece == null or piece.type != type:
			if piece:
				piece.queue_free()
			piece = _spawn(type, pos, yaw, str(item.get("fabric", "")), str(item.get("color", "")))
			piece.uid = uid
		seen[uid] = true
		piece.set_meta(&"sync_target", [pos, yaw])
		_match_look(piece, item)

	var lights = data.get("lights", [])
	for item in (lights if typeof(lights) == TYPE_ARRAY else []):
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var uid := str(item.get("uid", ""))
		var kind := str(item.get("kind", "light"))
		var pos := _vec(item.get("position"), Vector3(0, 2, 0))
		var yaw := deg_to_rad(float(item.get("rotation_y_degrees", 0.0)))
		var light := here.get(uid) as RoomLight
		if light == null or light.kind != kind:
			if light:
				light.queue_free()
			light = _spawn_light(kind, pos, yaw)
			light.uid = uid
		seen[uid] = true
		light.set_meta(&"sync_target", [pos, yaw])
		if light.color_name != str(item.get("color", light.color_name)):
			light.set_color(str(item.get("color")))
		if light.brightness != str(item.get("brightness", light.brightness)):
			light.set_brightness(str(item.get("brightness")))
		if light.shadows != bool(item.get("shadows", light.shadows)):
			light.set_shadows(bool(item.get("shadows")))

	for uid in here:
		if not seen.has(uid):
			here[uid].queue_free()


func _match_look(piece: Furniture, item: Dictionary) -> void:
	var fabric := str(item.get("fabric", piece.fabric))
	var color_name := str(item.get("color", piece.color_name))
	var web_info = item.get("web_material", {})
	if typeof(web_info) != TYPE_DICTIONARY:
		web_info = {}
	var web_now := piece.web_material
	var same_web: bool = web_info.get("path", "") == web_now.get("path", "") and web_info.get("server", "") == web_now.get("server", "")
	if web_info.is_empty():
		if not web_now.is_empty() or piece.fabric != fabric:
			piece.color_name = color_name
			piece.set_fabric(fabric)
		elif piece.color_name != color_name:
			piece.set_color(color_name)
	elif not same_web:
		piece.color_name = color_name
		piece.web_material = web_info.duplicate()  # So the next update doesn't start another download.
		_restore_web_material(piece, web_info)
	elif piece.color_name != color_name:
		piece.set_color(color_name)


## Watched pieces glide towards where the other person put them.
func _glide(delta: float) -> void:
	var t := 1.0 - exp(-GLIDE_RATE * delta)
	for node in room.get_children():
		if not node.has_meta(&"sync_target"):
			continue
		var target: Array = node.get_meta(&"sync_target")
		var n := node as Node3D
		n.position = n.position.lerp(target[0], t)
		n.rotation.y = lerp_angle(n.rotation.y, target[1], t)


static func _vec(value, fallback: Vector3) -> Vector3:
	if typeof(value) == TYPE_ARRAY and value.size() == 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback


# ---------------------------------------------------------------- lining up

## Everyone picks the same two marks on the floor, such as two corners of a rug,
## and taps mark 1 and then mark 2. The room's origin goes on mark 1 and it faces
## from mark 1 towards mark 2, so every device that taps the same marks in the same
## order ends up with the room in the same place. Nobody has to stand anywhere or
## face any particular way.
func _on_align_requested() -> void:
	_aligning = true
	_align_points.clear()
	_clear_align_markers()
	if phone:
		phone.start_marking()
		return
	menu.show_status(ALIGN_HINT + " Point at mark 1 and tap.")


## A floor point for lining up, in world space, from the headset pointer or the phone.
func _on_floor_marked(world_point: Vector3) -> void:
	if not _aligning:
		return
	if _align_points.size() == 1 and _floor_dist(_align_points[0], world_point) < ALIGN_MIN_GAP:
		_align_message("Mark 2 needs to be at least %d cm from mark 1. Pick two marks further apart and tap mark 2." % int(ALIGN_MIN_GAP * 100))
		return
	_align_points.append(world_point)
	_add_align_marker(world_point, _align_points.size())
	if _align_points.size() < 2:
		_align_message("Mark 1 set. Now tap mark 2.")
		return
	_aligning = false
	var t := align_transform(_align_points[0], _align_points[1])
	if phone:
		phone.stop_marking()
		phone.place_room_at(t)
	else:
		room.global_transform = t
		_settings["room_origin"] = _origin_setting(t.origin, t.basis.get_euler().y)
		_save_settings()
	_align_message("Room lined up on the two marks. Anyone who taps the same marks in the same order sees it in the same place.")
	get_tree().create_timer(ALIGN_MARKER_SECONDS).timeout.connect(_clear_align_markers)


## The room's place for two floor marks: origin on mark 1, facing (-Z) towards mark 2,
## upright, at mark 1's height.
static func align_transform(mark1: Vector3, mark2: Vector3) -> Transform3D:
	var fwd := mark2 - mark1
	fwd.y = 0.0
	var yaw := atan2(-fwd.x, -fwd.z)
	return Transform3D(Basis(Vector3.UP, yaw), mark1)


static func _floor_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _align_message(text: String) -> void:
	if phone:
		phone.show_hint(text)
	else:
		menu.show_status(text)


func _add_align_marker(world_point: Vector3, number: int) -> void:
	var marker := Node3D.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.55, 0.1) if number == 1 else Color(0.2, 0.7, 1.0)
	var disc := MeshInstance3D.new()
	var ring := CylinderMesh.new()
	ring.top_radius = 0.06
	ring.bottom_radius = 0.06
	ring.height = 0.004
	ring.material = mat
	disc.mesh = ring
	marker.add_child(disc)
	var pole := MeshInstance3D.new()
	var stick := CylinderMesh.new()
	stick.top_radius = 0.006
	stick.bottom_radius = 0.006
	stick.height = 0.25
	stick.material = mat
	pole.mesh = stick
	pole.position.y = 0.125
	marker.add_child(pole)
	var label := Label3D.new()
	label.text = str(number)
	label.font_size = 96
	label.pixel_size = 0.002
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = mat.albedo_color
	label.outline_size = 12
	label.position.y = 0.32
	marker.add_child(label)
	var parent: Node3D = phone.marker_parent() if phone else self
	parent.add_child(marker)
	marker.global_position = world_point
	_align_markers.append(marker)


func _clear_align_markers() -> void:
	for m in _align_markers:
		if is_instance_valid(m):
			m.queue_free()
	_align_markers.clear()


## Where this device's camera is in the room: {position, yaw_degrees}. Only the
## direction it faces across the floor counts, not tilt.
func _view_pose() -> Dictionary:
	var view := _view_in_room()
	var fwd := -view.basis.z
	return {
		"position": [snappedf(view.origin.x, 0.005), snappedf(view.origin.y, 0.005), snappedf(view.origin.z, 0.005)],
		"yaw_degrees": snappedf(rad_to_deg(atan2(-fwd.x, -fwd.z)), 0.5),
	}


## Moves the room so this device sees it from where the other device is: hold the two
## together facing the same way, then Match. Position across the floor and facing are
## copied, and so is height unless "Match height too" is off: the floor goes as far
## below this device as theirs is below theirs.
func _on_match_requested() -> void:
	if not is_watching() or _host_view.is_empty():
		menu.set_sync_status("Match needs a live view from the other device. Ask them to turn on Share live.")
		return
	if phone and not phone.is_room_placed():
		menu.set_sync_status("Place the room on the floor first, then Match.")
		return
	var host_pos := _vec(_host_view.get("position"), Vector3.ZERO)
	var host_yaw := deg_to_rad(float(_host_view.get("yaw_degrees", 0.0)))
	var cam := camera.global_transform
	var fwd := -cam.basis.z
	var my_yaw := atan2(-fwd.x, -fwd.z)
	var turn := Basis(Vector3.UP, my_yaw - host_yaw)
	var origin := cam.origin - turn * Vector3(host_pos.x, 0.0, host_pos.z)
	var match_height := bool(_settings.get("match_height", true))
	origin.y = cam.origin.y - host_pos.y if match_height else room.global_position.y
	room.global_transform = Transform3D(turn, origin)
	if not phone:
		_settings["room_origin"] = _origin_setting(origin, my_yaw - host_yaw)
		_save_settings()
	menu.set_sync_status("Matched to their view. If it's a little off, hold the devices together again and tap Match.")


## Move the room by hand: drag and turn the whole room until it lines up with what
## you see, then Done keeps it (and on the headset, remembers it) or Cancel puts it back.
func _start_adjusting_room() -> void:
	if phone and not phone.is_room_placed():
		menu.set_sync_status("Place the room on the floor first.")
		return
	_cancel_align()
	_adjusting = true
	_adjust_start = room.global_transform
	_select(null)
	for p in pointers:
		p.adjust_room = room
	menu.show_page("adjust")


func _finish_adjusting_room(keep: bool) -> void:
	if not _adjusting:
		return
	_adjusting = false
	for p in pointers:
		p.adjust_room = null
	if not keep:
		room.global_transform = _adjust_start
	elif not phone:
		var t := room.global_transform
		_settings["room_origin"] = _origin_setting(t.origin, t.basis.get_euler().y)
		_save_settings()
	if menu.visible:
		menu.show_page("share")
		menu.set_sync_status("Room position kept." if keep else "Room put back where it was.")


## Headset: where the pointer's ray meets the floor (y = 0) becomes the next mark.
func _finish_align(pointer: Node) -> void:
	var p := pointer as Node3D
	var origin := p.global_position
	var dir := -p.global_basis.z
	if dir.y > -0.05:
		menu.show_status("Point down at the floor, at mark %d, and tap." % (_align_points.size() + 1))
		return
	var t := -origin.y / dir.y
	if t > 20.0:
		menu.show_status("That's too far away. Point at a mark on the floor nearer you.")
		return
	_on_floor_marked(origin + dir * t)


func _cancel_align() -> void:
	_aligning = false
	_align_points.clear()
	_clear_align_markers()
	if phone:
		phone.stop_marking()


func _on_align_reset() -> void:
	_cancel_align()
	_settings.erase("room_origin")
	_save_settings()
	_set_room_origin(Vector3.ZERO, 0.0)
	menu.show_status("Room put back where it started.")


func _apply_saved_room_origin() -> void:
	var o = _settings.get("room_origin")
	if typeof(o) == TYPE_ARRAY and o.size() >= 3:
		var height := float(o[3]) if o.size() >= 4 else 0.0  # Older saves had no height.
		_set_room_origin(Vector3(float(o[0]), height, float(o[1])), float(o[2]))


## [x, z, yaw, height]: the first three as before, so older versions still read it.
static func _origin_setting(pos: Vector3, yaw: float) -> Array:
	return [snappedf(pos.x, 0.001), snappedf(pos.z, 0.001), snappedf(yaw, 0.0001), snappedf(pos.y, 0.001)]


func _set_room_origin(pos: Vector3, yaw: float) -> void:
	room.transform = Transform3D(Basis(Vector3.UP, yaw), pos)


func _save_settings() -> void:
	_write(SETTINGS_PATH, JSON.stringify(_settings, "  "))
