extends Resource
## Apply on setup or when the quality preset changes, not on every frame.
enum Quality { LOW, MEDIUM, HIGH }
@export var quality: Quality = Quality.HIGH
@export var interaction := true
@export var damage := true
@export var wetness := true
@export var regions := true
@export var surface := true
