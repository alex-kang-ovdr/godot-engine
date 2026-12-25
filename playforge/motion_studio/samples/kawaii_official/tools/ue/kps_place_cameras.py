# Place one CameraActor per example stage in the official map (L_KawaiiPhysicsSample) and save it.
# Idempotent: existing CAM_<id> actors are moved back to the canonical framing.
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import unreal  # noqa: E402

import kps_common as K  # noqa: E402


def main():
    out = K.out_dir()
    world = K.load_map()
    existing = {a.get_actor_label(): a for a in unreal.GameplayStatics.get_all_actors_of_class(world, unreal.CameraActor)}
    actor_sub = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
    cams = []
    for example_id, folder, texts, stage in K.stages(world):
        label = "CAM_" + example_id
        loc, rot = K.camera_transform_for_stage(stage)
        cam = existing.get(label)
        if cam is None:
            cam = actor_sub.spawn_actor_from_class(unreal.CameraActor, loc, rot)
            cam.set_actor_label(label)
        cam.set_actor_location_and_rotation(loc, rot, False, True)
        cam.set_folder_path(folder + "/" + K.CAMERA_FOLDER_SUFFIX)
        comp = cam.get_cine_camera_component() if hasattr(cam, "get_cine_camera_component") else cam.camera_component
        comp.set_editor_property("field_of_view", K.CAMERA_HFOV)
        comp.set_editor_property("aspect_ratio", K.CAPTURE_W / float(K.CAPTURE_H))
        comp.set_editor_property("constrain_aspect_ratio", True)
        title = texts[0].replace("\r", "").replace("\n", " ") if texts else example_id
        cams.append({
            "id": example_id,
            "label": label,
            "folder": folder,
            "title": title,
            "texts": [t.replace("\r", "") for t in texts],
            "stage_location": K.vec(stage.get_actor_location()),
            "camera": K.xform(cam.get_actor_transform()),
            "hfov_deg": K.CAMERA_HFOV,
            "aspect": K.CAPTURE_W / float(K.CAPTURE_H),
            "resolution": [K.CAPTURE_W, K.CAPTURE_H],
        })
    unreal.get_editor_subsystem(unreal.LevelEditorSubsystem).save_current_level()
    K.write_json(os.path.join(out, "cameras.json"), {"map": K.MAP, "cameras": cams})
    unreal.log("KPS_CAMERAS_DONE count=%d" % len(cams))


main()
