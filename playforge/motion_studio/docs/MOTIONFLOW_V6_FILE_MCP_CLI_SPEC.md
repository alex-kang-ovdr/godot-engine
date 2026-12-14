# Godot MotionStudio × MotionFlow v6 호환 규격서 (파일 포맷 · MCP · CLI)

> **문서 성격**: 외부 툴·AI 에이전트·CI 파이프라인·서드파티 편집기가 Godot MotionStudio 저장소(`playforge/motion_studio/`)와 **데이터·프로토콜·명령어 수준에서 100% 상호 호환**되도록 정의한 단일 정본(SSOT) 스펙 문서이다.
> **엔진 코어 영향**: `[엔진 수정] 없음 (0건)` · `[엔진 추가] 없음 (0건)` (100% 확장 GDScript · JSON Schema · Resource · Python CLI/SDK 레이어 규격)

---

## 1. 버전 · 호환 정책 요약

| 항목 | 규격 값 / 정책 | 구현 SSOT |
|---|---|---|
| 텍스트 포맷 식별자 | `"format": "MotionGraph"`, `"version": 1` | [st.schema.json](../schemas/st.schema.json) |
| 정본 디렉터리 | `Content/{StateMachines,Characters,Ragdolls,Layouts,Clips}/` | [motion_v6_codec.gd](../runtime/motion_v6_codec.gd) |
| 레거시 동시 동기화 (`M6=B`) | v6 `Content/` 저장 시 `Maps/History/<Stem>.json` (v3) 원자적 동기화 | [motionflow_sdk.py](../tools/motionflow_sdk.py) |
| Cook 바이너리 캐시 (`M3=A`) | `.cooked/.cook_cache.json` SHA-256 입력 해시 증분 컴파일 | [motion_cooker.gd](../addons/motion_studio/cook/motion_cooker.gd) |
| 협업 잠금 호환 (`M4=A`) | `Maps/History/.locks/` 내 `.lock` · `.seq` · `.req.json` · `.resp.json` | [document_sync.gd](../addons/motion_studio/document_sync.gd) |
| MCP 기본 모드 (`M1=A`, `M2=A`) | 2-Tool Code Mode (`motion_search_api`, `motion_eval`, `apply=False` + AST 가드) · `--legacy-mcp` 공존 | [motion_studio_mcp.py](../tools/motion_studio_mcp.py) |
| Headless CLI 진입점 | `ms.cmd` (`python tools/motion_cli.py`) · 모든 서브커맨드 `--json` 지원 | [motion_cli.py](../tools/motion_cli.py) |

---

## 2. MotionFlow v6 파일 포맷 호환 규격

### 2.1 인코딩 · 정준 직렬화 · 사전 파싱 검증 (Pre-Parse Gate)

모든 v6 `Content/**/*.json` 파일 파서와 생성기는 **GDScript 코덱([motion_v6_codec.gd](../runtime/motion_v6_codec.gd))과 Python SDK([motionflow_sdk.py](../tools/motionflow_sdk.py))가 바이트 단위로 동일한 결과**를 내도록 아래 규칙을 반드시 준수해야 한다.

1. **UTF-8 무 BOM + LF 개행**: 파일 선두 `0xEF 0xBB 0xBF`(UTF-8 BOM) 또는 U+FEFF는 파싱 단계에서 즉시 거부한다. 개행은 `\n`(LF)만 허용하며 파일 끝에 정확히 `\n` 1개를 둔다.
2. **한국어 무이스케이프**: 비ASCII 문자(한글 `displayName` 등)는 `\uXXXX`로 이스케이프하지 않고 원시 UTF-8 문자열 그대로 기록한다(`ensure_ascii=False`).
3. **사전 파싱 거부 규칙**:
   - **중복 키 거부**: 동일 Object 내 중복 키 거부. `"\u0061"`처럼 유니코드 이스케이프를 디코딩한 뒤 충돌하는 키도 중복으로 간주해 거부한다.
   - **중첩 깊이 상한**: JSON Object/Array 최대 중첩 깊이가 `32`를 초과하면 파싱을 거부한다.
   - **`NaN` / `Infinity` 금지**: 비표준 float 리터럴 거부.
