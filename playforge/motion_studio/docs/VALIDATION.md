# Native addon release validation · v0.3.0

패키지: **PlayForge Motion Studio 0.3.0**  
기준일: **2026-11-27**  
엔진: **Godot 4.7.2.stable.official.ed1daf0bf**, Linux

## 1. 실행한 회귀·기능 검증

아래는 v0.3 소스에서 실제 실행한 검사입니다. 항목 수는 각 suite의 assertion 수이며 MCP만 별도 통합 시나리오 그룹입니다. 서로 다른 단위이므로 합산 총점을 만들지 않습니다.

| 검사 | 결과 | 확인한 동작 |
|---|---:|---|
| `test_keys_v03.gd` | 58/58 | 다중 선택·그룹 이동·복제·삭제·보간, 클립보드·충돌·원자성, 실제 hit-map 입력과 Undo |
| `test_graph_v03.gd` | 37/37 | 독립 IK 기하·endpoint·길이·Pole·weight·도달 제한·scale 오류, 준비 snapshot 변이 격리, 실제 Bake/Scene |
| `test_agent_v03.gd` | 47/47 | Preview→Apply, revision/JSON 변경, busy/read-only, MCP Bake 원자성·재시도·Undo 후 미재생성 |
| `test_studio_v03.gd` | 37/37 | 전체 Studio에서 다중 키 선택 유지, IK draft/marker/출력 잠금, 미적용 설정 중 선택 변경, cache 교체, Review·Undo·Agent 연동 |
| `test_session_precision_v03.gd` | 43/43 | 선택적 float64 복원, 잘못된 경로·타입·중복·크기·비유한 값·본문 불일치 거절, 실제 9,333개 키 재로드와 활성 상태 보존 |
| `test_source_hash_v03.gd` | 22/22 | 버전이 있는 정수 표기 정규화, 분수 값 보존·변경 감지, 실제 세션 재로드 후 hash·recipe·receipt·씬 metadata 일치 |
| `test_recorded_v03.gd` | 49/49 | 실제 GUI 세션 6개 snapshot·4개 receipt, 최종 FBX/Scene 재읽기, 각 1,037개 포즈·원본 문서 hash 일치 |
| `test_core.gd` | 50/50 | 문서·명령·이력·TRS/FK·세션 검증 |
| `test_graph.gd` | 36/36 | 기존 timing·blend·mask·진단 회귀 |
| `test_graph_export.gd` | 33/33 | 기존 editable clip·Godot Scene·AnimationPlayer 포즈·FBX 출력 회귀 |
| `test_controller.gd` | 21/21 | 공통 Controller, native Undo, 세션과 receipt |
| `test_controller_v02.gd` | 30/30 | 저장·경로 복원·중간 단계 교체·Bake/Scene 회귀 |
| `run_editor_undo.py` | 22/22 | 장면을 연 실제 EditorPlugin·EditorUndoRedoManager |
| `test_io.gd` | 25/25 | 실제 ASCII/Binary FBX import, local TRS·Root Motion·출력 재읽기 |
| `test_ui.gd` | 82/82 | 전체 native Control·Viewport·Timeline·Inspector·GraphEdit·Review |
| `test_visual_components_v02.gd` | 35/35 | Zoom·가시 구간·FK 사지 길이·부모 ghost 회귀 |
| `test_workflow_v02.gd` | 41/41 | 검색·Node Inspector·Bake·이벤트 드래그·Review 회귀 |
| `test_ui_limits_v02.gd` | 19/19 | 긴 경로·대용량 JSON 표시 제한·전체 명령 저장 |
| `test_mcp.py` | 12개 그룹 | 실제 Python stdio + 별도 Godot TCP bridge, 15개 도구, graph preview/Bake/retry/Undo/Redo |

새 UI 통합 검사는 Control 신호와 실제 타임라인 hit-map 입력을 검사합니다. 운영체제의 포인터 라우팅·창 크기·실제 픽셀 모습은 다음 GUI 기록으로 구분합니다.

## 2. 실제 Godot 에디터 조작

1364×1024의 네이티브 Godot **Motion Studio** 메인 화면에서 다음 흐름을 수행했습니다.

