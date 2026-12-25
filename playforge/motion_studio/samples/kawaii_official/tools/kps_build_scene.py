#!/usr/bin/env python3
"""Convert the UE capture of the official KawaiiPhysics sample (v1.21.0) into Godot-frame data.

Input  (samples/kawaii_official/.local-assets/ue_export/):
    level_actors.json, cameras.json, runtime_settings.json, component_tracks.json,
    runtime_capture.json, poses_fNNN.json
Output (samples/kawaii_official/data/kps_scene.json, committed): everything the Godot scene needs,
already converted into the glTF/Godot frame used by the UE glTF exporter:

    UE (X fwd, Y right, Z up, cm, left-handed)  ->  Godot (x, y, z) = (X, Z, Y) * 0.01

KawaiiPhysics modifier entries are written in the flat `kawaii_modifiers.json` v6 schema consumed by
KawaiiModifiersCodec. That codec maps UE vectors with (x, z, -y), so vectors are pre-mirrored
(Y negated) and rotators get yaw/roll negated; codec(mirrored) == exporter mapping (X, Z, Y).
"""
from __future__ import annotations

import json
import math
import os
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SAMPLE = HERE.parent
EXPORT = SAMPLE / ".local-assets" / "ue_export"
OUT = SAMPLE / "data" / "kps_scene.json"

MESH_GLB = {
    "GrayChan": "GrayChan",
    "GrayChan_UsePostProcessABP": "GrayChan",
    "S_Chain": "S_Chain",
    "SKM_Skirt": "SKM_Skirt",
    "S_Skirt": "S_Skirt",
    "test_kano1": "test_kano1",
}
# Base animation fed into each anim blueprint (verified against captured poses by the Godot test).
ABP_BASE_ANIM = {
    "ABP_GC_": "ThirdPersonRun",
    "PABP_GC_": "ThirdPersonRun",
    "TABP_": "ThirdPersonRun",
    "ABP_Kano_": "kano_run_cycle_for_UE",
    "ABP_Skirt_": "A_CheckSkirt",
    "PABP_Skirt": "A_CheckSkirt",
    "ABP_Chain_": "",
}
SINGLE_NODE_ANIM_ALIASES = {
    "ThirdPersonRun_UseAnimNotify": "ThirdPersonRun",
    "ThirdPersonRun_UseAnimNotify_Filtered": "ThirdPersonRun",
    "ThirdPersonRun_UseAnimNotifyState": "ThirdPersonRun",
    "ThirdPersonRun_UseAnimNotifyState_Filtered": "ThirdPersonRun",
    "ThirdPersonRun_SetAlphaConstant": "ThirdPersonRun",
    "ThirdPersonRun_SetAlphaCurve": "ThirdPersonRun",
    "ThirdPersonRun_ControlAlpha": "ThirdPersonRun",
}
FLT_MAX_TEXT = "340282346638528859811704183484516925440"


# --------------------------------------------------------------------------- UE ExportText parser
class _P:
    def __init__(self, s: str):
        self.s = s
        self.i = 0

    def peek(self) -> str:
        return self.s[self.i] if self.i < len(self.s) else ""

    def value(self):
        c = self.peek()
        if c == "(":
            return self.group()
        if c == '"':
            return self.string()
        start = self.i
        depth = 0
        while self.i < len(self.s):
            ch = self.s[self.i]
            if ch == "(":
                depth += 1
            elif ch == ")":
                if depth == 0:
                    break
                depth -= 1
            elif ch == "," and depth == 0:
                break
            elif ch == "'":
                # Class'Path' object reference
                j = self.s.find("'", self.i + 1)
                self.i = j if j > 0 else self.i
            self.i += 1
        return _scalar(self.s[start:self.i].strip())

    def string(self):
        self.i += 1
        out = []
        while self.i < len(self.s) and self.s[self.i] != '"':
            if self.s[self.i] == "\\" and self.i + 1 < len(self.s):
                self.i += 1
            out.append(self.s[self.i])
            self.i += 1
        self.i += 1
        return "".join(out)

    def group(self):
        self.i += 1  # (
        if self.peek() == ")":
            self.i += 1
            return {}
        m = re.match(r"([A-Za-z_][A-Za-z0-9_]*(?:\[\d+\])?)=", self.s[self.i:])
        if m:
            out = {}
            while True:
                m = re.match(r"([A-Za-z_][A-Za-z0-9_]*(?:\[\d+\])?)=", self.s[self.i:])
                if not m:
                    break
                self.i += m.end()
                out[m.group(1)] = self.value()
                if self.peek() == ",":
                    self.i += 1
                    continue
                break
            if self.peek() == ")":
                self.i += 1
            return out
        arr = []
        while self.i < len(self.s) and self.peek() != ")":
            arr.append(self.value())
            if self.peek() == ",":
                self.i += 1
        self.i += 1
        return arr


