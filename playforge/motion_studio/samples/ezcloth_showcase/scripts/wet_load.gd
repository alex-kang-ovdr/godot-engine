extends RefCounted
const Profile = preload("res://scripts/ezcloth_profiles/wet.gd")
## Saturated mass / dry mass and exposed wind area / dry area.
## Evaluate per ribbon or panel, without resetting the native solver or changing its pins.
const SHRINK = Profile.SHRINK
const PONYTAIL_SHRINK = Profile.PONYTAIL_SHRINK
# Short two-bone panels need more contraction than long ribbons.
const SHORT_HAIR_SHRINK = Profile.SHORT_HAIR_SHRINK
const SHORT_HAIR = Profile.SHORT_HAIR
const BANG = Profile.BANG
const SIDE = Profile.SIDE
# Long ponytail ribbons share the gust even when only some tips are saturated.
# With mass scaling the saturated wind response is 0.80 / 1.20 of dry.
const TAIL = Profile.TAIL
const LONG = Profile.LONG
const TIE = Profile.TIE
const WAIST = Profile.WAIST
const TASSEL = Profile.TASSEL
const LEATHER = Profile.LEATHER

static func scales(region:Vector2, wet:float) -> Vector2:
	return Vector2.ONE.lerp(region,clampf(wet,0.0,1.0))

static func apply_scales(solver:RefCounted, mass:float, shrink:float) -> bool:
	return solver.set_mass_scale(mass) and solver.set_standard_rest_scale(1.0-shrink)

# One cache per panel. A replacement native solver always receives all settings.
var _solver: RefCounted
var _wet := -1.0
var _region := Vector2.ZERO
var _shrink := -1.0
var _wind_scale := -1.0
var _area := 1.0

func load_accel(cloth: RefCounted, gravity:Vector3, wind:Vector3, region:Vector2, wet:float, shrink:float = SHRINK, wind_scale:float = 1.0) -> Vector3:
	var solver: RefCounted = cloth.solver
	if solver != _solver or wet != _wet or region != _region or shrink != _shrink:
		var scale := scales(region,wet)
		if not apply_scales(solver,scale.x,wet*shrink):
			push_error("Invalid EzCloth wet load")
			return gravity
		_solver = solver
		_wet = wet
		_region = region
		_shrink = shrink
		_area = scale.y
		_wind_scale = -1.0
	if wind_scale != _wind_scale:
		solver.wind_scale = _area * wind_scale
		_wind_scale = wind_scale
	if wind_scale > 0.0 and not solver.set_wind(wind):
		push_error("Invalid EzCloth wind")
	return gravity
