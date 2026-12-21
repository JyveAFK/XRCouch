# XR Couch

A mixed-reality furniture app for **Meta Quest 3** and **Android phones**, made with **Godot 4.7**. It puts furniture in your real room through passthrough. You can move pieces around, change their fabric and colour, add more, and save the layout.

## What's inside

| Part | Version | Where |
| --- | --- | --- |
| Godot | 4.7.2 (Compatibility renderer) | — |
| [Godot XR Tools](https://github.com/GodotVR/godot-xr-tools) (controller hand models only) | 4.5.2 | `addons/godot-xr-tools` |
| [Godot OpenXR Vendors](https://github.com/GodotVR/godot_openxr_vendors) (Meta plugin) | 5.2.0 | `addons/godotopenxrvendors` |
| [PocketAR](https://github.com/doublesymmetry/pocketar) (ARCore, phone build only) | 0.0.2 | `addons/pocketar`, downloaded by `tools/get_pocketar.sh` |

[CODEMAP.md](CODEMAP.md) says what every file does and where to start for common jobs. The main ones are:

- `scenes/main.tscn` is the headset's main scene: XR origin, a pointer on each controller or hand, tracked hand meshes, the room and the menu.
- `scripts/main.gd` starts OpenXR and passthrough, and handles selection, adding pieces, saving and loading, online rooms, live sync and lining up the room.
- `scripts/hand_pointer.gd` draws the faint pointer ray and turns trigger, pinch, grip and grasp into select, move and tap.
- `scripts/menu_panel.gd` holds the floating menus: item, light, room and system.
- `scripts/room_scan.gd` and `scripts/room_surface.gd` make the empty room view from the headset's room scan.
- `scripts/web_materials.gd` downloads `materials.txt`, materials and textures, and caches them.
- `scripts/room_light.gd` is a placeable sun or omni light with its clickable ball.
- `scripts/furniture.gd` builds the 19 furniture types from simple shapes, and snaps sectional sofa pieces together. `scripts/fabric_library.gd` holds the fabrics and colours.
- `scripts/room_server.gd` talks to the room server in `server/`, for online rooms and live sync.
- `scenes/phone_main.tscn` and `scripts/phone_ar.gd` are the phone version. See [Android phone version](#android-phone-version).
- `export_presets.cfg` has a **Meta Quest** Android preset: Gradle build, OpenXR, Meta plugin, passthrough required, hand tracking optional, internet permission, arm64 only.

## Controls

Works with Touch controllers or with your hands.

| To do this | With controllers | With hands |
| --- | --- | --- |
| Select a piece or light | Point at it. It glows. Once selected, a blue arrow bobs above a piece, so its real fabric and colour stay visible. | Point at it. It glows. |
| Move it | Hold the **trigger** on it, or squeeze **grip**. Point at the floor where you want it. | Hold a **pinch** on it, or make a **fist**. |
| Turn it while moving | Twist your wrist, or push the thumbstick left or right. | Twist your wrist. |
| Open the item menu | Tap the **trigger** quickly while pointing at a piece. | Pinch quickly while pointing at a piece. |
| Open the room menu | Tap the trigger while pointing at empty space. | Pinch quickly while pointing at empty space. |
| Open the system menu | Tap the **gear** on the item, light or room menu, or press the left **menu** button. | Tap the gear. |
| Switch between the empty room and the real one | Press **B** or **Y**. | Use **Empty room** in the system menu. |
| Use a menu | Point and tap the trigger or the **A**/**X** button. Drag up or down, or use the thumbstick, to scroll. | Point and pinch. Pinch and drag to scroll. |

There are separate menus for a piece, a light, the room and app-wide settings. The item, light and room menus all have a **gear** button for the system menu.

**Item menu** (tap a piece):

- **Delete item**, which asks you to confirm first.
- **Fabric** (leather, cotton, linen, wool) and **Colour**, which change the piece straight away. On a downloaded material, the colour tints it. Pick White for no tint.
- **Load from web**: lists the materials on the material server and applies the one you pick. See [Web materials](#web-materials).

**Room menu** (tap on empty space):

- **Add furniture**, in groups. **Seating**: sofa, armchair, chair, bench, ottoman, stool, bar stool. **Sectional sofa**: middle (armless), corner, left end, right end (with an arm on that side, as you face the sofa) and ottoman. **Tables**: coffee table, dining table, round dining table, side table, round side table. **Storage**: credenza, bookshelf. The new piece appears on the floor in front of you.
- Sectional pieces snap together: move one up against another and it turns square to it and sits flush, with the backs (or fronts) in line. Build an L or U shape from a corner, middles and ends, and push an ottoman against a seat to make a chaise.
- **Add sun** adds a directional light, and **Add light** adds an omni (point) light. Each one shows as a small glowing ball, and the sun's ball has an arrow showing which way it shines.

**Light menu** (tap a light's ball):

- **Delete item**, which asks you to confirm first.
- **Shadows** on or off, **Brightness** (dim, normal, bright) and **Colour**.

Lights move like furniture, except they float rather than sit on the floor. Hold the trigger on the ball, and it stays at the end of your pointer. Push the thumbstick up or down to move it further or closer. Twist your wrist or push the thumbstick sideways to turn it, which changes the direction a sun shines. Shadows fall on the virtual furniture. They don't show on your real floor yet, because the Compatibility renderer can't draw "shadow only" surfaces over passthrough.

**System menu** (gear button):

- **Empty room** (headset only): shows your room without its furniture. **Scan the room again** redoes the scan. See [Empty room view](#empty-room-view).
- **Save room**: type a name on the on-panel keyboard and save. Every piece is stored with its type, fabric, colour, web material, position and rotation, and every light with its kind, position, direction, colour, brightness and shadow setting. Saving with a name that already exists replaces that room.
- **Load room**: lists saved rooms, newest first, with how many pieces they have and when they were saved. Pick one to replace what's in front of you. The last room you saved or loaded opens automatically the next time the app starts.
- **Online rooms**: rooms on the room server. **Save and upload this room** saves the current room and uploads it. Pick a room to download and load it. **Rooms from a share code** lists someone else's uploaded rooms, read-only; load one and save it to keep a copy. See [Online rooms and live sync](#online-rooms-and-live-sync).
- **Share and live sync**: this device's share code, **Share live**, **Watch someone live**, and **Line up on two marks**.
- **Show light balls**: a switch that hides the light balls once your lights are set up. Hidden lights still shine but can't be pointed at. The setting is remembered.
- **Material server**: type the web address that holds `materials.txt` on a small on-panel keyboard. It's remembered between sessions. **Default** goes back to the built-in address.
- **Room server**: the address of the room server, typed the same way. The default is `https://ssgtech.net/mobileSync/`.
- **Back** returns to the menu you came from.

On a phone, typing (room names, server addresses, share codes) uses the phone's own keyboard, and the menu moves up above it. In the headset the pages have their own on-panel keyboards.

## Empty room view

On the headset, you can hide everything in your real room and see a plain 3D copy of it instead: just the walls, floor, ceiling, doors and windows. Place your new furniture in it, then switch back to see it in the real room. Press **B** or **Y**, or use **Empty room** in the system menu.

- The copy comes from the headset's own room scan (Space Setup). If the room hasn't been scanned yet, the scan starts the first time you switch. After moving walls or changing rooms, use **Scan the room again**.
- The headset asks for permission to use spatial data. The empty room needs it.
- **You can't see real furniture in this view.** When you or a controller come within about 90 cm of a piece that's in the scan, its place shows in orange. Things that aren't in the scan, such as pets, people or a chair that has moved, don't show, so switch back before walking around.
- The scan stays on the headset, unless you turn on **Include room scan** when uploading a room. See [Rooms in Blender](#rooms-in-blender).
- Phones don't have this view.

## Web materials

Materials can be downloaded while the app runs, so nothing new has to go into the APK. The app downloads `materials.txt` from the material server and lists what's in it. When you pick one, the app downloads the material and its textures, caches them on the device, and applies them to the selected piece with **triplanar** mapping, so textures wrap the boxes without stretching.

The default server is `https://keybiscuit.com/mats/`. The [`web-materials/`](web-materials/) folder of this repository has sample materials in the same layout. To use your own server, copy the folder to any static web host, or for a quick test run `python3 -m http.server 8000` in it on your computer. Then set **Material server** to its address, such as `http://192.168.1.20:8000/`.

`materials.txt` has one material per line, as `Display name | path`. The path is relative to `materials.txt`, or a full URL, and can point to:

- **A Godot material `.tres`** (StandardMaterial3D, ORMMaterial3D or ShaderMaterial). Put its textures next to it. Texture paths in the `.tres` can be relative (`walnut_albedo.jpg`) or `res://` paths, in which case only the file name is used. PNG, JPG, WebP, BMP and TGA all work.
- **A single image**, which becomes the colour texture.

To make a `.tres`, create the material in the Godot editor and save it with **Save As… → .tres**. Then copy the `.tres` and its images into a folder on the server, and add a line to `materials.txt`. A `.tres` made by hand works too. See `web-materials/walnut/walnut.tres`.

## Online rooms and live sync

Rooms can be kept on a room server as well as on the device. The server is the .NET app in [`server/`](server/), with its database in SQL Server; [`server/README.md`](server/README.md) says how to set it up. Set its address in the gear menu under **Room server**.

Each device makes a secret key and a 5-character **share code** the first time it runs, and keeps both. The key is never shown; it's what lets the device upload its own rooms. The share code is on the **Share and live sync** page and doesn't change. Anyone with it can list and load that device's uploaded rooms and watch it live, but can't change anything.

### Rooms in Blender

The room server has a web page that shows your uploaded rooms in 3D and downloads them for Blender:

1. In the app, open **Online rooms** and tap **Save and upload this room**. To get your real walls, floor, ceiling, doors and windows as well, turn on **Include room scan** first (headset only), and stand in that room.
2. Open the room server's address in a browser, such as `https://ssgtech.net/mobileSync/`, and type your share code. Pick a room and use **Download for Blender**.
3. In Blender, use **File > Import > glTF 2.0** and pick the `.glb` file.

Sizes are in metres, each piece is one object, and lights and downloaded materials come along. The built-in fabrics keep their colour and shine but not their fine grain. Real furniture in the scan comes in as plain boxes in a group of its own, **Real furniture**.

**Include room scan** turns itself off after each upload. While a room has its scan on the server, anyone with your share code can see that room's floor plan. Upload the room again with the switch off to remove it. Only the room you're standing in is sent, not other rooms scanned on the headset, and live sync never includes the scan.

### Live sync

Turn on **Share live**, and whenever something in the room changes (a piece moves, turns, or gets a new fabric, colour or material; a light changes; something is added or deleted) the room is uploaded, at most twice a second. On the other device, open **Watch someone live**, type the code, and tap **Watch live**. The last code you typed is remembered: next time it's already filled in, and a **Watch ABCDE again** button connects in one tap. It checks for a newer version about once a second, and pieces glide to their new spot, so a piece being dragged looks like it's moving. While watching, nothing can be selected or changed. **Stop watching** leaves their room in place, to look at or save.

**Lining up**: room positions are relative to each device's room origin. If you're in different places, that's all you need. If you're in the same real room, see **Line up on two marks** below; another quick way is **Match their view**: while watching, hold your device right against theirs, facing the same way, keep both still for two seconds, and tap it. Your room moves so you see it from where their device is. Only the position across the floor and the facing direction are copied, not tilt. By default it copies height too (the floor ends up as far below your device as theirs is below theirs); turn off **Match height too** to keep your own floor height. Tap it again to fine-tune. Or use **Move the room by hand**: on the headset, hold the trigger and point across the floor to slide the whole room, push the thumbstick sideways to turn it around the spot you point at, and up or down to raise or lower it; on a phone, drag to slide it, twist two fingers to turn it, and slide two fingers up or down to raise or lower it. On a phone you can also do this any time without the menu: with nothing selected (tapping empty space clears the selection), drag empty floor to slide the room and use two fingers to turn, raise or lower it. Tap **Done** to keep it (the headset remembers it) or **Cancel** to put it back. For the easiest and most exact line-up, use **Line up on two marks**. Everyone picks the same two marks on the floor, at least a metre apart, such as two corners of a rug or two table legs, and agrees which is mark 1. Then each person taps mark 1 and then mark 2: on the headset, point at each mark and pull the trigger; on a phone, tap each mark on the floor once the floor shows its pattern. A numbered pin shows each mark for a few seconds. The room goes on mark 1, facing towards mark 2, so everyone who tapped the same marks in the same order sees it in the same place, wherever they stood and whichever way they faced. Marks further apart give a better line-up. The headset remembers its line-up; **Undo line-up** puts it back. On a phone, lining up also places the room, so it works before you've placed it.

## Android phone version

The same app runs on an ARCore phone as handheld AR: the camera shows your room, and the furniture stays where you put it as you walk around with the phone. Menus, materials, lights, and saved rooms work the same as on the headset.

**Needs:** an [ARCore-supported phone](https://developers.google.com/ar/devices) with Android 10 or newer, 64-bit, Vulkan, and Google Play Services for AR (the app asks to install it if it's missing).

**Getting started:** when the app opens, move the phone slowly over the floor until it shows a pattern, then tap the floor where the middle of the room should be. The room faces the way the phone points. Saved positions are measured from that spot, so to line up a room saved on the headset, tap where the middle of your Quest play area is and face the same way as the headset's forward direction. To put the room somewhere else, open the gear menu and choose **Place room again**.

| Do this | To |
| --- | --- |
| Tap a piece, or a light's ball | Select it and open its menu |
| Tap empty space | Open the room menu (add furniture, sun, light), or close the open menu |
| Drag a piece | Slide it across the floor |
| Drag a light's ball | Move it at its height |
| Twist two fingers | Turn the selected piece or light |
| Pinch or spread two fingers, with a light selected | Lower or raise the light |
| Gear button, top right | Save, load, share, material server, light balls |
| Back gesture | Close the menu, then leave the app |

Rooms are saved in the same format and place as on the headset (`/sdcard/Android/data/com.jyveafk.xrcouch/files/rooms/`), so you can copy a room file between them with `adb pull` and `adb push`.

**Get the phone APK:** every push to `main` and every pull request runs **Build Phone APK** in GitHub Actions, unless the commit message has `[skip ci]`. Download the `XRCouch-phone-debug-apk` artifact, unzip it, and install `XRCouchPhone.apk` with `adb install -r XRCouchPhone.apk`, or copy it to the phone and open it (allow installing from unknown sources when asked).

**How the phone build differs:** ARCore needs Godot's Mobile renderer (Vulkan) while the headset uses the Compatibility renderer with OpenXR, and Godot can't switch renderer per export preset. So the phone build runs `tools/get_pocketar.sh` and `tools/configure_phone.py`, which change `project.godot` to use `scenes/phone_main.tscn`, the Mobile renderer and no OpenXR, then exports the **Android Phone** preset. To build it in the editor yourself, do that in a separate copy of the project. `scripts/phone_ar.gd` holds the phone-only parts (camera, finding the floor, touch controls); on a computer it shows a plain 3D view so you can try the screens with the mouse.

## Getting saved rooms off the headset

Each room is a JSON file in the app's own storage under `rooms/`, named after the room (for example `living_room.json`). The app also tries to write a copy to `/sdcard/Android/data/com.jyveafk.xrcouch/files/rooms/`. With the headset connected over USB, either of these works:

```sh
adb pull /sdcard/Android/data/com.jyveafk.xrcouch/files/rooms/
adb shell run-as com.jyveafk.xrcouch cat files/rooms/living_room.json
```

A save made by an older version (`xrcouch_selections.json`) is turned into a room called "My room" the first time this version starts.

## Get the APK

Every push to `main` and every pull request runs **Build Quest APK** in GitHub Actions, unless the commit message has `[skip ci]`. Open the run on the repository's **Actions** tab and download the `XRCouch-debug-apk` artifact. It is a zip that holds `XRCouch.apk`.

## Sideload to the Quest 3

1. Turn on developer mode: in the **Meta Horizon** phone app, go to **Devices → your headset → Headset settings → Developer mode** and turn it on. (You need a Meta developer account, which is free.)
2. Connect the headset to your computer with a USB-C cable. In the headset, choose **Allow** on the USB debugging prompt.
3. Install it with one of these:
   - **Meta Quest Developer Hub** or **SideQuest**: drag `XRCouch.apk` onto the window.
   - **adb**: `adb install -r XRCouch.apk`
4. In the headset, open the **Library**, filter by **Unknown sources**, and start **XR Couch**.

If an install fails with a signature error, uninstall the old copy first (`adb uninstall com.jyveafk.xrcouch`).

## Build it yourself in the Godot editor

1. Install Godot 4.7.2 and its export templates (**Editor → Manage Export Templates**).
2. Install Android Studio or the Android command-line tools with JDK 17, then set the SDK and Java paths in **Editor Settings → Export → Android**.
3. Open the project, then **Project → Install Android Build Template**.
4. With the headset connected over USB, click the Android one-click deploy button in the top right, or use **Project → Export → Meta Quest → Export Project**.
