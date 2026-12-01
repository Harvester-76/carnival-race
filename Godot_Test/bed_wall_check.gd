extends SceneTree

# Bed (strata) shading check on the test wall: the project material with the
# bed effect off and on, at several distances and from above.
const MAT_FACTORY := preload("res://terrain/terrain_material_factory.gd")
const LAYER_STACK := preload("res://terrain/canyon_terrain_stack.tres")
const OUT := "/tmp/terrain_beds"

func _init() -> void:
	call_deferred("_run")

func _shot(mat: Material, y_center: float, dist: float, pitch_up: float, tag: String) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.36, 0.26)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.7, 0.95)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.62, 0.42, 0.29)
	env.fog_density = 0.00012
	we.environment = env
	vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 35, 0)
	sun.light_color = Color(1.0, 0.9, 0.75)
	sun.light_energy = 1.3
	vp.add_child(sun)
	var wall := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(12000, 12000)
	wall.mesh = quad
	wall.material_override = mat
	wall.position = Vector3(0, y_center, 0)
	vp.add_child(wall)
	var cam := Camera3D.new()
	cam.far = 20000.0
	cam.fov = 75.0
	var target := Vector3(0, y_center, 0)
	vp.add_child(cam)
	cam.look_at_from_position(target + Vector3(0, dist * pitch_up, dist), target, Vector3.UP)
	cam.make_current()
	for i in 8:
		await process_frame
	var img := vp.get_texture().get_image()
	img.save_png("%s/%s.png" % [OUT, tag])
	print("saved ", tag)
	vp.queue_free()
	await process_frame
	await process_frame

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var stack: TerrainLayerStack = LAYER_STACK
	var info: Dictionary = MAT_FACTORY._build_bed_lut(stack)
	print("BEDS count=%d range=%.0f..%.0f" % [info["beds"], info["y0"], info["y1"]])
	var off := MAT_FACTORY.create_material(stack)
	off.set_shader_parameter("bed_bevel", 0.0)
	off.set_shader_parameter("bed_darkening", 0.0)
	off.set_shader_parameter("bed_shadow", 0.0)
	var on := MAT_FACTORY.create_material(stack)
	for v in [["mid", 1800.0, 400.0, 0.0], ["far", 1800.0, 1500.0, 0.0], ["above", 1800.0, 1500.0, 0.5]]:
		await _shot(off, v[1], v[2], v[3], "off_" + String(v[0]))
		await _shot(on, v[1], v[2], v[3], "on_" + String(v[0]))
	print("DONE")
	quit(0)
