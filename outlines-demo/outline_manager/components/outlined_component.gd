class_name OutlinedComponent
extends Node3D

## A component that handles node outlines. Extended by OutlinedSpriteComponent and OutlinedMeshComponent.
## In a real project, this can be an Area3D that also handles interactions, or a separate component

## Tracker, needed for the control toggle
var is_outlined : bool = false

func _ready() -> void:
	hide_outline()

## Extend when inheriting. For gathering the scene composition
func gather_nodes() -> bool:
	return false

## Extend when inheriting. For swapping materials for stencil variants
func setup_materials() -> void:
	pass

## Adds this object to the compositor effect
func show_outline() -> void:
	if is_outlined:
		return
	is_outlined = true
	SignalBus.outlined_object_added.emit(self)

## Removes this object from the compositor effect
func hide_outline() -> void:
	if not is_outlined:
		return
	is_outlined = false
	SignalBus.outlined_object_removed.emit(self)

## Returns the combined bounding box of all visible elements to limit the outline's screen footprint
func get_world_aabb() -> AABB:
	return AABB()
