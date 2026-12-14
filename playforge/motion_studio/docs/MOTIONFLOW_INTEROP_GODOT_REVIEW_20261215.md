# MotionFlow 저장·CLI·MCP 통합 제안에 대한 Godot 측 리뷰 회신

- **작성일**: 2026-12-15
- **대상 문서**: Unreal Motion Studio 팀 — `MotionFlow 저장·CLI·MCP 통합 제안` (2026-12-15)
- **엔진 코어 변경**: `[엔진 수정] 없음 (0건)` · `[엔진 추가] 없음 (0건)` (100% 에디터/애드온/Python 툴 계층 반영)

---

## 1. 요약 결론

Unreal 팀의 **"`MotionFlow interchange v1` 공통 계약 + M0~M2 우선 확정 + `import/export` 프로필 어댑터 분리"** 방향에 전면 동의합니다.  
특히 서로 스키마 계약이 다른 Godot v6(`format="MotionGraph"`, 5분할 `Content/` + `Maps/History/` v3 동기화)와 Unreal v6(`graph.st/bt/layout/character.json`)를 억지로 같은 디스크 포맷으로 합치지 않고, **상호 교환은 `MotionFlow interchange v1` + 프로필 협상(`PROFILES`)으로 분리**하자는 결론이 가장 안전하고 실용적입니다.

Godot 측에서는 제안서에서 요청하신 **5가지 결정 항목 회신**과 함께, 문서에서 제안된 **M0 경계 Fixture·M1/M2 공통 Envelope·프로필·서브프로세스 격리 샌드박스**를 이미 구현(`tools/motionflow_sdk.py`, `runtime/motion_v6_codec.gd`, `tools/motion_cli.py`, `tools/motion_studio_mcp.py`)하고 **Python SDK + Godot 4.8 헤드리스 양쪽 교차 검증까지 완료**했습니다.

---

## 2. 5개 결정 항목에 대한 Godot 측 공식 회신

| # | 결정 주제 | Godot 측 의견 | 근거 및 후속 약속 |
|---|---|---|---|
| **1** | 공통 교환 규격을 양 엔진 네이티브와 별개인 `MotionFlow interchange v1`로 분리 | **동의** | Godot 네이티브(`format="MotionGraph", version=1`)는 `Content/` 5종 + `Maps/History/` v3 동기화를 그대로 유지하고, 교환 전용 `format="MotionFlow", version=1` 어댑터를 별도 프로필(`motionflow.interchange/1`)로 운용합니다. |
| **2** | Behavior Tree(BT)를 교환 v1 범위에서 제외(Unreal 확장 격리) | **동의 (v1 제외 + 명시 거부)** | `godot.motionflow/1`과 `motionflow.interchange/1`은 `supports_bt=false`, `unreal.motionflow/1`은 `supports_bt=true`로 선언합니다. BT 포함 문서를 Godot/Interchange로 변환 시 묵살하지 않고 `UNSUPPORTED_FEATURE`로 차단합니다. |
| **3** | 숫자 정준화를 교환 생성에만 적용하고 기존 문서·해시 보호 | **동의 + 역제안 (Shortest Round-Trip)** | Godot 네이티브 `stringify_canonical`의 소수 4자리 반올림(`round(v, 4)`)은 기존 57종 캐릭터·해시 보존을 위해 유지하되, **교환 포맷(`motionflow.interchange/1`) 전용 `stringify_interchange` / `compute_interchange_hash`는 Shortest Round-Trip + `-0.0 → 0` + 비유한 실수 거부**를 권장합니다(상세 §3). |
| **4** | 변환 손실 예상 시 기본 거부 및 명시적 사용자 승인 정책 | **동의** | 공통 Envelope에 `losses` 배열과 `LOSS_CONFIRMATION_REQUIRED` 코드를 고정해 손실이 1건이라도 존재하고 호출자 승인이 없으면 저장을 거부합니다. 좌표계/단위(`right_handed`, `-Z/+Y`, `m`)도 프로필에 선언해 M3 전까지 물리·루트 변위 손실 변환을 차단합니다. |
| **5** | M0~M2 우선 설계·구현 및 M3 이후 별도 범위 확정 | **동의 (M0~M2 선행 반영 완료)** | Godot 측은 M0 Golden Fixture(`tests/m0_fixtures/`)와 M1/M2 API 정렬을 선행 구현해 Python SDK + Godot 4.8 헤드리스 교차 검증을 마쳤습니다. M3(양방향 어댑터), M4(Live), M5(공통 Sim)는 M0 리뷰 합의 후 착수합니다. |

