extends RefCounted
## Pure PhysicsServer3D + MultiMeshInstance3D builder for ALL 92 PhysicsTests demos (#0..#91).
## Runs identically across Godot-Forge, Godot-Havok 2025, and Godot-Stock 4.7.2 on Windows & Android.

const DemosBasicJoints = preload("res://scripts/demos_basic_joints.gd")
const DemosPerf = preload("res://scripts/demos_perf.gd")
const DemosRayHavok = preload("res://scripts/demos_ray_havok.gd")

const BENCH10_IDS: Array[int] = [34, 41, 42, 45, 46, 71, 77, 81, 83, 85]

const DEMO_LIST := [
	# Basic (0..14)
	{"id": 0,  "name": "#00 A Falling Box", "ticks": 160, "cam_pos": Vector3(0, 8, 16), "cam_tgt": Vector3(0, 3, 0)},
	{"id": 1,  "name": "#01 Falling Convex Shapes on Mesh", "ticks": 180, "cam_pos": Vector3(0, 10, 18), "cam_tgt": Vector3(0, 3, 0)},
	{"id": 2,  "name": "#02 Varying Restitution", "ticks": 200, "cam_pos": Vector3(0, 8, 16), "cam_tgt": Vector3(0, 3, 0)},
	{"id": 3,  "name": "#03 Varying Friction (Cubes)", "ticks": 200, "cam_pos": Vector3(0, 10, 18), "cam_tgt": Vector3(0, 3, 2)},
	{"id": 4,  "name": "#04 Varying Friction (Slabs)", "ticks": 200, "cam_pos": Vector3(0, 10, 18), "cam_tgt": Vector3(0, 3, 2)},
	{"id": 5,  "name": "#05 Varying Friction (Poles)", "ticks": 200, "cam_pos": Vector3(0, 12, 20), "cam_tgt": Vector3(0, 4, 2)},
	{"id": 6,  "name": "#06 Friction Test (24 Radial Boxes)", "ticks": 180, "cam_pos": Vector3(0, 18, 24), "cam_tgt": Vector3(0, 1, 0)},
	{"id": 7,  "name": "#07 Tilted Box Along Axis", "ticks": 160, "cam_pos": Vector3(0, 10, 18), "cam_tgt": Vector3(0, 3, 0)},
	{"id": 8,  "name": "#08 Friction on Varying Slopes", "ticks": 180, "cam_pos": Vector3(0, 12, 26), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 9,  "name": "#09 Sliding Box on Inclined Box", "ticks": 200, "cam_pos": Vector3(11, 12, -9), "cam_tgt": Vector3(0, 7, -15)},
	{"id": 10, "name": "#10 Sliding Box on Inclined Plane", "ticks": 200, "cam_pos": Vector3(11, 12, -9), "cam_tgt": Vector3(0, 7, -15)},
	{"id": 11, "name": "#11 Box Sliding on Wedge on Mesh", "ticks": 200, "cam_pos": Vector3(11, 12, -9), "cam_tgt": Vector3(0, 7, -15)},
	{"id": 12, "name": "#12 Penetration Recovery", "ticks": 180, "cam_pos": Vector3(0, 8, 18), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 13, "name": "#13 Plunger (Normal Quality)", "ticks": 200, "cam_pos": Vector3(0, 16, 22), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 14, "name": "#14 Plunger (Critical CCD)", "ticks": 200, "cam_pos": Vector3(0, 16, 22), "cam_tgt": Vector3(0, 8, 0)},
	# Joints (15..19)
	{"id": 15, "name": "#15 30-Link Chain", "ticks": 200, "cam_pos": Vector3(-14, 34, 42), "cam_tgt": Vector3(-14, 29, 0)},
	{"id": 16, "name": "#16 30-Link Suspension Bridge", "ticks": 200, "cam_pos": Vector3(0, 23, 28), "cam_tgt": Vector3(0, 19, 0)},
	{"id": 17, "name": "#17 Slider Crank Mechanism", "ticks": 200, "cam_pos": Vector3(0, 14, 24), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 18, "name": "#18 Heavy Box (m=500) on Light Rope", "ticks": 180, "cam_pos": Vector3(0, 12, 20), "cam_tgt": Vector3(0, 10, 0)},
	{"id": 19, "name": "#19 Heavy Box Swinging on Rope", "ticks": 180, "cam_pos": Vector3(2, 14, 20), "cam_tgt": Vector3(2, 11, 0)},
	# Performance-Pyramid (20..39)
	{"id": 20, "name": "#20 1 Pyramid (H=10, 55 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 10, 22), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 21, "name": "#21 2 Pyramids (H=10, 110 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 12, 24), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 22, "name": "#22 3 Pyramids (H=10, 165 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 12, 26), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 23, "name": "#23 5 Pyramids (H=10, 275 Boxes)", "ticks": 180, "cam_pos": Vector3(14, 14, 28), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 24, "name": "#24 10 Pyramids (H=10, 550 Boxes)", "ticks": 180, "cam_pos": Vector3(22, 18, 34), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 25, "name": "#25 1 Pyramid (H=20, 210 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 16, 36), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 26, "name": "#26 2 Pyramids (H=20, 420 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 18, 38), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 27, "name": "#27 3 Pyramids (H=20, 630 Boxes)", "ticks": 180, "cam_pos": Vector3(12, 18, 40), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 28, "name": "#28 5 Pyramids (H=20, 1050 Boxes)", "ticks": 180, "cam_pos": Vector3(20, 20, 44), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 29, "name": "#29 10 Pyramids (H=20, 2100 Boxes)", "ticks": 180, "cam_pos": Vector3(26, 22, 48), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 30, "name": "#30 1 Pyramid (H=30, 465 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 22, 52), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 31, "name": "#31 2 Pyramids (H=30, 930 Boxes)", "ticks": 180, "cam_pos": Vector3(0, 24, 54), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 32, "name": "#32 3 Pyramids (H=30, 1395 Boxes)", "ticks": 180, "cam_pos": Vector3(14, 24, 54), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 33, "name": "#33 5 Pyramids (H=30, 2325 Boxes)", "ticks": 180, "cam_pos": Vector3(20, 26, 56), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 34, "name": "#34 10 Pyramids (H=30, 4650 Boxes)", "ticks": 200, "cam_pos": Vector3(0, 26, 58), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 35, "name": "#35 5 Pyramids (H=5, 75 Boxes)", "ticks": 160, "cam_pos": Vector3(12, 10, 20), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 36, "name": "#36 10 Pyramids (H=5, 150 Boxes)", "ticks": 160, "cam_pos": Vector3(16, 12, 26), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 37, "name": "#37 20 Pyramids (H=5, 300 Boxes)", "ticks": 160, "cam_pos": Vector3(24, 16, 36), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 38, "name": "#38 30 Pyramids (H=5, 450 Boxes)", "ticks": 160, "cam_pos": Vector3(30, 20, 46), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 39, "name": "#39 50 Pyramids (H=5, 750 Boxes)", "ticks": 160, "cam_pos": Vector3(38, 24, 60), "cam_tgt": Vector3(0, 2, 0)},
	# Performance-Boxes / Convex / Mesh / Joints / Compound (40..64)
	{"id": 40, "name": "#40 3200 Falling Boxes (Open Floor)", "ticks": 200, "cam_pos": Vector3(26, 28, 30), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 41, "name": "#41 3200 Falling Boxes in Basket", "ticks": 200, "cam_pos": Vector3(26, 28, 30), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 42, "name": "#42 1024 Toothpicks in Basket (Normal)", "ticks": 200, "cam_pos": Vector3(22, 22, 26), "cam_tgt": Vector3(0, 6, 0)},
	{"id": 43, "name": "#43 1024 Toothpicks in Basket (CCD)", "ticks": 200, "cam_pos": Vector3(22, 22, 26), "cam_tgt": Vector3(0, 6, 0)},
	{"id": 44, "name": "#44 1280 Mixed Convex Shapes in Basket", "ticks": 200, "cam_pos": Vector3(24, 24, 28), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 45, "name": "#45 1024 Falling Capsules in Basket", "ticks": 200, "cam_pos": Vector3(22, 24, 26), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 46, "name": "#46 1024 Falling Convex Meshes", "ticks": 200, "cam_pos": Vector3(22, 24, 26), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 47, "name": "#47 1024 Random Convex Meshes in Basket", "ticks": 200, "cam_pos": Vector3(22, 24, 26), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 48, "name": "#48 1600 Convex Falling Randomly on Mesh", "ticks": 200, "cam_pos": Vector3(0, 38, 56), "cam_tgt": Vector3(0, 6, 0)},
	{"id": 49, "name": "#49 100 Heavy Boxes on 1600 Convex (Normal)", "ticks": 200, "cam_pos": Vector3(0, 42, 62), "cam_tgt": Vector3(0, 10, 0)},
	{"id": 50, "name": "#50 100 Heavy Boxes on 1600 Convex (CCD)", "ticks": 200, "cam_pos": Vector3(0, 42, 62), "cam_tgt": Vector3(0, 10, 0)},
	{"id": 51, "name": "#51 1600 Convex on Irregular Mesh", "ticks": 200, "cam_pos": Vector3(0, 38, 56), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 52, "name": "#52 1600 Convex Regularly on Mesh", "ticks": 200, "cam_pos": Vector3(0, 38, 56), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 53, "name": "#53 100 Revolute Joint Chains (L=5)", "ticks": 180, "cam_pos": Vector3(0, 26, 44), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 54, "name": "#54 400 Revolute Joint Chains (L=5)", "ticks": 180, "cam_pos": Vector3(0, 36, 62), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 55, "name": "#55 400 Revolute Joint Chains (L=10)", "ticks": 180, "cam_pos": Vector3(0, 42, 72), "cam_tgt": Vector3(0, 14, 0)},
	{"id": 56, "name": "#56 100 Spherical Joint Chains (L=5)", "ticks": 180, "cam_pos": Vector3(0, 26, 44), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 57, "name": "#57 400 Spherical Joint Chains (L=5)", "ticks": 180, "cam_pos": Vector3(0, 36, 62), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 58, "name": "#58 400 Spherical Joint Chains (L=10)", "ticks": 180, "cam_pos": Vector3(0, 42, 72), "cam_tgt": Vector3(0, 14, 0)},
	{"id": 59, "name": "#59 Compound Asteroids Around Planet", "ticks": 200, "cam_pos": Vector3(0, 18, 44), "cam_tgt": Vector3(0, 0, 0)},
	{"id": 60, "name": "#60 1600 Convex on Bumpy Plane (Welding)", "ticks": 200, "cam_pos": Vector3(0, 46, 70), "cam_tgt": Vector3(0, 16, 0)},
	{"id": 61, "name": "#61 1600 Convex on Bumpy Plane (Debris)", "ticks": 200, "cam_pos": Vector3(0, 46, 70), "cam_tgt": Vector3(0, 16, 0)},
	{"id": 62, "name": "#62 1600 Convex Inside Overlapping AABBs", "ticks": 180, "cam_pos": Vector3(0, 56, 95), "cam_tgt": Vector3(0, 6, 0)},
	{"id": 63, "name": "#63 1600 Convex in Triangle Soup (Normal)", "ticks": 200, "cam_pos": Vector3(0, 46, 86), "cam_tgt": Vector3(0, 6, 0)},
	{"id": 64, "name": "#64 1600 Convex in Triangle Soup (CCD)", "ticks": 200, "cam_pos": Vector3(0, 46, 86), "cam_tgt": Vector3(0, 6, 0)},
	# Particle (65)
	{"id": 65, "name": "#65 Particle Test (Zigzag Planes)", "ticks": 200, "cam_pos": Vector3(0, 14, 24), "cam_tgt": Vector3(0, 10, 0)},
	# Compounds (66..68)
	{"id": 66, "name": "#66 Simple Compound Shape Falling", "ticks": 160, "cam_pos": Vector3(0, 8, 14), "cam_tgt": Vector3(0, 3, 0)},
	{"id": 67, "name": "#67 1024 Simple Compounds in Basket", "ticks": 200, "cam_pos": Vector3(24, 24, 28), "cam_tgt": Vector3(0, 8, 0)},
	{"id": 68, "name": "#68 128 Complicated 10-Part Compounds", "ticks": 200, "cam_pos": Vector3(24, 26, 30), "cam_tgt": Vector3(0, 8, 0)},
	# Raycast (69..74)
	{"id": 69, "name": "#69 200 Rays on Rotating Convex Shapes", "ticks": 180, "cam_pos": Vector3(0, 10, 18), "cam_tgt": Vector3(0, 5, 0)},
	{"id": 70, "name": "#70 1000 Rays Moving Over 5K-Tri Mesh", "ticks": 180, "cam_pos": Vector3(0, 52, 72), "cam_tgt": Vector3(0, 0, 0)},
	{"id": 71, "name": "#71 1000 Rays Across 20K-Tri Mesh", "ticks": 180, "cam_pos": Vector3(0, 48, 62), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 72, "name": "#72 1000 Rays Across Mesh & 361 Cylinders", "ticks": 180, "cam_pos": Vector3(0, 48, 64), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 73, "name": "#73 1000 Rays Moving Over 3200 Boxes", "ticks": 180, "cam_pos": Vector3(0, 58, 76), "cam_tgt": Vector3(0, 18, 0)},
	{"id": 74, "name": "#74 1000 Rays Shooting Into 3200 Boxes", "ticks": 180, "cam_pos": Vector3(0, 58, 76), "cam_tgt": Vector3(0, 18, 0)},
	# CollisionProfile (75..76)
	{"id": 75, "name": "#75 TeamProfile Collide Test (RGB Floors)", "ticks": 240, "cam_pos": Vector3(0, 20, 32), "cam_tgt": Vector3(0, 12, 0)},
	{"id": 76, "name": "#76 TeamProfile Overlap Test (RGB Freeze)", "ticks": 240, "cam_pos": Vector3(0, 20, 32), "cam_tgt": Vector3(0, 12, 0)},
	# Havok SDK Stress & Destruction (77..85)
	{"id": 77, "name": "#77 Ragdoll Crowd (200 Ragdolls, 2200 Bodies)", "ticks": 200, "cam_pos": Vector3(0, 18, 34), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 78, "name": "#78 Fast Car Hitting Ragdolls & Stairs", "ticks": 240, "cam_pos": Vector3(0, 14, 28), "cam_tgt": Vector3(4, 3, -2)},
	{"id": 79, "name": "#79 Raycast Vehicle Fleet (64 Cars, Mesh)", "ticks": 220, "cam_pos": Vector3(0, 42, 68), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 80, "name": "#80 Articulated 10-Wheel Trucks (16 Trucks)", "ticks": 220, "cam_pos": Vector3(36, 22, 42), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 81, "name": "#81 Character Crowd (1024 Capsules on Mesh)", "ticks": 200, "cam_pos": Vector3(0, 32, 54), "cam_tgt": Vector3(0, 2, 0)},
	{"id": 82, "name": "#82 Character Stairs, Slopes & Sweepers", "ticks": 220, "cam_pos": Vector3(0, 22, 40), "cam_tgt": Vector3(0, 3, 2)},
	{"id": 83, "name": "#83 Breakable Anchored 3-Walls (BFS, 720 Bricks)", "ticks": 220, "cam_pos": Vector3(18, 12, 26), "cam_tgt": Vector3(0, 4.5, 0)},
	{"id": 84, "name": "#84 Structural Building Collapse (8-Floor Tower)", "ticks": 240, "cam_pos": Vector3(22, 16, 26), "cam_tgt": Vector3(0, 8.5, 0)},
	{"id": 85, "name": "#85 Breakable Arch Bridge & Voronoi Pillars", "ticks": 240, "cam_pos": Vector3(18, 14, 28), "cam_tgt": Vector3(0, 4.5, 0)},
	# ISMProfile Voxel Terrain Drop & Blast Stress (86..91)
	{"id": 86, "name": "#86 ISMProfile Size 24 Voxel Drop (629 Boxes)", "ticks": 480, "cam_pos": Vector3(-18, 26, 22), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 87, "name": "#87 ISMProfile Size 24 Voxel Blast (629 Boxes, t=1.5s)", "ticks": 480, "cam_pos": Vector3(-18, 26, 22), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 88, "name": "#88 ISMProfile Size 64 Voxel Drop (4,149 Boxes)", "ticks": 480, "cam_pos": Vector3(-44, 62, 52), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 89, "name": "#89 ISMProfile Size 64 Voxel Blast (4,149 Boxes, t=1.5s)", "ticks": 480, "cam_pos": Vector3(-44, 62, 52), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 90, "name": "#90 ISMProfile Size 144 Voxel Drop (21,319 Boxes)", "ticks": 480, "cam_pos": Vector3(-94, 130, 108), "cam_tgt": Vector3(0, 4, 0)},
	{"id": 91, "name": "#91 ISMProfile Size 144 Voxel Blast (21,319 Boxes, t=1.5s)", "ticks": 480, "cam_pos": Vector3(-94, 130, 108), "cam_tgt": Vector3(0, 4, 0)},
	# Theo Jansen Strandbeest Closed-Loop Linkage (92)
	{"id": 92, "name": "#92 Theo Jansen Strandbeest & Animaris Percipiere", "ticks": 360, "cam_pos": Vector3(5.5, 6.2, 18.5), "cam_tgt": Vector3(2.0, 2.0, 0.0)},
]

# Render groups: 0=Box, 1=Capsule, 2=Sphere, 3=Convex(Ico/Voronoi), 4=Cylinder, 5=Cone, 6=Wedge
const SHAPE_BOX := 0
const SHAPE_CAPSULE := 1
const SHAPE_SPHERE := 2
const SHAPE_CONVEX := 3
const SHAPE_CYLINDER := 4
const SHAPE_CONE := 5
const SHAPE_WEDGE := 6
const SHAPE_GROUP_COUNT := 7

var space_rid: RID
var active_root: Node3D = null
var shape_rids: Array[RID] = []
var body_rids: Array[RID] = []
var joint_rids: Array[RID] = []

# Per-body primary render metadata (parallel arrays for fast MultiMesh sync)
var body_group: PackedInt32Array = PackedInt32Array()
var body_slot: PackedInt32Array = PackedInt32Array()
var body_scale: PackedVector3Array = PackedVector3Array()
var body_dynamic: PackedByteArray = PackedByteArray()

# Extra sub-shape visual instances attached to compound bodies: [{body_idx, group, slot, local_xf, scale}]
var compound_visuals: Array[Dictionary] = []

var group_counts := [0, 0, 0, 0, 0, 0, 0]
var group_colors: Array[PackedColorArray] = [PackedColorArray(), PackedColorArray(), PackedColorArray(), PackedColorArray(), PackedColorArray(), PackedColorArray(), PackedColorArray()]
var group_mm: Array[MultiMesh] = [null, null, null, null, null, null, null]
var group_mmi: Array[MultiMeshInstance3D] = [null, null, null, null, null, null, null]
var group_sync_rids: Array[PackedInt64Array] = [PackedInt64Array(), PackedInt64Array(), PackedInt64Array(), PackedInt64Array(), PackedInt64Array(), PackedInt64Array(), PackedInt64Array()]
var group_sync_scales: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array(), PackedVector3Array(), PackedVector3Array(), PackedVector3Array(), PackedVector3Array(), PackedVector3Array()]
var group_sync_colors_rgba: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
var _batch_sync_cls: StringName = &""
var _batch_sync_checked := false
var extra_nodes: Array[Node3D] = []

