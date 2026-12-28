class_name OutlinedSpriteComponent
extends OutlinedComponent

## A component that allows Sprite3D nodes to get outlines. Add it as a child of the Sprite.

## Holds the parent sprite and all Sprite siblings of this component
## This allows outlining a group of Sprites at once
## (useful for images that need alpha blend; half-transparent areas can be smaller separate sprites)
var sprites : Array[Sprite3D]

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	var parent_sprite : Sprite3D = get_parent()
	sprites.append(parent_sprite)
	# NOTE If you're adding sprites at runtime, set their parent as their owner,
	# otherwise find_children() won't find them
	for child : Sprite3D in parent_sprite.find_children("*", "Sprite3D", true):
		sprites.append(child)
	for sprite : Sprite3D in sprites:
		# Set up materials that will write to stencil
		var material := StandardMaterial3D.new()
		material.albedo_texture = sprite.texture
		material.texture_repeat = false
		material.texture_filter = sprite.texture_filter
		material.billboard_mode = sprite.billboard
		if sprite.double_sided:
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
		else:
			material.cull_mode = BaseMaterial3D.CULL_BACK
		if not sprite.shaded:
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		if sprite.transparent:
			match sprite.alpha_cut:
				SpriteBase3D.AlphaCutMode.ALPHA_CUT_DISABLED:
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				SpriteBase3D.AlphaCutMode.ALPHA_CUT_DISCARD:
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				SpriteBase3D.AlphaCutMode.ALPHA_CUT_OPAQUE_PREPASS:
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
				SpriteBase3D.AlphaCutMode.ALPHA_CUT_HASH:
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
		sprite.material_override = material
	super()

## Turns on stencil for the override materials, showing the outline
func show_outline() -> void:
	if is_outlined:
		return
	for sprite : Sprite3D in sprites:
		var material := sprite.material_override
		material.set_stencil_mode(BaseMaterial3D.StencilMode.STENCIL_MODE_CUSTOM)
		material.set_stencil_flags(BaseMaterial3D.StencilFlags.STENCIL_FLAG_WRITE)
	super()

## Switches off stencil for the override materials, hiding the outline
func hide_outline() -> void:
	if not is_outlined:
		return
	for sprite : Sprite3D in sprites:
		var material := sprite.material_override
		material.set_stencil_mode(BaseMaterial3D.StencilMode.STENCIL_MODE_DISABLED)
	super()

## Gets the sprite's bounding box, or a cube for billboards
func get_world_aabb() -> AABB:
	var result := AABB()
	var has_boxes := false
	for sprite : Sprite3D in sprites:
		var material := sprite.material_override
		if not (sprite.is_visible_in_tree() and material):
			continue
		var box := sprite.global_transform * sprite.get_aabb()
		if material.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
			# A cube that covers any orientation
			var half := box.size.length() * 0.5
			box = AABB(box.get_center() - Vector3.ONE * half, Vector3.ONE * half * 2.0)
		if not has_boxes:
			result = box
		else:
			result = result.merge(box)
		has_boxes = true
	return result
