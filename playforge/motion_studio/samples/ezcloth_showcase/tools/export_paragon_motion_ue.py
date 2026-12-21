"""Read Paragon AnimSequences with UE 5.6's PythonScript commandlet.

Set EZCLOTH_PARAGON_EXPORT_CONFIG to a JSON file, then run UnrealEditor-Cmd
<project>.uproject -run=pythonscript -script=<this file> -unattended -nullrhi.

{"out":"D:/motions","heroes":{"sparrow":{},"countess":{"mesh":"/Game/.../Countess",
 "clips":[{"path":"/Game/.../Idle","label":"Idle"},
          {"path":"/Game/.../Run","label":"Run"},
          {"path":"/Game/.../Attack","label":"Attack"}]}}}

No clips means catalog only. Export three selected clips in order.
The binary stream has no header: clip, frame, bone, then seven little-endian
float32s (Godot component position in metres and component rotation delta xyzw).
"""
import json
import math
import os
from pathlib import Path
import struct

import unreal


HERO_ROOTS = {
    "sparrow": "/Game/ParagonSparrow",
    "countess": "/Game/ParagonCountess",
    "gideon": "/Game/ParagonGideon",
}
FPS = 60
TRANSFORM = struct.Struct("<7f")


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False) + "\n",
                    encoding="utf-8")


def skeleton_path(asset):
    skeleton = asset.get_editor_property("skeleton")
    return skeleton.get_path_name() if skeleton else None


def catalog(out, hero, root):
    registry = unreal.AssetRegistryHelpers.get_asset_registry()
    # Commandlets can start before the editor's background scan completes.
    registry.scan_paths_synchronous([root], True)
    assets = registry.get_assets_by_path(root, recursive=True) or []
    clips = []
    for asset in sorted(assets, key=lambda a: str(a.package_name)):
        if str(asset.asset_class_path.asset_name) != "AnimSequence":
            continue
        path = str(asset.package_name)
        seq = asset.get_asset()
        if not isinstance(seq, unreal.AnimSequence):
            unreal.log_warning(f"Cannot load AnimSequence: {path}")
            continue
        clips.append({"path": path, "key": seq.get_name(), "duration": seq.get_play_length(),
                      "skeleton": skeleton_path(seq)})
    write_json(out / f"{hero}.catalog.json", {"hero": hero, "root": root, "clips": clips})
    unreal.log(f"Paragon catalog {hero}: {len(clips)} AnimSequences under {root}")


def godot_delta(q, ref):
    # q * inverse(ref), both in UE component space. Swapping Y/Z is a
    # reflection: quaternion imaginary components transform by det(B) * B.
    x = q.x * ref.w - q.w * ref.x - q.y * ref.z + q.z * ref.y
    y = q.y * ref.w - q.w * ref.y - q.z * ref.x + q.x * ref.z
    z = q.z * ref.w - q.w * ref.z - q.x * ref.y + q.y * ref.x
    w = q.w * ref.w + q.x * ref.x + q.y * ref.y + q.z * ref.z
    length = math.sqrt(x*x + y*y + z*z + w*w)
    if not math.isfinite(length) or length < 1e-8:
        raise ValueError("Invalid component-space rotation")
    return -x/length, -z/length, -y/length, w/length


