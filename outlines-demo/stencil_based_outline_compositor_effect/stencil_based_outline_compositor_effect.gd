extends CompositorEffect
class_name StencilBasedOutlineCompositorEffect

#region Variables
## Definition of flags that get passed to the draw outline shader in the push constant
enum Flags {
	FLAG_FILL = 1,
	FLAG_XRAY = 2,
	FLAG_COVER_INNER = 4,
	FLAG_MSAA_SHIFT = 8,
	FLAG_SMOOTH = 16,
	}

## Color of outlines. Supports transparency
@export var outline_color := Color.GOLD # Color(1.176, 0.842, 0.0, 0.627)
## Color of the edge faloff. Can be the same as regular outline color or different
@export var secondary_color := Color.GOLDENROD # Color(0.855, 0.302, 0.055, 0.51)

## Thickness of outline in pixels
##  Can now be > 181 since jf switched to ints so 2**15 is no longer the limit
@export_range(0, 181) var thickness : int = 4 :
	set(value):
		value = clampi(value, 0, 181)
		thickness = value
		_passes = 0
		while value > 0:
			value = value >> 1
			_passes += 1
		if debug_output: print("thickness ", thickness, ", _passes ", _passes)

## Apply slight anti-aliasing to the outline. Disabling this also disables glow.
@export var smooth : bool = true

## Glow width is a percentage of outline width. With glow = 0, ramp AA is applied.
## Only works if "smooth" is true.
@export_range(0.0, 1.0, 0.01) var glow : float = 0.0

## If the effect is limited by a focus rectangle, adds this amount of pixels to each side of the rect
## to account for moving objects
@export var focus_margin : int = 8

## How much closer the outline should pretend to be for sorting purposes.
## Tweak it if you see z-fighting or the outline bleeds through nearby objects.
## 0.001 is about 0.1% of the distance to the camera (1cm at 10m, 10 cm at 100 m)
@export_range(0.0, 0.05, 0.001) var z_shift : float = 0.015

## Additional inner outline.
## Forced in MSAA + post-transparency to mitigate lack of edge smoothing options.
## Cannot appear in MSAA + post-opaque because those pixels in the mask are discarded.
## Can be enabled as an aesthetic choice in non-MSAA.
@export var cover_inner_edge := false

## If true: transparent objects in front of the outline affect its color.
## However, you can't outline objects that have alpha blend transparency because they will render later;
## transparent objects behind the outlined object will also sort incorrectly,
## and X-Ray won't work behind objects that write to alpha
## (see https://docs.godotengine.org/en/stable/tutorials/3d/standard_material_3d.html#stencil ).
## Use alpha scissors instead, or use the non-tinted outline.
##
## If false: outline color will bleed through transparent objects in front.
## The outlined object itself can have alpha blend; however, it will outline full faces
## because every pixel with data passes the stencil test regardless of alpha value.
## Once again, using alpha scissors is preferrable; in the case of Sprite3Ds/QuadMeshes
## with half-transparent elements, consider having those elements as separate sprites.
@export var tint_behind_glass := false:
	set(value):
		if tint_behind_glass != value:
			tint_behind_glass = value
			apply_tint(value)

## If true, the outline can bleed through solid objects in front of it.
## For this to look right, objects that write to stencil must also have "write depth fail" set to true.
## Note: without the x-ray mode writing depth fail can produce visual artifacts!
@export var xray := false

## Stencil value that denotes pixels to be outlined
@export var stencil_value := 1

## Stencil mask to use when checking the stencil value
@export var stencil_mask := 1

## Enables prints in the console and timestamps in the Visual Debugger.
## Timestamps should be put *before* the event.
@export var debug_output := false

## Set when the shader is dirty and needs to be rebuilt
@export var rebuild_pipelines := true :
	set(value):
		mutex.lock()
		rebuild_pipelines = value
		mutex.unlock()

## Enable hot-reload of shaders; only set this if you're actively editing the
## shaders.
var _hot_reload := false

## Number of jump-flood _passes to run to make the outline; automatically set
## by the thickness setter.
var _passes := 3 # Corresponds to the default thickness 4

## GLSL shader definitions for each of our shaders
var _shader_dir : String = get_script().get_path().get_base_dir() + "/shaders/"
var jf_shader_file : String = _shader_dir + "jump_flood.glsl"
var sc_shader_file : String = _shader_dir + "stencil_copy.glsl"
var do_shader_file : String = _shader_dir + "draw_outline.glsl"

