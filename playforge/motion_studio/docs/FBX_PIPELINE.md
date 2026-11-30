# Native animation · FBX pipeline · v0.3.0

애드온 **0.3.0** · 기준: **Godot 4.7.2 stable**, 검증일 **2026-11-27**. 구현은 `addons/playforge_motion/io/motion_io.gd`의 GDScript입니다. 네이티브 편집·FBX 파이프라인 실행에는 브라우저, Node.js, Python, FBX SDK가 필요하지 않습니다. 선택적으로 연결하는 MCP stdio 서버에는 Python이 필요합니다.

## 파이프라인

1. **파일 사전 검사:** `FBXDocument.append_from_file()` → `generate_scene()`로 실제 FBX를 읽습니다. 단일 Skeleton, 본 수, Animation Take, 파일 크기·SHA-256을 확인합니다. 이 단계는 저작 문서를 바꾸지 않습니다.
2. **가져오기 준비:** 선택한 Take를 지정 FPS로 샘플링해 canonical 클립·Skeleton을 만듭니다. Inspector와 작업 기록이 다루는 자료는 이 정규화된 TRS 데이터입니다.
3. **적용:** UI/Agent 공통 명령의 `asset_import_clip`으로 반영합니다. 재임포트는 같은 Rig의 기존 clip ID를 유지하는 교체 명령이며, 원본 작업 기록은 남습니다.
4. **편집:** 키·곡선·범위·Root Motion을 고칩니다. v0.3의 다중 키 이동·복제·삭제·보간·복사/붙여넣기도 가져온 에셋의 stable ID와 공통 트랜잭션을 사용합니다. Import 함수 자체는 Journal을 조작하지 않습니다.
5. **그래프 결과:** 실제 Clip/Blend/Layer와 구성한 two-bone IK의 최종 포즈를 독립 클립으로 Bake한 뒤 같은 편집·FBX 경로를 사용합니다. v0.3은 검증한 불변 snapshot을 준비해 여러 샘플에 재사용합니다. `Graph Scene`은 고정 파라미터의 결과를 재생하는 별도 AnimationPlayer 씬을 만듭니다.
6. **출력:** Godot AnimationLibrary `.tres`, 재생 가능한 Skeleton/AnimationPlayer `.tscn`, 또는 실제 ASCII FBX 7.4 파일을 생성합니다. 출력 receipt의 출처 commit/revision은 공통 호출 계층에서 덧붙입니다.

## API

```gdscript
const MotionIO = preload("res://addons/playforge_motion/io/motion_io.gd")

var inspection = MotionIO.inspect_fbx(path)
# {ok, takes:[{name,index,duration}], bone_count, format, bytes, sha256,
#  suggested_fps:30, warnings, adapter}

var prepared = MotionIO.import_fbx(path, {
    "fps": 30,
    "take_index": 0,
    "clip_id": "clip:walk_imported",
    "skeleton_id": "rig:imported",
    "root_motion": "preserve"
})
# {ok, clip, skeleton, report}; not a document mutation

var output = MotionIO.export_fbx(clip, skeleton, path, {
    "range": "work", # or full
    "root_motion": "preserve" # or in_place / extract
})
# {ok, path, receipt, sidecar_path, report}; writes the chosen file

var animation: Animation = MotionIO.to_animation(clip, skeleton)
var resource_result = MotionIO.save_animation_library(library, "res://motions.tres", clip.skeletonId)
var scene_result = MotionIO.save_preview_scene(library, clip.id, "res://motion_preview.tscn")
```

그래프의 `GraphExport.bake(document, options)`와 `save_scene(document, path, options)`는 [GRAPH_RUNTIME.md](GRAPH_RUNTIME.md)에 상세히 설명합니다. 결과 clip/skeleton은 위 MotionIO API에 그대로 전달할 수 있습니다. 편집 중인 문서에 새 에셋을 남기려면 공통 Controller의 `bake_graph()`를 사용합니다. MCP의 `motion_preview_graph_bake` / `motion_bake_graph`도 같은 경로를 호출하며, 파일 경로를 받아 FBX를 쓰는 도구는 노출하지 않습니다.

