"""Extract 41 playable fighting-game Eve & Tachy animations with in-place Root Motion.

Reads ActorX .psa files under D:/Github/output/MotionStudio/incoming/character_pack/psa_fighter/
and outputs compact 30fps JSON to local/nm/fighter_motions.json.
Keys are scoped as "eve/<clip>" and "tachy/<clip>" so shared reaction clip names never collide.
Extracts per-frame forward displacement into "rm" and keeps the character horizontally centered
at (X=0, Z=0) for clean 2.5D fighting-game pushboxes and cancel transitions.
"""
from __future__ import annotations

import hashlib
import json
import struct
import sys
from pathlib import Path

BLENDERLIB = Path(r"C:\Temp\BladeDemo-REA\blenderlib")
if str(BLENDERLIB) not in sys.path:
    sys.path.insert(0, str(BLENDERLIB))

import numpy as np

DEMO_DIR = Path(__file__).resolve().parent
LOCAL_DIR = DEMO_DIR.parents[2] / "local" / "nm"
ARCHIVE_DIR = Path(r"D:\Github\output\MotionStudio\incoming\character_pack")
PSA_DIR = ARCHIVE_DIR / "psa_fighter"

HAIR_PREFIXES = ("Ab-TL-Hair", "Ab_Hair_", "EzHair_", "Ab-Hair")

# Proper right-handed rotation (+1 det): UE-RH (X=fwd, Y=left, Z=up) -> Godot (X=left, Y=up, Z=fwd)
P_UE_TO_GODOT = np.array([
    [0.0, 1.0, 0.0],
    [0.0, 0.0, 1.0],
    [1.0, 0.0, 0.0],
], dtype=np.float64)

CLIP_SPECS = [
    # (role, clip_name, is_loop)
    ("eve", "Eve_Sword_Beta_Idle", True),
    ("eve", "Proto_Lockon_Walk_Forward", True),
    ("eve", "Proto_Lockon_Walk_Backward", True),
    ("eve", "Proto_Lockon_Evade_Forward", False),
    ("eve", "Proto_Lockon_Evade_Backward", False),
    ("eve", "Proto_Lockon_Evade_Left", False),
    ("eve", "Proto_Lockon_Evade_Right", False),
    ("eve", "P_Eve_Sword_Normal_LightAttack1_Connect1_Rfront", False),
    ("eve", "P_Eve_Sword_Normal_LIghtAttack2_2", False),
    ("eve", "P_Eve_Sword_Normal_LIghtAttack3_2", False),
    ("eve", "Eve_Sword_CrescentSlash", False),
    ("eve", "P_Eve_Sword_Normal_DashAttackCombo2", False),
    ("eve", "Eve_Sword_DoubleParry_Loop", True),
    ("eve", "P_Eve_Guard_Hit_Strong_Back", False),
    ("eve", "P_Eve_Sword_Normal_JustParryLeft", False),
    ("eve", "P_Eve_Sword_JustParry_StrongAttack1", False),
    ("eve", "Result_Hit_Stand_Light_Bw", False),
    ("eve", "Result_Hit_Stand_Strong_Bw", False),
    ("eve", "Result_Groggy_Start", False),
    ("eve", "Result_State_KnockDown_S_Bw", False),
    ("eve", "Result_Hit_JustParry", False),
    # Tachy (20 clips)
    ("tachy", "P_Eve_Tachy_Idle", True),
    ("tachy", "P_Eve_Tachy_Battle_Walk", True),
    ("tachy", "Result_Hit_JustParry", False),
    ("tachy", "Result_Hit_Stand_Light_Bw", False),
    ("tachy", "Result_Hit_Stand_Strong_Bw", False),
    ("tachy", "Result_State_Groggy_S", False),
    ("tachy", "Result_State_KnockDown_S_Bw", False),
    ("tachy", "P_Eve_Tachy_Normal_LightAttack1", False),
    ("tachy", "P_Eve_Tachy_Normal_LightAttack2", False),
    ("tachy", "P_Eve_Tachy_Normal_LightAttack3", False),
    ("tachy", "P_Eve_Tachy_Normal_DashAttack1", False),
    ("tachy", "P_Eve_Tachy_Normal_Guard1_L", True),
    ("tachy", "P_Eve_Tachy_Guard_Hit_Strong_Back", False),
    ("tachy", "M_Tachy_Caution_Bw", True),
    ("tachy", "M_Tachy_Caution_Lw", False),
    ("tachy", "M_Tachy_Caution_Rw", False),
    ("tachy", "M_Tachy_Dash", False),
    ("tachy", "M_Tachy_BackDashChain", False),
    ("tachy", "M_Tachy_StrongSlash", False),
    ("tachy", "M_Tachy_ParrySlash", False),
]


