import json
import math
import re
import shutil
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Vector

sys.path.insert(0, r"D:\Github\output\honkai-swimsuit-toon")
sys.path.insert(0, r"D:\Github\output\mihoyo-official-toon")
sys.path.insert(0, r"D:\Github\output\cicitoon-blender")

import render_toon as rt
import render_mihoyo as rm
import render_hayakawa as rh

HI3_FIXED_DIR = Path(r"D:\Github\output\honkai-swimsuit-toon\fixed")
HI3_REPORT_PATH = HI3_FIXED_DIR / "fix_report.json"

CICI_EXPORT_DIR = Path(r"D:\Github\output\cicitoon-blender\export")
CICI_RENDERS_DIR = Path(r"D:\Github\output\cicitoon-blender\renders")

MIHOYO_AUDIT_PATH = Path(r"D:\Github\output\mihoyo-official-toon\renders\mihoyo_audit.json")
MIHOYO_RENDERS_DIR = Path(r"D:\Github\output\mihoyo-official-toon\renders")

WORLD_AMBIENT_RGB = [0.16, 0.19, 0.24]
WORLD_AMBIENT_STRENGTH = 0.65
WORLD_AMBIENT_LINEAR = [round(c * WORLD_AMBIENT_STRENGTH, 6) for c in WORLD_AMBIENT_RGB]

DISPLAY_NAMES = {
    "hayakawa": "Hayakawa (CiciToon)",
    "kiana_hof": "Kiana HoF (HI3 Official)",
    "furina": "Furina (Genshin Official)",
    "firefly": "Firefly (HSR Official)",
    "ellen_campus": "Ellen Joe Campus (ZZZ Official)",
    "bronya": "Bronya Swimsuit (HI3 Fixed)",
    "kiana": "Kiana Swimsuit (HI3 Fixed)",
    "mei": "Mei Swimsuit (HI3 Fixed)",
    "theresa": "Theresa Swimsuit (HI3 Fixed)",
    "himeko": "Himeko Swimsuit (HI3 Fixed)",
}

SANITIZE_MAT_RE = re.compile(r"[^A-Za-z0-9_]+")


def b2g_pos(v):
    """Blender (X right, Y into screen, Z up) -> Godot/glTF (X right, Y up, Z out of screen)."""
    return [round(float(v[0]), 6), round(float(v[2]), 6), round(float(-v[1]), 6)]


def sun_dir_to_light_godot(rot_deg):
    """Blender SUN shines along local -Z, so direction TO light is local +Z."""
    e = Euler([math.radians(a) for a in rot_deg], "XYZ")
    lb = (e.to_matrix() @ Vector((0.0, 0.0, 1.0))).normalized()
    lg = Vector((lb.x, lb.z, -lb.y)).normalized()
    return [round(float(lg.x), 6), round(float(lg.y), 6), round(float(lg.z), 6)]


def blender_auto_fov_v_deg(lens_mm: float, res_x: int, res_y: int, sensor_width_mm: float = 36.0) -> float:
    if res_y >= res_x:
        sensor_v = sensor_width_mm
    else:
        sensor_v = sensor_width_mm * (float(res_y) / float(res_x))
    return round(math.degrees(2.0 * math.atan(sensor_v / (2.0 * lens_mm))), 5)


def compute_real_meshes(scene):
    ne = bpy.data.collections.get("glTF_not_exported")
    ne_objs = set(ne.objects) if ne else set()
    arms = [o for o in scene.objects if o.type == "ARMATURE"]
    bone_shapes = {pb.custom_shape for a in arms for pb in a.pose.bones if pb.custom_shape}
    return [
        o for o in scene.objects
        if o.type == "MESH" and not o.hide_render and o not in ne_objs and o not in bone_shapes and o.name != "Icosphere"
    ]


def mesh_stats(objs):
    verts = tris = 0
    for o in objs:
        me = o.data
        verts += len(me.vertices)
        tris += sum(max(0, len(p.vertices) - 2) for p in me.polygons)
    return verts, tris


