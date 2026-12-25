"""Export 5 non-duplicate external official/community MMD (.pmx) models to clean GLBs.

Modeled after process_mihoyo_official in export_cartoon_glbs.py.
All source PMX archives and exported GLBs stay strictly outside Git (under D:\\Github\\output\\...).
"""
import json
import math
import re
import sys
from pathlib import Path

import bpy
from mathutils import Vector

try:
    from PIL import Image as PILImage
except ImportError:
    PILImage = None

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))
sys.path.insert(0, r"D:\Github\output\honkai-swimsuit-toon")
sys.path.insert(0, r"D:\Github\output\mihoyo-official-toon")

import export_cartoon_glbs as ecg  # noqa: E402
import render_toon as rt  # noqa: E402
import render_mihoyo as rm  # noqa: E402

EXT_ROOT = Path(r"D:\Github\output\external-official-toon")
TEX_CACHE = EXT_ROOT / "tex_cache"
MAX_TEX_DIM = 2048

EXTERNAL_MODELS = [
    {
        "slug": "camellya",
        "display_name": "Camellya (WuWa)",
        "game": "Wuthering Waves",
        "source": "OZ-Sys MediaFire",
        "pmx_path": EXT_ROOT / r"extracted\camellya\Camellya.pmx",
        "skip_mats": [],
        "face_dist_mult": 0.62,
        "face_z_off_mult": 0.115,
    },
    {
        "slug": "nanally",
        "display_name": "Nanally (NTE)",
        "game": "Neverness to Everness",
        "source": "OZ-Sys MediaFire",
        "pmx_path": EXT_ROOT / r"extracted\nanally\Nanally Coluccis.pmx",
        "skip_mats": ["表情材质", "表情材质-目"],
        "face_dist_mult": 0.62,
        "face_z_off_mult": 0.115,
    },
    {
        "slug": "chitose",
        "display_name": "Chitose (Stella Sora)",
        "game": "Stella Sora",
        "source": "Yostar Official",
        "pmx_path": EXT_ROOT / r"extracted\stellasora_pack2\Asset_Package\Chitose\Chitose.pmx",
        "skip_mats": ["表情", "目影", "发影"],
        "face_dist_mult": 0.66,
        "face_z_off_mult": 0.135,
    },
    {
        "slug": "avywenna",
        "display_name": "Avywenna (Endfield)",
        "game": "Arknights: Endfield",
        "source": "OZ-Sys MediaFire",
        "pmx_path": EXT_ROOT / r"extracted\avywenna\Avywenna.pmx",
        "skip_mats": ["表情", "目影", "发影"],
        "face_dist_mult": 0.60,
        "face_z_off_mult": 0.175,
    },
    {
        "slug": "tololo",
        "display_name": "Tololo (GFL2)",
        "game": "Girls' Frontline 2",
        "source": "OZ-Sys MediaFire",
        "pmx_path": EXT_ROOT / r"extracted\tololo\Tololo - Default.pmx",
        "skip_mats": ["EyeShadow", "Emotion1", "Emotion2"],
        "face_dist_mult": 0.62,
        "face_z_off_mult": 0.115,
    },
]

SKIN_EXACT_RE = re.compile(
    r"(^skin$|^bodyskin$|^face$|^head$|^neck$|^mouth$|^tongue$|^lip$|^(面|脸|肌|皮肤|口|口腔|舌|齿|牙|口内|口舌|顔|首)$)",
    re.IGNORECASE,
)
HAIR_RE = re.compile(r"(hair|bang|前发|后发|刘海|发|髪)", re.IGNORECASE)
EYE_RE = re.compile(r"(eye|iris|sclera|brow|lash|目|眼|瞳|眉|睫|白目|目白|目影|目HL|高光|二重)", re.IGNORECASE)
DECAL_EXTRA_RE = re.compile(r"(eyeblend|eyes\+|半透|发影|目影|目hl|高光)", re.IGNORECASE)
OUTLINE_SKIP_EXTRA_RE = re.compile(r"(eye|iris|brow|lash|mouth|lip|tongue|teeth|目|眼|瞳|眉|睫|口|舌|齿|牙|高光|二重|影|半透|emotion|表情|武器|星星|星)", re.IGNORECASE)
OPAQUE_SAFE_RE = re.compile(
    r"(前发|后发|刘海|发|头饰|衣体|外套|袖|老虎|服1|服2|服|饰上|饰下|体上|体下|肌|皮肤|金属|面|脸|头|白目|目|瞳|眼白|眼|口|口腔|口内|口舌|舌|牙|齿|BodySkin|Clothing|Socks|Face|EyeWhite|Eyes$|Hair|Weapon|武器|星星|星)",
    re.IGNORECASE,
)


