extends RefCounted
const FLAP := {
	"gravity": {"z": -981.0}, "standardStiffness": 0.92,
	"stretchStiffness": 0.82, "bendStiffness": 0.18,
	"damping": 0.16, "particleMass": 2.4, "particleRadius": 0.0,
	"enableDistanceSpring": false, "windScale": 0.55,
	"targetFramerate": 60.0, "subSteps": 2, "useFixedTimeStep": false,
	"resetAfterTeleport": false, "maxTravelCm": 55.0
}
const DEBRIS := {
	"enableStandard":false, "enableStretch":false, "enableBend":false,
	"enableDistanceSpring":false, "simulationMethod":1, "stiffness":0.0,
	"targetFramerate":60, "particleMass":1.0, "damping":0.027}
# Admit complete strips only. A single large strip can exceed the face target.
const STROKE_LIMITS := {"hair": 3, "waist": 2, "armor": 2}
const FACE_TARGET := 4000
const SLICE_USEC := 2500
const REPAIR_DELAY := 3.0
const REPAIR_TIME := 4.5
const MAX_DT := 0.05
const FLAP_WIDTH := 0.11
const TEAR := {
	"gravity": {"x": 0.0, "y": 0.0, "z": 0.0},
	"enableStandard": true, "enableStretch": true, "enableBend": true,
	"standardStiffness": 0.62, "stretchStiffness": 0.52, "bendStiffness": 0.12,
	"enableDistanceSpring": false, "damping": 0.34,
	"particleMass": 1.0, "particleRadius": 0.0, "maxTravelCm": 100.0,
	"targetFramerate": 60.0, "subSteps": 2, "useFixedTimeStep": false,
	"resetAfterTeleport": false
}
const MIN_SPAN := 0.025
const BREAK_STRAIN := 0.58
const BREAK_PULL := 0.068
const SEAM_LIMIT := 0.13
const LIP_OFFSET := 0.006
