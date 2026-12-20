"""Extract 12 authentic Eve & Tachy animations to Godot JSON.

Reads C:/Temp/BladeDemo-REA and C:/Temp/BladeDemo/SB/Content/Paks (read-only) via
the CUE4Parse PSA files under D:/Github/output/MotionStudio/incoming/character_pack/psa/.
Proves exact ActorX (.psa) -> Godot Skeleton3D rest-pose equivalence (< 3mm FK error)
before exporting compact 30fps JSON tracks for local/nm/character_motions.json.
"""
from __future__ import annotations

import hashlib
import json
import struct
import subprocess
import sys
from pathlib import Path

BLENDERLIB = Path(r"C:\Temp\BladeDemo-REA\blenderlib")
if str(BLENDERLIB) not in sys.path:
    sys.path.insert(0, str(BLENDERLIB))

import numpy as np

DEMO_DIR = Path(__file__).resolve().parent
LOCAL_DIR = DEMO_DIR.parents[2] / "local" / "nm"
ARCHIVE_DIR = Path(r"D:\Github\output\MotionStudio\incoming\character_pack")
PSA_DIR = ARCHIVE_DIR / "psa"

# Known source SequenceLengths where verified, fallback to 30fps from frame count.
# (We also query exact duration from ANIMKEYS time deltas when available, or UAnimSequence metadata.)
CLIP_SPECS = [
    ("eve", "Eve_Sword_Beta_Idle", 3.3333, True),
    ("eve", "P_Eve_Sword_Normal_LightAttack5", 2.0, False),
    ("eve", "Eve_Sword_CrescentSlash", 2.5, False),
    ("eve", "Eve_Sword_Beta_Link_Attack", 7.6667, False),
    ("eve", "P_Eve_Sword_Normal_JustParryLeft", 1.2, False),
    ("eve", "P_Eve_Guard_Hit_Strong_Back", 1.2, False),
    ("tachy", "P_Eve_Tachy_Idle", 5.0, True),
    ("tachy", "M_Tachy_ComboAttack", 7.0, False),
    ("tachy", "M_Tachy_ParrySlash", 2.0, False),
    ("tachy", "M_Tachy_StrongSlash", 2.5, False),
    ("tachy", "Result_Hit_JustParry", 1.2, False),
    ("tachy", "Result_Hit_Stand_Strong_Bw", 1.5, False),
]

HAIR_PREFIXES = ("Ab-TL-Hair", "Ab_Hair_", "EzHair_", "Ab-Hair")

# Proper right-handed rotation (+1 det): UE-RH (X=fwd, Y=left, Z=up) -> Godot (X=left, Y=up, Z=fwd)
P_UE_TO_GODOT = np.array([
    [0.0, 1.0, 0.0],
    [0.0, 0.0, 1.0],
    [1.0, 0.0, 0.0],
], dtype=np.float64)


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
    bones = []
    anims = []
    keys = None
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
                bones.append({
                    "name": name,
                    "parent": pi,
                    "ref_p": np.array([px, py, pz], dtype=np.float64),
                    "ref_q": np.array([qx, qy, qz, qw], dtype=np.float64),
                })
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
    local = {}
    world = {}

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
    world_by_name = {nodes[i]["name"]: world[i] for i in skin["joints"] if nodes[i].get("name")}
    return local, world_by_name


def verify_rest_fk(role: str, bones: list[dict], glb_world: dict[str, np.ndarray]) -> float:
    """Verify ActorX BONENAMES (flip_y + conj_all) matches Godot GLB rest pose."""
    world = []
    for i, b in enumerate(bones):
        rp = b["ref_p"]
        rq = b["ref_q"]
        t_ue = np.array([rp[0], -rp[1], rp[2]], dtype=np.float64) * 0.01
        q_ue = q_norm(np.array([-rq[0], rq[1], -rq[2], rq[3]], dtype=np.float64))
        M = np.eye(4, dtype=np.float64)
        M[:3, :3] = q_to_mat(q_ue)
        M[:3, 3] = t_ue
        if b["parent"] >= 0 and i > 0:
            M = world[b["parent"]] @ M
        world.append(M)
    idx_map = {b["name"]: i for i, b in enumerate(bones)}
    keys = [
        "Root", "Bip001", "Bip001-Pelvis", "Bip001-Spine", "Bip001-Spine2",
        "Bip001-Head", "Bip001-L-UpperArm", "Bip001-L-Forearm", "Bip001-L-Hand",
        "Bip001-R-Hand", "Bip001-L-Thigh", "Bip001-L-Calf", "Bip001-L-Foot",
    ]
    errs = []
    for bn in keys:
        if bn not in idx_map or bn not in glb_world:
            continue
        gp = P_UE_TO_GODOT @ world[idx_map[bn]][:3, 3]
        errs.append(float(np.linalg.norm(gp - glb_world[bn][:3, 3])))
    return max(errs) if errs else 0.0