4. **정준 직렬화(Canonical JSON)**:
   - Object 키는 유니코드 코드포인트 오름차순으로 정렬한다.
   - 들여쓰기는 공백 `2`칸, 키-값 구분자는 `": "`이다.
   - 숫자 정규화: 소수 `4`자리 반올림(`0.0001`), `-0.0`은 `0`으로 치환, 정수 값에 해당하는 float(`< 1e9`)은 소수점 없이 정수로 출력한다.
   - 빈 Object `{}` 및 빈 Array `[]`는 한 줄로 출력한다.

### 2.2 텍스트 SSOT 5종 파일 구조

| 종류 | 경로 패턴 | 스키마 | 필수 최상위 필드 | 런타임 `*.res` 타겟 |
|---|---|---|---|---|
| **ST (상태머신)** | `Content/StateMachines/<Stem>.st.json` | [st.schema.json](../schemas/st.schema.json) | `format`, `kind="ST"`, `version`, `id`, `initial`, `states`, `transitions`, `transitionOrder` | `.cooked/StateMachines/<cid>.st.res` |
| **Character (캐릭터)** | `Content/Characters/<Stem>.character.json` | [character.schema.json](../schemas/character.schema.json) | `format`, `kind="Character"`, `version`, `id`, `skeleton`, `st` | `.cooked/Characters/<cid>.character.res` |
| **Ragdoll (래그돌)** | `Content/Ragdolls/<Asset>.ragdoll.json` | [ragdoll.schema.json](../schemas/ragdoll.schema.json) | `format`, `kind="Ragdoll"`, `version`, `id`, `skeleton`, `origin`, `anchor`, `bodies`, `bodyOrder` | `.cooked/Ragdolls/<rid>.ragdoll.res` |
| **Layout (레이아웃)** | `Content/Layouts/<Stem>.layout.json` | [layout.schema.json](../schemas/layout.schema.json) | `format`, `kind="Layout"`, `version`, `graphId`, `nodes` (`{x, y}`) | **Cook·런타임 제외** |
| **Clips (클립 메타)** | `Content/Clips/<Asset>.clips.json` | [clips.schema.json](../schemas/clips.schema.json) | `format`, `kind="Clips"`, `version`, `asset`, `modelScene`, `bundles`, `clips` | 참조용 텍스트 인덱스 |

#### 주요 제약 및 불변식
- **`*.st.json` 좌표 금지 (`D4=A`)**: `states[*]` 내부에 `x`, `y`, `editorLayout`을 저장하지 않는다. 노드 좌표가 바뀌어도 `*.st.json`의 바이트 diff는 **0줄**이어야 한다.
- **결정적 우선순위(`transitionOrder`)**: `transitionOrder`는 `transitions`의 모든 키를 중복·누락 없이 1:1로 포함해야 한다. 동일 `priority`를 가진 전이가 동시에 참일 때 `transitionOrder` 앞 순서 전이가 승리한다(명시적 상태 전이가 와일드카드 `*`보다 우선).
- **`semantic_hash` 계산 규약**: 문서에서 `editorLayout` 키(존재 시)를 제거한 뒤 `stringify_canonical(doc)`의 UTF-8 바이트 SHA-256 16진수(소문자 64자)를 계산한다.
- **`D6=B` 스크립트 계약**: `character.script` 또는 `st.script.path`가 지정되면 `states[*].scriptHooks` 및 `st.script.hooks`에 선언된 모든 콜백 메서드명이 대상 `.gd` 파일에 `func <name>(`으로 존재해야 한다. 미존재 시 초안 저장(Draft)은 허용되나 `validate --contract`, `cook`, `Rebuild Errors`에서는 차단된다.

### 2.3 RFC 6902 JSON Patch 호환 규약

외부 도구나 AI가 `*.st.json`을 수정할 때 사용하는 패치 규칙은 다음과 같다.

1. **`expected_semantic_hash` 일치 검사**: 제공된 경우 현재 문서의 `semantic_hash`와 불일치하면 거부(`SHA-256 mismatch`).
2. **`test` 선행조건 강제**: 모든 `replace`와 `remove` 연산은 같은 JSON Pointer 경로에 대해 앞선 `test` 연산이 성공해야만 실행된다. (`add`는 신규 키 추가용이므로 선행 `test` 불요.)
3. **순서 배열 부분 인덱스 패치 금지**: `/transitionOrder/0`, `/bodyOrder/2`, `/children/0`처럼 배열 인덱스를 직접 가리키는 패치는 거부한다. 순서를 변경할 때는 반드시 배열 전체 경로(`/transitionOrder`)에 대해 `test` + `replace`를 수행한다.

