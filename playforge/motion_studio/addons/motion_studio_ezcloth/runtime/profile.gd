extends RefCounted
## Resolve authored EzCloth settings at setup/reconfigure time only.
## Each layer replaces whole top-level values (including arrays and nested
## objects). Clone mutable values so actors and saved overrides never alias.
static func resolve(defaults: Dictionary, authored: Dictionary = {}, overrides: Dictionary = {}) -> Dictionary:
	var result := defaults.duplicate(true)
	if not authored.is_empty(): result.merge(authored.duplicate(true), true)
	if not overrides.is_empty(): result.merge(overrides.duplicate(true), true)
	return result

## Distance to the nearest authored anchor in the undeformed mesh, in cm.
## Only computed when the asset or its topology is built, never per tick.
static func anchor_distances_cm(rest: PackedVector3Array, mobility: PackedFloat32Array) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	if rest.size() != mobility.size(): return result
	var anchors := PackedVector3Array()
	for i in rest.size():
		if mobility[i] == 0.0: anchors.append(rest[i])
	for point in rest:
		var nearest := INF
		for anchor in anchors:
			nearest = minf(nearest, point.distance_squared_to(anchor))
		result.append(sqrt(nearest) * 100.0 if not anchors.is_empty() else INF)
	return result
