"""Canonical Blender 4.3 EEVEE Next reference renderer from clean staged GLBs.

Renders all 10 cartoon characters from the exact same GLBs, manifests, lighting
(with KeySun and FillSun preserved for all 10), shadow-free inverted-hull outlines,
and camera specs used by Godot 4.7.2.
"""
import json
import math
import shutil
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector


def lookup_manifest_entry(by_name: dict, mat_name: str):
    if not mat_name:
        return None
    low = mat_name.lower()
    if low in by_name:
        return by_name[low]
    if "." in low:
        base = low.rsplit(".", 1)[0]
        if base in by_name:
            return by_name[base]
    for k, v in by_name.items():
        if low.startswith(k) and (len(low) == len(k) or low[len(k)] in ("_", ".")):
            return v
    return None


def make_outline_material(name: str, color_lin):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.use_backface_culling = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (float(color_lin[0]), float(color_lin[1]), float(color_lin[2]), 1.0)
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def extract_principled_base(mat):
    img = None
    col = (1.0, 1.0, 1.0, 1.0)
    if mat and mat.use_nodes and mat.node_tree:
        for n in mat.node_tree.nodes:
            if n.type == "BSDF_PRINCIPLED":
                bc = n.inputs.get("Base Color")
                if bc and bc.is_linked and bc.links[0].from_node.type == "TEX_IMAGE":
                    img = bc.links[0].from_node.image
                elif bc:
                    col = tuple(bc.default_value)
                break
    return img, col