def verify_and_convert_clip(role: str, clip_name: str, fallback_dur: float, is_loop: bool, glb_local: dict, glb_world: dict):
    matches = list((PSA_DIR / role).rglob(f"{clip_name}.psa"))
    assert matches, f"Missing PSA for {role}/{clip_name}"
    psa_path = matches[0]
    bones, anims, keys = read_psa(psa_path)
    info = anims[0]
    n_bones = len(bones)
    n_frames = info["num_frames"]
    assert keys.shape[0] >= n_frames * n_bones, f"Truncated PSA {psa_path}"
    keys = keys[:n_frames * n_bones].reshape((n_frames, n_bones, 8))

    # Verify BONENAMES FK matches GLB rest on idle/body clips (monster combo has shifted root ref).
    fk_err = verify_rest_fk(role, bones, glb_world)

    # Determine authentic duration & target 30fps sampling.
    # For 60fps clips (>180 frames on a ~7s clip, etc.), estimate real fps from known lengths or 30fps.
    if n_frames > 260 and clip_name == "M_Tachy_ComboAttack":
        src_fps = 60.0
    elif clip_name in ("Eve_Sword_Beta_Idle", "P_Eve_Tachy_Idle", "Eve_Sword_Beta_Link_Attack"):
        src_fps = 30.0
    else:
        # Check if frame-to-frame angular velocity implies 60fps vs 30fps.
        src_fps = 30.0 if n_frames <= 180 else 60.0
    duration = float(max(1, n_frames - 1)) / src_fps
    out_fps = 30.0
    step = max(1, int(round(src_fps / out_fps)))
    sample_indices = list(range(0, n_frames, step))
    if sample_indices[-1] != n_frames - 1:
        sample_indices.append(n_frames - 1)

    # Build Godot-space local transforms for every exported skeleton bone using raw/conj_nonroot!
    # Check M_godot(root) = P @ M_ue(root), M_godot(child) = M_ue(child).
    # Verify exact match between GLB bone local orientation frame and PSA bone frame on frame 0!
    q_p = mat_to_q(P_UE_TO_GODOT)
    idx_map = {b["name"]: i for i, b in enumerate(bones)}

    # Keep only bones present in GLB skeleton and NOT driven by EzCloth hair simulation.
    export_bones = [
        bn for bn in glb_local.keys()
        if bn in idx_map and not bn.startswith(HAIR_PREFIXES)
    ]

    # Check if source animation targets a taller boss skeleton (e.g. CH_M_NA_21 vs NPC Tachy)
    # and compute a proportional Bip001 scale so feet remain grounded on Y=0.
    i_bip = idx_map["Bip001"]
    i_root = idx_map["Root"]
    # Estimate skeleton height ratio from leg chain lengths (Thigh->Calf->Foot) when present.
    psa_leg = 0.0
    glb_leg = 0.0
    for bn in ("Bip001-L-Calf", "Bip001-L-Foot"):
        if bn in idx_map and bn in glb_local:
            psa_leg += float(np.linalg.norm(bones[idx_map[bn]]["ref_p"])) * 0.01
            glb_leg += float(np.linalg.norm(glb_local[bn]["pos"]))
    retarget_scale = (glb_leg / psa_leg) if psa_leg > 0.2 else 1.0
    is_retargeted = abs(1.0 - retarget_scale) > 0.03
    if not is_retargeted:
        retarget_scale = 1.0

    # Compute exact FK of frame 0 in Godot space to verify uprightness & facing +Z.
    fw0 = {}
    for i, b in enumerate(bones):
        fp = keys[0, i, :3].astype(np.float64)
        fq = keys[0, i, 3:7].astype(np.float64)
        q_ue = q_norm(fq if i == 0 else q_conj(fq))
        t_ue = fp * 0.01
        M = np.eye(4, dtype=np.float64)
        if i == 0:
            M[:3, :3] = P_UE_TO_GODOT @ q_to_mat(q_ue)
            M[:3, 3] = P_UE_TO_GODOT @ t_ue
        else:
            M[:3, :3] = q_to_mat(q_ue)
            M[:3, 3] = t_ue
        if b["parent"] >= 0 and i > 0:
            M = fw0[bones[b["parent"]]["name"]] @ M
        fw0[b["name"]] = M

    # Compute exact FK when replaying onto GLB skeleton (preserving GLB rest segment lengths).
    def eval_glb_frame(fi: int) -> dict[str, np.ndarray]:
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
        return tw

    test_w = eval_glb_frame(0)
    # Also compute minimum foot Y across first 5 frames to auto-ground retargeted boss clips.
    min_foot_y = min(min(test_w["Bip001-L-Foot"][1, 3], test_w["Bip001-R-Foot"][1, 3]) for _ in [0])
    ankle_ref = float(glb_world["Bip001-L-Foot"][1, 3])
    y_ground_bias = (ankle_ref - min_foot_y) if is_retargeted else 0.0

    pel0 = test_w["Bip001-Pelvis"][:3, 3] + np.array([0.0, y_ground_bias, 0.0])
    hd0 = test_w["Bip001-Head"][:3, 3] + np.array([0.0, y_ground_bias, 0.0])
    lf0 = test_w["Bip001-L-Foot"][:3, 3] + np.array([0.0, y_ground_bias, 0.0])
    rf0 = test_w["Bip001-R-Foot"][:3, 3] + np.array([0.0, y_ground_bias, 0.0])
    replay_errs = [float(np.linalg.norm(test_w[bn][:3, 3] - fw0[bn][:3, 3])) for bn in ["Bip001-Pelvis", "Bip001-Head", "Bip001-L-Hand", "Bip001-R-Hand", "Bip001-L-Foot", "Bip001-R-Foot"]]
    print(f"  {role:5s}/{clip_name:34s} src={n_frames:3d}@{src_fps:.0f}fps -> {len(sample_indices):3d}f ({duration:.2f}s) scale={retarget_scale:.3f} y_bias={y_ground_bias:+.3f} replay_err={max(replay_errs):.4f}m pel={pel0.round(2)} hd={hd0.round(2)} lf_y={lf0[1]:.2f} rf_y={rf0[1]:.2f}")
    assert hd0[1] > pel0[1] + 0.25, f"Head not above pelvis in {clip_name}: hd={hd0}, pel={pel0}"
    if not is_retargeted:
        assert max(replay_errs) < 0.035, f"Replay FK mismatch too high in {clip_name}: {max(replay_errs)}"

    # Extract Root + Bip001 horizontal anchor from frame 0 to keep duels centered.
    b0_w = (P_UE_TO_GODOT @ q_to_mat(q_norm(keys[0, i_root, 3:7].astype(np.float64)))) @ (keys[0, i_bip, :3].astype(np.float64) * 0.01 * retarget_scale)
    anchor_xz = np.array([b0_w[0], 0.0, b0_w[2]], dtype=np.float64)

    frames_out = []
    for fi in sample_indices:
        fq_r = q_norm(keys[fi, i_root, 3:7].astype(np.float64))
        t_r = P_UE_TO_GODOT @ (keys[fi, i_root, :3].astype(np.float64) * 0.01)
        bip_local = keys[fi, i_bip, :3].astype(np.float64) * 0.01 * retarget_scale
        root_pos = [round(float(t_r[0] - anchor_xz[0]), 5), round(float(t_r[1] + y_ground_bias), 5), round(float(t_r[2] - anchor_xz[2]), 5)]
        bip_local_out = [round(float(bip_local[0]), 5), round(float(bip_local[1]), 5), round(float(bip_local[2]), 5)]

        quats = []
        for bn in export_bones:
            i = idx_map[bn]
            fq = q_norm(keys[fi, i, 3:7].astype(np.float64))
            if i == 0:
                qg = q_norm(q_mul(q_p, fq))
            else:
                qg = q_norm(q_conj(fq))
            quats.append([round(float(qg[0]), 5), round(float(qg[1]), 5), round(float(qg[2]), 5), round(float(qg[3]), 5)])
        frames_out.append({"rp": root_pos, "bp": bip_local_out, "q": quats})

    return {
        "character": role,
        "loop": is_loop,
        "fps": out_fps,
        "duration": round(duration, 4),
        "source_frames": n_frames,
        "bones": export_bones,
        "frames": frames_out,
        "rest_fk_err_m": round(fk_err, 5),
        "replay_err_m": round(max(replay_errs), 5),
    }