var rd: RenderingDevice

## stencil copy shader render pipeline
var sc_shader: RID
var sc_uniform_set: RID
var sc_framebuffer: RID
var sc_pipeline: RID

## Jump-flood stuffs
var jf_shader: RID
var jf_pipeline: RID
var jf_uniform_sets := [RID(), RID()]

## draw outline render pipeline
var do_shader: RID
var do_pipeline: RID
var do_sampler: RID
var do_framebuffer: RID

## Vertex array for the stencil copy and draw outline pipelines
var scdo_vertex_format : int
var scdo_vertex_buffer : RID
var scdo_vertex_array : RID

## cached copy of the color texture RID to detect when it changes
var color_texture: RID
## cached copy of the depth/stencil texture RID to detect when it changes
var depth_texture: RID
## cached render resolution; updated in _render_callback()
var resolution := Vector2i(1, 1)

## cached multisampling mode (needed if project-wide MSAA is on)
var msaa_samples := RenderingDevice.TextureSamples.TEXTURE_SAMPLES_1
## Override for the MSAA + post-opaque combo
var do_samples := RenderingDevice.TextureSamples.TEXTURE_SAMPLES_1

## Textures used by both the stencil copy pipeline, and the jump flood pipeline
var _textures := [RID(), RID()]

## mutex for rebuild_pipelines
var mutex := Mutex.new()

## Normalized (0..1) screen rectangle containing everything that needs an outline.
## Defaults to the entire screen, so the effect can work without any external data.
var focus_rect := Rect2(0.0, 0.0, 1.0, 1.0)
#endregion

#region Lifecycle
## Called when this resource is constructed.
func _init() -> void:
	# Set callback type (post-opaque or post-transparent)
	apply_tint(tint_behind_glass)
	
	# Grab the rendering device
	rd = RenderingServer.get_rendering_device()
	
	# Create a sampler for the DO pass. Nearest filtering: the flood texture holds integers,
	# and every read is a texelFetch anyway
	var sampler_state := RDSamplerState.new()
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler_state.mip_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	do_sampler = rd.sampler_create(sampler_state)
	
	# Create the vertex & index arrays to draw a full-screen quad.
	# build the vertex format
	var vertex_attr := RDVertexAttribute.new()
	vertex_attr.location = 0
	vertex_attr.format = RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
	vertex_attr.stride = 4 * 3
	scdo_vertex_format = rd.vertex_format_create([vertex_attr])
	
	# These vertex points make a triangle that cover the entire screen.  The
	# points are declared in counter-clockwise winding order so that the front
	# of the quad is facing the camera.  This is important for the stencil
	# operations set in _build_sc_pipeline(), as we only set stencil front_ops.
	var vertex_data := PackedVector3Array([
		Vector3(-1, -1, 0),
		Vector3(3, -1, 0),
		Vector3(-1, 3, 0),
	])
	var vertex_bytes := vertex_data.to_byte_array()
	scdo_vertex_buffer = rd.vertex_buffer_create(vertex_bytes.size(), vertex_bytes)
	scdo_vertex_array = rd.vertex_array_create(3, scdo_vertex_format, [scdo_vertex_buffer])
	
	# mark ourselves as dirty so everything else is created when we know the
	# render resolution
	rebuild_pipelines = true

## System notifications, we want to react on the notification that
## alerts us we are about to be destroyed.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if jf_shader.is_valid():
			# freeing the shader will free the pipeline and the uniform sets
			rd.free_rid(jf_shader)
		if sc_shader.is_valid():
			rd.free_rid(sc_shader)
		if do_shader.is_valid():
			rd.free_rid(do_shader)
		for rid : RID in _textures:
			if rid.is_valid():
				rd.free_rid(rid)
		if scdo_vertex_buffer.is_valid():
			rd.free_rid(scdo_vertex_buffer)
		if do_sampler.is_valid():
			rd.free_rid(do_sampler)
		if sc_framebuffer.is_valid() and rd.framebuffer_is_valid(sc_framebuffer):
			rd.free_rid(sc_framebuffer)
		if do_framebuffer.is_valid() and rd.framebuffer_is_valid(do_framebuffer):
			rd.free_rid(do_framebuffer)
