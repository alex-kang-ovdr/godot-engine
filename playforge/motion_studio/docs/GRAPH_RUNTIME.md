# Motion Graph 평가와 Bake · v0.3.0

**Motion Network는 클립 혼합과 실제 two-bone IK를 계산합니다.** `core/motion_graph.gd`는 시간·파라미터에 따라 클립을 샘플링하고 Blend/Layer/IK를 합성합니다. v0.3의 준비된 평가기는 검증한 문서를 불변 snapshot으로 보관해 반복 샘플링에 재사용합니다. `io/graph_export.gd`는 그 결과를 편집 가능한 클립과 독립 `AnimationPlayer` 씬으로 Bake합니다.

실시간 프리뷰는 애드온의 GDScript 평가기를 사용하고, 출력 씬은 Bake 시 고정한 파라미터의 애니메이션을 재생합니다. `AnimationTree` 컴파일, `SkeletonModifier3D` 런타임 연결, 리타게팅·물리 시뮬레이션은 제공하지 않습니다. IK는 세 본으로 이루어진 직접 체인의 끝 위치를 푸는 결정론적 해석식 솔버입니다.

## 1. UI 작업 흐름

**Motion Network → 노드 선택 → Node Inspector → Play Graph / 시간 슬라이더 → Speed 확인 → 그래프 Bake 또는 Graph Scene** 순서로 사용합니다.

- **Node Inspector:** Clip/Layer의 에셋·재생 속도·위상·Loop, Parameter의 이름, Blend의 세 임계점, Blend2/Layer의 가중치, Layer의 본 마스크, IK 체인·Target·Pole·영향도를 편집합니다.
- **LIVE CONTROL → Speed:** 문서를 바꾸지 않는 미리보기 값입니다. **제어 값 기록**을 눌러야 공통 `set_parameters` 명령으로 기록됩니다.
- **그래프 Bake:** UI에서 선택한 길이를 0초부터 30 FPS로 샘플링하고 독립 클립을 추가합니다. 추가는 한 저작 트랜잭션이며 Undo할 수 있습니다. 결과 클립은 키 편집·Trim·FBX Export에 사용할 수 있습니다.
- **Graph Scene:** 같은 방식으로 샘플링한 결과를 `.tscn`으로 저장합니다. 원본 snapshot·Output 노드·파일 해시를 artifact receipt에 남깁니다. 파일 생성은 저작 Undo 대상이 아닙니다.

기본 그래프는 Idle/Walk/Run의 3방향 혼합 위에 `UpperBody_Aim`을 Spine 하위 본에 적용합니다. 기본 Foot IK는 꺼져 있습니다. 현재 출력·가중치·진단이 프리뷰 옆에 표시됩니다.

## 2. 평가 API

```gdscript
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")

var document = JSON.parse_string(FileAccess.get_file_as_string(
    "res://addons/playforge_motion/resources/default_document.json"
))
var validation = Graph.validate(document, "output")
# {ok, diagnostics, output_id}

var pose = Graph.evaluate(document, 0.5, {"speed": 3.4}, "output")
# 성공: {ok, locals, world, skeleton, root_delta, diagnostics,
#        weights, samples, ik, output_id, seconds, parameters}
```

`seconds`는 경과 시간이며 프레임 번호가 아닙니다. 0 이상의 유한한 수를 사용합니다. 생략한 파라미터는 `document.defaultParameters`를 사용합니다.

| 파라미터 | 범위 | 역할 |
|---|---:|---|
| `speed` | 0–6 | 기본 3방향 Blend의 입력; 기본값 2.2 |
| `turn` | -1–1 | Parameter 노드가 선택해 연결할 수 있는 값 |
| `blend` | 0–1 | Blend2/Layer에 별도 weight가 없을 때의 기본값 |

파라미터 이름 자체가 캐릭터 이동·회전·물리 제어기를 실행하지는 않습니다. 연결된 Parameter와 Blend/Layer가 사용합니다.

`output_id`를 비우면 `output`이라는 Output 노드를 우선 선택하고, 없으면 첫 Output을 선택합니다. 진단을 위해 Clip·Blend·Layer 등 중간 Pose 노드를 지정할 수도 있습니다. Parameter는 Pose 출력으로 사용할 수 없습니다.

### 반환 포즈

