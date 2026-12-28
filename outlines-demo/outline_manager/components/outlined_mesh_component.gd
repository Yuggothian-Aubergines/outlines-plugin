class_name OutlinedMeshComponent
extends OutlinedComponent

## A component that allows 3D models with MeshInstance3D elements to get outlines.
## Imported models usually have a plain Node3D as scene root and a collection of meshes.
## This is the assumption for this component. Add it as a child of that Node3D.

## Reference to parent
var model : Node3D
## References to all meshes that contribute to this object for calculating the AABB
var meshes : Array[MeshInstance3D]
## Storage for original materials while outline variants are being applied
var stored_materials : Dictionary[MeshInstance3D, StoredMeshData]

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	model = get_parent()
	for child : MeshInstance3D in model.find_children("*", "MeshInstance3D", true):
		# If a mesh has a viewport texture, it's best to ignore it, they are messy
		# Add them manually or run a texture check here
		if not child.is_in_group(&"viewport_meshes"): 
			meshes.append(child)
	super()

## Returns a copy of the provided material that preserves the original's visuals but can be outlined
# NOTE: if a shader material is used, it should write to ALPHA or else it will disappear when swapping
# You could write an ALPHA injection here, but it's probably not worth it
func make_stencil_material(original : Material) -> Material:
	if original is BaseMaterial3D: # For standard materials
		var stencil_material := original.duplicate() # Shallow copy, textures remain shared
		stencil_material.set_stencil_mode(BaseMaterial3D.StencilMode.STENCIL_MODE_CUSTOM)
		stencil_material.set_stencil_flags(BaseMaterial3D.StencilFlags.STENCIL_FLAG_WRITE)
		return stencil_material
	else: # For shader materials or missing materials
		var template_material := StandardMaterial3D.new()
		template_material.set_stencil_mode(BaseMaterial3D.StencilMode.STENCIL_MODE_CUSTOM)
		template_material.set_stencil_flags(BaseMaterial3D.StencilFlags.STENCIL_FLAG_WRITE)
		if original:
			template_material.next_pass = original
		return template_material

## Swaps materials for variants that write to stencil, showing the outline
func show_outline() -> void:
	if is_outlined:
		return
	# NOTE If you're adding meshes at runtime, set their parent as their owner,
	# otherwise find_children() won't find them
	for child : MeshInstance3D in model.find_children("*", "MeshInstance3D", true):
		if child.is_in_group(&"viewport_meshes") or stored_materials.has(child):
			continue
		var data := StoredMeshData.new()
		# Swap geometry-level material override for a stencil variant
		var override = child.material_override
		if override:
			data.global_override = override
			child.material_override = make_stencil_material(override)
		else:
			# Swap surface materials or overrides for stencil variants
			for i : int in child.get_surface_override_material_count():
				# Saved override may be null if only a regular material existed,
				# but a regular material isn't overwritten so it doesn't need to be stored
				data.surface_overrides.append(child.get_surface_override_material(i))
				child.set_surface_override_material(i, make_stencil_material(child.get_active_material(i)))
		stored_materials[child] = data
	super()

## Restores original materials, thus stopping stencil writes and hiding the outline
func hide_outline() -> void:
	if not is_outlined:
		return
	for child : MeshInstance3D in stored_materials.keys():
		if is_instance_valid(child):
			var data := stored_materials[child]
			if data.global_override:
				child.material_override = data.global_override
			else:
				for i : int in data.surface_overrides.size():
					var override := data.surface_overrides[i]
					# If there was no override, this will just clear the stencil variant with null
					child.set_surface_override_material(i, override)
	stored_materials.clear()
	super()

## Returns the combined AABB of this node's meshes in world space
func get_world_aabb() -> AABB:
	var result := AABB()
	var has_boxes := false
	for mesh : MeshInstance3D in meshes:
		if not mesh.is_visible_in_tree():
			continue
		var box := mesh.global_transform * mesh.get_aabb() # world space
		if not has_boxes:
			result = box # first AABB
		else:
			result = result.merge(box)
		has_boxes = true
	return result

## Data class for remembering original materials of the meshes
class StoredMeshData:
	var surface_overrides : Array[Material]
	var global_override : Material
