extends RefCounted
## Kepler3D defaults (Kepler3D_20261206_8f9e372, godot/scripts):
##   flight.gd       default_spec turret_slew = 2.6 rad/s, DELAYS (reload), BURST_INTERVAL = 0.16,
##                   default_muzzles, fire when |angle_difference| < 0.13
##   part_tuning.gd  RECOIL distance, recoil_time 0.315, recoil_kick 0.055, recoil_mode
##   flight.gd       RANGES (m) and DAMAGE per shot; health 100 per hull
## aa_turret is a colony defense (no Flight entry): no recoil, reload chosen for the demo;
## its damage/range borrow Flight's laser (5.5) and missile (34) entries.
## Kepler ranges are meters (8 m per tile); here they are used as scene units (1 tile = 1 unit),
## so a turret reaches about 5 grid cells. That scale-up is a demo choice.

const KINDS := {
	"heavy_turret": {"reload": 2.8, "burst_interval": 0.16, "muzzles": 3, "recoil": 0.20, "mode": 0, "damage": 7.0, "range": 29.0},
	"cannon": {"reload": 1.3, "burst_interval": 0.0, "muzzles": 2, "recoil": 0.12, "mode": 0, "damage": 12.0, "range": 23.0},
	"aa_turret": {"reload": 1.0, "burst_interval": 0.0, "muzzles": 0, "recoil": 0.0, "mode": 2, "damage": 5.5, "range": 34.0},
}
const TURRET_SLEW := 2.6
const AIM_TOLERANCE := 0.13
const RECOIL_TIME := 0.315
const RECOIL_KICK := 0.055
const HULL_HP := 100.0

## Per-kind slew used by the UE/OVERDARE ISM demo (KeplerSettings.lua), for A/B runs.
const UE_DEMO_SLEW_DEG := {"heavy_turret": 60.0, "cannon": 90.0, "aa_turret": 120.0}


static func apply(model: Resource, kind: String, slew_preset := "kepler") -> void:
	var spec: Dictionary = KINDS.get(kind, KINDS["cannon"])
	model.id = StringName(kind)
	model.turret_slew = deg_to_rad(UE_DEMO_SLEW_DEG[kind]) if slew_preset == "ue" and UE_DEMO_SLEW_DEG.has(kind) else TURRET_SLEW
	model.reload = spec.reload
	model.burst_interval = spec.burst_interval
	model.aim_tolerance = AIM_TOLERANCE
	model.recoil_mode = spec.mode
	model.recoil_distance = spec.recoil
	model.recoil_time = RECOIL_TIME
	model.recoil_kick = RECOIL_KICK
	model.max_hp = HULL_HP
	model.damage = spec.damage
	model.weapon_range = spec.range
