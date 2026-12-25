# Run the official map in PIE at a fixed 60 fps, then at each capture frame:
#   * render every CAM_<id> through a SceneCapture2D (FinalColorLDR, 1600x900) -> ref/<id>_f<frame>.png
#   * dump effective runtime KawaiiPhysics node settings per anim instance (after BP/ABP bindings ran)
#   * dump component-space bone transforms of every skeletal mesh component
# Every frame it records skeletal mesh component world transforms so Godot can replay actor motion.
# Requires DefaultEngine.ini [/Script/Engine.Engine] bUseFixedFrameRate=True, FixedFrameRate=60.
# Launch with the full editor (UnrealEditor.exe ... -RenderOffscreen); the script quits the editor itself.
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import unreal  # noqa: E402

import kps_common as K  # noqa: E402

FPS = 60
CAPTURE_FRAMES = [60, 120]
WARMUP_EDITOR_TICKS = 30
OUT = K.out_dir()
REF_DIR = os.path.join(OUT, "ref")
os.makedirs(REF_DIR, exist_ok=True)

state = {"phase": "load", "ticks": 0, "frame": -1, "handle": None, "tracks": {}, "captures": {}, "settings": None, "cams": [], "last_time": None}


def pie_world():
    return unreal.get_editor_subsystem(unreal.UnrealEditorSubsystem).get_game_world()


def comp_key(comp):
    return comp.get_owner().get_actor_label() + "/" + comp.get_name()


def skel_comps(world):
    out = []
    for actor in unreal.GameplayStatics.get_all_actors_of_class(world, unreal.Actor):
        for comp in actor.get_components_by_class(unreal.SkeletalMeshComponent):
            out.append(comp)
    return out


def record_tracks(world, frame):
    for comp in skel_comps(world):
        key = comp_key(comp)
        state["tracks"].setdefault(key, []).append([frame] + K.vec(comp.get_world_location()) + K.quat(comp.get_world_rotation().quaternion()))


def bone_pose(comp):
    count = comp.get_num_bones()
    bones = {}
    for i in range(count):
        name = comp.get_bone_name(i)
        t = comp.get_socket_transform(name, unreal.RelativeTransformSpace.RTS_COMPONENT)
        bones[str(name)] = K.vec(t.translation) + K.quat(t.rotation)
    return bones


def dump_settings(world):
    out = {}
    for comp in skel_comps(world):
        inst = comp.get_anim_instance()
        entry = {
            "actor": comp.get_owner().get_actor_label(),
            "actor_class": comp.get_owner().get_class().get_path_name(),
            "folder": str(comp.get_owner().get_folder_path()) if hasattr(comp.get_owner(), "get_folder_path") else "",
            "mesh": comp.get_skeletal_mesh_asset().get_path_name() if comp.get_skeletal_mesh_asset() else None,
            "anim_instance": inst.get_class().get_path_name() if inst else None,
            "actor_props": K.parse_prop_lines(unreal.KPSExportLibrary.export_object_properties(comp.get_owner(), True)),
            "nodes": {},
        }
        post = comp.get_post_process_instance() if hasattr(comp, "get_post_process_instance") else None
        for label, obj in (("main", inst), ("post", post)):
            if obj is None:
                continue
            for prop in K.kawaii_struct_props(obj):
                entry["nodes"][label + ":" + prop] = K.parse_prop_lines(unreal.KPSExportLibrary.export_struct_members(obj, prop))
        out[comp_key(comp)] = entry
    return out


def find_capture_actor(world, example_id):
    for actor in unreal.GameplayStatics.get_all_actors_of_class(world, unreal.SceneCapture2D):
        if actor.get_actor_label() == "KPSCAP_" + example_id:
            return actor
    return None


