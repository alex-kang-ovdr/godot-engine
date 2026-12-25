"""Dual Python SDK + Godot Headless M0 Golden Fixture Cross-Verifier."""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
MOTION_ROOT = TESTS_DIR.parent
TOOLS_DIR = MOTION_ROOT / "tools"
FIX_DIR = TESTS_DIR / "m0_fixtures"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import motionflow_sdk as sdk  # noqa: E402


def verify_python() -> dict:
    checks = 0
    raw_cases = [
        ("01_bom_reject.json", False, False),
        ("02_dup_key_reject.json", False, False),
        ("03_escaped_dup_key_reject.json", False, False),
        ("04_depth_32_allow.json", False, True),
        ("05_depth_33_reject.json", False, False),
        ("06_crlf_interchange_reject.json", True, False),
        ("07_nan_reject.json", False, False),
    ]
    for fname, strict_lf, expected_ok in raw_cases:
        data = (FIX_DIR / "raw_bytes" / fname).read_bytes()
        res = sdk.validate_raw_bytes(data, strict_lf=strict_lf)
        assert bool(res["ok"]) == expected_ok, f"Python raw {fname}: expected {expected_ok}, got {res}"
        checks += 1

    # Canonical & Interchange round-trip + hash fixture
    cin_raw = (FIX_DIR / "canonical" / "01_korean_and_numbers.input.json").read_bytes()
    cin_parsed = sdk.validate_raw_bytes(cin_raw)["data"]
    actual_interchange = sdk.stringify_interchange(cin_parsed).encode("utf-8")
    expected_interchange = (FIX_DIR / "canonical" / "01_korean_and_numbers.interchange.expected.json").read_bytes()
    assert actual_interchange == expected_interchange, "Interchange canonical bytes mismatch"
    checks += 1

    hmeta = json.loads((FIX_DIR / "canonical" / "01_korean_and_numbers.semantic_hash.json").read_text(encoding="utf-8"))
    h_act = sdk.compute_interchange_hash(cin_parsed)
    assert h_act == hmeta, f"Semantic hash fixture mismatch: {h_act} vs {hmeta}"
    checks += 1

    # Patch boundary fixtures
    base_st = json.loads((FIX_DIR / "patch" / "01_base_st.json").read_text(encoding="utf-8"))
    base_sha = sdk.compute_semantic_hash(base_st)
    assert not sdk.apply_json_patch(base_st, json.loads((FIX_DIR / "patch" / "02_reject_no_test.ops.json").read_text(encoding="utf-8")), base_sha)["ok"]
    checks += 1
    assert not sdk.apply_json_patch(base_st, json.loads((FIX_DIR / "patch" / "03_reject_order_index.ops.json").read_text(encoding="utf-8")), base_sha)["ok"]
    checks += 1
    good = sdk.apply_json_patch(base_st, json.loads((FIX_DIR / "patch" / "04_accept_valid_patch.ops.json").read_text(encoding="utf-8")), base_sha)
    assert good["ok"] and good["doc"]["name"] == "LocomotionPatched"
    checks += 1

    # Profile capabilities fixtures
    for pname, fn in [
        ("godot.motionflow/1", "01_godot_profile.json"),
        ("unreal.motionflow/1", "02_unreal_profile.json"),
        ("motionflow.interchange/1", "03_interchange_profile.json"),
    ]:
        expected_p = json.loads((FIX_DIR / "profiles" / fn).read_text(encoding="utf-8"))
        actual_p = sdk.get_profile_capabilities(pname)
        assert actual_p == expected_p, f"Profile {fn} mismatch"
        checks += 1

    return {"python_checks": checks}


def verify_godot() -> dict:
    exe = MOTION_ROOT / "engine" / "Godot_v4.8-stable_win64_console.exe"
    proc = subprocess.run(
        [str(exe), "--headless", "--path", str(MOTION_ROOT), "--script", "res://tests/verify_m0_fixtures.gd"],
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=30,
    )
    assert proc.returncode == 0, f"Godot M0 verifier failed (rc={proc.returncode}):\n{proc.stdout}\n{proc.stderr}"
    assert "M0_GODOT_ALL_PASS" in proc.stdout, f"Missing pass marker:\n{proc.stdout}"
    return {"godot_rc": proc.returncode, "godot_line": [ln for ln in proc.stdout.splitlines() if "M0_GODOT_ALL_PASS" in ln][0]}


def main() -> int:
    py_res = verify_python()
    gd_res = verify_godot()
    print("M0_CROSS_VERIFY_PASS", json.dumps({**py_res, **gd_res}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
