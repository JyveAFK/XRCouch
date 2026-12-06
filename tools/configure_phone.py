#!/usr/bin/env python3
"""Switches this checkout's project.godot to the Android phone build.

The phone version uses ARCore through the PocketAR addon, which needs Godot's Mobile
renderer (Vulkan) and no OpenXR, while the Quest build needs the Compatibility
renderer with OpenXR. Godot can't pick a renderer per export preset, so the phone
build changes the project settings first. GitHub Actions runs this on a fresh
checkout; to build the phone APK on your own computer, run it on a copy of the
project (or undo it afterwards with `git checkout project.godot`).

Usage: python3 tools/configure_phone.py [path/to/project.godot]
"""
import re
import sys

SETTINGS = {
    "application": {
        "run/main_scene": '"res://scenes/phone_main.tscn"',
        "config/features": 'PackedStringArray("4.7", "Mobile")',
        "config/description": '"Place virtual furniture in your real room with an Android phone."',
        "config/quit_on_go_back": "false",
    },
    "display": {
        "window/handheld/orientation": "1",  # Portrait
    },
    "input_devices": {
        "pointing/emulate_touch_from_mouse": "true",
    },
    "editor_plugins": {
        "enabled": 'PackedStringArray("res://addons/pocketar/plugin.cfg")',
    },
    # PocketAR's required renderer settings (see its README).
    "rendering": {
        "renderer/rendering_method": '"mobile"',
        "renderer/rendering_method.mobile": '"mobile"',
        "rendering_device/driver.android": '"vulkan"',
        "rendering_device/fallback_to_opengl3": "false",
        "rendering_device/staging_buffer/block_size_kb": "4096",
        "rendering_device/staging_buffer/texture_upload_region_size_px": "1024",
        "driver/threads/thread_model": "1",
        "viewport/hdr_2d": "false",
        "anti_aliasing/quality/use_debanding": "true",
        "viewport/transparent_background": None,  # None removes the setting.
    },
    "xr": {
        "openxr/enabled": "false",
    },
}


def main() -> None:
    path = sys.argv[1] if len(sys.argv) > 1 else "project.godot"
    lines = open(path, encoding="utf-8").read().splitlines()

    # Split into a preamble and [section] blocks, keeping the original text.
    sections: list[tuple[str, list[str]]] = [("", [])]
    for line in lines:
        m = re.match(r"^\[([^\]]+)\]\s*$", line)
        if m:
            sections.append((m.group(1), []))
        else:
            sections[-1][1].append(line)

    for name, values in SETTINGS.items():
        block = next((b for n, b in sections if n == name), None)
        if block is None:
            block = []
            sections.append((name, block))
        for key, value in values.items():
            idx = next((i for i, l in enumerate(block) if l.split("=", 1)[0] == key), None)
            if value is None:
                if idx is not None:
                    del block[idx]
            elif idx is not None:
                block[idx] = f"{key}={value}"
            else:
                # Insert after the last non-blank line of the section.
                end = len(block)
                while end > 0 and not block[end - 1].strip():
                    end -= 1
                block.insert(end, f"{key}={value}")

    out: list[str] = []
    for name, block in sections:
        if name:
            if out and out[-1].strip():
                out.append("")
            out.append(f"[{name}]")
        out.extend(block)
    open(path, "w", encoding="utf-8").write("\n".join(out).rstrip("\n") + "\n")
    print(f"Configured {path} for the Android phone build.")


if __name__ == "__main__":
    main()
