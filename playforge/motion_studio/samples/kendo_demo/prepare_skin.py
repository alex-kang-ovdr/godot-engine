"""Build local skins. TEN assets use Character Studio's cloth weights and modifiers."""
import argparse
import json
import shutil
import sys
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("source", type=Path)
parser.add_argument("--ten", action="store_true")
parser.add_argument("--runtime", type=Path, help="motion_studio_kawaii/runtime directory")
args = parser.parse_args()
sys.path.insert(0, str(args.source.resolve()))
import assembler

project = Path(__file__).resolve().parents[3]
target = project / "local" / "nm"
target.mkdir(parents=True, exist_ok=True)
roles = {"longsleeve_leggings": "amber", "oda_rig_casual_run": "jade"}
V6_MODIFIER_KEYS = frozenset({
    "id", "type", "name", "enabled", "alpha", "rootBone", "root_bone",
    "additionalRootBones", "additional_root_bones", "excludeBones", "exclude_bones",
    "chainBones", "boneNames", "parentBone", "kind", "sourcePart", "partStem",
    "physicsSettings", "physics", "damping", "stiffness", "worldDampingLocation",
    "worldDampingRotation", "radius", "radiusCm", "limitAngle", "dummyBoneLength",
    "dummy_bone_length", "boneSubdivisionCount", "bone_subdivision_count", "gravity",
    "simpleExternalForce", "simple_external_force", "windScale", "targetFramerate",
    "timeScale", "warmUpFrames", "resetAfterTeleport", "limits", "collidableBones",
    "syncBones", "sync_bones", "boneConstraints", "bone_constraints",
    "boneConstraintCompliance", "bone_constraint_compliance",
    "boneConstraintIterationsBeforeCollision", "bone_constraint_iterations_before_collision",
    "boneConstraintIterationsAfterCollision", "bone_constraint_iterations_after_collision",
    "autoAddChildDummyBoneConstraint", "auto_add_child_dummy_bone_constraint",
    "boneConstraintSubdivisionCount", "bone_constraint_subdivision_count",
    "boneConstraintSubdivisionFeedbackScale", "bone_constraint_subdivision_feedback_scale",
    "autoSiblingNet", "auto_sibling_net", "autoSiblingNetClosedLoop",
    "auto_sibling_net_closed_loop", "states",
})
if args.ten:
    runtime = args.runtime or project / "addons" / "motion_studio_kawaii" / "runtime"
    for name in ("kawaii_modifiers_codec.gd", "kawaii_profile.gd", "kawaii_physics_modifier.gd"):
        if (runtime / name).is_file():
            shutil.copyfile(runtime / name, target / name)
        elif not (target / name).is_file():
            parser.error("Supply --runtime pointing to the Kawaii runtime with " + name)
    codec_path = target / "kawaii_modifiers_codec.gd"
    codec_bytes = codec_path.read_bytes()
    codec_bytes = codec_bytes.replace(
        b"\tvar rot_raw := raw.get(",
        b"\tvar rot_raw: Variant = raw.get(",
    )
    codec_path.write_bytes(codec_bytes)
    roles = {
        "classic_white": "ten_white", "pro_skirt_set": "ten_pro",
        "yukata_dress": "ten_flower", "xmas_special": "ten_xmas",
        "grandslam_elegance": "ten_slam", "hanbok_fullsleeve": "ten_hanbok",
        "npc_ace_008": "ten_ace", "petite_little_11": "ten_petite",
        "serena_power": "ten_power", "sporty_hotpants": "ten_sport",
        "longsleeve_leggings": "ten_jacket", "npc_chic_012": "ten_chic",
    }


def normalize(value):
    """Use the same Bip001 names in the GLB and collider/sync bone references."""
    if isinstance(value, str) and value.startswith("Bip001 "):
        return value.replace(" ", "-")
    if isinstance(value, list):
        return [normalize(v) for v in value]
    if isinstance(value, dict):
        return {k: normalize(v) for k, v in value.items()}
    return value


for preset, role in roles.items():
    cfg = next(p["cfg"] for p in assembler.SHOWCASE_PRESETS if p["id"] == preset)
    rig = "ten" if args.ten else "oda"
    model = assembler.assemble_character(dict(cfg, rigMode=rig), original_skin=not args.ten)
    if args.ten:
        chains = model["kawaiiChains"]
        weighted = [p["name"] for p in model["parts"] if any(p["clothWeights"])]
        if not chains or not weighted:
            raise ValueError(f"No weighted Cloth parts for {preset}")
        modifiers = normalize(assembler.build_kawaii_modifiers_dict(model))
        modifiers_v6 = [
            {key: value for key, value in modifier.items() if key in V6_MODIFIER_KEYS}
            for modifier in modifiers.get("modifiers", [])
            if isinstance(modifier, dict)
        ]
        v6_document = {"schemaVersion": 6, "modifiers": modifiers_v6}
        (target / (role + ".json")).write_text(json.dumps(v6_document), encoding="utf-8")
        for bone in model["skeleton"]:
            bone["name"] = normalize(bone["name"])
        print(role, len(chains), weighted)
    data = assembler.export_glb(model["parts"], scale_to_meters=0.01, skeleton=model["skeleton"], kawaii_chains=[])
    (target / (role + ".glb")).write_bytes(data)
    print(role, preset, len(data))