#endregion

#region Settings
## Address externally to limit the effect to a provided rect. This can save GPU time
func set_focus_rect(rect: Rect2) -> void:
	mutex.lock() # Lock on the main thread side, this runs on main
	focus_rect = rect.abs()
	mutex.unlock()

## Address externally to restore the effect to the entire screen (default)
func reset_focus_rect() -> void:
	set_focus_rect(Rect2(0.0, 0.0, 1.0, 1.0))

## Pixel rectangle that has to be processed this frame: the focus rect padded by the
## outline thickness and clipped to the screen. An empty rect means there is nothing to draw.
func _get_work_area(screen_size: Vector2i) -> Rect2i:
	const TOLERANCE := 2 # 1 potential extra pixel from smoothening, 1 from rounding
	mutex.lock() # lock on the rendering thread side
	var focus := focus_rect
	mutex.unlock()
	var pad := Vector2i.ONE * (thickness + focus_margin + TOLERANCE)
	var top_left := Vector2i((focus.position * Vector2(screen_size)).floor()) - pad
	var bottom_right := Vector2i((focus.end * Vector2(screen_size)).ceil()) + pad
	return Rect2i(top_left, bottom_right - top_left).intersection(Rect2i(Vector2i.ZERO, screen_size))

## Separated because parameters get applied after init, and we've exported the tint bool
func apply_tint(value: bool) -> void:
	if value:
		if debug_output: print("Rendering outline with tint")
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE
	else:
		if debug_output: print("Rendering outline without tint")
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_depth = true # needed for the depth sampler in DO
	rebuild_pipelines = true
#endregion

#region Rebuilding
## Create textures for the jump flood ping-pong.
## They need to be full res because we receive full screen stencil & depth
func _build_textures() -> void:
	
	var count := _textures.size()
	if debug_output: print("building ", count, " output textures ", resolution)
	
	# set up the texture format
	var texture_format := RDTextureFormat.new()
	texture_format.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	texture_format.width = resolution.x
	texture_format.height = resolution.y
	# One packed 32-bit uint per pixel: the nearest seed's (x + 1) | ((y + 1) << 16); 0 = no seed.
	# 4 bytes instead of 16, which is what the jump flood's memory traffic scales with. Saves ~50 MB VRam
	# Limitations: debug_textures can't properly display this format; revert to sfloat if debug is needed
	# Can't hold sub-pixel positions; irrelevant for now but change to R32G32_UINT if adding a Sobel pass
	texture_format.format = RenderingDevice.DATA_FORMAT_R32_UINT
	#texture_format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	texture_format.usage_bits = (
		RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | # for outline pass and debug view
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | # for seed write and flood
		RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT # for texture_clear
	)
	
	var texture_view := RDTextureView.new()
	
	# build the new texture buffers
	for i : int in range(count):
		var rid: RID = rd.texture_create(texture_format, texture_view)
		assert(rid.is_valid())
		
		# Save off the old rid to be freed after we swap the value in the debug
		# texture. If we don't do this, the textures will flicker.
		var old_rid: RID = _textures[i]
		
		# update the rids
		_textures[i] = rid
		
		if old_rid.is_valid():
			rd.free_rid(old_rid)

