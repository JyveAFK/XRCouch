# Code map

Where things live in XR Couch, so you can go straight to the right file. For what the app does and how to build it, see [README.md](README.md). For the room server's setup and API, see [server/README.md](server/README.md).

## How it fits together

- One Godot project makes two apps. Quest runs `scenes/main.tscn`; Android phones run `scenes/phone_main.tscn`. Both use `scripts/main.gd` and the same menus, furniture, lights and saving.
- `main.gd` is the hub. Input scripts and the menu send it signals, and it changes the furniture and lights under the `Room` node. Saved positions are relative to `Room`, with the floor at y = 0.
- Input comes from `hand_pointer.gd` (one per hand) on Quest or `phone_ar.gd` on phones. Both offer the same signals (`tapped`, `grab_started`, `menu_button_pressed`), `forget()` and `adjust_room`, so `main.gd` treats them alike.
- A room is one JSON dictionary, used for local saves, online rooms and live sync alike. The server stores it as is.

## App scripts (`scripts/`)

| File | What it does | Connects to |
| --- | --- | --- |
| `main.gd` | Starts OpenXR and passthrough, and handles selection, adding and deleting, settings, saving and loading, online rooms, live sync and lining up the room. | Everything below |
| `hand_pointer.gd` (`HandPointer`) | Quest input: pointer ray, tap, grab, move, turn, and moving the whole room. | `MenuPanel`, `Furniture`, `RoomLight` |
| `phone_ar.gd` | Phone input: ARCore camera, placing the room on the floor, taking the two floor marks for lining up, touch gestures, status text and gear button. Shows a plain 3D preview on a computer. Reaches PocketAR by name, so it runs without the addon. | `main.gd`, `MenuPanel`, `Furniture`, `RoomLight`, `HandPointer` (room turning) |
| `menu_panel.gd` (`MenuPanel`) | Builds every menu page and on-panel keyboard in code. It emits signals and leaves the work to `main.gd`. `screen_mode` draws it flat for phones. | Option lists in `Furniture`, `FabricLibrary`, `RoomLight`, `RoomServer` |
| `room_scan.gd` (`RoomScan`) | Empty room view (Quest): reads the headset's room scan, asks for the permission or a new scan, and shows or hides the result. `capture()` reads the current room for an upload. Reaches the OpenXR Vendors classes by name, so phone builds run without them. | `RoomSurface`, `main.gd` |
| `room_surface.gd` (`RoomSurface`) | One scanned part of the empty room: draws a wall, floor, ceiling, door or window, or outlines real furniture when you get close. `to_dict()` is its uploaded form. | `RoomScan` |
| `furniture.gd` (`Furniture`) | One piece: its type list and menu groups, shapes, look, selection arrow, sectional snapping and saved form. `locked` stops selection while watching. | `FabricLibrary` |
| `fabric_library.gd` (`FabricLibrary`) | Built-in fabrics, colours and the materials made from them. | Nothing |
| `room_light.gd` (`RoomLight`) | A placed sun or omni light, its ball, colours, brightness and saved form. | `Furniture` (physics layer, ids) |
| `web_materials.gd` (`WebMaterials`) | Downloads and caches `materials.txt`, `.tres` materials and textures. | Material server |
| `room_server.gd` (`RoomServer`) | Client for the room server: registering, online rooms, live sync, share codes. | `server/`, `WebMaterials` (error text) |

## Room server (`server/`)

ASP.NET Core app in `server/XRCouch.Server/`:

- `Program.cs`: startup, every API endpoint, device key checks and room validation.
- `SyncCache.cs`: keeps the latest live rooms in memory to answer polls.
- `Data/Entities.cs`, `Data/RoomDb.cs`: the tables and their Entity Framework mapping.
- `Data/ShareCodes.cs`: share codes and key hashing. Its alphabet must match `CODE_CHARS` in `room_server.gd`.
- `wwwroot/`: the web page that shows rooms and downloads them for Blender. `app.js` is the page, `room.js` builds a room in three.js and makes the `.glb`, and `lib/three/` is third-party, don't edit. `shapes.json` is written by `tools/export_shapes.gd`.
- `appsettings.json`: settings. `server/sql/sqlserver.sql` creates the SQL Server tables and must match `RoomDb.cs`.

## Project, build and samples

- `project.godot`: Quest settings, default server addresses (`[xrcouch]`) and physics layer names. `openxr_action_map.tres` maps controller and hand input.
- `export_presets.cfg`: the **Meta Quest** and **Android Phone** presets.
- `tools/export_shapes.gd` writes the web page's `shapes.json` from the app's furniture, fabrics and light colours.
- `tools/get_pocketar.sh` downloads the ARCore addon; `tools/configure_phone.py` rewrites `project.godot` for the phone build.
- `.github/workflows/`: `build-quest-apk.yml`, `build-phone-apk.yml` and `build-server.yml`.
- `web-materials/`: sample material server content, listed in `materials.txt`.
- `ui/gear.svg`: the gear icon.
- `addons/`: third-party, don't edit. XR Tools supplies only the controller hand models.

## Reusing parts in another Godot project

- `fabric_library.gd` and `web_materials.gd` each work alone. For `WebMaterials`, add the node and set `base_url`.
- `furniture.gd` needs `fabric_library.gd`. `room_light.gd` needs both of those.
- `room_server.gd` needs `web_materials.gd`, a running room server, and `base_url`, `device_key` and `share_code` set.
- `menu_panel.gd` needs all five scripts above and `ui/gear.svg`. `hand_pointer.gd` needs the menu and everything it needs.

## Where to start for common jobs

| Job | Start in |
| --- | --- |
| Add a furniture type | `furniture.gd`: `TYPES`, `GROUPS`, `DEFAULT_COLORS` and `_parts()`; the menu picks it up. Then run `tools/export_shapes.gd` for the web page |
| Add a fabric or colour | `fabric_library.gd` (furniture) or `room_light.gd` (light colours), then run `tools/export_shapes.gd` |
| Change the web page or the Blender file | `server/XRCouch.Server/wwwroot/`: `app.js` (page), `room.js` (room and `.glb`) |
| Add a menu page or button | `menu_panel.gd` for the page and signal, then connect the signal in `main.gd` `_ready()` |
| Change pointing, grabbing or gestures | `hand_pointer.gd` (Quest) and `phone_ar.gd` (phone) |
| Change the empty room view | `room_surface.gd` (how it looks), `room_scan.gd` (scanning and switching) |
| Save something new about a piece or light | `to_dict()` in `furniture.gd` or `room_light.gd`, then `_fill_room()` and `_apply_live()` in `main.gd`, and `room.js` if Blender needs it |
| Change live sync or online rooms | `main.gd` (room server and live sync sections), `room_server.gd`, `Program.cs` |
| Change a database column | `Entities.cs`, `RoomDb.cs` and `sqlserver.sql` together |
| Change default server addresses | `project.godot`, `[xrcouch]` |
| Fix a phone-only build problem | `configure_phone.py`, `build-phone-apk.yml` |
