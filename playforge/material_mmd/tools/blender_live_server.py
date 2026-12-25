"""Persistent Blender 4.3 EEVEE Next live render HTTP server.

Uses a ThreadingHTTPServer so /health always responds immediately (<1 ms),
while /render requests execute strictly on Blender's main thread via a queue.
Active character scene stays cached in memory for fast real-time updates across
all 12 Cartoon Guide cards, turntable/camera orbit gizmos, and backlight toggle.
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

import blender_cartoon_guide as cg  # noqa: E402
import blender_face_regions as bfr  # noqa: E402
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


def compute_godot_dir(base_dir_godot, yaw_deg: float, pitch_deg: float) -> Vector:
    g_up = Vector((0.0, 1.0, 0.0))
    d = Vector(base_dir_godot).normalized()
    if abs(yaw_deg) > 0.01:
        d = Matrix.Rotation(math.radians(yaw_deg), 3, g_up) @ d
    if abs(pitch_deg) > 0.01:
        right = g_up.cross(d)
        if right.length_squared > 1e-4:
            d = Matrix.Rotation(math.radians(pitch_deg), 3, right.normalized()) @ d
    d.y = clampf(d.y, -0.95, 0.95)
    return d.normalized()


def godot_dir_to_blender(d_godot: Vector) -> Vector:
    # Inverse of export_cartoon_glbs.py: lg = (lb.x, lb.z, -lb.y) => lb = (lg.x, -lg.z, lg.y)
    return Vector((d_godot.x, -d_godot.z, d_godot.y)).normalized()


def camera_shot_transform(shot, pelvis, yaw_deg, pitch_deg, fly, move):
    pos = Vector(shot["blender_pos"])
    target = Vector(shot["blender_target"])
    base = (target - pos).to_track_quat("-Z", "Y").to_matrix()
    yaw = math.radians(yaw_deg)
    pitch = math.radians(pitch_deg)
    if fly:
        rotation = Matrix.Rotation(yaw, 3, "Y") @ Matrix.Rotation(pitch, 3, "X")
        local_move = Vector((move[0], move[1], -move[2]))
        return pos + base @ local_move, base @ rotation

    yaw_rotation = Matrix.Rotation(yaw, 3, "Z")
    right = yaw_rotation @ base.col[0]
    rotation = Matrix.Rotation(pitch, 3, right) @ yaw_rotation
    return pelvis + rotation @ (pos - pelvis), rotation @ base


def read_reference_pelvis(glb_path):
    rig_path = glb_path.with_name(f"{glb_path.stem}_ezcloth.json")
    if not rig_path.is_file():
        return None
    try:
        data = json.loads(rig_path.read_text(encoding="utf-8"))
        x, y, z = data["referenceBonesGodot"]["Hips"]
        if all(math.isfinite(v) for v in (x, y, z)):
            return Vector((x, -z, y))
    except (OSError, ValueError, TypeError, KeyError):
        return None
    return None


def blender_dir_to_euler(d_b: Vector):
    up_axis = "Y" if abs(d_b.y) < 0.98 else "X"
    return (-d_b).to_track_quat("-Z", up_axis).to_euler()


def _smoothstep_np(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - e0) / max(e1 - e0, 1e-5), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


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
        self.base_fill_color = [0.82, 0.88, 1.0]
        self.base_world_color = [0.16, 0.19, 0.24]
        self.base_world_strength = 0.65
        self.base_ramp_lo = 0.44
        self.base_ramp_hi = 0.49
        self.base_rim_strength = 0.14
        self.base_outline_width_m = 0.0018
        self.base_outline_color = [0.09, 0.06, 0.08]
        self.world_sky_on = None
        self.world_sky_off = None
        self.world_bg_env = None
        self.key_data = None
        self.fill_data = None
        self.key_obj = None
        self.fill_obj = None
        self.turntable_obj = None
        self.pelvis_pivot_b = Vector((0.0, 0.0, 0.85))
        self.outline_col_inp = None
        self.outline_far_blend_inp = None
        self.mat_records = []
        self.cg_mat_ctrls = []
        self.outline_objs = []
        self.outline_mesh_records = []
        self.last_outline_key = None
        self.comp_ctrl = {}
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

        # Classify roles for every mesh material slot before baking attributes
        bpy.context.view_layer.update()
        mesh_slot_roles = {}
        part_counters = {}
        mat_role_cache = {}
        for o in meshes:
            roles = {}
            for si, slot in enumerate(o.material_slots):
                orig_m = slot.material
                if orig_m is None:
                    continue
                orig_name = orig_m.name
                if orig_name not in mat_role_cache:
                    entry = ref.lookup_manifest_entry(by_name, orig_name) or {}
                    is_face = cg.is_face_entry(entry, orig_name)
                    is_hair = cg.is_hair_entry(entry, orig_name)
                    is_eye = cg.is_eye_or_detail_entry(entry, orig_name)
                    part_id = cg.compute_part_id(entry, orig_name, is_face, is_hair, is_eye, part_counters)
                    head_subrole = bfr.classify_head_subrole(entry, orig_name)
                    mat_role_cache[orig_name] = {
                        "entry": entry,
                        "mat_name": orig_name,
                        "is_face": is_face,
                        "is_hair": is_hair,
                        "is_eye": is_eye,
                        "part_id": part_id,
                        "head_subrole": head_subrole,
                    }
                roles[si] = mat_role_cache[orig_name]
            mesh_slot_roles[o] = roles

        # Estimate rest-pose face ellipsoid & hair bounds and bake per-corner attributes
        face_pivot_w, face_radii_w, hair_center_w, has_face = cg.estimate_face_and_hair_bounds(meshes, mesh_slot_roles)
        face_anchors = bfr.estimate_face_anchors(meshes, mesh_slot_roles, face_pivot_w, face_radii_w)
        pelvis_b = read_reference_pelvis(glb_path)
        if pelvis_b is None:
            pelvis_b = cg.estimate_pelvis_pivot_blender(arms, meshes, face_pivot_w, face_radii_w, has_face)
        mesh_baked_info = {}
        for o in meshes:
            mesh_baked_info[o] = cg.bake_mesh_cartoon_attributes(
                o, mesh_slot_roles.get(o, {}), face_pivot_w, face_radii_w, hair_center_w
            )
            bfr.bake_face_regions_on_mesh(
                o, mesh_slot_roles.get(o, {}), face_pivot_w, face_radii_w, face_anchors, set_active=False
            )

        node_groups = cg.ensure_cartoon_node_groups()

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
        outline_col_inp, outline_far_blend_inp = cg.enhance_outline_material(outline_mat)

        mat_cache = {}
        mat_records = []
        cg_mat_ctrls = []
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
                    role = mat_role_cache[orig_name]
                    entry = role["entry"]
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
                    cg_ctrl = cg.enhance_toon_material(
                        new_m, em_node, mode_sockets, entry, defaults, role, b_img, node_groups
                    )
                    has_out = bool(entry.get("has_outline", False)) and not bool(entry.get("use_alpha", False))
                    mat_cache[orig_name] = (new_m, has_out)
                    mat_records.append((new_m, em_node, mode_sockets))
                    cg_mat_ctrls.append(cg_ctrl)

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
                info = mesh_baked_info.get(o) or {}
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
                bm.verts.ensure_lookup_table()
                orig_vi_layer = bm.verts.layers.int.new("orig_vi")
                for i, v in enumerate(bm.verts):
                    v[orig_vi_layer] = i
                to_del = [f for f in bm.faces if f.material_index not in keep_idxs]
                if to_del:
                    bmesh.ops.delete(bm, geom=to_del, context="FACES")
                loose_vs = [v for v in bm.verts if not v.link_faces]
                if loose_vs:
                    bmesh.ops.delete(bm, geom=loose_vs, context="VERTS")
                if len(bm.verts) > 0:
                    bm.normal_update()
                    bm.verts.ensure_lookup_table()
                    kept_orig = np.array([v[orig_vi_layer] for v in bm.verts], dtype=np.int32)
                    orig_cos = np.array([v.co[:] for v in bm.verts], dtype=np.float32)
                    raw_n_unit = np.array(
                        [v.normal.normalized()[:] if v.normal.length > 1e-6 else (0.0, 0.0, 0.0) for v in bm.verts],
                        dtype=np.float32,
                    )
                    if "smooth_normals_local" in info and kept_orig.max() < len(info["smooth_normals_local"]):
                        smooth_n_unit = info["smooth_normals_local"][kept_orig].astype(np.float32)
                        is_face_v = info["is_face_v"][kept_orig].astype(np.float32)
                        is_eye_v = info["is_eye_v"][kept_orig].astype(np.float32)
                        mouth_keep_v = info["mouth_keep_v"][kept_orig].astype(np.float32)
                    else:
                        smooth_n_unit = raw_n_unit.copy()
                        is_face_v = np.zeros(orig_cos.shape[0], dtype=np.float32)
                        is_eye_v = np.zeros(orig_cos.shape[0], dtype=np.float32)
                        mouth_keep_v = np.ones(orig_cos.shape[0], dtype=np.float32)
                    out_mask_v = np.where(is_face_v > 0.5, 0.55, np.where(is_eye_v > 0.5, 0.0, 1.0)).astype(np.float32)
                    init_cos = orig_cos + raw_n_unit * local_off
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
                        outline_mesh_records.append({
                            "obj": dup,
                            "orig_cos": orig_cos,
                            "raw_n": raw_n_unit,
                            "smooth_n": smooth_n_unit,
                            "out_mask": out_mask_v,
                            "is_face": is_face_v > 0.5,
                            "mouth_keep": mouth_keep_v,
                            "base_local_off": local_off,
                            "w_scale": w_scale,
                        })
                else:
                    bm.free()
                    bpy.data.objects.remove(dup, do_unlink=True)

        # Create CharTurntable Empty centered at pelvis pivot parenting all top-level character/outline roots
        turntable_obj = bpy.data.objects.new("CharTurntable", None)
        turntable_obj.location = (pelvis_b.x, pelvis_b.y, pelvis_b.z)
        scene.collection.objects.link(turntable_obj)
        bpy.context.view_layer.update()
        inv_tt = turntable_obj.matrix_world.inverted()
        excluded = {key_obj, fill_obj, turntable_obj} | ne_objs | bone_shapes
        for obj in list(scene.objects):
            if obj in excluded or obj.parent is not None:
                continue
            obj.parent = turntable_obj
            obj.matrix_parent_inverse = inv_tt.copy()

        cam_d = bpy.data.cameras.new("RefCam")
        cam_o = bpy.data.objects.new("RefCam", cam_d)
        scene.collection.objects.link(cam_o)
        scene.camera = cam_o

        comp_ctrl = cg.setup_part_id_compositor(scene)

        self.c_spec = c_spec
        self.lighting = lighting
        self.defaults = defaults
        self.base_key_energy = float(lighting.get("key_energy", 3.0))
        self.base_fill_energy = float(lighting.get("fill_energy", 0.65))
        self.base_key_color = [float(x) for x in lighting.get("key_color", [1.0, 0.98, 0.95])]
        self.base_fill_color = [float(x) for x in lighting.get("fill_color", [0.82, 0.88, 1.0])]
        self.base_world_color = [float(x) for x in lighting.get("world_ambient_color", [0.16, 0.19, 0.24])]
        self.base_world_strength = float(lighting.get("world_ambient_strength", 0.65))
        self.base_ramp_lo = float(defaults.get("ramp_lo", 0.44))
        self.base_ramp_hi = float(defaults.get("ramp_hi", 0.49))
        self.base_rim_strength = float(defaults.get("rim_strength", 0.14))
        self.base_outline_width_m = ow
        self.base_outline_color = base_outline_color
        self.world_sky_on = world_sky_on
        self.world_sky_off = world_sky_off
        self.world_bg_env = world_bg_env
        self.key_data = key_data
        self.fill_data = fill_data
        self.key_obj = key_obj
        self.fill_obj = fill_obj
        self.turntable_obj = turntable_obj
        self.pelvis_pivot_b = pelvis_b
        self.outline_col_inp = outline_col_inp
        self.outline_far_blend_inp = outline_far_blend_inp
        self.mat_records = mat_records
        self.cg_mat_ctrls = cg_mat_ctrls
        self.outline_objs = outline_objs
        self.outline_mesh_records = outline_mesh_records
        self.last_outline_key = None
        self.comp_ctrl = comp_ctrl
        self.cam_d = cam_d
        self.cam_o = cam_o
        self.loaded_slug = slug

    def _apply_outline_state(
        self,
        scale: float,
        out_proxy: bool,
        out_ss: bool,
        out_px: float,
        out_far_scale: float,
        out_face_scale: float,
        ft_omask: bool,
        cam_loc: Vector,
        tan_half_fov_v: float,
        res_y: int,
        char_yaw_deg: float,
    ) -> None:
        key = (
            round(scale, 4),
            bool(out_proxy),
            bool(out_ss),
            round(out_px, 2),
            round(out_far_scale, 3),
            round(out_face_scale, 3),
            bool(ft_omask),
            round(cam_loc.x, 3) if out_ss else 0.0,
            round(cam_loc.y, 3) if out_ss else 0.0,
            round(cam_loc.z, 3) if out_ss else 0.0,
            round(tan_half_fov_v, 4) if out_ss else 0.0,
            int(res_y) if out_ss else 0,
            round(char_yaw_deg, 1) if out_ss else 0.0,
        )
        if key == self.last_outline_key:
            return
        cam_np = np.array([cam_loc.x, cam_loc.y, cam_loc.z], dtype=np.float32)
        px_factor = (2.0 * tan_half_fov_v) / max(float(res_y), 1.0)
        for rec in self.outline_mesh_records:
            dup = rec["obj"]
            orig_cos = rec["orig_cos"]
            n_dir = rec["smooth_n"] if out_proxy else rec["raw_n"]
            eff_w = np.full(orig_cos.shape[0], scale, dtype=np.float32)
            if out_proxy:
                eff_w *= rec["out_mask"]
            if ft_omask:
                eff_w *= rec["mouth_keep"]
            if abs(out_face_scale - 1.0) > 1e-3:
                eff_w = np.where(rec["is_face"], eff_w * out_face_scale, eff_w)
            if out_ss:
                mw = np.array(dup.matrix_world, dtype=np.float32)
                wcos = orig_cos @ mw[:3, :3].T + mw[:3, 3]
                dists = np.linalg.norm(wcos - cam_np[None, :], axis=1)
                dist_t = _smoothstep_np(1.0, 6.0, dists)
                dist_scale = 1.0 * (1.0 - dist_t) + out_far_scale * dist_t
                local_w = (out_px * dists * px_factor * dist_scale) / max(rec["w_scale"], 1e-4)
                step = local_w * eff_w
            else:
                step = rec["base_local_off"] * eff_w
            new_cos = (orig_cos + n_dir * step[:, None]).ravel()
            dup.data.vertices.foreach_set("co", new_cos)
            dup.data.update()
        self.last_outline_key = key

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

        # Shared 1:1 parameters (including top-of-viewport gizmos & backlight)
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
        char_yaw_deg = clampf(float(g("char_yaw_deg", "0.0")), -180.0, 180.0)
        cam_yaw_deg = clampf(float(g("cam_yaw_deg", "0.0")), -180.0, 180.0)
        cam_pitch_deg = clampf(float(g("cam_pitch_deg", "0.0")), -70.0, 70.0)
        cam_fly = g("cam_fly", "0") == "1"
        cam_move = tuple(float(g(f"cam_move_{axis}", "0.0")) for axis in "xyz")
        backlight_strength = clampf(float(g("backlight", "1.0")), 0.0, 3.0)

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

        # ALL 12 Cartoon Guide cards (shared 1:1 with Godot)
        out_proxy = g("out_proxy", "0") == "1"
        out_ss = g("out_ss", "0") == "1"
        out_px = clampf(float(g("out_px", "2.4")), 0.0, 12.0)
        out_far_scale = clampf(float(g("out_far_scale", "0.45")), 0.1, 1.0)
        out_face_scale = clampf(float(g("out_face_scale", "1.0")), 0.0, 1.5)
        out_far_col = clampf(float(g("out_far_col", "0.0")), 0.0, 1.0)

        ft_preset_q = int(g("ft_preset", "1"))
        ft = dict(cg.FT_PRESETS.get(clampf(ft_preset_q, 0, 3) if ft_preset_q >= 0 else 0, cg.FT_PRESETS[0]))
        if "ft_skin" in q: ft["ft_skin"] = g("ft_skin", "0") != "0"
        if "ft_nmode" in q: ft["ft_nmode"] = int(clampf(float(g("ft_nmode", "0")), 0.0, 5.0))
        if "ft_nblend" in q: ft["ft_nblend"] = clampf(float(g("ft_nblend", "0.0")), 0.0, 1.0)
        if "ft_pitch" in q: ft["ft_pitch"] = clampf(float(g("ft_pitch", "0.0")), 0.0, 1.0)
        if "ft_smooth" in q: ft["ft_smooth"] = g("ft_smooth", "0") != "0"
        if "ft_soft" in q: ft["ft_soft"] = clampf(float(g("ft_soft", "0.14")), 0.02, 0.35)
        if "ft_mouth" in q: ft["ft_mouth"] = clampf(float(g("ft_mouth", "0.0")), 0.0, 0.5)
        if "ft_sss" in q: ft["ft_sss"] = clampf(float(g("ft_sss", "0.0")), 0.0, 0.6)
        if "ft_fshw" in q: ft["ft_fshw"] = clampf(float(g("ft_fshw", "1.0")), 0.0, 1.0)
        if "ft_omask" in q: ft["ft_omask"] = g("ft_omask", "0") != "0"
        ft_fweight = g("ft_fweight", "0") == "1"
        ft_fw_falloff = clampf(float(g("ft_fw_falloff", "1.0")), 0.2, 3.0)

        uv_check = g("uv_check", "0") == "1"
        uv_scale = clampf(float(g("uv_scale", "24.0")), 4.0, 64.0)
        uv_blend = clampf(float(g("uv_blend", "0.85")), 0.0, 1.0)

        df_ink = g("df_ink", "0") == "1"
        df_near = clampf(float(g("df_near", "0.24")), 0.05, 0.70)
        df_far = clampf(float(g("df_far", "0.38")), 0.05, 0.85)
        df_str = clampf(float(g("df_str", "0.85")), 0.0, 1.0)
        df_col = parse_hex_linear(g("df_col", ""), (0.04, 0.03, 0.06))

        ao_on = g("ao_on", "0") == "1"
        ao_pre = g("ao_pre", "1") != "0"
        ao_str = clampf(float(g("ao_str", "0.50")), 0.0, 1.0)

        hair_gloss = g("hair_gloss", "0") == "1"
        hg_mode = int(clampf(float(g("hg_mode", "0")), 0.0, 1.0))
        hg_step = g("hg_step", "1") != "0"
        hg_str = clampf(float(g("hg_str", "0.65")), 0.0, 1.5)
        hg_shift = clampf(float(g("hg_shift", "-0.10")), -0.6, 0.6)
        hg_exp = clampf(float(g("hg_exp", "68.0")), 8.0, 180.0)

        fx_glow = g("fx_glow", "0") == "1"
        fx_mode = int(clampf(float(g("fx_mode", "0")), 0.0, 2.0))
        fx_str = clampf(float(g("fx_str", "1.4")), 0.0, 3.0)
        fx_thresh = clampf(float(g("fx_thresh", "0.05")), 0.01, 0.45)

        cel_tones = int(clampf(float(g("cel_tones", "2")), 2.0, 4.0))
        cel_mid = clampf(float(g("cel_mid", "0.34")), 0.10, 0.75)
        cel_deep = clampf(float(g("cel_deep", "0.72")), 0.40, 0.95)
        sh_lift = clampf(float(g("sh_lift", "0.0")), 0.0, 0.40)
        hi_guard = g("hi_guard", "0") == "1"

        ht_mode = int(clampf(float(g("ht_mode", "0")), 0.0, 3.0))
        ht_pitch = clampf(float(g("ht_pitch", "10.0")), 4.0, 32.0)
        ht_str = clampf(float(g("ht_str", "0.78")), 0.0, 1.0)
        ht_lo = clampf(float(g("ht_lo", "0.16")), 0.0, 0.60)
        ht_hi = clampf(float(g("ht_hi", "0.72")), 0.20, 1.0)

        ovl_on = g("ovl_on", "0") == "1"
        ovl_rad = clampf(float(g("ovl_rad", "1.5")), 1.0, 4.0)
        ovl_thr = clampf(float(g("ovl_thr", "0.10")), 0.02, 0.50)
        ovl_str = clampf(float(g("ovl_str", "0.88")), 0.0, 1.0)
        ovl_col_lin = parse_hex_linear(g("ovl_col", ""), (0.005, 0.003, 0.010))

        tonemap_req = g("tonemap", "auto").lower()
        inv_lut = g("inv_lut", "0") == "1"
        inv_lut_str = clampf(float(g("inv_lut_str", "1.0")), 0.0, 1.0)
        diag_mode = int(clampf(float(g("diag", "0")), 0.0, 7.0))

        scene = bpy.context.scene

        # 1) Apply character turntable & camera orbit FIRST so view_layer updates world matrices
        self.turntable_obj.rotation_euler = (0.0, 0.0, math.radians(char_yaw_deg))
        shot = shots[view_name]
        res_x = int(shot["width"])
        res_y = int(shot["height"])
        eff_lens = max(float(shot["lens_mm"]) * cam_lens_scale, 0.1)
        self.cam_d.lens = eff_lens
        loc, camera_basis = camera_shot_transform(
            shot, self.pelvis_pivot_b, cam_yaw_deg, cam_pitch_deg, cam_fly, cam_move
        )
        self.cam_o.location = loc
        self.cam_o.rotation_euler = camera_basis.to_euler()
        scene.render.resolution_x = res_x
        scene.render.resolution_y = res_y
        scene.eevee.taa_render_samples = samples
        bpy.context.view_layer.update()

        # 2) Compute & apply lighting directions/energies (backlight controls FillSun + Rim)
        base_kd = self.lighting.get("key_dir_godot", [0.417574, 0.615661, 0.668265])
        base_fd = self.lighting.get("fill_dir_godot", [-0.519837, 0.422618, -0.742404])
        if abs(key_yaw_deg) <= 0.01 and abs(key_pitch_deg) <= 0.01:
            kr = self.lighting.get("key_rot_deg", [52.0, 0.0, -32.0])
            self.key_obj.rotation_euler = (math.radians(float(kr[0])), math.radians(float(kr[1])), math.radians(float(kr[2])))
            kd_g = Vector(base_kd).normalized()
            kd_b = godot_dir_to_blender(kd_g)
        else:
            kd_g = compute_godot_dir(base_kd, key_yaw_deg, key_pitch_deg)
            kd_b = godot_dir_to_blender(kd_g)
            self.key_obj.rotation_euler = blender_dir_to_euler(kd_b)

        if abs(fill_yaw_deg) <= 0.01:
            fr = self.lighting.get("fill_rot_deg", [65.0, 0.0, 145.0])
            self.fill_obj.rotation_euler = (math.radians(float(fr[0])), math.radians(float(fr[1])), math.radians(float(fr[2])))
            fd_g = Vector(base_fd).normalized()
            fd_b = godot_dir_to_blender(fd_g)
        else:
            fd_g = compute_godot_dir(base_fd, fill_yaw_deg, 0.0)
            fd_b = godot_dir_to_blender(fd_g)
            self.fill_obj.rotation_euler = blender_dir_to_euler(fd_b)

        tint = key_temp_tint(key_temp)
        eff_key_col = (
            self.base_key_color[0] * tint[0],
            self.base_key_color[1] * tint[1],
            self.base_key_color[2] * tint[2],
        )
        eff_key_energy = (self.base_key_energy * key_scale) if key_on else 0.0
        eff_fill_energy = (self.base_fill_energy * fill_scale * backlight_strength) if (key_on and fill_on) else 0.0
        eff_world_strength = (self.base_world_strength * sky_scale) if sky_on else 0.0

        self.key_data.color = eff_key_col
        self.key_data.energy = eff_key_energy
        self.fill_data.energy = eff_fill_energy
        self.key_data.angle = math.radians(bl_sun_angle)
        self.key_data.use_shadow = cast_shadow
        self.key_data.use_shadow_jitter = bl_jitter
        self.key_data.shadow_filter_radius = bl_sfilter
        if self.world_bg_env is not None:
            self.world_bg_env.inputs["Strength"].default_value = self.base_world_strength * sky_scale
        scene.world = self.world_sky_on if sky_on else self.world_sky_off

        kd_flat_g = Vector((kd_g.x, kd_g.y * (1.0 - ft["ft_pitch"]), kd_g.z)).normalized()
        kd_flat_b = godot_dir_to_blender(kd_flat_g)
        inv_pi = 1.0 / math.pi
        key_luma = (eff_key_energy * inv_pi) * (0.2126 * eff_key_col[0] + 0.7152 * eff_key_col[1] + 0.0722 * eff_key_col[2])
        fill_luma = (eff_fill_energy * inv_pi) * (0.2126 * self.base_fill_color[0] + 0.7152 * self.base_fill_color[1] + 0.0722 * self.base_fill_color[2])
        world_luma = eff_world_strength * (0.2126 * self.base_world_color[0] + 0.7152 * self.base_world_color[1] + 0.0722 * self.base_world_color[2])

        # 3) Apply material mode / diagnostic view & outline state
        active_socket_key = f"diag_{diag_mode}" if diag_mode in (2, 3, 4, 5, 6, 7) else mode
        for mat, em_node, mode_sockets in self.mat_records:
            nt = mat.node_tree
            sock = mode_sockets.get(active_socket_key) or mode_sockets["lit"]
            if not (em_node.inputs["Color"].is_linked and em_node.inputs["Color"].links[0].from_socket == sock):
                for lnk in list(em_node.inputs["Color"].links):
                    nt.links.remove(lnk)
                nt.links.new(sock, em_node.inputs["Color"])

        hide_out = (not outline_on) or (mode in ("albedo", "lighting")) or (outline_scale <= 0.001) or (diag_mode > 0)
        for obj in self.outline_objs:
            obj.hide_render = hide_out
        if not hide_out:
            sensor_v = 36.0 if res_y >= res_x else 36.0 * (res_y / max(float(res_x), 1.0))
            tan_half_fov_v = sensor_v / (2.0 * eff_lens)
            self._apply_outline_state(
                outline_scale, out_proxy, out_ss, out_px, out_far_scale, out_face_scale,
                ft["ft_omask"], loc, tan_half_fov_v, res_y, char_yaw_deg,
            )
        if self.outline_col_inp is not None:
            out_rgb = parse_hex_linear(outline_color_hex, self.base_outline_color)
            self.outline_col_inp.default_value = (out_rgb[0], out_rgb[1], out_rgb[2], 1.0)
        if self.outline_far_blend_inp is not None:
            self.outline_far_blend_inp.default_value = out_far_col if out_ss else 0.0

        # 4) Update all 12 Cartoon Guide live scalar/vector inputs
        mid = 0.5 * (self.base_ramp_lo + self.base_ramp_hi) + ramp_shift
        half = max(0.002, 0.5 * (self.base_ramp_hi - self.base_ramp_lo) * ramp_width_scale)
        eff_lo = clampf(mid - half, 0.0, 0.99)
        eff_hi = clampf(mid + half, eff_lo + 0.002, 1.0)
        eff_rim = self.base_rim_strength * rim_scale * backlight_strength

        face_lo = max(0.04, self.base_ramp_hi - ft["ft_soft"])
        face_active = (
            ft["ft_nmode"] > 0 or ft["ft_pitch"] > 0.001 or ft["ft_mouth"] > 0.001
            or ft["ft_fshw"] < 0.999
        )

        for ctrl in self.cg_mat_ctrls:
            ctrl["uv_scale"].default_value = uv_scale
            ctrl["uv_mix_fac"].default_value = uv_blend if uv_check else 0.0
            ctrl["ao_pre_str"].default_value = ao_str if (ao_on and ao_pre) else 0.0
            ctrl["ao_post_str"].default_value = ao_str if (ao_on and not ao_pre) else 0.0
            ctrl["sh_lift"].default_value = sh_lift

            is_face = ctrl["is_face"]
            if is_face and ft["ft_smooth"]:
                ctrl["cel_lo"].default_value = face_lo
                ctrl["cel_hi"].default_value = self.base_ramp_hi
                ctrl["cel_smooth"].default_value = 1.0
            else:
                ctrl["cel_lo"].default_value = eff_lo
                ctrl["cel_hi"].default_value = eff_hi
                ctrl["cel_smooth"].default_value = 0.0
            ctrl["cel_tones"].default_value = float(cel_tones)
            ctrl["cel_mid"].default_value = cel_mid
            ctrl["cel_deep"].default_value = cel_deep
            ctrl["rim_str"].default_value = eff_rim

            ctrl["ht_mode"].default_value = float(ht_mode)
            ctrl["ht_pitch"].default_value = ht_pitch
            ctrl["ht_str"].default_value = ht_str
            ctrl["ht_lo"].default_value = ht_lo
            ctrl["ht_hi"].default_value = ht_hi
            ctrl["ht_rx"].default_value = float(res_x)
            ctrl["ht_ry"].default_value = float(res_y)

            hg_grp = ctrl["hg_grp"]
            if hg_grp is not None:
                hg_grp.inputs["Enabled"].default_value = 1.0 if hair_gloss else 0.0
                hg_grp.inputs["Mode"].default_value = float(hg_mode)
                hg_grp.inputs["Strength"].default_value = hg_str
                hg_grp.inputs["Shift"].default_value = hg_shift
                hg_grp.inputs["Exp"].default_value = hg_exp
                hg_grp.inputs["ToonStep"].default_value = 1.0 if hg_step else 0.0
                hg_grp.inputs["KeyDirW"].default_value = (kd_b.x, kd_b.y, kd_b.z)

            ctrl["fx_mode"].default_value = float(fx_mode)
            ctrl["fx_thresh"].default_value = fx_thresh
            ctrl["fx_str"].default_value = fx_str if fx_glow else 0.0

            ctrl["df_near"].default_value = df_near
            ctrl["df_far"].default_value = df_far
            ctrl["df_col"].default_value = (df_col[0], df_col[1], df_col[2], 1.0)
            role_df_w = 0.0 if ctrl["is_eye"] else (0.25 if is_face else 1.0)
            ctrl["df_str"].default_value = (df_str * role_df_w) if df_ink else 0.0

            ctrl["hi_guard"].default_value = 1.0 if hi_guard else 0.0
            if ctrl.get("diag7_active") is not None:
                ctrl["diag7_active"].default_value = 1.0 if diag_mode == 7 else 0.0

            if is_face:
                if ctrl["sh_tint_inp"] is not None:
                    st = ctrl["skin_st"] if ft["ft_skin"] else ctrl["base_st"]
                    ctrl["sh_tint_inp"].default_value = (st[0], st[1], st[2], 1.0)
                if ctrl["sss_str"] is not None:
                    ctrl["sss_str"].default_value = ft["ft_sss"]
                fn_node = ctrl["face_n_node"]
                if fn_node is not None:
                    nm = ft["ft_nmode"]
                    fn_node.inputs["W1"].default_value = 1.0 if nm == 1 else 0.0
                    fn_node.inputs["W2"].default_value = 1.0 if nm == 2 else 0.0
                    fn_node.inputs["W3"].default_value = 1.0 if nm == 3 else 0.0
                    fn_node.inputs["W4"].default_value = 1.0 if nm == 4 else 0.0
                    fn_node.inputs["W5"].default_value = 1.0 if nm == 5 else 0.0
                    fn_node.inputs["Blend"].default_value = ft["ft_nblend"]
                    fn_node.inputs["UseFW"].default_value = 1.0 if ft_fweight else 0.0
                    fn_node.inputs["FwFalloff"].default_value = ft_fw_falloff
                fbw = ctrl["face_bw_node"]
                if fbw is not None:
                    fbw.inputs["KeyDirRaw"].default_value = (kd_b.x, kd_b.y, kd_b.z)
                    fbw.inputs["KeyDirFlat"].default_value = (kd_flat_b.x, kd_flat_b.y, kd_flat_b.z)
                    fbw.inputs["FillDir"].default_value = (fd_b.x, fd_b.y, fd_b.z)
                    fbw.inputs["KeyLuma"].default_value = key_luma
                    fbw.inputs["FillLuma"].default_value = fill_luma
                    fbw.inputs["WorldLuma"].default_value = world_luma
                    fbw.inputs["ShadowWeight"].default_value = ft["ft_fshw"]
                    fbw.inputs["MouthLift"].default_value = ft["ft_mouth"]
                    fbw.inputs["Active"].default_value = 1.0 if face_active else 0.0
            elif ctrl.get("is_neck_vreg"):
                fn_node = ctrl["face_n_node"]
                fbw = ctrl["face_bw_node"]
                use_vreg_neck = (ft["ft_nmode"] == 5)
                if fn_node is not None:
                    fn_node.inputs["W1"].default_value = 0.0
                    fn_node.inputs["W2"].default_value = 0.0
                    fn_node.inputs["W3"].default_value = 0.0
                    fn_node.inputs["W4"].default_value = 0.0
                    fn_node.inputs["W5"].default_value = 1.0 if use_vreg_neck else 0.0
                    fn_node.inputs["Blend"].default_value = (ft["ft_nblend"] * 0.72) if use_vreg_neck else 0.0
                    fn_node.inputs["UseFW"].default_value = 0.0
                    fn_node.inputs["FwFalloff"].default_value = 1.0
                if fbw is not None:
                    fbw.inputs["KeyDirRaw"].default_value = (kd_b.x, kd_b.y, kd_b.z)
                    fbw.inputs["KeyDirFlat"].default_value = (kd_flat_b.x, kd_flat_b.y, kd_flat_b.z)
                    fbw.inputs["FillDir"].default_value = (fd_b.x, fd_b.y, fd_b.z)
                    fbw.inputs["KeyLuma"].default_value = key_luma
                    fbw.inputs["FillLuma"].default_value = fill_luma
                    fbw.inputs["WorldLuma"].default_value = world_luma
                    fbw.inputs["ShadowWeight"].default_value = 1.0
                    fbw.inputs["MouthLift"].default_value = 0.0
                    fbw.inputs["Active"].default_value = 1.0 if use_vreg_neck else 0.0

        # 5) Color management + Tonemapper override + ACES / 33^3 Inverse LUT flags
        do_aces_np = False
        inv_mode_np = ""
        if diag_mode > 0:
            vt, lk = "Standard", "None"
        elif bl_look == "false_color":
            vt, lk = LOOK_PRESETS["false_color"]
        elif mode == "albedo":
            vt, lk = "Standard", "None"
        elif tonemap_req == "linear":
            vt, lk = "Standard", "None"
        elif tonemap_req == "aces":
            vt, lk = "Standard", "None"
            do_aces_np = True
            if inv_lut:
                inv_mode_np = "aces"
        elif tonemap_req == "agx":
            vt, lk = "AgX", "None"
            if inv_lut:
                inv_mode_np = "agx"
        elif bl_look == "auto":
            vt, lk = ("AgX", "None") if agx_on else ("Standard", "None")
            if inv_lut and agx_on:
                inv_mode_np = "agx"
        else:
            vt, lk = LOOK_PRESETS[bl_look]

        need_np_post = (do_aces_np or bool(inv_mode_np)) and diag_mode == 0 and mode != "albedo"
        eff_ovl = ovl_on and diag_mode == 0 and mode not in ("albedo", "lighting")
        eff_diag1 = diag_mode == 1
        use_comp = eff_ovl or eff_diag1 or bool(inv_mode_np)
        scene.use_nodes = use_comp
        if use_comp and self.comp_ctrl:
            for tr, dx, dy in self.comp_ctrl["rad_nodes"]:
                tr.inputs["X"].default_value = dx * ovl_rad
                tr.inputs["Y"].default_value = dy * ovl_rad
            self.comp_ctrl["mr_edge"].inputs["From Min"].default_value = ovl_thr
            self.comp_ctrl["mr_edge"].inputs["From Max"].default_value = ovl_thr + 0.03
            self.comp_ctrl["ovl_str"].default_value = ovl_str if eff_ovl else 0.0
            self.comp_ctrl["ovl_col"].default_value = (ovl_col_lin[0], ovl_col_lin[1], ovl_col_lin[2], 1.0)
            self.comp_ctrl["diag1_fac"].default_value = 1.0 if eff_diag1 else 0.0
            self.comp_ctrl["alpha_bias"].default_value = 0.0 if (need_np_post and inv_mode_np) else 1.0

        scene.view_settings.view_transform = vt
        scene.view_settings.look = lk
        scene.view_settings.exposure = 0.0 if (mode == "albedo" or diag_mode > 0) else exposure_ev

        if fmt == "png":
            final_fmt, ext, mime = "PNG", ".png", "image/png"
        else:
            final_fmt, ext, mime = "WEBP", ".webp", "image/webp"

        self._tmp_seq += 1
        tmp_path = self.tmp_dir / f"mmd_bl_live_{os.getpid()}_{self._tmp_seq}{ext}"
        tmp_raw_path = self.tmp_dir / f"mmd_bl_raw_{os.getpid()}_{self._tmp_seq}.png"
        loaded_img = None
        try:
            if need_np_post:
                scene.render.image_settings.file_format = "PNG"
                scene.render.image_settings.color_mode = "RGBA"
                scene.render.filepath = str(tmp_raw_path)
                bpy.ops.render.render(write_still=True)

                loaded_img = bpy.data.images.load(str(tmp_raw_path), check_existing=False)
                iw, ih = loaded_img.size[0], loaded_img.size[1]
                buf = np.empty(iw * ih * 4, dtype=np.float32)
                loaded_img.pixels.foreach_get(buf)
                rgba = buf.reshape(ih, iw, 4)
                out_rgba = cg.apply_aces_and_inv_lut_np(rgba, do_aces_np, inv_mode_np, inv_lut_str)
                loaded_img.pixels.foreach_set(out_rgba.ravel())

                scene.view_settings.view_transform = "Standard"
                scene.view_settings.look = "None"
                scene.view_settings.exposure = 0.0
                scene.render.image_settings.file_format = final_fmt
                scene.render.image_settings.color_mode = "RGB"
                if final_fmt == "WEBP":
                    scene.render.image_settings.quality = webp_q
                loaded_img.save_render(str(tmp_path), scene=scene)
                img_bytes = tmp_path.read_bytes()
            else:
                scene.render.image_settings.file_format = final_fmt
                scene.render.image_settings.color_mode = "RGB"
                if final_fmt == "WEBP":
                    scene.render.image_settings.quality = webp_q
                scene.render.filepath = str(tmp_path)
                bpy.ops.render.render(write_still=True)
                img_bytes = tmp_path.read_bytes()
        finally:
            if loaded_img is not None:
                try:
                    bpy.data.images.remove(loaded_img, do_unlink=True)
                except Exception:
                    pass
            try:
                tmp_path.unlink(missing_ok=True)
                tmp_raw_path.unlink(missing_ok=True)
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
                p = state.pelvis_pivot_b
                payload = json.dumps({
                    "ok": True,
                    "engine": "blender-4.3-eevee-next",
                    "loadedSlug": state.loaded_slug,
                    "renderCount": state.render_count,
                    "characters": len(state.chars_by_slug),
                    "pelvisPivot": [round(float(p.x), 4), round(float(p.z), 4), round(float(-p.y), 4)],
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
                import traceback
                traceback.print_exc()
                box["error"] = str(exc)
            finally:
                done.set()
    except KeyboardInterrupt:
        pass
    finally:
        server.shutdown()


if __name__ == "__main__":
    main()