```gdscript
pose.locals["UpperLeg_L"]
# {translation:[x,y,z], rotation:[x,y,z], scale:[x,y,z]}

pose.world["UpperLeg_L"]
# Godot Transform3D — Skeleton 공간의 FK 결과

pose.weights["locomotion"]
# 예: {a:0.5, b:0.5, c:0.0}

pose.samples["walk"]
# {clip_id, frame, loop, playback_speed}

pose.ik["foot_ik"]
# 설정되어 실제 실행된 IK만 포함:
# {root_bone, mid_bone, tip_bone, target, pole, tip,
#  tip_distance, clamped, weight}
```

`locals`는 source 클립의 Root Motion 정책과 그래프 혼합을 **이미 적용한** absolute bone-local TRS입니다. 단위는 meter, Y-up, degree이며 회전 행렬은 `Rz × Ry × Rx`입니다. `world`는 부모 변환을 곱한 FK 결과이며 게임 Scene의 추가 부모 노드 변환을 포함하지 않습니다.

이 API는 문서·작업 기록·재생 커서를 변경하지 않습니다. 같은 문서·시간·파라미터에는 같은 포즈를 반환합니다. MCP에서는 Vector3를 배열로, Transform3D를 `{origin, basis_columns}`로 변환합니다.

### 반복 평가용 snapshot

```gdscript
var ready = Graph.prepare(document, "output")
if ready.ok:
    var program = ready.program
    var pose_a = program.evaluate(0.0, {"speed": 2.2})
    var pose_b = program.evaluate(1.0 / 30.0, {"speed": 3.4})
    var default_parameters = program.get_parameters() # 독립 사본
    var source_sha256 = program.get_source_hash()
    var source_hash_scheme = program.get_source_hash_scheme()
    var output_id = program.get_output_id()
```

`prepare`는 전체 문서·애니메이션 라이브러리를 한 번 검증하고 deep copy를 만든 뒤 내부 Dictionary와 Array를 재귀적으로 읽기 전용으로 만듭니다. 이후 원본 클립·스켈레톤·노드를 바꾸거나 이전 평가 결과의 `locals`, `skeleton`, `ik` 또는 `get_parameters()` 반환값을 편집해도 준비된 snapshot에는 반영되지 않습니다. 공개 메서드는 수정 가능한 내부 source 참조를 반환하지 않습니다.

`program.evaluate`는 매 호출마다 시간·동적 파라미터와 실제 실행 경로의 오류를 확인합니다. 전체 라이브러리 검증은 반복하지 않습니다. `Graph.evaluate(document, ...)`는 외부 입력에 대한 전체 검증을 계속 수행하므로 직접 전달한 문서를 수정한 후에도 잘못된 데이터가 우회되지 않습니다.

호출자는 문서 revision·선택 commit·미리보기용 수정안이 바뀌면 `prepare`를 다시 호출해야 합니다. 같은 snapshot의 시간과 실시간 제어 값만 바꾸는 동안에는 기존 program을 재사용할 수 있습니다. 준비 결과는 현재 기본 파라미터 경로를 실행하지 않으므로, 요청한 파라미터가 사용하지 않는 미바인딩 분기 때문에 준비 자체가 실패하지 않습니다.

### 검증의 범위

`Graph.validate(document, output_id)`는 **0초·문서 기본 파라미터**로 평가합니다. 모든 시간·모든 파라미터 조합의 실행을 보장하는 검사는 아닙니다. 가중치가 0인 입력 경로는 현재 포즈 계산에 사용하지 않으므로 파라미터를 바꾼 후 다시 평가해야 합니다.

Graph Bake는 문서 구조를 확인한 뒤 **요청한 파라미터와 시작 시간**으로 첫 포즈를 평가합니다. 예를 들어 기본 Speed에서 미바인딩 Run이 필요하더라도, 요청 Speed가 Idle만 사용하는 유효한 경로라면 Bake할 수 있습니다. 미바인딩 노드 진단은 남습니다. 실제 선택한 경로가 미바인딩이면 실패합니다.

## 3. 노드·혼합·타이밍 계약

