class_name WebMaterials
extends Node
## Downloads materials listed in a materials.txt on a web server.
##
## materials.txt has one entry per line, "Display name | path", where path is relative
## to materials.txt (or a full URL) and points to either a Godot material .tres or a
## single image. A .tres can reference its textures by a path relative to itself; a
## res:// path is treated as "the file with that name next to the .tres".
##
## Everything is cached under user://web_materials/ so saved rooms still load offline.
## Textures are loaded with Image.load_from_file, because downloaded images aren't
## imported resources, then set on the material by property name.

const LIST_FILE := "materials.txt"
const CACHE_ROOT := "user://web_materials"
const IMAGE_EXTS: Array[String] = ["png", "jpg", "jpeg", "webp", "bmp", "tga"]
const TIMEOUT_S := 20.0

var base_url := ""


## Returns {ok, entries: [{name, path}], error}.
func fetch_list() -> Dictionary:
	if base_url.is_empty():
		return {"ok": false, "error": "No material server is set."}
	var res := await _fetch(_url_for(LIST_FILE), "", false)
	if not res.ok:
		return res
	var entries := []
	for raw_line in (res.body as PackedByteArray).get_string_from_utf8().split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var name := ""
		var path := line
		if "|" in line:
			name = line.get_slice("|", 0).strip_edges()
			path = line.get_slice("|", 1).strip_edges()
		if name.is_empty():
			name = path.get_file().get_basename().capitalize()
		entries.append({"name": name, "path": path})
	if entries.is_empty():
		return {"ok": false, "error": "materials.txt has no materials in it."}
	return {"ok": true, "entries": entries}


## Returns {ok, material: Material, error}. With use_cache, files already
## downloaded are used without going to the network. server is where the path is
## relative to; leave it empty for base_url. Several can be fetched at once.
func fetch_material(path: String, use_cache := false, server := "") -> Dictionary:
	var url := _url_for(path, server)
	var cache_path := _cache_path_for(url)
	var res := await _fetch(url, cache_path, use_cache)
	if not res.ok:
		return res

	if path.get_extension().to_lower() in IMAGE_EXTS:
		var tex := _load_texture(cache_path)
		if tex == null:
			return {"ok": false, "error": "Couldn't read the image %s." % path.get_file()}
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = tex
		mat.roughness = 0.8
		mat.uv1_triplanar = true
		return {"ok": true, "material": mat}

	return await _build_from_tres((res.body as PackedByteArray).get_string_from_utf8(), url, cache_path, use_cache)


func _build_from_tres(text: String, url: String, cache_path: String, use_cache: bool) -> Dictionary:
	var base_dir_url := url.get_base_dir()
	var ext_re := RegEx.create_from_string("^\\[ext_resource\\s+([^\\]]*)\\]\\s*$")
	var attr_re := RegEx.create_from_string("(\\w+)=\"([^\"]*)\"")
	var prop_re := RegEx.create_from_string("^([\\w/]+)\\s*=\\s*ExtResource\\(\\s*\"([^\"]+)\"\\s*\\)\\s*$")
	var uid_re := RegEx.create_from_string("\\s+uid=\"[^\"]*\"")

	var textures := {}  # ext id -> Texture2D
	var tex_props := {}  # property -> ext id
	var out_lines: PackedStringArray = []

	for src_line in text.split("\n"):
		var line := src_line
		var m := ext_re.search(line.strip_edges())
		if m:
			var attrs := {}
			for a in attr_re.search_all(m.get_string(1)):
				attrs[a.get_string(1)] = a.get_string(2)
			var ref: String = attrs.get("path", "")
			var id: String = attrs.get("id", "")
			if ref.begins_with("res://"):
				ref = ref.get_file()
			var ref_url := ref if ref.contains("://") else base_dir_url.path_join(ref)
			var ref_cache := _cache_path_for(ref_url)
			var got := await _fetch(ref_url, ref_cache, use_cache)
			if not got.ok:
				return {"ok": false, "error": "Couldn't download %s: %s" % [ref.get_file(), got.error]}
			if ref.get_extension().to_lower() in IMAGE_EXTS:
				var tex := _load_texture(ref_cache)
				if tex == null:
					return {"ok": false, "error": "Couldn't read the image %s." % ref.get_file()}
				textures[id] = tex
				continue  # The texture is set in code below, so drop the line.
			# Anything else (a .gdshader, say) is loaded from the cache copy.
			line = uid_re.sub(line, "", true)
			line = line.replace("path=\"%s\"" % attrs.get("path", ""), "path=\"%s\"" % ref_cache)
			out_lines.append(line)
			continue

		var p := prop_re.search(line.strip_edges())
		if p and textures.has(p.get_string(2)):
			tex_props[p.get_string(1)] = p.get_string(2)
			continue
		if line.begins_with("[gd_resource"):
			line = uid_re.sub(line, "", true)
		out_lines.append(line)

	var local_tres := cache_path.get_basename() + ".runtime.tres"
	var f := FileAccess.open(local_tres, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "Couldn't write to the cache."}
	f.store_string("\n".join(out_lines))
	f.close()

	var mat := ResourceLoader.load(local_tres, "", ResourceLoader.CACHE_MODE_IGNORE) as Material
	if mat == null:
		return {"ok": false, "error": "%s isn't a material Godot can load." % url.get_file()}
	for prop in tex_props:
		mat.set(prop, textures[tex_props[prop]])
	if mat is BaseMaterial3D:
		(mat as BaseMaterial3D).uv1_triplanar = true
	return {"ok": true, "material": mat}


