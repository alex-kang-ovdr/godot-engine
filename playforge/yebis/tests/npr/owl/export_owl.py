"""Export the isolated UE Owl skeletal mesh as GLB and its base color as PNG.

Run from the temporary project with UE 5.6 UnrealEditor-Cmd and -run=pythonscript.
Only the mesh is exported: skeletal weights and animations are disabled.
"""
import json
import os
import struct
import unreal

OUT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "demo", "npr", "private", "owl"))
MESH_PATH = "/Game/Cartoon_Owl_Animated_3D_Model/Objects/SK_Owl.SK_Owl"
ALBEDO_PATH = "/Game/Cartoon_Owl_Animated_3D_Model/Textures/T_Owl_Base_Color.T_Owl_Base_Color"


def export_asset(asset, filename, exporter, options=None):
    task = unreal.AssetExportTask()
    task.object = asset
    task.filename = filename
    task.exporter = exporter
    task.options = options
    task.automated = True
    task.prompt = False
    task.replace_identical = True
    task.write_empty_files = False
    if not unreal.Exporter.run_asset_export_task(task):
        raise RuntimeError("UE export failed: " + filename + " " + repr(task.errors))
    if not os.path.isfile(filename) or os.path.getsize(filename) == 0:
        raise RuntimeError("UE exporter produced no data: " + filename)


def embed_base_color(glb_path, png_path):
    """Embed the separately exported source albedo into the GLB as its base map."""
    data = open(glb_path, "rb").read()
    magic, version, _ = struct.unpack_from("<III", data, 0)
    if magic != 0x46546C67 or version != 2:
        raise RuntimeError("Unexpected GLB header")
    offset = 12
    json_chunk = None
    binary_chunk = None
    while offset < len(data):
        chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
        chunk = data[offset + 8:offset + 8 + chunk_length]
        if chunk_type == 0x4E4F534A:
            json_chunk = chunk
        elif chunk_type == 0x004E4942:
            binary_chunk = chunk
        offset += 8 + chunk_length
    if json_chunk is None or binary_chunk is None:
        raise RuntimeError("GLB must contain JSON and BIN chunks")
    document = json.loads(json_chunk.decode("utf-8").rstrip(" \t\r\n\0"))
    png = open(png_path, "rb").read()
    bin_data = bytearray(binary_chunk)
    image_offset = len(bin_data)
    bin_data.extend(png)
    while len(bin_data) % 4:
        bin_data.append(0)
    buffer_index = 0
    document.setdefault("buffers", [{"byteLength": 0}])[buffer_index]["byteLength"] = image_offset + len(png)
    views = document.setdefault("bufferViews", [])
    view_index = len(views)
    views.append({"buffer": buffer_index, "byteOffset": image_offset, "byteLength": len(png)})
    images = document.setdefault("images", [])
    image_index = len(images)
    images.append({"name": "Owl_Base_Color", "bufferView": view_index, "mimeType": "image/png"})
    textures = document.setdefault("textures", [])
    texture_index = len(textures)
    textures.append({"name": "Owl_Base_Color", "source": image_index})
    if not document.get("materials"):
        document["materials"] = [{"name": "Owl", "pbrMetallicRoughness": {}}]
    pbr = document["materials"][0].setdefault("pbrMetallicRoughness", {})
    pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
    pbr["baseColorTexture"] = {"index": texture_index}

    json_data = json.dumps(document, separators=(",", ":")).encode("utf-8")
    while len(json_data) % 4:
        json_data += b" "
    chunks = [(json_data, 0x4E4F534A), (bytes(bin_data), 0x004E4942)]
    body = b"".join(struct.pack("<II", len(chunk), kind) + chunk for chunk, kind in chunks)
    with open(glb_path, "wb") as target:
        target.write(struct.pack("<III", 0x46546C67, 2, 12 + len(body)))
        target.write(body)


os.makedirs(OUT_DIR, exist_ok=True)
mesh = unreal.load_asset(MESH_PATH)
albedo = unreal.load_asset(ALBEDO_PATH)
if mesh is None:
    raise RuntimeError("Missing mesh asset: " + MESH_PATH)
if albedo is None:
    raise RuntimeError("Missing base-color texture: " + ALBEDO_PATH)

options = unreal.GLTFExportOptions()
options.export_animation_sequences = False
options.export_vertex_skin_weights = False
options.export_cameras = False
options.export_lights = False
options.export_uniform_scale = 0.01
options.set_editor_property("bake_material_inputs", unreal.GLTFMaterialBakeMode.USE_MESH_DATA)
unreal.log("OWL_BAKE_MODE " + repr(options.get_editor_property("bake_material_inputs")))
export_asset(mesh, os.path.join(OUT_DIR, "owl.glb"), unreal.GLTFSkeletalMeshExporter(), options)
albedo_path = os.path.join(OUT_DIR, "albedo.png")
export_asset(albedo, albedo_path, unreal.TextureExporterPNG())
embed_base_color(os.path.join(OUT_DIR, "owl.glb"), albedo_path)
unreal.log("OWL_EXPORT_OK " + OUT_DIR)