```json
[
  { "op": "test", "path": "/name", "value": "Hero_01_Locomotion" },
  { "op": "replace", "path": "/name", "value": "Hero_01_Updated" },
  { "op": "add", "path": "/states/Dodge", "value": { "name": "Dodge", "clip": "Hero_Dodge", "mode": "once" } }
]
```

### 2.4 `M6=B` 레거시 v3 (`Maps/History/<Stem>.json`) 동시 동기화 규약

CLI 또는 Code Mode SDK가 `Content/` 문서를 커밋(`commit(dry_run=False)`)할 때 `Maps/History/<Stem>.json`을 함께 갱신하는 규칙이다.

1. 기존 `Maps/History/<Stem>.json`이 존재하면 첫 `{"tool": "map_graph", "arguments": {"op": "clear"}}` 직전까지의 초기 씬 구성 스텝(`map_floor`, `map_lighting`, `map_camera`, `map_character`, `map_rig`, `map_speed`)과 `style` 블록을 보존한다.
2. 이어서 `op="clear"` 후 `controls`, `bones`, `sm_config`, `script_config`, `variable`, `state`, `playback`, `physics`, `state_group`, `state_script`, `state_actions`, `state_notify`, `triggers`, `map_bind`, `start`, 그리고 `transitionOrder` 순서의 `link` 스텝을 재생성하고 `position = len(steps)`로 설정한다.
3. `--no-sync-v3` 플래그 또는 `sync_v3=False`를 명시하면 v6 파일만 기록할 수 있다.

### 2.5 Cooked 바이너리 및 Web 분할 `.pck` 규격

- **메쉬/애니메이션 분리**: `.local-assets/<Asset>/rig.glb`는 `AnimationPlayer`를 제거한 `.cooked/Models/<Asset>/model.scn`과 번들별 `AnimationLibrary` `.cooked/Anims/<Asset>/<bundle>.anim.res`(`Animation.compress(8192, 60, 4.0)` + `ResourceSaver.FLAG_COMPRESS`)로 컴파일된다.
- **순수 런타임 리소스**: `MotionStateMachineData`, `MotionCharacterData`, `MotionRagdollData`, `MotionTakeData`(v4, `*.take.res`), `MotionDeployManifest`(`deploy_manifest.res`)는 `runtime/`에만 위치하며 `Editor*` / `GLTFDocument` 의존성을 **0건**으로 유지한다.
- **증분 Cook 캐시(`.cooked/.cook_cache.json`)**: `assets[Asset].glb_sha`, `ragdolls[rid].sha`, `characters[cid].sha`(`char + st + script + asset_sha + ragdoll_sha`)가 일치하고 출력 파일이 모두 존재하면 재컴파일을 건너뛴다.
- **Web 분할 `.pck`(`D5=B`)**: `test-results/MotionStudio-Web/cooked_pck/` 아래 `boot_core.pck`(< 1 MB, `runtime/*.gd` + `deploy_manifest.res`), 캐릭터별 `char_<Asset>.pck`, 대형 선택 번들 `anim_<Asset>_<bundle>.pck` 및 `pack_report.json`을 생성하며, 런타임은 `ProjectSettings.load_resource_pack()`으로 온디맨드 마운트한다.

---

## 3. 협업 잠금 (`.locks/`) 및 Live 핫리로드 프로토콜

### 3.1 파일 기반 배타적 쓰기 잠금 (`Maps/History/.locks/`)

GUI Studio([document_sync.gd](../addons/motion_studio/document_sync.gd))와 Python CLI/SDK([motionflow_sdk.py](../tools/motionflow_sdk.py))는 동일한 `.locks/` 파일 구조를 공유한다.

- **잠금 대상 파일명**: v6 문서는 `<Stem>.character.json`, v3 문서는 `<Stem>.json` 기준으로 `<clean>.lock` / `<clean>.seq` / `<clean>.req.json` / `<clean>.resp.json`을 생성한다.
- **`.lock` JSON 스키마**:

