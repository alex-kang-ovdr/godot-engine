# Shared helpers for the KawaiiPhysics official sample (v1.21.0) -> Godot reconstruction pipeline.
import json
import os
import sys

import unreal

MAP = "/Game/KawaiiPhysicsSample/L_KawaiiPhysicsSample"
CAPTURE_W = 1600
CAPTURE_H = 900
CAMERA_HFOV = 60.0  # UE CameraComponent.FieldOfView is horizontal
CAMERA_DISTANCE = 1200.0  # cm in front of the exhibit line (x = 800)
CAMERA_HEIGHT = 400.0  # cm above the stage floor
EXHIBIT_X = 800.0
CAMERA_FOLDER_SUFFIX = "Cameras"


def out_dir():
    for arg in reversed(sys.argv):
        if not arg.endswith(".py"):
            os.makedirs(arg, exist_ok=True)
            return arg
    path = os.path.join(unreal.Paths.project_saved_dir(), "kps_dump")
    os.makedirs(path, exist_ok=True)
    return path


def vec(v):
    return [round(v.x, 4), round(v.y, 4), round(v.z, 4)]


def rot(r):
    return [round(r.pitch, 4), round(r.yaw, 4), round(r.roll, 4)]


def quat(q):
    return [round(q.x, 7), round(q.y, 7), round(q.z, 7), round(q.w, 7)]


def xform(t):
    return {"loc": vec(t.translation), "rot": rot(t.rotation.rotator()), "quat": quat(t.rotation), "scale": vec(t.scale3d)}


def write_json(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, ensure_ascii=False)


def editor_world():
    return unreal.get_editor_subsystem(unreal.UnrealEditorSubsystem).get_editor_world()


def load_map():
    unreal.get_editor_subsystem(unreal.LevelEditorSubsystem).load_level(MAP)
    return editor_world()


def stages(world):
    """Return [(example_id, title_lines, stage_actor)] sorted by example id."""
    out = []
    for actor in unreal.GameplayStatics.get_all_actors_of_class(world, unreal.Actor):
        if not actor.get_class().get_name().startswith("BP_SampleStage"):
            continue
        folder = str(actor.get_folder_path())
        example_id = folder.split("/")[-1]
        texts = [str(c.get_editor_property("text")) for c in actor.get_components_by_class(unreal.TextRenderComponent)]
        out.append((example_id, folder, texts, actor))

    def key(item):
        a, b = item[0].split("-")
        return (int(a), int(b))

    return sorted(out, key=key)


def camera_transform_for_stage(stage_actor):
    loc = stage_actor.get_actor_location()
    cam_loc = unreal.Vector(EXHIBIT_X - CAMERA_DISTANCE, loc.y, loc.z + CAMERA_HEIGHT)
    return cam_loc, unreal.Rotator(0.0, 0.0, 0.0)  # Rotator(roll, pitch, yaw) ctor order in Python is (roll, pitch, yaw)


def kawaii_struct_props(obj):
    """Names of KawaiiPhysics anim node struct properties on an anim instance / generated class."""
    names = []
    text = unreal.KPSExportLibrary.export_object_properties(obj, False)
    for line in text.splitlines():
        name = line.split("\t", 1)[0]
        if "KawaiiPhysics" in name and name.startswith("AnimGraphNode_"):
            names.append(name)
    return names


def parse_prop_lines(text):
    out = {}
    for line in text.splitlines():
        if "\t" in line:
            k, v = line.split("\t", 1)
            out[k] = v
    return out