var active_demo_id := 85
var dynamic_body_count := 0
var last_ray_hits := 0
var last_query_ms := 0.0
var allow_sleep := false
var rng := RandomNumberGenerator.new()

# Shared cached templates
var convex_ico_verts: PackedVector3Array = PackedVector3Array()
var voronoi_shard_shapes: Array[RID] = []
var voronoi_shard_scales: Array[Vector3] = []
var ico_mesh: ArrayMesh = null
var voronoi_mesh: ArrayMesh = null
var wedge_mesh: ArrayMesh = null

# Per-demo dynamic state buckets (cleared on cleanup)
var demo_state: Dictionary = {}
var ray_origins: PackedVector3Array = PackedVector3Array()
var ray_ends: PackedVector3Array = PackedVector3Array()
var ray_vis_mesh: ImmediateMesh = null
var ray_vis_node: MeshInstance3D = null
var break_bricks: Array[Dictionary] = []
var break_pillars: Array[Dictionary] = []
var projectile_schedule: Array = []


func _init() -> void:
	_build_convex_templates()


static func get_demo_meta(demo_id: int) -> Dictionary:
	for d in DEMO_LIST:
		if int(d.id) == demo_id:
			return d
	return DEMO_LIST[0]


func _build_convex_templates() -> void:
	var phi := (1.0 + sqrt(5.0)) * 0.5
	var raw := [
		Vector3(-1, phi, 0), Vector3(1, phi, 0), Vector3(-1, -phi, 0), Vector3(1, -phi, 0),
		Vector3(0, -1, phi), Vector3(0, 1, phi), Vector3(0, -1, -phi), Vector3(0, 1, -phi),
		Vector3(phi, 0, -1), Vector3(phi, 0, 1), Vector3(-phi, 0, -1), Vector3(-phi, 0, 1),
	]
	convex_ico_verts.clear()
	for v in raw:
		convex_ico_verts.append((v as Vector3).normalized() * 0.5)
	var faces := [
		[0,11,5],[0,5,1],[0,1,7],[0,7,10],[0,10,11],
		[1,5,9],[5,11,4],[11,10,2],[10,7,6],[7,1,8],
		[3,9,4],[3,4,2],[3,2,6],[3,6,8],[3,8,9],
		[4,9,5],[2,4,11],[6,2,10],[8,6,7],[9,8,1],
	]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in faces:
		var a := convex_ico_verts[f[0]]
		var b := convex_ico_verts[f[1]]
		var c := convex_ico_verts[f[2]]
		var n := (c - a).cross(b - a).normalized()
		st.set_normal(n)
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
	ico_mesh = st.commit()
	voronoi_mesh = ico_mesh

	# Unit wedge matching _make_wedge_convex_shape(1, 1, 1)
	var wv := [
		Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5),
		Vector3(-0.5, -0.5,  0.5), Vector3(0.5, -0.5,  0.5),
		Vector3(-0.5,  0.5, -0.5), Vector3(0.5,  0.5, -0.5),
	]
	var wf := [
		[0, 1, 3], [0, 3, 2], # bottom
		[0, 4, 5], [0, 5, 1], # back (-z)
		[4, 2, 3], [4, 3, 5], # sloped top
		[0, 2, 4],            # left (-x)
		[1, 5, 3],            # right (+x)
	]
	var wst := SurfaceTool.new()
	wst.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in wf:
		var a: Vector3 = wv[f[0]]
		var b: Vector3 = wv[f[1]]
		var c: Vector3 = wv[f[2]]
		var n := (c - a).cross(b - a).normalized()
		wst.set_normal(n)
		wst.add_vertex(a)
		wst.add_vertex(b)
		wst.add_vertex(c)
	wedge_mesh = wst.commit()


