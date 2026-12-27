@tool
class_name YebisMotionLensSettings
extends Resource

## Motion Blur (Per-Object JFA / Camera Depth) and Optical Lens Aberrations (CA, Distortion, Vignette, Halation, Grain).

@export_group("Motion Blur")
@export var motion_blur_enabled: bool = false
@export_range(0.0, 360.0, 5.0) var shutter_angle: float = 180.0
@export_range(4, 16, 2) var motion_blur_samples: int = 10
@export_range(0.01, 0.25, 0.005) var max_velocity: float = 0.09
@export_range(0.25, 3.0, 0.05) var velocity_scale: float = 1.35

@export_group("Optical Lens & Film")
@export_range(0.0, 0.03, 0.0005) var radial_ca_intensity: float = 0.0035
@export_range(-0.35, 0.35, 0.01) var lens_distortion: float = -0.025
@export_range(0.0, 1.5, 0.02) var vignette_intensity: float = 0.32
@export_range(0.2, 2.0, 0.05) var vignette_roundness: float = 0.85
@export_range(0.0, 1.5, 0.02) var halation_intensity: float = 0.22
@export_range(0.5, 4.0, 0.05) var halation_threshold: float = 1.25
@export_range(0.0, 0.15, 0.002) var film_grain_intensity: float = 0.018
@export_range(0.5, 3.0, 0.1) var film_grain_size: float = 1.1