def q_norm(q: np.ndarray) -> np.ndarray:
    n = float(np.linalg.norm(q))
    return q / n if n > 1e-8 else np.array([0.0, 0.0, 0.0, 1.0], dtype=np.float64)


def q_to_mat(q: np.ndarray) -> np.ndarray:
    x, y, z, w = q_norm(q)
    return np.array([
        [1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - z * w), 2.0 * (x * z + y * w)],
        [2.0 * (x * y + z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - x * w)],
        [2.0 * (x * z - y * w), 2.0 * (y * z + x * w), 1.0 - 2.0 * (x * x + y * y)],
    ], dtype=np.float64)


def mat_to_q(R: np.ndarray) -> np.ndarray:
    tr = float(R[0, 0] + R[1, 1] + R[2, 2])
    if tr > 0.0:
        s = np.sqrt(tr + 1.0) * 2.0
        q = np.array([(R[2, 1] - R[1, 2]) / s, (R[0, 2] - R[2, 0]) / s, (R[1, 0] - R[0, 1]) / s, 0.25 * s])
    elif R[0, 0] > R[1, 1] and R[0, 0] > R[2, 2]:
        s = np.sqrt(1.0 + R[0, 0] - R[1, 1] - R[2, 2]) * 2.0
        q = np.array([0.25 * s, (R[0, 1] + R[1, 0]) / s, (R[0, 2] + R[2, 0]) / s, (R[2, 1] - R[1, 2]) / s])
    elif R[1, 1] > R[2, 2]:
        s = np.sqrt(1.0 + R[1, 1] - R[0, 0] - R[2, 2]) * 2.0
        q = np.array([(R[0, 1] + R[1, 0]) / s, 0.25 * s, (R[1, 2] + R[2, 1]) / s, (R[0, 2] - R[2, 0]) / s])
    else:
        s = np.sqrt(1.0 + R[2, 2] - R[0, 0] - R[1, 1]) * 2.0
        q = np.array([(R[0, 2] + R[2, 0]) / s, (R[1, 2] + R[2, 1]) / s, 0.25 * s, (R[1, 0] - R[0, 1]) / s])
    return q_norm(q)


def q_mul(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ], dtype=np.float64)


def q_conj(q: np.ndarray) -> np.ndarray:
    return np.array([-q[0], -q[1], -q[2], q[3]], dtype=np.float64)


def read_psa(path: Path):
    data = path.read_bytes()
    off = 0
    bones, anims, keys = [], [], None
    while off < len(data):
        cid = data[off:off + 20].rstrip(b"\x00").decode("ascii", errors="ignore")
        flags, size, count = struct.unpack_from("<iii", data, off + 20)
        off += 32
        body = data[off:off + size * count]
        off += size * count
        if cid == "BONENAMES":
            for i in range(count):
                rec = body[i * size:(i + 1) * size]
                name = rec[:64].rstrip(b"\x00").decode("ascii", errors="ignore")
                _, _, pi = struct.unpack_from("<iii", rec, 64)
                qx, qy, qz, qw, px, py, pz = struct.unpack_from("<7f", rec, 76)
                bones.append({"name": name, "parent": pi, "ref_p": np.array([px, py, pz], dtype=np.float64), "ref_q": np.array([qx, qy, qz, qw], dtype=np.float64)})
        elif cid == "ANIMINFO":
            for i in range(count):
                rec = body[i * size:(i + 1) * size]
                name = rec[:64].rstrip(b"\x00").decode("ascii", errors="ignore")
                tb, _ = struct.unpack_from("<ii", rec, 128)
                rate = struct.unpack_from("<f", rec, 148)[0]
                first, num = struct.unpack_from("<ii", rec, 160)
                anims.append({"name": name, "total_bones": tb, "rate": rate, "first": first, "num_frames": num})
        elif cid == "ANIMKEYS":
            keys = np.frombuffer(body, dtype=np.float32).reshape((count, 8))
    return bones, anims, keys