def build_shots_from_bbox(bmin: Vector, bmax: Vector, face_dist_mult: float, face_z_off_mult: float, back_dx: float, back_dy: float, back_dz: float):
    H = max(0.1, bmax.z - bmin.z)
    cx = 0.5 * (bmin.x + bmax.x)
    cy = 0.5 * (bmin.y + bmax.y)

    front_pos = (cx, bmin.y - H * 2.05, bmin.z + H * 0.52)
    front_tgt = (cx, cy, bmin.z + H * 0.50)

    face_pos = (cx + H * 0.04, bmin.y - H * face_dist_mult, bmax.z - H * face_z_off_mult)
    face_tgt = (cx, cy, bmax.z - H * face_z_off_mult)

    back_pos = (cx + H * back_dx, bmax.y + H * back_dy, bmin.z + H * back_dz)
    back_tgt = (cx, cy, bmin.z + H * 0.50)

    return {
        "front": {
            "width": 900,
            "height": 1200,
            "lens_mm": 50.0,
            "fov_v_deg": blender_auto_fov_v_deg(50.0, 900, 1200),
            "cam_pos": b2g_pos(front_pos),
            "cam_target": b2g_pos(front_tgt),
            "blender_pos": [round(x, 5) for x in front_pos],
            "blender_target": [round(x, 5) for x in front_tgt],
        },
        "face": {
            "width": 900,
            "height": 900,
            "lens_mm": 85.0,
            "fov_v_deg": blender_auto_fov_v_deg(85.0, 900, 900),
            "cam_pos": b2g_pos(face_pos),
            "cam_target": b2g_pos(face_tgt),
            "blender_pos": [round(x, 5) for x in face_pos],
            "blender_target": [round(x, 5) for x in face_tgt],
        },
        "back": {
            "width": 900,
            "height": 1200,
            "lens_mm": 50.0,
            "fov_v_deg": blender_auto_fov_v_deg(50.0, 900, 1200),
            "cam_pos": b2g_pos(back_pos),
            "cam_target": b2g_pos(back_tgt),
            "blender_pos": [round(x, 5) for x in back_pos],
            "blender_target": [round(x, 5) for x in back_tgt],
        },
    }