func cleanup(root: Node3D) -> void:
	var ps := PhysicsServer3D
	for j in joint_rids:
		if j.is_valid():
			ps.free_rid(j)
	joint_rids.clear()
	for b in body_rids:
		if b.is_valid():
			ps.free_rid(b)
	body_rids.clear()
	for s in shape_rids:
		if s.is_valid():
			ps.free_rid(s)
	shape_rids.clear()
	voronoi_shard_shapes.clear()
	voronoi_shard_scales.clear()

	for i in range(SHAPE_GROUP_COUNT):
		if group_mmi[i] != null and is_instance_valid(group_mmi[i]):
			group_mmi[i].queue_free()
		group_mmi[i] = null
		group_mm[i] = null
		group_counts[i] = 0
		group_colors[i] = PackedColorArray()
		group_sync_rids[i] = PackedInt64Array()
		group_sync_scales[i] = PackedVector3Array()
		group_sync_colors_rgba[i] = PackedFloat32Array()

	for n in extra_nodes:
		if n != null and is_instance_valid(n):
			n.queue_free()
	extra_nodes.clear()

	body_group = PackedInt32Array()
	body_slot = PackedInt32Array()
	body_scale = PackedVector3Array()
	body_dynamic = PackedByteArray()
	compound_visuals.clear()
	ray_origins = PackedVector3Array()
	ray_ends = PackedVector3Array()
	ray_vis_mesh = null
	ray_vis_node = null
	break_bricks.clear()
	break_pillars.clear()
	projectile_schedule.clear()
	demo_state.clear()
	dynamic_body_count = 0
	last_ray_hits = 0

	# Restore default gravity (-10 m/s^2) and zero damping matching PhysicsTests (pbBodyDesc default = 0.0)
	if space_rid.is_valid():
		ps.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_GRAVITY, 10.0)
		ps.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0, -1, 0))
		ps.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_LINEAR_DAMP, 0.0)
		ps.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_ANGULAR_DAMP, 0.0)


