@tool
class_name YebisGlareSettings
extends Resource

## HDR Optical Glare, Bloom, Star Streak, Anamorphic Flare, Ghost/Halo, and Lens Dirt settings.

@export var enabled: bool = true

@export_group("Bloom")
@export_range(0.0, 10.0, 0.05) var threshold: float = 1.15
@export_range(0.0, 1.0, 0.02) var soft_knee: float = 0.55
@export_range(0.0, 4.0, 0.05) var bloom_intensity: float = 0.48
@export_range(0.25, 3.0, 0.05) var bloom_radius: float = 1.25
@export var bloom_tint: Color = Color(1.0, 0.98, 0.96, 1.0)

@export_group("Anamorphic Flare")
@export_range(0.0, 4.0, 0.05) var anamorphic_intensity: float = 0.35
@export_range(1.0, 8.0, 0.25) var anamorphic_stretch: float = 4.5
@export var anamorphic_tint: Color = Color(0.55, 0.82, 1.0, 1.0)

@export_group("Star Streak (Aperture Diffraction)")
@export_range(0.0, 4.0, 0.05) var star_intensity: float = 0.42
@export_range(2, 8, 2) var star_rays: int = 6
@export_range(0.0, 180.0, 1.0) var star_angle_deg: float = 15.0
@export_range(0.2, 3.0, 0.05) var star_length: float = 1.35

@export_group("Lens Ghost & Halo")
@export_range(0.0, 4.0, 0.05) var ghost_intensity: float = 0.36
@export_range(1, 8, 1) var ghost_count: int = 5
@export_range(0.08, 0.65, 0.01) var ghost_dispersal: float = 0.28
@export_range(0.0, 2.0, 0.05) var halo_intensity: float = 0.28
@export_range(0.2, 0.8, 0.02) var halo_radius: float = 0.46
@export_range(0.0, 0.2, 0.005) var ghost_chromatic_shift: float = 0.045

@export_group("Lens Dirt")
@export_range(0.0, 4.0, 0.05) var lens_dirt_intensity: float = 0.45
@export var lens_dirt_texture: Texture2D