---

## 3. 기술 검토 의견 및 역제안 (Unreal 제안서 보완 포인트)

### 3.1 숫자 정준화 역제안: `Shortest Round-Trip` (`0.15` → `"0.15"`)
Unreal 제안서 §확인한 현재 동작에서 지적하신 두 극단(Godot 네이티브 소수 4자리 반올림 vs Unreal Python 유효숫자 17자리 출력 `0.14999999999999999`) 사이에서, **`motionflow.interchange/1` 교환 정준화에 한해 IETF RFC 8785 / ECMAScript / Python `json.dumps`의 Shortest Round-Trip 표현을 채택**할 것을 역제안합니다.
- `-0.0`은 항상 `0`으로 정규화하고 `NaN`/`Infinity`는 파싱·직렬화 모두 거부합니다.
- 정수형 실수(`1.0`)는 `1`로 출력해 C++/GDScript/Python 간 불필요한 `.0` 차이를 없앱니다.
- Python 3.x `json.dumps(..., ensure_ascii=False, sort_keys=True, indent=2)`에 `_norm_interchange_number`를 적용하면 `0.15`는 `"0.15"`로, `0.70710678`은 손실 없이 `"0.70710678"`로 직렬화됩니다.
- 본 제안에 맞춰 `motionflow_sdk.py`에 `stringify_interchange()` 및 `compute_interchange_hash()`를 구현하고 M0 Fixture(`canonical/01_korean_and_numbers.interchange.expected.json`)로 고정했습니다.

### 3.2 `NaN` / `Infinity` 거부 및 `strict_lf` 파서 정교화
이번 M0 Fixture 교차 검증 과정에서 Python 기본 `json.loads()`가 `NaN`/`Infinity`를 허용하는 함정을 발견해 `validate_raw_json()`에 `parse_constant=_reject_non_finite`를 추가했습니다.  
또한 Unreal 제안서 기준대로 `strict_lf=true` 옵션을 Godot `MotionV6Codec.validate_raw_bytes/json`과 Python SDK 양쪽에 추가하여, 기존 작업 파일 호환(`strict_lf=false`)과 교환 규격 엄격 모드(CRLF 거부 + 말미 `\n` 필수)를 명확히 분리했습니다.

### 3.3 Code Mode `motion_eval` 샌드박스 격리 강화
Unreal 제안서의 *"AST 차단만으로 격리를 보장하지 말고 시간·출력 제한을 별도 적용"* 지적에 동의해, AST 화이트리스트(`_AstSafetyVisitor`)에 더해 `eval_code_mode_isolated()`를 추가했습니다.
- MCP `motion_eval` 호출을 **별도 자식 프로세스(`python tools/motionflow_sdk.py --eval-worker`)** 에서 실행합니다.
- 기본 타임아웃 **`timeout_sec=5.0`**(초과 시 프로세스 강제 종료 + `SANDBOX_REJECTED`), stdout/payload 상한 **`max_output_bytes=65536`** 을 적용합니다.
- 바깥 MCP 요청이 `apply=false`이면 코드 내부에서 `proj.commit(dry_run=False)`를 호출하더라도 SDK가 `_force_dry_run=True`로 강제 오버라이드해 디스크 쓰기를 원천 차단합니다.
- `force_steal=true`는 MCP v1(`motion_eval`)에서 **`UNSUPPORTED_FEATURE`로 명시 거부**하고, CLI `ms lock --force-steal`에만 하위 호환으로 남겼습니다.

### 3.4 공통 응답 Envelope + 기존 호환 유지
성공·실패 모두 Unreal 제안서의 공통 Envelope 필드(`ok`, `code`, `message`, `project`, `document_id`, `profile`, `base_revision`, `result_revision`, `diff`, `diagnostics`, `losses`)를 반환하면서, 기존 Godot 클라이언트 호환 필드(`dry_run`, `saved_files`, `live_reload`, `error_code`, `locks`, `validation`)를 함께 유지했습니다.

---

## 4. Godot 측 구현 현황 및 M0~M2 교차 검증 증거

Unreal 제안서 작성 시점에 미확인이었던 Godot 구현은 [MOTIONFLOW_V6_FILE_MCP_CLI_SPEC.md](MOTIONFLOW_V6_FILE_MCP_CLI_SPEC.md) 기준에 이번 M0~M2 상호운용 정렬을 추가 반영했습니다.