def prepare_texture(slug: str, src_path: Path) -> Path:
    """Convert non-PNG or >2048px textures into a PNG cache under D:\\Github\\output."""
    if PILImage is None:
        return src_path
    ext = src_path.suffix.lower()
    needs_convert = ext in (".tga", ".bmp", ".dds", ".tif", ".tiff")
    try:
        with PILImage.open(src_path) as im:
            w, h = im.size
            needs_resize = max(w, h) > MAX_TEX_DIM
            if not needs_convert and not needs_resize:
                return src_path
            cache_dir = TEX_CACHE / slug
            cache_dir.mkdir(parents=True, exist_ok=True)
            dst = cache_dir / (src_path.stem + ".png")
            if not dst.is_file() or dst.stat().st_mtime < src_path.stat().st_mtime:
                out = im.convert("RGBA") if im.mode in ("RGBA", "LA", "P") else im.convert("RGB")
                if needs_resize:
                    scale = MAX_TEX_DIM / float(max(w, h))
                    nw = max(1, int(round(w * scale)))
                    nh = max(1, int(round(h * scale)))
                    out = out.resize((nw, nh), PILImage.LANCZOS)
                out.save(dst, format="PNG", optimize=True)
            return dst
    except Exception as exc:
        print(f"  WARN prepare_texture failed for {src_path}: {exc}")
        return src_path


def should_use_alpha_ext(orig_name: str, img, diffuse_alpha: float) -> bool:
    if diffuse_alpha < 0.99:
        return True
    if DECAL_EXTRA_RE.search(orig_name) and rm.image_has_true_cutout(img):
        return True
    if rm.DECAL_ALPHA_RE.search(orig_name):
        return img is None or rm.image_has_true_cutout(img) or diffuse_alpha < 0.99
    if OPAQUE_SAFE_RE.search(orig_name) or rm.OPAQUE_OVERRIDE_RE.search(orig_name):
        return False
    return rm.image_has_true_cutout(img)


def classify_role(orig_name: str, is_skin: bool, used_alpha: bool) -> str:
    if is_skin:
        return "skin"
    if EYE_RE.search(orig_name):
        return "eye"
    if HAIR_RE.search(orig_name):
        return "hair"
    if used_alpha:
        return "decal"
    return "opaque"


def verify_front_facing(created: list, mat_roles: dict) -> bool:
    """In Blender Z-up, front-facing means face/eye vertices have smaller Y than head center."""
    face_ys = []
    head_ys = []
    all_zs = [(o.matrix_world @ v.co).z for o in created for v in o.data.vertices]
    z_top = max(all_zs)
    z_head_lo = z_top - 0.38 * (z_top - min(all_zs))
    for o in created:
        info = mat_roles.get(o.name, {})
        for v in o.data.vertices:
            wp = o.matrix_world @ v.co
            if wp.z >= z_head_lo:
                head_ys.append(wp.y)
            if info.get("is_face") or info.get("is_eye"):
                face_ys.append(wp.y)
    if not face_ys or not head_ys:
        return False
    mean_face_y = sum(face_ys) / len(face_ys)
    mean_head_y = sum(head_ys) / len(head_ys)
    print(f"  facing check: face_y={mean_face_y:.4f} head_y={mean_head_y:.4f}")
    return mean_face_y > mean_head_y