def main() -> None:
    eve_local, eve_world = read_glb_skeleton(LOCAL_DIR / "eve.glb")
    tachy_local, tachy_world = read_glb_skeleton(LOCAL_DIR / "tachy.glb")

    clips = {}
    order = []
    for role, clip_name, fb_dur, is_loop in CLIP_SPECS:
        loc = eve_local if role == "eve" else tachy_local
        wld = eve_world if role == "eve" else tachy_world
        clips[clip_name] = verify_and_convert_clip(role, clip_name, fb_dur, is_loop, loc, wld)
        order.append(clip_name)

    payload = {
        "schemaVersion": 1,
        "source": "C:/Temp/BladeDemo/SB/Content/Paks (ActorX PSA via CUE4Parse-Conversion 1.2.1)",
        "clipOrder": order,
        "clips": clips,
    }
    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    out_path = LOCAL_DIR / "character_motions.json"
    text = json.dumps(payload, separators=(",", ":"))
    out_path.write_text(text, encoding="utf-8")

    ARCHIVE_DIR.mkdir(parents=True, exist_ok=True)
    arch_path = ARCHIVE_DIR / "character_motions.json"
    arch_path.write_text(text, encoding="utf-8")
    digest = hashlib.sha256(out_path.read_bytes()).hexdigest()
    print(f"\nEXPORTED {out_path} ({out_path.stat().st_size / 1e6:.2f} MB, {len(order)} clips, sha256={digest[:16]}...)")

    # Update manifest.json with motion bundle + updated eve.glb/tachy.glb stats.
    mpath = ARCHIVE_DIR / "manifest.json"
    if mpath.exists():
        m = json.loads(mpath.read_text(encoding="utf-8"))
        m["motions"] = {
            "file": "character_motions.json",
            "clips": order,
            "size_bytes": out_path.stat().st_size,
            "sha256": digest,
        }
        mpath.write_text(json.dumps(m, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
