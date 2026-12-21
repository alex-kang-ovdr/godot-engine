import json
import os
import unreal

ROOT = "/Game/CiciToonCharacterShaderPak/Character/Hayakawa"
OUT = r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-NPR\playforge\yebis\results\cici_work\asset_report.json"

registry = unreal.AssetRegistryHelpers.get_asset_registry()
items = registry.get_assets_by_path(ROOT, recursive=True)
report = {"assets": [], "meshes": [], "textures": []}

for item in items:
    asset = item.get_asset()
    if not asset:
        continue
    path = str(item.package_name)
    name = str(item.asset_name)
    class_name = item.asset_class_path.asset_name
    report["assets"].append({"name": name, "path": path, "class": str(class_name)})
    if isinstance(asset, unreal.SkeletalMesh):
        mesh = {"name": name, "path": path, "slots": []}
        for slot in asset.get_editor_property("materials"):
            material = slot.get_editor_property("material_interface")
            slot_name = slot.get_editor_property("material_slot_name")
            slot_data = {"name": str(slot_name), "material": material.get_path_name() if material else None, "textures": []}
            if material:
                try:
                    for parameter in material.get_editor_property("texture_parameter_values"):
                        info = parameter.get_editor_property("parameter_info")
                        texture = parameter.get_editor_property("parameter_value")
                        slot_data["textures"].append({"parameter": str(info.get_editor_property("name")), "texture": texture.get_path_name() if texture else None})
                except Exception as exc:
                    slot_data["texture_query_error"] = str(exc)
            mesh["slots"].append(slot_data)
        report["meshes"].append(mesh)
    elif isinstance(asset, unreal.Texture2D):
        report["textures"].append({"name": name, "path": path, "class": str(class_name)})

report["assets"].sort(key=lambda item: item["path"])
report["meshes"].sort(key=lambda item: item["name"])
report["textures"].sort(key=lambda item: item["name"])
os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, "w", encoding="utf-8") as stream:
    json.dump(report, stream, indent=2, ensure_ascii=False)
for mesh in report["meshes"]:
    unreal.log("MESH " + mesh["name"] + " slots=" + json.dumps(mesh["slots"], ensure_ascii=False))
unreal.log("Wrote inspection report: " + OUT)
