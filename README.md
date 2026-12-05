# XR Couch

A starter mixed-reality app for **Meta Quest 3**, made with **Godot 4.7**. It shows a couch, an armchair and a coffee table in your real room through passthrough. You can grab them and move them around.

## What's inside

| Part | Version | Where |
| --- | --- | --- |
| Godot | 4.7.2 (Compatibility renderer) | — |
| [Godot XR Tools](https://github.com/GodotVR/godot-xr-tools) | 4.5.2 | `addons/godot-xr-tools` |
| [Godot OpenXR Vendors](https://github.com/GodotVR/godot_openxr_vendors) (Meta plugin) | 5.2.0 | `addons/godotopenxrvendors` |

- `scenes/main.tscn` is the main scene: XR origin, both controllers with hands and pickup, an invisible floor, and the furniture.
- `scripts/main.gd` starts OpenXR and turns on passthrough (alpha blend).
- `scripts/furniture.gd` builds each piece from simple boxes and handles grabbing and setting it down. Set `kind` to `CUSTOM` and add your own mesh and collision shape to use a real model.
- `export_presets.cfg` has a **Meta Quest** Android preset: Gradle build, OpenXR, Meta plugin, passthrough required, arm64 only.

## Controls

- Point at a piece of furniture and hold **grip** to pick it up, even from across the room (up to 8 m). It moves with your hand as if it were on a pole.
- Turn your wrist to turn it.
- Let go of **grip** and it sets itself upright on the floor, keeping the way it faces.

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
