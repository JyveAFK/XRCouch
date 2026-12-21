class_name RoomSurface
extends Node3D
## One part of the headset's room scan, drawn for the empty room view (see RoomScan).
##
## Walls, floor, ceiling, doors and windows are drawn plain and solid, so they cover
## what the cameras see. Real furniture isn't drawn. Its place only shows as a faint
## outline when you or a controller come near, so you don't walk into it.
##
## The scan gives each part its own anchor, and this node sits on it. Flat parts lie
## in the anchor's X/Y plane.

const FLAT := ["FLOOR", "CEILING", "WALL_FACE", "INVISIBLE_WALL_FACE", "INNER_WALL_FACE"]
const OPENINGS := ["DOOR_FRAME", "WINDOW_FRAME"]
## Not drawn: pictures would show what's there, and the raw mesh has the furniture in it.
const IGNORED := ["WALL_ART", "GLOBAL_MESH"]

const WALL_COLOR := Color(0.74, 0.72, 0.69)
const CEILING_COLOR := Color(0.88, 0.88, 0.87)
const TRIM_COLOR := Color(0.9, 0.89, 0.87)
const DOOR_COLOR := Color(0.55, 0.43, 0.32)
const WINDOW_COLOR := Color(0.72, 0.85, 0.96)
const WARN_COLOR := Color(1.0, 0.65, 0.25)

const FRAME_WIDTH := 0.06
const WARN_FAR := 0.9  # Metres away that a real object's outline starts to show.
const WARN_NEAR := 0.35  # Metres away that it's fully shown.
const WARN_ALPHA := 0.45

# OpenXRFbSpatialEntity.ComponentType. Written out because phone builds don't have the class.
const BOUNDED_2D := 3
const BOUNDED_3D := 4

static var _plank_texture: Texture2D

var label := ""
var _outline := PackedVector2Array()  # Flat parts and openings, in metres on the X/Y plane.
var _obstacle := AABB()
var _warn_mat: StandardMaterial3D  # Only on real furniture.


## Called by OpenXRFbSceneManager for each part of the scan.
func setup_scene(entity: Object) -> void:
	var labels: PackedStringArray = entity.get_semantic_labels()
	label = labels[0] if labels.size() > 0 else ""
	if label in IGNORED:
		return
	var has_rect: bool = entity.is_component_enabled(BOUNDED_2D)
	var rect: Rect2 = entity.get_bounding_box_2d() if has_rect else Rect2()
	if label in FLAT:
		if has_rect:
			_build_flat(entity.get_boundary_2d(), rect)
	elif label in OPENINGS:
		if has_rect:
			_build_opening(rect)
	elif entity.is_component_enabled(BOUNDED_3D):
		_build_obstacle(entity.get_bounding_box_3d())
	elif has_rect:
		_build_obstacle(AABB(Vector3(rect.position.x, rect.position.y, -0.02), Vector3(rect.size.x, rect.size.y, 0.04)))


func is_floor_or_wall() -> bool:
	return label in FLAT and label != "CEILING"


func is_obstacle() -> bool:
	return _warn_mat != null


## Shows a real object's outline more strongly the closer any of these points is.
func warn_near(points: Array[Vector3]) -> void:
	var nearest := INF
	var to_local := global_transform.affine_inverse()
	for p in points:
		var local := to_local * p
		nearest = minf(nearest, local.distance_to(local.clamp(_obstacle.position, _obstacle.end)))
	var strength := clampf(inverse_lerp(WARN_FAR, WARN_NEAR, nearest), 0.0, 1.0)
	_warn_mat.albedo_color.a = strength * WARN_ALPHA
	(get_child(0) as Node3D).visible = strength > 0.0


## Where this part is, as {label, position, basis, outline or box}, for uploading. relative_to
## is the Room node, so it lines up with the furniture. Empty for parts that aren't used.
func to_dict(relative_to: Node3D) -> Dictionary:
	var at := relative_to.global_transform.affine_inverse() * global_transform
	var out := {"label": label, "position": _numbers([at.origin]), "basis": _numbers([at.basis.x, at.basis.y, at.basis.z])}
	if is_obstacle():
		out["box"] = _numbers([_obstacle.position, _obstacle.size])  # Lowest corner, then size.
	elif not _outline.is_empty():
		out["outline"] = Array(_outline).map(func(p): return [snappedf(p.x, 0.001), snappedf(p.y, 0.001)])
	else:
		return {}
	return out


## The middle of this part, in world space.
func middle() -> Vector3:
	if is_obstacle():
		return global_transform * _obstacle.get_center()
	var box := Rect2(_outline[0], Vector2.ZERO) if not _outline.is_empty() else Rect2()
	for p in _outline:
		box = box.expand(p)
	return global_transform * Vector3(box.get_center().x, box.get_center().y, 0.0)


