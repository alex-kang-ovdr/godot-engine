# Export the official sample's environment (static meshes + per-example cameras + lights) and the
# skinned characters/animations to glTF binary for the Godot reconstruction.
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import unreal  # noqa: E402

import kps_common as K  # noqa: E402

ROOT = "/Game/KawaiiPhysicsSample/Model"
SKELETAL = {
    "GrayChan": ROOT + "/GrayChan/Mesh/GrayChan",
    "S_Chain": ROOT + "/Chain/S_Chain",
    "SKM_Skirt": ROOT + "/Skirt/Meshs/SKM_Skirt",
    "S_Skirt": ROOT + "/Skirt/Meshs/S_Skirt",
    "test_kano1": ROOT + "/TAStyleKano/Mesh/test_kano1",
}
ANIMS = {
    "ThirdPersonRun": ROOT + "/GrayChan/Animations/ThirdPersonRun",
    "ThirdPersonIdle": ROOT + "/GrayChan/Animations/ThirdPersonIdle",
    "A_CheckSkirt": ROOT + "/Skirt/Animations/A_CheckSkirt",
    "kano_run_cycle_for_UE": ROOT + "/TAStyleKano/Animations/kano_run_cycle_for_UE",
}
SKIP_CLASSES = ("SkeletalMeshActor", "PlayerStart", "LevelSequenceActor", "DocumentationActor", "BP_GC_", "BP_Chain_", "BP_Skirt", "BP_SharedCollisionDemo")


def options(mesh_only=False):
    o = unreal.GLTFExportOptions()
    o.set_editor_property("export_uniform_scale", 0.01)
    o.set_editor_property("export_level_sequences", False)
    o.set_editor_property("export_lights", not mesh_only)
    o.set_editor_property("export_cameras", not mesh_only)
    o.set_editor_property("export_hidden_in_game", False)
    o.set_editor_property("export_vertex_skin_weights", True)
    o.set_editor_property("export_animation_sequences", True)
    o.set_editor_property("export_preview_mesh", True)
    o.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.SIMPLE)
    return o


def export(obj, path, opts, actors=None):
    sel = set(actors) if actors is not None else set()
    msgs = unreal.GLTFExporter.export_to_gltf(obj, path, opts, sel)
    errs = []
    if msgs:
        errs = [str(e) for e in msgs.get_editor_property("errors")]
    unreal.log("KPS_EXPORT %s ok=%s errors=%s" % (os.path.basename(path), os.path.exists(path), errs[:3]))
    return os.path.exists(path)


def main():
    out = K.out_dir()
    os.makedirs(os.path.join(out, "characters"), exist_ok=True)
    os.makedirs(os.path.join(out, "anims"), exist_ok=True)
    world = K.load_map()
    env_actors = []
    for actor in unreal.GameplayStatics.get_all_actors_of_class(world, unreal.Actor):
        cls = actor.get_class().get_name()
        if any(cls.startswith(s) for s in SKIP_CLASSES):
            continue
        if actor.get_components_by_class(unreal.SkeletalMeshComponent):
            continue
        env_actors.append(actor)
    export(world, os.path.join(out, "environment.glb"), options(), env_actors)
    for name, path in SKELETAL.items():
        export(unreal.load_asset(path), os.path.join(out, "characters", name + ".glb"), options(True))
    for name, path in ANIMS.items():
        export(unreal.load_asset(path), os.path.join(out, "anims", name + ".glb"), options(True))
    unreal.log("KPS_EXPORT_DONE env_actors=%d" % len(env_actors))


main()