def read_glb_skeleton(glb_path: Path):
    with open(glb_path, "rb") as f:
        f.read(12)
        clen, _ = struct.unpack("<I4s", f.read(8))
        gltf = json.loads(f.read(clen))
    nodes = gltf["nodes"]
    skin = gltf["skins"][0]
    joint_set = set(skin["joints"])
    parent_map = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent_map[c] = i
    local, world = {}, {}

    def get_local(i):
        n = nodes[i]
        M = np.eye(4, dtype=np.float64)
        if "rotation" in n:
            M[:3, :3] = q_to_mat(np.array(n["rotation"], dtype=np.float64))
        if "translation" in n:
            M[:3, 3] = np.array(n["translation"], dtype=np.float64)
        return M

    def get_world(i):
        if i in world:
            return world[i]
        M = get_local(i)
        p = parent_map.get(i)
        if p is not None and p in joint_set:
            M = get_world(p) @ M
        world[i] = M
        return M

    for i in skin["joints"]:
        nm = nodes[i].get("name")
        if nm:
            p = parent_map.get(i)
            pname = nodes[p]["name"] if (p is not None and p in joint_set) else ""
            lm = get_local(i)
            local[nm] = {"parent": pname, "mat": lm, "pos": lm[:3, 3], "quat": mat_to_q(lm[:3, :3])}
            get_world(i)
    return local, {nodes[i]["name"]: world[i] for i in skin["joints"] if nodes[i].get("name")}


def convert_clip(role: str, clip_name: str, is_loop: bool, glb_local: dict, glb_world: dict):
    matches = list((PSA_DIR / role).rglob(f"{clip_name}.psa"))
    if not matches:
        raise FileNotFoundError(f"Missing PSA: {role}/{clip_name}")
    psa_path = matches[0]
    bones, anims, keys = read_psa(psa_path)
    info = anims[0]
    n_bones = len(bones)
    n_frames = info["num_frames"]
    keys = keys[:n_frames * n_bones].reshape((n_frames, n_bones, 8))

    # Source fps heuristic matching Pak exports (30fps for PC/NPC, 60fps for >240f boss clips).
    if clip_name in ("M_Tachy_StrongSlash", "M_Tachy_ComboAttack") or n_frames > 240:
        src_fps = 60.0
    else:
        src_fps = 30.0
    duration = float(max(1, n_frames - 1)) / src_fps
    out_fps = 30.0
    step = max(1, int(round(src_fps / out_fps)))
    sample_indices = list(range(0, n_frames, step))
    if sample_indices[-1] != n_frames - 1:
        sample_indices.append(n_frames - 1)

    q_p = mat_to_q(P_UE_TO_GODOT)
    idx_map = {b["name"]: i for i, b in enumerate(bones)}
    export_bones = [bn for bn in glb_local.keys() if bn in idx_map and not bn.startswith(HAIR_PREFIXES)]

    # Auto-retarget scale from leg lengths (handles boss CH_M_NA_21 -> NPC Tachy seamlessly).
    psa_leg, glb_leg = 0.0, 0.0
    for bn in ("Bip001-L-Calf", "Bip001-L-Foot"):
        if bn in idx_map and bn in glb_local:
            psa_leg += float(np.linalg.norm(bones[idx_map[bn]]["ref_p"])) * 0.01
            glb_leg += float(np.linalg.norm(glb_local[bn]["pos"]))
    retarget_scale = (glb_leg / psa_leg) if psa_leg > 0.2 else 1.0
    is_retargeted = abs(1.0 - retarget_scale) > 0.03
    if not is_retargeted:
        retarget_scale = 1.0

    i_root = idx_map["Root"]
    i_bip = idx_map["Bip001"]

    def eval_pelvis_head_feet(fi: int):
        tw = {}
        for bn in glb_local.keys():
            pname = glb_local[bn]["parent"]
            if bn in idx_map:
                i = idx_map[bn]
                fp = keys[fi, i, :3].astype(np.float64)
                fq = keys[fi, i, 3:7].astype(np.float64)
                q_ue = q_norm(fq if i == 0 else q_conj(fq))
                M = np.eye(4, dtype=np.float64)
                if i == 0:
                    M[:3, :3] = P_UE_TO_GODOT @ q_to_mat(q_ue)
                    M[:3, 3] = P_UE_TO_GODOT @ (fp * 0.01)
                else:
                    M[:3, :3] = q_to_mat(q_ue)
                    M[:3, 3] = glb_local[bn]["pos"] if bn != "Bip001" else (fp * 0.01 * retarget_scale)
            else:
                M = glb_local[bn]["mat"]
            if pname and pname in tw:
                M = tw[pname] @ M
            tw[bn] = M
        return (
            tw["Bip001-Pelvis"][:3, 3],
            tw["Bip001-Head"][:3, 3],
            min(float(tw["Bip001-L-Foot"][1, 3]), float(tw["Bip001-R-Foot"][1, 3])),
        )

    pel_all, hd_all, foot_all = [], [], []
    for fi in sample_indices:
        pel, hd, fy = eval_pelvis_head_feet(fi)
        pel_all.append(pel)
        hd_all.append(hd)
        foot_all.append(fy)

    ankle_ref = float(glb_world["Bip001-L-Foot"][1, 3])
    y_ground_bias = (ankle_ref - foot_all[0]) if is_retargeted else 0.0

    # In-place anchoring: subtract per-frame pelvis XZ from Root so character stays centered at (X=0, Z=0),
    # and export per-frame forward displacement along +Z as "rm".
    frames_out = []
    prev_pz = float(pel_all[0][2])
    total_rm = 0.0
    for si, fi in enumerate(sample_indices):
        t_r = P_UE_TO_GODOT @ (keys[fi, i_root, :3].astype(np.float64) * 0.01)
        bip_local = keys[fi, i_bip, :3].astype(np.float64) * 0.01 * retarget_scale
        pel = pel_all[si]
        pz = float(pel[2])
        # Loop wrapping is handled by the motion graph. Keep each stride's travel.
        rm_z = 0.0 if si == 0 else (pz - prev_pz)
        prev_pz = pz
        total_rm += rm_z
        # Center Root XZ so pelvis stays at (0, *, 0) in clip space.
        root_pos = [
            round(float(t_r[0] - pel[0]), 4),
            round(float(t_r[1] + y_ground_bias), 4),
            round(float(t_r[2] - pel[2]), 4),
        ]
        bip_out = [round(float(bip_local[0]), 4), round(float(bip_local[1]), 4), round(float(bip_local[2]), 4)]
        quats = []
        for bn in export_bones:
            i = idx_map[bn]
            fq = q_norm(keys[fi, i, 3:7].astype(np.float64))
            qg = q_norm(q_mul(q_p, fq) if i == 0 else q_conj(fq))
            quats.append([round(float(qg[0]), 4), round(float(qg[1]), 4), round(float(qg[2]), 4), round(float(qg[3]), 4)])
        frames_out.append({"rp": root_pos, "bp": bip_out, "q": quats, "rm": round(rm_z, 5)})

    min_fy = min(foot_all) + y_ground_bias
    start_hy = float(hd_all[0][1]) + y_ground_bias
    print(f"  {role:5s}/{clip_name:48s} src={n_frames:3d}@{src_fps:.0f} -> {len(sample_indices):3d}f ({duration:.2f}s) sc={retarget_scale:.3f} yb={y_ground_bias:+.3f} rm={total_rm:+.2f}m hd={start_hy:.2f} fy_min={min_fy:+.2f}")
    return {
        "character": role,
        "source_clip": clip_name,
        "loop": is_loop,
        "fps": out_fps,
        "duration": round(duration, 4),
        "source_frames": n_frames,
        "retarget_scale": round(retarget_scale, 4),
        "total_rm_fwd_m": round(total_rm, 4),
        "bones": export_bones,
        "frames": frames_out,
    }