def sample(stream, seq, duration, options, bones):
    api = unreal.AnimPoseExtensions
    world = unreal.AnimPoseSpaces.WORLD
    # Play length is a UE float. Snap near-integer counts to avoid exporting
    # a duplicate last key due to float32 roundoff, e.g. 1.2f * 60 > 72.
    count = duration * FPS
    if math.isclose(count, round(count), rel_tol=1e-7):
        count = round(count)
    frames = math.ceil(count)
    if not 2 <= frames <= 3600:
        raise ValueError(f"Expected 2 to 3600 frames: {seq.get_name()}")
    for frame in range(frames):
        pose = api.get_anim_pose_at_time(seq, frame / FPS, options)
        if not pose or not api.is_valid(pose):
            raise ValueError(f"Invalid pose in {seq.get_path_name()} at frame {frame}")
        if frame == 0:
            names = list(api.get_bone_names(pose))
            keys = [str(name) for name in names]
            if not keys or (bones and bones != keys):
                raise ValueError(f"Inconsistent skeleton in {seq.get_path_name()}")
            bones[:] = keys
            root = next((n for n in names if str(n).lower() == "root"), names[0])
            refs = [api.get_ref_bone_pose(pose, name, world).rotation for name in names]
            origin = api.get_bone_pose(pose, root, world).translation

        # Remove root travel on the ground, retaining the starting offset,
        # vertical motion, facing changes, and all pelvis movement relative to root.
        current = api.get_bone_pose(pose, root, world).translation
        dx, dy = current.x - origin.x, current.y - origin.y
        for name, ref in zip(names, refs):
            transform = api.get_bone_pose(pose, name, world)
            p = transform.translation
            xyz = ((p.x - dx) * .01, p.z * .01, (p.y - dy) * .01)
            if not all(map(math.isfinite, xyz)):
                raise ValueError(f"Invalid position for {name} at frame {frame}")
            stream.write(TRANSFORM.pack(*xyz, *godot_delta(transform.rotation, ref)))
    return frames


def export(out, hero, spec):
    if len(spec["clips"]) != 3:
        raise ValueError(f"{hero}: select exactly three clips")
    mesh = unreal.load_asset(spec["mesh"])
    if not isinstance(mesh, unreal.SkeletalMesh) or not skeleton_path(mesh):
        raise ValueError(f"{hero}: expected a SkeletalMesh with a skeleton at {spec['mesh']}")
    options = unreal.AnimPoseEvaluationOptions()
    options.set_editor_property("optional_skeletal_mesh", mesh)
    options.set_editor_property("evaluate_curves", False)
    options.set_editor_property("extract_root_motion", False)
    options.set_editor_property("incorporate_root_motion_into_pose", True)
    bones, clips = [], []
    binary = out / f"{hero}.motion.bin"
    index = out / f"{hero}.motion.json"
    tmp_bin = binary.with_suffix(".bin.tmp")
    tmp_idx = index.with_suffix(".json.tmp")
    try:
        with tmp_bin.open("wb") as stream:
            for clip in spec["clips"]:
                path = clip["path"]
                seq = unreal.load_asset(path)
                if not isinstance(seq, unreal.AnimSequence):
                    raise ValueError(f"Expected AnimSequence at {path}")
                if skeleton_path(seq) != skeleton_path(mesh):
                    raise ValueError(f"Skeleton mismatch: {path} and {spec['mesh']}")
                key = seq.get_name()
                if any(c["key"] == key for c in clips):
                    raise ValueError(f"Duplicate animation name for {hero}: {key}")
                duration = seq.get_play_length()
                if not math.isfinite(duration) or duration <= 0:
                    raise ValueError(f"Invalid duration for {path}: {duration}")
                frames = sample(stream, seq, duration, options, bones)
                clips.append({"key": key, "label": clip.get("label") or key, "frames": frames,
                              "duration": duration, "path": path})
                unreal.log(f"Paragon {hero}/{key}: {frames} frames, {len(bones)} bones")
        write_json(tmp_idx, {"version": 1, "hero": hero, "bones": bones, "clips": clips})
        tmp_bin.replace(binary)
        tmp_idx.replace(index)
    finally:
        tmp_bin.unlink(missing_ok=True)
        tmp_idx.unlink(missing_ok=True)


def main():
    config = Path(os.environ["EZCLOTH_PARAGON_EXPORT_CONFIG"])
    data = json.loads(config.read_text(encoding="utf-8-sig"))
    out = Path(data["out"])
    if not out.is_absolute() or not data["heroes"]:
        raise ValueError("Specify an absolute output directory and at least one hero")
    out.mkdir(parents=True, exist_ok=True)
    for hero, spec in data["heroes"].items():
        if hero not in HERO_ROOTS:
            raise ValueError(f"Unknown Paragon hero: {hero}")
        if spec.get("clips"):
            export(out, hero, spec)
        else:
            catalog(out, hero, spec.get("root", HERO_ROOTS[hero]))


if __name__ == "__main__":
    main()
