class_name OutlinedSpriteComponent
extends OutlinedComponent

## A component that allows Sprite3D nodes to get outlines. Add it as a child of the Sprite.

## Holds the parent sprite and all Sprite siblings of this component
## This allows outlining a group of Sprites at once
## (useful for images that need alpha blend; half-transparent areas can be smaller separate sprites)
var sprites : Array[Sprite3D]

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	gather_nodes()
	setup_materials()
	super()

## Updates the Sprites array to reflect the current state of the scene
## Returns true if there are new Sprites whose materials need to be swapped
func gather_nodes() -> bool:
	var old_sprites := sprites.duplicate()
	var new_appeared := false
	var parent_sprite := get_parent()
	var found_sprites : Array[Node] = [parent_sprite]
	# NOTE If you're adding sprites at runtime, set their parent as their owner,
	# otherwise find_children() won't find them
	found_sprites.append_array(parent_sprite.find_children("*", "Sprite3D", true))
	for sprite : Sprite3D in found_sprites:
		old_sprites.erase(sprite)
		if not sprite in sprites:
			sprites.append(sprite)
			new_appeared = true
	for sprite : Sprite3D in old_sprites:
		sprites.erase(sprite)
	return new_appeared

## Sets up materials that will write to stencil
func setup_materials() -> void:
	for sprite : Sprite3D in sprites:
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

## Turns on stencil for the override materials, showing the outline
func show_outline() -> void:
	if is_outlined:
		return
	if gather_nodes(): # Repeat check in case scene composition changed
		setup_materials()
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