실패는 `{ok:false,error:{code,message}}`입니다. `to_animation()`은 불가능한 데이터·출력키 수에서 `null`을 반환합니다. 입력은 공통 command validation을 통과한 canonical 문서를 사용하며, IO 경계도 본·TRS·채널·키·출력 범위를 확인합니다.

## 지원 범위

| 항목 | 구현 |
|---|---|
| FBX 입력 | Godot 4.7.2의 native FBXDocument. 실제 ASCII와 Binary fixture를 가져와 검증했습니다. |
| 가져오기 한계 | 16 MiB, Skeleton 하나, root bone 하나, 1–128본, 선택 Take 하나, 1–120 FPS, 1–4095프레임, 전체 100,000키. |
| 정규화 | meter, Y-up, absolute bone-local translation/rotation/scale. Euler 단위는 degree이며 행렬은 `Rz * Ry * Rx`. |
| 샘플링 | 가져온 native position/rotation/scale 트랙을 매 프레임 읽습니다. 쿼터니언을 canonical Euler로 변환하고 축별 ±180° 불연속을 unwrap합니다. |
| 원본 보관 | 파일명·SHA-256·format·Take·FPS·adapter 정보를 source metadata에 기록합니다. 원본 파일 바이트, 메시·스킨·Morph·constraint·DCC layer 구조는 저작 JSON에 포함하지 않습니다. |
| ASCII FBX 출력 | Skeleton + AnimationStack + base AnimationLayer + CurveNode/Curve/Connections. centimeter 단위, 7.4 header, 매 프레임 linear 키. |
| 출력의 제한 | Binary FBX writer·mesh/skin export·Control Rig/IK constraint 직렬화·retarget은 포함하지 않습니다. IK로 해결한 포즈는 TRS 키로 Bake해 출력할 수 있습니다. Blender/Roblox/Unreal/Autodesk SDK 호환성은 검증하지 않았습니다. |
| Godot 리소스 | `.tres`는 AnimationLibrary, `.tscn`은 Skeleton3D/AnimationPlayer/BoneAttachment3D 미리보기 메시/Camera/Light/Environment를 가진 네이티브 씬. |
| Graph 결과 | Clip·Blend·Layer·구성된 two-bone IK의 고정 파라미터 결과를 본별 TRS로 Bake하고 같은 리소스·FBX 경로로 저장합니다. AnimationTree 자동 컴파일은 하지 않습니다. |

native importer가 만든 본 TRS 이외의 트랙은 제외 수를 보고합니다. 임의 DCC 파일의 계층·좌표·제약 해석은 Godot importer 결과에 따릅니다. 샘플 fixture 통과는 모든 FBX 기능의 호환성 인증이 아닙니다.

### IK 계산 결과와 FBX 제약 데이터의 구분

v0.3의 two-bone IK는 skeleton-space Target/Pole로 직접 연결된 Root → Mid → Tip 체인의 회전을 계산합니다. 체인과 모든 상위 본의 샘플 scale은 `(1,1,1)`이어야 하며, 도달 불가 목표는 본 길이를 늘리지 않고 제한합니다. 이 최종 포즈를 Graph Bake하면 다른 클립과 같은 translation/rotation/scale 키가 되므로 위 FBX writer와 Godot 리소스 출력에 사용할 수 있습니다.

FBX에 저장되는 것은 **샘플링한 본의 움직임**입니다. PlayForge의 IK 노드·Target/Pole·Weight 제어기나 외부 DCC의 constraint 객체·Control Rig 그래프를 FBX 제약 데이터로 보존하지 않습니다. 출력 FBX를 다시 가져오면 정규화된 TRS 클립을 얻으며 IK 제어기가 복원되지는 않습니다. 계속 IK 목표를 편집하려면 원본 PlayForge 문서·세션을 보관하고 수정 후 다시 Bake합니다.

