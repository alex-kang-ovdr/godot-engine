extends RefCounted
## Authored chest and hand profile data. Runtime construction stays in the
## chest/hand scripts; dictionaries are copied before runtime mutation.

const PROFILES := {
	"himeko": {"gain": 1.18, "damping": 0.096, "travel": 0.036, "tilt": 0.38, "hz": 3.85},
	"eve": {"gain": 1.32, "damping": 0.088, "travel": 0.044, "tilt": 0.48, "hz": 3.65},
	"tachy": {"gain": 1.16, "damping": 0.095, "travel": 0.039, "tilt": 0.44, "hz": 3.95},
}
const WEIGHTS := [0, 0, 0, 0.72, 0.89, 0.73, 0.88, 1.0, 0.90, 0.75, 0.94, 0.78]
const SURFACE_ROWS := {
	"eve": [
		[58, 0, 71, 15, 74, 31, 78, 47, 78, 62, 71, 75, 61, 87, 49],
		[34, 0, 84, 21.8, 92, 42.6, 102.6, 65.5, 103.8, 83.5, 88.5, 92.1, 71, 96, 48],
		[12, 0, 97, 24.8, 110.7, 49.5, 125.2, 77.7, 125, 97.4, 104.9, 104.2, 76.6, 102, 48],
		[-5, 0, 105, 26, 120.9, 53.4, 135.5, 83.4, 133.4, 105.3, 109.9, 111.8, 79.6, 107, 49],
		[-20, 0, 110, 26.9, 125.1, 55.2, 138.2, 85.4, 134.9, 107.7, 111.2, 114, 80.7, 109, 50],
		[-37, 0, 115, 28.3, 122.3, 55.4, 134.3, 84.4, 130.7, 105, 108.4, 108.3, 78.9, 106, 50],
		[-54, 0, 118, 25.7, 116, 51.1, 120.2, 76.9, 118.8, 93.6, 99.5, 92.6, 73.3, 101, 49],
		[-72, 0, 119, 22, 118, 44, 112, 64, 102, 81, 86, 92, 66, 96, 46],
	],
	"tachy": [
		[58, 0, 72, 16, 73, 33, 74, 50, 73, 66, 66, 80, 55, 93, 43],
		[34, 0, 86, 21.3, 92.6, 42.9, 98, 64.7, 94.3, 83.2, 81.4, 94.5, 64.2, 104, 44],
		[12, 0, 97, 25.1, 110.8, 51.4, 122.2, 80, 120.6, 101.5, 102.6, 108.3, 74.5, 113, 46],
		[-5, 0, 102, 26, 120.8, 55.3, 133.7, 86.4, 132.9, 111.6, 110.9, 119.9, 80, 116, 48],
		[-20, 0, 106, 26.7, 124.5, 56.5, 139.2, 89, 135.8, 112.7, 112.2, 123.2, 81.7, 117, 49],
		[-37, 0, 109, 28.1, 122.8, 56.7, 139.4, 88, 132.6, 114.3, 112.1, 121.2, 80.5, 115, 48],
		[-54, 0, 110, 29.2, 110.6, 58.2, 130.1, 87.5, 128.5, 109.5, 105.9, 109.7, 74.7, 108, 46],
		[-72, 0, 111, 21, 115, 42, 111, 61, 99, 77, 81, 89, 60, 99, 43],
	],
}
const UPPER_ARM := {
	"eve": [Vector3(-0.005,0.022,0.010), Vector3(-0.004,0.220,0.004), 0.043, 0.033],
	"tachy": [Vector3(-0.002,0.022,0.003), Vector3(-0.008,0.220,0.005), 0.042, 0.035],
}
const LOD_ROWS := [[0,1,2,3,4,5,6,7],[0,1,2,4,6,7],[0,2,4,7]]
const LOD_COLS := [[0,1,2,3,4,5,6],[0,2,3,4,6],[0,3,6]]
const SURFACE_CAPACITY := 224
const SURFACE_DEFAULT := {"center": Vector3(0,-0.010,0.0465), "radius": 0.046}
const SHELL := {
	"eve": {"center": Vector3(0.046,-0.0152,0.0666), "radius": 0.0697},
	"tachy": {"center": Vector3(0.0544,-0.0174,0.0665), "radius": 0.0689},
}
const CONTACT := {"touchLimit": 0.008, "pressGain": 3.0, "pullGain": 1.5,
	"radius": 0.033, "softDepth": 0.008, "surfaceRadius": 0.003}