def build_canonical_toon_mat(mat_name: str, base_img, base_col, shadow_img, emissive_img, clip_img, entry: dict, defaults: dict):
    mat = bpy.data.materials.new(mat_name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    if base_img is not None:
        try:
            base_img.colorspace_settings.name = "sRGB"
        except Exception:
            pass
        c_node = nt.nodes.new("ShaderNodeTexImage")
        c_node.image = base_img
        c_node.extension = "REPEAT"
        base_out = c_node.outputs["Color"]
        alpha_out = c_node.outputs["Alpha"]
    else:
        rgb = nt.nodes.new("ShaderNodeRGB")
        rgb.outputs[0].default_value = (float(base_col[0]), float(base_col[1]), float(base_col[2]), 1.0)
        base_out = rgb.outputs[0]
        alpha_out = None

    if shadow_img is not None:
        try:
            shadow_img.colorspace_settings.name = "sRGB"
        except Exception:
            pass
        s_node = nt.nodes.new("ShaderNodeTexImage")
        s_node.image = shadow_img
        s_node.extension = "REPEAT"
        sh_out = s_node.outputs["Color"]
    else:
        is_skin = bool(entry.get("is_skin", False))
        st = entry.get("shadow_tint") or defaults.get("shadow_tint_skin" if is_skin else "shadow_tint_other") or [0.74, 0.70, 0.81]
        sh_mul = nt.nodes.new("ShaderNodeMix")
        sh_mul.data_type = "RGBA"
        sh_mul.blend_type = "MULTIPLY"
        sh_mul.inputs["Factor"].default_value = 1.0
        sh_mul.inputs[7].default_value = (float(st[0]), float(st[1]), float(st[2]), 1.0)
        nt.links.new(base_out, sh_mul.inputs[6])
        sh_out = sh_mul.outputs[2]

    diff = nt.nodes.new("ShaderNodeBsdfDiffuse")
    diff.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    s2r = nt.nodes.new("ShaderNodeShaderToRGB")
    bw = nt.nodes.new("ShaderNodeRGBToBW")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "LINEAR"
    ramp.color_ramp.elements[0].position = float(defaults.get("ramp_lo", 0.44))
    ramp.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    ramp.color_ramp.elements[1].position = float(defaults.get("ramp_hi", 0.49))
    ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(diff.outputs["BSDF"], s2r.inputs["Shader"])
    nt.links.new(s2r.outputs["Color"], bw.inputs["Color"])
    nt.links.new(bw.outputs["Val"], ramp.inputs["Fac"])

    # Pure 0.18 clay lighting-only branch
    l_diff = nt.nodes.new("ShaderNodeBsdfDiffuse")
    l_diff.inputs["Color"].default_value = (0.18, 0.18, 0.18, 1.0)
    l_s2r = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(l_diff.outputs["BSDF"], l_s2r.inputs["Shader"])

    cel = nt.nodes.new("ShaderNodeMix")
    cel.data_type = "RGBA"
    cel.blend_type = "MIX"
    nt.links.new(ramp.outputs["Color"], cel.inputs[0])
    nt.links.new(sh_out, cel.inputs[6])
    nt.links.new(base_out, cel.inputs[7])
    cur = cel.outputs[2]

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = float(defaults.get("rim_blend", 0.35))
    rr = nt.nodes.new("ShaderNodeValToRGB")
    rr.color_ramp.interpolation = "LINEAR"
    rr.color_ramp.elements[0].position = float(defaults.get("rim_lo", 0.77))
    rr.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    rr.color_ramp.elements[1].position = float(defaults.get("rim_hi", 0.91))
    rr.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(lw.outputs["Facing"], rr.inputs["Fac"])

    # Neutral 0.65 cel+rim detail-lighting branch
    d_cel = nt.nodes.new("ShaderNodeMix")
    d_cel.data_type = "RGBA"
    d_cel.blend_type = "MIX"
    d_cel.inputs[6].default_value = (0.65 * 0.74, 0.65 * 0.70, 0.65 * 0.81, 1.0)
    d_cel.inputs[7].default_value = (0.65, 0.65, 0.65, 1.0)
    nt.links.new(ramp.outputs["Color"], d_cel.inputs[0])
    d_rim = nt.nodes.new("ShaderNodeMix")
    d_rim.data_type = "RGBA"
    d_rim.blend_type = "ADD"
    d_rim.inputs[0].default_value = float(defaults.get("rim_strength", 0.14))
    nt.links.new(d_cel.outputs[2], d_rim.inputs[6])
    nt.links.new(rr.outputs["Color"], d_rim.inputs[7])

    rim = nt.nodes.new("ShaderNodeMix")
    rim.data_type = "RGBA"
    rim.blend_type = "ADD"
    rim.inputs[0].default_value = float(defaults.get("rim_strength", 0.14))
    nt.links.new(cur, rim.inputs[6])
    nt.links.new(rr.outputs["Color"], rim.inputs[7])
    cur = rim.outputs[2]

    if emissive_img is not None:
        try:
            emissive_img.colorspace_settings.name = "sRGB"
        except Exception:
            pass
        e_node = nt.nodes.new("ShaderNodeTexImage")
        e_node.image = emissive_img
        e_add = nt.nodes.new("ShaderNodeMix")
        e_add.data_type = "RGBA"
        e_add.blend_type = "ADD"
        e_add.inputs[0].default_value = 0.85
        nt.links.new(cur, e_add.inputs[6])
        nt.links.new(e_node.outputs["Color"], e_add.inputs[7])
        cur = e_add.outputs[2]

    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(cur, em.inputs["Color"])

    use_alpha = bool(entry.get("use_alpha", False))
    double_sided = bool(entry.get("double_sided", defaults.get("double_sided_default", True)))
    diff_a = float(entry.get("diffuse_alpha", 1.0))

    if use_alpha and (clip_img is not None or alpha_out is not None):
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        msh = nt.nodes.new("ShaderNodeMixShader")
        is_scissor = str(entry.get("alpha_mode", "")).lower() == "scissor"
        if clip_img is not None:
            try:
                clip_img.colorspace_settings.name = "Non-Color"
            except Exception:
                pass
            cl_node = nt.nodes.new("ShaderNodeTexImage")
            cl_node.image = clip_img
            gt = nt.nodes.new("ShaderNodeMath")
            gt.operation = "GREATER_THAN"
            gt.inputs[1].default_value = float(entry.get("alpha_scissor", 0.45))
            nt.links.new(cl_node.outputs["Color"], gt.inputs[0])
            nt.links.new(gt.outputs["Value"], msh.inputs["Fac"])
        elif is_scissor and alpha_out is not None:
            gt = nt.nodes.new("ShaderNodeMath")
            gt.operation = "GREATER_THAN"
            gt.inputs[1].default_value = float(entry.get("alpha_scissor", 0.5))
            nt.links.new(alpha_out, gt.inputs[0])
            nt.links.new(gt.outputs["Value"], msh.inputs["Fac"])
        else:
            if abs(diff_a - 1.0) < 0.01:
                nt.links.new(alpha_out, msh.inputs["Fac"])
            else:
                mul_a = nt.nodes.new("ShaderNodeMath")
                mul_a.operation = "MULTIPLY"
                mul_a.inputs[1].default_value = diff_a
                nt.links.new(alpha_out, mul_a.inputs[0])
                nt.links.new(mul_a.outputs["Value"], msh.inputs["Fac"])
        nt.links.new(tr.outputs["BSDF"], msh.inputs[1])
        nt.links.new(em.outputs["Emission"], msh.inputs[2])
        nt.links.new(msh.outputs["Shader"], out.inputs["Surface"])
        if hasattr(mat, "surface_render_method"):
            mat.surface_render_method = "DITHERED"
        mat.use_backface_culling = not double_sided
    else:
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
        mat.use_backface_culling = not double_sided
    mode_sockets = {
        "albedo": base_out,
        "lighting": l_s2r.outputs["Color"],
        "detail": d_rim.outputs[2],
        "lit": cur,
    }
    return mat, em, mode_sockets


def make_studio_world(name: str, wc, env_strength: float, cam_strength: float):
    world = bpy.data.worlds.new(name)
    world.use_nodes = True
    nt = world.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputWorld")
    lp = nt.nodes.new("ShaderNodeLightPath")
    bg_env = nt.nodes.new("ShaderNodeBackground")
    bg_env.inputs["Color"].default_value = (float(wc[0]), float(wc[1]), float(wc[2]), 1.0)
    bg_env.inputs["Strength"].default_value = float(env_strength)
    bg_cam = nt.nodes.new("ShaderNodeBackground")
    bg_cam.inputs["Color"].default_value = (float(wc[0]), float(wc[1]), float(wc[2]), 1.0)
    bg_cam.inputs["Strength"].default_value = float(cam_strength)
    mix_sh = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lp.outputs["Is Camera Ray"], mix_sh.inputs["Fac"])
    nt.links.new(bg_env.outputs["Background"], mix_sh.inputs[1])
    nt.links.new(bg_cam.outputs["Background"], mix_sh.inputs[2])
    nt.links.new(mix_sh.outputs["Shader"], out.inputs["Surface"])
    return world