## Whether a point in world space is over (or under) this part. For the floor.
func covers(point: Vector3) -> bool:
	var p := global_transform.affine_inverse() * point
	return Geometry2D.is_point_in_polygon(Vector2(p.x, p.y), _outline)


static func _numbers(vectors: Array) -> Array:
	var out := []
	for v: Vector3 in vectors:
		out.append_array([snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)])
	return out


func _build_flat(outline: PackedVector2Array, rect: Rect2) -> void:
	var triangles := Geometry2D.triangulate_polygon(outline) if outline.size() >= 3 else PackedInt32Array()
	if triangles.is_empty():
		outline = [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
		triangles = [0, 1, 2, 0, 2, 3]
	_outline = outline
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in range(0, triangles.size(), 3):
		var corners := [outline[triangles[t]], outline[triangles[t + 1]], outline[triangles[t + 2]]]
		# Godot's front faces are clockwise. The front is the +Z side, which faces into the room.
		if (corners[1] - corners[0]).cross(corners[2] - corners[0]) > 0.0:
			corners.reverse()
		for c: Vector2 in corners:
			st.set_normal(Vector3.BACK)
			st.set_uv(c)  # In metres, so planks are the same size in every room.
			st.add_vertex(Vector3(c.x, c.y, 0.0))
	st.generate_tangents()

	var mat := _solid(CEILING_COLOR if label == "CEILING" else WALL_COLOR)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if label == "FLOOR":
		mat.albedo_color = Color.WHITE
		mat.albedo_texture = _planks()
		mat.uv1_scale = Vector3(0.5, 0.5, 1.0)  # The texture covers 2 m.
	_add_mesh(st.commit(), mat, Vector3.ZERO)


## A door or window: a panel in a frame, a little thicker than the wall it's in.
func _build_opening(rect: Rect2) -> void:
	_outline = [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
	var centre := rect.get_center()
	var at := Vector3(centre.x, centre.y, 0.0)
	_add_mesh(_box(rect.size, 0.03), _solid(TRIM_COLOR), at)
	var inner := (rect.size - Vector2.ONE * FRAME_WIDTH * 2.0).max(rect.size * 0.5)
	var mat := _solid(DOOR_COLOR)
	if label == "WINDOW_FRAME":
		mat.albedo_color = WINDOW_COLOR
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_add_mesh(_box(inner, 0.04), mat, at)


func _build_obstacle(box: AABB) -> void:
	_obstacle = box.abs()
	_warn_mat = StandardMaterial3D.new()
	_warn_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_warn_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_warn_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_warn_mat.albedo_color = Color(WARN_COLOR, 0.0)
	var mesh := BoxMesh.new()
	mesh.size = (_obstacle.size - Vector3.ONE * 0.02).maxf(0.01)  # Clear of the floor and walls, so it doesn't flicker.
	_add_mesh(mesh, _warn_mat, _obstacle.get_center())
	(get_child(0) as Node3D).visible = false


func _add_mesh(mesh: Mesh, mat: Material, at: Vector3) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	# The ceiling and walls would block the sun lights.
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position = at
	add_child(node)


static func _box(size: Vector2, depth: float) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size.x, size.y, depth)
	return mesh


static func _solid(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.95
	return mat


## Simple floorboards: 2 m square, 16 boards across, each with one joint.
static func _planks() -> Texture2D:
	if _plank_texture:
		return _plank_texture
	var px := 512
	var board := 32
	var img := Image.create(px, px, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for row in px / board:
		var joint := rng.randi_range(0, px / 2)
		var tones := [rng.randf_range(0.88, 1.05), rng.randf_range(0.88, 1.05)]
		for part in 2:
			# The second part wraps round to where the first one starts.
			var color := Color(0.6, 0.49, 0.38) * float(tones[part])
			if part == 0:
				img.fill_rect(Rect2i(joint, row * board, px / 2, board), color)
			else:
				img.fill_rect(Rect2i(0, row * board, joint, board), color)
				img.fill_rect(Rect2i(joint + px / 2, row * board, px / 2 - joint, board), color)
		var gap := Color(0.38, 0.3, 0.23)
		img.fill_rect(Rect2i(0, row * board, px, 1), gap)
		img.fill_rect(Rect2i(joint, row * board, 1, board), gap)
		img.fill_rect(Rect2i((joint + px / 2) % px, row * board, 1, board), gap)
	img.generate_mipmaps()
	_plank_texture = ImageTexture.create_from_image(img)
	return _plank_texture