const DYNAMIC := {"leverLength": 0.093, "himekoLeverLength": 0.054,
	"pressDisplacementScale": 0.18, "pullDisplacementScale": 0.20,
	"softRestOffsetM": Vector3(0,0.003,0),
	"nonlinearStretch":{"start":0.05,"end":0.2,"low":0.2,"high":0.9},
	"volumeStrength":0.8,"volumeGapM":0.0015,
	"rowMobility":[0,0.46,0.80,0.95,1,0.96,0.85,0],
	"surfaceDefaultVolume":0.8}
const SOLVER := {
	"volumeIterations": 3, "boundedVirtualContacts": true,
	"contactIterations": 2, "windScale": 0.0,
	"targetFramerate": 120, "subSteps": 1, "dt": 1.0 / 120.0, "stiffness": 0.26, "damping": 0.36,
	"maxTravelCm": 1.2, "particleRadiusCm": 0.3,
}
const STRETCH_STIFFNESS := 0.78
const GRID := {"columns": 3, "rows": 4, "legacyZ": [0.032, 0.069, 0.093, 0.065],
	"legacyXStep": 0.039, "legacyYStep": 0.038, "legacyZLever": 0.093, "legacySideZ": 0.016}
const BONE_SOLVER := {
	"targetFramerate": 120, "windScale": 0.0, "collisionSubdivisions": 2,
	"teleportDistance": 0.12, "armRadius": 0.049, "armEndRadius": 0.037,
	"forearmRadius": 0.037, "forearmEndRadius": 0.025,
	"sync": [
		{"source":0,"target":0,"scale":Vector3(0.35,1.05,0.25),"direction":Vector3(-1,1,-1),"attenuation":true,"innerDistance":0.0,"outerDistance":0.15,"maxAttenuation":0.8},
		{"source":2,"target":1,"scale":Vector3(0.35,1.05,0.25),"direction":Vector3(1,1,-1),"attenuation":true,"innerDistance":0.0,"outerDistance":0.15,"maxAttenuation":0.8},
	],
}
const BONE_DEFAULTS := {"enabled":true,"alpha":1.0,"sync":1.0,"softMm":8.0,
	"dampingScale":1.7,"stiffnessFrequencyScale":1.0}
const SURFACE_SETTINGS := {"targetFramerate":120,"subSteps":1,"gravity":{"z":0},
	"dampingScale":1.0,"stiffness":0.010,"standardStiffness":0.012,"bendStiffness":0.004,
	"enableStretch":false}
const HAND := {
	"thumbRadii": {"eve":[0.025,0.0235,0.0118,0.0105], "tachy":[0.028,0.0245,0.0125,0.012]},
	"palm": {"eveHalf":Vector3(0.042,0.051,0.0317),"eveOffset":Vector3(0.0005,0.004,0.0055),
		"tachyHalf":Vector3(0.0445,0.0483,0.0315),"tachyOffset":Vector3(0.0057,0.0051,0.0035),
		"tachyAngle":-0.12,"tachyVertexContacts":true},
	"finger": {"radiusScale":0.20,"minRadius":0.003,"maxRadius":0.010,"terminalLengthScale":0.72,"minLength":0.004},
	"frame": {"palmAxisKnuckle":2,"widthAxisLow":1,"widthAxisHigh":4,"axisMinLengthSq":0.5,"palmOffsetKnuckleScale":0.5,"thumbFinger":0},
}
const BONE_LIMITS := {"stiffness":1.0,"damping":1.0,"angle":180.0,"alpha":1.0,"sync":2.0,"soft_mm":33.0}
const FLAGS := {
	"weightedTravel": true,
	"independentPins": true,
}
