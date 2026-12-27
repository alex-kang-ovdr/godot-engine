@tool
class_name YebisDofSettings
extends Resource

## Physically-based N-blade Bokeh Depth of Field with Cat's Eye, Onion Ring, and Longitudinal CA.

@export var enabled: bool = false

@export_group("Lens Optics")
@export_range(0.2, 200.0, 0.1) var focus_distance: float = 5.0
@export_range(12.0, 200.0, 1.0) var focal_length_mm: float = 50.0
@export_range(1.2, 22.0, 0.1) var f_stop: float = 2.0
@export_range(16.0, 70.0, 0.5) var sensor_width_mm: float = 36.0
@export_range(2.0, 40.0, 0.5) var max_blur_radius: float = 20.0
@export_range(0.0, 3.0, 0.05) var near_blur_scale: float = 1.0
@export_range(0.0, 3.0, 0.05) var far_blur_scale: float = 1.0

@export_group("Aperture & YEBIS Bokeh Character")
@export_range(3, 10, 1) var blade_count: int = 6
@export_range(0.0, 1.0, 0.05) var blade_curvature: float = 0.18
@export_range(0.0, 360.0, 1.0) var blade_rotation_deg: float = 12.0
@export_range(0.5, 2.0, 0.05) var anamorphic_squeeze: float = 1.0
@export_range(0.0, 1.0, 0.05) var cats_eye_strength: float = 0.48
@export_range(0.0, 1.0, 0.05) var onion_ring_strength: float = 0.35
@export_range(0.0, 1.0, 0.05) var longitudinal_ca: float = 0.28
@export_range(0.0, 4.0, 0.05) var bokeh_highlight_boost: float = 1.45
