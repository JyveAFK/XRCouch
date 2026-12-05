# XR Couch

A mixed-reality furniture app for **Meta Quest 3**, made with **Godot 4.7**. It puts furniture in your real room through passthrough. You can move pieces around, change their fabric and colour, add more, and save the layout.

## What's inside

| Part | Version | Where |
| --- | --- | --- |
| Godot | 4.7.2 (Compatibility renderer) | — |
| [Godot XR Tools](https://github.com/GodotVR/godot-xr-tools) (controller hand models only) | 4.5.2 | `addons/godot-xr-tools` |
| [Godot OpenXR Vendors](https://github.com/GodotVR/godot_openxr_vendors) (Meta plugin) | 5.2.0 | `addons/godotopenxrvendors` |

- `scenes/main.tscn` is the main scene: XR origin, a pointer on each controller or hand, tracked hand meshes, the room and the menu.
- `scripts/main.gd` starts OpenXR and passthrough, and handles selection, adding pieces, and saving and loading.
- `scripts/hand_pointer.gd` draws the faint pointer ray and turns trigger, pinch, grip and grasp into select, move and tap.
- `scripts/menu_panel.gd` is the floating, scrollable menu.
- `scripts/furniture.gd` builds the nine furniture types from simple shapes. `scripts/fabric_library.gd` holds the fabrics and colours.
- `export_presets.cfg` has a **Meta Quest** Android preset: Gradle build, OpenXR, Meta plugin, passthrough required, hand tracking optional, arm64 only.

## Controls

Works with Touch controllers or with your hands.

| To do this | With controllers | With hands |
| --- | --- | --- |
| Select a piece | Point at it. It glows. | Point at it. It glows. |
| Move it | Hold the **trigger** on it, or squeeze **grip**. Point at the floor where you want it. | Hold a **pinch** on it, or make a **fist**. |
| Turn it while moving | Twist your wrist, or push the thumbstick left or right. | Twist your wrist. |
| Open the menu for a piece | Tap the **trigger** quickly while pointing at it. | Pinch quickly while pointing at it. |
| Open the main menu | Tap the trigger while pointing at nothing, or press the left **menu** button. | Pinch quickly while pointing at nothing. |
| Use the menu | Point and tap. Drag up or down, or use the thumbstick, to scroll. | Point and pinch. Pinch and drag to scroll. |

The menu has:

- **Save selections**: writes every piece with its type, fabric, colour, position and rotation to `xrcouch_selections.json`. The room is restored from it the next time the app starts.
- **Share options**: shows a random 5-character code. It doesn't do anything else yet.
- **Add furniture**: sofa, armchair, stool, chair, bench, ottoman, coffee table, dining table or bookshelf. The new piece appears on the floor in front of you.
- **Fabric** (leather, cotton, linen, wool) and **Colour**, which change the selected piece straight away.

### Getting the saved file off the headset

The app writes it to its own storage, and also tries `/sdcard/Android/data/com.jyveafk.xrcouch/files/`. The menu shows the path it used. Either of these works with the headset connected over USB:

```sh
adb pull /sdcard/Android/data/com.jyveafk.xrcouch/files/xrcouch_selections.json
adb shell run-as com.jyveafk.xrcouch cat files/xrcouch_selections.json
```

## Get the APK

Every push to `main` and every pull request runs **Build Quest APK** in GitHub Actions. Open the run on the repository's **Actions** tab and download the `XRCouch-debug-apk` artifact. It is a zip that holds `XRCouch.apk`.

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