def main() -> None:
    eve_local, eve_world = read_glb_skeleton(LOCAL_DIR / "eve.glb")
    tachy_local, tachy_world = read_glb_skeleton(LOCAL_DIR / "tachy.glb")
    clips, order = {}, []
    for role, clip_name, is_loop in CLIP_SPECS:
        key = f"{role}/{clip_name}"
        loc = eve_local if role == "eve" else tachy_local
        wld = eve_world if role == "eve" else tachy_world
        clips[key] = convert_clip(role, clip_name, is_loop, loc, wld)
        order.append(key)

    payload = {
        "schemaVersion": 1,
        "source": "C:/Temp/BladeDemo/SB/Content/Paks (ActorX PSA via CUE4Parse-Conversion 1.2.1)",
        "clipOrder": order,
        "clips": clips,
    }
    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    out_path = LOCAL_DIR / "fighter_motions.json"
    text = json.dumps(payload, separators=(",", ":"))
    out_path.write_text(text, encoding="utf-8")
    ARCHIVE_DIR.mkdir(parents=True, exist_ok=True)
    (ARCHIVE_DIR / "fighter_motions.json").write_text(text, encoding="utf-8")
    digest = hashlib.sha256(out_path.read_bytes()).hexdigest()
    print(f"\nEXPORTED {out_path} ({out_path.stat().st_size / 1e6:.2f} MB, {len(order)} clips, sha256={digest[:16]}...)")

    mpath = ARCHIVE_DIR / "manifest.json"
    if mpath.exists():
        m = json.loads(mpath.read_text(encoding="utf-8"))
        m["fighter_motions"] = {
            "file": "fighter_motions.json",
            "clip_count": len(order),
            "size_bytes": out_path.stat().st_size,
            "sha256": digest,
        }
        mpath.write_text(json.dumps(m, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
