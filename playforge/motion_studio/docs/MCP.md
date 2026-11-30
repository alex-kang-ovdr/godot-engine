# Godot 네이티브 Agent / MCP 연결 · v0.3.0

애드온 **0.3.0**은 **Python 표준 라이브러리 기반의 실제 MCP stdio 서버**와 **Godot 로컬 TCP bridge**를 제공합니다. 웹 페이지를 자동 조작하지 않고, 열린 Godot Motion Studio의 controller에 의미가 있는 편집 명령을 전달합니다. UI·Agent·MCP는 같은 저작 모델, 작업 기록, Godot Undo/Redo를 사용합니다.

브리지는 기본적으로 꺼져 있습니다. Motion Studio에서 **로컬 MCP 브리지**를 켜면 현재 에디터 인스턴스에 대한 연결 파일 경로가 표시됩니다. 서버 기능은 외부 LLM 연결·계정·구독을 포함하지 않습니다. 사용하려는 MCP 클라이언트에 서버를 등록해야 합니다.

## 연결 순서

1. Godot 4.7.2에서 프로젝트를 열고 PlayForge Motion 애드온을 활성화합니다.
2. **Agent & MCP** 탭에서 **로컬 MCP 브리지**를 켭니다. 반환되는 `config_path`를 확인합니다.
3. Python 3.10 이상이 설치되어 있는지 확인합니다. 추가 Python 패키지는 필요하지 않습니다.
4. MCP 클라이언트에 아래와 같이 **stdio 서버**를 등록합니다. 두 파일 경로는 자신의 실제 절대 경로로 바꿉니다.

```json
{
  "mcpServers": {
    "playforge-motion": {
      "command": "python",
      "args": [
        "C:/Projects/PlayForgeMotionStudio/tools/mcp_server.py",
        "--connection-file",
        "C:/Users/YourName/AppData/Roaming/Godot/app_userdata/PlayForge Motion Studio/playforge_motion_bridge.json"
      ]
    }
  }
}
```

위 Windows 경로는 형식 예시입니다. 실제 프로젝트 이름·Godot 사용자 디렉터리 설정에 따라 달라지므로 **Motion Studio가 표시한 경로**를 사용합니다. macOS·Linux에서도 같은 인자를 쓰고 `command`를 자신의 Python 실행 파일로 지정합니다. 연결 파일의 토큰을 MCP 클라이언트 설정에 복사할 필요가 없습니다.

직접 실행 형식:

```bash
python tools/mcp_server.py --connection-file /absolute/path/playforge_motion_bridge.json
```

stdio 서버이므로 실행 후 별도 콘솔 메뉴가 나타나지 않습니다. MCP 클라이언트가 stdin으로 JSON-RPC를 보내고 stdout의 응답을 읽습니다. stdout에는 프로토콜 메시지만 기록합니다.

## 명령 흐름

**현재 상태 조회 → 변경 미리보기 → 한 트랜잭션 적용 → 이력 검토** 순서를 권장합니다.

```json
{
  "name": "motion_apply_commands",
  "arguments": {
    "base_revision": 0,
    "request_id": "walk-left-leg-adjust-001",
    "label": "왼쪽 허벅지 키 조정",
    "commands": [
      {
        "op": "asset_set_key",
        "clip_id": "clip:walk",
        "bone_id": "UpperLeg_L",
        "property": "rotation",
        "axis": "x",
        "frame": 15,
        "value": 18,
        "interpolation": "cubic",
        "in_tangent": 0,
        "out_tangent": 0
      }
    ]
  }
}
```

`base_revision`은 예시값 0을 계속 사용하지 않고 `motion_read_state`의 현재 값으로 대체합니다. 동일 작업 재시도에는 같은 `request_id`를 사용하고, 의도·명령이 바뀌면 새 ID를 사용합니다. 적용 결과는 `source: "mcp"`로 기록됩니다. 이 출처 표시는 호출 경로이며 외부 사용자의 신원 인증을 뜻하지 않습니다.

## 도구 15개