| 조작 | 관찰 결과 |
|---|---|
| Ctrl로 두 키 선택 | Walk_Fwd / UpperLeg_L.rotation.x의 15f·30f를 선택. 툴바에 2개 선택 표시 |
| 이동 +5f | 두 키가 20f·35f가 되며 한 commit 기록. 선택과 보간을 보존 |
| Undo → Redo | 한 번에 두 키를 원래 위치로 복원한 뒤 이동 상태를 다시 적용 |
| IK Tip 선택 | 현재 Skeleton의 Foot_L을 선택하고 부모 두 본과 목표·Pole을 자동 채움 |
| IK 목표 변경·Preview | Target(-0.12, 0.38, 0.15)m, Pole(-0.12, 0.41, 0.56)m. 실제 다리 포즈와 Target/Pole 오버레이, 0.0mm 표시. 문서 revision 유지 |
| 미적용 상태 | `미적용 설정`·Draft 상태 표시, 그래프 Bake·Graph Scene 버튼 잠금 |
| IK 적용 | Root/Mid/Tip·Target/Pole·weight·enabled를 한 `set_node` 작업으로 기록. 출력 버튼 활성화 |
| Graph Bake | 첫 Network_Bake와 Agent 적용 후 최종 Network_Bake_02를 생성. 각 30 FPS·60프레임·17본·153 scalar tracks·9,333개 키이며 최종 에셋을 c005에서 확인 |
| FBX Export | 실제 ASCII FBX 생성. 파일 크기·SHA-256·원본 commit을 가진 receipt 표시 |
| Agent Preview → Apply | Speed·Blend·이벤트 강도를 전후 값 표로 검토. Preview 후 Apply가 활성화되고 세 항목이 한 commit으로 기록 |
| Graph Scene | c005(r7)의 실제 Skeleton3D + AnimationPlayer `.tscn` 저장. 최종 파일 126,418 B를 재로드하고 포즈 검증 후 완료 receipt 표시 |
| 중간 IK 단계 Review | 과거 IK 설정과 부모 ghost 비교, 현재 Live 문서 보존, 읽기 전용 상태 |
| 기록 저장 | 6개 snapshot·명령·출처·navigation·4개 artifact receipt·정밀도 overlay를 15,508,851 B JSON으로 저장. Live c005 / Review c002 / revision 7 |
| 새 에디터 프로세스에서 다시 열기·저장 | 위 15.5 MB 세션을 복원하고 실제 Ctrl+S와 툴바 Save를 반복 수행. c005/r7·검토 c002 유지, 최종 캡처에 Saved ✓ 표시 |

실제 기록과 출력은 [recorded_v03/README_KO.md](../samples/recorded_v03/README_KO.md), 기계 판독 검증은 [validation.json](../samples/recorded_v03/validation.json)에 있습니다. 폴더 이름·파일 크기는 이 검수 예제의 값이며 다른 프로젝트의 결과를 보장하지 않습니다.

### 최종 출력의 실제 재로드

최종 FBX는 [GUI_IK_Baked_v03_Final.fbx](../samples/recorded_v03/GUI_IK_Baked_v03_Final.fbx), 최종 씬은 [GUI_IK_Graph_v03_Final.tscn](../samples/recorded_v03/GUI_IK_Graph_v03_Final.tscn)입니다. 초기 출력 두 개는 원래 receipt와 바이트·파일 해시가 같은 상태로 보존했습니다. 이전 raw source digest를 새 scheme으로 덮어쓰지 않았습니다.

| 대상 | 원본과 검증 |
|---|---|
| 최종 Bake 클립 / FBX | c004(r6)의 Speed 3.4·Blend 0.72·Turn 0.1 그래프를 c005의 Network_Bake_02로 추가. FBX는 c005(r7)의 이 에셋에서 출력, 442,764 B |
| 최종 Graph Scene | c005(r7)의 그래프를 같은 파라미터로 저장, 126,418 B |
| source identity | 두 snapshot은 클립 추가 여부가 달라 해시가 다름. 각 recipe·receipt·씬 metadata를 해당 원본 문서와 비교 |
| 보존성 | 독립 검증이 원본 세션·출력 파일의 바이트와 로드한 저작 문서를 바꾸지 않음을 확인 |

모든 비교 경로에서 17본 × 61프레임, **각 1,037개 본 포즈**를 검사했습니다.

| 비교 | 최대 위치 오차 | 최대 basis 열벡터 오차 |
|---|---:|---:|
| 편집 가능한 Bake local / FK ↔ 원본 그래프 | 0 m | 0 |
| 실제 FBX Skeleton3D ↔ 출력 포즈 | `2.4621e-7 m` | `2.4576e-7` |
| 실제 Graph Scene Skeleton3D ↔ c005 그래프 | `2.6750e-7 m` | `4.0536e-7` |

정확한 수치·전체 경로·파일 SHA-256은 [validation.json](../samples/recorded_v03/validation.json)에 있으며, **49/49 통과·실패 0개**입니다. 이는 위 녹화 파일들의 검사 결과입니다.

### 재시작 저장 확인과 남은 제약