## build the stencil-copy render pipeline
## This pipeline is responsible for initializing the jump-flood state from the
## stencil buffer.
func _build_sc_pipeline() -> void:
	if debug_output: print("building stencil copy pipeline")
	if sc_shader.is_valid():
		rd.free_rid(sc_shader)
		sc_shader = RID()
	
	# load the shader
	var shader_spirv := ShaderLoader._load_glsl_from_file(sc_shader_file, rd, _hot_reload)
	if not shader_spirv:
		push_error("failed to load stencil copy shader")
		return
	sc_shader = rd.shader_create_from_spirv(shader_spirv)
	assert(sc_shader.is_valid())
	
	# Create the uniform set. Passes a color texture for the shader to write to
	assert(_textures[0].is_valid())
	var seed_uniform := RDUniform.new()
	seed_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	seed_uniform.binding = 0
	seed_uniform.add_id(_textures[0])
	sc_uniform_set = rd.uniform_set_create([seed_uniform], sc_shader, 0)
	
	# free framebuffers before recreating textures because tint now triggers rebuilds
	if sc_framebuffer.is_valid() and rd.framebuffer_is_valid(sc_framebuffer):
		rd.free_rid(sc_framebuffer)
	
	# Make the framebuffer
	assert(depth_texture.is_valid())
	var attachments := []
	
	# Add the depth texture format to the sc_framebuffer attachments
	# If project-wide MSAA is on, stencil isn't written into the resolved depth texture,
	# so we need to take the first unresolved (multisampled) depth texture.
	# Without MSAA, this just gets the only existing texture
	var depth_format := rd.texture_get_format(depth_texture)
	var attachment_format := RDAttachmentFormat.new()
	attachment_format.format = depth_format.format
	attachment_format.usage_flags = depth_format.usage_bits
	attachment_format.samples = msaa_samples
	attachments.push_back(attachment_format)
	
	var format := rd.framebuffer_format_create(attachments)
	sc_framebuffer = rd.framebuffer_create([depth_texture], format)
	assert(sc_framebuffer.is_valid())
	
	var multisample := RDPipelineMultisampleState.new()
	multisample.sample_count = msaa_samples
	
	# Create the pipeline
	var blend := RDPipelineColorBlendState.new()
	
	# If the masked stencil value equals our reference value, write that fragment
	var stencil_state := RDPipelineDepthStencilState.new()
	stencil_state.enable_stencil = true
	stencil_state.front_op_compare = RenderingDevice.COMPARE_OP_EQUAL
	stencil_state.front_op_compare_mask = stencil_mask
	stencil_state.front_op_reference = stencil_value
	stencil_state.front_op_fail = RenderingDevice.STENCIL_OP_KEEP
	stencil_state.front_op_pass = RenderingDevice.STENCIL_OP_KEEP
	sc_pipeline = rd.render_pipeline_create(
		sc_shader,
		format,
		scdo_vertex_format,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		RDPipelineRasterizationState.new(),
		multisample,
		stencil_state,
		blend,
	)
	assert(sc_pipeline.is_valid())

## Build the jump flood algorithm pipeline.
## This pipeline will calculate the outline
func _build_jf_pipeline() -> void:
	if debug_output: print("building jump flood pipeline")
	
	if jf_shader.is_valid():
		rd.free_rid(jf_shader)
		jf_shader = RID()
	
	# load the jump-flood shader
	var shader_spirv := ShaderLoader._load_glsl_from_file(jf_shader_file, rd, _hot_reload)
	if not shader_spirv:
		push_error("failed to load jump flood shader")
		return
	jf_shader = rd.shader_create_from_spirv(shader_spirv)
	assert(jf_shader.is_valid())
	
	# build the pipeline
	jf_pipeline = rd.compute_pipeline_create(jf_shader)
	assert(jf_pipeline.is_valid())
	
	# now build the uniform sets we'll use through the _passes
	assert(_textures[0].is_valid())
	assert(_textures[1].is_valid())
	for group : Array in [[0, _textures[0], _textures[1]],
				  [1, _textures[1], _textures[0]]]:
		var pass_number = group[0]
		var src_texture = group[1]
		var dest_texture = group[2]
		
		# clear the pass uniform sets; they were already freed when the shader
		# was destroyed.
		jf_uniform_sets[pass_number] = [RID(), RID()]
		
		var src_uniform := RDUniform.new()
		src_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		src_uniform.binding = 0
		src_uniform.add_id(src_texture)
		
		var dest_uniform := RDUniform.new()
		dest_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		dest_uniform.binding = 1
		dest_uniform.add_id(dest_texture)
		
		jf_uniform_sets[pass_number] = rd.uniform_set_create(
			[src_uniform, dest_uniform], jf_shader, 0)

