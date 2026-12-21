"""Export a small, isolated set of UE modular character parts to GLB."""
import os
import unreal

OUT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "demo", "npr", "private", "modular"))
ASSETS = {
    "legs_b": "/Game/StylizedModularChar/Meshes/Male/Legs/SK_Soldier_Legs.SK_Soldier_Legs",
    "face": "/Game/StylizedModularChar/Meshes/Male/Face/SK_Body_Face.SK_Body_Face",
    "shirt_a": "/Game/StylizedModularChar/Meshes/Male/Chest/SK_Casual_Chest.SK_Casual_Chest",
    "shirt_b": "/Game/StylizedModularChar/Meshes/Male/Chest/SK_Soldier_Chest.SK_Soldier_Chest",
    "legs": "/Game/StylizedModularChar/Meshes/Male/Legs/SK_Casual_Legs.SK_Casual_Legs",
    "hands": "/Game/StylizedModularChar/Meshes/Male/Hands/SK_Casual_Hands.SK_Casual_Hands",
    "hair_a": "/Game/StylizedModularChar/Meshes/Male/Hair/SM_Hair_01.SM_Hair_01",
    "hair_b": "/Game/StylizedModularChar/Meshes/Male/Hair/SM_Hair_03.SM_Hair_03",
}
TEXTURES = {
    name: "/Game/StylizedModularChar/Textures/" + name + "." + name
    for name in ["T_Body_C", "T_Casual_C", "T_Soldier_C", "T_HairSet01_C", "T_HairSet03_C"]
}

os.makedirs(OUT_DIR, exist_ok=True)
options = unreal.GLTFExportOptions()
options.export_animation_sequences = False
options.export_vertex_skin_weights = True
options.export_cameras = False
options.export_lights = False
options.export_uniform_scale = 0.01
options.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.DISABLED)

for name, path in ASSETS.items():
    asset = unreal.load_asset(path)
    if asset is None:
        raise RuntimeError("Missing source asset: " + path)
    filename = os.path.join(OUT_DIR, name + ".glb")
    task = unreal.AssetExportTask()
    task.object = asset
    task.filename = filename
    task.exporter = unreal.GLTFStaticMeshExporter() if isinstance(asset, unreal.StaticMesh) else unreal.GLTFSkeletalMeshExporter()
    task.options = options
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    task.write_empty_files = False
    if not unreal.Exporter.run_asset_export_task(task):
        raise RuntimeError("UE export failed: " + filename + " " + repr(task.errors))
    if not os.path.isfile(filename) or os.path.getsize(filename) == 0:
        raise RuntimeError("No GLB produced: " + filename)
    unreal.log("MODULAR_EXPORT_OK " + filename)

for name, path in TEXTURES.items():
    asset = unreal.load_asset(path)
    if asset is None:
        raise RuntimeError("Missing source texture: " + path)
    filename = os.path.join(OUT_DIR, name + ".png")
    task = unreal.AssetExportTask()
    task.object = asset
    task.filename = filename
    task.exporter = unreal.TextureExporterPNG()
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    task.write_empty_files = False
    if not unreal.Exporter.run_asset_export_task(task):
        raise RuntimeError("Texture export failed: " + filename + " " + repr(task.errors))
    if not os.path.isfile(filename) or os.path.getsize(filename) == 0:
        raise RuntimeError("No PNG produced: " + filename)
    unreal.log("MODULAR_TEXTURE_OK " + filename)
