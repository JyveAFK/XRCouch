class_name RoomLight
extends StaticBody3D
## A light you can place in the room: a "sun" (directional) or a "light" (omni).
##
## It shows as a small glowing ball you can point at, move and tap like furniture.
## The sun's ball also has an arrow showing which way the light shines.

const KINDS: Array[String] = ["sun", "light"]
const SUN_PITCH_DEG := -50.0
const OMNI_RANGE := 6.0
const BALL_RADIUS := 0.08

const COLORS := {
	"Warm white": Color(1.0, 0.88, 0.72),
	"Neutral white": Color(1.0, 0.97, 0.92),
	"Daylight": Color(0.9, 0.95, 1.0),
	"Candle": Color(1.0, 0.7, 0.4),
	"Sunset": Color(1.0, 0.55, 0.3),
	"Rose": Color(1.0, 0.6, 0.7),
	"Lavender": Color(0.75, 0.65, 1.0),
	"Sky blue": Color(0.55, 0.75, 1.0),
	"Mint": Color(0.6, 1.0, 0.8),
	"Lime": Color(0.75, 1.0, 0.4),
	"Red": Color(1.0, 0.25, 0.2),
	"Blue": Color(0.25, 0.35, 1.0),
}

const BRIGHTNESS := {"Dim": 0.5, "Normal": 1.0, "Bright": 2.0}

static var gizmos_visible := true

var kind := "light"
var uid := ""  # See Furniture.uid.
var color_name := "Warm white"
var brightness := "Normal"
var shadows := false

var _light: Light3D
var _gizmo: Node3D
var _ball_mat: StandardMaterial3D
var _hovered := false
var _selected := false


static func create(p_kind: String) -> RoomLight:
	var l := RoomLight.new()
	l.kind = p_kind if p_kind in KINDS else "light"
	l.name = "Sun" if l.kind == "sun" else "Light"
	l.uid = Furniture.new_uid()
	return l


static func kind_label(p_kind: String) -> String:
	return "Sun" if p_kind == "sun" else "Light"


func _ready() -> void:
	collision_mask = 0
	add_to_group(&"room_lights")
	_build()
	apply_gizmo_visibility()


func set_color(p_color_name: String) -> void:
	color_name = p_color_name if COLORS.has(p_color_name) else "Warm white"
	_apply()


func set_brightness(p_brightness: String) -> void:
	brightness = p_brightness if BRIGHTNESS.has(p_brightness) else "Normal"
	_apply()


func set_shadows(on: bool) -> void:
	shadows = on
	_apply()


func set_hovered(on: bool) -> void:
	_hovered = on
	_apply()


func set_selected(on: bool) -> void:
	_selected = on
	_apply()


## Lights move freely in 3D, like on the end of a pole, instead of sliding on the floor.
func moves_freely() -> bool:
	return true


func label() -> String:
	return kind_label(kind)


## Shows or hides the ball. Hidden balls can't be pointed at either.
func apply_gizmo_visibility() -> void:
	if _gizmo:
		_gizmo.visible = gizmos_visible
	collision_layer = Furniture.LAYER if gizmos_visible else 0


func to_dict() -> Dictionary:
	return {
		"uid": uid,
		"kind": kind,
		"position": [snappedf(position.x, 0.001), snappedf(position.y, 0.001), snappedf(position.z, 0.001)],
		"rotation_y_degrees": snappedf(rad_to_deg(rotation.y), 0.1),
		"color": color_name,
		"brightness": brightness,
		"shadows": shadows,
	}


func _build() -> void:
	_gizmo = Node3D.new()
	_gizmo.name = "Gizmo"
	add_child(_gizmo)

	_ball_mat = StandardMaterial3D.new()
	_ball_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var ball := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = BALL_RADIUS
	sphere.height = BALL_RADIUS * 2.0
	ball.mesh = sphere
	ball.material_override = _ball_mat
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gizmo.add_child(ball)

	var col := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = BALL_RADIUS * 1.6  # A little bigger than it looks, so it's easy to hit.
	col.shape = shape
	add_child(col)

	if kind == "sun":
		# Tilt down so the sun lights the floor at an angle; turning it changes the direction.
		var aim := Node3D.new()
		aim.rotation_degrees.x = SUN_PITCH_DEG
		add_child(aim)
		var sun := DirectionalLight3D.new()
		sun.directional_shadow_max_distance = 15.0
		aim.add_child(sun)
		_light = sun

		var arrow_aim := Node3D.new()
		arrow_aim.rotation_degrees.x = SUN_PITCH_DEG
		_gizmo.add_child(arrow_aim)
		var shaft := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.012
		cyl.bottom_radius = 0.012
		cyl.height = 0.22
		shaft.mesh = cyl
		shaft.material_override = _ball_mat
		shaft.rotation_degrees.x = -90.0
		shaft.position = Vector3(0, 0, -0.11 - BALL_RADIUS)
		shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arrow_aim.add_child(shaft)
		var head := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 0.035
		cone.height = 0.07
		head.mesh = cone
		head.material_override = _ball_mat
		head.rotation_degrees.x = -90.0
		head.position = Vector3(0, 0, -0.255 - BALL_RADIUS)
		head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arrow_aim.add_child(head)
	else:
		var omni := OmniLight3D.new()
		omni.omni_range = OMNI_RANGE
		omni.omni_attenuation = 1.0
		omni.shadow_bias = 0.05
		add_child(omni)
		_light = omni

	_apply()


func _apply() -> void:
	if not _light:
		return
	var c: Color = COLORS.get(color_name, COLORS["Warm white"])
	_light.light_color = c
	_light.shadow_enabled = shadows
	var base := 1.0 if kind == "sun" else 1.5
	_light.light_energy = base * BRIGHTNESS.get(brightness, 1.0)

	var ball_color := c
	if _selected:
		ball_color = c.lerp(Color(0.6, 0.75, 1.0), 0.5)
	elif _hovered:
		ball_color = c.lerp(Color.WHITE, 0.4)
	_ball_mat.albedo_color = ball_color