## Build the draw-outline render pipeline
## It will read the jump flood results and depth to draw the generated outlines
## to the frame being rendered.
func _build_do_pipeline() -> void:
	if debug_output: print("building draw-outline pipeline")
	if do_shader.is_valid():
		rd.free_rid(do_shader)
		do_shader = RID()
	
	# load the shader
	var shader_spirv := ShaderLoader._load_glsl_from_file(do_shader_file, rd, _hot_reload)
	if not shader_spirv:
		push_error("failed to load draw outline shader")
		return
	do_shader = rd.shader_create_from_spirv(shader_spirv)
	assert(do_shader.is_valid())
	
	# free framebuffers before recreating textures because tint now triggers rebuilds
	if do_framebuffer.is_valid() and rd.framebuffer_is_valid(do_framebuffer):
		rd.free_rid(do_framebuffer)
	
	var attachments := []
	var attachment_format := RDAttachmentFormat.new()
	
	assert(color_texture.is_valid())
	# Add the draw texture format to the do_framebuffer attachments
	var texture_format := rd.texture_get_format(color_texture)
	attachment_format.format = texture_format.format
	attachment_format.usage_flags = texture_format.usage_bits
	attachment_format.samples = do_samples # override for msaa+post-opaque
	attachments.push_back(attachment_format)
	
	# With MSAA + post-opaque, we need to reuse stencil to fix jagged inner edges
	# (because if only some samples of an edge pixel passed the stencil test,
	# it still gets marked as a seed, but might be half-transparent)
	# Can't help with edges in MSAA + post-transparent (we can't separate the blend) so not used there
	# When MSAA is off, this would be the same texture that DO samples at uniform binding 1 
	var use_stencil := do_samples != RenderingDevice.TEXTURE_SAMPLES_1
	var fb_textures := [color_texture]
	if use_stencil:
		var ds_format := rd.texture_get_format(depth_texture) # MSAA depth, the same texture that sc uses
		var ds := RDAttachmentFormat.new()
		ds.format = ds_format.format
		ds.usage_flags = ds_format.usage_bits
		ds.samples = msaa_samples
		attachments.push_back(ds)
		fb_textures.push_back(depth_texture)
	
	var format := rd.framebuffer_format_create(attachments)
	do_framebuffer = rd.framebuffer_create(fb_textures, format)
	assert(do_framebuffer.is_valid())
	
	var multisample := RDPipelineMultisampleState.new()
	multisample.sample_count = do_samples
	
	var stencil_state := RDPipelineDepthStencilState.new()
	# for the MSAA + post-opaque case we get the reversed stencil mask
	if use_stencil:
		stencil_state.enable_stencil = true
		stencil_state.front_op_compare = RenderingDevice.COMPARE_OP_NOT_EQUAL
		stencil_state.front_op_compare_mask = stencil_mask
		stencil_state.front_op_reference = stencil_value
		stencil_state.front_op_fail = RenderingDevice.STENCIL_OP_KEEP
		stencil_state.front_op_pass = RenderingDevice.STENCIL_OP_KEEP
		stencil_state.front_op_write_mask = 0
		stencil_state.enable_depth_test = true
		stencil_state.enable_depth_write = false
		stencil_state.depth_compare_operator = RenderingDevice.COMPARE_OP_GREATER_OR_EQUAL
	
	var blend := RDPipelineColorBlendState.new()
	var blend_attachment := RDPipelineColorBlendStateAttachment.new()
	
	blend_attachment.enable_blend = true
	blend_attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	blend_attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	blend_attachment.color_blend_op = RenderingDevice.BLEND_OP_ADD
	blend_attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	blend_attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	blend_attachment.alpha_blend_op = RenderingDevice.BLEND_OP_ADD
	
	blend.attachments.push_back(blend_attachment)
	
	do_pipeline = rd.render_pipeline_create(
		do_shader,
		format,
		scdo_vertex_format,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		RDPipelineRasterizationState.new(),
		multisample,
		stencil_state,
		blend,
	)
	assert(do_pipeline.is_valid())
#endregion