| 노드 | 입력 | 실제 동작 |
|---|---|---|
| `clip` | 없음 | `clipAssetId`의 작업 구간을 시간·속도·위상·Loop에 맞춰 샘플링 |
| `param` | 없음 | `parameterName`의 float 값을 반환; 기본 이름은 `speed` |
| `blend` | Pose `a/b/c`, 선택 float `speed` | 증가하는 세 `blendPositions` 사이에서 인접한 두 Pose를 선형 가중치로 혼합 |
| `blend2` | Pose `a/b`, 선택 float `weight` | weight로 두 Pose를 혼합; 입력이 없으면 노드 weight 또는 기본 blend |
| `layer` | Pose `base` | 자체 `clipAssetId`를 샘플링해 선택 본과 자손에 override 혼합 |
| `ik` | Pose `pose` | 설정된 직접 3본 체인의 끝 위치를 Target/Pole로 해석식 계산하고 영향도만큼 혼합. 설정 없는 기존 노드는 `IK_BYPASSED` 경고와 함께 통과 |
| `output` | Pose `pose` | 연결된 Pose를 최종 출력 |

Position과 Scale은 선형 보간하고, Rotation은 정규화한 quaternion의 `slerp`로 혼합합니다. Euler 세 축을 각각 평균하지 않습니다. 결과는 Godot `EULER_ORDER_ZYX`로 canonical XYZ degree를 복원합니다. 서로 다른 계층·기준 TRS의 스켈레톤은 혼합을 거절합니다.

Layer의 `maskBones`는 본 ID 배열이고 자손을 포함합니다. 빈 마스크는 전체 본을 뜻합니다. Layer는 additive delta 레이어가 아닌 **override pose blend**입니다. weight가 0이면 Base를 유지합니다. 미바인딩 Layer는 Base를 통과시키며 경고합니다.

Clip/Layer의 프레임 계산은 다음과 같습니다.

```text
span    = rangeEnd - rangeStart
elapsed = seconds × clip.fps × playbackSpeed + phaseOffset × span
frame   = rangeStart + (loop ? positive_mod(elapsed, span) : clamp(elapsed, 0, span))
```

- `playbackSpeed`: 0–4. 0이면 phase 위치를 유지합니다.
- `phaseOffset`: 0–1. 작업 구간 길이에 대한 비율입니다.
- `loop`: 지정하지 않으면 source clip의 Loop를 사용합니다. 반복 경계에서는 작업 구간 시작으로 돌아갑니다.
- `blendPositions`: 기본 `[0, 2.2, 6]`. -10–10 범위에서 엄격하게 증가하는 세 값입니다.
- `weight`: 0–1.
- `enabled=false`: Clip은 기준 포즈, Parameter는 0, Blend/Blend2는 A, Layer/IK는 입력 Pose를 사용합니다. Output은 연결된 Pose를 통과시킵니다.

### Two-bone IK

`core/analytic_ik.gd`는 입력 포즈의 Root→Mid→Tip 두 구간 길이를 측정하고, 목표 방향과 Pole 평면에서 Mid 위치를 계산한 뒤 Root와 Mid의 local 회전을 바꿉니다. 입력의 local translation과 scale은 유지합니다. 영향도가 1보다 작으면 입력 회전과 해를 quaternion `slerp`로 혼합합니다.

| 문서 필드 | 계약 |
|---|---|
| `ikRootBone`, `ikMidBone`, `ikTipBone` | 서로 다른 본 ID. Mid의 직접 부모는 Root, Tip의 직접 부모는 Mid여야 함 |
| `ikTarget` | `[x,y,z]`, Skeleton 공간의 절대 위치, meter |
| `ikPole` | `[x,y,z]`, 굽힘 방향을 정하는 Skeleton 공간의 절대 위치 |
| `weight` | 0–1. 생략하면 1. 0은 입력 포즈, 1은 완전한 위치 해 |
| `enabled` | false이면 입력 포즈 그대로 통과 |

다섯 IK 전용 필드가 모두 포함된 상태로 저장해야 합니다. UI·MCP의 `set_node` 초기 설정에서는 체인 세 본과 두 점을 함께 전달하고, 설정을 마친 뒤에는 개별 값을 변경할 수 있습니다. Target/Pole은 세 축이 모두 유한해야 하며 문서 좌표 범위는 축마다 ±100000입니다. 체인과 모든 조상의 **샘플된 local scale은 `(1,1,1)`** 이어야 합니다. 비균일 scale뿐 아니라 `(2,2,2)` 같은 균일 확대도 현재 솔버의 지원 범위 밖이며 `IK_UNSUPPORTED_SCALE`로 거절합니다. 비활성화한 IK에는 이 실행 조건을 적용하지 않습니다.

