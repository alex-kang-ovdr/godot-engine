# Native 모델·작업 기록·Undo 검증 · v0.3.0

검증 환경: **Godot 4.7.2.stable.official.ed1daf0bf**, Linux, headless 실행. 확인일은 **2026-11-27**이다. 아래 결과는 포함된 실제 GDScript와 EditorPlugin을 실행한 결과다. 현재 계약은 v0.3이며, 뒤의 v0.2 절은 도입 당시의 기능과 검증 이력을 보존한다.

| 검사 | 결과 | 실행 대상 |
| --- | --- | --- |
| 모델·포즈·트랜잭션·작업 기록 | **50 / 50** | `tests/test_core.gd` |
| Controller·독립 실행 UndoRedo·출력 기록 | **21 / 21** | `tests/test_controller.gd` |
| 실제 EditorUndoRedoManager 통합 | **22 / 22** | `tests/run_editor_undo.py`와 `tests/editor_undo/` |
| v0.2 실제 네트워크 포즈 평가 | **36 / 36** | `tests/test_graph.gd` |
| v0.2 Controller·실제 파일·단계 교체·Graph Scene | **30 / 30** | `tests/test_controller_v02.gd` |
| v0.2 전체 Studio 워크플로·이벤트 드래그 | **41 / 41** | `tests/test_workflow_v02.gd` |
| v0.2 긴 경로·대용량 검토 UI 제한 | **19 / 19** | `tests/test_ui_limits_v02.gd` |
| v0.3 two-bone IK·prepared sampling·IK Bake | **37 / 37** | `tests/test_graph_v03.gd` |
| v0.3 다중 키·클립보드·원자적 실패·네이티브 타임라인 입력 | **58 / 58** | `tests/test_keys_v03.gd` |
| v0.3 Agent 변경안·Bake 제어·세션 복원 후 재시도 | **47 / 47** | `tests/test_agent_v03.gd` |
| v0.3 Studio 통합·재생 캐시·Inspector 초안·Agent 상태 | **37 / 37** | `tests/test_studio_v03.gd` |
| v0.3 세션 숫자 정밀도·오류 overlay 원자적 거절 | **43 / 43** | `tests/test_session_precision_v03.gd` |
| v0.3 원본문서 hash scheme·실제 세션 왕복 안정성 | **22 / 22** | `tests/test_source_hash_v03.gd` |
| 실제 MCP stdio + Godot TCP bridge | **12 / 12 그룹**, 도구 **15개** | `tests/test_mcp.py` |

## 다시 실행하기

프로젝트 루트에서 실행한다. `godot`가 PATH에 없으면 설치된 Godot 4.7.2 실행 파일 경로를 사용한다.

```bash
godot --headless --path . --script res://tests/test_core.gd
godot --headless --path . --script res://tests/test_controller.gd
godot --headless --path . --script res://tests/test_graph.gd
godot --headless --path . --script res://tests/test_controller_v02.gd
godot --headless --path . --script res://tests/test_workflow_v02.gd
godot --headless --path . --script res://tests/test_ui_limits_v02.gd
godot --headless --path . --script res://tests/test_graph_v03.gd
godot --headless --path . --script res://tests/test_keys_v03.gd
godot --headless --path . --script res://tests/test_agent_v03.gd
godot --headless --path . --script res://tests/test_studio_v03.gd
godot --headless --path . --script res://tests/test_session_precision_v03.gd
godot --headless --path . --script res://tests/test_source_hash_v03.gd
python3 tests/run_editor_undo.py --godot /usr/local/bin/godot
python3 tests/test_mcp.py
```

`run_editor_undo.py`는 필요한 모델·Controller·IO 파일을 임시 프로젝트에 복사한 뒤 `godot --headless --editor`를 시작한다. 검증용 EditorPlugin을 실제로 활성화하고, 별도의 Node3D 장면을 연 상태에서 `EditorPlugin.get_undo_redo()`로 얻은 에디터 관리자를 사용한다. 실행 중인 사용자의 에디터 설정이나 Undo 기록은 변경하지 않는다. 검증 종료 시에만 이 임시 에디터 프로세스가 소유한 테스트 기록을 정리한다. EditorUndo와 MCP harness는 새 Core 모듈을 포함하도록 `core/*.gd`를 복사한다.

## 모델과 JSON 호환성

`core/motion_model.gd`는 `RefCounted` 기반의 순수 GDScript 모델이다. 웹 문서의 `playforge.motion-design/v2` 구조를 유지하며 노드, 연결, 기본 파라미터, 이벤트, 전이, 물리 설정, `animationLibrary`를 하나의 문서로 다룬다. 애니메이션 라이브러리 스키마는 `playforge.animation-assets/v1`이다.