| 도구 | 역할 | 변경 범위 |
|---|---|---|
| `motion_read_state` | 현재 live 문서·revision·cursor·검토 상태·접근 범위 | 없음 |
| `motion_history` | 최근 기록과 변경 차이·분기 조회, 1–256개 제한 | 없음 |
| `motion_preview_commands` | 현재 표시 스냅샷 또는 특정 commit에서 명령 검증 | 없음 |
| `motion_apply_commands` | 복수 명령을 원자적으로 검증·적용 | 한 저작 트랜잭션 |
| `motion_review_snapshot` | 과거 commit 검토; 빈 `commit_id`로 현재 작업 복귀 | 검토 UI |
| `motion_fork_snapshot` | 과거 commit에서 편집 분기 생성 | 작업 분기 |
| `motion_undo_transaction` | 현재 되돌릴 수 있는 Motion 작업 Undo | 현재 저작 커서 |
| `motion_redo_transaction` | 현재 다시 적용할 수 있는 Motion 작업 Redo | 현재 저작 커서 |
| `animation_list_assets` | 클립·스켈레톤 ID 목록 | 없음 |
| `animation_read_clip` | 개별 clip과 skeleton 데이터 | 없음 |
| `animation_sample_pose` | 키 데이터·FK 포즈·root delta 계산 | 없음 |
| `motion_validate_graph` | 선택 snapshot의 그래프를 0초·기본 파라미터로 평가하고 진단 | 없음 |
| `motion_evaluate_graph` | 초 단위 시간·선택 파라미터로 실제 그래프 Pose·가중치·샘플 프레임·IK 결과 계산 | 없음 |
| `motion_preview_graph_bake` | 실제 그래프 샘플링·클립 추가 검증 후 크기·진단 보고 | 없음 |
| `motion_bake_graph` | live 그래프를 편집 가능한 개별 애니메이션 클립으로 Bake | 한 저작 트랜잭션 |

`motion_read_state`는 live 문서를 반환하며, 검토 중인 과거 문서는 덮어쓰지 않습니다. `animation_*`, `motion_validate_graph`, `motion_evaluate_graph`, `motion_preview_graph_bake`, `motion_preview_commands`는 선택 스냅샷을 기본으로 사용하고 `commit_id`로 특정 시점을 지정할 수 있습니다. 읽기 도구의 `revision`은 현재 Journal의 동시성 토큰입니다. 과거 문서의 평가가 현재 저작 커서를 바꾸지는 않습니다.

`animation_sample_pose.world`의 각 본은 다음 JSON 형태입니다. basis는 열벡터이며 Godot `Transform3D`의 좌표를 그대로 전달합니다.

```json
{
  "origin": [0, 1.74, 0],
  "basis_columns": [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
}
```

`animation_sample_pose.locals`는 원본 클립의 canonical local TRS이고, `preview_locals`와 `world`에는 Root Motion 정책이 적용됩니다. `raw:true`이면 `world` 계산에 원본 `locals`를 사용합니다. 이 경우에도 `preview_locals` 배열은 정책 적용 값을 유지합니다. 반면 `motion_evaluate_graph.locals`는 source 정책과 그래프 혼합을 이미 적용한 최종 local TRS입니다. 모두 meter·Y-up·XYZ degree(`Rz × Ry × Rx`) 계약을 사용합니다.

## 실제 그래프 조회

다음 요청은 문서·작업 이력·UI 재생 커서를 변경하지 않고 그래프의 현재 결과를 읽습니다.

```json
{
  "name": "motion_evaluate_graph",
  "arguments": {
    "seconds": 0.5,
    "parameters": {"speed": 3.4},
    "output_id": "output"
  }
}
```

성공 결과는 `ok`, `locals`, `world`, `skeleton`, `root_delta`, `weights`, `samples`, `ik`, `diagnostics`, `output_id`, `seconds`, `parameters`, `revision`을 포함합니다.