```json
{
  "file": "Hero_01_Locomotion.character.json",
  "owner_id": "studio_1234_5678",
  "owner_name": "Studio Desktop",
  "pid": 12345,
  "fencing_token": 4,
  "acquired_at_ms": 1797260000000,
  "last_activity_ms": 1797260000000,
  "heartbeat_ms": 1797260000000,
  "idle_auto_release": true,
  "idle_timeout_sec": 300.0,
  "idle_timeout_ms": 300000
}
```

- **만료 규칙**: `(now_ms - heartbeat_ms) > 60000`이거나 `idle_auto_release=true` & `(now_ms - last_activity_ms) >= idle_timeout_ms`이면 만료로 간주해 자동 해제한다.
- **충돌 정책 (`M4=A`)**: CLI/SDK는 커밋 시 v6·v3 두 잠금을 모두 검사한다. 활성 소유자가 다르면 `LOCKED_BY_STUDIO` 오류로 쓰기를 거부하며, `--request-unlock`(또는 `ms lock request-unlock`)으로 양보 요청 `.req.json`을 남기거나 `--force-steal`로 `fencing_token`을 증가시켜 승계할 수 있다. 커밋 완료 시 CLI는 임시 획득한 자체 잠금을 즉시 해제한다.

### 3.2 표준 오류 코드표

| 코드 | 의미 | 복구 방법 |
|---|---|---|
| `LOCKED_BY_STUDIO` | 다른 Studio 창이 유효한 `WRITER` 잠금 보유 중 | Studio에서 닫기/양보, `--request-unlock`, 또는 `--force-steal` |
| `LEASE_STOLEN` | 구형 `fencing_token`으로 저장 시도 차단됨 | 최신 파일·잠금 상태 재조회 후 재시도 |
| `SHA_CONFLICT` | 디스크 파일 SHA-256 또는 `semantic_hash` 불일치 | 디스크 내용 재로드 후 패치 재생성 |
| `VALIDATION_FAILED` | BOM/중복키/스키마/D6=B 스크립트 계약 위반 | 오류 목록 수정 후 재검증 |
| `SANDBOX_REJECTED` | `motion_eval` AST 보안 정책 위반 | 허용 모듈(`json`, `math`, `re`) 및 `proj` API만 사용 |
| `COMMIT_ROLLED_BACK` | 다중 파일 쓰기 도중 I/O 오류 발생, 원본 복구 완료 | 디스크 권한·경로 확인 |

### 3.3 Live Studio 핫리로드 (`v6_reload`, `M5=A`)

CLI 또는 SDK `commit(notify_live=True)`가 디스크 쓰기를 완료하면 `.local-assets/map-mcp.key`가 존재하고 `127.0.0.1:17643` TCP 서버가 열려 있는 경우 JSON-RPC 2.0 `tools/call`로 `v6_reload`를 전송한다. Studio가 닫혀 있으면 오류 없이 조용히 건너뛴다(`skipped: true`).

---

## 4. MCP 호환 스펙 (`tools/motion_studio_mcp.py`)

### 4.1 전송 규약
- **전송 계층**: `stdio` (줄바꿈 `\n`으로 구분된 JSON-RPC 2.0 메시지).
- **GUI Bridge TCP**: Legacy GUI 도구 실행 시 `127.0.0.1:17643`으로 `token` 필드를 포함한 1줄 JSON-RPC 요청 전송 (최대 페이로드 **256 KiB / 262,144 B**, 응답 최대 **4 MiB**).
- **`serverInfo`**: `{"name": "motion-studio", "version": "2.0.0-codemode"}`.

### 4.2 기본 모드: Code Mode 2-Tool (`M1=A`, `M2=A`)

| 도구명 | 인자 스키마 | 기본 안전 동작 |
|---|---|---|
| `motion_search_api` | `{"query"?: string}` (최대 120자) | SDK 메서드 시그니처, `ms.cmd` CLI 요약, AST 샌드박스 규칙 검색 |
| `motion_eval` | `{"code": string (필수), "apply"?: boolean (기본 false), "force_steal"?: boolean (기본 false)}` | GUI 없이 헤드리스 Python SDK(`proj: MotionProject`)를 `< 100 ms` 실행. `apply=false`이면 디스크 기록 없이 `diff`·검증 결과·`stdout`만 반환 |

