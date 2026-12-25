"""Extract original TEN_02 / TEN_03 diffuse PNGs, UVs, and unwelded render geometry
from FemaleCharacterStudio/phaseM-motion-compare.html into local/ten_0x.render.json
so the unified Godot WebGL2 viewer can render textured, alpha-capable TEN avatars
directly with EzClothSolver WASM (no .proxy.json or .tenmotion required).
"""
from __future__ import annotations

import json
import math
import re
from pathlib import Path

FCS_HTML = Path(r"D:\Github\output\MotionStudio\ten-havok-20261220\FemaleCharacterStudio\phaseM-motion-compare.html")
LOCAL_DIR = Path(__file__).resolve().parents[1] / "local"


def main() -> None:
    html = FCS_HTML.read_text(encoding="utf-8")
    match = re.search(r'<script [^>]*id="records"[^>]*>(.*?)</script>', html, re.S)
    if not match:
        raise RuntimeError(f"Could not find records JSON in {FCS_HTML}")
    records = json.loads(match.group(1))
    textures: dict[str, str] = records["textures"]

    for ci, char_id in enumerate(("ten_02", "ten_03")):
        ten_path = LOCAL_DIR / f"{char_id}.json"
        ten_data = json.loads(ten_path.read_bytes())
        mc = records["chars"][ci]
        mc_parts = {p["name"]: p for p in mc["parts"]}

        out_parts: dict[str, dict] = {}
        for part in ten_data["parts"]:
            name = part["name"]
            if name not in mc_parts:
                raise KeyError(f"{char_id} missing part {name} in source HTML")
            mp = mc_parts[name]
            tex_key = mp.get("tex", "")
            tex_b64 = textures.get(tex_key, "")
            if not tex_b64:
                raise KeyError(f"{char_id}/{name} missing texture {tex_key}")

            raw_p = mp["p"]
            vcount = len(raw_p) // 3
            raw_j = mp["j"]
            raw_w = mp["w"]
            norm_w: list[float] = []
            for v in range(vcount):
                ws = raw_w[4 * v : 4 * v + 4]
                total = sum(ws)
                if total <= 0.0:
                    raise ValueError(f"Invalid skin weights on {char_id}/{name} v={v}")
                norm_w.extend(round(x / total, 8) for x in ws)

            entry: dict = {
                "vertices": raw_p,
                "uvs": mp["uv"],
                "indices": mp["ix"],
                "joints": raw_j,
                "weights": norm_w,
                "texture_b64": tex_b64,
            }

            if part["kind"] != "body":
                wv = part["vertices"]
                wpts = [(wv[i], wv[i + 1], wv[i + 2]) for i in range(0, len(wv), 3)]
                wmap = {pt: idx for idx, pt in enumerate(wpts)}
                render_map: list[int] = []
                max_err = 0.0
                for v in range(vcount):
                    pt = (raw_p[3 * v], raw_p[3 * v + 1], raw_p[3 * v + 2])
                    idx = wmap.get(pt)
                    if idx is None:
                        best_i = 0
                        best_d2 = float("inf")
                        for wi, wpt in enumerate(wpts):
                            d2 = (pt[0] - wpt[0]) ** 2 + (pt[1] - wpt[1]) ** 2 + (pt[2] - wpt[2]) ** 2
                            if d2 < best_d2:
                                best_d2 = d2
                                best_i = wi
                        err = math.sqrt(best_d2)
                        if err >= 0.001:
                            raise ValueError(f"{char_id}/{name} v={v} weld mismatch {err:.6f}m")
                        max_err = max(max_err, err)
                        idx = best_i
                    render_map.append(idx)
                entry["render_map"] = render_map
                print(f"  {char_id}/{name}: v={vcount} -> welded={len(wpts)} max_err={max_err:.6f}m")
            else:
                print(f"  {char_id}/{name}: body v={vcount}")

            out_parts[name] = entry

        out_path = LOCAL_DIR / f"{char_id}.render.json"
        out_path.write_text(
            json.dumps({"name": ten_data["name"], "parts": out_parts}, separators=(",", ":")),
            encoding="utf-8",
        )
        print(f"WROTE {out_path} ({out_path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