IK 체인의 unit-scale 제한은 solver 입력 계약입니다. 이미 canonical 클립으로 존재하는 양수 비균일 scale의 TRS 출력은 별도 IO 계약을 따르며, 아래 XYZ/scale 왕복 검증에 포함됩니다. 아래 FBX 측정값은 명시한 fixture의 결과이고 IK constraint 왕복 검증을 뜻하지 않습니다.

### v4 웹 FBX의 축 선언 보정

이전 웹 writer의 정확한 Creator 문자열 `PlayForge Motion Studio ASCII FBX codec 1.0`과 `FrontAxisSign=-1` 조합은, 의도한 canonical 좌표와 달리 Godot importer에서 본 좌표를 반전시켰습니다. 네이티브 포팅 중 실제 `FBXDocument`와 비교해 발견했습니다.

이 프로필의 ASCII 파일에 한해 **임시 사본의 FrontAxisSign을 +1로 보정**하고 진단에 남깁니다. 원본 경로의 파일은 수정하지 않습니다. 임시 파일은 native append가 끝난 뒤 삭제합니다. 다른 Creator, Binary 파일, 이미 올바른 +1 파일에는 보정을 적용하지 않습니다.

새 GDScript writer는 처음부터 +1 선언을 사용합니다. 외부 importer가 읽는 실제 TRS/곡선을 기록하며, 부가 `PlayForgeMeta` 주석에는 stable identity 매핑만 담습니다. 실제 애니메이션 데이터는 이 주석에서 복원하지 않습니다.

### Godot Pose / Rest 계약

`Skeleton3D`의 local pose는 해당 본의 실제 local transform입니다. Rest를 별도 오프셋으로 다시 곱하지 않습니다. 생성 씬에서 `set_bone_rest()`와 초기 pose에 같은 기준 TRS를 설정하고, AnimationPlayer의 `Skeleton3D:BoneName` position/rotation/scale 트랙에도 absolute-local 값을 기록합니다.

회전 행렬은 explicit `Basis(Z,z) * Basis(Y,y) * Basis(X,x)`입니다. native quaternion → Euler 변환은 Godot `EULER_ORDER_ZYX`로 원래 XYZ degree 값을 재구성하며, XYZ 동시 회전과 scale을 포함한 실제 FBX roundtrip으로 확인했습니다. `.tres`의 Animation 트랙은 기본 노드명 `Skeleton3D`를 대상으로 하므로 외부 씬에 붙일 때 노드명·본 이름을 맞춰야 합니다.

여러 Skeleton이 있는 라이브러리에서는 `save_animation_library`의 선택적 세 번째 인수 `skeleton_id`로 한 Rig의 클립만 저장할 수 있습니다. 인수를 생략하면 모두 저장하며 각 Animation의 `playforge_skeleton_id` metadata를 확인해 맞는 Rig에 연결해야 합니다.

Native Animation은 모든 본의 TRS를 매 프레임 기록하여 클립 전환 시 이전 클립의 누락 채널 상태가 남지 않게 합니다. 출력키 한계는 Animation당 100,000개입니다. `.tscn`에는 선택 클립과 동일 Skeleton의 클립들이 들어갑니다.

### Root Motion

- `preserve`: 원본 root local 이동을 유지합니다.
- `in_place`: 작업 구간 시작점의 root XZ를 고정하고 Y·회전을 유지합니다.
- `extract`: 같은 제자리 FBX와 `<name>.root-motion.json`의 XZ displacement를 함께 저장합니다. 컨트롤러에 delta를 적용하는 런타임 로직은 포함하지 않습니다.

Graph Bake는 source 정책을 이미 적용한 포즈를 저장하므로 결과 clip의 정책은 `preserve`입니다. 원본 클립을 `in_place`로 평가했다면 출력의 `preserve`는 그 제자리 결과를 유지합니다. 원본 이동이 필요하면 source 정책을 조정한 뒤 다시 Bake합니다. 별도 graph recipe의 root delta는 cycle/work-range 내부 변위이며 게임 컨트롤러에 자동 적용하지 않습니다.