원본 v4 세션 fixture를 별도의 데이터 변환 없이 불러온다. 테스트에서는 9개 커밋, 2개 분기, `c002` 검토 상태를 복원하고, 라이브러리 데이터의 정확한 일치를 확인한다. 트랙 ID와 키 ID는 단순히 채널 이름에서 다시 생성하지 않는다. 기존 채널을 수정하거나 키를 이동할 때 ID를 보존하므로 FBX Import로 생성된 트랙과 작업 기록의 참조가 이어진다.

`preview_commands(document, commands)`는 입력 문서를 깊은 복사한 초안에 명령을 순서대로 적용한다. 각 명령을 검증하고 하나라도 실패하면 변경된 문서를 반환하지 않는다. 사용자 입력과 Agent/MCP 명령 모두 동일한 모델 검증을 통과해야 한다. 성공 시 전체 문서, 변경 목록, 검증 결과를 반환하며 실제 반영은 Journal에서 수행한다.

검증은 필드 타입, 유한한 숫자, ID 중복, 본 계층, 키 프레임 충돌, 채널 중복, 문서 참조, 노드 연결의 포트 타입과 순환을 확인한다. 예를 들어 Float 출력은 Pose 입력에 연결할 수 없으며, 이미 점유한 입력 포트를 교체하려면 기존 연결을 먼저 해제해야 한다. 알 수 없는 명령 필드도 거부한다.

| 제한 | 값 |
| --- | --- |
| 한 번의 명령 묶음 | 32개 |
| 다중 키 선택 / 클립보드 | 1–1,024개 키 |
| 문서 JSON | 20 MiB |
| 스켈레톤 | 8개 |
| 스켈레톤당 본 | 128개 |
| 클립 | 32개 |
| 클립당 트랙 | 1,152개 |
| 트랙당 키 | 4,096개 |
| 전체 키 | 100,000개 |
| 작업 기록 / 분기 | 256개 / 64개 |
| request ID 기록 / 탐색 기록 | 1,024개 / 2,048개 |
| Controller의 세션 파일 입력·출력 | 정밀도 정보 포함 32 MiB |

## 포즈와 에셋 편집 정책

포즈 계산은 17본 샘플의 실제 계층을 따라 `Transform3D`를 누적한다. 로컬 TRS는 절대 로컬 변환이며, 회전은 도 단위 XYZ 값을 **Rz × Ry × Rx** 순서로 구성한다. 수치 테스트로 이 순서를 확인한다. 원본 포즈와 Root Motion 처리 후의 미리보기 포즈를 구분해 제공한다.

| 동작 | 구현 정책 |
| --- | --- |
| Linear / Step / Cubic | 선형, 정확한 키 경계의 Step, Cubic Hermite 보간 |
| 키 편집 / 이동 | 기존 키·트랙 ID 보존, 동일 프레임 충돌 거부 |
| 다중 키 | 선택·박스/Shift 선택, 이동·복제·삭제·보간 변경, 복사·붙여넣기를 공통 원자적 명령으로 처리 |
| Trim | 경계 값을 샘플링하고 Cubic 도함수를 보존한 뒤 프레임 재배치 |
| Clip Bake | 선택한 간격으로 해당 클립의 현재 TRS 곡선을 샘플링 |
| Graph Bake | Clip·Blend·Layer·설정된 two-bone IK의 최종 포즈를 고정 파라미터로 샘플링 |
| FPS 변경 | 키의 프레임 번호 유지; 재생 시간은 새 FPS를 따름 |
| Root Motion | 원본 XZ 이동과 제자리 미리보기를 분리, Y 유지 |
| 스켈레톤 재사용 | 본 ID·부모 계층 확인, TRS 오차 허용치 `1e-5` 적용 |

스켈레톤 비교의 오차 허용치는 native FBX Import에서 생기는 단정밀도 반올림을 수용하기 위한 것이다. 예를 들어 `0.22`와 `0.219999998`은 같은 rest pose로 취급하지만, 0.01 차이처럼 실제로 다른 rest pose는 거부한다. 회전은 Euler 숫자만 비교하지 않고 구성된 Basis를 비교한다.

Clip Bake와 Graph Bake는 입력이 다르다. `asset_bake_clip`은 개별 클립의 곡선을 다시 샘플링하고, `graph_export.gd`는 `motion_graph.gd`가 계산한 최종 포즈를 키로 만든다. v0.3 Graph Bake에는 활성화하고 구성한 two-bone IK의 결과도 포함된다. 생성된 키는 동일한 에셋 편집·FBX 출력 경로를 사용한다. 이벤트·전이·물리 설정은 편집·기록 가능한 데이터이며 물리 시뮬레이션이나 접촉·균형 동작을 실행하지 않는다.

## 작업 기록·검토·분기

`core/motion_journal.gd`는 커밋마다 완전한 스냅샷, 부모 ID, 분기 ID, 명령, 변경 목록을 보존한다. 여러 에셋·네트워크 명령을 한 묶음으로 반영하면 하나의 커밋과 하나의 native Undo 작업이 된다.

