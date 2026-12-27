extends RefCounted
## Authoring defaults. Role and part selection never depend on UI visibility.
const DEFAULT_WIND := [1.0,0.0,10.0,0.45,4.2]
const WIND_LIMITS := [[0,3],[-180,180],[-45,60],[0,1.5],[0.5,12]]
const GRAVITY_DIRECTIONS := [Vector3.DOWN, Vector3.UP, Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD]
const GRAVITY_INDEX := 0
const GRAVITY_SCALE := 1.0
const GRAVITY_MAX := 2.0
const CLOTH_RATES := [0.05,0.1,0.25,0.5,0.75,1.0]
const DEFAULT_CLOTH_SLOMO := 0.75
const DEFAULT_SOFT_MASK := 1 | 2 | 4
const DEFAULT_MAPPING := "D"
const DEFAULT_CONTACT_MODE = preload("hair.gd").CONTACT_MODE_DEFAULT
const FRAME_DT := 1.0 / 60.0
const REF_MAX_CM := 10.0
const FREE_LIMIT := 0.01
const VCP_MODES := ["centroid","centroid","off"]
const VCP_LOD := {"shogun":1}
const CONTACT_GROUPS := {
	"chest":["arms","hands"], "tie":["arms","hands","garment"],
	"hair":["arms","body","face"], "fringe":["arms","face"],
}
const GRAPH := {
	"standard_iterations":1, "stretch_iterations":1, "ref_iterations":1, "bend_iterations":1, "volume_iterations":1, "wind_scale":1.0, "fixed_pct":0.0, "fixed_cm":null,
	"standard_enabled":true, "stretch_enabled":true, "ref_enabled":true,
	"bend_enabled":true, "volume_enabled":false, "volume":0.8,
	"bend_angle":180.0, "min_normal":true, "min_cm":null, "virtual_collision_mode":-1,
}
const GRAPH_BY_ROLE := {"shogun":{"min_normal":false}}
const CHEST_GRAPH := {"use_rest_pos":false,"stretch_enabled":false,"min_normal":false}
const DEFAULT_RADIUS_CM := 1.0
