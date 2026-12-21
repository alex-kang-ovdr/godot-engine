class_name KawaiiProfile
extends Resource

## Keep the source document in UE units, including fields belonging to other add-ons.
## Each SkeletonModifier3D takes a private copy of the normalized chains.
const Codec := preload("kawaii_modifiers_codec.gd")
const TUNING := {
	"damping": [0.0, 1.0], "stiffness": [0.0, 1.0], "limitAngle": [0.0, 180.0],
	"radius": [0.0, 100.0], "alpha": [0.0, 1.0], "timeScale": [0.0, 4.0],
}

@export_storage var document: Dictionary = {}
var error := ""

func read(path: String) -> bool:
	if path.get_extension().to_lower() == "glb":
		var result := Codec.extract_glb_kawaii_chains(path)
		if not result.ok:
			error = result.error
			return false
		return decode(result.extras)
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 16 * 1024 * 1024:
		error = "Cannot read modifier file (16 MiB maximum)"
		return false
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		error = "Invalid JSON at line %d" % json.get_error_line()
		return false
	return decode(json.data)

func decode(source: Dictionary) -> bool:
	var parsed := Codec.parse_document(source)
	if not parsed.ok or parsed.modifiers.is_empty():
		error = parsed.error if not parsed.ok else "No Kawaii chains"
		return false
	document = source.duplicate(true)
	error = ""
	emit_changed()
	return true

func chains() -> Array:
	return Codec.parse_document(document).modifiers

func tune(id: String, key: String, value: float) -> bool:
	if not TUNING.has(key) or not is_finite(value):
		return false
	var records = document.get("modifiers", document.get("kawaiiPhysicsChains", []))
	var record: Dictionary = {}
	if records is Dictionary:
		record = records.get(id, {})
	else:
		var parsed := Codec.parse_document(document)
		var index: int = parsed.order.find(id)
		if index >= 0:
			record = records[index]
	if record.is_empty() or not Codec.is_kawaii_type(record.get("type")):
		return false
	if not record.has(key) and key in ["stiffness", "damping", "limitAngle", "radius"]:
		record = record.get("physicsSettings", record.get("physics", record))
	if key == "radius" and not record.has(key) and record.has("radiusCm"):
		key = "radiusCm"
	var bounds: Array = TUNING["radius" if key == "radiusCm" else key]
	record[key] = clampf(value, bounds[0], bounds[1])
	emit_changed()
	return true

func write_json(path: String) -> Error:
	if document.is_empty() or path.get_extension().to_lower() != "json":
		return ERR_INVALID_PARAMETER
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(document, "\t", false, true) + "\n")
	file.flush()
	return file.get_error()
