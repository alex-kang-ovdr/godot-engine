extends SceneTree

const Profile := preload("../runtime/kawaii_profile.gd")

func _initialize() -> void:
	var profile := Profile.new()
	var source := {"kind": "Modifiers", "version": 6, "order": ["other", "hair"],
		"future": [1.0, 2.0], "modifiers": {
			"hair": {"rootBone": "Tail", "physicsSettings": {"damping": 0.1}, "custom": {"tag": "sample"}},
			"other": {"type": "NM.Future", "extra": {"v": 3.0}}}}
	assert(profile.decode(source))
	assert(profile.chains().size() == 1)
	assert(profile.tune("hair", "damping", 0.36))
	assert(not profile.tune("other", "damping", 0.5))
	assert(not profile.tune("hair", "timeScale", NAN))
	assert(is_equal_approx(profile.chains()[0].damping, 0.36))
	assert(is_equal_approx(source.modifiers.hair.physicsSettings.damping, 0.1))
	assert(not profile.decode({"schemaVersion": 6, "modifiers": [{"rootBone": "X", "excludeBones": 1}]}))
	assert(not profile.decode({"schemaVersion": 6, "modifiers": [{"rootBone": "X", "damping": null}]}))
	assert(not profile.decode({"schemaVersion": 5, "modifiers": []}))
	var file := "user://kawaii-%d.json" % OS.get_process_id()
	assert(profile.write_json(file) == OK)
	var saved := Profile.new()
	assert(saved.read(file))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	assert(saved.document.order == source.order and saved.document.future == source.future)
	assert(saved.document.modifiers.other == source.modifiers.other)
	assert(saved.document.modifiers.hair.custom == source.modifiers.hair.custom)
	assert(is_equal_approx(saved.chains()[0].damping, 0.36))
	assert(profile.decode({"kawaiiPhysicsChains": [{"chainId": "a", "rootBone": "Tail", "radiusCm": 4}]}))
	assert(profile.tune("a", "radius", 2.5) and is_equal_approx(profile.chains()[0].radius, 0.025))
	var count := 0
	for folder in OS.get_cmdline_user_args():
		for sample in DirAccess.get_directories_at(folder):
			var path := folder.path_join(sample).path_join("graph.modifiers.json")
			if not FileAccess.file_exists(path): continue
			if not profile.read(path):
				printerr(path, ": ", profile.error)
				quit(1)
				return
			count += profile.chains().size()
			print("PASS ", sample, " chains=", profile.chains().size())
	print("PASS profile round trip, invalid inputs, external chains=", count)
	quit()
