# Re-export test_kano1 with 8-bit skin weights. UE 5.6's glTF exporter writes the low byte of
# high-precision (16-bit) skin weights for sections with >256 bones, so weights come out corrupt.
# The build setting is changed in memory only (the asset is never saved).
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import unreal  # noqa: E402

import kps_common as K  # noqa: E402


def main():
    out = K.out_dir()
    mesh = unreal.load_asset("/Game/KawaiiPhysicsSample/Model/TAStyleKano/Mesh/test_kano1")
    sub = unreal.get_editor_subsystem(unreal.SkeletalMeshEditorSubsystem)
    bs = sub.get_lod_build_settings(mesh, 0)
    unreal.log("KPS_KANO build_settings high_precision=%s" % bs.get_editor_property("use_high_precision_skin_weights"))
    if bs.get_editor_property("use_high_precision_skin_weights"):
        bs.set_editor_property("use_high_precision_skin_weights", False)
        sub.set_lod_build_settings(mesh, 0, bs)
        unreal.log("KPS_KANO rebuilt with 8-bit weights (not saved)")
    o = unreal.GLTFExportOptions()
    o.set_editor_property("export_uniform_scale", 0.01)
    o.set_editor_property("export_lights", False)
    o.set_editor_property("export_cameras", False)
    o.set_editor_property("export_vertex_skin_weights", True)
    o.set_editor_property("export_animation_sequences", True)
    o.set_editor_property("export_preview_mesh", True)
    o.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.SIMPLE)
    path = os.path.join(out, "characters", "test_kano1.glb")
    msgs = unreal.GLTFExporter.export_to_gltf(mesh, path, o, set())
    errs = [str(e) for e in msgs.get_editor_property("errors")] if msgs else []
    unreal.log("KPS_EXPORT test_kano1.glb ok=%s errors=%s" % (os.path.exists(path), errs[:3]))
    # FBX path (exports the imported skin weights; glTF mangles the variable-influence section)
    fbx = os.path.join(out, "characters", "test_kano1.fbx")
    task = unreal.AssetExportTask()
    task.set_editor_property("object", mesh)
    task.set_editor_property("filename", fbx)
    task.set_editor_property("automated", True)
    task.set_editor_property("replace_identical", True)
    task.set_editor_property("prompt", False)
    fo = unreal.FbxExportOption()
    fo.set_editor_property("ascii", False)
    fo.set_editor_property("force_front_x_axis", False)
    fo.set_editor_property("export_morph_targets", False)
    fo.set_editor_property("level_of_detail", False)
    task.set_editor_property("options", fo)
    ok = unreal.Exporter.run_asset_export_task(task)
    unreal.log("KPS_EXPORT test_kano1.fbx ok=%s exists=%s" % (ok, os.path.exists(fbx)))
    unreal.log("KPS_KANO_DONE")


main()
