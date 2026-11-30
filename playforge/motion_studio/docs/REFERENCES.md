# 설계 참고와 네이티브 구현의 경계 · v0.3.0

확인일: 2026-11-27. 대상은 **PlayForge Motion Studio 0.3.0**, 검증 환경은 **Linux / Godot 4.7.2.stable.official.ed1daf0bf**입니다. 이 문서는 참고한 작업 흐름과 이 패키지에서 실제 구현한 기능을 구분합니다. 참고 제품의 소스 코드·전용 런타임·라이선스 자산을 복제하지 않습니다.

| 참고 | 참고한 작업 흐름 | 이 애드온의 구현 |
|---|---|---|
| 사용자가 요청한 NaturalMotion 방식의 저작·검토 흐름 | 클립을 조합하는 Pose Network, 행동 이벤트와 제어 값, 반복 검토 | 실제 Clip/Parameter/Blend/Blend2/Layer/IK/Output 평가, 실시간 포즈·가중치·Target/Pole 확인, Graph Bake·Graph Scene, 이벤트 구간 저작, Journal·Replay·분기. 물리·접촉·균형 시뮬레이션·AnimationTree 컴파일은 미구현 |
| [Roblox Animation Editor](https://create.roblox.com/docs/animation/editor) | Rig의 본 선택, 포즈·키 편집, 재생·트랙·타임라인 | Skeleton Tree·본 선택, 3D FK 프리뷰, 개별 에셋·키 제작, Play·Scrub, 부모 snapshot 포즈 비교 |
| [Roblox Curve Editor](https://create.roblox.com/docs/animation/curve-editor) | 축별 곡선과 Dope Sheet를 오가는 편집 | translation/rotation/scale XYZ, Curves/Dope Sheet, 박스·Shift 다중 선택, 키 이동·복제·삭제·복사/붙여넣기, 보간·tangent, 확대·이동·Fit |
| [Unreal Animation Sequence Editor](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-sequence-editor-in-unreal-engine) | Skeleton Tree·Viewport·Details·Asset Browser, Reimport와 Export의 가까운 동선 | 에셋 검색·Skeleton·Viewport, Key/Clip/Output Inspector, FBX Import/Reimport/Export, AnimationLibrary·재생 씬 출력 |
| [Godot 4.7 EditorPlugin](https://docs.godotengine.org/en/4.7/classes/class_editorplugin.html) | 네이티브 에디터 확장 API | 메인 화면, Motion 독, Project Tools 메뉴 |
| [Godot 4.7 EditorUndoRedoManager](https://docs.godotengine.org/en/4.7/classes/class_editorundoredomanager.html) | 에디터가 관리하는 작업 이력 | Motion authoring command를 GLOBAL_HISTORY의 한 action으로 등록하고 다른 플러그인의 action은 소비하지 않음 |

Roblox 게시, Unreal Animation Sequence 생성·압축·Control Rig 작업을 자동 수행하는 연동은 포함하지 않습니다. 참고 제품의 화면과 기능 전체를 동일하게 구현했다고 주장하지 않습니다.

## v0.3에서 실행되는 기능과 검증 범위

| 구분 | 실제 구현 | 범위와 제약 |
|---|---|---|
| 그래프 평가 | GDScript 평가기가 클립 작업 구간·속도·위상·Loop, quaternion 회전 혼합과 본 마스크 Layer를 계산. `Graph.prepare`가 검증한 불변 snapshot을 반복 샘플링에 제공 | 재생·Bake는 준비한 snapshot을 재사용하며 원본 편집과 격리. 일회 `Graph.evaluate`도 문서 검증을 유지. Layer는 override 혼합 |
| Two-bone IK | 직접 연결된 Root → Mid → Tip을 skeleton-space Target/Pole과 0–1 Weight로 제어. 실제 해결 포즈·tip 오차·clamped·진단을 반환 | 본 길이를 유지하며 Root/Mid 회전으로 해결. 체인과 모든 상위 본의 샘플 scale은 `(1,1,1)` 필요. 목표 회전·접지 추적·retargeting 미구현. 구성하지 않은 예전 IK 노드는 경고와 함께 pass-through |
| Graph Bake | Clip·Blend·Layer·구성된 IK의 실제 결과를 요청한 시간·FPS·고정 파라미터의 독립 클립으로 생성. UI와 MCP가 같은 Controller 사용 | 샘플 프레임의 TRS를 재현. 프레임 사이에는 보간 차이가 날 수 있음. 한 번의 Undo와 request ID 재시도 지원. 결과를 키 편집·FBX 출력에 사용 가능 |
| Graph Scene | Bake 결과를 실제 `Skeleton3D + AnimationPlayer` 씬으로 저장하고 재로드 포즈 검증 | AnimationTree 컴파일이 아님. 출력 후 파라미터 변경은 다시 Bake해야 함 |
| 이벤트·물리 설정 | 이벤트 구간·Drive·Limit·상태 전이 시간의 편집·기록 | 능동 ragdoll·균형·접촉·물리 이벤트 실행은 미구현 |
| 다중 키 | 박스·Shift 선택, 이동·복제·삭제·보간 변경, 상대 프레임 복사/붙여넣기를 원자적 명령으로 처리 | 선택 최대 1,024개. 목적 프레임·키 충돌 시 전체 거절. 값 이동은 같은 채널만 지원 |
| Agent / MCP | 실제 stdio 서버·로컬 브리지 **15개 도구**. 그래프 Bake Preview/Apply 추가. before/after 변경안 검토 후 적용하는 네이티브 Agent 패널 | 현재 revision·쓰기가능 상태·gesture·request ID 검사. Undo 후 동일 Bake 재시도는 에셋을 재생성하지 않음. 외부 LLM·계정·계획 생성은 별도 연결. 파일 경로 기반 export는 노출하지 않음 |
| 작업 검토 | 명령·diff·snapshot, Replay·Fork, 부모 포즈 비교, 원자적인 중간 단계 교체와 한 번의 Undo | Agent 변경안 Tree 200행·명령 65,536자·결과 상세 49,152자. 성공한 Preview 후 revision/명령이 바뀌면 Apply 비활성화. 적용된 전체 데이터는 Journal·세션에 유지 |

FBX 입력은 단일 스켈레톤·하나의 root·1–128본·16 MiB 이하·1–120 FPS·최대 4,095프레임과 전체 100,000 scalar key 제한을 적용합니다. 실제 ASCII/Binary 입력과 별도 GDScript ASCII7.4 writer를 검증했습니다. **IK로 해결한 포즈는 Graph Bake의 TRS 키로 출력할 수 있습니다.** 메시·스킨·Morph·DCC 제약·IK controller·원래 레이어 구조 보존, Binary FBX export는 포함하지 않습니다. 내보낸 FBX를 다시 가져와도 IK 목표·제약 그래프가 복원되지는 않습니다.

Graph Bake 결과 자체의 키 예산은 `(프레임 수 + 1) × 본 수 × 9 ≤ 100000`입니다. 이 계산에서 17본은 최대 652프레임이며, 최종 라이브러리에는 기존 클립까지 합산한 100,000키 제한도 적용합니다. UI도 평가된 Rig에 맞춰 길이를 제한하고 공통 모델이 최종 추가 가능 여부를 검증합니다. 기본·그래프 샘플은 실제 Godot 리소스와 FBX로 저장한 뒤 다시 읽어 비교했습니다. **Roblox·Unreal·Blender·Autodesk SDK의 별도 출력 호환성 검증, Windows·macOS 실행 검증은 포함하지 않습니다.**

v0.3 추가 검증은 실제 IK·prepared sampling **37/37**, 다중 키 **58/58**, Agent/Controller **47/47**, Studio 통합 **37/37**입니다. 세션 숫자 정밀도·오류 복원 정보 거절 **43/43**, 원본문서 hash scheme과 파일 왕복 **22/22**도 확인했습니다. 실제 MCP stdio + Godot TCP bridge는 **12개 그룹**에서 15개 도구·Bake·retry·revision·Undo/Redo를 검증했습니다. 기존 Core **50/50**, IO **25/25**, 긴 경로·대용량 UI **19/19**도 현재 코드로 재실행했습니다.

정확한 동작·오차·실패 진단은 [GRAPH_RUNTIME.md](GRAPH_RUNTIME.md), [FBX_PIPELINE.md](FBX_PIPELINE.md), [MCP.md](MCP.md)에 있습니다. 전체 테스트와 실제 GUI 확인 범위는 [VALIDATION.md](VALIDATION.md) 및 [CORE_VALIDATION.md](CORE_VALIDATION.md)를 확인하세요.

## 데이터와 캡처 출처

- Forge Biped와 Walk·Jump·Idle 데이터, v4 검토 세션은 기존 PlayForge 웹 시안에서 이어받은 자체 샘플입니다. 웹 소스 기준 commit: `89f80e2ae9ad9b0e0476b8aa10a517f2de9e0889`.
- v0.2에 검증용 `Run_Fwd`와 `UpperBody_Aim`을 추가해 기본 클립은 **Walk_Fwd·Jump·Idle·Run_Fwd·UpperBody_Aim 총 5개**입니다. 모두 같은 17본 Rig를 사용하며 외부 제품의 모션 자산을 포함하지 않습니다.
- 네이티브 GDScript 모델·그래프 평가기·Graph Bake·UI·FBX writer·MCP 서버·검증 도구는 이 패키지를 위해 작성했습니다.
- `screenshots/`의 JPEG는 실제 Godot 4.7.2 에디터에서 이 애드온을 열고 조작한 화면입니다. 생성형 이미지나 웹 페이지를 에디터 화면으로 표현한 자료가 아닙니다.
- `samples/generated/`의 기본 5클립 리소스와 Walk FBX는 [native_sample_manifest.json](../samples/generated/native_sample_manifest.json)에 생성 입력·파일 해시·검증 결과를 기록했습니다. 별도 `.tres`와 씬에서 각각 5,865개 본·프레임 포즈를 비교했습니다.
- 그래프 결과의 `.tres`·`.tscn`·FBX는 [graph_sample_manifest.json](../samples/generated/graph_sample_manifest.json)에 설정·해시·오차를 기록했습니다. 기본 그래프·Speed 3.4·30 FPS·60프레임 결과를 각 경로에서 1,037개 포즈로 확인했습니다.
- FBX·Godot 리소스 API 근거는 [FBX_PIPELINE.md](FBX_PIPELINE.md), MCP 프로토콜 근거는 [MCP.md](MCP.md)에 정리했습니다.