def _scalar(t: str):
    if t in ("True", "False"):
        return t == "True"
    if re.fullmatch(r"[-+]?\d+", t):
        return int(t)
    if re.fullmatch(r"[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?", t):
        return float(t)
    return t


def ue_parse(text: str):
    if text is None:
        return None
    text = text.strip()
    if text == "":
        return []
    if text.startswith("(") or text.startswith('"'):
        return _P(text).value()
    return _scalar(text)


def as_list(v):
    if v in (None, "", {}):
        return []
    if isinstance(v, list):
        return v
    return [v]


def bone_name(v) -> str:
    if isinstance(v, dict):
        return str(v.get("BoneName", "")) if v.get("BoneName") not in (None, "None") else ""
    return "" if v in (None, "None") else str(v)


def vec(v, default=(0.0, 0.0, 0.0)):
    if isinstance(v, dict):
        return [float(v.get("X", default[0])), float(v.get("Y", default[1])), float(v.get("Z", default[2]))]
    return list(default)


def rotator(v):
    if isinstance(v, dict):
        return [float(v.get("Pitch", 0.0)), float(v.get("Yaw", 0.0)), float(v.get("Roll", 0.0))]
    return [0.0, 0.0, 0.0]


# --------------------------------------------------------------------------- frame conversion
def ue_to_godot_pos(p):
    return [p[0] * 0.01, p[2] * 0.01, p[1] * 0.01]


def ue_to_godot_quat(q):
    # Reflection S = swap(Y, Z): quaternion vector part -> -(S v), w unchanged.
    x, y, z, w = q
    return [-x, -z, -y, w]


def ue_rotator_to_quat(r):
    """UE FRotator(pitch, yaw, roll) degrees -> FQuat (x, y, z, w), same formula as FRotator::Quaternion."""
    p, y, ro = (math.radians(a) * 0.5 for a in r)
    sp, cp = math.sin(p), math.cos(p)
    sy, cy = math.sin(y), math.cos(y)
    sr, cr = math.sin(ro), math.cos(ro)
    return [cr * sp * sy - sr * cp * cy, -cr * sp * cy - sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy]


def mirror_vec_for_codec(v):
    return {"x": v[0], "y": -v[1], "z": v[2]}


def mirror_rot_for_codec(r):
    return {"pitch": r[0], "yaw": -r[1], "roll": -r[2]}


# --------------------------------------------------------------------------- modifier conversion
def curve_used(v) -> bool:
    if not isinstance(v, dict):
        return False
    ed = v.get("EditorCurveData", {})
    keys = ed.get("Keys") if isinstance(ed, dict) else None
    return bool(keys)


