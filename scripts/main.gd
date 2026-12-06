extends Node3D
## Starts OpenXR with passthrough and wires the pointers, furniture and menu together.
##
## The same script runs the Android phone version (scenes/phone_main.tscn). There a
## PhoneAR node (scripts/phone_ar.gd) supplies the camera and the touch controls, and
## the menu is drawn flat on the screen.
##
## Positions in saved rooms are relative to the Room node, with y = 0 on the floor.
## On the headset Room sits at the play area's origin; on a phone it sits where you
## tapped the floor.

const ROOMS_DIR := "user://rooms"
const OLD_SAVE_PATH := "user://xrcouch_selections.json"  # Single save from before named rooms.
const PACKAGE := "com.jyveafk.xrcouch"  # Must match the export preset.
const SETTINGS_PATH := "user://xrcouch_settings.json"
const DEFAULT_SERVER_SETTING := "xrcouch/materials_server_url"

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
var _settings := {}


func _ready() -> void:
	if phone:
		phone.setup(self)  # Sets camera and moves Room into the AR world.
		pointers.append(phone)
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

	web = WebMaterials.new()
	web.name = "WebMaterials"
	add_child(web)
	_load_settings()
	_apply_server_url()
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


func _on_tapped(_pointer: Node, target: Node3D, point: Vector3) -> void:
	if target:
		_select(target)
		menu.open_at(camera.global_transform, target.global_position, target, "object")
	elif menu.visible:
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
	var res := await web.fetch_material(entry.path)
	if not res.ok:
		menu.set_web_status("Couldn't load %s. %s" % [entry.name, res.error])
		return
	if not is_instance_valid(piece):
		return
	piece.set_web_material(res.material, {"name": entry.name, "path": entry.path, "server": web.base_url})
	menu.set_selection(selected)
	menu.set_web_status("Applied %s." % entry.name)


## Re-applies a saved web material, using the downloaded copy when there is one.
func _restore_web_material(piece: Furniture, info: Dictionary) -> void:
	var saved_server := web.base_url
	web.base_url = str(info.get("server", saved_server))
	var res := await web.fetch_material(str(info.get("path", "")), true)
	web.base_url = saved_server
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
func _on_save_room(room_name: String) -> void:
	var pieces := []
	var lights := []
	for node in room.get_children():
		if node.is_queued_for_deletion():
			continue
		if node is Furniture:
			pieces.append(node.to_dict())
		elif node is RoomLight:
			lights.append(node.to_dict())
	var id := _room_id(room_name)
	var replaced := FileAccess.file_exists(_room_path(id))
	var data := {
		"app": "XR Couch",
		"version": 2,
		"name": room_name,
		"saved_at": Time.get_datetime_string_from_system(false, true),
		"pieces": pieces,
		"lights": lights,
	}
	var json := JSON.stringify(data, "  ")

	DirAccess.make_dir_recursive_absolute(ROOMS_DIR)
	if not _write(_room_path(id), json):
		menu.show_status("Couldn't save. Check the log for details.")
		return
	if OS.get_name() == "Android":
		var ext_dir := "/storage/emulated/0/Android/data/%s/files/rooms" % PACKAGE
		DirAccess.make_dir_recursive_absolute(ext_dir)
		_write(ext_dir.path_join(id + ".json"), json)

	_set_current_room(id, room_name)
	var what := _pieces_text(pieces.size())
	if not lights.is_empty():
		what += " and %s" % ("1 light" if lights.size() == 1 else "%d lights" % lights.size())
	menu.show_status("%s \"%s\" with %s." % ["Updated" if replaced else "Saved", room_name, what])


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

	_select(null)
	for node in room.get_children():
		for p in pointers:
			p.forget(node)
		room.remove_child(node)
		node.queue_free()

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
		var web_info = item.get("web_material", {})
		if typeof(web_info) == TYPE_DICTIONARY and not web_info.is_empty():
			_restore_web_material(piece, web_info)

	var lights = data.get("lights", [])
	if typeof(lights) == TYPE_ARRAY:
		for item in lights:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var p: Array = item.get("position", [0, 2, -1.5])
			_spawn_light(
				str(item.get("kind", "light")),
				Vector3(float(p[0]), float(p[1]), float(p[2])) if p.size() == 3 else Vector3(0, 2, -1.5),
				deg_to_rad(float(item.get("rotation_y_degrees", 0.0))),
				str(item.get("color", "")),
				str(item.get("brightness", "")),
				bool(item.get("shadows", false)),
			)

	_set_current_room(id, str(data.get("name", id)))
	return true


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
