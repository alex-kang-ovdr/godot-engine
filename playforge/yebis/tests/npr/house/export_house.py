"""UE 5.6 commandlet: export the original exterior house as GLB."""
from pathlib import Path
import unreal

root = Path(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_content_dir()))
out = Path(__file__).resolve().parents[3] / "demo/npr/private/house"
out.mkdir(parents=True, exist_ok=True)
mesh_path = "/Game/Cartoon_house/Meshes/Exterior/SM_CH_Exterior_House"
mesh = unreal.load_asset(mesh_path)
if not mesh:
    raise RuntimeError("Could not load " + mesh_path)

options = unreal.GLTFExportOptions()
options.export_uniform_scale = 0.01
options.bake_material_inputs = unreal.GLTFMaterialBakeMode.DISABLED

task = unreal.AssetExportTask()
task.object = mesh
task.filename = str(out / "SM_CH_Exterior_House.glb")
task.automated = task.replace_identical = True
task.prompt = False
task.options = options
task.exporter = unreal.GLTFStaticMeshExporter()
if not unreal.Exporter.run_asset_export_task(task) or not Path(task.filename).stat().st_size:
    raise RuntimeError(str(task.errors))

# Export the mesh's direct material texture parameters as separate PNGs too.
# GLTF keeps the material assignment; this companion set makes source paint
# available to Godot and permits a deterministic material fallback if needed.
textures = {}
slots = mesh.get_editor_property("static_materials")
for slot_info in slots:
    slot = slot_info.get_editor_property("material_interface")
    if not slot:
        continue
    if slot.get_class().get_name() == "MaterialInstanceConstant":
        for value in slot.get_editor_property("texture_parameter_values"):
            tex = value.get_editor_property("parameter_value")
            if tex:
                textures[tex.get_name()] = tex

for name, tex in textures.items():
    export = unreal.AssetExportTask()
    export.object = tex
    export.filename = str(out / (name + ".png"))
    export.automated = export.replace_identical = True
    export.prompt = False
    export.exporter = unreal.TextureExporterPNG()
    if not unreal.Exporter.run_asset_export_task(export) or not Path(export.filename).stat().st_size:
        raise RuntimeError("Texture export failed: " + name + " " + str(export.errors))

unreal.log("NPR_HOUSE_OK mesh=%s materials=%d textures=%d" % (task.filename, len(slots), len(textures)))
