class_name ShaderLoader
extends RefCounted

## Load GLSL from a specific resource path
## Returns:
##  null: failed to load or compile shader
##  RDShaderSPIRV: compiled shader
static func _load_glsl_from_file(path : String, rd : RenderingDevice, hot_reload : bool) -> RDShaderSPIRV:
	var spirv : RDShaderSPIRV
	
	# hot-reload of shaders via RDShaderFile does not work by default. See
	# https://github.com/godotengine/godot/issues/110468 for details.
	if hot_reload:
		# Manually reload & compile the shader using RDShaderSource
		var lines := []
		if not FileAccess.file_exists(path):
			push_error("_load_glsl_from_file() file not found: ", path)
			return null
		
		var file := FileAccess.open(path, FileAccess.READ)
		if not file:
			push_error("_load_glsl_from_file() failed to open `", path, "`: ", FileAccess.get_open_error())
			return null
		
		while not file.eof_reached():
			lines.append(file.get_line())
		
		file.close()
		
		var source := RDShaderSource.new()
		source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
		source.source_vertex = ""
		source.source_fragment = ""
		source.source_compute = ""
		
		var type : String = ""
		for line in lines:
			if line == "#[vertex]":
				type = "vertex"
			elif line == "#[fragment]":
				type = "fragment"
			elif line == "#[compute]":
				type = "compute"
			elif type == "vertex":
				source.source_vertex += line + "\n"
			elif type == "fragment":
				source.source_fragment += line + "\n"
			elif type == "compute":
				source.source_compute += line + "\n"
		spirv = rd.shader_compile_spirv_from_source(source)
	else:
		var shader_file: RDShaderFile = ResourceLoader.load(path)
		if not shader_file:
			push_error("Couldn't load a shader file for ", path)
			return null
		spirv = shader_file.get_spirv()
	if spirv.compile_error_vertex != "":
		push_error("Failed to compile shader: ", path, "\n",
				   spirv.compile_error_vertex)
		return null
	if spirv.compile_error_fragment != "":
		push_error("Failed to compile shader: ", path, "\n",
				   spirv.compile_error_fragment)
		return null
	if spirv.compile_error_compute != "":
		push_error("Failed to compile shader: ", path, "\n",
				   spirv.compile_error_compute)
		return null
	return spirv