도달 가능한 Target에 대한 완전 영향도의 해는 끝 위치와 입력 구간 길이를 보존합니다. 너무 멀거나 가까운 Target은 현재 두 구간의 도달 범위로 제한하며 늘리지 않습니다. 부분 영향도는 회전 혼합이므로 끝 위치가 입력과 목표 사이의 직선 위에 있다는 보장은 없습니다. 같은 체인 길이와 결정론은 유지합니다. Tip의 목표 방향, 발 접지·발 고정, 장애물 회피, stretch는 포함하지 않습니다.

| 진단 | 처리 |
|---|---|
| `IK_TARGET_CLAMPED` | 목표를 최대/최소 도달 거리로 제한; warning, 유한한 포즈 반환 |
| `IK_TARGET_AT_ROOT` | Root와 Target이 겹치면 입력 체인 방향으로 결정론적 fallback |
| `IK_POLE_FALLBACK` | Pole이 목표 축과 일직선이면 입력 굽힘 평면 또는 결정론적 수직축 사용 |
| `IK_INVALID_CHAIN`, `IK_ZERO_LENGTH` | 잘못된 직접 계층 또는 길이가 없는 구간을 오류로 거절 |
| `IK_UNSUPPORTED_SCALE` | 체인·조상의 scale 제약 위반을 오류로 거절 |
| `IK_INCOMPLETE`, `IK_INVALID_INPUT`, `IK_NON_FINITE` | 누락·잘못된 입력 또는 유한하지 않은 계산 결과를 오류로 거절 |
| `IK_BYPASSED` | 과거 형식의 설정 없는 활성 IK만 통과; 기본 비활성 IK에는 발생하지 않음 |

성공한 포즈의 `ik[node_id]`는 요청 Target/Pole, 실제 Tip 위치, 요청 Target까지의 `tip_distance`, 도달 제한 여부 `clamped`, 영향도 `weight`를 포함합니다. 이 정보로 목표·Pole 마커와 도달 상태를 표시할 수 있습니다. 오류가 나면 오래된 성공 포즈를 반환하지 않고 `ok:false`와 빈 포즈를 반환합니다.

### Root Motion

Graph는 각 source의 `preview_locals`를 혼합합니다. `in_place`/`extract` source는 작업 구간 시작의 Root XZ를 유지하고, `preserve` source는 이동을 포함합니다.

`root_delta`는 별도로 혼합한 변위이며 **현재 clip cycle/work range 내부의 displacement**입니다. 반복 횟수를 누적한 이동량이나 프레임 간 velocity가 아닙니다. Layer의 본 마스크에 Root가 포함되지 않으면 Base의 root delta를 유지합니다. 캐릭터 컨트롤러에 delta를 적용하는 기능은 제공하지 않습니다.

## 4. 저작 명령과 MCP

노드 변경은 `set_node`를 사용합니다. 명령 필드는 snake_case이며 저장 문서는 camelCase입니다.

| 명령 값 | 문서 필드 |
|---|---|
| `clip_asset_id` | `clipAssetId` |
| `playback_speed` | `playbackSpeed` |
| `phase_offset` | `phaseOffset` |
| `parameter_name` | `parameterName` |
| `blend_positions` | `blendPositions` |
| `mask_bones` | `maskBones` |
| `ik_root_bone`, `ik_mid_bone`, `ik_tip_bone` | `ikRootBone`, `ikMidBone`, `ikTipBone` |
| `ik_target`, `ik_pole` | `ikTarget`, `ikPole` |
| `weight`, `loop`, `enabled`, `label` | 같은 이름 |

```json
[
  {"op":"set_node","node_id":"walk","values":{"playback_speed":0.75,"phase_offset":0.25}},
  {"op":"set_node","node_id":"upper","values":{"weight":0.5,"mask_bones":["Chest"]}},
  {"op":"set_parameters","values":{"speed":3.4}}
]
```

UI와 `motion_preview_commands`/`motion_apply_commands`가 같은 명령을 사용합니다. 조회 전용 도구는 `motion_validate_graph`, `motion_evaluate_graph`입니다. 구체적인 stdio 설정과 요청 예제는 [MCP.md](MCP.md)에 있습니다.

