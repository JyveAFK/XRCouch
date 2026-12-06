class_name Furniture
extends StaticBody3D
## One piece of furniture, built from simple shapes so the project needs no 3D models.
##
## The origin is at floor level and the front faces +Z. "Main" parts take the chosen
## fabric and colour; "trim" parts (legs, plinths) stay dark wood.
##
## A selected piece keeps its real look and gets a small arrow bobbing above it, so
## fabric and material changes show straight away. Pointing at a piece still gives it
## a faint glow.

const LAYER := 4  # Physics layer 3, which the pointer ray looks for.
const MARKER_GAP := 0.18  # Metres between the top of the piece and the arrow's tip.
const MARKER_BOB := 0.04
const MARKER_COLOR := Color(0.45, 0.7, 1.0)

const TYPES: Array[String] = [
	"sofa", "armchair", "stool", "chair", "bench",
	"ottoman", "coffee_table", "dining_table", "bookshelf",
]

const DEFAULT_COLORS := {
	"sofa": "Caramel", "armchair": "Dusty blue", "stool": "Charcoal", "chair": "Sage",
	"bench": "Stone", "ottoman": "Mustard", "coffee_table": "Cognac",
	"dining_table": "Sand", "bookshelf": "Cream",
}

## Turned on while watching someone else's live room: pieces can't be selected or moved.
static var locked := false

var type := "sofa"
## Stays the same for the life of the piece, so live sync can tell pieces apart.
var uid := ""
var fabric := "cotton"
var color_name := "Caramel"

## Set when a downloaded material is applied: {name, path, server}.
var web_material := {}

var _main_meshes: Array[MeshInstance3D] = []
var _main_material: Material
var _trim_material: StandardMaterial3D
var _hovered := false
var _selected := false
var _top := 1.0  # Height of the top of the piece.
var _marker: Node3D
var _marker_time := 0.0


static func create(p_type: String, p_fabric := "", p_color := "") -> Furniture:
	var piece := Furniture.new()
	piece.type = p_type if p_type in TYPES else "sofa"
	piece.fabric = p_fabric if p_fabric in FabricLibrary.FABRICS else ("leather" if piece.type == "sofa" else "cotton")
	piece.color_name = p_color if FabricLibrary.COLORS.has(p_color) else DEFAULT_COLORS[piece.type]
	piece.name = piece.type.to_pascal_case()
	piece.uid = new_uid()
	return piece


static func new_uid() -> String:
	return "%08x%08x" % [randi(), randi()]


static func type_label(p_type: String) -> String:
	return p_type.capitalize()


func _ready() -> void:
	collision_layer = LAYER
	collision_mask = 0
	set_process(false)
	_build()


func set_fabric(p_fabric: String) -> void:
	fabric = p_fabric
	web_material = {}
	_set_main_material(FabricLibrary.make_material(fabric, color_name))


## Built-in fabrics take the colour; a downloaded material is tinted by it.
func set_color(p_color_name: String) -> void:
	color_name = p_color_name
	if web_material.is_empty():
		_set_main_material(FabricLibrary.make_material(fabric, color_name))
	elif _main_material is BaseMaterial3D:
		(_main_material as BaseMaterial3D).albedo_color = FabricLibrary.color_of(color_name)


## Applies a downloaded material. Each piece gets its own copy so the glow and
## tint don't spill onto other pieces.
func set_web_material(mat: Material, info: Dictionary) -> void:
	web_material = info.duplicate()
	var copy := mat.duplicate() as Material
	if copy is BaseMaterial3D:
		(copy as BaseMaterial3D).albedo_color = Color.WHITE
	color_name = "White" if copy is BaseMaterial3D else color_name
	_set_main_material(copy)


func set_hovered(on: bool) -> void:
	_hovered = on
	_update_glow()


func set_selected(on: bool) -> void:
	_selected = on
	_update_glow()
	if on and not _marker:
		_marker = _make_marker()
		add_child(_marker)
	if _marker:
		_marker.visible = on
	_marker_time = 0.0
	set_process(on)