func clear(root: Node3D) -> void:
	cleanup(root)


func set_gravity(g: float) -> void:
	if space_rid.is_valid():
		PhysicsServer3D.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_GRAVITY, absf(g))
		PhysicsServer3D.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0, -1 if g >= 0.0 else 1, 0))


func set_allow_sleep(enabled: bool) -> void:
	allow_sleep = enabled
	var ps := PhysicsServer3D
	for i in range(body_rids.size()):
		if body_dynamic[i] != 0:
			var b := body_rids[i]
			ps.body_set_state(b, PhysicsServer3D.BODY_STATE_CAN_SLEEP, enabled)
			if not enabled:
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_SLEEPING, false)


func count_sleeping_bodies() -> int:
	if not allow_sleep:
		return 0
	var ps := PhysicsServer3D
	var cnt := 0
	for i in range(body_rids.size()):
		if body_dynamic[i] != 0:
			if bool(ps.body_get_state(body_rids[i], PhysicsServer3D.BODY_STATE_SLEEPING)):
				cnt += 1
	return cnt


func build_demo(demo_id: int, root: Node3D, world_space: RID) -> Dictionary:
	space_rid = world_space
	active_root = root
	cleanup(root)
	active_demo_id = demo_id
	rng.seed = 0x51A70000 + demo_id * 7919

	if (demo_id >= 0 and demo_id <= 19) or demo_id == 92:
		DemosBasicJoints.build(self, demo_id, root)
	elif demo_id >= 20 and demo_id <= 68:
		DemosPerf.build(self, demo_id, root)
	else:
		DemosRayHavok.build(self, demo_id, root)

	_finalize_multimeshes(root)
	sync_transforms()
	return get_demo_meta(demo_id)


# ---------------------------------------------------------------------------
# Shape Builders (100% compatible with Stock, Forge, and Havok 2025)
# ---------------------------------------------------------------------------
func _make_box_shape(half_extents: Vector3) -> RID:
	var s := PhysicsServer3D.box_shape_create()
	PhysicsServer3D.shape_set_margin(s, 0.05)
	PhysicsServer3D.shape_set_data(s, half_extents)
	shape_rids.append(s)
	return s


func _make_sphere_shape(radius: float) -> RID:
	var s := PhysicsServer3D.sphere_shape_create()
	PhysicsServer3D.shape_set_data(s, radius)
	shape_rids.append(s)
	return s


func _make_capsule_shape(radius: float, height: float) -> RID:
	var s := PhysicsServer3D.capsule_shape_create()
	PhysicsServer3D.shape_set_data(s, {"radius": radius, "height": height})
	shape_rids.append(s)
	return s


func _make_convex_shape(points: PackedVector3Array) -> RID:
	var s := PhysicsServer3D.convex_polygon_shape_create()
	PhysicsServer3D.shape_set_margin(s, 0.05)
	PhysicsServer3D.shape_set_data(s, points)
	shape_rids.append(s)
	return s


func _make_cylinder_convex_shape(radius: float, full_height: float, slices: int = 12) -> RID:
	var pts := PackedVector3Array()
	var hh := full_height * 0.5
	for i in range(slices):
		var a := TAU * float(i) / float(slices)
		var cx := cos(a) * radius
		var cz := sin(a) * radius
		pts.append(Vector3(cx, -hh, cz))
		pts.append(Vector3(cx, hh, cz))
	return _make_convex_shape(pts)


func _make_cone_convex_shape(radius: float, full_height: float, slices: int = 10) -> RID:
	var pts := PackedVector3Array()
	var hh := full_height * 0.5
	pts.append(Vector3(0, hh, 0))
	for i in range(slices):
		var a := TAU * float(i) / float(slices)
		pts.append(Vector3(cos(a) * radius, -hh, sin(a) * radius))
	return _make_convex_shape(pts)


func _make_wedge_convex_shape(w: float, b: float, h: float) -> RID:
	var hw := w * 0.5
	var hb := b * 0.5
	var hh := h * 0.5
	var pts := PackedVector3Array([
		Vector3(-hw, -hh, -hb), Vector3(hw, -hh, -hb),
		Vector3(-hw, -hh, hb),  Vector3(hw, -hh, hb),
		Vector3(-hw, hh, -hb),  Vector3(hw, hh, -hb),
	])
	return _make_convex_shape(pts)


func _make_random_hull_shape(local_rng: RandomNumberGenerator, scale: float = 0.65) -> RID:
	var pts := PackedVector3Array()
	for i in range(10):
		pts.append(Vector3(
			local_rng.randf_range(-scale, scale),
			local_rng.randf_range(-scale, scale),
			local_rng.randf_range(-scale, scale)
		))
	return _make_convex_shape(pts)


func _make_concave_mesh_shape(faces: PackedVector3Array, backface_collision: bool = false) -> RID:
	var s := PhysicsServer3D.concave_polygon_shape_create()
	PhysicsServer3D.shape_set_data(s, {"faces": faces, "backface_collision": backface_collision})
	shape_rids.append(s)
	return s


func _add_visual_mesh(root: Node3D, faces: PackedVector3Array, color: Color, xf: Transform3D = Transform3D.IDENTITY) -> MeshInstance3D:
	if DisplayServer.get_name() == "headless":
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var i := 0
	while i + 2 < faces.size():
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		var n := (c - a).cross(b - a)
		var nl := n.length()
		n = (n / nl) if nl > 1e-6 else Vector3.UP
		st.set_normal(n)
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
		i += 3
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.transform = xf
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.72
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	root.add_child(mi)
	extra_nodes.append(mi)
	return mi


func _build_plane_faces(x_len: float, z_len: float, x_u: int, z_u: int, y_ofs: float = 0.0, odd_dp: Vector3 = Vector3.ZERO) -> PackedVector3Array:
	var faces := PackedVector3Array()
	var dx := x_len / float(x_u)
	var dz := z_len / float(z_u)
	var x0 := -x_len * 0.5
	var z0 := -z_len * 0.5
	var grid: Array[Vector3] = []
	grid.resize((x_u + 1) * (z_u + 1))
	for iz in range(z_u + 1):
		for ix in range(x_u + 1):
			var p := Vector3(x0 + float(ix) * dx, y_ofs, z0 + float(iz) * dz)
			if (ix & 1) == 1:
				p += odd_dp
			grid[iz * (x_u + 1) + ix] = p
	for iz in range(z_u):
		for ix in range(x_u):
			var p00 := grid[iz * (x_u + 1) + ix]
			var p10 := grid[iz * (x_u + 1) + ix + 1]
			var p01 := grid[(iz + 1) * (x_u + 1) + ix]
			var p11 := grid[(iz + 1) * (x_u + 1) + ix + 1]
			faces.append(p00); faces.append(p10); faces.append(p11)
			faces.append(p00); faces.append(p11); faces.append(p01)
	return faces


func _build_heightfield_faces(x_len: float, z_len: float, x_u: int, z_u: int, wave_h: float, y_base: float = 1.0) -> PackedVector3Array:
	var faces := PackedVector3Array()
	var dx := x_len / float(x_u)
	var dz := z_len / float(z_u)
	var x0 := -x_len * 0.5
	var z0 := -z_len * 0.5
	var grid: Array[Vector3] = []
	grid.resize((x_u + 1) * (z_u + 1))
	for iz in range(z_u + 1):
		var z := z0 + float(iz) * dz
		for ix in range(x_u + 1):
			var x := x0 + float(ix) * dx
			# Exact 1:1 parity with PhysicsTests pbMeshShape::setHeightfield
			var y := y_base + wave_h * sin(x) * cos(z)
			grid[iz * (x_u + 1) + ix] = Vector3(x, y, z)
	for iz in range(z_u):
		for ix in range(x_u):
			var p00 := grid[iz * (x_u + 1) + ix]
			var p10 := grid[iz * (x_u + 1) + ix + 1]
			var p01 := grid[(iz + 1) * (x_u + 1) + ix]
			var p11 := grid[(iz + 1) * (x_u + 1) + ix + 1]
			faces.append(p00); faces.append(p10); faces.append(p11)
			faces.append(p00); faces.append(p11); faces.append(p01)
	return faces