def convert_limits(node: dict, notes: list):
    out = []
    for key, ltype in (("SphericalLimits", "Sphere"), ("CapsuleLimits", "Capsule"), ("BoxLimits", "Box"), ("PlanarLimits", "Planar"), ("TaperedCapsuleLimits", "TaperedCapsule")):
        for src_key in (key, key + "Data"):
            for lim in as_list(ue_parse(node.get(src_key, ""))):
                if not isinstance(lim, dict):
                    continue
                if lim.get("bEnable") is False:
                    continue
                entry = {
                    "type": ltype,
                    "drivingBone": bone_name(lim.get("DrivingBone")),
                    "offsetLocation": mirror_vec_for_codec(vec(lim.get("OffsetLocation"))),
                    "offsetRotation": mirror_rot_for_codec(rotator(lim.get("OffsetRotation"))),
                    "radius": float(lim.get("Radius", 5.0)),
                    "length": float(lim.get("Length", 10.0)),
                    "limitType": str(lim.get("LimitType", "Outer")),
                    "source": src_key,
                }
                if ltype == "Box":
                    e = vec(lim.get("Extent"), (5.0, 5.0, 5.0))
                    entry["extent"] = {"x": e[0], "y": e[1], "z": e[2]}
                if ltype == "TaperedCapsule":
                    entry["radius0"] = float(lim.get("Radius0", lim.get("Radius", 5.0)))
                    entry["radius1"] = float(lim.get("Radius1", 3.0))
                out.append(entry)
    return out


