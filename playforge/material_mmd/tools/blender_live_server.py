"""Persistent Blender 4.3 EEVEE Next live render HTTP server.

Uses a ThreadingHTTPServer so /health always responds immediately (<1 ms),
while /render requests execute strictly on Blender's main thread via a queue.
Active character scene stays cached in memory for ~250-400 ms updates.
"""
import json
import math
import os
import queue
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import render_blender_ref as ref  # noqa: E402


LOOK_PRESETS = {
    "auto": None,
    "agx_punchy": ("AgX", "AgX - Punchy"),
    "agx_high": ("AgX", "AgX - High Contrast"),
    "agx_low": ("AgX", "AgX - Low Contrast"),
    "pbr_neutral": ("Khronos PBR Neutral", "None"),
    "filmic": ("Filmic", "None"),
    "false_color": ("False Color", "None"),
}


def clampf(val: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, val))


def srgb_to_linear(c: float) -> float:
    c = clampf(c, 0.0, 1.0)
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def parse_hex_linear(hex_str: str, fallback):
    s = (hex_str or "").strip().lstrip("#")
    if len(s) != 6:
        return list(fallback)
    try:
        r = int(s[0:2], 16) / 255.0
        g = int(s[2:4], 16) / 255.0
        b = int(s[4:6], 16) / 255.0
        return [srgb_to_linear(r), srgb_to_linear(g), srgb_to_linear(b)]
    except ValueError:
        return list(fallback)


def key_temp_tint(t: float):
    t = clampf(t, -1.0, 1.0)
    if t >= 0.0:
        return (1.0, 1.0 - 0.22 * t, 1.0 - 0.48 * t)
    return (1.0 + 0.40 * t, 1.0 + 0.14 * t, 1.0)


def rotate_godot_dir_to_blender_euler(base_dir_godot, yaw_deg: float, pitch_deg: float):
    # Match mmd_studio_viewer.gd rotation in Godot Y-up space, then map back to Blender Z-up.
    g_up = Vector((0.0, 1.0, 0.0))
    d = Vector(base_dir_godot).normalized()
    d = Matrix.Rotation(math.radians(yaw_deg), 3, g_up) @ d
    if abs(pitch_deg) > 0.01:
        right = g_up.cross(d)
        if right.length_squared > 1e-4:
            d = Matrix.Rotation(math.radians(pitch_deg), 3, right.normalized()) @ d
    d.y = clampf(d.y, -0.95, 0.95)
    d.normalize()
    # Inverse of export_cartoon_glbs.py: lg = (lb.x, lb.z, -lb.y) => lb = (lg.x, -lg.z, lg.y)
    d_b = Vector((d.x, -d.z, d.y)).normalized()
    up_axis = "Y" if abs(d_b.y) < 0.98 else "X"
    return (-d_b).to_track_quat("-Z", up_axis).to_euler()


def parse_args():
    argv = sys.argv
    rest = argv[argv.index("--") + 1:] if "--" in argv else []
    port = 18522
    assets_root = os.environ.get("MMD_ASSETS_ROOT", r"D:\Github\output\godot-material-mmd")
    warm_slug = "furina"
    i = 0
    while i < len(rest):
        tok = rest[i]
        if tok == "--port" and i + 1 < len(rest):
            port = int(rest[i + 1])
            i += 2
        elif tok == "--assets-root" and i + 1 < len(rest):
            assets_root = rest[i + 1]
            i += 2
        elif tok == "--warm" and i + 1 < len(rest):
            warm_slug = rest[i + 1]
            i += 2
        else:
            i += 1
    return port, Path(assets_root), warm_slug