#### `motion_eval` AST 샌드박스 규약
- **허용 `import`**: `json`, `math`, `re`만 허용 (그 외 `os`, `sys`, `subprocess`, `pathlib`, `socket` 등 모두 `SANDBOX_REJECTED`).
- **차단 호출**: `open`, `exec`, `eval`, `compile`, `__import__`, `globals`, `locals`, `vars`, `dir`, `getattr`, `setattr`, `delattr`, `breakpoint`, `input`.
- **차단 식별자/속성**: `__`로 시작하는 모든 dunder 속성/이름(`__class__`, `__globals__`, `__subclasses__` 등) 접근 거부.

### 4.3 하위 호환 모드: `--legacy-mcp` (30-Tool GUI RPC)

`python tools/motion_studio_mcp.py --legacy-mcp`로 기동하면 기존 29개 + `v6_reload` 전체 도구를 그대로 노출한다.

- **v6 도구 (6종)**: `v6_list`, `v6_open(character)`, `v6_validate(character?)`, `v6_patch_st(ops, expected_semantic_hash, dry_run?)`, `v6_cook()`, `v6_reload()`
- **레거시 `history_*` 도구 (8종)**: `history_get`, `history_save`, `history_load(name, read_only?)`, `history_undo`, `history_redo`, `history_replay`, `history_stop`, `history_theme(...)`
- **레거시 `map_*` 도구 (16종)**: `map_floor`, `map_lighting`, `map_camera`, `map_character`, `map_rig`, `map_section`, `map_bind`, `map_graph`, `map_speed`, `map_save`, `map_play`, `map_event`, `map_input`, `map_orbit`, `map_zoom`, `map_stop`

---

## 5. Headless CLI 호환 스펙 (`ms.cmd` / `motion_cli.py`)

실행 진입점: `playforge\motion_studio\ms.cmd <subcommand> [options]` (환경변수 `MOTION_STUDIO_ROOT`로 프로젝트 루트 재정의 가능).

### 5.1 서브커맨드 명세

| 커맨드 | 구문 및 주요 플래그 | 실행 계층 | 종료 코드 (`0` / `1`) |
|---|---|---|---|
| `ls` | `ms ls [--project Hero] [--json]` | Python Fast Path | 목록 출력 / 오류 |
| `inspect` | `ms inspect <id> [--summary \| --full] [--json]` | Python Fast Path | 요약(기본) 또는 전체 3파일 JSON |
| `graph` | `ms graph <id> [--mermaid] [--json]` | Python Fast Path | `stateDiagram-v2` 출력 |
| `validate` | `ms validate [--all \| <id>] [--contract] [--json]` | Python Fast Path | 0 오류 시 `0`, 스키마/D6=B 계약 실패 시 `1` |
| `patch` | `ms patch <id> --ops <json\|@file> [--expected-hash H] [--dry-run] [--force-steal] [--request-unlock] [--no-sync-v3] [--json]` | Python Fast Path | `test`+스키마+계약+잠금 통과 시 `0` |
| `state` | `ms state {add\|rm} <id> <state_id> [--clip C] [--name N] [--mode M] [--dry-run] [--force-steal] [--no-sync-v3] [--json]` | Python Fast Path | 상태 추가/삭제 + M6=B v3 동기화 |
| `link` | `ms link {add\|rm} <id> <edge_id> [--from A --to B --when W --event E --priority P --blend-ms MS --value V] [--dry-run] ...` | Python Fast Path | 전이 및 `transitionOrder` 갱신 |
| `lock` | `ms lock {status\|request-unlock\|steal} <file_or_stem> [--reason R] [--json]` | Python Fast Path | `.locks/` 조회/해제 요청/강제 탈취 |
| `cook` | `ms cook [--changed \| --force] [--id <stem>] [--no-pack] [--json]` | Godot `--headless` | `COOK_CACHE_JSON` (+ `--no-pack` 미지정 시 `SPLIT_PCK_JSON`) |
| `pack` | `ms pack [--target web] [--json]` | Godot `--headless` | `test-results/MotionStudio-Web/cooked_pck/*.pck` 생성 |
| `sim` | `ms sim <id> --steps "<dsl>" [--expect "<dsl>"] [--cooked] [--json]` | Godot `--headless` | 모든 어설션 통과 시 `0`, 불일치 시 `1` |
| `live` | `ms live {reload\|status\|event <id>} [--json]` | TCP `127.0.0.1:17643` | 실행 중 Studio 제어 |