## 5. Graph Bake / Scene API

```gdscript
const GraphExport = preload("res://addons/playforge_motion/io/graph_export.gd")

var options = {
    "fps": 30,
    "duration_frames": 60,
    "clip_id": "clip:network_take",
    "name": "Network_Take",
    "parameters": {"speed": 3.4},
    "output_id": "output",
    "start_seconds": 0.0,
    "loop": false
}
var baked = GraphExport.bake(document, options)
# {ok, clip, skeleton, report}; 원본 문서 불변

var saved = GraphExport.save_scene(document, "res://Network_Take.tscn", options)
# {ok, path, receipt, report}; 실제 파일 저장 + 다시 읽은 포즈 검증
```

기본값은 위 예제와 같지만 `clip_id`는 `clip:graph_bake`, `name`은 `Graph_Baked`, `parameters`는 빈 객체, `output_id`는 빈 문자열입니다. 같은 기본 ID로 여러 클립을 문서에 추가하려면 호출자가 새 ID를 지정해야 합니다.

Bake는 호출당 한 번 `Graph.prepare`를 만들고 모든 샘플에 같은 program을 사용합니다. Scene 저장은 샘플링뿐 아니라 저장한 Animation의 재로드 포즈 비교에도 **동일한 준비 snapshot**을 사용합니다. 출력 클립 검증, 실제 파일 재로드와 포즈 비교는 그대로 수행합니다.

### 출력과 한계

- `fps`: 1–120 정수, `duration_frames`: 1–4095 정수, `start_seconds`: 0–36000초.
- 모든 본의 9개 scalar 채널에 `frames + 1`개 키를 저장합니다. 총 `(frames + 1) × bones × 9 ≤ 100000`이어야 합니다. **17본에서는 최대 652프레임**입니다. UI 길이 입력의 최댓값도 평가된 Rig의 본 수와 이 예산에 맞춰 제한합니다.
- 원본 그래프가 source Root Motion 정책을 이미 적용했으므로 결과 clip은 `rootMotion: preserve`입니다. 정책을 다시 적용하지 않습니다.
- 파라미터는 Bake 구간 전체에서 고정됩니다. 출력 후 파라미터를 바꾸려면 다시 Bake합니다.
- 샘플 프레임의 TRS를 재현합니다. 샘플 사이의 native 재생은 linear translation/scale 및 quaternion interpolation이므로 원래 연속 그래프와 차이가 날 수 있습니다.
- `loop:true`는 결과 Animation의 반복 설정입니다. 구간 양 끝 포즈를 자동으로 맞추거나 loop seam을 보정하지 않습니다.
- `.tscn`/`.scn`은 `Skeleton3D`, baked `AnimationPlayer`, 포즈 확인 메시·카메라·조명으로 구성됩니다. 애드온 그래프 스크립트를 매 프레임 실행하지 않는 독립 씬입니다.

Controller의 `bake_graph(options)`는 생성 클립을 `asset_import_clip`로 추가하고 source commit/revision을 기존 graph recipe에 병합합니다. `export_graph_scene(path, options)`는 현재 표시 snapshot을 사용해 파일을 저장하고 artifact 이력에 receipt를 남깁니다.

### 출처와 receipt

`clip.source.graphBake`에 `outputId`, 고정 파라미터, 시작 시간·FPS·길이, source 문서 hash, root delta 샘플과 diagnostics를 보존합니다. `sourceDocumentSha256`는 `sourceDocumentHashScheme`으로 식별하는 **문서 숫자 정규화 fingerprint**이며, manifest·파일 receipt의 실제 파일 바이트 SHA-256과는 별도 값입니다.

현재 scheme은 `playforge.motion-document/canonical-json-number-v1`입니다. source를 바꾸지 않는 별도 사본에서 유한한 float가 정확히 정수이고 절댓값이 `2^53−1` 이하일 때만 int로 표현합니다. 따라서 `20`과 `20.0`은 같은 식별자를 갖습니다. 비정수 값은 반올림하지 않고 `JSON.stringify(..., "", true, true)`의 full precision으로 직렬화합니다. Dictionary key를 정렬하고 Array 순서는 보존합니다. SHA-256 입력 바이트는 **scheme 문자열 + LF 한 개 + 이 JSON 문자열**의 UTF-8입니다. Recipe·Scene receipt에는 camelCase `sourceDocumentHashScheme`, report·Scene metadata에는 snake_case `source_document_hash_scheme`를 기록합니다.

