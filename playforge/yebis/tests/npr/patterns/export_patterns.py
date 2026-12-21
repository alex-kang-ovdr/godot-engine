"""Export three StylizedMaterials source patterns as PNG files from Unreal."""
import os
import unreal

OUT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "demo", "npr", "private", "patterns"))
ASSETS = {
    "dot_25.png": "/Game/StylizedMaterials/Textures/Halftone_Dot_Textures/T_Dot_1024_25_BC.T_Dot_1024_25_BC",
    "line_25.png": "/Game/StylizedMaterials/Textures/Halftone_Line_Textures/T_Line_256_25_BC.T_Line_256_25_BC",
    "pencil_25.png": "/Game/StylizedMaterials/Textures/PencilSketches/T_PencilSketches_25_BC.T_PencilSketches_25_BC",
}

os.makedirs(OUT_DIR, exist_ok=True)
for filename, asset_path in ASSETS.items():
    texture = unreal.load_asset(asset_path)
    if texture is None:
        raise RuntimeError("Missing source texture: " + asset_path)
    task = unreal.AssetExportTask()
    task.object = texture
    task.filename = os.path.join(OUT_DIR, filename)
    task.exporter = unreal.TextureExporterPNG()
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    if not unreal.Exporter.run_asset_export_task(task):
        raise RuntimeError("PNG export failed: " + repr(task.errors))
    if not os.path.isfile(task.filename) or os.path.getsize(task.filename) == 0:
        raise RuntimeError("No PNG exported: " + task.filename)
    unreal.log("PATTERN_EXPORT_OK " + task.filename)
