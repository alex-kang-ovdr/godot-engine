extends HBoxContainer

const NAMES := {
	"ten_white": "White", "ten_pro": "Pro Pleats", "ten_flower": "Red Flower",
	"ten_xmas": "Christmas", "ten_slam": "Grand Slam", "ten_hanbok": "Hanbok",
	"ten_ace": "Ace 008", "ten_petite": "Petite 11",
	"ten_power": "Power", "ten_sport": "Sporty", "ten_jacket": "Jacket", "ten_chic": "Chic 012"
}
signal changed
var choices: Array[OptionButton] = []
var enabled := true

func setup(actors: Array) -> void:
	position = Vector2(255, 26)
	add_theme_constant_override("separation", 6)
	for i in 2:
		var menu := OptionButton.new()
		choices.append(menu)
		menu.name = "Preset" + "AB"[i]
		menu.focus_mode = Control.FOCUS_NONE
		menu.fit_to_longest_item = false
		menu.custom_minimum_size = Vector2(168, 38)
		menu.get_popup().prefer_native_menu = false
		add_child(menu)
		menu.add_separator("Outfit + Hair")
		for role in NAMES:
			if role == "ten_power": menu.add_separator("Hair only")
			if not FileAccess.file_exists("res://local/nm/" + role + ".glb") or not FileAccess.file_exists("res://local/nm/" + role + ".json"):
				continue
			menu.add_item("AB"[i] + "   " + NAMES[role])
			menu.set_item_metadata(menu.item_count - 1, role)
			if actors[i].avatar.source == role: menu.select(menu.item_count - 1)
		menu.item_selected.connect(_select.bind(menu, actors[i]))
	var toggle := Button.new()
	toggle.name = "Cloth"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.custom_minimum_size.x = 108
	toggle.text = "Cloth ON"
	toggle.pressed.connect(func():
		enabled = not enabled
		toggle.text = "Cloth ON" if enabled else "Cloth OFF"
		for actor in actors:
			actor.avatar.cloth.active = enabled
			actor.avatar.cloth.reset_dynamics()
	)
	add_child(toggle)

func _select(index: int, menu: OptionButton, actor) -> void:
	var role = menu.get_item_metadata(index)
	if not role or role == actor.avatar.source: return
	var skin = preload("avatar.gd").new()
	actor.add_child(skin)
	if not skin.load_skin(role) or not skin.cloth:
		skin.queue_free()
		for old in menu.item_count:
			if menu.get_item_metadata(old) == actor.avatar.source: menu.select(old)
		push_warning("Could not activate TEN Cloth preset " + str(role))
		return
	skin.cloth.active = enabled
	actor.avatar.hide()
	actor.avatar.queue_free()
	actor.avatar = skin
	changed.emit()