### 4.1 파일별 변경 성격 (4분류)
- `[엔진 수정]` 없음 (0건)
- `[엔진 추가]` 없음 (0건)
- `[확장 수정]`
  - `playforge/motion_studio/runtime/motion_v6_codec.gd`: `validate_raw_json` / `validate_raw_bytes`에 `strict_lf: bool = false` 추가
  - `playforge/motion_studio/tools/motionflow_sdk.py`: `parse_constant=_reject_non_finite`, `stringify_interchange`, `compute_interchange_hash`, `PROFILES` / `get_profile_capabilities`, `make_envelope`, `MotionProject.open(..., profile=...)`, `commit(..., expected_revision=...)`, `_force_dry_run`, `eval_code_mode_isolated` (`--eval-worker`) 추가
  - `playforge/motion_studio/tools/motion_cli.py`: `ms profile [--name ...] [--json]` 신설, `patch`/`state`/`link`에 `--apply` 및 `--expected-revision` 추가
  - `playforge/motion_studio/tools/motion_studio_mcp.py`: `motion_eval`에 `profile` 인자·`force_steal=true` 거부·`eval_code_mode_isolated` 경로 연결, `motion_search_api`에 `profiles` / `active_profile` 노출
  - `playforge/motion_studio/tests/test_motion_cli_and_sdk.py`: `test_07_m1_m2_profiles_envelope_and_isolated_eval` 추가
- `[확장 추가]`
  - `playforge/motion_studio/tests/m0_fixtures/`: `raw_bytes/`(7건), `canonical/`(3건), `patch/`(4건), `profiles/`(3건), `README.md`
  - `playforge/motion_studio/tests/verify_m0_fixtures.py` · `tests/verify_m0_fixtures.gd`: Python SDK + Godot 4.8 헤드리스 동시 교차 검증기

### 4.2 실측 검증 결과
1. **M0 Golden Fixture 양방향 교차 검증** (`python playforge/motion_studio/tests/verify_m0_fixtures.py`):
   - `M0_CROSS_VERIFY_PASS {"python_checks": 15, "godot_rc": 0, "godot_line": "M0_GODOT_ALL_PASS count=10"}`
   - Raw byte 7건(BOM, 중복키, `\u0061` 이스케이프 중복키, 깊이 32 허용/33 거부, `strict_lf` CRLF 거부, `NaN` 거부), Interchange Shortest Round-Trip + SHA-256 해시, RFC 6902 패치 3종(`test` 누락 거부 / `/transitionOrder/0` 인덱스 거부 / 유효 패치), 프로필 3종 모두 Python & Godot 4.8 헤드리스 일치 통과.
2. **Python CLI/SDK/MCP 단위·벤치마크 테스트** (`python playforge/motion_studio/tests/test_motion_cli_and_sdk.py`):
   - **7/7 OK (4.394s)** (`test_01` ~ `test_07` 전항 통과)
   - `ms validate --all --contract`: **102.22 ms** (57 캐릭터, 오류 0건)
   - `ms cook --changed` (웜 캐시): Godot **415 ms** (17 에셋 · 57 캐릭터 재사용)
   - `ms sim Orcs_Captain --cooked`: Godot **58 ms** / Wall **581.9 ms** (`state=Slash`, `foot_y=0.0111`)
   - `test_07`: `ms profile --json`, `force_steal=True` → `UNSUPPORTED_FEATURE`, 바깥 `apply=False` 강제 오버라이드, `while True: pass` 서브프로세스 타임아웃(`timeout_sec=1.0`) → `SANDBOX_REJECTED` 모두 확인.

---

## 5. 다음 합의 요청 사항 (Unreal 팀 ↔ Godot 팀)

1. `tests/m0_fixtures/`의 **17개 골든 fixture**(특히 `01_korean_and_numbers.interchange.expected.json`과 `01_korean_and_numbers.semantic_hash.json`, `01~03_*_profile.json`)를 Unreal Python CLI(`motion_graph.py`) 및 C++(`MotionDocument.cpp`)에서도 동일 통과 기준으로 채택할 수 있는지 확인 요청합니다.
2. M3(`import/export` 어댑터) 착수 전, 좌표계/회전/단위 매핑표(`godot.motionflow/1` 오른손 `-Z/+Y/m` ↔ `unreal.motionflow/1` 왼손 `+X/+Z/cm`) 및 `Ragdoll`·`ControlRig/IK` 손실 항목 목록을 양측 공동 리뷰로 확정할 것을 제안합니다.