- `seconds`: 0–36000의 유한한 초 단위 수. 프레임 번호가 아닙니다.
- `parameters`: 선택적 객체. `speed` 0–6, `turn` -1–1, `blend` 0–1이며 생략한 값은 문서의 기본값을 사용합니다. 다른 이름은 거절합니다.
- `output_id`: 선택적 Pose 노드 ID. 비우거나 생략하면 기본 Output을 선택합니다. Clip·Blend·Layer 등 중간 포즈도 조회할 수 있으며 Parameter는 Pose 출력이 아닙니다.
- `commit_id`: 선택적 과거 snapshot ID. 생략하거나 비우면 현재 표시 snapshot을 읽습니다.
- `weights`: 예를 들어 `locomotion`의 `a/b/c` 가중치와 `upper`의 `base/overlay` 가중치입니다.
- `samples`: 클립별 실제 샘플 프레임·Loop·재생 속도를 보여 줍니다.
- `root_delta`: 현재 clip cycle/work range 내부 변위이며 반복 횟수를 누적한 이동량이 아닙니다.

검증만 하려면 다음 요청을 사용합니다.

```json
{"name":"motion_validate_graph","arguments":{"output_id":"output"}}
```

`motion_validate_graph`는 문서 기본 파라미터·0초의 `ok`, `diagnostics`, `output_id`, `revision`을 반환합니다. 모든 파라미터 조합의 평가를 보장하지 않으므로, 다른 파라미터는 `motion_evaluate_graph`로 직접 확인합니다. 검증 실패의 원인은 `diagnostics`에 있으며 평가 실패는 `error`도 포함합니다.

**v0.3은 직접 연결된 Root → Mid → Tip 체인의 위치 기반 two-bone IK를 평가합니다.** `set_node.values`의 `ik_root_bone`, `ik_mid_bone`, `ik_tip_bone`, `ik_target`, `ik_pole`을 함께 지정하고 `enabled`와 0–1 `weight`로 제어합니다. Target/Pole은 skeleton-space XYZ 좌표입니다. `ik`에는 노드별 target·pole·계산된 tip·거리·clamped·weight가 들어갑니다. 본 길이를 늘리지 않고, 도달 범위를 벗어난 목표는 경고와 함께 제한합니다. 체인과 상위 본의 scale은 모두 `(1,1,1)`이어야 하며 지원하지 않는 scale은 오류로 반환합니다. 체인 설정이 없는 예전 IK 노드는 pass-through 진단을 유지합니다. 충돌·물리·발바닥 접지 추적은 구현 범위가 아닙니다.

기본 문서는 IK를 끄고 Run/Aim을 포함한 5개 클립을 바인딩합니다. 이전 세션의 미바인딩 노드·Layer는 진단을 확인하고 연결을 수정합니다.

## Graph Bake: 미리보기에서 개별 에셋 제작까지

두 Bake 도구는 UI와 같은 `Controller.preview_graph_bake` / `Controller.bake_graph`를 호출합니다. Preview는 실제 샘플링과 클립 추가 검증까지 수행하고, Apply는 생성한 클립을 하나의 `asset_import_clip` 명령으로 적용합니다. Preview에서 이미 존재하는 클립 ID나 전체 라이브러리 키 제한을 확인할 수 있습니다.

### 1. 현재 그래프의 결과 검사

```json
{
  "name": "motion_preview_graph_bake",
  "arguments": {
    "options": {
      "clip_id": "clip:agent_locomotion_001",
      "name": "Agent_Locomotion",
      "fps": 30,
      "duration_frames": 60,
      "start_seconds": 0,
      "loop": false,
      "output_id": "output",
      "parameters": {"speed": 3.4, "turn": 0, "blend": 0.45}
    }
  }
}
```

성공 응답은 `preview_only: true`, `source_commit_id`, `source_revision`, 현재 동시성 토큰 `revision`, 짧은 `clip` 설명과 `report`를 반환합니다. `clip`에는 ID·이름·리그·FPS·길이·scalar track/key 수가 있으며 전체 `tracks`, `skeleton`, 복제 문서는 포함하지 않습니다. `report`에는 실제 적용된 파라미터·출력 노드·원본 문서 해시·진단·샘플 수와 Bake 특성이 들어갑니다. 검토 화면이나 `commit_id`를 지정하면 해당 과거 snapshot을 읽지만, 저작 커서와 문서는 바뀌지 않습니다.