def convert_node(name: str, node: dict, notes: list) -> dict:
    phys = ue_parse(node.get("PhysicsSettings", "")) or {}
    gravity = vec(ue_parse(node.get("Gravity", "")))
    if node.get("bUseDefaultGravityZProjectSetting") == "True":
        gravity = [0.0, 0.0, -980.0]
    ext = vec(ue_parse(node.get("SimpleExternalForce", "")))
    sync_bones = []
    for sb in as_list(ue_parse(node.get("SyncBones", ""))):
        if not isinstance(sb, dict):
            continue
        targets = []
        for tr in as_list(sb.get("TargetRoots", [])):
            if isinstance(tr, dict):
                targets.append({"bone": bone_name(tr.get("Bone")), "includeChildBones": bool(tr.get("bIncludeChildBones", True))})
        gs = vec(sb.get("GlobalScale"), (1.0, 1.0, 1.0))
        sync_bones.append({
            "bone": bone_name(sb.get("Bone")),
            "targetRoots": targets,
            "globalScale": {"x": gs[0], "y": gs[1], "z": gs[2]},
            "applyDirectionX": str(sb.get("ApplyDirectionX", "Both")),
            "applyDirectionY": str(sb.get("ApplyDirectionY", "Both")),
            "applyDirectionZ": str(sb.get("ApplyDirectionZ", "Both")),
            "enableDistanceAttenuation": bool(sb.get("bEnableDistanceAttenuation", False)),
            "attenuationInnerRadius": float(sb.get("AttenuationInnerRadius", 0.0)),
            "attenuationOuterRadius": float(sb.get("AttenuationOuterRadius", 0.0)),
            "maxAttenuationRate": float(sb.get("MaxAttenuationRate", 1.0)),
        })
    constraints = []
    for key in ("BoneConstraints", "BoneConstraintsData"):
        for bc in as_list(ue_parse(node.get(key, ""))):
            if isinstance(bc, dict):
                constraints.append({
                    "bone1": bone_name(bc.get("Bone1")),
                    "bone2": bone_name(bc.get("Bone2")),
                    "overrideCompliance": bool(bc.get("bOverrideCompliance", False)),
                    "complianceType": str(bc.get("ComplianceType", "Leather")),
                })
    # Unsupported / approximated features are reported, never silently dropped.
    if node.get("SimulationSpace", "ComponentSpace") != "ComponentSpace":
        notes.append("SimulationSpace=" + node.get("SimulationSpace"))
    if node.get("bAllowWorldCollision") == "True":
        notes.append("World collision (bAllowWorldCollision) not reproduced")
    if node.get("bEnableWind") == "True":
        notes.append("WindDirectionalSource wind not reproduced")
    if ue_parse(node.get("ExternalForces", "")) not in ([], None, {}):
        notes.append("ExternalForces instanced structs not reproduced")
    if ue_parse(node.get("CustomExternalForces", "")) not in ([], None, {}):
        notes.append("CustomExternalForces not reproduced")
    if node.get("bUseSharedCollision") == "True" or node.get("bSharedCollisionSource") == "True":
        notes.append("Shared collision not reproduced")
    move_scale = vec(ue_parse(node.get("SkelCompMoveScale", "")), (1.0, 1.0, 1.0))
    if any(abs(m - 1.0) > 1e-4 for m in move_scale):
        notes.append("SkelCompMoveScale=%s not reproduced" % move_scale)
    for ck in ("DampingCurveData", "StiffnessCurveData", "WorldDampingLocationCurveData", "WorldDampingRotationCurveData", "RadiusCurveData", "LimitAngleCurveData"):
        if curve_used(ue_parse(node.get(ck, ""))):
            notes.append(ck + " curve not reproduced (constant base value used)")
    if node.get("PlanarConstraint", "None") not in ("None", ""):
        notes.append("PlanarConstraint=" + node.get("PlanarConstraint") + " not reproduced")
    try:
        tele = float(node.get("TeleportDistanceThreshold", 300.0))
        if abs(tele - 300.0) > 1e-3:
            notes.append("TeleportDistanceThreshold=%g (Godot uses 300)" % tele)
        trot = float(node.get("TeleportRotationThreshold", 10.0))
        if abs(trot - 10.0) > 1e-3:
            notes.append("TeleportRotationThreshold=%g (Godot uses 10)" % trot)
    except ValueError:
        pass
    excl = [bone_name(b) for b in as_list(ue_parse(node.get("ExcludeBones", "")))]
    addl = []
    for b in as_list(ue_parse(node.get("AdditionalRootBones", ""))):
        addl.append(bone_name(b.get("RootBone") if isinstance(b, dict) and "RootBone" in b else b))
    alpha = float(node.get("ActualAlpha", node.get("Alpha", 1.0)) or 1.0)
    return {
        "id": name,
        "name": name,
        "type": "KawaiiPhysics",
        "rootBone": bone_name(ue_parse(node.get("RootBone", ""))),
        "excludeBones": [b for b in excl if b],
        "additionalRootBones": [b for b in addl if b],
        "dummyBoneLength": float(node.get("DummyBoneLength", 0.0)),
        "boneSubdivisionCount": int(node.get("BoneSubdivisionCount", 0) or 0),
        "physicsSettings": {
            "damping": float(phys.get("Damping", 0.1)),
            "stiffness": float(phys.get("Stiffness", 0.05)),
            "worldDampingLocation": float(phys.get("WorldDampingLocation", 0.8)),
            "worldDampingRotation": float(phys.get("WorldDampingRotation", 0.8)),
            "radius": float(phys.get("Radius", 3.0)),
            "limitAngle": float(phys.get("LimitAngle", 0.0)),
        },
        "gravity": mirror_vec_for_codec(gravity),
        "simpleExternalForce": mirror_vec_for_codec(ext),
        "windScale": float(node.get("WindScale", 1.0)),
        "targetFramerate": int(node.get("TargetFramerate", 60) or 60),
        "warmUpFrames": int(node.get("WarmUpFrames", 0) or 0) if node.get("bNeedWarmUp") == "True" else 0,
        "alpha": alpha,
        "limits": convert_limits(node, notes),
        "syncBones": sync_bones,
        "boneConstraintCompliance": node.get("BoneConstraintGlobalComplianceType", "Leather"),
        "boneConstraintIterationsBeforeCollision": int(node.get("BoneConstraintIterationCountBeforeCollision", 1) or 1),
        "boneConstraintIterationsAfterCollision": int(node.get("BoneConstraintIterationCountAfterCollision", 1) or 1),
        "autoAddChildDummyBoneConstraint": node.get("bAutoAddChildDummyBoneConstraint", "True") == "True",
        "boneConstraintSubdivisionCount": int(node.get("BoneConstraintSubdivisionCount", 0) or 0),
        "boneConstraintSubdivisionFeedbackScale": float(node.get("BoneConstraintSubdivisionFeedbackScale", 1.0) or 1.0),
        "boneConstraints": constraints,
        "ue": {
            "simulationSpace": node.get("SimulationSpace", ""),
            "kawaiiPhysicsTag": node.get("KawaiiPhysicsTag", ""),
            "modifyBoneCount": len(as_list(ue_parse(node.get("ModifyBones", "")))),
        },
    }


