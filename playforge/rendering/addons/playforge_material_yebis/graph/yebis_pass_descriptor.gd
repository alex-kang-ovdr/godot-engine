@tool
class_name YebisPassDescriptor
extends RefCounted

## Declarative render pass metadata aligned with Forge-Refactoring G04 (04_Compositor_Render_Passes).

enum HistoryPolicy {
	NONE = 0,
	RESET_ON_CAMERA_CUT = 1,
}

var pass_id: StringName = &""
var reads: PackedStringArray = PackedStringArray()
var writes: PackedStringArray = PackedStringArray()
var resolution_scale: float = 1.0
var history_policy: int = HistoryPolicy.NONE
var requires_compute: bool = true
var enabled: bool = true


func _init(
	p_id: StringName = &"",
	p_reads: PackedStringArray = PackedStringArray(),
	p_writes: PackedStringArray = PackedStringArray(),
	p_scale: float = 1.0,
	p_history: int = HistoryPolicy.NONE,
	p_enabled: bool = true
) -> void:
	pass_id = p_id
	reads = p_reads
	writes = p_writes
	resolution_scale = p_scale
	history_policy = p_history
	enabled = p_enabled
