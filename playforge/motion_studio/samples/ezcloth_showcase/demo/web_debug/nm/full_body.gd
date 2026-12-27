extends RefCounted

# Skeleton topology used by avatar binding and pose mapping.
const LINKS := [
	["LowerTorso", "UpperTorso01", "", 10.0, 0.087],
	["UpperTorso01", "UpperTorso02", "LowerTorso", 6.0, 0.075],
	["UpperTorso02", "Head", "UpperTorso01", 13.0, 0.110],
	["Head", "Crown", "UpperTorso02", 4.5, 0.078],
	["LeftUpperArm", "LeftLowerArm", "UpperTorso02", 2.1, 0.049],
	["LeftLowerArm", "LeftHand", "LeftUpperArm", 1.4, 0.042],
	["LeftHand", "LeftFingers", "LeftLowerArm", 0.55, 0.035],
	["RightUpperArm", "RightLowerArm", "UpperTorso02", 2.1, 0.049],
	["RightLowerArm", "RightHand", "RightUpperArm", 1.4, 0.042],
	["RightHand", "RightFingers", "RightLowerArm", 0.55, 0.035],
	["LeftUpperLeg", "LeftLowerLeg", "LowerTorso", 6.7, 0.068],
	["LeftLowerLeg", "LeftFoot", "LeftUpperLeg", 3.5, 0.051],
	["LeftFoot", "LeftToe", "LeftLowerLeg", 1.1, 0.033],
	["RightUpperLeg", "RightLowerLeg", "LowerTorso", 6.7, 0.068],
	["RightLowerLeg", "RightFoot", "RightUpperLeg", 3.5, 0.051],
	["RightFoot", "RightToe", "RightLowerLeg", 1.1, 0.033],
]
