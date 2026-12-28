extends Node

## Turns the Stencil Outline Effect on and off and limits its region, saving frames
## The easiest on/off switch is just starting/stopping to write to stencil,
## but this manager helps avoid "dry runs" and can also keep track of the cameras

## Stores the effect that will be applied, you can tweak its settings here
@export var outline : StencilBasedOutlineCompositorEffect

## References to outlined objects. Updated by sending signals to this Manager
var outlined_objects : Array[OutlinedComponent]

func _ready() -> void:
	SignalBus.outlined_object_added.connect(_on_outline_added)
	SignalBus.outlined_object_removed.connect(_on_outline_removed)
	outline.enabled = false

## If there are active objects, passes their screen region to the effect
## This helps save GPU time by limiting the effect's render area
func _process(_delta: float) -> void:
	if outlined_objects.is_empty() or not outline:
		return
	var viewport := get_viewport()
	var camera := viewport.get_camera_3d()
	if camera:
		var viewport_size := viewport.get_visible_rect().size
		outline.set_focus_rect(_calculate_focus_rect(camera, viewport_size))

## Returns a normalized (0..1) rect around all outlined objects
## Falls back to full screen if the bounding box can't be trusted
func _calculate_focus_rect(camera: Camera3D, viewport_size: Vector2) -> Rect2:
	var full_screen := Rect2(0.0, 0.0, 1.0, 1.0)
	var bounds := Rect2()
	var has_points := false
	for idx : int in outlined_objects.size():
		var object: OutlinedComponent = outlined_objects[idx]
		# An object could've been deleted while outlined
		if not is_instance_valid(object):
			outlined_objects.remove_at(idx)
			if outlined_objects.is_empty():
				clear_outline()
				return full_screen
			continue
		var aabb := object.get_world_aabb()
		if not aabb: # size 0 position 0 evaluates to false
			return full_screen # Unknown bounds, don't clip the outline
		for i in range(8):
			var corner := aabb.get_endpoint(i)
			if camera.is_position_behind(corner):
				return full_screen # Crosses the camera plane, the projection isn't reliable
			var point := camera.unproject_position(corner) / viewport_size
			if not has_points:
				bounds = Rect2(point, Vector2.ZERO) # first point
			else:
				bounds = bounds.expand(point)
			has_points = true
	return bounds if has_points else full_screen

## Called when any object wants to have an outline
func _on_outline_added(object: OutlinedComponent) -> void:
	if object in outlined_objects:
		return
	outlined_objects.append(object)
	var camera := get_viewport().get_camera_3d()
	if not camera.compositor:
		camera.compositor = Compositor.new()
	# In-editor arrays are COW so we can't append directly
	var effects : Array[CompositorEffect] = camera.compositor.compositor_effects
	var already_outlined := false
	for effect in effects:
		if effect is StencilBasedOutlineCompositorEffect:
			already_outlined = true
			break
	if not(already_outlined):
		effects.append(outline)
		camera.compositor.compositor_effects = effects
		outline.enabled = true

## Called when any object stops wanting an outline
func _on_outline_removed(object: OutlinedComponent) -> void:
	outlined_objects.erase(object)
	if outlined_objects.is_empty():
		clear_outline()

## Turns off the effect when there are no objects remaining
func clear_outline() -> void:
		outline.enabled = false
		outline.reset_focus_rect()
		var camera := get_viewport().get_camera_3d()
		if camera.compositor:
			var effects : Array[CompositorEffect] = camera.compositor.compositor_effects
			effects.erase(outline)
			if effects.is_empty():
				camera.compositor = null
			else:
				camera.compositor.compositor_effects = effects