# ---------------------------------------------------------------------------
# Body & Joint Builders
# ---------------------------------------------------------------------------
func _add_body(
	shape_rid: RID,
	xf: Transform3D,
	is_dynamic: bool,
	mass: float,
	render_group: int,
	render_scale: Vector3,
	color: Color,
	friction: float = 0.5,
	restitution: float = 0.05,
	lin_damp: float = 0.0,
	ang_damp: float = 0.0,
	layer: int = 1,
	mask: int = 1,
	use_ccd: bool = false,
	is_kinematic: bool = false
) -> int:
	var ps := PhysicsServer3D
	var b := ps.body_create()
	ps.body_set_space(b, space_rid)
	var mode := PhysicsServer3D.BODY_MODE_RIGID if is_dynamic else (PhysicsServer3D.BODY_MODE_KINEMATIC if is_kinematic else PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_set_mode(b, mode)
	ps.body_add_shape(b, shape_rid)
	ps.body_set_collision_layer(b, layer)
	ps.body_set_collision_mask(b, mask)
	ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_FRICTION, friction)
	ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_BOUNCE, restitution)
	if is_dynamic:
		ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_MASS, maxf(0.05, mass))
		if lin_damp > 0.0:
			ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP, lin_damp)
		if ang_damp > 0.0:
			ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP, ang_damp)
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_CAN_SLEEP, allow_sleep)
		if use_ccd:
			ps.body_set_enable_continuous_collision_detection(b, true)
		dynamic_body_count += 1
	ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, xf)

	var idx := body_rids.size()
	body_rids.append(b)
	body_group.append(render_group)
	if render_group >= 0 and render_group < SHAPE_GROUP_COUNT:
		var slot: int = group_counts[render_group]
		group_counts[render_group] = slot + 1
		body_slot.append(slot)
		group_colors[render_group].append(color)
	else:
		body_slot.append(-1)
	body_scale.append(render_scale)
	body_dynamic.append(1 if is_dynamic else 0)
	return idx


func _add_compound_body(
	sub_specs: Array[Dictionary],
	xf: Transform3D,
	is_dynamic: bool,
	mass: float,
	friction: float = 0.5,
	restitution: float = 0.05,
	lin_damp: float = 0.0,
	ang_damp: float = 0.0,
	use_ccd: bool = false,
	col_layer: int = 1,
	col_mask: int = 1
) -> int:
	# Each spec: {shape: RID, local_xf: Transform3D, group: int, scale: Vector3, color: Color}
	var ps := PhysicsServer3D
	var b := ps.body_create()
	ps.body_set_space(b, space_rid)
	ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID if is_dynamic else PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_set_collision_layer(b, col_layer)
	ps.body_set_collision_mask(b, col_mask)
	for sp in sub_specs:
		ps.body_add_shape(b, sp.shape, sp.local_xf)
	ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_FRICTION, friction)
	ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_BOUNCE, restitution)
	if is_dynamic:
		ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_MASS, maxf(0.1, mass))
		if lin_damp > 0.0:
			ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP, lin_damp)
		if ang_damp > 0.0:
			ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP, ang_damp)
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_CAN_SLEEP, allow_sleep)
		if use_ccd:
			ps.body_set_enable_continuous_collision_detection(b, true)
		dynamic_body_count += 1
	ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, xf)

	var idx := body_rids.size()
	body_rids.append(b)
	body_group.append(-1)
	body_slot.append(-1)
	body_scale.append(Vector3.ONE)
	body_dynamic.append(1 if is_dynamic else 0)

	for sp in sub_specs:
		var grp: int = sp.group
		var slot: int = group_counts[grp]
		group_counts[grp] = slot + 1
		group_colors[grp].append(sp.color)
		compound_visuals.append({
			"body_idx": idx,
			"group": grp,
			"slot": slot,
			"local_xf": sp.local_xf,
			"scale": sp.scale,
		})
	return idx


func _add_pin_joint(body_a: RID, body_b: RID, world_anchor: Vector3, disable_col: bool = true) -> RID:
	var ps := PhysicsServer3D
	var xa: Transform3D = ps.body_get_state(body_a, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var xb: Transform3D = ps.body_get_state(body_b, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var j := ps.joint_create()
	ps.joint_disable_collisions_between_bodies(j, disable_col)
	ps.joint_make_pin(j, body_a, xa.affine_inverse() * world_anchor, body_b, xb.affine_inverse() * world_anchor)
	if disable_col:
		ps.joint_disable_collisions_between_bodies(j, true)
	joint_rids.append(j)
	return j


func _add_hinge_joint(body_a: RID, body_b: RID, world_anchor: Vector3, world_axis: Vector3, _half_span: float = 0.25, disable_col: bool = true) -> RID:
	# Native 1-DOF revolute hinge constraint across Stock, Forge (Jolt), and Havok 2025!
	var ps := PhysicsServer3D
	var xa: Transform3D = ps.body_get_state(body_a, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var xb: Transform3D = ps.body_get_state(body_b, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var z_ax := world_axis.normalized()
	var ref_up := Vector3.UP if absf(z_ax.y) < 0.9 else Vector3.RIGHT
	var x_ax := ref_up.cross(z_ax).normalized()
	var y_ax := z_ax.cross(x_ax).normalized()
	var world_frame := Transform3D(Basis(x_ax, y_ax, z_ax), world_anchor)
	var j := ps.joint_create()
	ps.joint_disable_collisions_between_bodies(j, disable_col)
	ps.joint_make_hinge(j, body_a, xa.affine_inverse() * world_frame, body_b, xb.affine_inverse() * world_frame)
	if disable_col:
		ps.joint_disable_collisions_between_bodies(j, true)
	joint_rids.append(j)
	return j


func _add_ground(half_size: float = 120.0, y_top: float = 0.0, friction: float = 0.65, restitution: float = 0.05) -> int:
	var s := _make_box_shape(Vector3(half_size, 0.5, half_size))
	return _add_body(
		s, Transform3D(Basis.IDENTITY, Vector3(0, y_top - 0.5, 0)),
		false, 0.0, SHAPE_BOX, Vector3(half_size * 2.0, 1.0, half_size * 2.0),
		Color(0.16, 0.20, 0.28), friction, restitution
	)


func _add_basket_walls(half_w: float = 10.0, wall_h: float = 10.0, friction: float = 0.85) -> void:
	var wx := _make_box_shape(Vector3(half_w + 0.5, wall_h, 0.5))
	var wz := _make_box_shape(Vector3(0.5, wall_h, half_w + 0.5))
	var col := Color(0.24, 0.30, 0.42)
	var translucent := (wall_h >= 5.0)
	var grp := -1 if translucent else SHAPE_BOX
	var specs := [
		[wx, Vector3(0, wall_h,  half_w), Vector3((half_w + 0.5) * 2.0, wall_h * 2.0, 1.0)],
		[wx, Vector3(0, wall_h, -half_w), Vector3((half_w + 0.5) * 2.0, wall_h * 2.0, 1.0)],
		[wz, Vector3( half_w, wall_h, 0), Vector3(1.0, wall_h * 2.0, (half_w + 0.5) * 2.0)],
		[wz, Vector3(-half_w, wall_h, 0), Vector3(1.0, wall_h * 2.0, (half_w + 0.5) * 2.0)],
	]
	var glass_mat: StandardMaterial3D = null
	if translucent and DisplayServer.get_name() != "headless" and active_root != null:
		glass_mat = StandardMaterial3D.new()
		glass_mat.albedo_color = Color(0.32, 0.46, 0.68, 0.16)
		glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		glass_mat.roughness = 0.35
		glass_mat.cull_mode = BaseMaterial3D.CULL_BACK
	for sp in specs:
		_add_body(sp[0], Transform3D(Basis.IDENTITY, sp[1]), false, 0.0, grp, sp[2], col, friction, 0.05)
		if glass_mat != null:
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = sp[2]
			mi.mesh = bm
			mi.transform = Transform3D(Basis.IDENTITY, sp[1])
			mi.material_override = glass_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			active_root.add_child(mi)
			extra_nodes.append(mi)


# ---------------------------------------------------------------------------
# Shared Batch Raycast Runner (Forge C++ / Havok C++ / Stock fallback)
# ---------------------------------------------------------------------------
func _run_batch_rays(origins: PackedVector3Array, ends: PackedVector3Array) -> int:
	if origins.is_empty():
		return 0
	var t_q0 := Time.get_ticks_usec()
	var hits := 0
	var eng_name := str(ProjectSettings.get_setting("physics/3d/physics_engine", ""))
	if eng_name == "HavokPhysics" and ClassDB.class_exists(&"HavokPhysicsStats") and ClassDB.class_has_method(&"HavokPhysicsStats", &"cast_rays_batch_count"):
		hits = int(ClassDB.class_call_static(&"HavokPhysicsStats", &"cast_rays_batch_count", space_rid, origins, ends))
	elif ClassDB.class_exists(&"PlayForgePhysicsBatch") and ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"cast_rays_batch_count"):
		hits = int(ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"cast_rays_batch_count", space_rid, origins, ends, 0xFFFFFFFF, true, false))
	elif ClassDB.class_exists(&"HavokPhysicsStats") and ClassDB.class_has_method(&"HavokPhysicsStats", &"cast_rays_batch_count"):
		hits = int(ClassDB.class_call_static(&"HavokPhysicsStats", &"cast_rays_batch_count", space_rid, origins, ends))
	else:
		var dss := PhysicsServer3D.space_get_direct_state(space_rid)
		if dss != null:
			var q := PhysicsRayQueryParameters3D.new()
			var n := origins.size()
			for i in range(n):
				q.from = origins[i]
				q.to = ends[i]
				if not dss.intersect_ray(q).is_empty():
					hits += 1
	last_query_ms += float(Time.get_ticks_usec() - t_q0) * 0.001
	return hits


# ---------------------------------------------------------------------------
# Shared Breakable Connectivity BFS & Voronoi Shatter Engine (#83, #84, #85)
# ---------------------------------------------------------------------------
func build_brick_proximity_graph(pad: float = 0.16) -> void:
	# Spatial grid / O(N^2) fast neighbor linking for <= 800 structural cells
	var n := break_bricks.size()
	for i in range(n):
		var a := break_bricks[i]
		var pa: Vector3 = a.pos
		var ha: Vector3 = a.half_ext
		var nba: PackedInt32Array = a.neighbors
		for j in range(i + 1, n):
			var b := break_bricks[j]
			var pb: Vector3 = b.pos
			var hb: Vector3 = b.half_ext
			var dx := absf(pa.x - pb.x) - (ha.x + hb.x)
			if dx > pad: continue
			var dy := absf(pa.y - pb.y) - (ha.y + hb.y)
			if dy > pad: continue
			var dz := absf(pa.z - pb.z) - (ha.z + hb.z)
			if dz > pad: continue
			# Touching along at least 2 axes within pad
			var overlap_axes := 0
			if dx <= 0.04: overlap_axes += 1
			if dy <= 0.04: overlap_axes += 1
			if dz <= 0.04: overlap_axes += 1
			if overlap_axes >= 2 or (dx <= pad and dy <= pad and dz <= pad):
				nba.append(j)
				var nbb: PackedInt32Array = b.neighbors
				nbb.append(i)
				b.neighbors = nbb
		a.neighbors = nba


func _detach_brick(br: Dictionary, vel: Vector3) -> void:
	if br.detached:
		return
	br.detached = true
	br.anchored = false
	var ps := PhysicsServer3D
	var b: RID = br.rid
	ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
	ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_MASS, float(br.get("mass", 8.0)))
	ps.body_set_state(b, PhysicsServer3D.BODY_STATE_CAN_SLEEP, allow_sleep)
	ps.body_set_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, vel)
	body_dynamic[br.idx] = 1
	dynamic_body_count += 1