출력 파일은 Undo 대상이 아닙니다. 공통 작업 기록의 Replay가 export를 다시 실행하지 않습니다. 파일 생성 결과를 저작 변경과 구분해 artifact receipt로 보존합니다.

## 실제 검증

실행:

```bash
godot --headless --path /path/to/PlayForgeMotionStudio --script res://tests/test_io.gd
```

**25개 검사 통과**, v0.3 코드에서 Godot `4.7.2-stable (official)`로 재실행했습니다. 테스트는 실제 Godot API를 사용하며 모의 parser가 아닙니다.

| 검증 | 결과 |
|---|---|
| 기존 ASCII fixture 사전 검사·가져오기 | 17본, 30 FPS, 2초. Creator 기반 축 보정과 경고 확인. |
| 신규 writer → Godot FBXDocument 재임포트 | 17본 × 61프레임 = 1,037개 local pose 비교. 최대 위치 오차 `5.96e-8 m`, 회전 basis 벡터 오차 `2.71e-7`. |
| 실제 Binary fixture | 17본 × 61프레임 비교. 최대 위치 오차 `1.20e-7 m`, 회전 basis 벡터 오차 `2.69e-7`. |
| XYZ 동시 회전·양수 비균일 scale | 동일 native 왕복 후 rotation basis 오차 `2.71e-7`, scale 오차 `5.82e-8`. |
| Extract | root Z displacement의 마지막 값 `1.6 m`, 실제 JSON sidecar 저장. |
| AnimationLibrary | `.tres` 저장 후 실제 ResourceLoader로 기본 5개 애니메이션 복원. |
| Preview scene | `.tscn` 저장·재로딩·실제 scene tree에 인스턴스 생성. AnimationPlayer가 0.5초의 Hips Y=`1.045 m`와 UpperArm의 70° 기준 회전을 적용. |
| 오류 | 존재하지 않는 파일, FPS 범위 오류에 명시적 진단. |

검증 fixture는 자체 샘플 애니메이션입니다. Binary fixture의 생성기와 출처는 `addons/playforge_motion/io/fixtures/README.md`에 있습니다.

별도 `tests/test_graph_v03.gd`의 **37개 검증**은 prepared snapshot의 격리·일회 평가와의 일치, 실제 two-bone IK, 해결 포즈의 키 Bake와 native 씬 저장/재로드를 포함합니다. `tests/test_agent_v03.gd`의 **47개 검증**과 실제 MCP **12개 그룹**은 Bake가 공통 Controller의 단일 Undo 작업이며 재시도·저장 복원에서 중복 에셋을 만들지 않는지 확인합니다. MCP 도구는 총 **15개**이며 이 수에 파일 경로 기반 export는 포함되지 않습니다. [Core 검증](CORE_VALIDATION.md), [MCP 계약](MCP.md)

## 포함된 네이티브 산출물 재생성

`samples/generated/`에는 두 종류의 실제 생성 결과와 각각의 manifest가 있습니다.

| 결과 | 파일 | 내용 |
|---|---|---|
| 기본 라이브러리 | `ForgeBiped_Animations.tres`, `ForgeBiped_Preview.tscn` | Walk·Jump·Idle·Run·Aim 5개. 원본 클립별 Root Motion 정책 적용 |
| Walk FBX | `Walk_Fwd_Native_7400.fbx` | Walk 전체 구간, `preserve` |
| 그래프 결과 | `Graph_Locomotion.tres`, `Graph_Locomotion_Preview.tscn` | 기본 그래프의 Speed 3.4, 30 FPS, 60프레임을 Bake한 결과 |
| 그래프 FBX | `Graph_Locomotion_ASCII_7400.fbx` | 같은 graph-baked clip을 실제 ASCII7.4로 출력 |
| 검증 기록 | `native_sample_manifest.json`, `graph_sample_manifest.json` | 원본·산출물 SHA-256, 엔진, 포즈 오차, 검사별 결과 |

