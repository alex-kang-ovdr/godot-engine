"""UE 5.6 commandlet. Export geometry and original painted albedos separately."""
from pathlib import Path
import unreal

root = Path(unreal.Paths.convert_relative_path_to_full(unreal.Paths.project_content_dir()))
out = Path(__file__).resolve().parents[3] / "demo/npr/private/environment"
out.mkdir(parents=True, exist_ok=True)
options = unreal.GLTFExportOptions()
options.export_uniform_scale = 0.01
options.bake_material_inputs = unreal.GLTFMaterialBakeMode.DISABLED


def export(path, name, mesh):
    asset = unreal.load_asset("/Game/" + path)
    if not asset:
        raise RuntimeError(path)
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


for name in ["SM_ConiferousTree01", "SM_DecidiousTree01", "SM_Bush01", "SM_rock01", "SM_Fence01", "SM_Logpile01"]:
    path, = (root / "_StylizedLowPolyEnvironment/Meshes").rglob(name + ".uasset")
    export(path.relative_to(root).with_suffix("").as_posix(), name, True)
base = "HandPaintedEnvironment/Assets/"
for name in ["Small_house", "Barrel", "Well", "Fence_1", "Rock_1"]:
    export(base + "Models/" + name, name, True)
    texture = {"Fence_1": "Fence", "Rock_1": "Rocks_1_2"}.get(name, name)
    export(base + "Textures/Summer/" + texture + "_texture", name, False)
unreal.log("NPR_ENV_OK")