def setup_scene(scene, lighting: dict):
    scene.render.engine = "BLENDER_EEVEE_NEXT"
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.eevee.taa_render_samples = 24
    scene.render.image_settings.file_format = "PNG"

    wc = lighting.get("world_ambient_color", [0.16, 0.19, 0.24])
    ws = float(lighting.get("world_ambient_strength", 0.65))
    world_sky_on = make_studio_world("StudioWorld_SkyOn", wc, ws, ws)
    world_sky_off = make_studio_world("StudioWorld_SkyOff", wc, 0.0, ws)
    scene.world = world_sky_on

    key_data = bpy.data.lights.new("KeySun", type="SUN")
    key_data.energy = float(lighting.get("key_energy", 3.0))
    kc = lighting.get("key_color", [1.0, 0.98, 0.95])
    key_data.color = (float(kc[0]), float(kc[1]), float(kc[2]))
    key_obj = bpy.data.objects.new("KeySun", key_data)
    scene.collection.objects.link(key_obj)
    kr = lighting.get("key_rot_deg", [52.0, 0.0, -32.0])
    key_obj.rotation_euler = (math.radians(kr[0]), math.radians(kr[1]), math.radians(kr[2]))

    fill_data = bpy.data.lights.new("FillSun", type="SUN")
    fill_data.energy = float(lighting.get("fill_energy", 0.65))
    fc = lighting.get("fill_color", [0.82, 0.88, 1.0])
    fill_data.color = (float(fc[0]), float(fc[1]), float(fc[2]))
    fill_data.use_shadow = False
    fill_obj = bpy.data.objects.new("FillSun", fill_data)
    scene.collection.objects.link(fill_obj)
    fr = lighting.get("fill_rot_deg", [65.0, 0.0, 145.0])
    fill_obj.rotation_euler = (math.radians(fr[0]), math.radians(fr[1]), math.radians(fr[2]))
    return world_sky_on, world_sky_off, key_data, fill_data


def set_view_mode(mat_records: list, outline_objs: list, mode: str):
    for mat, em_node, mode_sockets in mat_records:
        nt = mat.node_tree
        for lnk in list(em_node.inputs["Color"].links):
            nt.links.remove(lnk)
        nt.links.new(mode_sockets[mode], em_node.inputs["Color"])
    hide_out = mode in ("albedo", "lighting")
    for obj in outline_objs:
        obj.hide_render = hide_out


