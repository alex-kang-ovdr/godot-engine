"""Export source AmplifyLUTPack Texture2D assets as PNGs, preserving categories."""
import json
import os
import struct
import unreal

OUT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "demo", "npr", "private", "amplify"))
ROOT = "/Game/AmplifyLUTPack"


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    registry = unreal.AssetRegistryHelpers.get_asset_registry()
    records = registry.get_assets_by_path(ROOT, recursive=True)
    entries = []
    for record in records:
        package_name = str(record.package_name)
        asset_name = str(record.asset_name)
        asset_path = package_name + "." + asset_name
        asset = unreal.EditorAssetLibrary.load_asset(asset_path)
        if not isinstance(asset, unreal.Texture2D):
            continue
        relative = package_name.replace(ROOT + "/", "")
        category, name = relative.split("/", 1)
        folder = os.path.join(OUT_DIR, category)
        os.makedirs(folder, exist_ok=True)
        filename = os.path.join(folder, name + ".png")
        task = unreal.AssetExportTask()
        task.object = asset
        task.filename = filename
        task.exporter = unreal.TextureExporterPNG()
        task.automated = True
        task.prompt = False
        task.replace_identical = True
        if not unreal.Exporter.run_asset_export_task(task):
            raise RuntimeError("Texture export failed: " + asset_path + " " + repr(task.errors))
        if not os.path.isfile(filename) or os.path.getsize(filename) == 0:
            raise RuntimeError("Exporter produced no image: " + filename)
        with open(filename, "rb") as image_file:
            header = image_file.read(24)
        if header[:8] != b"\x89PNG\r\n\x1a\n":
            raise RuntimeError("Invalid PNG header: " + filename)
        width, height = struct.unpack(">II", header[16:24])
        entry = {"asset": asset_path, "file": category + "/" + name + ".png",
                 "width": width, "height": height, "export_format": "PNG"}
        entries.append(entry)
    if not entries:
        raise RuntimeError("No Texture2D assets found under " + ROOT)
    entries.sort(key=lambda item: item["asset"])
    manifest = {"source": "F:/FabSamples/MarketplaceSamples/Content/AmplifyLUTPack",
                "engine": "Unreal Engine 5.6", "count": len(entries), "textures": entries}
    with open(os.path.join(OUT_DIR, "manifest.json"), "w", encoding="utf-8") as target:
        json.dump(manifest, target, indent=2)
    unreal.log("AMPLIFY_LUT_EXPORT_OK count=" + str(len(entries)))


main()
