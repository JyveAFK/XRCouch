class_name RoomServer
extends Node
## Talks to the XR Couch room server (server/ in this repository).
##
## Each device has a secret key, made once and kept in the settings file, and a public
## 5-character share code. The key is needed to upload rooms or share live; the share
## code lets anyone read that device's rooms and watch its live session, but not change them.
##
## Every call returns a Dictionary with ok (bool), and either the data or error (text).

const TIMEOUT_S := 15.0
const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

var base_url := ""
var device_key := ""
var share_code := ""
var registered := false  # The server knows this device's key (this run of the app).

## Emitted when the server gives this device a different share code (only if the one it
## made up was already taken).
signal share_code_changed(code: String)


static func new_key() -> String:
	return Crypto.new().generate_random_bytes(32).hex_encode()


static func new_share_code() -> String:
	var bytes := Crypto.new().generate_random_bytes(5)
	var code := ""
	for b in bytes:
		code += CODE_CHARS[b % CODE_CHARS.length()]
	return code


static func clean_code(text: String) -> String:
	var code := text.strip_edges().to_upper()
	if code.length() != 5:
		return ""
	for c in code:
		if not CODE_CHARS.contains(c):
			return ""
	return code


func is_configured() -> bool:
	return not base_url.is_empty()


## Tells the server about this device. Safe to call again; only the first call does anything.
func ensure_registered() -> Dictionary:
	if registered:
		return {"ok": true}
	var res := await _call(HTTPClient.METHOD_POST, "devices/register", {"shareCode": share_code}, true)
	if not res.ok:
		return res
	var code := str(res.data.get("shareCode", ""))
	if not code.is_empty() and code != share_code:
		share_code = code
		share_code_changed.emit(code)
	registered = true
	return {"ok": true}


## Your rooms on the server: {ok, rooms: [{id, name, pieces, lights, updatedAt}]}
func list_rooms() -> Dictionary:
	var reg := await ensure_registered()
	if not reg.ok:
		return reg
	return _rooms_result(await _call(HTTPClient.METHOD_GET, "rooms", null, true))


func upload_room(id: String, room_json: String) -> Dictionary:
	var reg := await ensure_registered()
	if not reg.ok:
		return reg
	return await _call(HTTPClient.METHOD_PUT, "rooms/" + id.uri_encode(), room_json, true)


## {ok, room: Dictionary}
func download_room(id: String) -> Dictionary:
	var reg := await ensure_registered()
	if not reg.ok:
		return reg
	return _room_result(await _call(HTTPClient.METHOD_GET, "rooms/" + id.uri_encode(), null, true))


func list_shared_rooms(code: String) -> Dictionary:
	return _rooms_result(await _call(HTTPClient.METHOD_GET, "shared/%s/rooms" % code, null, false))


func download_shared_room(code: String, id: String) -> Dictionary:
	return _room_result(await _call(HTTPClient.METHOD_GET, "shared/%s/rooms/%s" % [code, id.uri_encode()], null, false))


## Uploads the live room. {ok, data: {version}}
func sync_push(room_json: String) -> Dictionary:
	var reg := await ensure_registered()
	if not reg.ok:
		return reg
	return await _call(HTTPClient.METHOD_PUT, "sync", room_json, true)


func sync_stop() -> Dictionary:
	if not registered:
		return {"ok": true}
	return await _call(HTTPClient.METHOD_DELETE, "sync", null, true)


## {ok, changed: false} when there's nothing newer than after, otherwise
## {ok, changed: true, version, active, name, room}.
func sync_poll(code: String, after: int) -> Dictionary:
	var res := await _call(HTTPClient.METHOD_GET, "sync/%s?after=%d" % [code, after], null, false)
	if not res.ok:
		return res
	if res.code == 204:
		return {"ok": true, "changed": false}
	var d: Dictionary = res.data
	return {
		"ok": true,
		"changed": true,
		"version": int(d.get("version", after)),
		"active": bool(d.get("active", false)),
		"name": str(d.get("name", "")),
		"room": d.get("room") if typeof(d.get("room")) == TYPE_DICTIONARY else {},
	}


func _rooms_result(res: Dictionary) -> Dictionary:
	if not res.ok:
		return res
	var rooms = res.data.get("rooms", [])
	return {"ok": true, "rooms": rooms if typeof(rooms) == TYPE_ARRAY else []}


func _room_result(res: Dictionary) -> Dictionary:
	if not res.ok:
		return res
	if typeof(res.data.get("pieces")) != TYPE_ARRAY:
		return {"ok": false, "error": "The server sent something that isn't a room."}
	return {"ok": true, "room": res.data}


## body is null, a String (sent as is) or anything JSON.stringify takes.
## Returns {ok, code, data: Dictionary} or {ok: false, error}.
func _call(method: int, path: String, body, with_key: bool) -> Dictionary:
	if base_url.is_empty():
		return {"ok": false, "error": "No room server is set. Set one in the gear menu."}
	var url := base_url.trim_suffix("/") + "/api/" + path
	var headers := PackedStringArray(["Accept: application/json"])
	var text := ""
	if body != null:
		text = body if typeof(body) == TYPE_STRING else JSON.stringify(body)
		headers.append("Content-Type: application/json")
	if with_key:
		headers.append("X-Device-Key: " + device_key)

	var req := HTTPRequest.new()
	req.timeout = TIMEOUT_S
	add_child(req)
	var err := req.request(url, headers, method, text)
	if err != OK:
		req.queue_free()
		return {"ok": false, "error": "Couldn't start the request (%s)." % error_string(err)}
	var result: Array = await req.request_completed
	req.queue_free()

	var status: int = result[0]
	var code: int = result[1]
	var raw: PackedByteArray = result[3]
	if status != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "error": "Network error (%s) for %s" % [WebMaterials._result_text(status), base_url]}
	var data = {}
	if not raw.is_empty():
		var parsed = JSON.parse_string(raw.get_string_from_utf8())
		if typeof(parsed) == TYPE_DICTIONARY:
			data = parsed
	if code >= 400:
		var msg := str(data.get("error", "")) if typeof(data) == TYPE_DICTIONARY else ""
		if code == 401:
			registered = false
		return {"ok": false, "code": code, "error": msg if not msg.is_empty() else "The server said %d." % code}
	return {"ok": true, "code": code, "data": data}