def export_one(rec: dict, out_root: Path, lighting: dict, shader_defaults: dict) -> dict:
    slug = rec["slug"]
    pmx_path = Path(rec["pmx_path"])
    skip_set = {s.strip().lower() for s in rec.get("skip_mats", [])}
    asset_dir = out_root / "assets" / slug
    asset_dir.mkdir(parents=True, exist_ok=True)
    print(f"\n=== EXTERNAL {slug} ({rec['game']}): {pmx_path.name} ===")

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    pmx = rt.parse_pmx(pmx_path)
    img_cache = {}
    created = []
    mat_entries = []
    mat_roles = {}

    for mi, m in enumerate(pmx["materials"]):
        orig_name = (m["name_jp"] or m["name_en"] or f"mat_{mi}").strip()
        if m["tri_count"] <= 0:
            continue
        if m["diffuse"][3] <= 0.01:
            print(f"  SKIP zero-alpha mat: M{mi:02d} {orig_name}")
            continue
        if orig_name.lower() in skip_set or (m["name_en"] or "").strip().lower() in skip_set:
            print(f"  SKIP configured overlay: M{mi:02d} {orig_name}")
            continue

        ti = m["tex_idx"]
        img = None
        missing_tex = False
        if 0 <= ti < len(pmx["resolved_textures"]):
            _raw_t, rp, _status = pmx["resolved_textures"][ti]
            if rp is not None and rp.stem.lower().startswith("spa"):
                print(f"  SKIP sphere-map overlay shell: M{mi:02d} {orig_name} ({rp.name})")
                continue
            if rp is not None:
                rp_use = prepare_texture(slug, rp)
                try:
                    img = rt.load_image_cached(rp_use, img_cache)
                    try:
                        img.colorspace_settings.name = "sRGB"
                    except Exception:
                        pass
                except Exception as exc:
                    print(f"  WARN image load failed M{mi:02d} {orig_name} ({rp_use}): {exc}")
                    missing_tex = True
            else:
                missing_tex = True
        else:
            missing_tex = False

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

        ascii_mat = ecg.sanitize_mat_name(mi, orig_name)
        obj_name = f"{slug}_{mi:02d}"
        me = bpy.data.meshes.new(obj_name)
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

        obj = bpy.data.objects.new(obj_name, me)
        scene.collection.objects.link(obj)
        created.append(obj)

        used_alpha = should_use_alpha_ext(orig_name, img, float(m["diffuse"][3]))
        is_cutout = used_alpha and float(m["diffuse"][3]) >= 0.99 and ecg.image_is_binary_cutout(img)
        double_sided = bool(m["double_sided"])
        is_skin = bool(SKIN_EXACT_RE.search(orig_name))
        is_face = orig_name in ("面", "脸", "Face", "顔") or "face" in orig_name.lower()
        is_eye = bool(EYE_RE.search(orig_name))
        has_outline = (
            (not used_alpha)
            and bool(m["has_edge"])
            and float(m["edge_size"]) > 0.0
            and not bool(rm.OUTLINE_SKIP_RE.search(orig_name))
            and not bool(OUTLINE_SKIP_EXTRA_RE.search(orig_name))
        )
        mat_roles[obj_name] = {"is_face": is_face, "is_eye": is_eye, "orig_name": orig_name}

        mat = ecg.make_clean_principled(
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
            "role": classify_role(orig_name, is_skin, used_alpha),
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
    root_empty = bpy.data.objects.get("NormRoot")
    if verify_front_facing(created, mat_roles) and root_empty is not None:
        print("  ROTATING 180° around Z to face -Y (Godot +Z)")
        root_empty.rotation_euler = (0.0, 0.0, math.pi)
        bpy.context.view_layer.update()
        bmin_r, bmax_r = rt.compute_world_bbox(created)
        root_empty.location = (
            root_empty.location.x - 0.5 * (bmin_r.x + bmax_r.x),
            root_empty.location.y - 0.5 * (bmin_r.y + bmax_r.y),
            root_empty.location.z - bmin_r.z,
        )
        bpy.context.view_layer.update()

    bmin, bmax = rt.compute_world_bbox(created)

    # Print face bbox for framing inspection
    face_objs = [o for o in created if mat_roles.get(o.name, {}).get("is_face") or mat_roles.get(o.name, {}).get("is_eye")]
    if face_objs:
        fmin, fmax = rt.compute_world_bbox(face_objs)
        fc_z = 0.5 * (fmin.z + fmax.z)
        h_tot = max(1e-4, bmax.z - bmin.z)
        auto_z_off = (bmax.z - fc_z) / h_tot
        print(f"  face_z=[{fmin.z:.3f},{fmax.z:.3f}] body_z=[{bmin.z:.3f},{bmax.z:.3f}] auto_face_z_off_mult={auto_z_off:.4f}")
    else:
        auto_z_off = rec["face_z_off_mult"]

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

    # Re-import verify
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(dst_glb))
    g_meshes = ecg.compute_real_meshes(bpy.context.scene)
    gmin, gmax = rt.compute_world_bbox(g_meshes)
    gverts, gtris = ecg.mesh_stats(g_meshes)
    bdiff = max(abs(gmin[i] - bmin[i]) for i in range(3)) + max(abs(gmax[i] - bmax[i]) for i in range(3))
    glb_bytes = dst_glb.stat().st_size
    print(f"  reimport h={gmax.z - gmin.z:.4f} verts={gverts} tris={gtris} glb_mb={glb_bytes/1048576:.2f} bdiff={bdiff:.5f}")
    if bdiff >= 0.002:
        raise RuntimeError(f"bbox diff too large for {slug}: {bdiff}")

    manifest = {
        "slug": slug,
        "display_name": rec["display_name"],
        "collection": "external_mmd",
        "game": rec["game"],
        "source": rec["source"],
        "lighting": lighting,
        "shader_defaults": shader_defaults,
        "materials": mat_entries,
    }
    (asset_dir / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")

    # Frame face camera around actual face center (adjusted slightly upward for balanced head framing)
    face_z_mult = max(0.08, min(0.28, auto_z_off))
    face_dist_mult = rec.get("face_dist_mult", 0.62)
    shots = ecg.build_shots_from_bbox(bmin, bmax, face_dist_mult, face_z_mult, 0.95, 1.70, 0.54)
    # Center face shot tightly on face bbox X/Z when weapon/ears widen bbox
    if face_objs:
        f_h = max(0.18, fmax.z - fmin.z)
        H = max(0.1, bmax.z - bmin.z)
        fx = 0.5 * (fmin.x + fmax.x)
        fy = 0.5 * (fmin.y + fmax.y)
        fz = 0.5 * (fmin.z + fmax.z)
        dist = max(f_h * 2.8, H * 0.42)
        fpos = (fx + dist * 0.06, fmin.y - dist, fz)
        ftgt = (fx, fy, fz)
        shots["face"] = {
            "width": 900,
            "height": 900,
            "lens_mm": 85.0,
            "fov_v_deg": ecg.blender_auto_fov_v_deg(85.0, 900, 900),
            "cam_pos": ecg.b2g_pos(fpos),
            "cam_target": ecg.b2g_pos(ftgt),
            "blender_pos": [round(x, 5) for x in fpos],
            "blender_target": [round(x, 5) for x in ftgt],
        }

    return {
        "slug": slug,
        "display_name": rec["display_name"],
        "collection": "external_mmd",
        "game": rec["game"],
        "source": rec["source"],
        "glb_rel": f"assets/{slug}/{slug}.glb",
        "manifest_rel": f"assets/{slug}/manifest.json",
        "glb_bytes": glb_bytes,
        "verts": gverts,
        "tris": gtris,
        "material_count": len(mat_entries),
        "height_m": round(float(gmax.z - gmin.z), 4),
        "blend_glb_bbox_diff_m": round(float(bdiff), 5),
        "bmin_godot": ecg.b2g_pos(bmin),
        "bmax_godot": ecg.b2g_pos(bmax),
        "lighting": lighting,
        "shader_defaults": shader_defaults,
        "shots": shots,
    }


def main():
    argv = sys.argv
    idx = argv.index("--")
    out_root = Path(argv[idx + 1])

    key_rot = [52.0, 0.0, -32.0]
    fill_rot = [65.0, 0.0, 145.0]
    lighting = {
        "key_energy": 3.0,
        "key_color": [1.0, 0.98, 0.95],
        "key_rot_deg": key_rot,
        "key_dir_godot": ecg.sun_dir_to_light_godot(key_rot),
        "fill_energy": 0.65,
        "fill_color": [0.82, 0.88, 1.0],
        "fill_rot_deg": fill_rot,
        "fill_dir_godot": ecg.sun_dir_to_light_godot(fill_rot),
        "world_ambient_color": ecg.WORLD_AMBIENT_RGB,
        "world_ambient_strength": ecg.WORLD_AMBIENT_STRENGTH,
        "world_ambient_linear": ecg.WORLD_AMBIENT_LINEAR,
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

    only = set()
    if "--only" in argv[idx + 1 :]:
        oi = argv.index("--only")
        only = {s.strip() for s in argv[oi + 1].split(",") if s.strip()}

    new_entries = []
    for rec in EXTERNAL_MODELS:
        if only and rec["slug"] not in only:
            continue
        new_entries.append(export_one(rec, out_root, lighting, shader_defaults))

    spec_path = out_root / "shot_spec.json"
    spec = json.loads(spec_path.read_text(encoding="utf-8"))
    by_slug = {e["slug"]: e for e in new_entries}
    merged = [c for c in spec["characters"] if c["slug"] not in by_slug]
    # Preserve existing order, update any matching existing external entry in-place, append new
    updated = []
    seen = set()
    for c in spec["characters"]:
        if c["slug"] in by_slug:
            updated.append(by_slug[c["slug"]])
            seen.add(c["slug"])
        else:
            updated.append(c)
    for e in new_entries:
        if e["slug"] not in seen:
            updated.append(e)

    spec["characters"] = updated
    spec["character_count"] = len(updated)
    spec_path.write_text(json.dumps(spec, indent=2, ensure_ascii=False), encoding="utf-8")

    repo_manifest = SCRIPT_DIR.parent / "data" / "characters_manifest.json"
    repo_manifest.parent.mkdir(parents=True, exist_ok=True)
    repo_manifest.write_text(json.dumps(spec, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"\nIMPORT_EXTERNAL_DONE exported={len(new_entries)} total_chars={len(updated)} -> {spec_path}")


if __name__ == "__main__":
    main()