새 네이티브 에디터에서 세션을 열고 다시 저장한 파일은 15,565,267 B였습니다. 패키지의 원래 세션 15,508,851 B는 그대로 보존했습니다. 재저장 시 정수의 JSON 표기가 float로 바뀌고 정밀도 항목 순서가 달라져 파일 바이트는 달랐지만, decode한 숫자의 float64 비트 차이는 **0개**, 정밀도 보정 **666항목의 집합은 동일**했습니다. 원본 파일 해시와 수치 기반 source identity는 이처럼 별도로 확인합니다.

앞선 네이티브 프로세스가 저장 후 사라진 사례가 한 번 있었습니다. 원인은 확인되지 않았습니다. 새 프로세스에서 실제 세션 로드·Ctrl+S·반복 Save를 수행했을 때는 재현되지 않았으며, 새 로그에는 애드온/GDScript 오류가 없었습니다. 그래픽·오디오 환경의 fallback 경고는 있었으므로 모든 GUI 로그가 무경고였다고 표기하지 않습니다.

같은 실제 세션을 headless Studio에서 세 번 저장한 검사도 모두 성공했습니다. 각 저장은 약 **3.0–3.6초**, 최대 RSS는 약 **1,003 MiB**, 작업 후 Godot가 보고한 static 메모리는 약 **210 MiB**였습니다. 이는 이 fixture의 측정값이며 일반적인 세션의 비용을 뜻하지 않습니다. 대형 세션 저장은 동기식으로 수행되고 일시적인 메모리 사용량이 높다는 제약이 남습니다. 이 수치만으로 앞선 프로세스 종료 원인을 단정하지 않습니다.

## 3. 실제 화면

| 캡처 | 내용 |
|---|---|
| [10_multi_key.jpg](screenshots/10_multi_key.jpg) | 그룹 이동·선택 유지·키 툴바 |
| [11_two_bone_ik.jpg](screenshots/11_two_bone_ik.jpg) | 실제 IK draft, Target/Pole, 출력 잠금 |
| [12_agent_changes.jpg](screenshots/12_agent_changes.jpg) | 전후 값 표·기준 revision·Apply gate |
| [13_ik_baked_asset.jpg](screenshots/13_ik_baked_asset.jpg) | 최종 Network_Bake_02, c005/r7의 개별 클립과 61개 키 곡선 |
| [14_ik_scene_receipt.jpg](screenshots/14_ik_scene_receipt.jpg) | 최종 Graph Scene 저장 receipt, 126,418 B |
| [15_ik_review.jpg](screenshots/15_ik_review.jpg) | 새 프로세스에서 복원한 c002 IK 검토·부모 포즈, 현재 revision 7, Saved ✓와 저장된 Godot 씬 제목 |

`01`–`09` 이미지는 [v0.2 검수 기록](VALIDATION_v02.md)의 실제 캡처를 보존한 것입니다. 새 페이지의 FBX Preflight에는 이전 버전 캡처임을 명시했습니다. PNG/SVG 다이어그램은 구조 설명이며 UI 캡처와 구분합니다.

## 4. 준비된 그래프의 처리 시간

동일한 구성의 6클립·17본 문서에 9,333개 scalar key의 dense 클립이 있는 조건에서 v0.2 기준 실행과 최종 v0.3 실행을 비교했습니다. 최종 v0.3 측정은 버전이 있는 source hash가 포함된 구현을 사용합니다.

| 작업 | v0.2 | v0.3 |
|---|---:|---:|
| 전체 검증을 포함한 공개 평가, 24회 평균 | 195.12ms | 176.49ms |
| Prepare 1회 | — | 299.764ms |
| Prepared 평가, 24회 평균 | — | 1.356875ms |
| 60프레임 Bake, 준비 포함 | 10,631.781ms | 459.459ms |
| Scene 저장 및 1,037개 본·프레임 포즈 비교, 준비 포함 | 21,105.464ms | 842.140ms |

공개 입력 검증은 유지합니다. UI 재생과 Bake·Scene 검증은 같은 불변 프로그램을 재사용해 반복 문서 검증 비용을 줄였습니다. Prepare·Bake·Scene은 **표에 사용한 각 버전 실행에서 한 번 측정한 값**이며 반복 평가만 24회 평균입니다. GUI 완료 시간이나 일반 프로젝트 성능 보장이 아닙니다. 반복 평가 표에서는 준비 비용을 분리하고 Bake·Scene 시간에는 포함했습니다. 원본과 조건은 [graph_performance_v03.json](graph_performance_v03.json), 재현 스크립트는 [benchmark_graph_v03.gd](../tests/benchmark_graph_v03.gd)입니다.

### 저장 정밀도와 source hash 검증

세션은 full-precision JSON을 기록하고, Godot JSON 왕복에서 비트가 바뀐 유한한 float만 `nativeFloatPrecision`의 경로·IEEE754 float64 hex로 보정합니다. 원본 값은 반올림하지 않습니다. decode는 독립 파싱 객체에서 overlay의 구조, 32 MiB 입력·100,000항목·경로32단계 한도, 기존 숫자 leaf, 정수 인덱스, 정규화된 중복 경로, finite 값과 본문 동치를 검사합니다. 모든 항목이 통과한 뒤 복원하며 이어지는 전체 Journal 검증도 통과해야 세션을 활성화합니다.