def make_clean_principled(mat_name: str, img, fallback_rgb=(1.0, 1.0, 1.0), diffuse_alpha: float = 1.0, use_alpha: bool = False, double_sided: bool = False, missing_tex: bool = False, is_cutout: bool = False):
    mat = bpy.data.materials.new(mat_name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.85
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.0
    elif "Specular" in bsdf.inputs:
        bsdf.inputs["Specular"].default_value = 0.0

    tex_node = None
    if img is not None:
        try:
            img.colorspace_settings.name = "sRGB"
        except Exception:
            pass
        tex_node = nt.nodes.new("ShaderNodeTexImage")
        tex_node.image = img
        tex_node.extension = "REPEAT"
        nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        if missing_tex:
            bsdf.inputs["Base Color"].default_value = (1.0, 0.0, 0.8, 1.0)
        else:
            bsdf.inputs["Base Color"].default_value = (float(fallback_rgb[0]), float(fallback_rgb[1]), float(fallback_rgb[2]), 1.0)

    if use_alpha:
        if tex_node is not None:
            if abs(diffuse_alpha - 1.0) < 0.01:
                nt.links.new(tex_node.outputs["Alpha"], bsdf.inputs["Alpha"])
            else:
                mul_a = nt.nodes.new("ShaderNodeMath")
                mul_a.operation = "MULTIPLY"
                mul_a.inputs[1].default_value = float(diffuse_alpha)
                nt.links.new(tex_node.outputs["Alpha"], mul_a.inputs[0])
                nt.links.new(mul_a.outputs["Value"], bsdf.inputs["Alpha"])
        else:
            bsdf.inputs["Alpha"].default_value = float(diffuse_alpha)
        if is_cutout:
            if hasattr(mat, "blend_method"):
                mat.blend_method = "CLIP"
            if hasattr(mat, "alpha_threshold"):
                mat.alpha_threshold = 0.45
        else:
            if hasattr(mat, "blend_method"):
                mat.blend_method = "BLEND"
    else:
        bsdf.inputs["Alpha"].default_value = 1.0
        if hasattr(mat, "blend_method"):
            mat.blend_method = "OPAQUE"

    mat.use_backface_culling = not double_sided
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def copy_ref_images(src_dir: Path, src_prefix: str, ref_dir: Path, slug: str):
    for view in ("front", "face", "back"):
        src = src_dir / f"{src_prefix}_{view}.png"
        if not src.is_file():
            raise FileNotFoundError(f"Missing Blender reference image: {src}")
        shutil.copy2(src, ref_dir / f"{slug}_{view}.png")


def process_hi3_swimsuit(out_root: Path):
    report = json.loads(HI3_REPORT_PATH.read_text(encoding="utf-8"))
    ref_dir = out_root / "blender_ref"
    entries = []

    key_rot = [52.0, 0.0, -32.0]
    fill_rot = [65.0, 0.0, 145.0]
    lighting = {
        "key_energy": 3.0,
        "key_color": [1.0, 0.98, 0.95],
        "key_rot_deg": key_rot,
        "key_dir_godot": sun_dir_to_light_godot(key_rot),
        "fill_energy": 0.65,
        "fill_color": [0.82, 0.88, 1.0],
        "fill_rot_deg": fill_rot,
        "fill_dir_godot": sun_dir_to_light_godot(fill_rot),
        "world_ambient_color": WORLD_AMBIENT_RGB,
        "world_ambient_strength": WORLD_AMBIENT_STRENGTH,
        "world_ambient_linear": WORLD_AMBIENT_LINEAR,
    }
    shader_defaults = {
        "ramp_lo": 0.44,
        "ramp_hi": 0.49,
        "shadow_tint_skin": [0.91, 0.77, 0.74],
        "shadow_tint_other": [0.74, 0.70, 0.81],
        "rim_blend": 0.35,
        "rim_lo": 0.77,
        "rim_hi": 0.91,
        "rim_strength": 0.14,
        "outline_width_m": 0.0018,
        "outline_color": [0.09, 0.06, 0.08],
        "double_sided_default": True,
    }

    for c in report["characters"]:
        slug = c["slug"]
        print(f"=== HI3 {slug} ===")
        asset_dir = out_root / "assets" / slug
        asset_dir.mkdir(parents=True, exist_ok=True)
        src_glb = HI3_FIXED_DIR / f"{slug}_fixed.glb"
        dst_glb = asset_dir / f"{slug}.glb"
        shutil.copy2(src_glb, dst_glb)
        copy_ref_images(HI3_FIXED_DIR, f"{slug}_fixed", ref_dir, slug)

        # Measure GLB bbox
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(dst_glb))
        g_meshes = compute_real_meshes(bpy.context.scene)
        bmin_g, bmax_g = rt.compute_world_bbox(g_meshes)
        verts, tris = mesh_stats(g_meshes)

        # Verify against .blend bbox (excluding Outline solidify effect, just base mesh coords)
        blend_path = HI3_FIXED_DIR / f"{slug}_fixed.blend"
        bmin_b, bmax_b = bmin_g.copy(), bmax_g.copy()
        bbox_diff_m = 0.0
        if blend_path.is_file():
            bpy.ops.wm.open_mainfile(filepath=str(blend_path))
            b_meshes = compute_real_meshes(bpy.context.scene)
            bmin_b, bmax_b = rt.compute_world_bbox(b_meshes)
            bbox_diff_m = max(
                abs(bmin_b.x - bmin_g.x), abs(bmin_b.y - bmin_g.y), abs(bmin_b.z - bmin_g.z),
                abs(bmax_b.x - bmax_g.x), abs(bmax_b.y - bmax_g.y), abs(bmax_b.z - bmax_g.z),
            )
            print(f"  bbox diff blend vs glb: {bbox_diff_m:.5f}m")

        # Use GLB bbox (or .blend bbox if they match within 5mm) — note render_shots used .blend bbox!
        use_bmin, use_bmax = (bmin_b, bmax_b) if bbox_diff_m <= 0.05 else (bmin_g, bmax_g)
        mat_entries = []
        for m in c["materials"]:
            role = m["role"]
            is_alpha = bool(m["alpha"])
            is_skin = role in ("face", "skin")
            has_outline = (not is_alpha) and role in ("face", "skin", "hair", "opaque")
            mat_entries.append({
                "name": m["ascii"],
                "orig_name": m["orig"],
                "role": role,
                "is_skin": is_skin,
                "use_alpha": is_alpha,
                "alpha_mode": "blend" if is_alpha else "opaque",
                "alpha_scissor": 0.0,
                "double_sided": True,
                "has_outline": has_outline,
                "outline_width_m": shader_defaults["outline_width_m"] if has_outline else 0.0,
                "outline_color": shader_defaults["outline_color"],
                "shadow_tint": shader_defaults["shadow_tint_skin"] if is_skin else shader_defaults["shadow_tint_other"],
                "shadow_tex": None,
                "emissive_tex": None,
                "clip_tex": None,
                "diffuse_alpha": 1.0,
            })

        manifest = {
            "slug": slug,
            "display_name": DISPLAY_NAMES[slug],
            "collection": "hi3_swimsuit",
            "lighting": lighting,
            "shader_defaults": shader_defaults,
            "materials": mat_entries,
        }
        manifest_path = asset_dir / "manifest.json"
        manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")

        shots = build_shots_from_bbox(use_bmin, use_bmax, 0.65, 0.115, 0.95, 1.70, 0.54)
        entries.append({
            "slug": slug,
            "display_name": DISPLAY_NAMES[slug],
            "collection": "hi3_swimsuit",
            "glb_rel": f"assets/{slug}/{slug}.glb",
            "manifest_rel": f"assets/{slug}/manifest.json",
            "glb_bytes": dst_glb.stat().st_size,
            "verts": verts,
            "tris": tris,
            "material_count": len(mat_entries),
            "height_m": round(float(bmax_g.z - bmin_g.z), 4),
            "blend_glb_bbox_diff_m": round(float(bbox_diff_m), 5),
            "bmin_godot": b2g_pos(use_bmin),
            "bmax_godot": b2g_pos(use_bmax),
            "lighting": lighting,
            "shader_defaults": shader_defaults,
            "shots": shots,
        })
    return entries


