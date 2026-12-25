"""Build pipeline for the Godot 4.7.2 WebGL2 Character Viewer & Debug Workbench.

1. Optimizes local/nm/{eve,tachy}.glb textures (<=1024px; opaque maps -> JPEG,
   hair/eyebrow/eyelash/eyeshadow/tearline/plastic alpha maps stay PNG).
2. Splits local/nm/fighter_motions.json (41 clips) into
   dist/assets/motions_manifest.json + dist/assets/clips/<role>__<clip>.json.
3. Stages a minimal clean Godot 4.7.2 Web project outside Git and exports
   WebGL2 single-threaded WASM into dist/godot/.
4. Injects the bidirectional JS <-> Godot postMessage bridge into dist/godot/index.html
   and copies web_debug/{index.html,style.css,app.js} into dist/.
"""
from __future__ import annotations

import json
import os
import re
import runpy
import shutil
import struct
import subprocess
import tempfile
import time
from pathlib import Path

WEB_DEBUG_DIR = Path(__file__).resolve().parent
DEMO_DIR = WEB_DEBUG_DIR.parent
PROJECT_ROOT = DEMO_DIR
SHOWCASE_DIR = DEMO_DIR.parent / "ezcloth_showcase"
LOCAL_NM = PROJECT_ROOT / "local" / "nm"
OUT_ROOT = Path(os.environ.get("WEB_VIEWER_OUT", PROJECT_ROOT / "local" / "nm-web"))
STAGE_DIR = OUT_ROOT / "_stage"
DIST_DIR = OUT_ROOT / "dist"
ASSETS_DIR = DIST_DIR / "assets"
CLIPS_DIR = ASSETS_DIR / "clips"
GODOT_OUT_DIR = DIST_DIR / "godot"
GODOT_BIN = Path(os.environ.get("GODOT_BIN", r"D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe"))
NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)

ALPHA_KEYWORDS = ("hair", "hr_", "tail", "brow", "lash", "shadow", "tear", "plastic", "alpha", "mask")
STAGE_FILES = [
    "arena.gd",
    "avatar.gd",
    "eyelash.gdshader",
    "ezcloth_hair.gd",
    "full_body.gd",
    "hair.gd",
    "hair_bangs.gdshader",
    "hair_core.gdshader",
    "hair_wisp.gdshader",
    "nutty.gd",
    "sb_motion.gd",
    "web_viewer.gd",
    "web_viewer.tscn",
]

