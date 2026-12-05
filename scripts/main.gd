extends Node3D
## Starts OpenXR and turns on passthrough so the furniture appears in the real room.

var xr_interface: XRInterface


func _ready() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	if not xr_interface or not xr_interface.is_initialized():
		push_warning("OpenXR is not running. Run this on a headset or with an OpenXR runtime.")
		return

	# The headset drives frame timing, so don't let the window's vsync fight it.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	get_viewport().use_xr = true

	_enable_passthrough()

	if xr_interface is OpenXRInterface:
		(xr_interface as OpenXRInterface).session_begun.connect(_on_session_begun)


func _enable_passthrough() -> void:
	var modes: Array = xr_interface.get_supported_environment_blend_modes()
	if XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in modes:
		get_viewport().transparent_bg = true
		xr_interface.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
	else:
		push_warning("Passthrough (alpha blend) is not supported on this device.")


func _on_session_begun() -> void:
	# Ask Quest 3 for 90 Hz if it offers it.
	var openxr := xr_interface as OpenXRInterface
	var rates: Array = openxr.get_available_display_refresh_rates()
	if 90.0 in rates:
		openxr.display_refresh_rate = 90.0
