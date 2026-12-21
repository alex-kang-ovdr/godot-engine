import json
import os
import unreal

MESH_PATH = "/Game/CiciToonCharacterShaderPak/Character/Hayakawa/SKM_Hayakawa_Main"
TEXTURE_ROOT = "/Game/CiciToonCharacterShaderPak/Character/Hayakawa/Textures"
OUTPUT_ROOT = os.environ.get("CICI_EXPORT_ROOT", r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-NPR\playforge\yebis\demo\npr\private\cici")
TEXTURE_OUTPUT = os.path.join(OUTPUT_ROOT, "textures")
REPORT_PATH = os.path.join(OUTPUT_ROOT, "asset_manifest.json")
GLB_PATH = os.path.join(OUTPUT_ROOT, "hayakawa.glb")

os.makedirs(TEXTURE_OUTPUT, exist_ok=True)
mesh = unreal.load_asset(MESH_PATH)
if not mesh or not isinstance(mesh, unreal.SkeletalMesh):
    raise RuntimeError("Could not load SkeletalMesh: " + MESH_PATH)

slots = []
for index, slot in enumerate(mesh.get_editor_property("materials")):
    material = slot.get_editor_property("material_interface")
    slot_name = str(slot.get_editor_property("material_slot_name"))
    textures = []
    if material and hasattr(material, "get_editor_property"):
        try:
            for parameter in material.get_editor_property("texture_parameter_values"):
                info = parameter.get_editor_property("parameter_info")
                texture = parameter.get_editor_property("parameter_value")
                textures.append({
                    "parameter": str(info.get_editor_property("name")),
                    "texture": texture.get_path_name() if texture else None,
                })
        except Exception as exc:
            textures = [{"query_error": str(exc)}]
    slots.append({
        "index": index,
        "gltf_primitive_index": index,
        "slot": slot_name,
        "material": material.get_path_name() if material else None,
        "textures": textures,
    })

options = unreal.GLTFExportOptions()
options.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.DISABLED)
options.set_editor_property("export_vertex_skin_weights", True)
options.set_editor_property("export_uniform_scale", 0.01)
options.set_editor_property("export_vertex_colors", False)
result = unreal.GLTFExporter.export_to_gltf(mesh, GLB_PATH, options, set())
if not result:
    raise RuntimeError("GLTFExporter did not report success for " + GLB_PATH)
unreal.log("Exported skeletal mesh to " + GLB_PATH)

registry = unreal.AssetRegistryHelpers.get_asset_registry()
textures = registry.get_assets_by_path(TEXTURE_ROOT, recursive=False)
exported = []
for item in textures:
    asset = item.get_asset()
    if not asset or not isinstance(asset, unreal.Texture2D):
        continue
    name = str(item.asset_name)
    if not (name.endswith("_Tex_Color") or name.endswith("_Tex_ShadowColor") or name in ("T_SDF", "T_Matcap")):
        continue
    path = str(item.package_name)
    filename = os.path.join(TEXTURE_OUTPUT, name + ".png")
    task = unreal.AssetExportTask()
    task.set_editor_property("object", asset)
    task.set_editor_property("filename", filename)
    task.set_editor_property("automated", True)
    task.set_editor_property("prompt", False)
    task.set_editor_property("replace_identical", True)
    task.set_editor_property("exporter", unreal.TextureExporterPNG())
    ok = unreal.Exporter.run_asset_export_task(task)
    if not ok or not os.path.isfile(filename):
        raise RuntimeError("PNG export failed for " + path + ": " + str(task.get_editor_property("errors")))
    exported.append({
        "name": name,
        "asset": path,
        "file": os.path.relpath(filename, OUTPUT_ROOT).replace("\\", "/"),
        "width": int(asset.blueprint_get_size_x()),
        "height": int(asset.blueprint_get_size_y()),
    })
    unreal.log("Exported texture " + name + " -> " + filename)

manifest = {
    "mesh": {"asset": MESH_PATH, "file": os.path.basename(GLB_PATH)},
    "material_slots": slots,
    "textures": exported,
    "notes": [
        "GLB exported with GLTFMaterialBakeMode.DISABLED; no material inputs were baked.",
        "Material slot names and order are recorded explicitly in material_slots; each entry's index matches the GLB primitive index.",
        "Color, ShadowColor, SDF, and Matcap source textures are exported as PNG files.",
        "Complex toon emissive and opacity inputs are not represented in the GLB because they require baking; source PNG textures are separate.",
    ],
}
with open(REPORT_PATH, "w", encoding="utf-8") as stream:
    json.dump(manifest, stream, indent=2, ensure_ascii=False)
unreal.log("Wrote asset manifest " + REPORT_PATH)
