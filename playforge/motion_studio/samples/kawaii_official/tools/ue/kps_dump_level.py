# UE 5.6 editor Python: dump the official KawaiiPhysics sample level (v1.21.0)
# Usage: UnrealEditor-Cmd.exe <KawaiiPhysicsSample.uproject> -ExecutePythonScript="kps_dump_level.py <out_dir>" -unattended -nullrhi
import json
import os
import sys

import unreal

OUT_DIR = sys.argv[-1] if len(sys.argv) > 1 and not sys.argv[-1].endswith(".py") else os.path.join(unreal.Paths.project_saved_dir(), "kps_dump")
os.makedirs(OUT_DIR, exist_ok=True)
MAP = "/Game/KawaiiPhysicsSample/L_KawaiiPhysicsSample"


def vec(v):
    return [round(v.x, 4), round(v.y, 4), round(v.z, 4)]


def rot(r):
    return [round(r.pitch, 4), round(r.yaw, 4), round(r.roll, 4)]


def xform(t):
    return {"loc": vec(t.translation), "rot": rot(t.rotation.rotator()), "scale": vec(t.scale3d)}


def to_py(value, depth=0):
    """Best-effort reflection dump of a UE struct/obj value into JSON-able data."""
    if depth > 6:
        return str(value)
    if value is None or isinstance(value, (bool, int, float, str)):
        return value
    if isinstance(value, unreal.Name) or isinstance(value, unreal.Text):
        return str(value)
    if isinstance(value, unreal.Vector):
        return vec(value)
    if isinstance(value, unreal.Rotator):
        return rot(value)
    if isinstance(value, unreal.Quat):
        return [value.x, value.y, value.z, value.w]
    if isinstance(value, unreal.Transform):
        return xform(value)
    if isinstance(value, unreal.BoneReference):
        return str(value.get_editor_property("bone_name"))
    if isinstance(value, unreal.EnumBase):
        return str(value.name)
    if isinstance(value, unreal.Object):
        return value.get_path_name()
    if isinstance(value, (list, tuple, unreal.Array)):
        return [to_py(v, depth + 1) for v in value]
    if isinstance(value, (dict, unreal.Map)):
        return {str(k): to_py(v, depth + 1) for k, v in value.items()}
    if isinstance(value, unreal.StructBase):
        out = {}
        for name in dir(value):
            if name.startswith("_") or callable(getattr(type(value), name, None)):
                continue
            try:
                out[name] = to_py(value.get_editor_property(name), depth + 1)
            except Exception:
                pass
        if not out:
            out["__str__"] = str(value)
        return out
    return str(value)


def dump_kawaii_nodes(anim_bp_path):
    """Find every AnimGraphNode_KawaiiPhysics owned by the anim blueprint package."""
    bp = unreal.load_asset(anim_bp_path)
    if bp is None:
        return []
    nodes = []
    pkg = bp.get_outermost().get_path_name()
    cls = getattr(unreal, "AnimGraphNode_KawaiiPhysics", None)
    if cls is None:
        return [{"error": "AnimGraphNode_KawaiiPhysics class not exposed"}]
    for gnode in unreal.ObjectIterator(cls):
        if gnode.get_outermost().get_path_name() != pkg:
            continue
        try:
            node = gnode.get_editor_property("node")
        except Exception as exc:
            nodes.append({"graph_node": gnode.get_path_name(), "error": str(exc)})
            continue
        nodes.append({"graph_node": gnode.get_path_name(), "settings": to_py(node)})
    return nodes


def main():
    subsys = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
    subsys.load_level(MAP)
    world = unreal.get_editor_subsystem(unreal.UnrealEditorSubsystem).get_editor_world()
    actors = unreal.GameplayStatics.get_all_actors_of_class(world, unreal.Actor)
    out_actors = []
    anim_bps = set()
    for actor in actors:
        entry = {
            "name": actor.get_name(),
            "label": actor.get_actor_label(),
            "class": actor.get_class().get_path_name(),
            "folder": str(actor.get_folder_path()),
            "transform": xform(actor.get_actor_transform()),
            "components": [],
        }
        for comp in actor.get_components_by_class(unreal.SceneComponent):
            c = {
                "name": comp.get_name(),
                "class": comp.get_class().get_name(),
                "world": xform(comp.get_world_transform()),
                "relative": xform(comp.get_relative_transform()) if hasattr(comp, "get_relative_transform") else None,
                "attach_parent": comp.get_attach_parent().get_name() if comp.get_attach_parent() else None,
            }
            if isinstance(comp, unreal.SkeletalMeshComponent):
                mesh = comp.get_editor_property("skeletal_mesh_asset") if hasattr(comp, "skeletal_mesh_asset") else comp.get_editor_property("skeletal_mesh")
                c["skeletal_mesh"] = mesh.get_path_name() if mesh else None
                c["animation_mode"] = str(comp.get_editor_property("animation_mode"))
                abp = comp.get_editor_property("anim_class")
                c["anim_class"] = abp.get_path_name() if abp else None
                if abp:
                    anim_bps.add(abp.get_path_name().split(".")[0])
                try:
                    pp = comp.get_editor_property("post_process_anim_blueprint") if hasattr(comp, "post_process_anim_blueprint") else None
                    c["post_process_anim"] = pp.get_path_name() if pp else None
                except Exception:
                    pass
                try:
                    ad = comp.get_editor_property("animation_data")
                    anim = ad.get_editor_property("anim_to_play")
                    c["anim_to_play"] = anim.get_path_name() if anim else None
                except Exception:
                    pass
            if isinstance(comp, unreal.StaticMeshComponent):
                sm = comp.get_editor_property("static_mesh")
                c["static_mesh"] = sm.get_path_name() if sm else None
                c["materials"] = [m.get_path_name() if m else None for m in comp.get_materials()]
            if isinstance(comp, unreal.CameraComponent):
                c["fov"] = comp.get_editor_property("field_of_view")
                c["aspect"] = comp.get_editor_property("aspect_ratio")
                c["constrain_aspect"] = comp.get_editor_property("constrain_aspect_ratio")
            if isinstance(comp, unreal.TextRenderComponent):
                c["text"] = str(comp.get_editor_property("text"))
                c["world_size"] = comp.get_editor_property("world_size")
            if isinstance(comp, unreal.LightComponent):
                c["intensity"] = comp.get_editor_property("intensity")
                c["light_color"] = to_py(comp.get_editor_property("light_color"))
            entry["components"].append(c)
        out_actors.append(entry)

    # Also pick up anim BPs referenced only by Blueprint actor class defaults.
    reg = unreal.AssetRegistryHelpers.get_asset_registry()
    for ad in reg.get_assets_by_path("/Game/KawaiiPhysicsSample/Samples", recursive=True):
        if str(ad.asset_class_path.asset_name) in ("AnimBlueprint",):
            anim_bps.add(str(ad.package_name))
    kawaii = {p: dump_kawaii_nodes(p) for p in sorted(anim_bps)}
    with open(os.path.join(OUT_DIR, "level_actors.json"), "w", encoding="utf-8") as f:
        json.dump({"map": MAP, "actors": out_actors}, f, indent=1, ensure_ascii=False)
    with open(os.path.join(OUT_DIR, "kawaii_nodes.json"), "w", encoding="utf-8") as f:
        json.dump(kawaii, f, indent=1, ensure_ascii=False)
    unreal.log("KPS_DUMP_DONE actors=%d anim_bps=%d -> %s" % (len(out_actors), len(kawaii), OUT_DIR))


main()
