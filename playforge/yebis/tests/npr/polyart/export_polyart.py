"""Export one isolated modular RPG hero loadout from the UE 5.6 source pack.

Run from polyart_work/PolyartExport.uproject via UnrealEditor-Cmd -run=pythonscript.
Each chosen part is exported in reference pose with skin weights and no animation.
"""
import os
import unreal

OUT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "demo", "npr", "private", "polyart"))
ROOT = "/Game/ModularRPGHeroesPolyart/"
PARTS = {
    "cloth_b": ("Meshes/ModularBodyParts/Cloth06SK", True),
    "glove_b": ("Meshes/ModularBodyParts/Glove04SK", True),
    "shoe_b": ("Meshes/ModularBodyParts/Shoe04SK", True),
    "shoulder_b": ("Meshes/ModularBodyParts/ShoulderPad04SK", True),
    "face": ("Meshes/ModularBodyParts/Face01SK", True),
    "cloth": ("Meshes/ModularBodyParts/Cloth02SK", True),
    "glove": ("Meshes/ModularBodyParts/Glove01SK", True),
    "shoe": ("Meshes/ModularBodyParts/Shoe01SK", True),
    "belt": ("Meshes/ModularBodyParts/Belt01SK", True),
    "shoulder": ("Meshes/ModularBodyParts/ShoulderPad01SK", True),
    "helm_a": ("Meshes/ModularBodyParts/Helm01SK", True),
    "helm_b": ("Meshes/ModularBodyParts/Helm04SK", True),
}

def export_asset(asset, filename, exporter, options):
    task = unreal.AssetExportTask()
    task.object = asset
    task.filename = filename
    task.exporter = exporter
    task.options = options
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    if not unreal.Exporter.run_asset_export_task(task):
        raise RuntimeError("UE export failed: " + filename + " " + repr(task.errors))
    if not os.path.isfile(filename) or os.path.getsize(filename) == 0:
        raise RuntimeError("UE exporter produced no data: " + filename)

os.makedirs(OUT_DIR, exist_ok=True)
for name, (relative_path, skeletal) in PARTS.items():
    asset_path = ROOT + relative_path + "." + relative_path.rsplit("/", 1)[-1]
    asset = unreal.load_asset(asset_path)
    if asset is None:
        raise RuntimeError("Missing source mesh: " + asset_path)
    options = unreal.GLTFExportOptions()
    options.export_animation_sequences = False
    options.export_vertex_skin_weights = skeletal
    options.export_cameras = False
    options.export_lights = False
    options.export_uniform_scale = 0.01
    options.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.DISABLED)
    exporter = unreal.GLTFSkeletalMeshExporter() if skeletal else unreal.GLTFStaticMeshExporter()
    export_asset(asset, os.path.join(OUT_DIR, name + ".glb"), exporter, options)
    unreal.log("POLYART_PART_OK " + name)
for texture_name in ("BaseColorTex",):
    texture = unreal.load_asset(ROOT + "Textures/" + texture_name + "." + texture_name)
    if texture is None:
        raise RuntimeError("Missing source texture: " + texture_name)
    export_asset(texture, os.path.join(OUT_DIR, texture_name + ".png"), unreal.TextureExporterPNG(), None)
    unreal.log("POLYART_TEXTURE_OK " + texture_name)
unreal.log("POLYART_EXPORT_OK " + OUT_DIR)
