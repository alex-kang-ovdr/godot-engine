"""UE 5.6 export of three Cartoon Fairy Kingdom prop meshes and paint maps."""
from pathlib import Path
import unreal

root = Path(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_content_dir()))
out = Path(__file__).resolve().parents[3] / "demo/npr/private/fairy"
out.mkdir(parents=True, exist_ok=True)
options = unreal.GLTFExportOptions()
options.export_uniform_scale = 0.01
options.bake_material_inputs = unreal.GLTFMaterialBakeMode.DISABLED

def export_asset(path, name, mesh):
    asset = unreal.load_asset("/Game/" + path)
    if not asset:
        raise RuntimeError("Missing asset: " + path)
    task = unreal.AssetExportTask()
    task.object = asset
    task.filename = str(out / (name + (".glb" if mesh else ".png")))
    task.automated = task.replace_identical = True
    task.prompt = False
    if mesh:
        task.options = options
        task.exporter = unreal.GLTFStaticMeshExporter()
    else:
        task.exporter = unreal.TextureExporterPNG()
    if not unreal.Exporter.run_asset_export_task(task) or not Path(task.filename).is_file() or not Path(task.filename).stat().st_size:
        raise RuntimeError(str(task.errors))

for path, name in [
    ("CartoonFairyKingdom/Meshes/Flowers/SM_Flower_03a", "Flower"),
    ("CartoonFairyKingdom/Meshes/Stones/SM_Rock_04a", "Rock"),
    ("CartoonFairyKingdom/Meshes/Castle/SM_Castle_Tower_Up_01a", "Roof"),
]:
    export_asset(path, name, True)
for path, name in [
    ("CartoonFairyKingdom/Textures/Flowers/T_Flowers_A", "FlowerAlpha"),
    ("CartoonFairyKingdom/Textures/Flowers/T_Flowers_BC_01_D", "Flower"),
    ("CartoonFairyKingdom/Textures/SM_Rock_04a/T_SM_Rock_04a_BaseColor_D", "Rock"),
    ("CartoonFairyKingdom/Textures/SM_Castle_Tower_Up_01a/T_SM_Castle_Tower_Up_01a_M_White_01a_16_BaseColor_D", "Roof"),
    ("CartoonFairyKingdom/Textures/SM_Reds/T_SM_Castle_Tower_Up_01a_Red_01a_12_BaseColor_D", "RoofRed"),
]:
    export_asset(path, name, False)
unreal.log("NPR_FAIRY_OK")

