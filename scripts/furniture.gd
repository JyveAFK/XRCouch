@tool
class_name Furniture
extends XRToolsPickable
## A piece of furniture you can grab from a distance, move around the room and set down.
##
## The shape is built from simple boxes so the starter project needs no 3D models.
## Swap the generated boxes for a real model later by adding your own MeshInstance3D
## and CollisionShape3D children and setting [member kind] to [code]CUSTOM[/code].

enum Kind { COUCH, ARMCHAIR, COFFEE_TABLE, CUSTOM }

## Which built-in shape to generate.
@export var kind: Kind = Kind.COUCH:
	set(value):
		kind = value
		if is_inside_tree():
			_build()

## Main fabric/wood colour.
@export var main_color := Color(0.78, 0.47, 0.25):
	set(value):
		main_color = value
		if is_inside_tree():
			_build()

## Height of the floor in the XR reference space. With the default "Stage"
## reference space the real floor is at 0.
@export var floor_height := 0.0

const GENERATED_GROUP := &"furniture_generated"

var _materials: Array[StandardMaterial3D] = []
var _settle_tween: Tween


func _ready() -> void:
	_build()
	if Engine.is_editor_hint():
		return

	# Keep the piece exactly where it was put down instead of letting physics tip it over.
	freeze = true
	release_mode = ReleaseMode.FROZEN
	super._ready()

	dropped.connect(_on_dropped)
	highlight_updated.connect(_on_highlight_updated)


## Grabbing from a distance keeps the piece where it is, so it moves with your hand
## like it is on a long pole, instead of snapping into your palm.
func pick_up(by: Node3D) -> void:
	if "picked_up_ranged" in by:
		by.picked_up_ranged = false
	if _settle_tween:
		_settle_tween.kill()
	super.pick_up(by)


func _on_dropped(_pickable) -> void:
	# Stand the piece upright on the floor, keeping only its turn around the vertical axis.
	var forward := -global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = global_basis.y
		forward.y = 0.0
	var target := Transform3D(Basis.looking_at(forward.normalized(), Vector3.UP), global_position)
	target.origin.y = floor_height

	_settle_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_settle_tween.tween_property(self, "global_transform", target, 0.25)


func _on_highlight_updated(_pickable, enable: bool) -> void:
	for mat in _materials:
		mat.emission_enabled = enable
		mat.emission = Color(0.35, 0.55, 1.0)
		mat.emission_energy_multiplier = 0.35


func _build() -> void:
	for child in get_children():
		if child.is_in_group(GENERATED_GROUP):
			remove_child(child)
			child.queue_free()
	_materials.clear()

	var accent := main_color.darkened(0.25)
	var legs := Color(0.25, 0.17, 0.11)

	# Each part: [size, centre, colour]. Origin is at floor level, the seat faces +Z.
	var parts: Array = []
	match kind:
		Kind.COUCH:
			parts = [
				[Vector3(2.0, 0.25, 0.9), Vector3(0, 0.25, 0), accent],  # base
				[Vector3(1.6, 0.15, 0.75), Vector3(0, 0.45, 0.05), main_color],  # seat cushions
				[Vector3(2.0, 0.5, 0.2), Vector3(0, 0.6, -0.35), main_color],  # back
				[Vector3(0.2, 0.35, 0.9), Vector3(-0.9, 0.55, 0), accent],  # left arm
				[Vector3(0.2, 0.35, 0.9), Vector3(0.9, 0.55, 0), accent],  # right arm
				[Vector3(0.08, 0.12, 0.08), Vector3(-0.9, 0.06, -0.38), legs],
				[Vector3(0.08, 0.12, 0.08), Vector3(0.9, 0.06, -0.38), legs],
				[Vector3(0.08, 0.12, 0.08), Vector3(-0.9, 0.06, 0.38), legs],
				[Vector3(0.08, 0.12, 0.08), Vector3(0.9, 0.06, 0.38), legs],
			]
		Kind.ARMCHAIR:
			parts = [
				[Vector3(0.9, 0.25, 0.85), Vector3(0, 0.25, 0), accent],
				[Vector3(0.6, 0.15, 0.7), Vector3(0, 0.45, 0.05), main_color],
				[Vector3(0.9, 0.55, 0.2), Vector3(0, 0.62, -0.33), main_color],
				[Vector3(0.15, 0.35, 0.85), Vector3(-0.375, 0.55, 0), accent],
				[Vector3(0.15, 0.35, 0.85), Vector3(0.375, 0.55, 0), accent],
				[Vector3(0.07, 0.12, 0.07), Vector3(-0.4, 0.06, -0.36), legs],
				[Vector3(0.07, 0.12, 0.07), Vector3(0.4, 0.06, -0.36), legs],
				[Vector3(0.07, 0.12, 0.07), Vector3(-0.4, 0.06, 0.36), legs],
				[Vector3(0.07, 0.12, 0.07), Vector3(0.4, 0.06, 0.36), legs],
			]
		Kind.COFFEE_TABLE:
			parts = [
				[Vector3(1.1, 0.05, 0.6), Vector3(0, 0.42, 0), main_color],  # top
				[Vector3(1.0, 0.03, 0.5), Vector3(0, 0.15, 0), accent],  # shelf
				[Vector3(0.05, 0.4, 0.05), Vector3(-0.5, 0.2, -0.25), legs],
				[Vector3(0.05, 0.4, 0.05), Vector3(0.5, 0.2, -0.25), legs],
				[Vector3(0.05, 0.4, 0.05), Vector3(-0.5, 0.2, 0.25), legs],
				[Vector3(0.05, 0.4, 0.05), Vector3(0.5, 0.2, 0.25), legs],
			]
		Kind.CUSTOM:
			return

	var aabb := AABB()
	for i in parts.size():
		var size: Vector3 = parts[i][0]
		var centre: Vector3 = parts[i][1]
		var color: Color = parts[i][2]

		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = 0.85
		_materials.append(mat)

		var box := BoxMesh.new()
		box.size = size
		box.material = mat

		var mesh := MeshInstance3D.new()
		mesh.name = "Part%d" % i
		mesh.mesh = box
		mesh.position = centre
		mesh.add_to_group(GENERATED_GROUP)
		add_child(mesh)

		var part_box := AABB(centre - size * 0.5, size)
		aabb = part_box if i == 0 else aabb.merge(part_box)

	# One simple collision box around the whole piece is enough for grabbing.
	var shape := BoxShape3D.new()
	shape.size = aabb.size
	var col := CollisionShape3D.new()
	col.name = "Collision"
	col.shape = shape
	col.position = aabb.get_center()
	col.add_to_group(GENERATED_GROUP)
	add_child(col)