## Called by the rendering thread every frame.
func _render_callback(p_effect_callback_type: EffectCallbackType, p_render_data: RenderData) -> void:
	
	#region Validity checks
	# Avoid a dry run when there are no objects to outline
	if not enabled or thickness == 0:
		return
	
	if not (rd and p_effect_callback_type == effect_callback_type):
		return
	
	# Get our render scene buffers object, this gives us access to our render
	# buffers. Note that implementation differs per renderer hence the need
	# for the cast.
	var render_scene_buffers: RenderSceneBuffersRD = p_render_data.get_render_scene_buffers()
	if not render_scene_buffers:
		return
	
	# Get our render size, this is the 3D render resolution.
	# In viewport mode it's taken from the project settings, not screen size!
	var size := render_scene_buffers.get_internal_size()
	if size.x <= 0 or size.y <= 0:
		return
	
	# Check if we are limited to a smaller rect than the screen
	var area := _get_work_area(size)
	if area.size.x <= 0 or area.size.y <= 0:
		return
	#endregion
	
	#region Rebuild if needed
	var rebuild := false
	
	# check if shaders are dirty; if so rebuild
	if rebuild_pipelines:
		mutex.lock()
		rebuild_pipelines = false
		mutex.unlock()
		rebuild = true
	
	# Build the output texture the same size as the render resolution.
	# Note: the output texture must be the same size as the render resolution
	#       because the texture and depth texture must be the same resolution
	#       to create a sc_framebuffer later. If they are not the same size, we
	#       get an error in _build_framebuffer()
	if resolution != size:
		resolution = size
		rebuild = true
	
	# for msaa
	# ViewportMSAA 0..3 maps to TextureSamples x1..x8
	var msaa_level := render_scene_buffers.get_msaa_3d() as RenderingDevice.TextureSamples
	if msaa_samples != msaa_level:
		msaa_samples = msaa_level
		rebuild = true
	
	# if the color texture has changed, we'll need to rebuild the pipelines
	# With MSAA and post-opaque, the resolved texture gets overwritten after our effect,
	# so we need to override the msaa settings and write to unresolved
	var use_msaa := msaa_level != RenderingDevice.TextureSamples.TEXTURE_SAMPLES_1
	var is_post_opaque := effect_callback_type == EFFECT_CALLBACK_TYPE_POST_OPAQUE
	var color_is_msaa := use_msaa and is_post_opaque
	var color_tex : RID = render_scene_buffers.get_color_layer(0, color_is_msaa)
	if color_is_msaa:
		do_samples = msaa_samples
	else:
		do_samples = RenderingDevice.TextureSamples.TEXTURE_SAMPLES_1
	if color_tex != color_texture:
		color_texture = color_tex
		rebuild = true

	# if the depth texture has changed, we'll need to rebuild the pipelines
	# with msaa, only the unresolved depth buffers hold stencil
	var depth_tex : RID = render_scene_buffers.get_depth_layer(0, use_msaa)
	if depth_tex != depth_texture:
		depth_texture = depth_tex
		rebuild = true
	
	if rebuild:
		if debug_output:
			print("Rebuilding for size %s" % size)
			print("thickness %s, passes %s, msaa %s" % [thickness, _passes, msaa_level])
		_build_textures()
		_build_sc_pipeline()
		_build_jf_pipeline()
		_build_do_pipeline()
	#endregion
	
	#region SC command buffer
	if debug_output: rd.capture_timestamp("Outline Clear + Stencil Copy")
	# Perform the draw using the rendering sc_pipeline, and the stencil buffer
	# from the real render pipeline.
	# This clears the entire screen regardless of focus rect, but the cost is negligible
	rd.texture_clear(_textures[0], Color(0, 0, 0, 0), 0, 1, 0, 1) # 0 = no seed
	var draw_list := rd.draw_list_begin(
		sc_framebuffer,
		RenderingDevice.DRAW_DEFAULT_ALL,
		[],
		1.0,
		0,
		Rect2(area),
		RenderingDevice.OPAQUE_PASS,
	)
	rd.draw_list_bind_render_pipeline(draw_list, sc_pipeline)
	rd.draw_list_bind_vertex_array(draw_list, scdo_vertex_array)
	rd.draw_list_bind_uniform_set(draw_list, sc_uniform_set, 0)
	rd.draw_list_draw(draw_list, false, 3)
	rd.draw_list_end()
	#endregion
	
	#region JF command buffer
	if debug_output: rd.capture_timestamp("Outline Jump Flood")
	# Create our group count for the jump-flood compute shader
	@warning_ignore("integer_division")
	var x_groups : int = (area.size.x - 1) / 8 + 1
	@warning_ignore("integer_division")
	var y_groups : int = (area.size.y - 1) / 8 + 1
	var push_constant := PackedByteArray()
	# 4 * s32 + u32 = 20 bytes. No padding since 4.7, the engine now adds it itself
	push_constant.resize(20)
	push_constant.encode_s32(0, area.position.x)
	push_constant.encode_s32(4, area.position.y)
	push_constant.encode_s32(8, area.end.x - 1) # inclusive
	push_constant.encode_s32(12, area.end.y - 1)
	# Run the jump-flood pipeline the required number of passes, swapping the
	# textures between each pass.
	var compute_list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(compute_list, jf_pipeline)
	
	for i : int in range(_passes):
		var stride : int = (1<<(_passes-i-1))
		push_constant.encode_u32(16, stride)
		rd.compute_list_set_push_constant(compute_list, push_constant, push_constant.size())
		
		# pick the uniform set based on the pass number so we ping-pong between
		# the two textures.
		rd.compute_list_bind_uniform_set(
			compute_list,
			jf_uniform_sets[i & 0x1],
			0)
		rd.compute_list_dispatch(compute_list, x_groups, y_groups, 1)
		
		# Make sure we're reading what the previous pass has written
		# Without a barrier, small dispatches will be reading stale seeds from earlier frames
		if i < _passes - 1:
			rd.compute_list_add_barrier(compute_list)
	
	rd.compute_list_end()
	#endregion
	
	#region DO command buffer
	# next we run the draw outline pipeline
	if debug_output: rd.capture_timestamp("Outline Draw")
	
	# Because the color layer can vanish during resize, we just create the
	# uniform set here.
	# XXX need to open an issue about resizing debounce because the depth and
	# color textures can be freed underneath you during resize.
	var src_uniform := RDUniform.new()
	src_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	src_uniform.binding = 0
	src_uniform.add_id(do_sampler)
	src_uniform.add_id(_textures[_passes & 0x1])
	# Add depth sampler to hide the outline bleed over solid objects in front
	var depth_uniform := RDUniform.new()
	depth_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	depth_uniform.binding = 1
	depth_uniform.add_id(do_sampler)
	depth_uniform.add_id(render_scene_buffers.get_depth_layer(0, false)) # resolved depth
	
	var uniform_set := UniformSetCacheRD.get_cache(
		do_shader,
		0,
		[src_uniform, depth_uniform]
	)
	assert(uniform_set.is_valid())
	
	# Enable inner ring as the only smoothing option in MSAA+post-transparency,
	# or force-enable it as an aesthetic choice in non-MSAA (impossible in MSAA+post-opaque)
	var force_inner_ring := cover_inner_edge or (use_msaa and !is_post_opaque)
	var flags := (Flags.FLAG_FILL if color_is_msaa else 0) | \
				(Flags.FLAG_XRAY if xray else 0) | \
				(Flags.FLAG_COVER_INNER if force_inner_ring else 0) | \
				(Flags.FLAG_MSAA_SHIFT if use_msaa else 0) | \
				(Flags.FLAG_SMOOTH if smooth else 0)
	
	# Construct the push constant for drawing our outlines.
	# It contains settings for the visual appearance of the outline
	var do_push_constant := PackedByteArray()
	do_push_constant.resize(48)
	do_push_constant.encode_float(0, outline_color.r)
	do_push_constant.encode_float(4, outline_color.g)
	do_push_constant.encode_float(8, outline_color.b)
	do_push_constant.encode_float(12, outline_color.a)
	do_push_constant.encode_float(16, secondary_color.r)
	do_push_constant.encode_float(20, secondary_color.g)
	do_push_constant.encode_float(24, secondary_color.b)
	do_push_constant.encode_float(28, secondary_color.a)
	do_push_constant.encode_float(32, thickness)
	do_push_constant.encode_float(36, glow)
	do_push_constant.encode_float(40, z_shift)
	do_push_constant.encode_u32(44, flags) # Offset 4, holds up to 32 flags
	
	draw_list = rd.draw_list_begin(
		do_framebuffer,
		RenderingDevice.DRAW_DEFAULT_ALL,
		[],
		1.0,
		0,
		Rect2(area),
		RenderingDevice.OPAQUE_PASS,
	)
	
	rd.draw_list_bind_render_pipeline(draw_list, do_pipeline)
	rd.draw_list_bind_vertex_array(draw_list, scdo_vertex_array)
	rd.draw_list_bind_uniform_set(draw_list, uniform_set, 0)
	rd.draw_list_set_push_constant(draw_list, do_push_constant, do_push_constant.size())
	rd.draw_list_draw(draw_list, false, 3)
	rd.draw_list_end()
	if debug_output: rd.capture_timestamp("Outline End")
	#endregion