def capture_all(world, frame):
    shots = []
    for cam in state["cams"]:
        rt = unreal.RenderingLibrary.create_render_target2d(world, K.CAPTURE_W, K.CAPTURE_H, unreal.TextureRenderTargetFormat.RTF_RGBA8_SRGB)
        cap = find_capture_actor(world, cam["id"])
        if cap is None:
            raise RuntimeError("missing KPSCAP_" + cam["id"] + " in PIE world")
        sc = cap.capture_component2d
        sc.set_editor_property("fov_angle", cam["fov"])
        sc.set_editor_property("texture_target", rt)
        sc.set_editor_property("capture_source", unreal.SceneCaptureSource.SCS_FINAL_COLOR_LDR)
        sc.set_editor_property("capture_every_frame", False)
        sc.set_editor_property("capture_on_movement", False)
        pps = sc.get_editor_property("post_process_settings")
        pps.set_editor_property("override_auto_exposure_method", True)
        pps.set_editor_property("auto_exposure_method", unreal.AutoExposureMethod.AEM_MANUAL)
        pps.set_editor_property("override_auto_exposure_bias", True)
        pps.set_editor_property("auto_exposure_bias", cam.get("exposure_bias", 10.0))
        pps.set_editor_property("override_auto_exposure_apply_physical_camera_exposure", True)
        pps.set_editor_property("auto_exposure_apply_physical_camera_exposure", False)
        sc.set_editor_property("post_process_settings", pps)
        sc.capture_scene()
        name = "%s_f%03d" % (cam["id"], frame)
        unreal.RenderingLibrary.export_render_target(world, rt, REF_DIR, name + ".png")
        shots.append(name + ".png")
    return shots


def tick(_dt):
    try:
        _tick()
    except Exception as exc:  # never leave the editor hanging
        unreal.log_error("KPS_CAPTURE_EXCEPTION %r" % exc)
        finish(error=repr(exc))


def _tick():
    state["ticks"] += 1
    les = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
    if state["phase"] == "load":
        world = K.load_map()
        for cam in unreal.GameplayStatics.get_all_actors_of_class(world, unreal.CameraActor):
            label = cam.get_actor_label()
            if label.startswith("CAM_"):
                comp = cam.camera_component
                state["cams"].append({"id": label[4:], "loc": cam.get_actor_location(), "rot": cam.get_actor_rotation(), "fov": comp.get_editor_property("field_of_view")})
        # Transient (unsaved) capture actors in the editor world; PIE duplicates them.
        actor_sub = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
        for cam in state["cams"]:
            cap = actor_sub.spawn_actor_from_class(unreal.SceneCapture2D, cam["loc"], cam["rot"])
            cap.set_actor_label("KPSCAP_" + cam["id"])
            cap.capture_component2d.set_editor_property("capture_every_frame", False)
            cap.capture_component2d.set_editor_property("capture_on_movement", False)
        state["phase"] = "warm"
        state["ticks"] = 0
        return
    if state["phase"] == "warm":
        if state["ticks"] < WARMUP_EDITOR_TICKS:
            return
        les.editor_request_begin_play()
        state["phase"] = "pie_wait"
        return
    if state["phase"] == "pie_wait":
        world = pie_world()
        if world is None:
            return
        state["phase"] = "run"
        state["frame"] = -1
        return
    if state["phase"] == "run":
        world = pie_world()
        if world is None:
            finish(error="PIE world vanished")
            return
        t = unreal.GameplayStatics.get_time_seconds(world)
        if state["last_time"] is not None and abs(t - state["last_time"]) < 1e-6:
            return  # no game tick since last slate tick
        state["last_time"] = t
        state["frame"] += 1
        frame = state["frame"]
        record_tracks(world, frame)
        if frame == 1:
            state["settings"] = dump_settings(world)
        if frame in CAPTURE_FRAMES:
            poses = {comp_key(c): bone_pose(c) for c in skel_comps(world)}
            state["captures"][frame] = {"time": t, "shots": capture_all(world, frame), "poses_file": "poses_f%03d.json" % frame}
            K.write_json(os.path.join(OUT, "poses_f%03d.json" % frame), poses)
            unreal.log("KPS_CAPTURED frame=%d time=%.4f" % (frame, t))
        if frame >= max(CAPTURE_FRAMES):
            finish()


def finish(error=None):
    if state["handle"] is not None:
        unreal.unregister_slate_post_tick_callback(state["handle"])
        state["handle"] = None
    K.write_json(os.path.join(OUT, "runtime_capture.json"), {
        "fps": FPS,
        "capture_frames": CAPTURE_FRAMES,
        "captures": state["captures"],
        "error": error,
        "resolution": [K.CAPTURE_W, K.CAPTURE_H],
    })
    if state["settings"] is not None:
        K.write_json(os.path.join(OUT, "runtime_settings.json"), state["settings"])
    K.write_json(os.path.join(OUT, "component_tracks.json"), state["tracks"])
    unreal.log("KPS_CAPTURE_DONE error=%s frames=%d" % (error, state["frame"]))
    les = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
    if les.is_in_play_in_editor():
        les.editor_request_end_play()
    unreal.SystemLibrary.quit_editor()


state["handle"] = unreal.register_slate_post_tick_callback(tick)