Native session은 full-precision JSON과 선택적 float64 복원 정보로 숫자를 보존합니다. Godot의 일반 JSON 파서가 일부 값을 1 ULP 다르게 복원할 수 있으므로, 파일을 읽을 때 `Controller.load_session`의 정밀 복원·검증 경로를 사용해야 합니다. 단순 `JSON.parse_string`은 같은 보존 계약이 아닙니다. 정밀도가 실제로 손실된 source를 새 hash가 같다고 처리하지 않습니다.

Scheme 필드가 없는 v0.2·초기 v0.3 산출물의 source hash는 **당시 Godot Variant를 기본 `JSON.stringify(source)`로 직렬화한 바이트의 legacy digest**입니다. 원래 hash를 보존하며 새 scheme으로 소급해서 바꾸지 않습니다. 그 형식은 `20`/`20.0` 표현과 JSON의 소수 정밀도 때문에 세션 재로드 전후 동일 digest를 보장하지 않습니다. Legacy 파일의 실제 byte hash·출처 commit·샘플 포즈 검증과 새 canonical hash 검증을 구별합니다.

Graph Scene receipt는 `kind: "graph-scene"`, `outputNodeId`, `derivedClipId`, 파일명·크기·SHA-256을 담습니다. controller가 `sourceCommitId`, `sourceRevision`, artifact ID를 추가합니다. 원본 문서에 Bake한 clip ID가 없어도 원본 Pose 노드로 출처를 검증합니다.

`animation_tree_compiled:false`와 고정 파라미터·샘플링 한계가 report와 씬 metadata에 남습니다. `IK_BYPASSED`를 포함한 진단은 숨기지 않습니다. 구조 오류, 선택 경로의 누락 입력·클립, 호환되지 않는 Rig, 키 예산 초과, 저장 포즈 불일치는 실패로 반환합니다.

### 대규모 Bake 명령 검토

Review 화면의 인라인 **명령 JSON 편집은 65,536자**, 읽기 전용 **Raw diff 미리보기는 49,152자**로 제한합니다. 큰 Import·Graph Bake 명령은 인라인 편집 대신 읽기 전용 안내를 표시합니다. 이 제한은 화면 표시·편집 영역에만 적용되며, **Journal·MCP·저장 세션의 전체 명령과 변경 데이터는 생략하거나 잘라 저장하지 않습니다.**

Review의 **명령 JSON 저장**으로 선택 단계의 전체 명령 배열을 생략 없이 JSON 파일로 내보낼 수 있습니다. 큰 Import·Bake 단계의 결과를 고칠 때는 해당 snapshot에서 **Fork → Animation Assets → 개별 본·키 편집** 흐름을 사용합니다. 작은 일반 명령은 기존 인라인 수정안 검사와 단계 교체를 계속 사용할 수 있습니다.

## 6. 실제 검증과 포함 샘플

```bash
godot --headless --path . --script res://tests/test_graph.gd
godot --headless --path . --script res://tests/test_graph_v03.gd
godot --headless --path . --script res://tests/test_source_hash_v03.gd
godot --headless --path . --script res://tests/test_graph_export.gd
godot --headless --path . --script res://tools/generate_samples.gd
```

**Godot 4.7.2, Linux, 2026-11-27.** 기존 Graph evaluator 36/36, 새 v0.3 Graph·IK·snapshot 37/37, source hash·실제 세션 정밀 왕복 22/22, 기존 Graph Export 33/33 검사를 통과했습니다. 포함 그래프 산출물은 v0.2에서 재생성 10/10 검증한 기본 IK 비활성 샘플을 유지합니다.

새 IK 검사는 독립적으로 계산한 두 원의 교차점과 실제 Mid 위치를 비교합니다. 완전/부분/0 영향도, 양쪽 Pole, 원거리·근거리 도달 제한, Root와 Target 겹침, Pole 일직선, 회전·이동한 조상, segment 길이, 무관한 branch, 0 길이·잘못된 chain·비유한 입력·scale 제약을 확인합니다. 원본 문서와 평가 결과를 바꿔도 prepared snapshot이 바뀌지 않는지, 공개 평가 경로가 잘못된 문서를 계속 거절하는지 확인합니다. 실제 IK 해를 편집 가능한 키로 Bake하고 저장 씬의 25개 본 포즈를 다시 읽어 검증합니다.