func _url_for(path: String, server := "") -> String:
	if path.contains("://"):
		return path
	var base := base_url if server.is_empty() else server
	return base.trim_suffix("/") + "/" + path.trim_prefix("/")


func _cache_path_for(url: String) -> String:
	# One folder per server, then the URL path, so names from different servers don't clash.
	var no_scheme := url.get_slice("://", 1)
	var host := no_scheme.get_slice("/", 0)
	var rest := no_scheme.substr(host.length()).trim_prefix("/").uri_decode()
	rest = rest.replace("..", "_")
	return CACHE_ROOT.path_join(host.md5_text().substr(0, 10)).path_join(rest)


func _fetch(url: String, cache_path: String, use_cache: bool) -> Dictionary:
	if use_cache and not cache_path.is_empty() and FileAccess.file_exists(cache_path):
		return {"ok": true, "body": FileAccess.get_file_as_bytes(cache_path)}

	var req := HTTPRequest.new()
	req.timeout = TIMEOUT_S
	add_child(req)
	var err := req.request(url)
	if err != OK:
		req.queue_free()
		return {"ok": false, "error": "Couldn't start the download (%s)." % error_string(err)}
	var result: Array = await req.request_completed
	req.queue_free()

	var status: int = result[0]
	var code: int = result[1]
	var body: PackedByteArray = result[3]
	if status != HTTPRequest.RESULT_SUCCESS:
		# Fall back to an older copy if we have one.
		if not cache_path.is_empty() and FileAccess.file_exists(cache_path):
			return {"ok": true, "body": FileAccess.get_file_as_bytes(cache_path)}
		return {"ok": false, "error": "Network error (%s) for %s" % [_result_text(status), url]}
	if code >= 400:
		return {"ok": false, "error": "The server said %d for %s" % [code, url]}

	if not cache_path.is_empty():
		DirAccess.make_dir_recursive_absolute(cache_path.get_base_dir())
		var f := FileAccess.open(cache_path, FileAccess.WRITE)
		if f:
			f.store_buffer(body)
			f.close()
	return {"ok": true, "body": body}


func _load_texture(path: String) -> Texture2D:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _result_text(status: int) -> String:
	match status:
		HTTPRequest.RESULT_CANT_RESOLVE: return "can't find the server"
		HTTPRequest.RESULT_CANT_CONNECT: return "can't connect"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR: return "secure connection failed"
		HTTPRequest.RESULT_TIMEOUT: return "timed out"
		HTTPRequest.RESULT_NO_RESPONSE: return "no response"
	return "code %d" % status