### 5.2 `ms sim` (`sim_runner.gd`) DSL 문법 계약

- **`--steps` 쉼표(`,`) 구분 명령열** (`fixed-fps = 60` 기준):
  - `play` / `stop`: `actor.start()` / `actor.stop()`
  - `wait:<N>`: `<N>` 물리 프레임(`physics_frame`) 진행
  - `key_down:<K>` / `key_up:<K>`: 키 입력 주입 (`W`, `A`, `S`, `D`, `Shift`, `Space` 등)
  - `event:<EventName>`: `actor.raise_event(EventName)` 호출
  - `set_var:<key>=<val>`: `true`/`false`/실수/문자열 자동 파싱 후 `actor.set_variable(key, val)`
- **`--expect` 쉼표(`,`) 구분 어설션**:
  - `state==<S>`, `state!=<S>`
  - `foot_y>=<Float>`, `foot_y<=<Float>` (Skeleton3D 내 `foot`/`ankle`/`toe` 본의 월드 Y 최솟값)
  - `tick>=<Int>`
  - `var:<key>==<Val>`
- **표준 `--json` 출력 라인 (`SIM_RESULT_JSON ...`)**:

```json
{
  "ok": true,
  "char": "Orcs_Captain",
  "cooked": true,
  "state": "Slash",
  "tick": 14,
  "foot_y": 0.0154,
  "pos": [0.0, 0.0, 0.0],
  "failed_checks": [],
  "elapsed_ms": 1180
}
```

---

## 6. 호환성 적합성 테스트 체크리스트 (12개 필수 통과 항목)

외부 구현체 또는 신규 버전은 아래 12개 조건을 모두 통과해야 MotionStudio 호환 구현으로 인정된다.

1. `validate_raw_bytes()`가 UTF-8 BOM, 중복 키, `\uXXXX` 이스케이프 중복 키, 깊이 33 JSON을 모두 거부한다.
2. `stringify_canonical()` 출력이 `MotionV6Codec.stringify_canonical()`과 바이트 단위로 일치하며 한글이 이스케이프되지 않는다.
3. `ms validate --all --contract --json`이 57종 캐릭터 전체를 `< 500 ms` 내에 검증 통과한다.
4. RFC 6902 패치에서 선행 `test` 없는 `replace`/`remove`와 `/transitionOrder/0` 부분 패치를 거부한다.
5. `Maps/History/.locks/<Stem>.character.json.lock` 활성 시 `LOCKED_BY_STUDIO`로 쓰기를 차단하고, `--force-steal` 시 `fencing_token`을 단조 증가시킨다.
6. `commit(dry_run=False)`가 v6(`Content/`)와 v3(`Maps/History/<Stem>.json`)를 원자적으로 동시 갱신(`M6=B`)하고, I/O 실패 시 전체 롤백한다.
7. Layout 좌표만 수정할 경우 `*.st.json`의 바이트 diff는 0줄이다(`D4=A`).
8. `commit()` 완료 후 TCP `127.0.0.1:17643`이 활성화되어 있으면 `v6_reload`를 전송하고, 미실행 시 무오류 스킵한다(`M5=A`).
9. `motion_studio_mcp.py` 기본 모드는 `tools/list`에서 정확히 2개 도구(`motion_search_api`, `motion_eval`)만 반환하고, `--legacy-mcp`는 전체 도구를 반환한다(`M1=A`).
10. `motion_eval`은 `apply=False`를 기본값으로 쓰기를 차단하며 `import os`·`open(...)`·dunder 속성 접근을 AST 단계에서 거부한다(`M2=A`).
11. `ms cook --changed --no-pack --json` 2회차 웜 실행에서 17종 Asset과 57종 Character를 캐시 재사용(`reused_assets=17`, `reused_characters=57`)한다(`M3=A`).
12. `ms sim Orcs_Captain --cooked --steps "play,wait:4,event:SlashGo,wait:10" --expect "state==Slash,foot_y>=-0.05,foot_y<=0.35" --json`이 `ok=true`로 종료 코드 `0`을 반환한다.
