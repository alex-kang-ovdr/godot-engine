@tool
class_name YebisLocalExposureSettings
extends Resource

## UE 5.6+ style Local Exposure preserving shadow and highlight contrast in high dynamic range scenes.

@export var enabled: bool = true
@export_range(0.2, 2.0, 0.05) var highlight_contrast: float = 0.68
@export_range(0.2, 2.0, 0.05) var shadow_contrast: float = 0.78
@export_range(0.0, 2.0, 0.05) var detail_strength: float = 1.15
@export_range(-2.0, 2.0, 0.05) var middle_grey_bias: float = 0.0