func detach_unsupported_bricks(fallback_vel: Vector3 = Vector3(0, -0.5, 0)) -> int:
	var n := break_bricks.size()
	if n == 0:
		return 0
	var visited := PackedByteArray()
	visited.resize(n)
	var queue: Array[int] = []
	for i in range(n):
		if not break_bricks[i].detached and break_bricks[i].anchored:
			visited[i] = 1
			queue.append(i)
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		var nbs: PackedInt32Array = break_bricks[cur].neighbors
		for nb in nbs:
			if visited[nb] == 0 and not break_bricks[nb].detached:
				visited[nb] = 1
				queue.append(nb)
	var detached_cnt := 0
	for i in range(n):
		if not break_bricks[i].detached and visited[i] == 0:
			_detach_brick(break_bricks[i], fallback_vel)
			detached_cnt += 1
	return detached_cnt


func detach_unsupported_as_compounds(max_cluster_cells: int, fallback_vel: Vector3 = Vector3(0, -0.5, 0), root: Node3D = null) -> int:
	# 1:1 parity with PhysicsTests BreakableStructure::detachUnsupportedIslands (Havok hknpBreakableCompoundShape):
	# Groups disconnected unsupported BFS islands into compound dynamic rigid bodies (<= max_cluster_cells each).
	var n := break_bricks.size()
	if n == 0:
		return 0
	var visited := PackedByteArray()
	visited.resize(n)
	var queue: Array[int] = []
	for i in range(n):
		if not break_bricks[i].detached and break_bricks[i].anchored:
			visited[i] = 1
			queue.append(i)
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		var nbs: PackedInt32Array = break_bricks[cur].neighbors
		for nb in nbs:
			if visited[nb] == 0 and not break_bricks[nb].detached:
				visited[nb] = 1
				queue.append(nb)

	var ps := PhysicsServer3D
	var detached_cnt := 0
	var spawned_compound := false
	for i in range(n):
		if break_bricks[i].detached or visited[i] != 0:
			continue
		# BFS one unsupported connected component
		var comp: Array[int] = [i]
		visited[i] = 2
		var ch := 0
		while ch < comp.size():
			var cidx := comp[ch]
			ch += 1
			var nbs: PackedInt32Array = break_bricks[cidx].neighbors
			for nb in nbs:
				if visited[nb] == 0 and not break_bricks[nb].detached:
					visited[nb] = 2
					comp.append(nb)

		var start := 0
		while start < comp.size():
			var end_i := mini(start + max_cluster_cells, comp.size())
			var clen := end_i - start
			if clen == 1 or not break_bricks[comp[start]].has("shape"):
				for ci in range(start, end_i):
					_detach_brick(break_bricks[comp[ci]], fallback_vel)
					detached_cnt += 1
			else:
				var total_mass := 0.0
				var weighted_pos := Vector3.ZERO
				for ci in range(start, end_i):
					var br: Dictionary = break_bricks[comp[ci]]
					var m := float(br.get("mass", 8.0))
					total_mass += m
					weighted_pos += (br.pos as Vector3) * m
				var com := weighted_pos / maxf(total_mass, 1e-4)
				var sub_specs: Array[Dictionary] = []
				for ci in range(start, end_i):
					var br: Dictionary = break_bricks[comp[ci]]
					br.detached = true
					br.anchored = false
					# Remove individual static proxy body from space so zero ghost static bodies stay in broadphase
					ps.body_set_space(br.rid, RID())
					var bidx: int = br.idx
					body_scale[bidx] = Vector3.ZERO
					var slot: int = body_slot[bidx]
					if slot >= 0 and slot < group_sync_scales[SHAPE_BOX].size():
						group_sync_scales[SHAPE_BOX][slot] = Vector3.ZERO
					if group_mm[SHAPE_BOX] != null and slot >= 0:
						group_mm[SHAPE_BOX].set_instance_transform(slot, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0, -200, 0)))
					var he: Vector3 = br.half_ext
					sub_specs.append({
						"shape": br.shape,
						"local_xf": Transform3D(Basis.IDENTITY, (br.pos as Vector3) - com),
						"group": SHAPE_BOX,
						"scale": he * 2.0,
						"color": br.get("color", Color(0.72, 0.76, 0.82)),
					})
					detached_cnt += 1
				var cidx_b := _add_compound_body(sub_specs, Transform3D(Basis.IDENTITY, com), true, total_mass, 0.58, 0.06, 0.04, 0.08)
				ps.body_set_state(body_rids[cidx_b], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, fallback_vel)
				spawned_compound = true
			start = end_i

	if spawned_compound and root != null:
		_grow_multimesh_for(root, SHAPE_BOX)
	return detached_cnt