class LiveBlenderState:
    def __init__(self, assets_root: Path):
        self.assets_root = assets_root
        spec_path = assets_root / "shot_spec.json"
        self.spec = json.loads(spec_path.read_text(encoding="utf-8"))
        self.chars_by_slug = {c["slug"]: c for c in self.spec.get("characters", [])}
        self.loaded_slug = ""
        self.render_count = 0

        self.c_spec = None
        self.lighting = {}
        self.defaults = {}
        self.base_key_energy = 3.0
        self.base_fill_energy = 0.65
        self.base_key_color = [1.0, 0.98, 0.95]
        self.base_world_strength = 0.65
        self.base_ramp_lo = 0.44
        self.base_ramp_hi = 0.49
        self.base_rim_strength = 0.14
        self.base_outline_color = [0.09, 0.06, 0.08]
        self.world_sky_on = None
        self.world_sky_off = None
        self.world_bg_env = None
        self.key_data = None
        self.fill_data = None
        self.key_obj = None
        self.fill_obj = None
        self.outline_em_node = None
        self.mat_records = []
        self.mat_tune_records = []
        self.uv_check_records = []
        self.outline_objs = []
        self.outline_mesh_records = []
        self.current_outline_scale = 1.0
        self.cam_d = None
        self.cam_o = None

        self.tmp_dir = Path(tempfile.gettempdir())
        self._tmp_seq = 0

    def load_character(self, slug: str) -> None:
        if slug not in self.chars_by_slug:
            raise KeyError(f"Unknown character: {slug}")
        c_spec = self.chars_by_slug[slug]
        glb_path = self.assets_root / c_spec["glb_rel"]
        manifest_path = self.assets_root / c_spec["manifest_rel"]
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        lighting = manifest["lighting"]
        defaults = manifest["shader_defaults"]
        base_dir = manifest_path.parent

        by_name = {}
        for m in manifest.get("materials", []):
            by_name[m["name"].lower()] = m
            on = m.get("orig_name", "")
            if on and on.lower() not in by_name:
                by_name[on.lower()] = m

        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        bpy.ops.import_scene.gltf(filepath=str(glb_path))

        for o in list(scene.objects):
            if o.type in ("CAMERA", "LIGHT"):
                bpy.data.objects.remove(o, do_unlink=True)

        world_sky_on, world_sky_off, key_data, fill_data = ref.setup_scene(scene, lighting)
        key_obj = bpy.data.objects["KeySun"]
        fill_obj = bpy.data.objects["FillSun"]

        # Cache ambient-ray Background node inside StudioWorld_SkyOn (leaving camera ray background constant)
        world_bg_env = None
        if world_sky_on and world_sky_on.use_nodes and world_sky_on.node_tree:
            for n in world_sky_on.node_tree.nodes:
                if n.type == "MIX_SHADER" and n.inputs[1].is_linked:
                    src = n.inputs[1].links[0].from_node
                    if src.type == "BACKGROUND":
                        world_bg_env = src
                        break

        ne = bpy.data.collections.get("glTF_not_exported")
        ne_objs = set(ne.objects) if ne else set()
        arms = [o for o in scene.objects if o.type == "ARMATURE"]
        bone_shapes = {pb.custom_shape for a in arms for pb in a.pose.bones if pb.custom_shape}
        meshes = [
            o for o in scene.objects
            if o.type == "MESH" and o not in ne_objs and o not in bone_shapes and o.name != "Icosphere"
        ]

        ext_img_cache = {}

        def load_ext(rel):
            if not rel:
                return None
            p = base_dir / rel
            if not p.is_file():
                return None
            k = str(p).lower()
            if k not in ext_img_cache:
                ext_img_cache[k] = bpy.data.images.load(str(p), check_existing=False)
            return ext_img_cache[k]

        base_outline_color = [float(x) for x in defaults.get("outline_color", [0.09, 0.06, 0.08])]
        outline_mat = ref.make_outline_material("CanonicalOutline", base_outline_color)
        outline_em_node = None
        if outline_mat.use_nodes and outline_mat.node_tree:
            for n in outline_mat.node_tree.nodes:
                if n.type == "EMISSION":
                    outline_em_node = n
                    break

        mat_cache = {}
        mat_records = []
        mat_tune_records = []
        uv_check_records = []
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
                    entry = ref.lookup_manifest_entry(by_name, orig_name) or {}
                    b_img, b_col = ref.extract_principled_base(orig_m)
                    new_m, em_node, mode_sockets = ref.build_canonical_toon_mat(
                        f"{orig_name}_ref",
                        b_img,
                        b_col,
                        load_ext(entry.get("shadow_tex")),
                        load_ext(entry.get("emissive_tex")),
                        load_ext(entry.get("clip_tex")),
                        entry,
                        defaults,
                    )
                    has_out = bool(entry.get("has_outline", False)) and not bool(entry.get("use_alpha", False))
                    # Splice UV Texel Checker Mix node right after base_out (inactive at Factor=0.0)
                    nt = new_m.node_tree
                    base_sock = mode_sockets.get("albedo")
                    if base_sock is not None:
                        tc = nt.nodes.new("ShaderNodeTexCoord")
                        chk = nt.nodes.new("ShaderNodeTexChecker")
                        chk.inputs["Scale"].default_value = 24.0
                        chk.inputs["Color1"].default_value = (0.14, 0.14, 0.14, 1.0)
                        chk.inputs["Color2"].default_value = (0.20, 0.72, 0.56, 1.0)
                        nt.links.new(tc.outputs["UV"], chk.inputs["Vector"])
                        uv_mix = nt.nodes.new("ShaderNodeMix")
                        uv_mix.data_type = "RGBA"
                        uv_mix.blend_type = "MIX"
                        uv_mix.inputs[0].default_value = 0.0
                        existing_links = [lnk for lnk in list(nt.links) if lnk.from_socket == base_sock]
                        nt.links.new(base_sock, uv_mix.inputs[6])
                        nt.links.new(chk.outputs["Color"], uv_mix.inputs[7])
                        for lnk in existing_links:
                            to_sock = lnk.to_socket
                            nt.links.remove(lnk)
                            nt.links.new(uv_mix.outputs[2], to_sock)
                        mode_sockets["albedo"] = uv_mix.outputs[2]
                        uv_check_records.append((uv_mix, chk))
                    mat_cache[orig_name] = (new_m, has_out)
                    mat_records.append((new_m, em_node, mode_sockets))

                    ramp_node = None
                    rim_nodes = []
                    for n in new_m.node_tree.nodes:
                        if n.type == "VALTORGB" and n.inputs["Fac"].is_linked:
                            src_t = n.inputs["Fac"].links[0].from_node.type
                            if src_t == "RGBTOBW":
                                ramp_node = n
                        elif n.type == "MIX" and n.blend_type == "ADD" and len(n.inputs) > 7 and n.inputs[7].is_linked:
                            r_src = n.inputs[7].links[0].from_node
                            if r_src.type == "VALTORGB" and r_src.inputs["Fac"].is_linked:
                                if r_src.inputs["Fac"].links[0].from_node.type == "LAYER_WEIGHT":
                                    rim_nodes.append(n)
                    mat_tune_records.append((ramp_node, rim_nodes))

                slot.material = new_m
                if has_out:
                    keep_outline_idxs.add(si)
            if keep_outline_idxs:
                outline_slot_map[o] = keep_outline_idxs

        outline_objs = []
        outline_mesh_records = []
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
                    bm.verts.ensure_lookup_table()
                    orig_cos = np.array([v.co[:] for v in bm.verts], dtype=np.float32)
                    norm_step = np.array(
                        [(v.normal.normalized() * local_off)[:] if v.normal.length > 1e-6 else (0.0, 0.0, 0.0) for v in bm.verts],
                        dtype=np.float32,
                    )
                    init_cos = orig_cos + norm_step
                    for i, v in enumerate(bm.verts):
                        v.co = (float(init_cos[i, 0]), float(init_cos[i, 1]), float(init_cos[i, 2]))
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
                    if len(dup.data.vertices) == orig_cos.shape[0]:
                        outline_mesh_records.append((dup, orig_cos, norm_step))
                else:
                    bm.free()
                    bpy.data.objects.remove(dup, do_unlink=True)

        cam_d = bpy.data.cameras.new("RefCam")
        cam_o = bpy.data.objects.new("RefCam", cam_d)
        scene.collection.objects.link(cam_o)
        scene.camera = cam_o

        self.c_spec = c_spec
        self.lighting = lighting
        self.defaults = defaults
        self.base_key_energy = float(lighting.get("key_energy", 3.0))
        self.base_fill_energy = float(lighting.get("fill_energy", 0.65))
        self.base_key_color = [float(x) for x in lighting.get("key_color", [1.0, 0.98, 0.95])]
        self.base_world_strength = float(lighting.get("world_ambient_strength", 0.65))
        self.base_ramp_lo = float(defaults.get("ramp_lo", 0.44))
        self.base_ramp_hi = float(defaults.get("ramp_hi", 0.49))
        self.base_rim_strength = float(defaults.get("rim_strength", 0.14))
        self.base_outline_color = base_outline_color
        self.world_sky_on = world_sky_on
        self.world_sky_off = world_sky_off
        self.world_bg_env = world_bg_env
        self.key_data = key_data
        self.fill_data = fill_data
        self.key_obj = key_obj
        self.fill_obj = fill_obj
        self.outline_em_node = outline_em_node
        self.mat_records = mat_records
        self.mat_tune_records = mat_tune_records
        self.uv_check_records = uv_check_records
        self.outline_objs = outline_objs
        self.outline_mesh_records = outline_mesh_records
        self.current_outline_scale = 1.0
        self.cam_d = cam_d
        self.cam_o = cam_o
        self.loaded_slug = slug

    def _apply_outline_scale(self, scale: float) -> None:
        if abs(scale - self.current_outline_scale) <= 1e-4:
            return
        for dup, orig_cos, norm_step in self.outline_mesh_records:
            new_cos = (orig_cos + norm_step * scale).ravel()
            dup.data.vertices.foreach_set("co", new_cos)
            dup.data.update()
        self.current_outline_scale = scale

    def _apply_key_direction(self, key_yaw_deg: float, key_pitch_deg: float) -> None:
        if abs(key_yaw_deg) <= 0.01 and abs(key_pitch_deg) <= 0.01:
            kr = self.lighting.get("key_rot_deg", [52.0, 0.0, -32.0])
            self.key_obj.rotation_euler = (
                math.radians(float(kr[0])),
                math.radians(float(kr[1])),
                math.radians(float(kr[2])),
            )
            return
        base_kd = self.lighting.get("key_dir_godot", [0.417574, 0.615661, 0.668265])
        self.key_obj.rotation_euler = rotate_godot_dir_to_blender_euler(base_kd, key_yaw_deg, key_pitch_deg)

    def _apply_fill_direction(self, fill_yaw_deg: float) -> None:
        if abs(fill_yaw_deg) <= 0.01:
            fr = self.lighting.get("fill_rot_deg", [65.0, 0.0, 145.0])
            self.fill_obj.rotation_euler = (
                math.radians(float(fr[0])),
                math.radians(float(fr[1])),
                math.radians(float(fr[2])),
            )
            return
        base_fd = self.lighting.get("fill_dir_godot", [-0.519837, 0.422618, -0.742404])
        self.fill_obj.rotation_euler = rotate_godot_dir_to_blender_euler(base_fd, fill_yaw_deg, 0.0)

    def render(self, q: dict):
        t0 = time.perf_counter()

        def g(name: str, default: str) -> str:
            vals = q.get(name)
            return vals[0] if vals else default

        slug = g("slug", self.loaded_slug or next(iter(self.chars_by_slug.keys())))
        if slug not in self.chars_by_slug:
            return 404, "application/json; charset=utf-8", json.dumps({"ok": False, "error": f"Unknown character: {slug}"}).encode("utf-8"), {}
        if slug != self.loaded_slug:
            self.load_character(slug)

        shots = self.c_spec["shots"]
        view_name = g("view", "face").lower()
        if view_name not in shots:
            view_name = "face" if "face" in shots else next(iter(shots.keys()))

        mode = g("mode", "lit").lower()
        if mode not in ("albedo", "lighting", "detail", "lit"):
            mode = "lit"

        # Shared 1:1 parameters (with backward-compatible bl_* fallbacks)
        key_on = g("key", "1") != "0"
        sky_on = g("sky", "1") != "0"
        agx_on = g("agx", "0") == "1"
        cast_shadow = g("cast_shadow", g("bl_shadow", "1")) != "0"
        key_scale = clampf(float(g("key_scale", g("bl_key_scale", "1.0"))), 0.2, 2.5)
        key_temp = clampf(float(g("key_temp", "0.0")), -1.0, 1.0)
        fill_on = g("fill", g("bl_fill", "1")) != "0"
        fill_scale = clampf(float(g("fill_scale", "1.0")), 0.0, 2.5)
        fill_yaw_deg = clampf(float(g("fill_yaw_deg", "0.0")), -180.0, 180.0)
        sky_scale = clampf(float(g("sky_scale", "1.0")), 0.0, 2.5)
        exposure_ev = clampf(float(g("exposure", "0.0")), -2.0, 2.0)
        ramp_shift = clampf(float(g("ramp_shift", "0.0")), -0.35, 0.35)
        ramp_width_scale = clampf(float(g("ramp_width_scale", "1.0")), 0.1, 5.0)
        rim_scale = clampf(float(g("rim_scale", "1.0")), 0.0, 3.0)
        outline_on = g("outline", "1") != "0"
        outline_scale = clampf(float(g("outline_scale", "1.0")), 0.0, 4.0)
        outline_color_hex = g("outline_color", "")
        cam_lens_scale = clampf(float(g("cam_lens_scale", "1.0")), 0.5, 2.0)
        key_yaw_deg = clampf(float(g("key_yaw_deg", "0.0")), -180.0, 180.0)
        key_pitch_deg = clampf(float(g("key_pitch_deg", "0.0")), -45.0, 45.0)

        # Output / Blender-specific parameters
        samples = int(clampf(float(g("samples", "16")), 4.0, 32.0))
        fmt = g("fmt", "webp").lower()
        q_raw = float(g("q", "0.92"))
        webp_q = int(round(clampf(q_raw * 100.0 if q_raw <= 1.0 else q_raw, 50.0, 100.0)))
        bl_look = g("bl_look", "auto").lower()
        if bl_look not in LOOK_PRESETS:
            bl_look = "auto"
        bl_sun_angle = clampf(float(g("bl_sun_angle", "0.53")), 0.1, 30.0)
        bl_jitter = g("bl_jitter", "0") == "1"
        bl_sfilter = clampf(float(g("bl_sfilter", "1.0")), 0.0, 4.0)

        # Shared Cartoon Guide features (UV Checker + Multi-Tone Cel Ramp)
        uv_check = g("uv_check", "0") == "1"
        uv_scale = clampf(float(g("uv_scale", "24.0")), 4.0, 64.0)
        uv_blend = clampf(float(g("uv_blend", "0.85")), 0.0, 1.0)
        cel_tones = int(clampf(float(g("cel_tones", "2")), 2.0, 4.0))
        cel_mid = clampf(float(g("cel_mid", "0.34")), 0.10, 0.75)
        cel_deep = clampf(float(g("cel_deep", "0.72")), 0.40, 0.95)

        scene = bpy.context.scene

        # Apply material mode & outlines
        ref.set_view_mode(self.mat_records, self.outline_objs, mode)
        hide_out = (not outline_on) or (mode in ("albedo", "lighting")) or (outline_scale <= 0.001)
        for obj in self.outline_objs:
            obj.hide_render = hide_out
        if not hide_out:
            self._apply_outline_scale(outline_scale)
        if self.outline_em_node is not None:
            out_rgb = parse_hex_linear(outline_color_hex, self.base_outline_color)
            self.outline_em_node.inputs["Color"].default_value = (out_rgb[0], out_rgb[1], out_rgb[2], 1.0)

        # Apply shared UV Texel Checker
        for uv_mix, chk in self.uv_check_records:
            chk.inputs["Scale"].default_value = uv_scale
            uv_mix.inputs[0].default_value = uv_blend if uv_check else 0.0

        # Apply toon ramp (2/3/4-tone) & rim tuning
        mid = 0.5 * (self.base_ramp_lo + self.base_ramp_hi) + ramp_shift
        half = max(0.002, 0.5 * (self.base_ramp_hi - self.base_ramp_lo) * ramp_width_scale)
        eff_lo = clampf(mid - half, 0.0, 0.99)
        eff_hi = clampf(mid + half, eff_lo + 0.002, 1.0)
        eff_rim = self.base_rim_strength * rim_scale
        for ramp_node, rim_nodes in self.mat_tune_records:
            if ramp_node is not None:
                elems = ramp_node.color_ramp.elements
                while len(elems) > 2:
                    elems.remove(elems[-1])
                if cel_tones <= 2:
                    if eff_lo > elems[1].position:
                        elems[1].position = eff_hi
                        elems[0].position = eff_lo
                    else:
                        elems[0].position = eff_lo
                        elems[1].position = eff_hi
                    elems[0].color = (0.0, 0.0, 0.0, 1.0)
                    elems[1].color = (1.0, 1.0, 1.0, 1.0)
                elif cel_tones == 3:
                    d_pos = clampf(cel_mid * eff_lo, 0.02, max(0.04, eff_lo - 0.02))
                    s_val = clampf(1.0 - cel_deep, 0.05, 0.85)
                    elems[0].position = clampf(d_pos - 0.02, 0.0, 0.92)
                    elems[0].color = (0.0, 0.0, 0.0, 1.0)
                    elems[1].position = eff_hi
                    elems[1].color = (1.0, 1.0, 1.0, 1.0)
                    e1 = elems.new(clampf(d_pos + 0.02, 0.01, 0.94))
                    e1.color = (s_val, s_val, s_val, 1.0)
                    e2 = elems.new(clampf(eff_lo, 0.02, 0.96))
                    e2.color = (s_val, s_val, s_val, 1.0)
                else:
                    d_pos = clampf(cel_mid * eff_lo, 0.02, max(0.04, eff_lo - 0.02))
                    hi_pos = clampf(eff_hi + 0.24, min(0.94, eff_hi + 0.04), 0.95)
                    s_val = clampf(1.0 - cel_deep, 0.05, 0.85)
                    elems[0].position = clampf(d_pos - 0.02, 0.0, 0.90)
                    elems[0].color = (0.0, 0.0, 0.0, 1.0)
                    elems[1].position = clampf(hi_pos + 0.025, 0.05, 1.0)
                    elems[1].color = (1.0, 1.0, 1.0, 1.0)
                    e1 = elems.new(clampf(d_pos + 0.02, 0.01, 0.92))
                    e1.color = (s_val, s_val, s_val, 1.0)
                    e2 = elems.new(clampf(eff_lo, 0.02, 0.93))
                    e2.color = (s_val, s_val, s_val, 1.0)
                    e3 = elems.new(eff_hi)
                    e3.color = (0.74, 0.74, 0.74, 1.0)
                    e4 = elems.new(clampf(hi_pos - 0.025, 0.04, 0.97))
                    e4.color = (0.74, 0.74, 0.74, 1.0)
            for rn in rim_nodes:
                rn.inputs[0].default_value = eff_rim

        # Apply lighting & shadows
        self._apply_key_direction(key_yaw_deg, key_pitch_deg)
        self._apply_fill_direction(fill_yaw_deg)
        tint = key_temp_tint(key_temp)
        self.key_data.color = (
            self.base_key_color[0] * tint[0],
            self.base_key_color[1] * tint[1],
            self.base_key_color[2] * tint[2],
        )
        self.key_data.energy = (self.base_key_energy * key_scale) if key_on else 0.0
        self.fill_data.energy = (self.base_fill_energy * fill_scale) if (key_on and fill_on) else 0.0
        self.key_data.angle = math.radians(bl_sun_angle)
        self.key_data.use_shadow = cast_shadow
        self.key_data.use_shadow_jitter = bl_jitter
        self.key_data.shadow_filter_radius = bl_sfilter
        if self.world_bg_env is not None:
            self.world_bg_env.inputs["Strength"].default_value = self.base_world_strength * sky_scale
        scene.world = self.world_sky_on if sky_on else self.world_sky_off

        # Apply color management & exposure
        if bl_look == "false_color":
            vt, lk = LOOK_PRESETS["false_color"]
        elif mode == "albedo":
            vt, lk = "Standard", "None"
        elif bl_look == "auto":
            vt, lk = ("AgX", "None") if agx_on else ("Standard", "None")
        else:
            vt, lk = LOOK_PRESETS[bl_look]
        scene.view_settings.view_transform = vt
        scene.view_settings.look = lk
        scene.view_settings.exposure = 0.0 if mode == "albedo" else exposure_ev

        # Apply camera shot & lens scale
        shot = shots[view_name]
        self.cam_d.lens = float(shot["lens_mm"]) * cam_lens_scale
        loc = Vector(shot["blender_pos"])
        tgt = Vector(shot["blender_target"])
        self.cam_o.location = loc
        self.cam_o.rotation_euler = (tgt - loc).to_track_quat("-Z", "Y").to_euler()
        scene.render.resolution_x = int(shot["width"])
        scene.render.resolution_y = int(shot["height"])
        scene.eevee.taa_render_samples = samples

        if fmt == "png":
            scene.render.image_settings.file_format = "PNG"
            ext = ".png"
            mime = "image/png"
        else:
            scene.render.image_settings.file_format = "WEBP"
            scene.render.image_settings.quality = webp_q
            ext = ".webp"
            mime = "image/webp"

        bpy.context.view_layer.update()
        self._tmp_seq += 1
        tmp_path = self.tmp_dir / f"mmd_bl_live_{os.getpid()}_{self._tmp_seq}{ext}"
        try:
            scene.render.filepath = str(tmp_path)
            bpy.ops.render.render(write_still=True)
            img_bytes = tmp_path.read_bytes()
        finally:
            try:
                tmp_path.unlink(missing_ok=True)
            except OSError:
                pass

        render_ms = int(round((time.perf_counter() - t0) * 1000.0))
        self.render_count += 1
        return (
            200,
            mime,
            img_bytes,
            {"X-Render-Ms": str(render_ms), "X-Blender-Slug": slug},
        )