43개 검사는 signed zero와 JSON 파서의 수치 변화, `0`/`0.0` 경로 중복, 유효 항목 뒤의 잘못된 항목, 본문과 다른 finite 값, 숫자가 아닌 대상, 크기 제한을 포함합니다. 실제 60프레임 Bake의 9,333개 scalar key 값·tangent·출처 숫자를 비트 단위로 비교했고, 실패한 로드가 활성 문서·저장 경로·dirty 상태·Undo 개수를 바꾸지 않음을 확인했습니다. overlay 없는 구세션도 지원합니다.

새 source hash는 `playforge.motion-document/canonical-json-number-v1` scheme을 SHA-256 입력에 포함합니다. 정확한 정수 범위 안에서 `20`과 `20.0` 같은 수치 표기만 정규화하고 분수 값에는 소수 자릿수 반올림을 적용하지 않습니다. 22개 검사는 원본 불변성, Dictionary 삽입 순서 독립성, 배열 순서 보존, 표현 가능한 인접 분수 값의 구분, 실제 Controller 세션 재로드 후 dense source의 동일한 해시, Bake recipe·Graph Scene receipt·Animation metadata의 scheme 보존을 확인했습니다. 파일 바이트 해시와 source 문서 해시는 별도입니다.

```bash
godot --headless --path . --script res://tests/test_session_precision_v03.gd
godot --headless --path . --script res://tests/test_source_hash_v03.gd
```

## 5. 보존된 샘플과 범위

`samples/generated/`의 기본·그래프 샘플과 manifest, `samples/recorded/`의 v0.2 GUI 세션은 이전 결과를 보존했습니다. 기존 manifest의 15개·10개 검사와 각 5,865/1,037개 포즈 결과를 새 v0.3 측정으로 바꾸어 표기하지 않습니다. v0.3 IK 기록의 새 비교 결과는 `samples/recorded_v03/validation.json`에서 확인합니다.

위치 기반 two-bone IK는 직접 Root→Mid→Tip, unit scale 체인·조상 범위에서 실행합니다. Stretch·목표 방향·발 접지·retarget·능동 ragdoll·물리 이벤트 실행·AnimationTree 컴파일·외부 LLM 호출은 구현하지 않았습니다. Graph Scene은 고정 파라미터로 샘플링한 AnimationPlayer 씬입니다.

FBX 출력은 스켈레톤+애니메이션 ASCII7.4이며, 메시·스킨·원래 DCC constraint 구조나 IK 설정 객체를 보존하지 않습니다. IK로 계산한 결과를 TRS로 Bake해 출력합니다. Godot 외의 Roblox·Unreal·외부 DCC나 Windows/macOS에서의 별도 호환성 인증은 포함하지 않습니다. 대량 I/O·Bake는 동기 작업이며 편집기 응답이 지연될 수 있습니다.

## 6. 오프라인 문서와 패키지

`docs/index.html`은 로컬 HTML/CSS/JavaScript·실제 JPEG·SVG/PNG로 구성했습니다. 외부 CDN 의존성 없이 탭·확대 보기·명령 복사 동작을 구현했습니다. 로컬 링크·ARIA ID 관계·스크립트 구문·이미지 규격은 정적 검사합니다. 연결 브라우저의 로컬 파일 접근 정책 때문에 실제 웹 브라우저 렌더·조작 검수는 포함하지 않습니다.

최종 정적 검사에서 HTML **806개 요소·41개 고유 ID·5개 탭**의 구조·ARIA 연결·선택 상태, Node의 inline JavaScript 구문, Markdown **11개 문서와 로컬 참조 175개**, GDScript 리소스 참조 **48개**, JPEG/PNG **17개**의 디코드·표기 크기, SVG **2개**의 XML 파싱을 확인했습니다. 누락 파일·anchor·HTML 구조 오류는 **0개**였습니다. benchmark 숫자는 세 문서와 원본 JSON을 대조했고, 최종 세션·FBX·Scene의 바이트 수와 SHA-256도 녹화 validation과 일치했습니다. 이 검사는 브라우저 렌더 결과를 대신하지 않습니다.

최종 ZIP에는 애드온 소스, 기본 프로젝트, 전체 문서·캡처, 샘플·검증 코드와 SHA256SUMS.txt를 포함합니다. 엔진 cache·로컬 bridge 연결 파일·Python cache는 제외합니다. ZIP CRC 및 각 entry와 원본 파일의 바이트 일치 검사를 수행합니다.