func fracture_bricks_in_radius(center: Vector3, radius: float, impulse_vel: Vector3, max_cluster_cells: int = 0, root: Node3D = null) -> int:
	var r_sq := radius * radius
	var broken := 0
	for br in break_bricks:
		if not br.detached and (br.pos as Vector3).distance_squared_to(center) <= r_sq:
			var d := (br.pos as Vector3) - center
			var dir := d.normalized() if d.length_squared() > 1e-5 else Vector3.UP
			_detach_brick(br, impulse_vel + dir * 7.5 + Vector3(0, 2.5, 0))
			broken += 1
	if broken > 0:
		if max_cluster_cells > 1:
			broken += detach_unsupported_as_compounds(max_cluster_cells, impulse_vel * 0.15 + Vector3(0, -0.4, 0), root)
		else:
			broken += detach_unsupported_bricks(impulse_vel * 0.15 + Vector3(0, -0.4, 0))
	return broken


func _shatter_pillar(pil: Dictionary, hit_pos: Vector3, blast_vel: Vector3, root: Node3D) -> void:
	pil.shattered = true
	var ps := PhysicsServer3D
	# Hide intact static proxy pillar
	var pidx: int = pil.idx
	ps.body_set_state(pil.rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0, -200, 0)))
	body_scale[pidx] = Vector3.ZERO
	var pslot: int = body_slot[pidx]
	if pslot >= 0 and pslot < group_sync_scales[SHAPE_BOX].size():
		group_sync_scales[SHAPE_BOX][pslot] = Vector3.ZERO
	if group_mm[SHAPE_BOX] != null and pslot >= 0:
		group_mm[SHAPE_BOX].set_instance_transform(pslot, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0, -200, 0)))
	# Detach cap lintel if present
	if pil.has("cap_idx"):
		var cidx: int = pil.cap_idx
		var crid: RID = body_rids[cidx]
		ps.body_set_mode(crid, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_set_param(crid, PhysicsServer3D.BODY_PARAM_MASS, 80.0)
		ps.body_set_state(crid, PhysicsServer3D.BODY_STATE_CAN_SLEEP, allow_sleep)
		ps.body_set_state(crid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, blast_vel * 0.4 + Vector3(0, 1.5, 0))
		body_dynamic[cidx] = 1
		dynamic_body_count += 1

	# Spawn 48-64 pre-cached 3D Voronoi convex shards
	var center: Vector3 = pil.pos
	var he: Vector3 = pil.half_ext
	var ny: int = int(pil.get("slices_y", 12))
	var nx := 2
	var nz := 2
	var idx_s := 0
	for iy in range(ny):
		for ix in range(nx):
			for iz in range(nz):
				var fx := (float(ix) - 0.5) * he.x * 0.95
				var fy := (float(iy) / float(ny) - 0.5) * (he.y * 1.92) + (he.y / float(ny))
				var fz := (float(iz) - 0.5) * he.z * 0.95
				var sp := center + Vector3(fx, fy, fz)
				var vi := idx_s % voronoi_shard_shapes.size()
				idx_s += 1
				var rot := Basis.from_euler(Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0, TAU), rng.randf_range(-0.4, 0.4)))
				var col := Color(0.84, 0.72, 0.56).lerp(Color(0.98, 0.56, 0.24), rng.randf_range(0.0, 0.45))
				var bidx := _add_body(voronoi_shard_shapes[vi], Transform3D(rot, sp), true, 4.5, SHAPE_CONVEX, voronoi_shard_scales[vi], col, 0.65, 0.05)
				var radial := (sp - hit_pos)
				var rdir := radial.normalized() if radial.length_squared() > 1e-4 else Vector3.UP
				ps.body_set_state(body_rids[bidx], PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, blast_vel + rdir * rng.randf_range(4.0, 9.5) + Vector3(0, rng.randf_range(1.0, 4.0), 0))
				ps.body_set_state(body_rids[bidx], PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3(rng.randf_range(-6, 6), rng.randf_range(-6, 6), rng.randf_range(-6, 6)))
	_grow_multimesh_for(root, SHAPE_CONVEX)


# ---------------------------------------------------------------------------
# Per-Tick Logic & User Blast Delegation
# ---------------------------------------------------------------------------
func step_demo_logic(tick: int, root: Node3D) -> void:
	last_query_ms = 0.0
	if (active_demo_id >= 0 and active_demo_id <= 19) or active_demo_id == 92:
		DemosBasicJoints.step(self, active_demo_id, tick, root)
	elif active_demo_id >= 20 and active_demo_id <= 68:
		DemosPerf.step(self, active_demo_id, tick, root)
	else:
		DemosRayHavok.step(self, active_demo_id, tick, root)


func apply_user_blast(center: Vector3, radius: float, strength: float, root: Node3D) -> int:
	var ps := PhysicsServer3D
	var affected := 0
	if not break_bricks.is_empty():
		affected += fracture_bricks_in_radius(center, radius * 0.72, Vector3(0, 6.0, 0))
	if not break_pillars.is_empty():
		for pil in break_pillars:
			if not pil.shattered and center.distance_to(pil.pos) < radius * 0.9:
				_shatter_pillar(pil, center, Vector3(0, 4.0, 0), root)
				affected += 48

	var r_sq := radius * radius
	for i in range(body_rids.size()):
		if body_dynamic[i] == 0:
			continue
		var b := body_rids[i]
		var xf: Transform3D = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var d := xf.origin - center
		var d_sq := d.length_squared()
		if d_sq >= r_sq:
			continue
		var dist := sqrt(d_sq)
		var falloff := (1.0 - dist / radius)
		falloff = falloff * (0.4 + 0.6 * falloff)
		var dir := (d / dist) if dist > 0.001 else Vector3.UP
		var lv: Vector3 = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, lv + dir * (strength * falloff) + Vector3(0, strength * 0.45 * falloff, 0))
		affected += 1
	return affected


# ---------------------------------------------------------------------------
# MultiMesh GPU Instancing & Sync (Fast C++ Batch Sync on Forge!)
# ---------------------------------------------------------------------------
func _make_mesh_for_group(grp: int) -> Mesh:
	if grp == SHAPE_BOX:
		var m := BoxMesh.new()
		m.size = Vector3.ONE
		return m
	elif grp == SHAPE_CAPSULE:
		var m := CapsuleMesh.new()
		m.radius = 0.5
		m.height = 2.0
		m.radial_segments = 10
		m.rings = 3
		return m
	elif grp == SHAPE_SPHERE:
		var m := SphereMesh.new()
		m.radius = 0.5
		m.height = 1.0
		m.radial_segments = 12
		m.rings = 6
		return m
	elif grp == SHAPE_CYLINDER:
		var m := CylinderMesh.new()
		m.top_radius = 0.5
		m.bottom_radius = 0.5
		m.height = 1.0
		m.radial_segments = 12
		m.rings = 1
		return m
	elif grp == SHAPE_CONE:
		var m := CylinderMesh.new()
		m.top_radius = 0.0
		m.bottom_radius = 0.5
		m.height = 1.0
		m.radial_segments = 12
		m.rings = 1
		return m
	elif grp == SHAPE_WEDGE:
		return wedge_mesh
	return voronoi_mesh


func _finalize_multimeshes(root: Node3D) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for grp in range(SHAPE_GROUP_COUNT):
		var cnt: int = group_counts[grp]
		if cnt <= 0:
			continue
		_build_multimesh_for(root, grp, cnt)

	if not ray_origins.is_empty():
		ray_vis_mesh = ImmediateMesh.new()
		ray_vis_node = MeshInstance3D.new()
		ray_vis_node.mesh = ray_vis_mesh
		ray_vis_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var rmat := StandardMaterial3D.new()
		rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		rmat.vertex_color_use_as_albedo = true
		rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ray_vis_node.material_override = rmat
		root.add_child(ray_vis_node)
		extra_nodes.append(ray_vis_node)


