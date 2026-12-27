extends RefCounted
const MOTION := [0, 1, 2, 6, 0, 1, 1, 90, 180, 0, 1]
const RIG_ROTATION := [0, 0, 0, 0, 0, 0, 1, 1000, 2400, 0.85, 0]
const LOCAL_FRAME := [0, 1, 0, 1, 1, 1, 1, 0, 1, 1, 1]
const CLOCK := {"targetFramerate":60, "useFixedTimeStep":true, "subSteps":1}
const ENABLED := {"enableStandard":true, "enableStretch":true, "enableBend":true}
const BASE := {"gravity":{"x":0.0, "y":0.0, "z":-981.0}, "particleFriction":0.42}
const ROGUE_ROOT := 0.40
const HAIR := {
	"particleMass":1.0, "particleRadius":0.9, "damping":0.055,
	"worldDampingLocation":0.18, "worldDampingRotation":0.22,
	"standardStiffness":0.98, "stretchStiffness":1.0, "bendStiffness":0.24,
	"allowedStretch":0.03, "distanceRootBand":0.50,
}
const FABRIC := {
	"particleMass":0.03, "particleRadius":0.8, "damping":0.048,
	"worldDampingLocation":0.22, "worldDampingRotation":0.28,
	"standardStiffness":0.94, "stretchStiffness":0.98, "bendStiffness":0.26,
	"allowedStretch":0.04, "distanceRootBand":0.28,
}
const MAX_NORMAL_CM := 25.0
const FLAGS := {
	"sourceMotion": true,
}
