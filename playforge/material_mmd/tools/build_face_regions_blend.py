"""Build KianaGuide-parity .blend files and 5-panel 4-view verification sheets for all 10 characters.

Outputs (outside Git repo):
  D:\\Github\\output\\godot-material-mmd\\face_regions\\<slug>_face_regions.blend
  D:\\Github\\output\\godot-material-mmd\\face_regions\\<slug>_face_regions_sheet.png

Usage:
  blender --background --python build_face_regions_blend.py -- [--slugs kiana_hof,furina,hayakawa]
"""
import argparse
import json
import math
import sys
import time
from pathlib import Path

import bmesh
import bpy
import numpy as np

TOOLS_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS_DIR))

import blender_cartoon_guide as cg
import blender_face_regions as bfr
import render_blender_ref as ref

MANIFEST_PATH = TOOLS_DIR.parent / "data" / "characters_manifest.json"
ASSETS_ROOT = Path(r"D:\Github\output\godot-material-mmd")
OUT_DIR = Path(r"D:\Github\output\godot-material-mmd\face_regions")

PANEL_W = 512
PANEL_H = 576
LEGEND_W = 240
TITLE_H = 44

# Tiny crisp 5x7 ASCII bitmap font for pure-NumPy sheet labels (no PIL required)
_FONT_5X7 = {
    " ": ["00000", "00000", "00000", "00000", "00000", "00000", "00000"],
    "0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
    "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
    "2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
    "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
    "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
    "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
    "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"],
    "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
    "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
    "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01110", "10001", "10000", "10000", "10000", "10001", "01110"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "G": ["01110", "10001", "10000", "10111", "10001", "10001", "01110"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["01110", "00100", "00100", "00100", "00100", "00100", "01110"],
    "J": ["00111", "00010", "00010", "00010", "10010", "10010", "01100"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "Q": ["01110", "10001", "10001", "10001", "10101", "10010", "01101"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "W": ["10001", "10001", "10001", "10101", "10101", "11011", "10001"],
    "X": ["10001", "10001", "01010", "00100", "01010", "10001", "10001"],
    "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
    "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
    ",": ["00000", "00000", "00000", "00000", "00110", "00100", "01000"],
    "+": ["00000", "00100", "00100", "11111", "00100", "00100", "00000"],
    "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    "_": ["00000", "00000", "00000", "00000", "00000", "00000", "11111"],
    ":": ["00000", "00100", "00100", "00000", "00100", "00100", "00000"],
    "/": ["00001", "00010", "00010", "00100", "01000", "01000", "10000"],
    "(": ["00010", "00100", "01000", "01000", "01000", "00100", "00010"],
    ")": ["01000", "00100", "00010", "00010", "00010", "00100", "01000"],
    ".": ["00000", "00000", "00000", "00000", "00000", "01100", "01100"],
}


def _draw_text(canvas: np.ndarray, text: str, x0: int, y0: int, color, scale: int = 2):
    H, W = canvas.shape[:2]
    cx = x0
    for ch in text.upper():
        pat = _FONT_5X7.get(ch, _FONT_5X7[" "])
        for ry, row in enumerate(pat):
            for rx, bit in enumerate(row):
                if bit == "1":
                    y1 = y0 + ry * scale
                    x1 = cx + rx * scale
                    y2 = min(H, y1 + scale)
                    x2 = min(W, x1 + scale)
                    if y1 >= 0 and x1 >= 0 and y2 > y1 and x2 > x1:
                        canvas[y1:y2, x1:x2] = color
        cx += 6 * scale


def _load_rendered_rgba(path: Path) -> np.ndarray:
    img = bpy.data.images.load(str(path), check_existing=False)
    w, h = img.size[0], img.size[1]
    px = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    arr = px.reshape(h, w, 4)
    # Blender image pixels are bottom-up; flip vertically to top-down
    return np.flipud(arr)


def _save_rgba_png(arr_topdown: np.ndarray, out_path: Path):
    h, w = arr_topdown.shape[:2]
    img = bpy.data.images.new("SheetOut", width=w, height=h, alpha=False, float_buffer=False)
    img.colorspace_settings.name = "sRGB"
    flipped = np.flipud(np.clip(arr_topdown, 0.0, 1.0)).astype(np.float32)
    img.pixels.foreach_set(flipped.ravel())
    img.filepath_raw = str(out_path)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def _make_zone_mat(name: str):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix_sh = nt.nodes.new("ShaderNodeMixShader")
    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "FaceRegionsSharp"
    nt.links.new(vc.outputs["Color"], em.inputs["Color"])
    nt.links.new(vc.outputs["Alpha"], mix_sh.inputs["Fac"])
    nt.links.new(tr.outputs["BSDF"], mix_sh.inputs[1])
    nt.links.new(em.outputs["Emission"], mix_sh.inputs[2])
    nt.links.new(mix_sh.outputs["Shader"], out.inputs["Surface"])
    m.use_backface_culling = True
    if hasattr(m, "surface_render_method"):
        m.surface_render_method = "DITHERED"
    return m


def _make_wire_mat(name: str):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    wf = nt.nodes.new("ShaderNodeWireframe")
    wf.use_pixel_size = True
    wf.inputs["Size"].default_value = 1.4
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    dot.inputs[1].default_value = (-0.55, -0.68, 0.48)
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.inputs["From Min"].default_value = -1.0
    mr.inputs["From Max"].default_value = 1.0
    mr.inputs["To Min"].default_value = 0.04
    mr.inputs["To Max"].default_value = 0.24
    nt.links.new(dot.outputs["Value"], mr.inputs["Value"])
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    mx.blend_type = "MIX"
    nt.links.new(wf.outputs["Fac"], mx.inputs[0])
    nt.links.new(mr.outputs["Result"], mx.inputs[6])
    mx.inputs[7].default_value = (0.90, 0.96, 1.0, 1.0)
    nt.links.new(mx.outputs[2], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    m.use_backface_culling = False
    return m


def _make_beauty_mat(name: str, orig_mat, has_face_regions: bool):
    b_img, b_col = ref.extract_principled_base(orig_mat) if orig_mat else (None, (0.95, 0.85, 0.80))
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    dot.inputs[1].default_value = (-0.55, -0.65, 0.52)
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    ramp.color_ramp.elements[0].position = 0.05 if has_face_regions else 0.24
    ramp.color_ramp.elements[0].color = (0.76, 0.62, 0.66, 1.0) if has_face_regions else (0.58, 0.50, 0.62, 1.0)
    ramp.color_ramp.elements[1].position = 0.215 if has_face_regions else 0.31
    ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    if has_face_regions:
        vc = nt.nodes.new("ShaderNodeVertexColor")
        vc.layer_name = "FaceRegions"
        vdot = nt.nodes.new("ShaderNodeVectorMath")
        vdot.operation = "DOT_PRODUCT"
        vdot.inputs[1].default_value = (-0.32, 0.56, 0.18)
        nt.links.new(vc.outputs["Color"], vdot.inputs[0])
        madd = nt.nodes.new("ShaderNodeMath")
        madd.operation = "MULTIPLY_ADD"
        madd.inputs[1].default_value = 0.25
        nt.links.new(dot.outputs["Value"], madd.inputs[0])
        nt.links.new(vdot.outputs["Value"], madd.inputs[2])
        nt.links.new(madd.outputs["Value"], ramp.inputs["Fac"])
    else:
        nt.links.new(dot.outputs["Value"], ramp.inputs["Fac"])

    if b_img is not None:
        try:
            b_img.colorspace_settings.name = "sRGB"
        except Exception:
            pass
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = b_img
        base_sock = tex.outputs["Color"]
        alpha_sock = tex.outputs["Alpha"]
    else:
        rgb = nt.nodes.new("ShaderNodeRGB")
        rgb.outputs[0].default_value = (b_col[0], b_col[1], b_col[2], 1.0)
        base_sock = rgb.outputs[0]
        alpha_sock = None

    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    mx.blend_type = "MULTIPLY"
    mx.inputs[0].default_value = 1.0
    nt.links.new(base_sock, mx.inputs[6])
    nt.links.new(ramp.outputs["Color"], mx.inputs[7])
    nt.links.new(mx.outputs[2], em.inputs["Color"])

    if alpha_sock is not None and orig_mat and getattr(orig_mat, "blend_method", "OPAQUE") == "BLEND":
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        msh = nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(alpha_sock, msh.inputs["Fac"])
        nt.links.new(tr.outputs["BSDF"], msh.inputs[1])
        nt.links.new(em.outputs["Emission"], msh.inputs[2])
        nt.links.new(msh.outputs["Shader"], out.inputs["Surface"])
    else:
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    m.use_backface_culling = False
    return m


def _create_ortho_cam(name: str, loc, rot_euler, ortho_scale: float, col):
    cd = bpy.data.cameras.new(name)
    cd.type = "ORTHO"
    cd.ortho_scale = ortho_scale
    cd.clip_start = 0.05
    cd.clip_end = 20.0
    co = bpy.data.objects.new(name, cd)
    co.location = loc
    co.rotation_euler = rot_euler
    col.objects.link(co)
    return co


def process_character(c_spec: dict):
    t0 = time.perf_counter()
    slug = c_spec["slug"]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene

    base_dir = ASSETS_ROOT / "assets" / slug
    manifest_p = base_dir / "manifest.json"
    char_m = json.loads(manifest_p.read_text(encoding="utf-8"))
    by_name = {}
    for m in char_m.get("materials", []):
        by_name[m["name"].lower()] = m
        on = m.get("orig_name", "")
        if on and on.lower() not in by_name:
            by_name[on.lower()] = m

    glb_path = ASSETS_ROOT / c_spec["glb_rel"]
    bpy.ops.import_scene.gltf(filepath=str(glb_path))

    meshes = [o for o in scene.objects if o.type == "MESH"]
    mesh_slot_roles = {}
    for o in meshes:
        roles = {}
        for si, slot in enumerate(o.material_slots):
            if slot.material is None:
                continue
            nm = slot.material.name
            entry = ref.lookup_manifest_entry(by_name, nm) or {}
            sr = bfr.classify_head_subrole(entry, nm)
            roles[si] = {
                "entry": entry,
                "mat_name": nm,
                "is_face": cg.is_face_entry(entry, nm),
                "is_hair": cg.is_hair_entry(entry, nm),
                "is_eye": cg.is_eye_or_detail_entry(entry, nm),
                "head_subrole": sr,
            }
        mesh_slot_roles[o] = roles

    face_pivot_w, face_radii_w, hair_center_w, has_face = cg.estimate_face_and_hair_bounds(meshes, mesh_slot_roles)
    anchors = bfr.estimate_face_anchors(meshes, mesh_slot_roles, face_pivot_w, face_radii_w)

    # Bake 10-region vertex colors onto source meshes first
    total_zones = {}
    head_objs = []
    for o in meshes:
        roles = mesh_slot_roles[o]
        info = bfr.bake_face_regions_on_mesh(o, roles, face_pivot_w, face_radii_w, anchors, set_active=True)
        if info["has_regions"]:
            head_objs.append(o)
            for k, v in info["zone_counts"].items():
                total_zones[k] = total_zones.get(k, 0) + v

    # Scene & EEVEE Next setup matching guide doc (Standard view transform for exact 8-bit RGB)
    scene.render.engine = "BLENDER_EEVEE_NEXT"
    scene.eevee.taa_render_samples = 8
    scene.render.resolution_x = PANEL_W
    scene.render.resolution_y = PANEL_H
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0
    world = bpy.data.worlds.new("StudioSlate")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.015, 0.018, 0.025, 1.0)
        bg.inputs["Strength"].default_value = 1.0
    scene.world = world

    # Collections: zones, wire, beauty, cameras
    col_cam = bpy.data.collections.new("cameras")
    col_zones = bpy.data.collections.new("zones")
    col_wire = bpy.data.collections.new("wire")
    col_beauty = bpy.data.collections.new("beauty")
    for col in (col_cam, col_zones, col_wire, col_beauty):
        scene.collection.children.link(col)

    zone_mat = _make_zone_mat("FaceRegions_Sharp_Mat")
    wire_mat = _make_wire_mat("FaceRegions_Wire_Mat")

    # Populate zones, wire, beauty duplicates
    for o in head_objs:
        roles = mesh_slot_roles[o]
        is_face_obj = any(r["head_subrole"] == bfr.SUBROLE_FACE for r in roles.values())
        keep_zone_slots = {si for si, r in roles.items() if r["head_subrole"] != bfr.SUBROLE_NONE}

        # ZONES copy (trimmed to head/neck subroles; subdivide face copy once for crisp contours)
        z_obj = o.copy()
        z_obj.data = o.data.copy()
        z_obj.name = f"zones_{o.name}"
        col_zones.objects.link(z_obj)
        bm = bmesh.new()
        bm.from_mesh(z_obj.data)
        to_del = [f for f in bm.faces if f.material_index not in keep_zone_slots]
        if to_del:
            bmesh.ops.delete(bm, geom=to_del, context="FACES")
        if is_face_obj and len(bm.faces) < 4000:
            bmesh.ops.subdivide_edges(bm, edges=list(bm.edges), cuts=1, use_grid_fill=True)
        bm.to_mesh(z_obj.data)
        bm.free()
        z_obj.data.update()
        # Re-bake sharp FaceRegions after optional face subdivision / trim
        # Preserve original slot roles mapping
        z_roles = {si: r for si, r in roles.items()}
        bfr.bake_face_regions_on_mesh(z_obj, z_roles, face_pivot_w, face_radii_w, anchors, set_active=True)
        z_obj.data.materials.clear()
        z_obj.data.materials.append(zone_mat)
        for p in z_obj.data.polygons:
            p.material_index = 0

        # WIRE copy (only head/neck subroles)
        w_obj = o.copy()
        w_obj.data = o.data.copy()
        w_obj.name = f"wire_{o.name}"
        col_wire.objects.link(w_obj)
        bm_w = bmesh.new()
        bm_w.from_mesh(w_obj.data)
        to_del_w = [f for f in bm_w.faces if f.material_index not in keep_zone_slots]
        if to_del_w:
            bmesh.ops.delete(bm_w, geom=to_del_w, context="FACES")
        bm_w.to_mesh(w_obj.data)
        bm_w.free()
        w_obj.data.materials.clear()
        w_obj.data.materials.append(wire_mat)
        for p in w_obj.data.polygons:
            p.material_index = 0

    # BEAUTY copy (full character)
    for o in meshes:
        roles = mesh_slot_roles[o]
        b_obj = o.copy()
        b_obj.data = o.data.copy()
        b_obj.name = f"beauty_{o.name}"
        col_beauty.objects.link(b_obj)
        new_mats = []
        for si, slot in enumerate(b_obj.material_slots):
            orig_m = slot.material
            r = roles.get(si, {})
            is_fr = r.get("head_subrole", 0) in (bfr.SUBROLE_FACE, bfr.SUBROLE_NECK_BODY)
            bm_mat = _make_beauty_mat(f"beauty_{o.name}_{si}", orig_m, is_fr)
            new_mats.append(bm_mat)
        for si, bm_mat in enumerate(new_mats):
            b_obj.material_slots[si].material = bm_mat

    # Hide raw originals in render while keeping them in the blend with baked FaceRegions
    for o in meshes:
        o.hide_render = True
        o.hide_viewport = True

    # 4 orthographic cameras framing head + neck + collarbone
    fx, fy, fz = float(face_pivot_w[0]), float(face_pivot_w[1]), float(face_pivot_w[2])
    rx, ry, rz = float(face_radii_w[0]), float(face_radii_w[1]), float(face_radii_w[2])
    cam_cz = fz - 0.30 * rz
    cam_dist = max(rx, ry, rz) * 14.0
    ortho_scale = max(rx * 4.4, rz * 4.1, 0.34)

    cam_front = _create_ortho_cam("Cam_Front", (fx, fy - cam_dist, cam_cz), (math.pi / 2, 0.0, 0.0), ortho_scale, col_cam)
    cam_side_a = _create_ortho_cam("Cam_SideA", (fx + cam_dist, fy, cam_cz), (math.pi / 2, 0.0, math.pi / 2), ortho_scale, col_cam)
    cam_side_b = _create_ortho_cam("Cam_SideB", (fx - cam_dist, fy, cam_cz), (math.pi / 2, 0.0, -math.pi / 2), ortho_scale, col_cam)
    cam_back = _create_ortho_cam("Cam_Back", (fx, fy + cam_dist, cam_cz), (math.pi / 2, 0.0, math.pi), ortho_scale, col_cam)
    scene.camera = cam_front

    # Render 5 panels to temp files and composite 1 sheet PNG
    tmp_dir = OUT_DIR / "_tmp" / slug
    tmp_dir.mkdir(parents=True, exist_ok=True)
    panels_spec = [
        ("FRONT ZONES", col_zones, cam_front, "front_zones.png"),
        ("SIDE A (+X)", col_zones, cam_side_a, "sidea_zones.png"),
        ("SIDE B (-X)", col_zones, cam_side_b, "sideb_zones.png"),
        ("BACK (+Y)", col_zones, cam_back, "back_zones.png"),
        ("BEAUTY", col_beauty, cam_front, "front_beauty.png"),
    ]
    rendered_imgs = []
    for label, active_col, cam, fn in panels_spec:
        for col in (col_zones, col_wire, col_beauty):
            col.hide_render = (col != active_col)
            col.hide_viewport = (col != active_col)
        scene.camera = cam
        out_p = tmp_dir / fn
        scene.render.filepath = str(out_p)
        bpy.ops.render.render(write_still=True)
        rendered_imgs.append((label, _load_rendered_rgba(out_p)))

    # Leave 'zones' active in saved .blend file for immediate inspection
    for col in (col_zones, col_wire, col_beauty):
        col.hide_render = (col != col_zones)
        col.hide_viewport = (col != col_zones)
    scene.camera = cam_front

    # Composite 5-panel verification sheet with exact 10-region RGB legend
    sheet_w = LEGEND_W + PANEL_W * len(rendered_imgs)
    sheet_h = TITLE_H + PANEL_H
    sheet = np.full((sheet_h, sheet_w, 4), (0.055, 0.065, 0.09, 1.0), dtype=np.float32)

    # Header bar
    sheet[:TITLE_H, :, :3] = (0.08, 0.10, 0.14)
    _draw_text(sheet, f"FACE REGIONS 10-ZONE  {slug.upper()}", 14, 15, (0.92, 0.96, 1.0, 1.0), scale=2)
    _draw_text(sheet, "CH.03 FACE-RGB.SVG PARITY", sheet_w - 310, 17, (0.34, 0.92, 0.78, 1.0), scale=2)

    # Left 10-color palette legend
    for idx, rgb8 in enumerate(bfr.FACE_REGION_PALETTE_8BIT):
        y = TITLE_H + 22 + idx * 52
        rgb_f = (rgb8[0] / 255.0, rgb8[1] / 255.0, rgb8[2] / 255.0, 1.0)
        sheet[y:y + 30, 16:58] = rgb_f
        # Thin border
        sheet[y:y + 1, 16:58] = (0.85, 0.90, 0.98, 1.0)
        sheet[y + 29:y + 30, 16:58] = (0.85, 0.90, 0.98, 1.0)
        sheet[y:y + 30, 16:17] = (0.85, 0.90, 0.98, 1.0)
        sheet[y:y + 30, 57:58] = (0.85, 0.90, 0.98, 1.0)
        txt = f"{idx + 1:02d} {rgb8[0]},{rgb8[1]},{rgb8[2]}"
        _draw_text(sheet, txt, 68, y + 8, (0.92, 0.95, 1.0, 1.0), scale=1 if len(txt) > 13 else 2)

    for i, (label, arr) in enumerate(rendered_imgs):
        x0 = LEGEND_W + i * PANEL_W
        sheet[TITLE_H:TITLE_H + PANEL_H, x0:x0 + PANEL_W, :3] = arr[:, :, :3]
        sheet[TITLE_H:TITLE_H + PANEL_H, x0:x0 + 1] = (0.18, 0.24, 0.34, 1.0)
        sheet[TITLE_H + 4:TITLE_H + 28, x0 + 6:x0 + 170, :3] = (0.04, 0.05, 0.08)
        _draw_text(sheet, label, x0 + 12, TITLE_H + 10, (0.90, 0.96, 1.0, 1.0), scale=2)

    sheet_path = OUT_DIR / f"{slug}_face_regions_sheet.png"
    _save_rgba_png(sheet, sheet_path)

    # Save packed compressed .blend
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.file.pack_all()
    blend_path = OUT_DIR / f"{slug}_face_regions.blend"
    bpy.ops.wm.save_as_mainfile(filepath=str(blend_path), compress=True)

    # Cleanup temp panel PNGs
    for fn in ("front_zones.png", "sidea_zones.png", "sideb_zones.png", "back_zones.png", "front_beauty.png"):
        p = tmp_dir / fn
        if p.exists():
            p.unlink()
    try:
        tmp_dir.rmdir()
    except OSError:
        pass

    elapsed = time.perf_counter() - t0
    print(f"DONE {slug} ({elapsed:.1f}s) has_face={has_face} zones={sorted(total_zones.keys())} anchors={{eye:{anchors['eye_ny']:.3f},mouth:{anchors['mouth_ny']:.3f}}} blend={blend_path.name} sheet={sheet_path.name}", flush=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("--slugs", type=str, default="")
    args = ap.parse_args(argv)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    chars = manifest["characters"]
    if args.slugs.strip():
        wanted = {s.strip() for s in args.slugs.split(",") if s.strip()}
        chars = [c for c in chars if c["slug"] in wanted]
    for c_spec in chars:
        process_character(c_spec)


if __name__ == "__main__":
    main()