새 report의 `source_document_sha256`는 `source_document_hash_scheme: "playforge.motion-document/canonical-json-number-v1"`와 함께 확인합니다. 이 규칙은 정확히 정수인 JSON 숫자의 `20`/`20.0` 표현 차이를 정규화하고 비정수의 정밀도를 유지합니다. 해시는 원본 문서를 식별하며, 실제 Bake 조건은 `output_id`·`parameters`·FPS·길이 필드도 함께 봅니다. recipe에는 같은 규칙을 `sourceDocumentHashScheme`로 기록합니다. 이 필드가 없는 이전 recipe는 새 scheme으로 해석하지 않습니다.

### 2. 검토한 조건으로 Live 문서에 적용

```json
{
  "name": "motion_bake_graph",
  "arguments": {
    "expected_revision": 12,
    "request_id": "agent-locomotion-bake-001",
    "options": {
      "clip_id": "clip:agent_locomotion_001",
      "name": "Agent_Locomotion",
      "fps": 30,
      "duration_frames": 60,
      "start_seconds": 0,
      "loop": false,
      "output_id": "output",
      "parameters": {"speed": 3.4, "turn": 0, "blend": 0.45}
    }
  }
}
```

`12`는 형식 예시이며 **live Preview 응답의 현재 `revision`**으로 바꿉니다. 일반 명령 도구의 인자는 `base_revision`, Bake 도구의 인자는 `expected_revision`입니다. Bake는 현재 live 그래프만 대상으로 하며 `commit_id`를 받지 않습니다. 과거 결과를 새 에셋으로 만들려면 그 시점에서 Fork한 뒤 새 revision으로 Preview/Bake합니다. 과거 검토 상태에서는 Bake가 거절됩니다.

성공 결과는 `clip_id`, `commit_id`, 적용 후 `revision`, `source_commit_id`, `source_revision`, `clip_in_live: true`, `report`를 반환합니다. UI의 에셋 목록에서 새 클립을 수정할 수 있으며, 자세한 키 데이터는 `animation_read_clip`으로 조회합니다. Journal에는 `source: "mcp"`, request ID와 원본 commit·파라미터·샘플링 recipe가 남습니다. Undo 한 번으로 에셋을 제거하고 Redo로 같은 에셋을 복원합니다.

### 옵션과 출력 제한

| `options` 필드 | 기본값 | 허용 범위 / 의미 |
|---|---|---|
| `clip_id` | `clip:graph_bake` | 1–96자 영문·숫자·`_.:-`; 문서에 없는 ID |
| `name` | `Graph_Baked` | 공백만으로 구성되지 않은 1–96자 이름 |
| `fps` | `30` | 1–120 정수 |
| `duration_frames` | `60` | 1–4,095 정수; 양 끝 프레임을 포함해 샘플링 |
| `start_seconds` | `0` | 0–36,000의 유한한 초 단위 시간 |
| `loop` | `false` | 새 클립의 Loop 설정 |
| `output_id` | 기본 Output | Pose 노드 ID; 생략하거나 빈 문자열 허용 |
| `parameters` | 문서 기본 파라미터 | `speed`, `turn`, `blend`의 평가 범위와 동일 |

한 본당 TRS 9개 scalar track을 생성하며 key 수는 `(duration_frames + 1) × 본 수 × 9`입니다. Bake 결과 자체와 최종 라이브러리 전체에 각각 100,000개 scalar key 제한을 검사합니다. FPS·길이가 각 필드 범위 안에 있어도 본 수와 기존 에셋에 따라 이 제한에 도달할 수 있습니다. 경로·shell·스크립트 인자는 허용하지 않습니다.

Bake 결과는 **고정 파라미터의 샘플 애니메이션**입니다. AnimationTree를 컴파일하거나 이후 그래프 파라미터를 계속 따라가는 기능은 아닙니다. 실제 IK·Layer·Blend 결과를 프레임별로 기록하며 연속 시간 사이의 보간은 평가 원본과 미세하게 다를 수 있습니다. 결과의 진단과 경고를 함께 검토합니다.

### 요청 재시도 계약

