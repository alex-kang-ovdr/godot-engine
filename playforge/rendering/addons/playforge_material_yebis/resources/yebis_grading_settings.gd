@tool
class_name YebisGradingSettings
extends Resource

## Color Grading parameters baked into 32^3 3D LUT (Desktop) and 1024x32 2D Strip LUT (Mobile/GLES3).

@export var enabled: bool = true
@export_range(2500.0, 11000.0, 50.0) var temperature_kelvin: float = 6500.0
@export_range(-1.0, 1.0, 0.02) var tint: float = 0.0
@export_range(0.0, 2.0, 0.02) var saturation: float = 1.06
@export_range(0.5, 1.8, 0.02) var contrast: float = 1.05
@export var lift: Color = Color(1.0, 1.0, 1.0, 0.0)
@export var gamma: Color = Color(1.0, 1.0, 1.0, 0.0)
@export var gain: Color = Color(1.0, 1.0, 1.0, 0.0)
@export var split_shadow_color: Color = Color(0.92, 0.97, 1.05, 1.0)
@export var split_highlight_color: Color = Color(1.04, 0.99, 0.93, 1.0)
@export_range(-1.0, 1.0, 0.05) var split_balance: float = 0.0
@export_range(0.0, 1.0, 0.05) var split_strength: float = 0.25
@export_file("*.cube") var cube_lut_path: String = ""
@export_range(0.0, 1.0, 0.05) var lut_strength: float = 1.0
