@tool
class_name YebisExposureSettings
extends Resource

## 64-bin Log-Luminance Histogram Auto Exposure and asymmetric adaptation settings.

@export var auto_exposure_enabled: bool = true
@export_range(-8.0, 8.0, 0.1) var min_ev: float = -2.5
@export_range(-4.0, 12.0, 0.1) var max_ev: float = 4.5
@export_range(0.0, 0.45, 0.01) var low_percentile: float = 0.10
@export_range(0.55, 1.0, 0.01) var high_percentile: float = 0.90
@export_range(-4.0, 4.0, 0.05) var exposure_compensation_ev: float = 0.0
@export_range(0.1, 20.0, 0.1) var speed_up: float = 3.2
@export_range(0.1, 20.0, 0.1) var speed_down: float = 1.4
@export_range(0.0, 1.0, 0.05) var center_weight: float = 0.55
@export_range(0.05, 4.0, 0.05) var key_value: float = 1.05