# --------------------------------------------------------------------------- scene assembly
def asset_name(path: str | None) -> str:
    if not path:
        return ""
    return path.split(".")[-1].split("'")[0]


def base_anim_for(entry: dict, level_comp: dict | None) -> str:
    if level_comp and level_comp.get("anim_to_play"):
        name = asset_name(level_comp["anim_to_play"])
        return SINGLE_NODE_ANIM_ALIASES.get(name, name)
    abp = asset_name(entry.get("anim_instance") or "")
    for prefix, anim in ABP_BASE_ANIM.items():
        if abp.startswith(prefix):
            return anim
    return ""


def example_of(folder: str, cams: list, loc_ue) -> str:
    seg = folder.split("/")
    if len(seg) >= 2 and re.fullmatch(r"\d+-\d+", seg[1]):
        return seg[1]
    # Fall back to nearest stage by position.
    best, best_d = "", 1e18
    for c in cams:
        s = c["stage_location"]
        d = (s[1] - loc_ue[1]) ** 2 + (s[2] + 350.0 - loc_ue[2]) ** 2 * 4.0
        if d < best_d:
            best, best_d = c["id"], d
    return best


def main() -> int:
    level = json.loads((EXPORT / "level_actors.json").read_text(encoding="utf-8"))
    cams = json.loads((EXPORT / "cameras.json").read_text(encoding="utf-8"))["cameras"]
    settings = json.loads((EXPORT / "runtime_settings.json").read_text(encoding="utf-8"))
    tracks = json.loads((EXPORT / "component_tracks.json").read_text(encoding="utf-8"))
    capture = json.loads((EXPORT / "runtime_capture.json").read_text(encoding="utf-8"))

    level_comps = {}
    level_folders = {}
    texts = []
    for actor in level["actors"]:
        level_folders[actor["label"]] = actor["folder"]
        for comp in actor["components"]:
            level_comps[actor["label"] + "/" + comp["name"]] = comp
            if comp.get("text") and comp["class"] == "TextRenderComponent":
                w = comp["world"]
                texts.append({
                    "text": comp["text"].replace("\r", ""),
                    "pos": ue_to_godot_pos(w["loc"]),
                    "quat": ue_to_godot_quat(w["quat"] if "quat" in w else ue_rotator_to_quat(w["rot"])),
                    "rot_ue": w["rot"],
                    "world_size_m": float(comp.get("world_size", 26.0)) * 0.01,
                    "scale": w["scale"],
                    "folder": actor["folder"],
                })

    lights = []
    for actor in level["actors"]:
        if actor["class"].endswith(".DirectionalLight"):
            t = actor["transform"]
            comp = next((c for c in actor["components"] if "intensity" in c), {})
            col = comp.get("light_color") or {}
            lights.append({
                "type": "directional",
                "quat": ue_to_godot_quat(t.get("quat") or ue_rotator_to_quat(t["rot"])),
                "rot_ue": t["rot"],
                "intensity_lux": comp.get("intensity", 10.0),
                "color": [col.get("r", 255) / 255.0, col.get("g", 255) / 255.0, col.get("b", 255) / 255.0] if isinstance(col, dict) else [1, 1, 1],
            })

    cameras = []
    for c in cams:
        t = c["camera"]
        cameras.append({
            "id": c["id"],
            "label": c["label"],
            "title": c["title"],
            "folder": c["folder"],
            "pos": ue_to_godot_pos(t["loc"]),
            "quat": ue_to_godot_quat(t["quat"]),
            "stage_pos": ue_to_godot_pos(c["stage_location"]),
            "hfov_deg": c["hfov_deg"],
            "resolution": c["resolution"],
        })

    def ue_scale_to_godot(sc):
        return [float(sc[0]), float(sc[2]), float(sc[1])]

    characters = []
    for key, entry in sorted(settings.items()):
        mesh = asset_name(entry.get("mesh"))
        glb = MESH_GLB.get(mesh)
        track = tracks.get(key, [])
        if not track:
            continue
        first = track[0]
        notes: list[str] = []
        if glb is None:
            notes.append("mesh %s not exported (cloth/static skirt): shown in UE reference only" % mesh)
        mods = []
        for node_key, node in sorted(entry.get("nodes", {}).items()):
            mods.append(convert_node(node_key, node, notes))
        lc = level_comps.get(key)
        anim = base_anim_for(entry, lc)
        frames = [[f[0]] + ue_to_godot_pos(f[1:4]) + ue_to_godot_quat(f[4:8]) for f in track]
        # Compress static tracks.
        if all(abs(a - b) < 1e-6 for f in frames for a, b in zip(f[1:], frames[0][1:])):
            frames = frames[:1]
        folder = entry.get("folder", "")
        if folder in ("", "None"):
            folder = level_folders.get(entry.get("actor", ""), "")
        characters.append({
            "key": key,
            "actor": entry.get("actor"),
            "example": example_of(folder, cams, first[1:4]),
            "folder": folder,
            "mesh": mesh,
            "glb": glb or "",
            "anim_instance": asset_name(entry.get("anim_instance")),
            "base_anim": anim,
            "modifiers": {"schemaVersion": 6, "modifiers": mods},
            "notes": sorted(set(notes)),
            "track": frames,
            # UE component world scale -> Godot axes (X, Z, Y). Several examples scale actors x2.
            "scale": ue_scale_to_godot(((lc or {}).get("world") or {}).get("scale") or [1.0, 1.0, 1.0]),
        })

    examples = []
    for c in cameras:
        chars = [ch for ch in characters if ch["example"] == c["id"]]
        notes = sorted({n for ch in chars for n in ch["notes"]})
        examples.append({"id": c["id"], "title": c["title"], "character_count": len(chars), "notes": notes,
                         "modifier_count": sum(len(ch["modifiers"]["modifiers"]) for ch in chars)})

    frames_info = []
    for frame, info in sorted(capture["captures"].items(), key=lambda kv: int(kv[0])):
        frames_info.append({"frame": int(frame), "time": info["time"], "sim_steps": int(round(info["time"] * capture["fps"]))})

    data = {
        "source": {
            "repo": "https://github.com/pafuhana1213/KawaiiPhysics",
            "tag": "20260624-v1.21.0",
            "map": level["map"],
            "engine": "UE 5.6 (assets saved with 5.3)",
        },
        "frame_conversion": "godot(x,y,z) = ue(X,Z,Y) * 0.01 ; quat(x,y,z,w) -> (-x,-z,-y,w)",
        "fps": capture["fps"],
        "resolution": capture["resolution"],
        "capture_frames": frames_info,
        "cameras": cameras,
        "examples": examples,
        "texts": texts,
        "lights": lights,
        "characters": characters,
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print("KPS_SCENE_OK cameras=%d characters=%d texts=%d -> %s (%.1f KB)" % (len(cameras), len(characters), len(texts), OUT, OUT.stat().st_size / 1024))
    return 0


if __name__ == "__main__":
    sys.exit(main())
