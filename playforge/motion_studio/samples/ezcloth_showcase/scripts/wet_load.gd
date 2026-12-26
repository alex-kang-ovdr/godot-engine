extends RefCounted
## Saturated mass / dry mass and exposed wind area / dry area.
## Evaluate per ribbon or panel, without resetting the native solver or changing its pins.
const SHRINK := 0.03
const PONYTAIL_SHRINK := 0.06
# Short two-bone panels need more contraction than long ribbons.
const SHORT_HAIR_SHRINK := 0.18
const SHORT_HAIR := Vector2(2.60, 0.75)
const BANG := Vector2(1.65, 0.50)
const SIDE := Vector2(1.40, 0.60)
# Long ponytail ribbons share the gust even when only some tips are saturated.
# With mass scaling the saturated wind response is 0.80 / 1.20 of dry.
const TAIL := Vector2(1.20, 0.80)
const LONG := Vector2(2.60, 0.42)
const TIE := Vector2(1.75, 0.45)
const WAIST := Vector2(2.80, 0.40)
const TASSEL := Vector2(2.00, 0.46)
const LEATHER := Vector2(1.55, 0.65)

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