검토는 선택한 과거 스냅샷을 읽기 전용으로 보여준다. 라이브 문서와 revision은 바뀌지 않으며 직접 편집도 차단한다. 과거 시점에서 새 분기를 만들면 원래 분기의 미래를 보존한다. Undo 후 새 편집을 시작할 때도 폐기될 미래를 별도 분기로 남긴다.

Undo/Redo는 스냅샷 사이를 이동하고 전역 revision을 증가시킨다. 새 편집 커밋을 생성하지 않는다. 세션 파일에는 커밋과 분기뿐 아니라 현재 커서, 검토 시점, 탐색 기록, 출력 파일 기록도 포함한다. 잘못된 부모 참조, 순환하는 분기, 깨진 명령 메타데이터는 활성 문서를 바꾸기 전에 거부한다.

Agent/MCP 접근에는 현재 revision 검사, 쓰기 권한, 제스처 잠금, request ID 중복 방지를 적용한다. 같은 request ID와 같은 명령의 재시도는 기존 결과를 반환한다. 같은 ID를 다른 명령에 다시 쓰면 거부한다. JSON의 source 태그는 작업 분류용이며 외부 사용자를 인증하는 신원 증명으로 취급하지 않는다.

v0.3의 `motion_preview_graph_bake`는 실제 샘플링·클립 추가 검증 뒤 짧은 결과만 반환하고 문서·작업 기록·Undo를 바꾸지 않는다. `motion_bake_graph`는 현재 `expected_revision`과 고유 `request_id`를 받아 하나의 `asset_import_clip`으로 적용한다. 같은 요청은 Undo 후에도 원래 commit을 확인할 뿐 에셋을 다시 생성하지 않으며, `clip_in_live`로 현재 존재 여부를 알린다. 이 계약은 실제 세션 저장/불러오기 후에도 검증했다. 일반 `motion_apply_commands`의 revision 인자명은 `base_revision`이다. 정확한 도구별 요청·응답은 [MCP.md](MCP.md)에 있다.

### 세션의 숫자 정밀도와 선택적 복원 필드

세션 저장은 `JSON.stringify(..., "\t", true, true)`의 전체 정밀도를 사용한다. Godot 4.7.2의 숫자 파서는 이렇게 출력한 일부 float64도 1 ULP 다르게 읽는 경우가 실제 dense Bake에서 확인됐다. 따라서 `io/session_precision.gd`가 한 번 직렬화한 본문을 다시 파싱해 비교하고, 비트가 달라지는 float만 선택적 `nativeFloatPrecision` 필드에 보관한다. 원본 키·접선·pose 수치를 반올림하거나 다시 계산하지 않는다.

| 정밀도 필드 | 계약 |
| --- | --- |
| `schema` | `playforge.session-float64-overlay/v1` |
| `entries` | 최대 100,000개 보정 항목; 차이가 없으면 전체 필드를 생략 |
| `entries[].path` | 기존 객체의 문자열 키와 배열 정수 index 경로; 1–32단계 |
| `entries[].bits` | 원래 float64의 8바이트 little-endian 표현을 16자리 소문자 hex로 기록 |

불러오기는 경로·타입·깊이·개수·중복·hex 길이·유한 숫자를 먼저 확인한다. 복원하려는 숫자를 다시 full-precision JSON으로 만들고 파싱한 값이 현재 본문 숫자와 비트 단위로 일치해야 한다. 없는 필드·배열 범위 밖·문자열·boolean·객체를 덮어쓸 수 없다. 모든 항목을 확인한 뒤 독립적인 파싱 결과에 적용하고, 정밀도 필드를 제거한 세션을 일반 Journal·모델 검증에 전달한다. 네이티브 Object/Variant 역직렬화는 사용하지 않는다.

잘못된 overlay는 `INVALID_FLOAT_PRECISION` 오류로 거절한다. 활성 Journal·저장 경로·dirty 상태·Undo 기록은 바뀌지 않는다. 기존 overlay 없는 세션은 그대로 읽을 수 있지만, 과거 파일을 저장할 때 이미 반올림된 값까지 원복하는 기능은 아니다.

별도 **43개 회귀검사**는 실제 60프레임 Bake의 **9,333개 키와 접선·provenance 숫자**, 수십 ULP 차이의 저작 값, 부호 있는 0의 정확한 복원을 검사한다. 원본문서 해시·scheme과 Bake 재시도 정보도 유지된다. 중복 index 표현 `0`/`0.0`, 잘못된 마지막 보정, 비유한 값, 본문 불일치, 잘못된 대상·크기 제한과 원자적 거절을 포함한다.

### 원본문서 해시의 명시적 scheme

