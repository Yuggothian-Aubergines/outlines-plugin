extends Node3D

## Primitive controls for the scene that demonstrates rendering options

## True if any level of MSAA is enabled
var msaa : int

func _ready() -> void:
	cache_msaa()

## Stores and displays the MSAA value
func cache_msaa() -> void:
	msaa = int(get_viewport().msaa_3d)
	$Label3D.text = "WorldEnvironment holds the effect, play around with settings.\n
	Current MSAA: %s. Press 1 & 2 to change" % msaa

## Key inputs to switch MSAA.
func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key_event := event as InputEventKey
		if key_event.keycode == KEY_1:
			get_viewport().set_input_as_handled()
			var msaa_int := get_viewport().msaa_3d
			@warning_ignore("int_as_enum_without_cast")
			get_viewport().msaa_3d = posmod((msaa_int - 1), Viewport.MSAA_MAX)
			cache_msaa()
		elif key_event.keycode == KEY_2:
			get_viewport().set_input_as_handled()
			var msaa_int := get_viewport().msaa_3d
			@warning_ignore("int_as_enum_without_cast")
			get_viewport().msaa_3d = (msaa_int + 1) % Viewport.MSAA_MAX
			cache_msaa()