BRIDGE_SNIPPET = r"""<style id="gd-touch-lock">
html, body, canvas {
  touch-action: none !important;
  overscroll-behavior: none !important;
  -webkit-user-select: none;
  user-select: none;
}
</style>
<script id="gd-workbench-bridge">
(function () {
  window.__gdCmdQueue = [];
  window.__gdDrainCmds = function () {
    if (!window.__gdCmdQueue.length) return "[]";
    var out = JSON.stringify(window.__gdCmdQueue);
    window.__gdCmdQueue.length = 0;
    return out;
  };
  window.__gdPushState = function (payload) {
    try {
      var data = typeof payload === "string" ? JSON.parse(payload) : payload;
      window.parent && window.parent.postMessage({ type: "gd_state", state: data }, "*");
    } catch (err) {
      console.error("gdPushState error:", err);
    }
  };
  window.addEventListener("message", function (ev) {
    var msg = ev.data;
    if (!msg || typeof msg !== "object") return;
    if (msg.type === "gd_cmd" && msg.cmd) {
      window.__gdCmdQueue.push(msg.cmd);
    } else if (msg.type === "gd_cmds" && Array.isArray(msg.cmds)) {
      for (var i = 0; i < msg.cmds.length; i++) window.__gdCmdQueue.push(msg.cmds[i]);
    }
  });
  window.addEventListener("wheel", function (e) {
    if (e.ctrlKey) {
      e.preventDefault();
      var zf = Math.exp(-e.deltaY * 0.008);
      pushCamDelta({ zoom_factor: zf });
    }
  }, { passive: false });
  function pushCamDelta(delta) {
    var q = window.__gdCmdQueue;
    var tail = q.length ? q[q.length - 1] : null;
    if (tail && tail.type === "set_camera" && tail._coalesce) {
      if (delta.zoom_factor !== undefined) tail.zoom_factor = (tail.zoom_factor || 1.0) * delta.zoom_factor;
      if (delta.orbit_dx !== undefined) tail.orbit_dx = (tail.orbit_dx || 0.0) + delta.orbit_dx;
      if (delta.orbit_dy !== undefined) tail.orbit_dy = (tail.orbit_dy || 0.0) + delta.orbit_dy;
      if (delta.pan_dy !== undefined) tail.pan_dy = (tail.pan_dy || 0.0) + delta.pan_dy;
      return;
    }
    var entry = { type: "set_camera", _coalesce: true };
    for (var k in delta) entry[k] = delta[k];
    q.push(entry);
  }
  function canvasPoint(touch) {
    var canvas = document.querySelector("canvas");
    if (!canvas) return {x: 0, y: 0};
    var rect = canvas.getBoundingClientRect();
    return {
      x: (touch.clientX - rect.left) / Math.max(1, rect.width),
      y: (touch.clientY - rect.top) / Math.max(1, rect.height)
    };
  }
  function pushPointer(phase, touch, dx, dy) {
    var p = canvasPoint(touch);
    window.__gdCmdQueue.push({type: "pointer", phase: phase, x: p.x, y: p.y, dx: dx || 0, dy: dy || 0});
  }
  var prevPinchDist = 0;
  var prevPinchMidY = 0;
  var prevSingle = null;
  var suppressSingle = false;
  function onTouchCapture(e) {
    var ts = e.touches;
    if (!ts) return;
    if (ts.length >= 2) {
      if (e.cancelable) e.preventDefault();
      e.stopImmediatePropagation();
      var t0 = ts[0], t1 = ts[1];
      var d = Math.hypot(t1.clientX - t0.clientX, t1.clientY - t0.clientY);
      var midY = (t0.clientY + t1.clientY) * 0.5;
      if (e.type === "touchmove" && prevPinchDist > 6 && d > 6) {
        pushCamDelta({ zoom_factor: d / prevPinchDist, pan_dy: midY - prevPinchMidY });
      }
      if (e.type === "touchstart") pushPointer("end", t0, 0, 0);
      prevPinchDist = d;
      prevPinchMidY = midY;
      prevSingle = null;
      suppressSingle = true;
    } else if (ts.length === 1) {
      if (e.cancelable) e.preventDefault();
      e.stopImmediatePropagation();
      var s0 = ts[0];
      if (suppressSingle) {
        return;
      }
      if (e.type === "touchstart") {
        prevSingle = { x: s0.clientX, y: s0.clientY };
        pushPointer("start", s0, 0, 0);
      } else if (e.type === "touchmove") {
        if (prevSingle) {
          pushPointer("move", s0, s0.clientX - prevSingle.x, s0.clientY - prevSingle.y);
        }
        prevSingle = { x: s0.clientX, y: s0.clientY };
      }
    } else {
      if (prevSingle) pushPointer("end", {clientX: prevSingle.x, clientY: prevSingle.y}, 0, 0);
      prevPinchDist = 0;
      prevPinchMidY = 0;
      prevSingle = null;
      suppressSingle = false;
    }
  }
  ["touchstart", "touchmove", "touchend", "touchcancel"].forEach(function (evName) {
    document.addEventListener(evName, onTouchCapture, { capture: true, passive: false });
  });
  ["gesturestart", "gesturechange", "gestureend"].forEach(function (evName) {
    window.addEventListener(evName, function (e) { e.preventDefault(); }, { passive: false });
  });
})();
</script>
"""


def _keep_png(name: str, color_type: int) -> bool:
    low = (name or "").lower()
    if any(k in low for k in ALPHA_KEYWORDS):
        return True
    # Explicit opaque PBR suffixes exported by prepare_character.py
    if any(tag in low for tag in ("_n", "_orm", "_d", "body_a", "back_a", "wire_a", "head_a", "suit")):
        return False
    return color_type in (4, 6)


def _ffmpeg_reencode(ff: str, raw: bytes, keep_png: bool, max_dim: int, tmp_dir: Path) -> tuple[bytes, str]:
    src = tmp_dir / "in.png"
    dst = tmp_dir / ("out.png" if keep_png else "out.jpg")
    src.write_bytes(raw)
    vf = f"scale='min({max_dim},iw)':'min({max_dim},ih)':force_original_aspect_ratio=decrease"
    if keep_png:
        cmd = [ff, "-hide_banner", "-loglevel", "error", "-y", "-i", str(src), "-vf", vf, "-compression_level", "6", str(dst)]
        mime = "image/png"
    else:
        cmd = [ff, "-hide_banner", "-loglevel", "error", "-y", "-i", str(src), "-vf", vf, "-q:v", "4", "-pix_fmt", "yuvj420p", str(dst)]
        mime = "image/jpeg"
    subprocess.run(cmd, check=True, creationflags=NO_WINDOW)
    return dst.read_bytes(), mime


