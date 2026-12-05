extends Node3D
## Starts OpenXR with passthrough and wires the pointers, furniture and menu together.

const SAVE_PATH := "user://xrcouch_selections.json"
const SAVE_FILE_NAME := "xrcouch_selections.json"
const PACKAGE := "com.jyveafk.xrcouch"  # Must match the export preset.

@onready var camera: XRCamera3D = $XROrigin3D/XRCamera3D
@onready var room: Node3D = $Room
@onready var menu: MenuPanel = $MenuPanel
@onready var pointers: Array[HandPointer] = [$XROrigin3D/LeftController, $XROrigin3D/RightController]

var xr_interface: XRInterface
var selected: Furniture


func _ready() -> void:
	_start_xr()
	_style_tracked_hands()

	for p in pointers:
		p.menu = menu
		p.tapped.connect(_on_tapped)
		p.grab_started.connect(_on_grab_started)
		p.menu_button_pressed.connect(_on_menu_button)

	menu.save_requested.connect(_on_save)
	menu.add_furniture_requested.connect(_on_add_furniture)
	menu.fabric_chosen.connect(_on_fabric_chosen)
	menu.color_chosen.connect(_on_color_chosen)

	if not _load():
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

func _select(piece: Furniture) -> void:
	if is_instance_valid(selected):
		selected.set_selected(false)
	selected = piece
	if selected:
		selected.set_selected(true)
	if menu.visible:
		menu.set_selection(selected)


func _on_tapped(_pointer: HandPointer, target: Furniture, point: Vector3) -> void:
	if target:
		_select(target)
		menu.open_at(camera.global_transform, target.global_position, target)
	elif menu.visible:
		menu.close()
	else:
		_select(null)
		menu.open_at(camera.global_transform, point, null)


func _on_grab_started(_pointer: HandPointer, target: Furniture) -> void:
	_select(target)


func _on_menu_button(_pointer: HandPointer) -> void:
	if menu.visible:
		menu.close()
	else:
		menu.open_at(camera.global_transform, camera.global_position - camera.global_basis.z, selected)


func _on_fabric_chosen(fabric: String) -> void:
	if selected:
		selected.set_fabric(fabric)
		menu.set_selection(selected)


func _on_color_chosen(color_name: String) -> void:
	if selected:
		selected.set_color(color_name)
		menu.set_selection(selected)


func _on_add_furniture(type: String) -> void:
	# Put it on the floor about 1.3 m in front of the viewer, facing them.
	var forward := -camera.global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var pos := camera.global_position + forward * 1.3
	pos.y = 0.0
	var piece := _spawn(type, pos, 0.0)
	piece.face_towards(camera.global_position)
	_select(piece)
	menu.show_page("main")
	menu.show_status("Added a %s. Hold the trigger on it to move it." % Furniture.type_label(type).to_lower())


func _spawn(type: String, pos: Vector3, yaw: float, fabric := "", color_name := "") -> Furniture:
	var piece := Furniture.create(type, fabric, color_name)
	room.add_child(piece, true)
	piece.global_position = pos
	piece.rotation.y = yaw
	return piece


# ---------------------------------------------------------------- save / load

func _on_save() -> void:
	var pieces := []
	for piece in room.get_children():
		if piece is Furniture:
			pieces.append(piece.to_dict())
	var data := {
		"app": "XR Couch",
		"version": 1,
		"saved_at": Time.get_datetime_string_from_system(false, true),
		"selected": selected.get_index() if is_instance_valid(selected) else -1,
		"pieces": pieces,
	}
	var json := JSON.stringify(data, "  ")

	var written: Array[String] = []
	if _write(SAVE_PATH, json):
		written.append(ProjectSettings.globalize_path(SAVE_PATH))
	# Also try the app's folder in shared storage, which you can reach over USB.
	if OS.get_name() == "Android":
		var ext_dir := "/storage/emulated/0/Android/data/%s/files" % PACKAGE
		DirAccess.make_dir_recursive_absolute(ext_dir)
		var ext_path := ext_dir.path_join(SAVE_FILE_NAME)
		if ext_path not in written and _write(ext_path, json):
			written.append(ext_path)

	if written.is_empty():
		menu.show_status("Couldn't save. Check the log for details.")
	else:
		menu.show_status("Saved %d pieces to %s" % [pieces.size(), written[-1]])


func _write(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("Couldn't write %s: %s" % [path, error_string(FileAccess.get_open_error())])
		return false
	f.store_string(text)
	f.close()
	return true


func _load() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("pieces")) != TYPE_ARRAY or data["pieces"].is_empty():
		return false
	for item in data["pieces"]:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var p: Array = item.get("position", [0, 0, -1.5])
		_spawn(
			str(item.get("type", "sofa")),
			Vector3(float(p[0]), float(p[1]), float(p[2])) if p.size() == 3 else Vector3(0, 0, -1.5),
			deg_to_rad(float(item.get("rotation_y_degrees", 0.0))),
			str(item.get("fabric", "")),
			str(item.get("color", "")),
		)
	return true