func _process(delta: float) -> void:
	_marker_time += delta
	_marker.position.y = _top + MARKER_GAP + MARKER_BOB * (0.5 + 0.5 * sin(_marker_time * 3.0))
	_marker.rotation.y = _marker_time * 1.2


## A downward arrow: a cone pointing at the piece with a short shaft above it.
func _make_marker() -> Node3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = MARKER_COLOR
	var root := Node3D.new()
	root.name = "SelectionMarker"
	var cone := CylinderMesh.new()
	cone.top_radius = 0.1
	cone.bottom_radius = 0.0
	cone.height = 0.16
	cone.radial_segments = 4  # Four sides, so it reads as a turning arrow head.
	var head := MeshInstance3D.new()
	head.mesh = cone
	head.position.y = 0.08
	var shaft_mesh := CylinderMesh.new()
	shaft_mesh.top_radius = 0.032
	shaft_mesh.bottom_radius = 0.032
	shaft_mesh.height = 0.14
	shaft_mesh.radial_segments = 4
	var shaft := MeshInstance3D.new()
	shaft.mesh = shaft_mesh
	shaft.position.y = 0.23
	for m in [head, shaft]:
		m.material_override = mat
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(m)
	root.position.y = _top + MARKER_GAP
	return root


func to_dict() -> Dictionary:
	return {
		"uid": uid,
		"type": type,
		"fabric": fabric,
		"color": color_name,
		"position": [snappedf(position.x, 0.001), snappedf(position.y, 0.001), snappedf(position.z, 0.001)],
		"rotation_y_degrees": snappedf(rad_to_deg(rotation.y), 0.1),
		"web_material": web_material,
	}


## Turns the piece to face a point given in the room's space, keeping it upright.
func face_towards(point: Vector3) -> void:
	var to := point - position
	to.y = 0.0
	if to.length_squared() > 0.0001:
		rotation.y = atan2(to.x, to.z)


func _update_glow() -> void:
	# Only pointing glows; selection is shown by the arrow, so materials stay true.
	var energy := 0.15 if _hovered and not _selected else 0.0
	for mat in [_main_material, _trim_material]:
		var base := mat as BaseMaterial3D
		if base:
			base.emission_enabled = energy > 0.0
			base.emission = Color(0.7, 0.8, 1.0)
			base.emission_energy_multiplier = energy


func _set_main_material(mat: Material) -> void:
	_main_material = mat
	for mesh in _main_meshes:
		mesh.material_override = mat
	_update_glow()


func _build() -> void:
	for child in get_children():
		child.queue_free()
	_main_meshes.clear()
	_trim_material = FabricLibrary.make_wood_material()
	_main_material = FabricLibrary.make_material(fabric, color_name)

	var aabb := AABB()
	var first := true
	for part in _parts(type):
		var shape: String = part[0]
		var size: Vector3 = part[1]
		var centre: Vector3 = part[2]
		var is_main: bool = part[3]

		var mesh := MeshInstance3D.new()
		if shape == "cyl":
			var cyl := CylinderMesh.new()
			cyl.top_radius = size.x * 0.5
			cyl.bottom_radius = size.x * 0.5
			cyl.height = size.y
			cyl.radial_segments = 24
			mesh.mesh = cyl
		else:
			var box := BoxMesh.new()
			box.size = size
			mesh.mesh = box
		mesh.material_override = _main_material if is_main else _trim_material
		if is_main:
			_main_meshes.append(mesh)
		mesh.position = centre
		add_child(mesh)

		var part_box := AABB(centre - size * 0.5, size)
		aabb = part_box if first else aabb.merge(part_box)
		first = false

	_top = aabb.end.y
	# One box around the whole piece is all the pointer needs.
	var box_shape := BoxShape3D.new()
	box_shape.size = aabb.size
	var col := CollisionShape3D.new()
	col.shape = box_shape
	col.position = aabb.get_center()
	add_child(col)
	_update_glow()