Preview 씬을 Godot에서 열고 F6으로 실행할 수 있습니다. Graph 씬은 AnimationPlayer가 저장된 결과를 재생하며, 실행 중 Speed 변경이나 AnimationTree를 포함하지 않습니다.

프로젝트 루트에서 다음 명령으로 6개 자산과 2개 manifest를 다시 생성합니다.

```bash
godot --headless --path . --script res://tools/generate_samples.gd
```

- **기본 샘플 15/15 통과:** 저장 씬과 별도 `.tres`를 재연결한 AnimationPlayer에서 각각 **5,865개 본·프레임 포즈**를 비교했습니다. 최대 위치 오차 `1.20e-7 m`, basis 열벡터 오차 `3.27e-7` 미만입니다. Walk FBX는 실제 importer로 **1,037개 포즈**를 비교했습니다.
- **그래프 샘플 10/10 통과:** 저장 씬·별도 library·FBX 경로에서 각각 **1,037개 포즈**를 비교했습니다. 기본 샘플 설정에서 최대 위치 오차는 0, basis 오차는 `2.53e-7` 미만입니다. 정확한 개별 값은 graph manifest에 있습니다.
- **복합 Graph Export 33/33 통과:** 별도 `tests/test_graph_export.gd`가 source 작업 구간·속도·phase·3방향 혼합·마스크 Layer를 함께 사용해 833개 포즈를 실제 AnimationPlayer·Skeleton3D FK·FBXDocument와 비교합니다. 최대 world 위치 오차는 `7.75e-7 m`입니다. [검증 상세](GRAPH_RUNTIME.md#6-실제-검증과-포함-샘플)

Graph Scene receipt는 `kind: graph-scene`, source `outputNodeId`, `derivedClipId`를 사용합니다. 원본 라이브러리에 파생 clip이 없어도 source Pose 노드로 provenance를 검증합니다. controller가 source commit/revision을 추가하며, export는 저작 revision을 변경하지 않습니다.

새 Graph Bake recipe와 Graph Scene receipt의 `sourceDocumentSha256`에는 `sourceDocumentHashScheme: "playforge.motion-document/canonical-json-number-v1"`를 함께 기록합니다. 정수/정확한 정수 float의 JSON 표현 차이를 정규화한 원본문서 해시이며, export 파일 자체의 바이트 해시 `sha256`와 구분합니다. 선택 출력·고정 파라미터·FPS·길이는 recipe/report에서 함께 확인합니다. scheme이 없는 이전 기록은 기존 출처 자료로 유지합니다.

원본 세션의 저작 값과 dense Bake 결과는 full-precision JSON과 검증한 선택적 float64 복원 정보로 저장됩니다. 실제 9,333키 파일 왕복에서 키·접선·provenance의 비트 일치와 source hash 안정성을 확인했습니다. 이 세션 저장 계약이 FBX나 Godot Animation 리소스의 부동소수점 정밀도까지 확장하는 것은 아닙니다. 각 출력 포맷의 재임포트 오차는 위 IO·Graph Export 검사 결과를 따릅니다. [세션 정밀도 검증](CORE_VALIDATION.md#세션의-숫자-정밀도와-선택적-복원-필드)

## 공식 API 근거

확인일: 2026-11-27.

- [Godot 4.7 · FBXDocument](https://docs.godotengine.org/en/4.7/classes/class_fbxdocument.html) — native 파일·버퍼 읽기 및 scene 생성. experimental API로 표시됩니다.
- [Godot 4.7 · Runtime file loading / saving](https://docs.godotengine.org/en/4.7/tutorials/io/runtime_file_loading_and_saving.html) — FBX native 읽기 지원과 쓰기 미지원. 이 애드온의 writer는 별도 GDScript 구현입니다.
- [Godot 4.7 · Animation](https://docs.godotengine.org/en/4.7/classes/class_animation.html) — 전용 position/rotation/scale 트랙과 AnimationPlayer 재생.
- [Godot 4.7 · Skeleton3D](https://docs.godotengine.org/en/4.7/classes/class_skeleton3d.html) — bone pose·rest·local 및 Skeleton-relative global pose.