def make_handler(state: LiveBlenderState, render_q: "queue.Queue"):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            return

        def _send(self, code: int, content_type: str, body: bytes, extra_headers=None):
            self.send_response(code)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            if extra_headers:
                for k, v in extra_headers.items():
                    self.send_header(k, v)
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        def do_HEAD(self):
            self.do_GET()

        def do_GET(self):
            parsed = urlparse(self.path)
            if parsed.path == "/health":
                payload = json.dumps({
                    "ok": True,
                    "engine": "blender-4.3-eevee-next",
                    "loadedSlug": state.loaded_slug,
                    "renderCount": state.render_count,
                    "characters": len(state.chars_by_slug),
                }).encode("utf-8")
                self._send(200, "application/json; charset=utf-8", payload)
                return
            if parsed.path != "/render":
                self._send(404, "application/json; charset=utf-8", b'{"ok":false,"error":"Not Found"}')
                return

            q = parse_qs(parsed.query, keep_blank_values=False)
            done = threading.Event()
            box = {}
            render_q.put((q, done, box))
            if not done.wait(timeout=30.0):
                self._send(504, "application/json; charset=utf-8", b'{"ok":false,"error":"Render timeout"}')
                return
            if "error" in box:
                err = json.dumps({"ok": False, "error": box["error"]}).encode("utf-8")
                self._send(500, "application/json; charset=utf-8", err)
                return
            code, mime, data, extra = box["result"]
            self._send(code, mime, data, extra)

    return Handler


def main():
    port, assets_root, warm_slug = parse_args()
    state = LiveBlenderState(assets_root)
    if warm_slug and warm_slug in state.chars_by_slug:
        state.load_character(warm_slug)
        state.render({"slug": [warm_slug], "view": ["face"], "mode": ["lit"], "samples": ["8"], "fmt": ["webp"]})

    render_q = queue.Queue()
    server = ThreadingHTTPServer(("127.0.0.1", port), make_handler(state, render_q))
    server.daemon_threads = True
    server.allow_reuse_address = True

    http_thread = threading.Thread(target=server.serve_forever, daemon=True)
    http_thread.start()
    print(f"BLENDER_LIVE_SERVER_READY http://127.0.0.1:{port}/ warm={state.loaded_slug}", flush=True)

    try:
        while True:
            q, done, box = render_q.get()
            try:
                box["result"] = state.render(q)
            except Exception as exc:
                box["error"] = str(exc)
            finally:
                done.set()
    except KeyboardInterrupt:
        pass
    finally:
        server.shutdown()


if __name__ == "__main__":
    main()
