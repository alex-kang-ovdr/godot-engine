"""Export selected source textures and static props without evaluating UE materials."""
from pathlib import Path
import unreal

root = Path(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_content_dir()))
out = Path(__file__).resolve().parents[3] / "demo/npr/private/coast"
out.mkdir(parents=True, exist_ok=True)
options = unreal.GLTFExportOptions()
options.export_uniform_scale = 0.01
options.bake_material_inputs = unreal.GLTFMaterialBakeMode.DISABLED
for name in ("SM_Rowboat", "SM_Dock", "SM_Rock", "T_Rock_BC", "T_FantasyHouse_BC",
             "T_CartoonFoam_M", "T_StylizedWater_Ocean_DP", "T_WaterCaustic_M",
             "PrintDots", "watercolour_texture"):
    path, = root.rglob(name + ".uasset")
    asset = unreal.load_asset("/Game/" + path.relative_to(root).with_suffix("").as_posix())
    if not asset:
        raise RuntimeError(name)
    mesh = isinstance(asset, unreal.StaticMesh)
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
    if not unreal.Exporter.run_asset_export_task(task) or not Path(task.filename).stat().st_size:
        raise RuntimeError(str(task.errors))
unreal.log("NPR_COAST_OK")