def optimize_glb(src_path: Path, dst_path: Path, ff: str, max_dim: int = 1024) -> None:
    data = src_path.read_bytes()
    magic, version, _total_len = struct.unpack_from("<III", data, 0)
    assert magic == 0x46546C67 and version == 2, f"Invalid GLB: {src_path}"
    j_len, j_type = struct.unpack_from("<II", data, 12)
    assert j_type == 0x4E4F534A
    gltf = json.loads(data[20:20 + j_len].decode("utf-8"))
    b_off = 20 + j_len
    b_len, b_type = struct.unpack_from("<II", data, b_off)
    assert b_type == 0x004E4942
    bin_raw = data[b_off + 8:b_off + 8 + b_len]

    buffer_views = gltf.get("bufferViews", [])
    images = gltf.get("images", [])
    img_by_bv = {im["bufferView"]: im for im in images if "bufferView" in im}

    # Build new BIN preserving exact bufferView order.
    new_bin = bytearray()
    with tempfile.TemporaryDirectory() as td:
        tmp_dir = Path(td)
        for bv_idx, bv in enumerate(buffer_views):
            off = int(bv.get("byteOffset", 0))
            ln = int(bv["byteLength"])
            chunk = bin_raw[off:off + ln]
            if bv_idx in img_by_bv:
                im = img_by_bv[bv_idx]
                if chunk[:8] == b"\x89PNG\r\n\x1a\n" and len(chunk) >= 26:
                    w, h, _bd, ct = struct.unpack(">IIBB", chunk[16:26])
                    kp = _keep_png(im.get("name", ""), ct)
                    if (not kp) or max(w, h) > max_dim:
                        try:
                            out_b, new_mime = _ffmpeg_reencode(ff, chunk, kp, max_dim, tmp_dir)
                            if (not kp) or len(out_b) < len(chunk):
                                chunk = out_b
                                im["mimeType"] = new_mime
                        except subprocess.CalledProcessError as exc:
                            print(f"  WARN reencode failed {im.get('name', bv_idx)}: {exc}")
            # 4-byte align every bufferView.
            while len(new_bin) % 4 != 0:
                new_bin.append(0)
            bv["byteOffset"] = len(new_bin)
            bv["byteLength"] = len(chunk)
            new_bin.extend(chunk)

    while len(new_bin) % 4 != 0:
        new_bin.append(0)
    gltf["buffers"][0]["byteLength"] = len(new_bin)

    j_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(j_bytes) % 4 != 0:
        j_bytes += b" "

    total = 12 + 8 + len(j_bytes) + 8 + len(new_bin)
    out = bytearray()
    out.extend(struct.pack("<III", 0x46546C67, 2, total))
    out.extend(struct.pack("<II", len(j_bytes), 0x4E4F534A))
    out.extend(j_bytes)
    out.extend(struct.pack("<II", len(new_bin), 0x004E4942))
    out.extend(new_bin)
    dst_path.parent.mkdir(parents=True, exist_ok=True)
    dst_path.write_bytes(bytes(out))
    print(f"GLB {src_path.name} -> {dst_path.name}: {src_path.stat().st_size/1e6:.2f}MB -> {dst_path.stat().st_size/1e6:.2f}MB ({len(images)} imgs)")


def _categorize_clip(name: str) -> str:
    low = name.lower()
    if "idle" in low:
        return "Idle"
    if any(k in low for k in ("walk", "caution_bw")):
        return "Move"
    if any(k in low for k in ("evade", "dash", "caution_lw", "caution_rw")) and "attack" not in low:
        return "Step/Evade"
    if any(k in low for k in ("guard", "parry")) and "hit_" not in low and "strongattack" not in low and "parryslash" not in low:
        return "Guard/Parry"
    if any(k in low for k in ("result_", "groggy", "knockdown")):
        return "Hit/KO"
    return "Attack"


def _pretty_label(name: str) -> str:
    s = re.sub(r"^(P_Eve_Sword_Normal_|P_Eve_Tachy_Normal_|P_Eve_Sword_|P_Eve_Tachy_|P_Eve_|Eve_Sword_|Proto_Lockon_|M_Tachy_|Result_State_|Result_)", "", name)
    return s.replace("_", " ").strip()