새 `sourceDocumentSha256`는 **`playforge.motion-document/canonical-json-number-v1`** 규칙을 사용한다. 해시용 사본에서 ±`(2^53−1)` 범위의 정확히 정수인 유한 float만 JSON 정수로 정규화한다. 이는 `20`과 `20.0`의 내부 타입 차이를 없애기 위한 것이며, 비정수를 반올림하지 않는다. 객체 키를 정렬하고 배열 순서를 보존한 full-precision JSON 앞에 `scheme + "\n"`을 붙인 UTF-8 바이트의 SHA-256이다. 실제 저작 문서는 바꾸지 않는다.

`Graph.prepare`와 Bake report는 `source_document_hash_scheme`, prepared program은 `get_source_hash_scheme()`, recipe와 Graph Scene receipt는 `sourceDocumentHashScheme`를 제공한다. 문서의 해시와 Bake 출력 노드·고정 파라미터·FPS는 별도 필드로 확인한다. scheme이 없는 과거 recipe를 새 규칙의 결과로 재해석하지 않는다. **22개 원본문서 해시 검사**는 정수 표현·객체 순서·비정수 변경 감지 및 실제 Controller 파일 저장/불러오기 후 dense snapshot의 해시 일치를 검증한다.

## 실제 Godot Undo 통합

에디터에서는 `EditorUndoRedoManager.create_action()`에 Journal을 `custom_context`로 전달한다. 실제 열린 장면이 있는 검사에서도 이 RefCounted 컨텍스트는 `GLOBAL_HISTORY`로 해석된다. Motion 명령을 등록한 뒤에도 열린 장면의 Undo 작업 수와 저장 버전은 변하지 않는 것을 확인했다. 독립 실행 데모에서는 같은 Controller가 자체 `UndoRedo`를 사용한다.

Motion Undo/Redo 버튼은 현재 전역 기록의 해당 방향 작업이 `[Motion]`으로 시작할 때만 동작한다. 다른 에디터 작업을 건너뛰거나 대신 소비하지 않는다. 세션 불러오기는 새 Journal 인스턴스로 교체하는 Undo 작업이다. 이전 세션의 기록과 출력 ledger를 보존하며, 불러오기 자체를 Undo/Redo하면 각 세션의 ledger도 함께 복원된다. 세션을 불러올 때 사용자의 기존 에디터 Undo 기록을 지우지 않는다.

에디터 메뉴에서 드래그 도중 Undo를 실행할 때에는 Controller가 먼저 `busy`와 Journal 제스처 잠금을 해제하고 `gesture_cancel_requested`를 동기적으로 발행한다. UI가 미완료 드래그 미리보기를 취소한 뒤 스냅샷 이동을 수행한다. 테스트는 일반 편집과 세션 교체 양쪽에서 취소 신호, 커서, 문서, ledger가 함께 일치하는 것을 확인한다.

UI 버튼 상태는 Journal 변경 신호만으로 갱신하면 안 된다. Journal 변경 직후에는 native Undo 작업이 아직 등록되지 않을 수 있고, Undo 콜백 실행 중에도 native 커서 변경이 끝나지 않았을 수 있다. 따라서 Controller는 다음 상태를 함께 관찰한다.

- EditorUndoRedoManager의 `history_changed`와 `version_changed`.
- 실제 `GLOBAL_HISTORY` UndoRedo의 `version_changed`.
- 독립 실행 UndoRedo의 `version_changed`.
- 새 작업을 등록한 직후의 명시적인 `changed` 신호.

검증에서는 UI와 동일하게 Controller의 `changed`를 구독하고, 첫 편집 직후 Undo, Undo 직후 Redo가 다른 클릭 없이 사용 가능해지는지 확인한다. 종료 시 신호를 해제하고 독립 실행용 UndoRedo 객체를 해제한다. 에디터가 소유한 전역 UndoRedo 객체는 해제하지 않는다.

## 출력 파일의 출처 기록

FBX Export 결과는 현재 선택된 스냅샷에 연결한다. 영수증에는 고유 ID, `sourceCommitId`, `sourceRevision`, `clipId`, 파일명, 파일 크기, export 설정을 담는다. 파일 출력 기록은 편집 커밋을 새로 만들거나 authoring revision을 증가시키지 않는다. Export 후 Undo가 파일을 삭제하지도 않는다.

세션 저장은 현재 Journal의 출력 기록을 그대로 저장한다. 과거 시점을 검토하면서 Export하면 그 검토 스냅샷이 출처가 된다. 실제 FBX 파서·Writer·Godot Animation 리소스의 검증 범위와 지원 형식은 [FBX_PIPELINE.md](FBX_PIPELINE.md)를 참고한다.

## 참고 API

