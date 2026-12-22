extends SceneTree
## Writes the furniture shapes and colours the room server's web page draws rooms with, so
## they're only defined once, in the app. Run it after changing furniture, fabrics, colours
## or lights (open the project in the editor once first, or run with --import):
##   godot --headless --path . -s tools/export_shapes.gd

const OUT := "res://server/XRCouch.Server/wwwroot/shapes.json"


func _init() -> void:
	# Loaded by path, since class names aren't ready this early.
	var furniture: GDScript = load("res://scripts/furniture.gd")
	var fabrics: GDScript = load("res://scripts/fabric_library.gd")
	var lights: GDScript = load("res://scripts/room_light.gd")

	var types := {}
	for type in furniture.TYPES:
		var parts := []
		for part in furniture._parts(type):
			parts.append({"shape": part[0], "size": _numbers(part[1]), "at": _numbers(part[2]), "main": part[3]})
		types[type] = {"label": furniture.type_label(type), "parts": parts}
	var roughness := {}
	for fabric in fabrics.FABRICS:
		roughness[fabric] = snappedf(fabrics.make_material(fabric, "White").roughness, 0.001)

	var file := FileAccess.open(OUT, FileAccess.WRITE)
	if file == null:
		printerr("Couldn't write ", OUT)
		quit(1)
		return
	file.store_string(JSON.stringify({
		"types": types,
		"colors": _hex(fabrics.COLORS),
		"roughness": roughness,
		"wood": {"color": fabrics.WOOD_COLOR.to_html(false), "roughness": snappedf(fabrics.make_wood_material().roughness, 0.001)},
		"lights": {"colors": _hex(lights.COLORS), "brightness": lights.BRIGHTNESS, "sun_pitch_degrees": lights.SUN_PITCH_DEG},
	}, "\t") + "\n")
	file.close()
	print("Wrote ", OUT)
	quit()


static func _numbers(v: Vector3) -> Array:
	return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)]


static func _hex(colors: Dictionary) -> Dictionary:
	var out := {}
	for key in colors:
		out[key] = (colors[key] as Color).to_html(false)
	return out
