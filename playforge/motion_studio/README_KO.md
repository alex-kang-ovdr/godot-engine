# PlayForge Motion Studio 0.3.0 · Godot 애드온

**Godot 4.7.2에서 실행하는 네이티브 애니메이션 저작·그래프 평가·작업 검토 도구입니다.** 개별 에셋과 FBX를 편집하고, Blend/Layer와 two-bone IK의 실제 출력 포즈를 확인하며, 그 결과를 새로운 클립이나 재생 가능한 Godot 씬으로 저장합니다. 사용자·Agent·MCP 변경은 같은 검증, 작업 기록, 네이티브 Undo/Redo를 사용합니다.

**시각 가이드:** [docs/index.html](docs/index.html) · **다중 키 편집:** [KEY_EDITING.md](docs/KEY_EDITING.md) · **그래프·IK API:** [GRAPH_RUNTIME.md](docs/GRAPH_RUNTIME.md) · **검증 기록:** [VALIDATION.md](docs/VALIDATION.md)

이 패키지는 작동하는 디자인 프로토타입입니다. NaturalMotion의 저작·행동 이벤트·검토 흐름을 참고해 재구성했으며 해당 제품 코드·물리 엔진·라이선스 자산을 포함하지 않습니다. Roblox·Unreal 관련 참고와 구현 대응은 [docs/REFERENCES.md](docs/REFERENCES.md)에 정리했습니다.

### v0.3의 주요 변경

| 기능 | 실제 동작 |
|---|---|
| **여러 키를 한 작업으로 편집** | Ctrl·Shift 선택, 그룹 드래그, 프레임 이동·복제·삭제·보간 변경, 채널 의미를 보존하는 복사·붙여넣기. 충돌하면 전체 작업을 취소하고 Undo 한 번으로 묶음을 복원 |
| **Two-bone IK** | Root·Mid·Tip 체인과 Skeleton 공간의 Target/Pole로 끝 위치를 계산. Inspector에서 미리보기 후 적용하고 결과를 클립·FBX·Graph Scene으로 Bake |
| **반복 그래프 평가 개선** | 검증한 불변 snapshot을 프리뷰·Bake·저장 씬 재검증에서 재사용. 전체 입력 검증을 수행하는 공개 API는 유지 |
| **검토하기 쉬운 Agent 변경안** | 변경 항목·현재 값·적용 후 값을 표로 비교. 명령 또는 revision이 바뀌면 적용을 막고 재검사를 요구 |
| **MCP Graph Bake** | `motion_preview_graph_bake`와 `motion_bake_graph`를 추가해 총 15개 도구. 같은 request ID의 재시도는 원래 결과를 확인하고 중복 에셋을 만들지 않음 |
| **저장한 키의 수치와 출처 보존** | JSON 왕복에서 달라지는 float64 값만 선택적으로 복원. 정밀도 overlay와 버전이 있는 source hash로 실제 저장·재로드 후 키와 Bake 출처를 확인 |

## 1. 설치

### 포함 프로젝트 열기