- [Godot EditorUndoRedoManager](https://docs.godotengine.org/en/latest/classes/class_editorundoredomanager.html): custom context, 전역·장면 기록, history/version 신호.
- [Godot UndoRedo](https://docs.godotengine.org/en/latest/classes/class_undoredo.html): 작업 등록과 버전 변경 신호.

위 API 설명과 별개로, 이 문서의 통과 수와 호환성 결과는 포함된 테스트를 Godot 4.7.2에서 실행해 확인한 범위다.

## v0.3 — 현재 그래프·키 편집·Agent 계약

### 불변 스냅샷을 준비한 뒤 반복 평가

`Graph.prepare(document, output_id='')`는 문서와 출력 노드를 검증하고, 원본을 깊게 복사한 읽기 전용 snapshot과 원본 해시를 소유한 program을 반환한다. `program.evaluate(seconds, parameters={})`는 그 snapshot으로 여러 프레임을 평가한다. 시간·동적 파라미터 검증은 매 호출 유지한다. 반환된 locals·skeleton·IK metadata나 호출자의 원본 문서를 바꿔도 준비된 snapshot은 변하지 않는다.

네이티브 재생은 Journal 인스턴스·선택 commit·revision을 기준으로 program을 갱신하고, Inspector 초안은 검증한 별도 program으로 미리 본다. Graph Bake와 저장 씬의 재로드 포즈 검증도 한 program을 재사용한다. 호출자가 문서나 선택 출력을 바꿨다면 새로 prepare해야 한다. 일회성 `Graph.evaluate(document, ...)`도 유지하며, 이 공개 진입점은 문서 검증을 생략하지 않는다. 준비 단계는 AnimationTree 컴파일이나 게임 런타임 코드 생성이 아니다.

### 실제 two-bone IK

직접 연결된 Root → Mid → Tip의 위치 목표를 푸는 analytic solver다. Root와 Mid의 회전을 바꾸며 기존 본 길이와 로컬 translation을 유지한다. Target/Pole은 meter 단위 skeleton-space XYZ 좌표이고, Weight 0–1은 입력·해결 포즈의 회전을 혼합한다. 체인과 **모든 상위 본의 샘플 scale은 `(1,1,1)`**이어야 한다. 균일한 값이라도 1이 아닌 scale은 `IK_UNSUPPORTED_SCALE`로 거절한다.

도달 범위를 벗어난 Target은 길이를 유지한 최대·최소 도달 위치로 제한한다. Root와 겹친 목표나 일직선 Pole에는 결정적인 fallback과 진단을 제공한다. 끈 IK는 입력을 그대로 통과시키며, 체인 설정이 없는 이전 세션은 `IK_BYPASSED` 경고를 유지한다. 이전 성공 포즈를 실패 결과로 다시 사용하지 않는다. 평가 결과의 `ik`에는 노드별 target·pole·실제 tip·거리·clamped·weight가 들어간다.

| `set_node.values` | 저장 필드 | 의미 |
| --- | --- | --- |
| `ik_root_bone` / `ik_mid_bone` / `ik_tip_bone` | `ikRootBone` / `ikMidBone` / `ikTipBone` | 같은 리그의 서로 다른 직접 부모·자식 본 |
| `ik_target` / `ik_pole` | `ikTarget` / `ikPole` | 유한한 skeleton-space XYZ 배열 |
| `weight` / `enabled` | `weight` / `enabled` | IK 노드의 0–1 영향도 / 사용 여부 |

처음 구성할 때는 세 본과 Target/Pole을 함께 제공한다. 이후 같은 의미적 명령으로 Target만 변경할 수도 있다. 검증은 독립적인 원 교차 기하 계산, 회전·이동한 상위 본, 반대 Pole, 0/0.5/1 Weight, 도달 불가·겹침·0길이·잘못된 체인·scale 거절을 포함한다. IK 결과를 실제 키로 Bake한 포즈와 저장한 native 씬 재로드 포즈도 비교한다. 물리·접지 추적·retargeting·effector 회전 목표·FBX IK constraint 직렬화는 구현 범위가 아니다.

### 다중 키와 검토 가능한 Agent 변경안

`core/key_batch.gd`의 `asset_transform_keys`는 1–1,024개 `track_id`/`key_id` 선택을 이동·복제·삭제하거나 보간을 바꾼다. `asset_paste_keys`는 상대 프레임과 채널 정보를 가진 `playforge.key-clipboard/v1` 데이터를 사용한다. 모든 목적 프레임·값·충돌·키 한계를 확인한 뒤 새 클립을 반환하므로, 뒤쪽 키가 실패해도 앞쪽 키만 적용되지 않는다. 값 이동은 같은 채널의 선택에 한정한다. Controller가 전체 작업을 하나의 commit과 Undo action으로 반영한다.

Agent 패널은 before/after Tree를 우선 표시하며 편집 가능한 명령 JSON과 결과 상세 탭을 제공한다. 성공한 Preview의 revision·명령 텍스트가 현재 상태와 일치할 때만 Apply를 켠다. revision 변경, 사용자·프로그램의 JSON 변경, 읽기 전용·검토·gesture 상태를 실제 제출 시점까지 다시 확인한다. Tree 200행, 명령 65,536자, 결과 상세 49,152자 제한은 표시·입력 경계이며 적용된 Journal 데이터를 줄이지 않는다.

MCP는 **15개 도구**, 실제 Python stdio + Godot bridge는 **12개 통합 그룹**으로 검증했다. Bake Preview의 무변형성, stale revision, 쓰기 스위치·capability·gesture, 같은 요청의 단일 적용, Undo 후 재시도와 Redo를 포함한다. Agent/Controller 검증 **47개**, 다중 키 검증 **58개**, Studio 통합 검증 **37개**가 통과했다. 상세 항목은 위 실행 파일과 [MCP.md](MCP.md)를 참조한다.

## v0.2 이력 — 실제 네트워크 평가와 노드 속성 편집

**이 절은 v0.2 도입 당시의 동작을 기록한다.** 당시의 IK pass-through는 현재의 미구현 상태를 뜻하지 않는다. v0.3의 설정된 체인은 위 two-bone solver를 사용하며, 설정이 없는 이전 세션의 호환 경로만 pass-through를 유지한다.

v0.2는 `core/motion_graph.gd`를 추가한다. 그래프의 연결과 노드 속성이 실제 3D 포즈 계산에 반영된다. 각 호출은 문서와 입력을 검증하고 독립적으로 평가하므로 이전 재생 호출이나 UI 상태에 의존하지 않는다. 클립·키 편집과 같은 스냅샷을 사용하며 입력 문서를 수정하지 않는다.

```gdscript
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
var pose = Graph.evaluate(document, elapsed_seconds, {"speed": 3.5})
var validation = Graph.validate(document)
```

`evaluate(document, seconds, parameters={}, output_id='')`는 다음 값을 반환한다. `output_id`를 생략하면 `output` 노드를 우선 사용하며, 해당 ID가 없다면 첫 Output 노드를 사용한다. 특정 Pose 노드 ID를 전달하면 그 지점까지 평가할 수 있다.

| 반환 필드 | 의미 |
| --- | --- |
| `ok` | 요청한 출력 포즈의 계산 성공 여부 |
| `world` | 본 ID별 실제 `Transform3D` 세계 변환 |
| `locals` | 본 ID별 canonical 로컬 TRS 배열. 회전은 Rz × Ry × Rx의 도 단위 XYZ |
| `skeleton` | 출력에 사용한 본 계층과 기준 포즈 |
| `root_delta` | 현재 샘플 위상에서의 Root 변위. 반복 횟수 누적 이동량이 아님 |
| `diagnostics` | `level`, `code`, `node_id`, `message`가 있는 진단 배열 |
| `weights` | Blend와 Layer의 실제 입력별 가중치 |
| `samples` | 평가에 참여한 노드별 clip ID, 프레임, loop, 재생 속도 |
| `output_id` / `seconds` / `parameters` | 평가에 실제 사용한 출력·시간·파라미터 |

실패하면 `ok=false`이며 `world`와 `locals`는 빈 객체다. 이전의 성공 포즈를 재사용하지 않는다. `validate(document, output_id='')`는 기본 파라미터와 0초에서 동일한 평가를 실행하고 성공 여부와 진단을 반환한다. 따라서 현재 조건에서 참여하지 않는 Blend 입력은 평가되지 않을 수 있다. 바인딩되지 않은 클립은 미사용 상태에서도 경고로 표시하고, 그 클립이 출력에 필요해지면 오류로 처리한다.

### 지원 노드의 실제 동작

| 노드 | 동작 |
| --- | --- |
| Clip | 클립 작업 구간에서 초 단위 시간을 프레임으로 변환. 재생 속도·위상·Loop 적용 |
| Parameter | `speed`, `turn`, `blend` 중 하나를 Float 출력으로 전달 |
| Blend | A/B/C를 세 임계점 사이에서 인접한 두 입력으로 선형 혼합 |
| Blend2 | A/B를 연결된 Float Weight 또는 저장된 Weight로 혼합 |
| Layer | Base 위에 별도 클립을 지정한 본과 모든 자손 본에 Weight만큼 덮어 혼합 |
| Output | 연결된 최종 Pose 출력 |
| IK | 입력 Pose를 통과시킴. 켜져 있으면 `IK_BYPASSED` 경고를 명시적으로 반환 |

위치와 스케일은 선형 보간하며 회전은 정규화된 Quaternion의 `slerp()`로 혼합한다. 결과를 canonical XYZ로 변환한 뒤 원래 Basis로 재구성하는 수치 검사를 포함했다. 실제 다축 회전 클립의 그래프 중간값도 Quaternion 기대값과 비교한다. 이 방식은 각 Euler 각도를 독립적으로 평균 내는 방식과 다르다. 관련 API는 [Quaternion.slerp](https://docs.godotengine.org/en/4.7/classes/class_quaternion.html)와 [Basis.get_euler](https://docs.godotengine.org/en/4.7/classes/class_basis.html)에 근거한다.

혼합할 클립의 본 계층과 기준 포즈가 다르면 `INCOMPATIBLE_SKELETON` 오류를 반환한다. 이 버전은 자동 리타게팅을 수행하지 않는다. Layer의 mask는 로컬 TRS를 제어하며, 부모 본을 변경하면 그 자손의 세계 포즈에도 반영된다. 빈 mask는 전신을 의미한다. Root 본이 mask에 없으면 Base의 `root_delta`를 유지한다.

### `set_node` 명령

다음과 같이 기존 트랜잭션 API에서 의미 있는 노드 속성을 편집한다.

```json
{
  "op": "set_node",
  "node_id": "upper",
  "values": {
    "clip_asset_id": "clip:aim",
    "weight": 0.65,
    "mask_bones": ["Spine"],
    "enabled": true
  }
}
```

| 명령 속성 | 문서 저장 필드 | 적용 노드 / 범위 |
| --- | --- | --- |
| `label` | `label` | 모든 노드, 기존 이름 제한 |
| `enabled` | `enabled` | 모든 노드, boolean |
| `clip_asset_id` | `clipAssetId` | Clip / Layer, 실제 클립 ID |
| `playback_speed` | `playbackSpeed` | Clip / Layer, 0–4 |
| `phase_offset` | `phaseOffset` | Clip / Layer, 0–1 |
| `loop` | `loop` | Clip / Layer, boolean |
| `parameter_name` | `parameterName` | Parameter, speed / turn / blend |
| `blend_positions` | `blendPositions` | Blend, -10–10 범위의 엄격히 증가하는 숫자 3개 |
| `weight` | `weight` | Layer / Blend2, 0–1 |
| `mask_bones` | `maskBones` | Layer, 중복 없는 본 ID 배열 |

재생 속도 0은 위상 오프셋 위치를 유지한다. Loop는 작업 구간의 길이로 modulo 계산하며, 비반복 클립은 마지막 프레임에서 멈춘다. 위상 오프셋은 전체 파일 길이가 아닌 현재 작업 구간을 기준으로 한다. 각 클립은 자신의 FPS와 길이에 따라 샘플링하며 클립 간 자동 보행 위상 동기화나 foot-lock을 수행하지 않는다.

`enabled=false`인 Layer/IK는 입력 포즈를 통과시키며 Blend/Blend2는 A 입력을 사용한다. Clip은 해당 스켈레톤의 기준 포즈, Parameter는 0을 반환한다. Output은 연결된 포즈를 통과시킨다. v0.2 당시에는 IK solver를 구현하지 않았으므로 기본 문서에서 Foot IK를 꺼 두었다. v0.3도 기본 설정은 끈 상태로 시작하지만, 체인을 구성해 활성화하면 실제 solver를 실행한다.

기본 문서는 기존 Walk/Idle 샘플로부터 제작한 **Run_Fwd**와 **UpperBody_Aim**을 추가해 총 5개 클립을 포함한다. 이 둘은 `source.kind = generated-sample`로 출처를 표시하고 원본 샘플 ID를 보존한다. Run 노드를 실제 Run 클립에 연결하고, Upper Body Layer는 Aim 클립과 Spine 자손 mask를 사용한다. 기존 v4 웹 세션 fixture는 변경하지 않았다. 해당 세션을 불러오면 미바인딩 Layer와 활성 IK에 대한 명시적 경고가 발생한다.

36개 추가 검사에는 Idle/Walk/Run endpoint, 중간 혼합, Root 변위, 마스크 범위, 재생 속도, 반복 경계, phase offset, 비반복 끝점, disabled bypass, Blend2와 Parameter 연결, 전신 Layer, 불일치 스켈레톤, 잘못된 값 거부, 명령 묶음 rollback 및 오래된 세션의 진단을 포함한다. 기존 모델·Journal 46개 검사도 새 기본 문서에서 다시 통과했다.

Graph Scene 출력 기록은 `kind: graph-scene`을 사용한다. 원본 snapshot의 `outputNodeId`가 실제 Pose 노드를 가리키는지 확인하고, Bake로 만든 임시 클립 ID는 선택적인 `derivedClipId`로 기록한다. 원본 라이브러리에 파생 클립이 없어도 출처를 올바르게 보존할 수 있다. 다른 파일 출력은 기존의 원본 `clipId` 검증을 유지한다. 원본 Pose 참조의 유효성, Parameter/없는 노드의 거부, 세션 roundtrip 검사를 추가했다. 이벤트의 이름·트랙과 전이의 시작·도착 상태가 빠진 문서도 UI 생성 전에 거부하도록 검사해 모델·Journal 검사는 총 50개다.

### v0.2 Controller의 실제 파일 검사

`test_controller_v02.gd`는 실행마다 고유한 임시 디렉터리에서 실제 세션 JSON과 Graph Scene을 쓰고 다시 읽는다. 한 세션을 불러온 뒤 native Undo로 이전 세션에 돌아가 저장해도 불러온 다른 파일이 덮어써지지 않는 것을 확인한다. 각 Journal의 저장 경로와 저장 시점 stamp는 함께 복원된다.

기존 파일을 새 스냅샷으로 교체하는 저장과, 최종 rename을 실패시키는 경우를 각각 검사한다. 후자는 기존 파일·디렉터리 내용, 저장 경로, dirty 상태를 보존하고 자신의 임시 파일만 제거해야 한다. 잘못된 세션 JSON을 읽어도 활성 Journal과 Undo 기록은 그대로 유지된다.

과거 단계 교체는 별도 Journal에 부모 시점 분기와 수정 명령을 먼저 적용한다. 실패하면 빈 분기나 Undo 작업을 만들지 않는다. 성공하면 원래 미래를 남기고 한 번의 Undo로 정확한 원래 검토 workspace에 돌아온다. Controller의 UI busy 플래그와 별개로 Journal의 gesture owner 잠금도 존중하는지 검사한다.

Graph Bake는 실제 편집 가능한 클립을 한 트랜잭션으로 추가하며 source commit과 전체 graph recipe를 보존한다. 중복 clip ID 실패는 문서를 변경하지 않는다. Graph Scene 검사는 검토 중인 snapshot을 내보낸 뒤 실제 `PackedScene`을 다시 열어 17본 `Skeleton3D`와 `AnimationPlayer`를 확인한다. 비어 있는 `output_id`와 기본 이름이 아닌 Output 노드도 평가기가 선택한 실제 출력 ID로 provenance를 기록한다.

### v0.2 전체 Studio의 의미적 UI 통합 검사

`test_workflow_v02.gd`는 전체 Studio와 실제 Controller를 생성한다. 에셋 검색·필터 선택, 노드 Inspector의 `set_node`, Network 미리보기의 일시적인 speed 변경, 제어 값 기록, native Undo/Redo, Graph Bake 버튼으로 새 클립을 생성하고 선택하는 동작을 연결된 Control 신호로 검증한다.

이벤트 구간 검사는 `motion_event_timeline.gd`가 그린 실제 hit-map에서 좌표를 얻고 `_gui_input()`으로 입력을 전달한다. 몸체 이동과 시작·끝 핸들 조절은 여러 motion 입력 뒤 한 번의 `set_event_range`와 native Undo 작업으로 기록되어야 한다. 드래그 중 Agent 변경을 막고, Escape와 외부 native Undo가 진행 중인 드래그를 취소하며, 취소 뒤 도착한 pointer release는 오래된 미리보기를 커밋하지 않는지 확인한다.

Review에서는 선택한 그래프 변경의 이전·이후 값과 실제 출력 포즈, 부모 비교 포즈가 일치하는지 검사한다. 키·이벤트·노드 편집 컨트롤은 함께 잠기며 Live로 복귀하면 다시 사용할 수 있다. 테스트는 41개 검사를 통과했다. 이 검사는 native Control의 의미적 입력과 연결을 확인하며, 운영체제의 실제 마우스 전달이나 렌더링 픽셀·타이포그래피 검수를 대신하지 않는다.

### 긴 경로와 대용량 검토 데이터

`test_ui_limits_v02.gd`는 1,000자를 넘는 경로와 긴 오류 메시지로 실제 결과 창을 구성하고 layout 후 높이가 600px 이하인지 확인한다. 경로와 오류는 고정된 RichTextLabel 영역을 사용하고 전체 경로는 tooltip에서도 확인할 수 있다. 긴 Import 요약은 72px 영역을 유지하며 짧은 요약보다 팝업을 키우지 않는다.

실제 60프레임 Graph Bake가 만든 대용량 명령으로 검토 UI를 검사한다. 65,536자를 넘는 명령은 작은 읽기 전용 안내로 표시하고 inline 단계 교체를 막는다. diff와 결과 상세의 표시 범위도 제한하지만, Journal의 명령·스냅샷과 별도로 보관한 전체 명령 배열은 변경하지 않는다. 정상 크기의 단계로 돌아가면 편집과 교체 버튼이 복원되고, 같은 단계에서 다른 UI 갱신이 발생해도 사용자가 작성 중인 JSON 초안은 유지된다.

명령 JSON 저장은 Godot의 `full_precision=true`로 전체 배열을 직렬화한다. 테스트는 저장 파일이 기대한 전체 JSON과 바이트 단위로 일치하는지 확인하고, 다시 파싱한 모든 필드도 비교한다. Godot JSON 파서의 이진 부동소수점 반올림을 고려해 숫자 비교에는 `1e-12 × max(1, |값|)` 허용 오차를 사용했다. 이 검증에서 숫자 재파싱의 최대 절대 오차는 약 `1e-14`였다. 파일의 누락·잘림이나 명령의 필드·배열 변경은 허용하지 않는다. 19개 검사를 통과했으며 UI layout 검증 범위를 넘어 운영체제별 창 관리 동작까지 보증하지는 않는다.