def render_character(out_root: Path, c_spec: dict, ref_dir: Path, matrix_mode: bool = False):
    slug = c_spec["slug"]
    glb_path = out_root / c_spec["glb_rel"]
    manifest_path = out_root / c_spec["manifest_rel"]
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    lighting = manifest["lighting"]
    defaults = manifest["shader_defaults"]
    base_dir = manifest_path.parent
    base_key_energy = float(lighting.get("key_energy", 3.0))
    base_fill_energy = float(lighting.get("fill_energy", 0.65))

    by_name = {}
    for m in manifest.get("materials", []):
        by_name[m["name"].lower()] = m
        on = m.get("orig_name", "")
        if on and on.lower() not in by_name:
            by_name[on.lower()] = m

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    bpy.ops.import_scene.gltf(filepath=str(glb_path))

    # Remove any embedded lights/cameras BEFORE creating canonical studio lights
    for o in list(scene.objects):
        if o.type in ("CAMERA", "LIGHT"):
            bpy.data.objects.remove(o, do_unlink=True)

    world_sky_on, world_sky_off, key_data, fill_data = setup_scene(scene, lighting)

    ne = bpy.data.collections.get("glTF_not_exported")
    ne_objs = set(ne.objects) if ne else set()
    arms = [o for o in scene.objects if o.type == "ARMATURE"]
    bone_shapes = {pb.custom_shape for a in arms for pb in a.pose.bones if pb.custom_shape}
    meshes = [o for o in scene.objects if o.type == "MESH" and o not in ne_objs and o not in bone_shapes and o.name != "Icosphere"]

    ext_img_cache = {}

    def load_ext(rel):
        if not rel:
            return None
        p = base_dir / rel
        if not p.is_file():
            return None
        key = str(p).lower()
        if key not in ext_img_cache:
            ext_img_cache[key] = bpy.data.images.load(str(p), check_existing=False)
        return ext_img_cache[key]

    outline_mat = make_outline_material("CanonicalOutline", defaults.get("outline_color", [0.09, 0.06, 0.08]))
    mat_cache = {}
    mat_records = []
    outline_slot_map = {}

    for o in meshes:
        keep_outline_idxs = set()
        for si, slot in enumerate(o.material_slots):
            orig_m = slot.material
            if orig_m is None:
                continue
            orig_name = orig_m.name
            if orig_name in mat_cache:
                new_m, has_out = mat_cache[orig_name]
            else:
                entry = lookup_manifest_entry(by_name, orig_name) or {}
                b_img, b_col = extract_principled_base(orig_m)
                s_img = load_ext(entry.get("shadow_tex"))
                e_img = load_ext(entry.get("emissive_tex"))
                cl_img = load_ext(entry.get("clip_tex"))
                new_m, em_node, mode_sockets = build_canonical_toon_mat(
                    f"{orig_name}_ref", b_img, b_col, s_img, e_img, cl_img, entry, defaults
                )
                has_out = bool(entry.get("has_outline", False)) and not bool(entry.get("use_alpha", False))
                mat_cache[orig_name] = (new_m, has_out)
                mat_records.append((new_m, em_node, mode_sockets))
            slot.material = new_m
            if has_out:
                keep_outline_idxs.add(si)
        if keep_outline_idxs:
            outline_slot_map[o] = keep_outline_idxs

    # Build shadow-free inverted-hull outlines matching mmd_outline.gdshader
    outline_objs = []
    ow = float(defaults.get("outline_width_m", 0.0018))
    if ow > 0.0:
        for o, keep_idxs in outline_slot_map.items():
            dup = o.copy()
            dup.data = o.data.copy()
            dup.name = f"{o.name}_Outline"
            scene.collection.objects.link(dup)
            if o.parent is not None:
                dup.parent = o.parent
                dup.matrix_parent_inverse = o.matrix_parent_inverse.copy()
            w_scale = max(1e-4, abs(o.matrix_world.to_scale().z))
            local_off = ow / w_scale
            bm = bmesh.new()
            bm.from_mesh(dup.data)
            to_del = [f for f in bm.faces if f.material_index not in keep_idxs]
            if to_del:
                bmesh.ops.delete(bm, geom=to_del, context="FACES")
            loose_vs = [v for v in bm.verts if not v.link_faces]
            if loose_vs:
                bmesh.ops.delete(bm, geom=loose_vs, context="VERTS")
            if len(bm.verts) > 0:
                bm.normal_update()
                for v in bm.verts:
                    if v.normal.length > 1e-6:
                        v.co += v.normal.normalized() * local_off
                bmesh.ops.reverse_faces(bm, faces=bm.faces)
                for f in bm.faces:
                    f.material_index = 0
                bm.to_mesh(dup.data)
                bm.free()
                dup.data.materials.clear()
                dup.data.materials.append(outline_mat)
                dup.visible_shadow = False
                dup.data.update()
                outline_objs.append(dup)
            else:
                bm.free()
                bpy.data.objects.remove(dup, do_unlink=True)

    cam_d = bpy.data.cameras.new("RefCam")
    cam_o = bpy.data.objects.new("RefCam", cam_d)
    scene.collection.objects.link(cam_o)
    scene.camera = cam_o

    def render_views(dest_dir: Path, samples: int):
        dest_dir.mkdir(parents=True, exist_ok=True)
        scene.eevee.taa_render_samples = samples
        for vname in ("front", "face", "back"):
            shot = c_spec["shots"][vname]
            cam_d.lens = float(shot["lens_mm"])
            if "blender_pos" in shot:
                loc = Vector(shot["blender_pos"])
            else:
                cp = shot["cam_pos"]
                loc = Vector((cp[0], -cp[2], cp[1]))
            if "blender_target" in shot:
                tgt = Vector(shot["blender_target"])
            else:
                ct = shot["cam_target"]
                tgt = Vector((ct[0], -ct[2], ct[1]))
            cam_o.location = loc
            cam_o.rotation_euler = (tgt - loc).to_track_quat("-Z", "Y").to_euler()
            scene.render.resolution_x = int(shot["width"])
            scene.render.resolution_y = int(shot["height"])
            scene.render.filepath = str(dest_dir / f"{slug}_{vname}.png")
            bpy.ops.render.render(write_still=True)

    if not matrix_mode:
        set_view_mode(mat_records, outline_objs, "lit")
        render_views(ref_dir, 24)
        print(f"RENDERED_REF {slug} (3 views)")
        return

    cap_root = out_root / "captures" / "blender"
    # 1) Albedo Only (Standard, k1_s1, outline hidden)
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    key_data.energy = base_key_energy
    fill_data.energy = base_fill_energy
    scene.world = world_sky_on
    set_view_mode(mat_records, outline_objs, "albedo")
    render_views(cap_root / "raw" / "albedo", 16)

    # 2) Raw (Standard) 4 lighting combos x 3 lit/clay modes = 36 shots
    for combo, key_on, sky_on in (
        ("k1_s1", True, True),
        ("k1_s0", True, False),
        ("k0_s1", False, True),
        ("k0_s0", False, False),
    ):
        key_data.energy = base_key_energy if key_on else 0.0
        fill_data.energy = base_fill_energy if key_on else 0.0
        scene.world = world_sky_on if sky_on else world_sky_off
        bpy.context.view_layer.update()
        scene.view_settings.view_transform = "Standard"
        scene.view_settings.look = "None"
        for mode, samples in (("lighting", 16), ("detail", 16), ("lit", 24)):
            set_view_mode(mat_records, outline_objs, mode)
            render_views(cap_root / "raw" / combo / mode, samples)

    # Sync legacy blender_ref/
    ref_dir.mkdir(parents=True, exist_ok=True)
    for vname in ("front", "face", "back"):
        src = cap_root / "raw" / "k1_s1" / "lit" / f"{slug}_{vname}.png"
        if src.is_file():
            shutil.copy2(src, ref_dir / f"{slug}_{vname}.png")

    # 3) AgX (k1_s1) x 3 modes = 9 shots
    key_data.energy = base_key_energy
    fill_data.energy = base_fill_energy
    scene.world = world_sky_on
    bpy.context.view_layer.update()
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "None"
    for mode, samples in (("lighting", 16), ("detail", 16), ("lit", 24)):
        set_view_mode(mat_records, outline_objs, mode)
        render_views(cap_root / "agx" / "k1_s1" / mode, samples)

    print(f"RENDERED_MATRIX {slug} (48 views)")


def main():
    argv = sys.argv
    idx = argv.index("--")
    rest = argv[idx + 1:]
    out_root = Path(rest[0])
    matrix_mode = False
    only = ""
    i = 1
    while i < len(rest):
        tok = rest[i]
        if tok == "--matrix":
            matrix_mode = True
            i += 1
        elif tok == "--only" and i + 1 < len(rest):
            only = rest[i + 1]
            i += 2
        elif not tok.startswith("--") and not only:
            only = tok
            i += 1
        else:
            i += 1
    spec = json.loads((out_root / "shot_spec.json").read_text(encoding="utf-8"))
    ref_dir = out_root / "blender_ref"
    ref_dir.mkdir(parents=True, exist_ok=True)
    count = 0
    for c_spec in spec["characters"]:
        if only and c_spec["slug"] != only:
            continue
        render_character(out_root, c_spec, ref_dir, matrix_mode=matrix_mode)
        count += 1
    print(f"CANONICAL_BLENDER_REF_DONE matrix={matrix_mode} chars={count}")


if __name__ == "__main__":
    main()