func _build_multimesh_for(root: Node3D, grp: int, cnt: int) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = cnt
	mm.mesh = _make_mesh_for_group(grp)
	var cols := group_colors[grp]
	for i in range(mini(cnt, cols.size())):
		mm.set_instance_color(i, cols[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.62
	mat.metallic = 0.08
	mmi.material_override = mat
	root.add_child(mmi)

	group_mm[grp] = mm
	group_mmi[grp] = mmi
	_rebuild_group_sync_cache(grp, cnt)


func _rebuild_group_sync_cache(grp: int, cnt: int) -> void:
	var rids := PackedInt64Array()
	var scales := PackedVector3Array()
	var cols_rgba := PackedFloat32Array()
	if not compound_visuals.is_empty() or cnt <= 0:
		group_sync_rids[grp] = rids
		group_sync_scales[grp] = scales
		group_sync_colors_rgba[grp] = cols_rgba
		return
	rids.resize(cnt)
	scales.resize(cnt)
	cols_rgba.resize(cnt * 4)
	var cols := group_colors[grp]
	for i in range(cnt):
		rids[i] = 0
		scales[i] = Vector3.ONE
		var c: Color = cols[i] if i < cols.size() else Color.WHITE
		var ci := i * 4
		cols_rgba[ci] = c.r
		cols_rgba[ci + 1] = c.g
		cols_rgba[ci + 2] = c.b
		cols_rgba[ci + 3] = c.a
	for i in range(body_rids.size()):
		if body_group[i] == grp:
			var slot := body_slot[i]
			if slot >= 0 and slot < cnt:
				rids[slot] = body_rids[i].get_id()
				scales[slot] = body_scale[i]
	group_sync_rids[grp] = rids
	group_sync_scales[grp] = scales
	group_sync_colors_rgba[grp] = cols_rgba


func _resolve_batch_sync_class() -> StringName:
	if _batch_sync_checked:
		return _batch_sync_cls
	_batch_sync_checked = true
	var eng_name := str(ProjectSettings.get_setting("physics/3d/physics_engine", ""))
	if eng_name == "HavokPhysics" and ClassDB.class_exists(&"HavokPhysicsStats") and ClassDB.class_has_method(&"HavokPhysicsStats", &"sync_multimesh_from_bodies_scaled"):
		_batch_sync_cls = &"HavokPhysicsStats"
	elif ClassDB.class_exists(&"PlayForgePhysicsBatch") and ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"sync_multimesh_from_bodies_scaled"):
		_batch_sync_cls = &"PlayForgePhysicsBatch"
	elif ClassDB.class_exists(&"HavokPhysicsStats") and ClassDB.class_has_method(&"HavokPhysicsStats", &"sync_multimesh_from_bodies_scaled"):
		_batch_sync_cls = &"HavokPhysicsStats"
	return _batch_sync_cls


func _grow_multimesh_for(root: Node3D, grp: int) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var cnt: int = group_counts[grp]
	if cnt <= 0:
		return
	if group_mmi[grp] != null and is_instance_valid(group_mmi[grp]):
		group_mmi[grp].queue_free()
	_build_multimesh_for(root, grp, cnt)
	sync_transforms()


func sync_transforms() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var batch_cls := _resolve_batch_sync_class()
	if batch_cls != &"" and compound_visuals.is_empty():
		var all_batched := true
		for grp in range(SHAPE_GROUP_COUNT):
			var mm := group_mm[grp]
			if mm == null:
				continue
			var rids := group_sync_rids[grp]
			if rids.size() == mm.instance_count and rids.size() > 0:
				ClassDB.class_call_static(batch_cls, &"sync_multimesh_from_bodies_scaled", mm.get_rid(), rids, group_sync_scales[grp], group_sync_colors_rgba[grp])
			else:
				all_batched = false
		if all_batched:
			if ray_vis_mesh != null and not ray_origins.is_empty():
				_sync_ray_visuals()
			return

	var ps := PhysicsServer3D
	var n := body_rids.size()
	for i in range(n):
		var grp := body_group[i]
		if grp < 0:
			continue
		var mm := group_mm[grp]
		if mm == null:
			continue
		var slot := body_slot[i]
		if slot < 0 or slot >= mm.instance_count:
			continue
		var xf: Transform3D = ps.body_get_state(body_rids[i], PhysicsServer3D.BODY_STATE_TRANSFORM)
		var sc := body_scale[i]
		mm.set_instance_transform(slot, Transform3D(xf.basis.scaled_local(sc), xf.origin))

	for cv in compound_visuals:
		var mm := group_mm[cv.group]
		if mm == null or cv.slot >= mm.instance_count:
			continue
		var bxf: Transform3D = ps.body_get_state(body_rids[cv.body_idx], PhysicsServer3D.BODY_STATE_TRANSFORM)
		var wxf: Transform3D = bxf * (cv.local_xf as Transform3D)
		mm.set_instance_transform(cv.slot, Transform3D(wxf.basis.scaled_local(cv.scale), wxf.origin))

	if ray_vis_mesh != null and not ray_origins.is_empty():
		_sync_ray_visuals()


func _sync_ray_visuals() -> void:
	var n := mini(ray_origins.size(), ray_ends.size())
	if n <= 0 or not space_rid.is_valid():
		return
	var stride := 1 if n <= 260 else 4
	var vis_from := PackedVector3Array()
	var vis_to := PackedVector3Array()
	var i := 0
	while i < n:
		vis_from.append(ray_origins[i])
		vis_to.append(ray_ends[i])
		i += stride

	var vn := vis_from.size()
	if vn <= 0 or vis_from[0].distance_squared_to(vis_to[0]) < 1e-6:
		return

	var col_hit := Color(0.15, 0.96, 0.55, 0.85)
	var col_miss := Color(0.28, 0.52, 0.88, 0.28)
	var col_mark := Color(1.00, 0.90, 0.18, 1.0)
	var col_nrm := Color(1.00, 0.30, 0.22, 0.95)
	var ms := 0.32 if active_demo_id == 69 else 0.75
	var nlen := 0.75 if active_demo_id == 69 else 2.2

	ray_vis_mesh.clear_surfaces()
	ray_vis_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	if ClassDB.class_exists(&"PlayForgePhysicsBatch") and ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"cast_rays_batch"):
		var res: PackedFloat32Array = ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"cast_rays_batch", space_rid, vis_from, vis_to, 0xFFFFFFFF, true, false)
		for k in range(vn):
			var base := k * 7
			var o := vis_from[k]
			if base + 6 < res.size() and res[base] > 0.5:
				var hp := Vector3(res[base + 1], res[base + 2], res[base + 3])
				var hn := Vector3(res[base + 4], res[base + 5], res[base + 6])
				ray_vis_mesh.surface_set_color(col_hit); ray_vis_mesh.surface_add_vertex(o)
				ray_vis_mesh.surface_set_color(col_hit); ray_vis_mesh.surface_add_vertex(hp)
				# Hit-point 3D cross marker
				ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp - Vector3(ms, 0, 0))
				ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp + Vector3(ms, 0, 0))
				ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp - Vector3(0, ms, 0))
				ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp + Vector3(0, ms, 0))
				ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp - Vector3(0, 0, ms))
				ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp + Vector3(0, 0, ms))
				# Surface normal tick
				ray_vis_mesh.surface_set_color(col_nrm); ray_vis_mesh.surface_add_vertex(hp)
				ray_vis_mesh.surface_set_color(col_nrm); ray_vis_mesh.surface_add_vertex(hp + hn * nlen)
			else:
				ray_vis_mesh.surface_set_color(col_miss); ray_vis_mesh.surface_add_vertex(o)
				ray_vis_mesh.surface_set_color(col_miss); ray_vis_mesh.surface_add_vertex(vis_to[k])
	else:
		var dss := PhysicsServer3D.space_get_direct_state(space_rid)
		if dss != null:
			var q := PhysicsRayQueryParameters3D.new()
			for k in range(vn):
				var o := vis_from[k]
				q.from = o
				q.to = vis_to[k]
				var hit := dss.intersect_ray(q)
				if not hit.is_empty():
					var hp: Vector3 = hit.position
					var hn: Vector3 = hit.normal
					ray_vis_mesh.surface_set_color(col_hit); ray_vis_mesh.surface_add_vertex(o)
					ray_vis_mesh.surface_set_color(col_hit); ray_vis_mesh.surface_add_vertex(hp)
					ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp - Vector3(ms, 0, 0))
					ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp + Vector3(ms, 0, 0))
					ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp - Vector3(0, ms, 0))
					ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp + Vector3(0, ms, 0))
					ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp - Vector3(0, 0, ms))
					ray_vis_mesh.surface_set_color(col_mark); ray_vis_mesh.surface_add_vertex(hp + Vector3(0, 0, ms))
					ray_vis_mesh.surface_set_color(col_nrm); ray_vis_mesh.surface_add_vertex(hp)
					ray_vis_mesh.surface_set_color(col_nrm); ray_vis_mesh.surface_add_vertex(hp + hn * nlen)
				else:
					ray_vis_mesh.surface_set_color(col_miss); ray_vis_mesh.surface_add_vertex(o)
					ray_vis_mesh.surface_set_color(col_miss); ray_vis_mesh.surface_add_vertex(vis_to[k])

	ray_vis_mesh.surface_end()