## Each part: [shape, size, centre, takes fabric?]
static func _parts(p_type: String) -> Array:
	var legs := func(w: float, d: float, h: float, t: float) -> Array:
		var out := []
		for sx in [-1, 1]:
			for sz in [-1, 1]:
				out.append(["box", Vector3(t, h, t), Vector3(sx * (w * 0.5 - t), h * 0.5, sz * (d * 0.5 - t)), false])
		return out

	match p_type:
		"sofa":
			return [
				["box", Vector3(2.0, 0.25, 0.9), Vector3(0, 0.25, 0), true],
				["box", Vector3(1.6, 0.15, 0.75), Vector3(0, 0.45, 0.05), true],
				["box", Vector3(2.0, 0.5, 0.2), Vector3(0, 0.6, -0.35), true],
				["box", Vector3(0.2, 0.35, 0.9), Vector3(-0.9, 0.55, 0), true],
				["box", Vector3(0.2, 0.35, 0.9), Vector3(0.9, 0.55, 0), true],
			] + legs.call(1.9, 0.85, 0.12, 0.08)
		"armchair":
			return [
				["box", Vector3(0.9, 0.25, 0.85), Vector3(0, 0.25, 0), true],
				["box", Vector3(0.6, 0.15, 0.7), Vector3(0, 0.45, 0.05), true],
				["box", Vector3(0.9, 0.55, 0.2), Vector3(0, 0.62, -0.33), true],
				["box", Vector3(0.15, 0.35, 0.85), Vector3(-0.375, 0.55, 0), true],
				["box", Vector3(0.15, 0.35, 0.85), Vector3(0.375, 0.55, 0), true],
			] + legs.call(0.85, 0.8, 0.12, 0.07)
		"stool":
			return [
				["cyl", Vector3(0.38, 0.06, 0.38), Vector3(0, 0.65, 0), true],
				["box", Vector3(0.3, 0.025, 0.3), Vector3(0, 0.25, 0), false],
			] + legs.call(0.34, 0.34, 0.62, 0.035)
		"chair":
			return [
				["box", Vector3(0.46, 0.07, 0.46), Vector3(0, 0.46, 0), true],
				["box", Vector3(0.46, 0.45, 0.06), Vector3(0, 0.72, -0.2), true],
			] + legs.call(0.46, 0.46, 0.43, 0.04)
		"bench":
			return [
				["box", Vector3(1.2, 0.07, 0.38), Vector3(0, 0.45, 0), true],
				["box", Vector3(0.06, 0.42, 0.34), Vector3(-0.52, 0.21, 0), false],
				["box", Vector3(0.06, 0.42, 0.34), Vector3(0.52, 0.21, 0), false],
			]
		"ottoman":
			return [
				["box", Vector3(0.62, 0.34, 0.62), Vector3(0, 0.25, 0), true],
			] + legs.call(0.56, 0.56, 0.08, 0.04)
		"coffee_table":
			return [
				["box", Vector3(1.1, 0.05, 0.6), Vector3(0, 0.42, 0), true],
				["box", Vector3(1.0, 0.03, 0.5), Vector3(0, 0.15, 0), true],
			] + legs.call(1.1, 0.6, 0.4, 0.05)
		"dining_table":
			return [
				["box", Vector3(1.6, 0.05, 0.9), Vector3(0, 0.745, 0), true],
			] + legs.call(1.5, 0.8, 0.72, 0.07)
		"bookshelf":
			var parts := [
				["box", Vector3(0.03, 1.8, 0.32), Vector3(-0.435, 0.9, 0), true],
				["box", Vector3(0.03, 1.8, 0.32), Vector3(0.435, 0.9, 0), true],
				["box", Vector3(0.9, 1.8, 0.02), Vector3(0, 0.9, -0.15), true],
			]
			for y in [0.05, 0.47, 0.9, 1.33, 1.785]:
				parts.append(["box", Vector3(0.84, 0.03, 0.3), Vector3(0, y, 0.01), true])
			return parts
	return []