같은 작업의 재시도는 **같은 `request_id`와 같은 `options` JSON 값**을 사용합니다. 옵션 키 순서는 영향을 주지 않으며 기본값을 생략한 요청과 명시한 요청은 다른 설정 표현으로 취급합니다. 같은 ID로 다른 설정이나 다른 종류의 명령을 제출하면 `REQUEST_ID_REUSED`를 반환합니다. 실패해 적용되지 않은 요청은 commit을 만들지 않습니다.

성공한 작업을 재시도하면 `duplicate: true`, 원래 `commit_id`와 `applied_revision`, 현재 `revision`, `clip_in_live`, 원래 보고서를 반환합니다. 이때 그래프를 다시 계산하거나 Undo 작업을 추가하지 않습니다. **Undo 후의 재시도도 에셋을 다시 만들지 않으며 `clip_in_live: false`로 응답합니다.** 다시 적용하려면 Redo하거나 새 의도의 요청 ID를 사용합니다. 이 식별 정보는 세션 저장/불러오기 후에도 유지됩니다. 응답 대기가 끝났더라도 작업이 완료되었을 수 있으므로 같은 ID로 결과를 확인할 수 있습니다.

세션 파일은 full-precision JSON과 선택적 float64 정밀도 복원 정보를 사용해 새 Bake의 키·접선과 source hash를 보존합니다. 잘못된 복원 정보는 활성 문서·Undo를 바꾸기 전에 거절합니다. 해당 정보는 세션 저장 형식이며 MCP에 파일 경로 도구나 별도 권한을 추가하지 않습니다. [세션 정밀도와 해시 계약](CORE_VALIDATION.md#세션의-숫자-정밀도와-선택적-복원-필드)을 참조하세요.

재시도도 현재 Agent 쓰기 권한·gesture·과거 검토 제한을 따릅니다. 정확히 같은 성공 요청의 조회에는 원래 revision을 허용하지만, 새로운 Bake는 현재 revision과 일치해야 합니다.

## 노드와 애니메이션 명령 예제

아래 배열을 `motion_preview_commands`의 `commands`로 먼저 검사한 뒤, 현재 revision과 새 request ID를 사용해 `motion_apply_commands`로 적용합니다.

```json
[
  {
    "op": "set_node",
    "node_id": "walk",
    "values": {"playback_speed": 0.75, "phase_offset": 0.25, "loop": true}
  },
  {
    "op": "set_node",
    "node_id": "upper",
    "values": {"weight": 0.5, "mask_bones": ["Chest"]}
  },
  {
    "op": "set_parameters",
    "values": {"speed": 3.4}
  }
]
```

`set_node`는 `clip_asset_id`, `playback_speed`, `phase_offset`, `parameter_name`, `blend_positions`, `weight`, `mask_bones`, `loop`, `enabled`, `label` 및 위 IK 필드 중 해당 노드 타입이 지원하는 값만 받습니다. 클립 키는 `asset_set_key`/`asset_move_key`, 생성·설정은 `asset_create_clip`/`asset_set_settings`를 사용합니다. 문서 필드는 camelCase, 명령 인자는 snake_case입니다.

여러 키의 이동·복제·삭제·보간 변경은 `asset_transform_keys`로 한 번에 처리합니다. `selection`은 `track_id`/`key_id`를 가진 1–1,024개 항목이며, `mode`는 `move`, `duplicate`, `delete`, `interpolation`입니다. 이동·복제는 `frame_offset`과 선택적 `value_offset`, 보간 변경은 `interpolation`을 사용합니다. 값 이동은 같은 채널에서만 가능합니다. 프레임 범위나 다른 키와 충돌하면 전체 작업을 거절합니다. `asset_paste_keys`는 `playforge.key-clipboard/v1` 객체와 붙일 기준 `frame`을 받습니다. 실제 ID는 `animation_read_clip`으로 읽어 선택합니다. 이 명령들도 일반 Preview/Apply 경로와 한 번의 Undo를 공유합니다.

Graph Scene과 FBX 파일 출력은 UI 또는 애드온의 GDScript API에서 수행합니다. MCP의 Graph Bake는 열린 문서에 에셋을 추가하며 파일 경로를 받지 않습니다. 평가·마스크·타이밍·출력 계약은 [GRAPH_RUNTIME.md](GRAPH_RUNTIME.md)를 확인하세요.

## 접근 범위와 실패 처리

- **읽기·제안 모드:** 상태 조회·미리보기는 가능하며 apply·Bake·fork·Undo·Redo는 거절됩니다.
- **과거 검토 중:** 저작 명령은 읽기 전용 오류로 거절됩니다. 현재 작업으로 복귀하거나 명시적으로 새 분기를 만듭니다.
- **사용자 키 드래그 중:** 저작·검토 커서 이동을 막습니다. 종료 후 새 revision을 읽어 이어갑니다.
- **오래된 revision:** `STALE_REVISION`을 반환하며 아무 변경도 적용하지 않습니다.
- **같은 요청 재시도:** 같은 ID·같은 명령은 중복 commit을 만들지 않습니다. 같은 ID로 다른 명령을 보내면 거절됩니다.
- **잘못된 도구 인자:** strict 필드·타입 검사와 모델 검증을 거칩니다. 오류는 MCP의 `isError: true`와 구조화된 `error` 또는 graph `diagnostics`로 전달합니다.

저장된 과거 세션을 불러왔더라도 현재 Godot 프로세스의 Undo 스택이 모든 역사적 작업을 다시 생성하지는 않습니다. 불러온 과거 과정은 Replay·Fork로 검토하고, 현재 세션에서 생성한 작업은 네이티브 Undo/Redo로 복원합니다.

## 로컬 전송 구조

MCP 클라이언트 → Python stdio 서버 → `127.0.0.1` TCP → Godot controller → 공통 모델·작업 기록·EditorUndoRedoManager로 연결됩니다.

- Godot는 loopback 주소에만 바인딩하고 운영체제가 고른 임시 포트를 사용합니다.
- 실행마다 `Crypto.generate_random_bytes(32)`로 새 토큰을 만듭니다.
- 토큰은 `user://playforge_motion_bridge.json`에 기록하며, UNIX 권한을 지원하는 환경에서는 0600을 적용합니다. Windows에서는 사용자 프로필 디렉터리 ACL을 사용하며 전용 ACL을 추가 설정하지는 않습니다.
- 연결 파일은 종료 시 자신의 토큰과 일치하는 경우에만 삭제합니다. 같은 프로젝트의 다른 에디터 인스턴스가 새로 만든 연결 파일을 지우지 않습니다.
- TCP 요청은 UTF-8 JSON 한 줄, 최대 2 MiB이며 응답은 최대 16 MiB입니다. 연결당 한 요청, 최대 8개 동시 연결이며 수신에 10초, 동기 계산 완료 후 송신에 10초를 허용합니다. Python의 응답 대기는 Graph Bake 두 도구에 60초, 다른 도구에 10초입니다. 이 시간 설정은 진행 중인 Godot 샘플링을 취소하는 기능이 아닙니다.
- Python은 연결 파일을 매 호출 다시 읽어 에디터 재시작 후 갱신된 포트·토큰을 사용합니다.
- 토큰 비교는 고정 길이 루프로 수행합니다. 토큰과 요청 본문을 로그·MCP 결과에 출력하지 않습니다.
- 임의 GDScript 실행, shell 명령, 프로젝트 파일 읽기, 파일 경로 기반 FBX import/export는 도구로 노출하지 않습니다. FBX 작업은 애드온 UI에서 수행합니다.

이 로컬 토큰은 같은 운영체제 계정의 프로그램을 서로 격리하는 샌드박스가 아닙니다. 네트워크 공개·멀티유저 인증·원격 중계 기능은 구현하지 않았습니다.

## 프로토콜 범위

서버 정보의 버전은 **0.3.0**, 기준 프로토콜은 **2025-11-25**입니다. `initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call`을 구현했습니다. 다른 버전의 초기화 요청에는 지원 버전 2025-11-25를 제안합니다. 이전 프로토콜 버전의 완전한 호환성을 별도로 주장하지 않습니다. 클라이언트가 반환 버전을 지원하지 않으면 연결을 종료해야 합니다.

작업은 동기식·원자적이며 장기 작업, tasks, sampling, elicitation, resources, prompts, HTTP·SSE 전송을 광고하거나 구현하지 않습니다. 실제 Claude·ChatGPT 등 특정 외부 클라이언트의 UI 등록·호출은 별도 확인이 필요합니다.

## 자동 검증

```bash
python tests/test_mcp.py
```

`godot` 또는 `godot4`가 PATH에 있어야 합니다. 다른 실행 파일은 `GODOT` 환경 변수로 지정합니다. 테스트는 임시 프로젝트에 실제 controller·journal·model·bridge를 복사하고 별도 Godot 프로세스를 실행합니다. 생성한 토큰은 테스트 임시 사용자 디렉터리에만 저장하고 정상 종료 시 삭제 여부를 확인합니다.

**실제 통합 테스트 12개 그룹 통과**, Godot 4.7.2/Linux, 2026-11-27. 실제 stdio 도구 목록에서 15개와 서버 버전 0.3.0을 확인했습니다.

기존 검증 범위는 실제 stdio 초기화·호출, loopback 연결, 잘못된 토큰 거절, 0600 권한, 포즈 JSON, 미리보기 무변형성, apply·retry·revision 충돌, native Undo/Redo, 과거 검토·분기, 읽기 전용·gesture lock, 미지원 파일 도구 거절, 종료 시 연결 파일 삭제, 그래프 평가·진단·파라미터 변화·노드 타이밍과 Undo입니다.

v0.3 추가 검증은 다음 세 그룹입니다.

1. **Bake Preview:** 실제 샘플링의 track/key 수, 제한된 응답, 특정 과거 snapshot, 문서·revision·이력 불변성, 경로 인자 거절.
2. **Bake 접근 제어:** 필수 request ID/revision, 잘못된 타입, stale revision, Controller 쓰기 스위치, Journal capability, 실제 gesture owner, busy·과거 검토 시 거절.
3. **실제 stdio Bake:** Preview → stale 거절 → Bake → 같은 ID 재시도 → Undo → 재시도 시 클립 미재생성 → Redo → 에셋과 출처 조회. 하나의 import 명령·commit만 생성되는지, 다른 설정의 ID 재사용이 거절되는지, 응답이 dense 키를 포함하지 않는지 확인합니다.

별도 `godot --headless --path . --script res://tests/test_agent_v03.gd`의 **47개 검증도 통과**했습니다. Controller의 저장/불러오기 후 Bake 재시도, UI 변경안의 Preview → Apply, revision·명령 변경 무효화, 읽기 전용·gesture 상태와 표시 크기 제한을 포함합니다.

정밀도 보강 이후에도 위 **12개 MCP 그룹**을 다시 통과했으며, Preview·Apply·retry의 report와 에셋 recipe에 새 hash scheme이 유지되는지 확인했습니다. `test_session_precision_v03.gd` **43개**와 `test_source_hash_v03.gd` **22개**는 실제 파일 왕복에서 dense 숫자의 bit-exact 복원·hash 안정성과 잘못된 보정 정보의 원자적 거절을 검증합니다.

## 공식 근거

- [MCP 2025-11-25 · stdio transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports): UTF-8 JSON-RPC, 줄 단위 framing, stdout/stderr 구분.
- [MCP 2025-11-25 · lifecycle](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle): 초기화, 버전 협상, initialized notification, 종료와 시간 제한.
- [Godot 4.7 · TCPServer](https://docs.godotengine.org/en/4.7/classes/class_tcpserver.html): 특정 loopback 주소 listen과 실제 로컬 포트 확인.
- [Godot FileAccess](https://docs.godotengine.org/en/stable/classes/class_fileaccess.html): 사용자 파일과 지원 플랫폼의 UNIX 권한 설정.

확인일: 2026-11-27. localhost 토큰·revision·request ID·작업 이력은 이 애드온이 정의한 계약이며 MCP 자체가 자동 제공하는 기능은 아닙니다.
