extends Node3D

## A very basic controller to demonstrate turning outlines on and off.
## In a real project, the trigger would likely be player approach, camera focus or mouse hover,
## and it would be handled with signals or within the object itself.

@export var sprite_component : OutlinedSpriteComponent
@export var mesh_component : OutlinedMeshComponent

## Press 1 to highlight a sprite group, press 2 to highlight a mesh group.
func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key_event := event as InputEventKey
		if key_event.keycode == KEY_1:
			get_viewport().set_input_as_handled()
			toggle_highlight(sprite_component)
		elif key_event.keycode == KEY_2:
			get_viewport().set_input_as_handled()
			toggle_highlight(mesh_component)

func toggle_highlight(component : OutlinedComponent) -> void:
	if not component.is_outlined:
		component.show_outline()
	else:
		component.hide_outline()