def process_hayakawa(out_root: Path):
    slug = "hayakawa"
    print(f"=== CICITOON {slug} ===")
    asset_dir = out_root / "assets" / slug
    tex_out_dir = asset_dir / "textures"
    asset_dir.mkdir(parents=True, exist_ok=True)
    tex_out_dir.mkdir(parents=True, exist_ok=True)
    ref_dir = out_root / "blender_ref"
    copy_ref_images(CICI_RENDERS_DIR, "hayakawa", ref_dir, slug)

    key_rot = [66.0, 0.0, -20.0]
    fill_rot = [65.0, 0.0, 145.0]
    lighting = {
        "key_energy": 3.8,
        "key_color": [1.0, 0.98, 0.95],
        "key_rot_deg": key_rot,
        "key_dir_godot": sun_dir_to_light_godot(key_rot),
        "fill_energy": 0.65,
        "fill_color": [0.82, 0.88, 1.0],
        "fill_rot_deg": fill_rot,
        "fill_dir_godot": sun_dir_to_light_godot(fill_rot),
        "world_ambient_color": WORLD_AMBIENT_RGB,
        "world_ambient_strength": WORLD_AMBIENT_STRENGTH,
        "world_ambient_linear": WORLD_AMBIENT_LINEAR,
    }
    shader_defaults = {
        "ramp_lo": 0.28,
        "ramp_hi": 0.34,
        "shadow_tint_skin": [0.91, 0.77, 0.74],
        "shadow_tint_other": [0.76, 0.73, 0.84],
        "rim_blend": 0.35,
        "rim_lo": 0.78,
        "rim_hi": 0.92,
        "rim_strength": 0.14,
        "outline_width_m": 0.0014,
        "outline_color": [0.08, 0.06, 0.08],
        "double_sided_default": False,
    }

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    glb_in = CICI_EXPORT_DIR / "hayakawa.glb"
    meta_path = CICI_EXPORT_DIR / "hayakawa_materials.json"
    meta = json.loads(meta_path.read_text(encoding="utf-8")) if meta_path.is_file() else {}
    tex_map = rh.load_tex_map(CICI_EXPORT_DIR / "textures")

    bpy.ops.import_scene.gltf(filepath=str(glb_in))
    for o in list(scene.objects):
        if o.type in ("CAMERA", "LIGHT"):
            bpy.data.objects.remove(o, do_unlink=True)

    all_objs = list(scene.objects)
    arm_objs = [o for o in all_objs if o.type == "ARMATURE"]
    real_meshes = compute_real_meshes(scene)

    meta_by_name = {}
    for s in meta.get("slots", []):
        if s.get("material_name"):
            meta_by_name[s["material_name"].lower()] = s
        if s.get("slot_name"):
            meta_by_name[s["slot_name"].lower()] = s
    all_mat_params = {m["name"].lower(): m for m in meta.get("all_materials", []) if m.get("name")}

    outline_keep = {"mi_kawa_hair", "mi_kawa_cloth", "mi_kawa_face", "mi_kawa_body"}
    img_cache = {}
    rebuilt_cache = {}
    mat_entries = []
    seen_manifest = set()
    deleted_faces = 0

    for o in real_meshes:
        del_slots = set()
        for si, slot in enumerate(o.material_slots):
            mat = slot.material
            if not mat:
                continue
            orig_name = mat.name
            base_name = re.sub(r"\.\d+$", "", orig_name)
            bl = base_name.lower()

            if base_name in rebuilt_cache:
                new_mat, is_del = rebuilt_cache[base_name]
                if is_del:
                    del_slots.add(si)
                else:
                    slot.material = new_mat
                continue

            if "outline" in bl or rh.HIDE_SLOT_RE.search(bl) or "hairshadow" in bl or "eyeshadow" in bl:
                del_slots.add(si)
                rebuilt_cache[base_name] = (None, True)
                continue

            mslot = meta_by_name.get(bl)
            if mslot is None and bl in all_mat_params:
                mslot = {"slot_name": base_name, "material_name": base_name, "params": all_mat_params[bl]}

            color_p, shadow_p, emissive_p, clip_p, _blend_mode = rh.pick_textures_for_slot(base_name, base_name, mslot, tex_map)
            color_img = rh.load_image(color_p, True, img_cache) if color_p else None

            shadow_rel = emissive_rel = clip_rel = None
            if shadow_p and shadow_p.is_file():
                dst_s = tex_out_dir / shadow_p.name
                shutil.copy2(shadow_p, dst_s)
                shadow_rel = f"textures/{shadow_p.name}"
            if emissive_p and emissive_p.is_file():
                dst_e = tex_out_dir / emissive_p.name
                shutil.copy2(emissive_p, dst_e)
                emissive_rel = f"textures/{emissive_p.name}"
            if clip_p and clip_p.is_file():
                dst_c = tex_out_dir / clip_p.name
                shutil.copy2(clip_p, dst_c)
                clip_rel = f"textures/{clip_p.name}"

            is_skin = bool(rh.SKIN_RE.search(base_name))
            two_sided = bool(mslot and mslot.get("params") and mslot["params"].get("two_sided")) or ("eff" in bl) or ("cloth" in bl) or ("hair" in bl)
            use_alpha = clip_p is not None

            new_mat = make_clean_principled(
                base_name,
                color_img,
                fallback_rgb=(0.85, 0.80, 0.80),
                diffuse_alpha=1.0,
                use_alpha=use_alpha,
                double_sided=two_sided,
                missing_tex=color_img is None,
                is_cutout=use_alpha,
            )
            slot.material = new_mat
            rebuilt_cache[base_name] = (new_mat, False)

            if base_name not in seen_manifest:
                seen_manifest.add(base_name)
                has_outline = bl in outline_keep
                mat_entries.append({
                    "name": base_name,
                    "orig_name": orig_name,
                    "role": "skin" if is_skin else ("hair" if "hair" in bl else ("eye" if "eye" in bl or "brow" in bl else "cloth")),
                    "is_skin": is_skin,
                    "use_alpha": use_alpha,
                    "alpha_mode": "scissor" if use_alpha else "opaque",
                    "alpha_scissor": 0.45 if use_alpha else 0.0,
                    "double_sided": two_sided,
                    "has_outline": has_outline,
                    "outline_width_m": shader_defaults["outline_width_m"] if has_outline else 0.0,
                    "outline_color": shader_defaults["outline_color"],
                    "shadow_tint": shader_defaults["shadow_tint_skin"] if is_skin else shader_defaults["shadow_tint_other"],
                    "shadow_tex": shadow_rel,
                    "emissive_tex": emissive_rel,
                    "clip_tex": clip_rel,
                    "diffuse_alpha": 1.0,
                })

        if del_slots:
            bm = bmesh.new()
            bm.from_mesh(o.data)
            to_del = [f for f in bm.faces if f.material_index in del_slots]
            deleted_faces += len(to_del)
            if to_del:
                bmesh.ops.delete(bm, geom=to_del, context="FACES")
            loose_vs = [v for v in bm.verts if not v.link_faces]
            if loose_vs:
                bmesh.ops.delete(bm, geom=loose_vs, context="VERTS")
            bm.to_mesh(o.data)
            bm.free()
            o.data.update()

    # Exact normalization from render_hayakawa.py (NO outline mesh baked into GLB)
    yaw_deg, _yaw_reason = rh.detect_face_front_yaw(real_meshes)
    root = bpy.data.objects.new("NormRoot", None)
    scene.collection.objects.link(root)
    for o in all_objs:
        if o.parent is None and o in (real_meshes + arm_objs):
            o.parent = root
    root.rotation_euler = (0.0, 0.0, math.radians(yaw_deg))
    bpy.context.view_layer.update()

    bmin, bmax = rh.compute_world_bbox(real_meshes)
    raw_h = max(1e-4, bmax.z - bmin.z)
    scale_f = 1.60 / raw_h
    root.scale = (scale_f, scale_f, scale_f)
    bpy.context.view_layer.update()
    bmin2, bmax2 = rh.compute_world_bbox(real_meshes)
    root.location = (-0.5 * (bmin2.x + bmax2.x), -0.5 * (bmin2.y + bmax2.y), -bmin2.z)
    bpy.context.view_layer.update()

    # Apply transforms cleanly? Keep NormRoot hierarchy or select root+children so glTF preserves exact world pose
    fbmin, fbmax = rh.compute_world_bbox(real_meshes)
    verts, tris = mesh_stats(real_meshes)
    print(f"  deleted_faces={deleted_faces} verts={verts} tris={tris} yaw={yaw_deg} h={fbmax.z - fbmin.z:.4f}")

    try:
        bpy.ops.file.pack_all()
    except Exception:
        pass

    dst_glb = asset_dir / f"{slug}.glb"
    bpy.ops.object.select_all(action="DESELECT")
    root.select_set(True)
    for o in real_meshes + arm_objs:
        o.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=str(dst_glb),
        export_format="GLB",
        use_selection=True,
        export_apply=False,
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_skins=True,
        export_morph=True,
        export_morph_normal=True,
    )

    # Re-import check
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(dst_glb))
    g_meshes = compute_real_meshes(bpy.context.scene)
    gmin, gmax = rt.compute_world_bbox(g_meshes)
    gverts, gtris = mesh_stats(g_meshes)
    print(f"  reimport h={gmax.z - gmin.z:.4f} verts={gverts} tris={gtris} min={tuple(round(v,4) for v in gmin)} max={tuple(round(v,4) for v in gmax)}")

    manifest = {
        "slug": slug,
        "display_name": DISPLAY_NAMES[slug],
        "collection": "cicitoon",
        "lighting": lighting,
        "shader_defaults": shader_defaults,
        "materials": mat_entries,
    }
    (asset_dir / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")

    shots = build_shots_from_bbox(fbmin, fbmax, 0.62, 0.12, 0.55, 1.95, 0.52)
    return {
        "slug": slug,
        "display_name": DISPLAY_NAMES[slug],
        "collection": "cicitoon",
        "glb_rel": f"assets/{slug}/{slug}.glb",
        "manifest_rel": f"assets/{slug}/manifest.json",
        "glb_bytes": dst_glb.stat().st_size,
        "verts": gverts,
        "tris": gtris,
        "material_count": len(mat_entries),
        "height_m": round(float(gmax.z - gmin.z), 4),
        "blend_glb_bbox_diff_m": round(float(max(abs(gmin[i] - fbmin[i]) for i in range(3)) + max(abs(gmax[i] - fbmax[i]) for i in range(3))), 5),
        "bmin_godot": b2g_pos(fbmin),
        "bmax_godot": b2g_pos(fbmax),
        "lighting": lighting,
        "shader_defaults": shader_defaults,
        "shots": shots,
    }


def sanitize_mat_name(idx: int, raw: str) -> str:
    clean = SANITIZE_MAT_RE.sub("_", raw or "").strip("_")
    if not clean:
        clean = f"Mat_{idx:02d}"
    return f"Mat_{idx:02d}_{clean[:28]}"


def image_is_binary_cutout(img) -> bool:
    if img is None or img.channels < 4:
        return False
    try:
        import numpy as np
        w, h = img.size[0], img.size[1]
        if w <= 0 or h <= 0:
            return False
        buf = np.empty(w * h * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        alphas = buf[3::4]
        return float(np.mean((alphas >= 0.10) & (alphas <= 0.90))) < 0.05
    except Exception:
        return False


def process_mihoyo_official(out_root: Path):
    audit = json.loads(MIHOYO_AUDIT_PATH.read_text(encoding="utf-8"))
    ref_dir = out_root / "blender_ref"
    entries = []

    key_rot = [52.0, 0.0, -32.0]
    fill_rot = [65.0, 0.0, 145.0]
    lighting = {
        "key_energy": 3.0,
        "key_color": [1.0, 0.98, 0.95],
        "key_rot_deg": key_rot,
        "key_dir_godot": sun_dir_to_light_godot(key_rot),
        "fill_energy": 0.65,
        "fill_color": [0.82, 0.88, 1.0],
        "fill_rot_deg": fill_rot,
        "fill_dir_godot": sun_dir_to_light_godot(fill_rot),
        "world_ambient_color": WORLD_AMBIENT_RGB,
        "world_ambient_strength": WORLD_AMBIENT_STRENGTH,
        "world_ambient_linear": WORLD_AMBIENT_LINEAR,
    }
    shader_defaults = {
        "ramp_lo": 0.44,
        "ramp_hi": 0.49,
        "shadow_tint_skin": [0.91, 0.78, 0.75],
        "shadow_tint_other": [0.74, 0.71, 0.82],
        "rim_blend": 0.35,
        "rim_lo": 0.77,
        "rim_hi": 0.91,
        "rim_strength": 0.14,
        "outline_width_m": 0.0020,
        "outline_color": [0.09, 0.06, 0.08],
        "double_sided_default": False,
    }

    for rec in audit["characters"]:
        slug = rec["slug"]
        pmx_path = Path(rec["pmx_path"])
        print(f"=== MIHOYO {slug}: {pmx_path.name} ===")
        asset_dir = out_root / "assets" / slug
        asset_dir.mkdir(parents=True, exist_ok=True)
        copy_ref_images(MIHOYO_RENDERS_DIR, slug, ref_dir, slug)

        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        pmx = rt.parse_pmx(pmx_path)
        img_cache = {}
        created = []
        mat_entries = []

        for mi, m in enumerate(pmx["materials"]):
            orig_name = m["name_jp"] or m["name_en"] or f"mat_{mi}"
            if m["tri_count"] <= 0:
                continue
            if m["diffuse"][3] <= 0.01:
                continue

            ti = m["tex_idx"]
            img = None
            missing_tex = False
            if 0 <= ti < len(pmx["resolved_textures"]):
                _raw_t, rp, _status = pmx["resolved_textures"][ti]
                # Skip opaque sphere-map specular overlay shells (e.g. Furina 髮+ using spa_h.png)
                if rp is not None and rp.stem.lower().startswith("spa"):
                    print(f"  SKIP sphere-map overlay shell: {orig_name} ({rp.name})")
                    continue
                if rp is not None:
                    try:
                        img = rt.load_image_cached(rp, img_cache)
                        try:
                            img.colorspace_settings.name = "sRGB"
                        except Exception:
                            pass
                    except Exception:
                        missing_tex = True
                else:
                    missing_tex = True

            sub_tris = pmx["tris"][m["tri_start"] : m["tri_start"] + m["tri_count"]]
            vmap = {}
            l_verts, l_norms, l_uvs, l_tris = [], [], [], []
            for t in sub_tris:
                lt = []
                for vi in t:
                    if vi not in vmap:
                        vmap[vi] = len(l_verts)
                        l_verts.append(pmx["verts"][vi])
                        l_norms.append(pmx["norms"][vi])
                        l_uvs.append(pmx["uvs"][vi])
                    lt.append(vmap[vi])
                l_tris.append(tuple(lt))

            ascii_mat = sanitize_mat_name(mi, orig_name)
            me = bpy.data.meshes.new(f"{slug}_{mi:02d}")
            me.from_pydata(l_verts, [], l_tris)
            me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
            uv_layer = me.uv_layers.new(name="UVMap")
            loop_uvs = []
            for poly in me.polygons:
                for li in poly.loop_indices:
                    vi = me.loops[li].vertex_index
                    loop_uvs.extend(l_uvs[vi])
            uv_layer.data.foreach_set("uv", loop_uvs)
            try:
                me.normals_split_custom_set_from_vertices(l_norms)
            except Exception:
                pass
            me.update()

            obj = bpy.data.objects.new(f"{slug}_{mi:02d}", me)
            scene.collection.objects.link(obj)
            created.append(obj)

            used_alpha = rm.should_use_alpha(orig_name, img, m["diffuse"][3])
            is_cutout = used_alpha and float(m["diffuse"][3]) >= 0.99 and image_is_binary_cutout(img)
            double_sided = bool(m["double_sided"])
            is_skin = bool(rm.SKIN_RE.search(orig_name))
            has_outline = (not used_alpha) and bool(m["has_edge"]) and float(m["edge_size"]) > 0.0 and not bool(rm.OUTLINE_SKIP_RE.search(orig_name))

            mat = make_clean_principled(
                ascii_mat,
                img,
                fallback_rgb=m["diffuse"][:3],
                diffuse_alpha=float(m["diffuse"][3]),
                use_alpha=used_alpha,
                double_sided=double_sided,
                missing_tex=missing_tex,
                is_cutout=is_cutout,
            )
            me.materials.append(mat)
            mat_entries.append({
                "name": ascii_mat,
                "orig_name": orig_name,
                "role": "skin" if is_skin else ("decal" if used_alpha else "opaque"),
                "is_skin": is_skin,
                "use_alpha": used_alpha,
                "alpha_mode": "scissor" if is_cutout else ("blend" if used_alpha else "opaque"),
                "alpha_scissor": 0.5 if is_cutout else 0.0,
                "double_sided": double_sided,
                "has_outline": has_outline,
                "outline_width_m": shader_defaults["outline_width_m"] if has_outline else 0.0,
                "outline_color": shader_defaults["outline_color"],
                "shadow_tint": shader_defaults["shadow_tint_skin"] if is_skin else shader_defaults["shadow_tint_other"],
                "shadow_tex": None,
                "emissive_tex": None,
                "clip_tex": None,
                "diffuse_alpha": round(float(m["diffuse"][3]), 4),
            })

        rt.normalize_root_framing(created)
        bmin, bmax = rt.compute_world_bbox(created)

        # Apply NormRoot transform directly into mesh vertices so GLB preserves clean identity roots & normals
        root_empty = bpy.data.objects.get("NormRoot")
        try:
            bpy.ops.file.pack_all()
        except Exception:
            pass

        dst_glb = asset_dir / f"{slug}.glb"
        bpy.ops.object.select_all(action="DESELECT")
        if root_empty:
            root_empty.select_set(True)
        for o in created:
            o.select_set(True)
        bpy.ops.export_scene.gltf(
            filepath=str(dst_glb),
            export_format="GLB",
            use_selection=True,
            export_apply=False,
            export_yup=True,
            export_texcoords=True,
            export_normals=True,
            export_materials="EXPORT",
            export_skins=False,
            export_morph=False,
        )

        # Re-import verify bbox
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(dst_glb))
        g_meshes = compute_real_meshes(bpy.context.scene)
        gmin, gmax = rt.compute_world_bbox(g_meshes)
        gverts, gtris = mesh_stats(g_meshes)
        bdiff = max(abs(gmin[i] - bmin[i]) for i in range(3)) + max(abs(gmax[i] - bmax[i]) for i in range(3))
        print(f"  reimport h={gmax.z - gmin.z:.4f} verts={gverts} tris={gtris} bdiff={bdiff:.5f}")

        manifest = {
            "slug": slug,
            "display_name": DISPLAY_NAMES[slug],
            "collection": "mihoyo_official",
            "lighting": lighting,
            "shader_defaults": shader_defaults,
            "materials": mat_entries,
        }
        (asset_dir / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")

        shots = build_shots_from_bbox(bmin, bmax, 0.65, 0.115, 0.95, 1.70, 0.54)
        entries.append({
            "slug": slug,
            "display_name": DISPLAY_NAMES[slug],
            "collection": "mihoyo_official",
            "glb_rel": f"assets/{slug}/{slug}.glb",
            "manifest_rel": f"assets/{slug}/manifest.json",
            "glb_bytes": dst_glb.stat().st_size,
            "verts": gverts,
            "tris": gtris,
            "material_count": len(mat_entries),
            "height_m": round(float(gmax.z - gmin.z), 4),
            "blend_glb_bbox_diff_m": round(float(bdiff), 5),
            "bmin_godot": b2g_pos(bmin),
            "bmax_godot": b2g_pos(bmax),
            "lighting": lighting,
            "shader_defaults": shader_defaults,
            "shots": shots,
        })
    return entries


def main():
    argv = sys.argv
    idx = argv.index("--")
    out_root = Path(argv[idx + 1])
    for sub in ("assets", "blender_ref", "godot_pass1", "godot_pass2", "godot_pass3", "diff"):
        (out_root / sub).mkdir(parents=True, exist_ok=True)

    characters = []
    characters.append(process_hayakawa(out_root))
    characters.extend(process_mihoyo_official(out_root))
    characters.extend(process_hi3_swimsuit(out_root))

    spec = {
        "schema_version": 1,
        "blender_version": bpy.app.version_string,
        "coordinate_note": "Godot/glTF = (x_B, z_B, -y_B), Camera3D.KEEP_HEIGHT with Blender sensor_fit=AUTO vertical FOV",
        "character_count": len(characters),
        "characters": characters,
    }
    spec_path = out_root / "shot_spec.json"
    spec_path.write_text(json.dumps(spec, indent=2, ensure_ascii=False), encoding="utf-8")

    # Sanitized repo copy (relative paths only, no absolute local paths)
    repo_manifest = Path(r"D:\Github\GoDotProjects-worktrees\Godot-Material-MMD\forge\Projects\Godot-Material-MMD\data\characters_manifest.json")
    repo_manifest.parent.mkdir(parents=True, exist_ok=True)
    repo_manifest.write_text(json.dumps(spec, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"EXPORT_ALL_DONE chars={len(characters)} -> {spec_path}")


if __name__ == "__main__":
    main()