Graph Export의 복합 사례는 source 작업 구간·재생 속도·phase·3방향 Blend·본 마스크 Layer를 함께 사용합니다. 24 FPS·48프레임·17본의 **833개 포즈**를 비교했습니다.

| 비교 | 최대 위치 오차 | 최대 basis 열벡터 오차 |
|---|---:|---:|
| Canonical Bake ↔ evaluator | 0 | 0 |
| 실제 AnimationPlayer ↔ evaluator | `7.16e-7 m` | `3.82e-7` |
| 실제 Skeleton3D FK ↔ evaluator | `7.75e-7 m` | `3.34e-7` |
| 실제 FBXDocument 재임포트 ↔ evaluator | `7.16e-7 m` | `2.99e-7` |

저장 씬의 자체 재로드 검사 허용 오차는 `2e-5`입니다. 이 검사 외에 문서 불변성, 일반 에셋 import 명령 호환, provenance, 설정 없는 기존 IK의 경고, 잘못된 값·범위·연결·파라미터·출력의 거절, 요청 파라미터 분기 회귀를 확인합니다.

포함 파일:

- [Graph_Locomotion.tres](../samples/generated/Graph_Locomotion.tres)
- [Graph_Locomotion_Preview.tscn](../samples/generated/Graph_Locomotion_Preview.tscn)
- [Graph_Locomotion_ASCII_7400.fbx](../samples/generated/Graph_Locomotion_ASCII_7400.fbx)
- [graph_sample_manifest.json](../samples/generated/graph_sample_manifest.json)

샘플은 기본 그래프·Speed 3.4·30 FPS·60프레임이며 source IK는 꺼져 있습니다. 저장 씬, 별도 library, native FBX에 대해 각각 1,037개 포즈를 비교하고 정확한 파일 해시와 오차를 manifest에 기록했습니다. Unreal·Roblox·Blender·Autodesk SDK에서의 검증은 포함하지 않습니다.

## 7. 동일 dense 문서의 반복 평가 측정

[측정 원본 JSON](graph_performance_v03.json)과 [재현 스크립트](../tests/benchmark_graph_v03.gd)를 포함합니다. 기본 5개 클립에 17본·60프레임·9,333 scalar key의 Bake 클립 하나를 더한 문서에서 v0.2와 v0.3을 **순서대로** 실행했습니다. 기존 기본 그래프를 평가하므로 추가 dense 클립을 직접 샘플링하지 않아도 매 호출의 전체 라이브러리 검증 비용을 드러내는 조건입니다. 두 버전 모두 같은 fixture 생성 방법·Speed 3.4·Godot 4.7.2 headless 환경을 사용했습니다.

| 작업 | v0.2 | v0.3 |
|---|---:|---:|
| 전체 검증을 포함한 공개 `Graph.evaluate`, 24회 평균 | 195.12 ms | 176.49 ms |
| 불변 snapshot 준비, 1회 | 해당 API 없음 | 299.76 ms |
| 준비된 snapshot 평가, 24회 평균 | 해당 API 없음 | 1.36 ms |
| 60프레임 Graph Bake, 준비 포함 | 10,631.78 ms | 459.46 ms |
| Graph Scene 저장 + 1,037개 본 포즈 재검증, 준비 포함 | 21,105.46 ms | 842.14 ms |

v0.3 값은 canonical-number hash를 적용한 최종 구현의 재측정입니다. 공개 API의 전체 검증 경로는 유지되며 측정 시점의 실행 비용은 달라질 수 있습니다. 프리뷰와 Bake가 준비된 snapshot을 재사용할 때 반복 비용이 줄어듭니다. 준비·Bake·Scene 값은 각 한 번의 완결된 측정이며 평균 프레임 수는 24개입니다. OS GUI 조작 시간, 에디터 전체 FPS 또는 일반 프로젝트의 보장 성능으로 해석하지 않습니다. 다른 rig·키 수·노드·실행 환경에서는 다시 측정해야 합니다.
