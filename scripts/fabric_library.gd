class_name FabricLibrary
extends RefCounted
## The fabrics and colours that the menu offers, and the materials made from them.

const FABRICS: Array[String] = ["leather", "cotton", "linen", "wool"]

const COLORS := {
	"Charcoal": Color(0.18, 0.18, 0.2),
	"Graphite": Color(0.33, 0.34, 0.36),
	"Dove grey": Color(0.62, 0.63, 0.64),
	"Stone": Color(0.72, 0.68, 0.6),
	"Cream": Color(0.93, 0.89, 0.8),
	"Sand": Color(0.82, 0.72, 0.55),
	"Caramel": Color(0.72, 0.45, 0.22),
	"Cognac": Color(0.55, 0.27, 0.12),
	"Terracotta": Color(0.76, 0.38, 0.27),
	"Mustard": Color(0.85, 0.65, 0.18),
	"Sage": Color(0.55, 0.65, 0.5),
	"Forest": Color(0.16, 0.33, 0.24),
	"Dusty blue": Color(0.45, 0.58, 0.7),
	"Navy": Color(0.14, 0.2, 0.36),
	"Blush": Color(0.88, 0.66, 0.66),
	"Burgundy": Color(0.45, 0.1, 0.15),
	"Black": Color(0.06, 0.06, 0.07),
	"White": Color(1, 1, 1),
}

const WOOD_COLOR := Color(0.25, 0.17, 0.11)

static var _normal_maps := {}


static func fabric_label(fabric: String) -> String:
	return fabric.capitalize()


static func color_of(color_name: String) -> Color:
	return COLORS.get(color_name, COLORS["Stone"])


## A new material for one piece, so highlighting one piece doesn't light up others.
static func make_material(fabric: String, color_name: String) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color_of(color_name)
	mat.uv1_triplanar = true
	mat.normal_enabled = true
	mat.normal_texture = _normal_map(fabric)
	match fabric:
		"leather":
			mat.roughness = 0.42
			mat.metallic_specular = 0.65
			mat.normal_scale = 0.5
			mat.uv1_scale = Vector3(3, 3, 3)
		"cotton":
			mat.roughness = 0.92
			mat.metallic_specular = 0.3
			mat.normal_scale = 0.35
			mat.uv1_scale = Vector3(8, 8, 8)
		"linen":
			mat.roughness = 0.85
			mat.metallic_specular = 0.35
			mat.normal_scale = 0.7
			mat.uv1_scale = Vector3(6, 6, 6)
		_:  # wool
			mat.roughness = 1.0
			mat.metallic_specular = 0.2
			mat.normal_scale = 1.0
			mat.uv1_scale = Vector3(4, 4, 4)
	return mat


static func make_wood_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = WOOD_COLOR
	mat.roughness = 0.7
	return mat


static func _normal_map(fabric: String) -> Texture2D:
	if _normal_maps.has(fabric):
		return _normal_maps[fabric]

	var noise := FastNoiseLite.new()
	match fabric:
		"leather":
			# Pebbled grain.
			noise.noise_type = FastNoiseLite.TYPE_CELLULAR
			noise.frequency = 0.08
			noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
		"cotton":
			# Fine, even weave.
			noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
			noise.frequency = 0.25
		"linen":
			# Slubby, uneven threads.
			noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			noise.frequency = 0.12
			noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
			noise.fractal_octaves = 3
		_:
			# Soft, chunky wool.
			noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			noise.frequency = 0.05
			noise.fractal_octaves = 4

	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.as_normal_map = true
	tex.bump_strength = 6.0
	tex.noise = noise
	_normal_maps[fabric] = tex
	return tex
