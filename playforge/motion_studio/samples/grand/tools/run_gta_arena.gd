extends SceneTree

# Launches MotionStudio with Grand.json (GrandCourse) + GrandPartner.character.json (Bladesman NPC AI)
# facing head-on with Player Bot (BotRole=1) vs NPC AI (BotRole=2) playing immediately!

var _nm_provider: Node = null

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	_nm_provider = load("res://addons/motion_studio_nm/provider.gd").new()
	root.add_child(_nm_provider)

	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()

	if not studio.open_preset("Grand.json"):
		printerr("FAIL open Grand.json: ", studio.failure)
		quit(1)
		return
	await process_frame

	var p1 = studio.builder.actor
	var res: Dictionary = studio.add_scene_character("GrandPartner.character.json", Vector3(-1.2, 0.0, -1.2), -90.0)
	if not bool(res.get("ok", false)):
		printerr("FAIL add GrandPartner: ", res)
		quit(1)
		return
	var p2 = res.actor
	p1.position = Vector3(1.2, 0.0, -1.2)
	p1.rotation_degrees.y = 90.0
	p2.position = Vector3(-1.2, 0.0, -1.2)
	p2.rotation_degrees.y = -90.0

	studio.hat_camera.mode = studio.hat_camera.CameraMode.TRACKING
	studio.hat_camera.yaw = 0.08
	studio.hat_camera.pitch = 0.24
	studio.hat_camera.distance = 5.4
	studio.hat_camera.has_last_actor_pos = false
	studio.action("play")
	await process_frame
	p1.set_variable("BotRole", 1) # Player Bot (with overhead lift & vault-wall throw!)
	p2.set_variable("BotRole", 2) # NPC AI (Bladesman, dodges & retreats to cover)
	print("GTA ARENA STARTED: Grand (PlayerBot) vs GrandPartner (NPC AI) on GrandCourse")
