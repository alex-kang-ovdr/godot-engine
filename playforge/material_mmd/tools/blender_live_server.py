"""Persistent Blender 4.3 EEVEE Next live render HTTP server.

Runs strictly on Blender's main thread (--background) and keeps the active
character scene cached in memory so lighting/option tweaks render in ~300 ms.
"""
import json
import math
import os
import sys
import tempfile
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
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
        self.world_sky_on = None
        self.world_sky_off = None
        self.key_data = None
        self.fill_data = None
        self.key_obj = None
        self.mat_records = []
        self.outline_objs = []
        self.outline_mesh_records = []
        self.current_outline_scale = 1.0
        self.cam_d = None
        self.cam_o = None

        fd, tmp_dir = None, Path(tempfile.gettempdir())
        self.tmp_dir = tmp_dir
        self._tmp_seq = 0
        del fd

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

        outline_mat = ref.make_outline_material(
            "CanonicalOutline", defaults.get("outline_color", [0.09, 0.06, 0.08])
        )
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
                    mat_cache[orig_name] = (new_m, has_out)
                    mat_records.append((new_m, em_node, mode_sockets))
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
        self.world_sky_on = world_sky_on
        self.world_sky_off = world_sky_off
        self.key_data = key_data
        self.fill_data = fill_data
        self.key_obj = key_obj
        self.mat_records = mat_records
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

    def _apply_light_direction(self, key_yaw_deg: float, key_pitch_deg: float) -> None:
        if abs(key_yaw_deg) <= 0.01 and abs(key_pitch_deg) <= 0.01:
            kr = self.lighting.get("key_rot_deg", [52.0, 0.0, -32.0])
            self.key_obj.rotation_euler = (
                math.radians(float(kr[0])),
                math.radians(float(kr[1])),
                math.radians(float(kr[2])),
            )
            return
        # Match mmd_studio_viewer.gd rotation in Godot Y-up space, then map back to Blender Z-up.
        g_up = Vector((0.0, 1.0, 0.0))
        d = Vector(self.lighting.get("key_dir_godot", [0.417574, 0.615661, 0.668265])).normalized()
        d = Matrix.Rotation(math.radians(key_yaw_deg), 3, g_up) @ d
        if abs(key_pitch_deg) > 0.01:
            right = g_up.cross(d)
            if right.length_squared > 1e-4:
                d = Matrix.Rotation(math.radians(key_pitch_deg), 3, right.normalized()) @ d
        d.y = clampf(d.y, -0.95, 0.95)
        d.normalize()
        # Inverse of export_cartoon_glbs.py: lg = (lb.x, lb.z, -lb.y) => lb = (lg.x, -lg.z, lg.y)
        d_b = Vector((d.x, -d.z, d.y)).normalized()
        up_axis = "Y" if abs(d_b.y) < 0.98 else "X"
        self.key_obj.rotation_euler = (-d_b).to_track_quat("-Z", up_axis).to_euler()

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

        key_on = g("key", "1") != "0"
        sky_on = g("sky", "1") != "0"
        agx_on = g("agx", "0") == "1"
        outline_on = g("outline", "1") != "0"
        outline_scale = clampf(float(g("outline_scale", "1.0")), 0.0, 4.0)
        key_yaw_deg = clampf(float(g("key_yaw_deg", "0.0")), -180.0, 180.0)
        key_pitch_deg = clampf(float(g("key_pitch_deg", "0.0")), -45.0, 45.0)
        samples = int(clampf(float(g("samples", "16")), 4.0, 32.0))
        fmt = g("fmt", "webp").lower()
        q_raw = float(g("q", "0.92"))
        webp_q = int(round(clampf(q_raw * 100.0 if q_raw <= 1.0 else q_raw, 50.0, 100.0)))

        bl_look = g("bl_look", "auto").lower()
        if bl_look not in LOOK_PRESETS:
            bl_look = "auto"
        bl_sun_angle = clampf(float(g("bl_sun_angle", "0.53")), 0.1, 30.0)
        bl_key_scale = clampf(float(g("bl_key_scale", "1.0")), 0.2, 2.5)
        bl_fill = g("bl_fill", "1") != "0"
        bl_shadow = g("bl_shadow", "1") != "0"
        bl_jitter = g("bl_jitter", "0") == "1"
        bl_sfilter = clampf(float(g("bl_sfilter", "1.0")), 0.0, 4.0)

        scene = bpy.context.scene

        # Apply material mode and outlines
        ref.set_view_mode(self.mat_records, self.outline_objs, mode)
        hide_out = (not outline_on) or (mode in ("albedo", "lighting")) or (outline_scale <= 0.001)
        for obj in self.outline_objs:
            obj.hide_render = hide_out
        if not hide_out:
            self._apply_outline_scale(outline_scale)

        # Apply lighting & shadows
        self._apply_light_direction(key_yaw_deg, key_pitch_deg)
        self.key_data.energy = (self.base_key_energy * bl_key_scale) if key_on else 0.0
        self.fill_data.energy = self.base_fill_energy if (key_on and bl_fill) else 0.0
        self.key_data.angle = math.radians(bl_sun_angle)
        self.key_data.use_shadow = bl_shadow
        self.key_data.use_shadow_jitter = bl_jitter
        self.key_data.shadow_filter_radius = bl_sfilter
        scene.world = self.world_sky_on if sky_on else self.world_sky_off

        # Apply color management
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

        # Apply camera shot
        shot = shots[view_name]
        self.cam_d.lens = float(shot["lens_mm"])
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


def make_handler(state: LiveBlenderState):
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
            try:
                q = parse_qs(parsed.query, keep_blank_values=False)
                code, mime, data, extra = state.render(q)
                self._send(code, mime, data, extra)
            except Exception as exc:
                err = json.dumps({"ok": False, "error": str(exc)}).encode("utf-8")
                self._send(500, "application/json; charset=utf-8", err)

    return Handler


def main():
    port, assets_root, warm_slug = parse_args()
    state = LiveBlenderState(assets_root)
    if warm_slug and warm_slug in state.chars_by_slug:
        state.load_character(warm_slug)
        # Pre-compile EEVEE Next shaders once so the first interactive request is fast.
        state.render({"slug": [warm_slug], "view": ["face"], "mode": ["lit"], "samples": ["8"], "fmt": ["webp"]})
    server = HTTPServer(("127.0.0.1", port), make_handler(state))
    server.allow_reuse_address = True
    print(f"BLENDER_LIVE_SERVER_READY http://127.0.0.1:{port}/ warm={state.loaded_slug}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