def split_motions() -> None:
    src = LOCAL_NM / "fighter_motions.json"
    data = json.loads(src.read_text(encoding="utf-8"))
    CLIPS_DIR.mkdir(parents=True, exist_ok=True)
    manifest_clips = []
    for key in data["clipOrder"]:
        c = data["clips"][key]
        role = c["character"]
        sname = c.get("source_clip", key.split("/", 1)[-1])
        fname = f"{role}__{sname}.json"
        payload = {
            "schemaVersion": 1,
            "clipOrder": [key],
            "clips": {key: c},
        }
        (CLIPS_DIR / fname).write_text(json.dumps(payload, separators=(",", ":")), encoding="utf-8")
        manifest_clips.append({
            "key": key,
            "role": role,
            "source_clip": sname,
            "label": _pretty_label(sname),
            "category": _categorize_clip(sname),
            "duration": float(c["duration"]),
            "loop": bool(c["loop"]),
            "frames": len(c["frames"]),
            "file": f"clips/{fname}",
        })
    manifest = {
        "schemaVersion": 1,
        "totalClips": len(manifest_clips),
        "clips": manifest_clips,
    }
    (ASSETS_DIR / "motions_manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"MOTIONS split {len(manifest_clips)} clips -> {CLIPS_DIR}")


def export_godot_web() -> None:
    stage_demo = STAGE_DIR
    if STAGE_DIR.exists():
        shutil.rmtree(STAGE_DIR)
    stage_demo.mkdir(parents=True, exist_ok=True)
    GODOT_OUT_DIR.mkdir(parents=True, exist_ok=True)

    for fn in STAGE_FILES:
        src = DEMO_DIR / fn
        if not src.exists():
            raise FileNotFoundError(f"Missing demo file: {src}")
        shutil.copy2(src, stage_demo / fn)
        uid = DEMO_DIR / (fn + ".uid")
        if uid.exists():
            shutil.copy2(uid, stage_demo / (fn + ".uid"))

    helper = SHOWCASE_DIR / "addons/motion_studio_ezcloth/native/stage_web.py"
    runpy.run_path(str(helper))["stage_extension"](STAGE_DIR)

    stage_bg = STAGE_DIR / "addons" / "paragon_materials" / "runtime"
    stage_bg.mkdir(parents=True, exist_ok=True)
    for fn in ("paragon_studio_env.gd", "stage_background.gd", "stage_turntable.gd"):
        shutil.copy2(SHOWCASE_DIR / "addons" / "paragon_materials" / "runtime" / fn, stage_bg / fn)

    (STAGE_DIR / "project.godot").write_text(
        """config_version=5

[application]
config/name="MotionStudio-WebViewer"
run/main_scene="res://web_viewer.tscn"
config/features=PackedStringArray("4.7", "GL Compatibility")

[display]
window/size/viewport_width=1280
window/size/viewport_height=720
window/stretch/mode="canvas_items"

[input_devices]
pointing/emulate_mouse_from_touch=false

[rendering]
renderer/rendering_method="gl_compatibility"
environment/defaults/default_clear_color=Color(0.04, 0.06, 0.10, 1)
lights_and_shadows/directional_shadow/size=1024
lights_and_shadows/directional_shadow/size.mobile=1024
""",
        encoding="utf-8",
    )

    (STAGE_DIR / "export_presets.cfg").write_text(
        """[preset.0]
name="Web"
platform="Web"
runnable=true
export_filter="all_resources"
include_filter="*.gdshader"
exclude_filter=""
export_path=""
script_export_mode=0

[preset.0.options]
variant/extensions_support=true
variant/thread_support=false
vram_texture_compression/for_desktop=true
vram_texture_compression/for_mobile=false
html/export_icon=false
html/canvas_resize_policy=2
html/focus_canvas_on_start=true
progressive_web_app/enabled=false
""",
        encoding="utf-8",
    )

    print("GODOT import stage...")
    subprocess.run([str(GODOT_BIN), "--headless", "--path", str(STAGE_DIR), "--editor", "--import", "--quit"], check=True, creationflags=NO_WINDOW)
    print("GODOT export Web release...")
    out_html = GODOT_OUT_DIR / "index.html"
    subprocess.run([str(GODOT_BIN), "--headless", "--path", str(STAGE_DIR), "--export-release", "Web", str(out_html)], check=True, creationflags=NO_WINDOW)
    if not out_html.is_file() or not (GODOT_OUT_DIR / "index.wasm").is_file() or not (GODOT_OUT_DIR / "index.pck").is_file():
        raise RuntimeError("Godot Web export missing required files (index.html/index.wasm/index.pck)")

    html = out_html.read_text(encoding="utf-8")
    if 'id="gd-workbench-bridge"' not in html:
        if "</head>" in html:
            html = html.replace("</head>", BRIDGE_SNIPPET + "</head>", 1)
        else:
            html = BRIDGE_SNIPPET + html
        out_html.write_text(html, encoding="utf-8")

    for fn in ("index.wasm", "index.side.wasm", "ezcloth.wasm", "index.pck", "index.js", "index.html"):
        p = GODOT_OUT_DIR / fn
        if p.exists():
            print(f"  WEB {fn}: {p.stat().st_size / 1e6:.2f} MB")


def copy_frontend() -> None:
    DIST_DIR.mkdir(parents=True, exist_ok=True)
    shared = SHOWCASE_DIR / "demo" / "web_debug"
    (DIST_DIR / "replay").mkdir(exist_ok=True)
    for name in ("tuning.js", "tuning.css"):
        shutil.copy2(shared / name, DIST_DIR / "replay" / name)
    shutil.copy2(WEB_DEBUG_DIR / "paragon.js", DIST_DIR / "replay" / "paragon.js")
    ver = str(int(time.time()))
    for fn in ("index.html", "style.css", "app.js"):
        src = WEB_DEBUG_DIR / fn
        dst = DIST_DIR / fn
        if fn == "index.html":
            html = src.read_text(encoding="utf-8")
            for name in ("tuning.js", "tuning.css", "paragon.js"):
                html = html.replace(f'"replay/{name}"', f'"replay/{name}?v={ver}"')
            html = html.replace('href="style.css"', f'href="style.css?v={ver}"')
            html = html.replace('src="app.js"', f'src="app.js?v={ver}"')
            html = html.replace('src="/godot/index.html"', f'src="/godot/index.html?v={ver}"')
            html = html.replace('data-engine="/engine/index.html?live=1"', f'data-engine="/engine/index.html?live=1&v={ver}"')
            dst.write_text(html, encoding="utf-8")
        else:
            shutil.copy2(src, dst)
    print(f"FRONTEND copied -> {DIST_DIR} (v={ver})")


def include_paragon(source: Path) -> None:
    """Install the second engine and its data under the NM workbench."""
    if not (source / "engine" / "index.pck").is_file():
        raise FileNotFoundError(f"Set PARAGON_DIST to the existing EzCloth web dist folder: {source}")
    if source.resolve() == DIST_DIR.resolve():
        raise ValueError("Build the NM and Paragon exports in separate output folders")
    for name in ("engine", "live", "paragon_textures"):
        shutil.copytree(source / name, DIST_DIR / name, dirs_exist_ok=True)
    for data in (source / "replay").glob("*.bin"):
        shutil.copy2(data, DIST_DIR / "replay" / data.name)
    entry = DIST_DIR / "index.html"
    html = entry.read_text(encoding="utf-8").replace('data-paragon="0"', 'data-paragon="1"')
    entry.write_text(html, encoding="utf-8")
    # Older bookmarks always open the common workbench, preserving the clip.
    (DIST_DIR / "replay.html").write_text(
        '<!doctype html><meta charset="utf-8"><script>'
        'const q=new URLSearchParams(location.search);'
        'if(!q.has("id"))q.set("id",location.hash==="#shogun"?"countess_shogun":"sparrow_rogue");'
        'location.replace("/?"+q+location.hash)</script>', encoding="utf-8")


def main() -> None:
    skip_glb = "--skip-glb" in os.sys.argv
    skip_godot = "--skip-godot" in os.sys.argv
    DIST_DIR.mkdir(parents=True, exist_ok=True)
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)
    if not skip_glb:
        import imageio_ffmpeg
        ff = imageio_ffmpeg.get_ffmpeg_exe()
        optimize_glb(LOCAL_NM / "eve.glb", ASSETS_DIR / "eve_web.glb", ff, 1024)
        optimize_glb(LOCAL_NM / "tachy.glb", ASSETS_DIR / "tachy_web.glb", ff, 1024)
    split_motions()
    if not skip_godot:
        export_godot_web()
    copy_frontend()
    if "--paragon" in os.sys.argv:
        include_paragon(Path(os.environ.get("PARAGON_DIST", PROJECT_ROOT / "local" / "ezcloth-web" / "dist")))
    print(f"BUILD_WEB_DONE dist={DIST_DIR}")


if __name__ == "__main__":
    main()
