extends RefCounted
## Shared press, pull and landing solver templates. Distances in metres.
const RATE := 120
const STEP := 1.0 / RATE
const FRAME_CAP := 0.1
const IMPULSE := 1.08
const REST_GAIN := 0.1054
const REST := [Vector3.ZERO, Vector3.RIGHT * 0.03, Vector3.UP * 0.03]
const PRESS_DEPTH := 0.0384
const PRESS_SOLVER := {
	"enableStandard":false, "enableBend":false, "enableStretch":false,
	"enableDistanceSpring":false, "simulationMethod":1,
	"targetFramerate":RATE, "subSteps":1, "particleMass":1.0,
	"stiffness":0.0, "damping":0.084, "gravity":{"z":0}
}
const PRESS_GAIN := 0.40
const PRESS_RESTART_SQ := 0.0121
const PRESS_SETTLE := 0.00008
const PRESS_SPEED := 0.002
const PULL_PATCH_RADIUS := 0.031
const PULL_HOLE_RADIUS := 0.0155
const PULL_BREAK_DISTANCE := 0.165
const PULL_MAX_PULL := 0.072
const PULL_RAIL_HALF_WIDTH := 0.001
const PULL_SETTLE_DISTANCE := 0.00035
const PULL_SOLVER := {
	"targetFramerate": RATE,
	"subSteps": 1,
	"gravity": {"z": 0.0},
	"damping": 0.18,
	"stiffness": 0.12,
	"standardStiffness": 0.24,
	"bendStiffness": 0.04,
	"enableStretch": true,
	"stretchStiffness": 0.72,
	"maxTravelCm": PULL_MAX_PULL * 100.0,
	"particleRadius": 0.0,
}
const PULL_RAMP := 0.53
const PULL_NORMAL := 0.85
const RELEASE_DELAY := 0.10
const LANDING_LIFT := 0.050
const LANDING_CONTACT := 0.010
const LANDING_DEFAULTS := [0.55,1.0,1.0, 0.45,1.0,1.0, 1.0,1.0,1.0]
const LANDING_CENTERS := [Vector2(0.094,0.985), Vector2(0.104,0.812)]
const LANDING_RADII := [0.15, 0.20]
const LANDING_SOLVER := {
	"enableStandard": false, "enableBend": false, "enableStretch": false,
	"enableDistanceSpring": false, "simulationMethod": 1,
	"targetFramerate": RATE, "subSteps": 1, "particleMass": 1.0,
	"stiffness": 0.0, "damping": 0.10, "gravity": {"z": 0}
}
const LANDING_DAMPING := 0.054
const HAIR_MAX_PULL := 0.19
const PANEL_PULL_LIMIT := 0.11
const HAIR_RADII := [0.088,0.245,0.155]
const HAIR_DISTANCE := 0.78
const HAIR_ROOT := 0.22
const HAIR_MIN := 0.40
const HAIR_GAIN := 0.53
const HAIR_NEIGHBOR := 0.87
const HAIR_CUTOFF := 0.035
