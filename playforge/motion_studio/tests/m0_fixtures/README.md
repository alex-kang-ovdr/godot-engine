# MotionFlow M0 Golden Fixtures (Godot ↔ Unreal Cross-Engine Contract)

본 폴더는 Godot `runtime/motion_v6_codec.gd` + `tools/motionflow_sdk.py`와
Unreal `MotionStudio` 코덱/CLI가 **동일 바이트 입력에서 동일한 통과·거부·해시·패치 판정**을
내리는지 검증하는 M0 공통 경계 픽스처 세트이다.

## 구성
- `raw_bytes/`
  - `01_bom_reject.json` (`0xEF 0xBB 0xBF{}` — UTF-8 BOM 거부)
  - `02_dup_key_reject.json` (`{"a":1,"a":2}` — 중복 키 거부)
  - `03_escaped_dup_key_reject.json` (`{"a":1,"\u0061":2}` — 이스케이프 중복 키 거부)
  - `04_depth_32_allow.json` (컨테이너 깊이 32 — 허용 상한)
  - `05_depth_33_reject.json` (컨테이너 깊이 33 — 거부 하한)
  - `06_crlf_interchange_reject.json` (CRLF 개행 — 엄격 교환 모드 거부)
  - `07_nan_reject.json` (`{"x": NaN}` — 비표준 float 거부)
- `canonical/`
  - `01_korean_and_numbers.input.json` (정렬 전 입력 + 한글 + `-0.0`, `0.15`, `0.70710678`)
  - `01_korean_and_numbers.interchange.expected.json` (Shortest Round-Trip 정규 UTF-8 LF)
  - `01_korean_and_numbers.semantic_hash.json` (`sha256` 해시 & 메타)
- `patch/`
  - `01_base_st.json`, `02_reject_no_test.ops.json`, `03_reject_order_index.ops.json`, `04_accept_valid_patch.ops.json`
- `profiles/`
  - `01_godot_profile.json`, `02_unreal_profile.json`, `03_interchange_profile.json`

## 실행 방법
```powershell
python tests/verify_m0_fixtures.py
```