1. [Godot 공식 배포 목록](https://godotengine.org/download/archive/)에서 **Godot 4.7.2**를 준비합니다. .NET 버전은 필수가 아닙니다.
2. ZIP을 풀고 Project Manager의 **Import**에서 `project.godot`를 선택합니다.
3. 초기 리소스 스캔이 끝나면 상단 **Motion Studio**를 엽니다. 오른쪽 **Motion** 독 또는 **Project → Tools → PlayForge Motion Studio**에서도 열 수 있습니다.
4. 화면이 나타나지 않으면 **Project Settings → Plugins**에서 **PlayForge Motion Studio**를 활성화합니다. 포함 프로젝트는 기본 활성화 상태입니다.

상단 **작업 영역 확장**으로 Godot 좌우 독을 접을 수 있습니다. 기본 `demo.tscn`은 에디터 밖에서 같은 UI를 확인하는 데모입니다. 에디터 통합과 `EditorUndoRedoManager`는 Motion Studio 메인 작업 공간에서 확인합니다.

### 기존 프로젝트에 추가

`addons/playforge_motion` 폴더를 대상 프로젝트의 같은 경로로 복사하고 Godot 4.7.2에서 플러그인을 활성화합니다. 기본 데이터는 애드온 내부 `resources/default_document.json`에 있습니다. MCP를 사용할 때는 `tools/mcp_server.py`도 접근 가능한 위치로 복사합니다.

애드온 자체는 GDScript로 동작합니다. 웹 서버·Node.js·브라우저는 필요하지 않습니다. **Python 3.10 이상은 MCP stdio 어댑터와 일부 검증 도구에만 필요합니다.** 검증 플랫폼은 Linux, 엔진은 `4.7.2.stable.official.ed1daf0bf`입니다. 다른 Godot 버전과 Windows·macOS의 별도 실행 검증은 포함하지 않습니다.

## 2. v0.3에서 바로 해 볼 작업

### 에셋 편집

1. **Animation Assets**에서 이름 검색으로 `Walk_Fwd`를 찾습니다. 기본 에셋은 아래 5개이며 같은 17본 Forge Biped를 사용합니다.
2. Skeleton 트리 또는 3D 본을 선택하고 **Key** Inspector에서 채널·프레임·값을 수정합니다. linear/step/cubic 보간과 tangent 값을 지원합니다.
3. **Curves / Dope Sheet**에서 키를 Ctrl+클릭으로 추가 선택하거나 Shift+클릭으로 구간 선택합니다. 선택한 키를 함께 드래그하거나 상단 **이동·복제·삭제·보간 변경**을 사용합니다. 키 묶음은 한 작업으로 기록되며 Esc로 미완료 동작을 취소합니다.
4. **이전 포즈**로 선택 작업의 부모 snapshot을 겹쳐 보고 Undo/Redo로 변경을 확인합니다. 부모 시점에 해당 에셋이 있어야 비교할 수 있습니다.
5. **Clip** 탭에서 이름·FPS·길이·Loop·구간·Root Motion·Trim·Bake·네트워크 바인딩을, **Output** 탭에서 FBX와 Godot 리소스 출력을 다룹니다.

| 기본 클립 | FPS | 길이 | Root Motion |
|---|---:|---:|---|
| `Walk_Fwd` | 30 | 60프레임 | `in_place` |
| `Jump` | 30 | 60프레임 | `preserve` |
| `Idle` | 30 | 90프레임 | `in_place` |
| `Run_Fwd` | 30 | 40프레임 | `in_place` |
| `UpperBody_Aim` | 30 | 90프레임 | `in_place` |

### 다중 키 편집과 다른 클립으로 복사

1. `Walk_Fwd`의 `UpperLeg_L → rotation.x`에서 15f 키를 클릭한 뒤 30f 키를 Ctrl+클릭합니다. 선택 키는 금색으로 표시됩니다.
2. 프레임 간격을 `5f`로 두고 **이동**을 누릅니다. 두 키가 20f와 35f로 함께 이동합니다. **Undo** 한 번으로 15f·30f를 복원합니다.
3. **복사**한 뒤 붙일 프레임을 지정하고 **붙여넣기**를 누릅니다. 선택한 첫 키가 기준 프레임으로 옮겨지고 나머지는 상대 간격을 유지합니다. 다른 클립에서도 본 ID·속성·축이 같은 채널에 붙습니다.
4. 기존 키와 겹치거나 하나라도 클립 범위를 벗어나면 전체 작업을 거절합니다. 덮어쓰기·일부만 붙여넣기는 수행하지 않습니다.

Curves의 값 이동은 같은 채널에만 적용하며 Dope Sheet는 시간을 이동합니다. 선택은 최대 1,024개 키입니다. 키 복사 버퍼는 현재 Studio 인스턴스 안에서 사용하며 OS 텍스트 클립보드와 별개입니다. 조작·제한·명령 예제는 [KEY_EDITING.md](docs/KEY_EDITING.md)에 있습니다.

![다중 키 선택과 일괄 편집 화면](docs/screenshots/10_multi_key.jpg)

### 실제 그래프 결과 만들기

1. **Motion Network**에서 **Play Graph**를 누르거나 시간 슬라이더를 움직입니다. 오른쪽 **EVALUATED OUTPUT**이 실제 그래프 포즈를 보여 줍니다.
2. **LIVE CONTROL → Speed**를 바꾸면 Idle·Walk·Run의 혼합 가중치와 포즈가 달라집니다. 이 값은 우선 미리보기입니다. **제어 값 기록**을 눌러야 문서·작업 기록에 반영됩니다.
3. 노드를 선택하고 **Node Inspector**에서 클립 바인딩, 재생 속도, phase offset, Loop, 파라미터 이름, Blend 임계점, Layer 가중치·본 마스크를 편집합니다. **미리보기**로 임시 결과를 확인하고 **노드 설정 적용**으로 기록합니다. 설정 적용은 공통 명령을 거쳐 Undo 가능합니다.
4. **그래프 Bake**는 현재 미리보기 파라미터로 그래프를 샘플링해 독립 클립을 추가합니다. 이 추가는 한 번의 Undo로 되돌릴 수 있습니다. 생성 클립은 기존 키 편집과 FBX Export를 그대로 사용합니다.
5. **Graph Scene**은 같은 결과를 실제 `Skeleton3D + AnimationPlayer` 씬으로 저장합니다. 저장 씬을 Godot에서 열고 F6으로 재생합니다.

UI의 Graph Bake는 **0초부터 30 FPS**, 선택한 프레임 길이를 사용합니다. 파라미터는 Bake 시점 값으로 고정됩니다. 결과는 매 프레임 TRS를 담은 AnimationPlayer 재생이며, AnimationTree 컴파일이나 실행 중 파라미터 변경 기능은 포함하지 않습니다. 세부 계약은 [GRAPH_RUNTIME.md](docs/GRAPH_RUNTIME.md)에 있습니다.

### Two-bone IK 설정

1. **Motion Network**에서 기본 `footik` 노드를 선택합니다. 기본 문서에서는 비활성화되어 있습니다.
2. Node Inspector에서 **Tip bone**을 선택하고 **Tip에서 체인·목표 채우기**를 누릅니다. 현재 Tip과 직접 연결된 두 부모를 Root·Mid로 채우고 현재 포즈에서 Target/Pole을 준비합니다.
3. **Target** XYZ로 도착점을, **Pole** XYZ로 굽힘 방향을 바꿉니다. 좌표는 **Skeleton 공간의 절대 위치, meter**입니다. 게임 씬의 별도 부모 변환이 더해진 월드 좌표가 아닙니다.
4. **미리보기**에서 계산된 포즈·목표 마커·진단을 확인하고 **노드 설정 적용**으로 기록합니다. **Weight**는 0–1이며 1에서 위치 해를 완전히 적용합니다.
5. **그래프 Bake**로 계산된 IK 결과를 일반 키 에셋으로 만들면 다중 키 편집과 FBX Export를 이어서 사용할 수 있습니다.

Root→Mid→Tip은 직접 연결된 세 본이어야 하며 체인과 모든 조상의 샘플된 local scale은 `(1,1,1)`이어야 합니다. 본 길이는 늘리지 않고 도달할 수 없는 목표를 유효 거리로 제한하며 진단을 표시합니다. Tip 방향 제어, 접지·충돌·물리, 리타게팅은 구현 범위에 포함하지 않습니다. 설정 없는 과거 형식의 활성 IK 노드만 `IK_BYPASSED`로 통과합니다. 자세한 제약과 진단은 [Two-bone IK 계약](docs/GRAPH_RUNTIME.md#two-bone-ik)을 확인하세요.

![Two-bone IK 체인·Target·Pole과 계산된 포즈](docs/screenshots/11_two_bone_ik.jpg)

### 그래프 반복 평가와 Bake 측정

동일한 17본 문서에 9,333개 scalar key의 클립을 추가한 조건에서 측정했습니다. 프리뷰와 Bake는 검증된 snapshot을 재사용합니다.

| 측정 항목 | v0.2 | v0.3 |
|---|---:|---:|
| 전체 검증을 포함한 공개 평가, 24회 평균 | 195.12 ms | 176.49 ms |
| snapshot 준비, 1회 | 해당 API 없음 | 299.764 ms |
| 준비된 snapshot 평가, 24회 평균 | 해당 API 없음 | 1.356875 ms |
| 60프레임 Bake, 준비 포함 | 10,631.781 ms | 459.459 ms |
| Scene 저장·1,037개 본 포즈 재검증, 준비 포함 | 21,105.464 ms | 842.140 ms |

이 조건의 Bake 시간은 v0.2의 약 1/23.1, Scene 저장 시간은 약 1/25.1로 줄었습니다. **v0.2 기준 측정과 최종 v0.3 재측정을 비교하며** 준비·Bake·Scene 값은 단일 실행값입니다. 반복 평가만 24회 평균입니다. 에디터 전체 FPS나 일반 프로젝트의 성능을 보장하는 수치가 아닙니다. [측정 원본 JSON](docs/graph_performance_v03.json)과 [조건·재현 방법](docs/GRAPH_RUNTIME.md#7-동일-dense-문서의-반복-평가-측정)을 함께 확인하세요.

## 3. 다섯 작업 공간

| 탭 | 현재 기능 |
|---|---|
| **Animation Assets** | 검색·생성·복제, 본별 TRS 키, 곡선/Dope Sheet, 다중 선택·그룹 드래그·복사·붙여넣기·보간 변경, Key/Clip/Output Inspector, FK 프리뷰·부모 포즈 비교, FBX·Godot 리소스 출력 |
| **Motion Network** | GraphEdit, 노드·연결 편집, Node Inspector와 수정안 미리보기, 실제 Clip/Parameter/Blend/Blend2/Layer/IK/Output 평가, 실시간 포즈·가중치·목표 마커·진단, Graph Bake·Graph Scene |
| **Events & Physics** | 시각 이벤트 타임라인의 구간 이동·크기 조정, 시작·끝·강도·활성화, Drive·관절 Limit·Speed·Blend와 상태 전이 시간 저작 |
| **Agent Review** | 분기별 이력, 변경 전후 Tree와 포즈 비교, 명령 JSON, Replay·이전/다음 단계·Live·Fork, 중간 단계 교체 |
| **Agent & MCP** | 사람이 읽는 변경 전후 표·JSON 상세, 성공한 최신 변경안만 원자적 적용, 읽기·제안 모드, 로컬 브리지, 실제 MCP stdio 서버의 15개 도구 |

애니메이션 **Play**는 선택 클립을, **Play Graph**는 그래프 출력 포즈를, Review의 **Replay**는 작업 이력 snapshot을 재생합니다. 이벤트 타임라인과 물리 값은 저작 데이터입니다. 물리 시뮬레이터를 실행하거나 애니메이션 상태 전이를 자동 구동하지 않습니다.

## 4. FBX와 네이티브 출력

**FBX Import / Reimport**에서 실제 `FBXDocument`로 파일을 검사하고 Take·FPS·이름을 선택한 뒤 준비 결과를 적용합니다. 같은 계층·기준 TRS의 Rig는 허용 오차 내에서 재사용합니다. 입력 FBX를 자동 덮어쓰지 않고 정규화된 개별 클립을 편집합니다.

- **입력:** ASCII/Binary FBX, 단일 스켈레톤·하나의 root·1–128본·16 MiB 이하·1–120 FPS·최대 4,095프레임·전체 100,000 scalar key 제한.
- **출력:** 실제 ASCII FBX7.4, 스켈레톤+애니메이션. 전체(`full`) 또는 작업 범위(`work`)를 선택합니다.
- **Root Motion:** `preserve`는 이동 보존, `in_place`는 범위 시작의 XZ 고정, `extract`는 제자리 FBX와 XZ delta JSON을 저장합니다. Y·회전은 유지합니다.
- **Library .tres:** 선택 클립과 같은 Rig의 애니메이션을 `AnimationLibrary`로 저장합니다.
- **Scene .tscn:** 같은 Rig의 애니메이션, `Skeleton3D`, `AnimationPlayer`, 관절·사지 메시, 카메라·조명을 포함합니다.
- **Graph Scene:** 현재 그래프 결과 한 개를 Bake해 독립 재생 씬으로 저장합니다. 원본 snapshot의 Output 노드와 파일 해시를 receipt로 추적합니다.

정규화된 자료는 meter·Y-up·absolute local TRS이며 회전은 degree의 `Rz × Ry × Rx`입니다. 메시·스킨·Morph·DCC 제약·원래 레이어 구조는 유지하지 않습니다. **애드온 내부의 two-bone IK 결과는 Bake한 키로 출력**합니다. DCC의 IK 제약 자체를 가져오거나 내보내는 기능, Binary export, 리타게팅, 외부 엔진 호환성 인증은 포함하지 않습니다.

세부 API·좌표·제약·레거시 v4 축 선언 보정은 [FBX_PIPELINE.md](docs/FBX_PIPELINE.md)에 있습니다. Undo/Replay는 이미 저장한 외부 파일을 삭제하거나 다시 출력하지 않습니다.

## 5. 포함된 실제 실행 자산

### v0.3 실제 GUI 기록과 최종 IK 출력

**기록 열기**로 아래 세션을 열면 c002의 IK 설정을 읽기 전용으로 검토하고, **Live**로 c005의 현재 작업에 돌아갑니다. 세션은 `c000`–`c005`의 **6개 snapshot**, revision **7**, 초기 출력 2개와 최종 출력 2개의 receipt를 포함합니다. 두 키 이동 → IK 설정 → 첫 Bake → Agent 변경 → `Network_Bake_02` 최종 Bake를 실제 에디터에서 수행했습니다.

| 파일 | 실제 내용 |
|---|---|
| [Native_v03_Review_Session.json](samples/recorded_v03/Native_v03_Review_Session.json) | 15,508,851 B. 검토 c002 / 현재 c005, 정밀도 overlay와 전체 작업 기록 |
| [GUI_IK_Baked_v03_Final.fbx](samples/recorded_v03/GUI_IK_Baked_v03_Final.fbx) | 442,764 B. `Network_Bake_02`의 실제 ASCII FBX |
| [GUI_IK_Graph_v03_Final.tscn](samples/recorded_v03/GUI_IK_Graph_v03_Final.tscn) | 126,418 B. c005 그래프의 Skeleton3D + AnimationPlayer 씬 |
| [validation.json](samples/recorded_v03/validation.json) | **49/49**. 실제 세션 로드·파일 해시·FBX 재임포트·AnimationPlayer/FK·source hash 검증 |
| [녹화 예제 안내](samples/recorded_v03/README_KO.md) | 단계별 명령, 초기 출력과 최종 출력의 구분, 출처와 재현 방법 |

최종 Bake 클립은 c004(r6)의 그래프를 샘플링해 c005에 추가했습니다. 최종 Scene은 c005(r7) 문서를 사용합니다. 두 결과의 파라미터는 Speed 3.4 / Blend 0.72 / Turn 0.1로 같지만, 문서에는 클립 추가 차이가 있으므로 source hash는 다릅니다. 각 파일은 자신의 정확한 원본 snapshot과 비교했습니다. 경로별 **17본 × 61프레임 = 1,037개 포즈**를 확인했으며 최종 Bake의 local/FK 오차는 0입니다. 외부 파일의 실제 재생 오차와 SHA-256은 위 validation에 있습니다.

### 보존된 v0.2 샘플

아래 기본·그래프 출력과 녹화 세션은 **v0.2에서 생성·검증한 legacy 샘플**을 보존한 것입니다. v0.3 IK 또는 다중 키 작업의 새 녹화 결과로 표기하지 않습니다. 기본 그래프 샘플의 IK는 비활성 상태입니다.

| 경로 | 내용 |
|---|---|
| [ForgeBiped_Animations.tres](samples/generated/ForgeBiped_Animations.tres) | 기본 5개 클립의 네이티브 AnimationLibrary |
| [ForgeBiped_Preview.tscn](samples/generated/ForgeBiped_Preview.tscn) | Walk 자동 재생, 같은 Rig의 5개 클립 포함 |
| [Walk_Fwd_Native_7400.fbx](samples/generated/Walk_Fwd_Native_7400.fbx) | Walk 전체 구간·root preserve 출력 |
| [Graph_Locomotion.tres](samples/generated/Graph_Locomotion.tres) | Speed 3.4의 실제 Blend+Layer 결과를 Bake한 AnimationLibrary |
| [Graph_Locomotion_Preview.tscn](samples/generated/Graph_Locomotion_Preview.tscn) | 그래프 결과의 독립 AnimationPlayer 씬, 30 FPS·60프레임 |
| [Graph_Locomotion_ASCII_7400.fbx](samples/generated/Graph_Locomotion_ASCII_7400.fbx) | 같은 그래프 Bake 결과의 실제 FBX |
| [native_sample_manifest.json](samples/generated/native_sample_manifest.json) | 기본 샘플 파일 해시·다시 로드한 포즈·15개 검사 |
| [graph_sample_manifest.json](samples/generated/graph_sample_manifest.json) | 그래프 설정·파일 해시·저장 포즈·10개 검사 |
| [Native_v02_Review_Session.json](samples/recorded/Native_v02_Review_Session.json) | legacy v0.2 GUI 검수의 6단계 작업 기록, 그래프 Bake·FBX·이벤트 편집과 실제 출력 3개 |
| [Web_v4_Review_Session.json](samples/Web_v4_Review_Session.json) | 기록 열기용 기존 웹 v4 세션 예제 |

**기존 검토 흐름을 바로 확인하려면** `기록 열기`로 `samples/recorded/Native_v02_Review_Session.json`을 엽니다. c001의 키 변경을 검토한 상태로 열리며, Live는 c005입니다. 이 폴더에는 세션 receipt에 대응하는 실제 FBX 두 개와 Graph Scene도 들어 있습니다. [legacy 예제 흐름](samples/recorded/README_KO.md)을 참고하세요.

v0.2 샘플 검증에서 기본 5클립 씬과 별도 `.tres`를 실제 AnimationPlayer로 각각 **5,865개 본·프레임 포즈** 비교했습니다. 그래프 샘플은 각 경로에서 **1,037개 포즈**를 비교했습니다. manifest에 당시의 정확한 오차와 SHA-256이 있습니다. 이전 웹 세션의 미바인딩 노드는 그래프 평가 시 진단으로 표시되므로 필요하면 Node Inspector에서 클립을 연결합니다.

프로젝트 루트에서 다음 명령으로 위 네이티브 샘플·그래프 샘플·manifest를 다시 생성하고 검증합니다.

```bash
godot --headless --path . --script res://tools/generate_samples.gd
```

## 6. 작업 이력, 중간 수정과 저장

명령 묶음은 원자적으로 적용합니다. 실패한 묶음은 일부만 반영하지 않습니다. 각 작업에 명령·출처·diff·snapshot·parent commit·revision·분기를 남깁니다.

- **Undo / Redo:** 현재 프로세스의 Motion 저작 트랜잭션을 에디터 Undo/Redo와 연동합니다. 미완료 드래그는 먼저 취소합니다.
- **Replay:** 과거 snapshot을 읽기 전용으로 확인합니다. **Live / 현재 작업**으로 복귀하거나 **Fork**하여 새 경로에서 편집합니다.
- **이 단계 교체 · 새 분기:** 선택 단계의 부모 snapshot에 수정 명령을 먼저 검증합니다. 실패하면 빈 분기나 Undo 항목을 만들지 않습니다. 성공하면 원래 미래를 보존하고, **Undo 한 번으로 원래 검토 상태**에 돌아갑니다. 후속 단계를 자동 재실행하지 않습니다.
- **기록 저장 / 열기:** 전체 세션을 JSON으로 보관합니다. 저장 경로와 dirty 상태는 Journal별로 관리되어, 세션 열기를 Undo/Redo할 때 그 세션의 경로도 복원됩니다. 파일 저장은 임시 파일 기록 후 교체하며 실패하면 기존 파일을 보존합니다.

### 키의 정밀도와 Bake 출처

세션은 full-precision JSON으로 기록하고, 실제 JSON 왕복에서 비트가 달라지는 유한한 float 값만 `nativeFloatPrecision`에 추가합니다. 이 **선택적 IEEE754 float64 overlay**는 원본 숫자의 경로와 8바이트 hex를 보존합니다. 불러올 때 경로·타입·중복·크기·유한성·본문 숫자와의 동치를 모두 검사한 뒤 복원하고, 전체 Journal 검증이 끝나야 새 세션을 활성화합니다. 검증에 실패하면 현재 문서·저장 경로·dirty·Undo를 유지합니다. overlay 없는 기존 세션도 계속 읽습니다.

실제 60프레임 Bake의 **9,333개 scalar key 값과 tangent·출처 숫자**가 저장·재로드 후 비트 단위로 같은지 검증했습니다. 원본 키를 임의의 소수 자릿수로 반올림하지 않습니다. 원시 JSON 파서만 사용할 때는 이 복원 절차가 수행되지 않으므로 정확한 네이티브 재로드는 **기록 열기 / Controller.load_session** 경로로 확인합니다.

새 Graph Bake의 `sourceDocumentHashScheme`은 `playforge.motion-document/canonical-json-number-v1`입니다. 정수와 동일한 값의 float 표기를 정확한 정수 범위에서 정규화하고, 분수 값은 full precision을 유지해 SHA-256을 계산합니다. Dictionary 삽입 순서는 정규화하지만 배열 순서와 표현 가능한 분수 값의 변경은 출처에 반영됩니다. scheme을 포함한 해시는 recipe·report·Graph Scene receipt와 metadata에 보존합니다. 전체 파일 바이트의 SHA-256과는 구분하며 세부 계약은 [GRAPH_RUNTIME.md](docs/GRAPH_RUNTIME.md)에 있습니다.

Review 화면의 인라인 **명령 JSON 편집은 65,536자**, 읽기 전용 **Raw diff 미리보기는 49,152자**로 제한합니다. 큰 Import·Graph Bake 명령은 인라인 편집 대신 읽기 전용 안내를 표시합니다. 이 제한은 화면 표시·편집 영역에만 적용되며, **Journal·MCP·저장 세션의 전체 명령과 변경 데이터는 생략하거나 잘라 저장하지 않습니다.**

Review의 **명령 JSON 저장**으로 선택 단계의 전체 명령 배열을 생략 없이 JSON 파일로 내보낼 수 있습니다. 큰 Import·Bake 단계의 결과를 고칠 때는 해당 snapshot에서 **Fork → Animation Assets → 개별 본·키 편집** 흐름을 사용합니다. 작은 일반 명령은 기존 인라인 수정안 검사와 단계 교체를 계속 사용할 수 있습니다.

저장된 모든 과거 작업을 현재 Godot 프로세스의 Undo 스택에 재구축하지는 않습니다. 불러온 과거 이력은 Replay·Fork로 검토하고, 현재 프로세스에서 만든 변경은 네이티브 Undo/Redo로 복원합니다.

## 7. Agent / MCP

**Agent & MCP**에서 명령 JSON 배열을 **명령 준비 → 변경안 검사 → 변경안 표 검토 → 명령 적용** 순서로 다룹니다. 기본 화면은 **변경 항목 / 현재 값 / 적용 후**의 표이며, `명령 JSON`과 `결과 상세` 탭에서 원문을 확인합니다.

검사에 성공하고 실제 변경이 있으며 기준 revision과 명령이 그대로일 때 **명령 적용**이 활성화됩니다. 검사 뒤 문서가 바뀌면 `STALE PREVIEW`로 표시하고 다시 검사할 때까지 적용을 막습니다. 과거 snapshot 검토·Agent 쓰기 비활성·키 드래그 중에도 현재 상태를 표시합니다. **Agent 쓰기 허용**을 끄면 상태 조회·제안은 유지하고 쓰기를 막습니다. 외부 LLM·계정·자동 계획 생성은 포함하지 않습니다.

![Agent 변경안의 변경 전후 표와 적용 상태](docs/screenshots/12_agent_changes.jpg)

**로컬 MCP 브리지**를 켜고 표시된 연결 파일을 Python stdio 어댑터에 전달합니다.

```bash
python tools/mcp_server.py --connection-file /absolute/path/playforge_motion_bridge.json
```

상태·이력·명령·Undo/Redo·에셋·그래프 도구에 **`motion_preview_graph_bake`와 `motion_bake_graph`**를 추가해 총 **15개**입니다. Preview는 고정 파라미터의 결과와 키 예산을 검사하고, Bake는 한 개의 편집 가능한 에셋을 공통 Controller로 추가합니다. Bake 요청은 `expected_revision`과 고유 `request_id`를 사용합니다. 같은 요청의 재시도는 원래 commit을 확인하며 Undo 이후에도 에셋을 자동으로 다시 만들지 않습니다.

다중 키 변경은 `asset_transform_keys`와 `asset_paste_keys`를 기존 `motion_preview_commands` / `motion_apply_commands`로 전달합니다. 외부 Agent도 UI와 같은 모델·revision·request ID·작업 기록을 사용합니다. 파일 경로 기반 export, shell 실행, 임의 GDScript 실행은 노출하지 않습니다.

설정과 예제는 [MCP.md](docs/MCP.md)에 있습니다. 특정 상용 MCP 클라이언트의 등록 UI·계정 연동은 별도 확인이 필요합니다.

## 8. 검증과 재현

프로젝트 루트에서 실행합니다. `godot`가 PATH에 없으면 실제 Godot 4.7.2 실행 파일 경로를 사용합니다. Python은 환경에 따라 `python3`를 사용합니다.

```bash
godot --headless --path . --script res://tests/test_core.gd
godot --headless --path . --script res://tests/test_controller.gd
godot --headless --path . --script res://tests/test_controller_v02.gd
godot --headless --path . --script res://tests/test_workflow_v02.gd
godot --headless --path . --script res://tests/test_ui_limits_v02.gd
godot --headless --path . --script res://tests/test_graph.gd
godot --headless --path . --script res://tests/test_graph_export.gd
godot --headless --path . --script res://tests/test_io.gd
godot --headless --path . --script res://tests/test_ui.gd
godot --headless --path . --script res://tests/test_visual_components_v02.gd
godot --headless --path . --script res://tests/test_keys_v03.gd
godot --headless --path . --script res://tests/test_graph_v03.gd
godot --headless --path . --script res://tests/test_agent_v03.gd
godot --headless --path . --script res://tests/test_studio_v03.gd
godot --headless --path . --script res://tests/test_session_precision_v03.gd
godot --headless --path . --script res://tests/test_source_hash_v03.gd
godot --headless --path . --script res://tests/test_recorded_v03.gd
python tests/run_editor_undo.py --godot /absolute/path/to/godot
python tests/test_mcp.py
godot --headless --path . --script res://tools/generate_samples.gd
```

| 검증 | 실제 확인된 결과 | 검증 상태·범위 |
|---|---:|---|
| v0.3 다중 키·클립보드 | **58/58** | helper·실제 타임라인 hit-map과 신호·Controller 원자성·Undo/Redo |
| v0.3 Graph·IK·prepared snapshot | **37/37** | 실제 위치 해·본 길이·Pole·도달 제한·scale 거절·snapshot 격리·Bake |
| v0.3 Agent | **47/47** | 변경안 표·stale gate·실제 Bake·재시도·Undo·저장/열기·입력 경계 |
| v0.3 Studio 통합 | **37/37** | 다중 키·공통 Undo·그래프 cache·IK 수정안·미적용 설정 중 선택 변경 |
| v0.3 세션 정밀도 | **43/43** | 선택적 float64 복원·잘못된 overlay 거절·9,333개 키의 비트 보존·실패 시 상태 보존 |
| v0.3 source hash | **22/22** | 버전이 있는 수치 정규화·분수 값 변경 감지·실제 저장/재로드·recipe/receipt/metadata |
| v0.3 실제 GUI 녹화 출력 | **49/49** | 6개 snapshot·4개 receipt·최종 FBX/Scene·각 1,037개 포즈·원본 hash 일치 |
| v0.2 전체 UI | **82/82** | v0.3에서 재실행: 연결된 네이티브 UI·검토·Undo·teardown |
| v0.2 Studio workflow | **41/41** | v0.3에서 재실행: 전체 작업 흐름·이벤트 드래그·UI 통합 |
| v0.2 Visual Components | **35/35** | v0.3에서 재실행: 타임라인·프리뷰·네이티브 자원 해제 |
| Core | 50/50 | v0.3에서 재실행: 문서·명령·이력·출처 계약 |
| 기존 Controller | **21/21** | v0.3에서 재실행: UndoRedo·세션·기존 출력 기록 |
| v0.2 Controller | **30/30** | v0.3에서 재실행: 단계 교체·파일 저장·Graph Bake/Scene |
| v0.2 UI 표시·전체 JSON 저장 | 19/19 | v0.3에서 재실행: 긴 경로·대용량 명령·전체 배열 보존 |
| Graph evaluator | 36/36 | v0.3에서 재실행: 혼합·마스크·타이밍·실패 진단 |
| Graph Export | 33/33 | v0.3에서 재실행: editable clip·실제 AnimationPlayer/FK·FBX·파라미터별 경로 |
| Native I/O | 25/25 | v0.3에서 재실행: ASCII/Binary FBX·TRS·Root Motion·리소스 |
| 실제 Editor Undo | **22/22** | v0.3에서 재실행: EditorUndoRedoManager와 기존 에디터 작업 보존 |
| MCP | **12개 그룹 통과** | v0.3 실제 stdio·Godot 프로세스·TCP·15개 도구 |
| legacy v0.2 샘플 생성 | 기본 15/15, 그래프 10/10 | 포함 파일 생성 당시의 재로드·포즈·해시 검사 |

UI 컴포넌트·전체 작업 공간·실제 GUI 조작의 최종 결과와 캡처는 [VALIDATION.md](docs/VALIDATION.md)에 있습니다. 위 숫자는 서로 다른 검사 단위이며 합산 총점으로 표현하지 않습니다. Core·Controller 상세는 [CORE_VALIDATION.md](docs/CORE_VALIDATION.md), 그래프 출력의 수치 검증은 [GRAPH_RUNTIME.md](docs/GRAPH_RUNTIME.md)를 확인하세요.

## 9. 다음 구현 범위와 코드 위치

실제 그래프의 Blend/Layer·two-bone IK 계산과 Bake 출력, 다중 키 편집, Agent 변경안 검토가 구현되어 있습니다. **AnimationTree/상태 머신 자동 컴파일, 리타게팅, 능동 ragdoll·균형·접촉·물리 이벤트 실행, 캐릭터 컨트롤러에 root delta 적용**은 구현하지 않았습니다. 기본 IK 노드는 꺼져 있으며 체인과 Target/Pole을 지정해 활성화하면 실제 해를 계산합니다. Roblox·Unreal·Blender·Autodesk 도구에서의 별도 출력 호환성 검증은 포함하지 않습니다.

| 경로 | 역할 |
|---|---|
| `addons/playforge_motion/plugin.gd` | 메인 화면·독·메뉴 |
| `addons/playforge_motion/controller.gd` | 공통 작업 흐름·네이티브 Undo·세션별 저장·출처 |
| `addons/playforge_motion/core/motion_model.gd` | 문서·명령 검증·곡선·FK |
| `addons/playforge_motion/core/key_batch.gd` | 다중 키 원자적 변환·보간·복사·붙여넣기 |
| `addons/playforge_motion/core/motion_graph.gd` | 시간·파라미터에 따른 실제 그래프 평가·불변 prepared snapshot |
| `addons/playforge_motion/core/analytic_ik.gd` | 직접 연결된 Root·Mid·Tip의 해석식 위치 IK |
| `addons/playforge_motion/core/motion_journal.gd` | snapshot·분기·revision·artifact 기록 |
| `addons/playforge_motion/ui/` | 작업 공간·타임라인·이벤트 타임라인·3D 프리뷰 |
| `addons/playforge_motion/ui/motion_agent_panel.gd` | 사람용 변경 전후 표·JSON 상세·revision 기준 적용 상태 |
| `addons/playforge_motion/io/motion_io.gd` | 네이티브 FBX 입력·ASCII 출력·Godot 리소스 |
| `addons/playforge_motion/io/session_precision.gd` | 선택적 float64 overlay 검증·정확한 네이티브 세션 재로드 |
| `addons/playforge_motion/io/graph_export.gd` | 그래프 결과 Bake·씬 출력·저장 포즈 검증 |
| `addons/playforge_motion/io/mcp_bridge.gd` / `tools/mcp_server.py` | Godot 로컬 브리지와 MCP stdio |
| `tools/generate_samples.gd` | 기본·그래프 샘플 재생성과 검증 |

실제 캐릭터에 출력 리소스를 연결할 때는 Skeleton 이름·계층·기준 TRS와 `Skeleton3D:<bone>` 트랙 경로를 맞춥니다. 포함된 관절·사지 메시는 포즈 확인용이며 스킨 모델을 복원하는 기능은 아닙니다.
