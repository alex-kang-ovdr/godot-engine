# Native addon release validation

패키지: **PlayForge Motion Studio 0.2.0**  
기준일: **2026-11-27**  
실행 엔진: **Godot 4.7.2.stable.official.ed1daf0bf**, Linux

## 실행 검증

| 검사 | 결과 | 검증 대상 |
|---|---:|---|
| `tests/test_core.gd` | 50/50 | 문서·명령 원자성, TRS/FK, 곡선, 스냅샷·분기·revision·세션 검증 |
| `tests/test_graph.gd` | 36/36 | 실제 Clip/Blend/Blend2/Layer/Parameter/Output 평가, quaternion 혼합, 진단 |
| `tests/test_controller.gd` | 21/21 | UndoRedo·제스처 취소·신호·세션 교체·receipt |
| `tests/test_controller_v02.gd` | 30/30 | 원자적 세션 저장·경로 복원·중간 단계 교체·Graph Bake/Scene |
| `tests/test_io.gd` | 25/25 | 실제 ASCII/Binary FBX, native 재임포트, TRS·Root Motion·리소스 |
| `tests/test_graph_export.gd` | 33/33 | Graph Bake, 실제 씬 재로드와 AnimationPlayer 포즈 비교 |
| `tests/run_editor_undo.py` | 22/22 | 장면을 연 실제 EditorPlugin와 EditorUndoRedoManager |
| `tests/test_ui.gd` | 82/82 | 전체 native Control·Viewport·Timeline·Inspector·GraphEdit·Review 통합 |
| `tests/test_visual_components_v02.gd` | 35/35 | 타임라인 Zoom·가시 구간·FK 사지 길이·부모 ghost |
| `tests/test_workflow_v02.gd` | 41/41 | 검색·노드 Inspector·그래프 Bake·이벤트 구간 드래그·Review 잠금 |
| `tests/test_ui_limits_v02.gd` | 19/19 | 긴 경로 팝업·대용량 JSON 표시 제한·전체 명령 파일 저장 |
| `tests/test_mcp.py` | 9개 그룹 통과 | 13개 도구, 실제 Python stdio + 별도 Godot 프로세스·loopback TCP |
| `tools/generate_samples.gd` | 15 + 10 | 기본 5클립과 그래프 결과의 실제 리소스·씬·FBX 생성 및 재검증 |

서로 다른 단위의 검사이므로 MCP의 9개 그룹을 다른 assertions와 더한 총 개수로 표현하지 않습니다. UI 통합 검사는 실제 Control 신호와 타임라인 draw hit-map을 사용합니다. OS 포인터·창 크기·픽셀 배치는 아래의 실제 GUI 검사로 구분합니다.

배포 검수에서는 `.godot` 캐시가 없는 별도의 새 폴더에 프로젝트를 복사해 `godot --headless --editor --path <새 폴더> --quit`로 처음 열었습니다. **종료 코드 0, Script/Engine 오류 0, 경고 0**을 확인했습니다. UI 표시 단위 수정 뒤 Workflow 41개와 UI limits 19개도 다시 통과했습니다. 이력 목록의 반복 세션 복사를 제거한 마지막 UI 수정 뒤 Workflow 41개와 전체 UI 82개를 다시 통과했습니다. 문서 캡처는 JPEG 원본 바이트를 유지하며 `docs/.gdignore`로 문서 폴더를 엔진 리소스 임포트에서 제외했습니다.

## 실제 Godot GUI 확인

| 동작 | 관찰한 결과 |
|---|---|
| Project Manager → Motion Studio | 네이티브 EditorPlugin 메인 화면과 Motion 독 표시 |
| 작업 영역 확장 | 1364×1024 전체 편집 영역에서 자산·프리뷰·Inspector·타임라인 표시 |
| 개별 키 적용 | Walk_Fwd / UpperLeg_L / rotation.x / 15f를 20°로 변경, c001/r1 |
| 이전 포즈·Zoom | 부모 포즈를 겹쳐 표시하고 140% 확대. authoring revision 유지 |
| Undo → Redo | c000/r2에서 원래 값, c001/r3에서 20° 복원. 버튼 상태 정상 |
| Network Speed 미리보기 | 3.4에서 Walk 68% / Run 32% 혼합과 실제 포즈. 기록 전에는 revision 유지 |
| 제어 값 기록 | speed 3.4를 c002/r4에 기록 |
| 그래프 Bake | 새 Network_Bake 에셋, 17본·153 scalar tracks·트랙당 61키. c003/r5 |
| FBX Export → Import Preflight | 실제 442,608 B ASCII FBX를 다시 읽어 17본·30 FPS·60프레임·15개 변화 채널·915키 확인 |
| 검증한 클립 적용 | GUI_Graph_Baked가 7번째 개별 에셋으로 추가, c004/r6 |
| 재가져온 클립의 FBX Export | 실제 61,398 B 파일 생성. 파일명·크기·SHA-256·출처 receipt 표시 |
| Graph Scene | 실제 126,451 B .tscn 생성. 파생 클립·Output 노드·문서 해시·파일 receipt 표시 |
| 이벤트 구간 드래그 | Push를 48–60f에서 58–70f로 이동. 한 commit c005/r7 |
| Agent 변경안 검사 | set_parameters와 set_event_range의 실제 before/after를 표시. revision r7 유지, 브리지 OFF |
| 중간 단계 Review | c001의 0° → 20° 키 변경과 부모 ghost 표시. 현재 c005를 유지하고 읽기 전용으로 검토 |
| 결과 창 | 세션 열기·FBX 출력·Graph Scene 창을 680×520으로 표시. 긴 경로로 화면 밖에 커지던 현상 수정 |

GUI 검수용 파일은 검수 작업공간에 생성한 결과입니다. ZIP에는 재현 가능한 `samples/generated/` 출력과 해당 manifest, 그리고 `samples/recorded/`에 이 GUI 세션과 대응 출력 3개를 포함합니다. 파일 크기와 해시는 선택 클립·설정에 따라 달라지므로 자신의 결과는 receipt를 기준으로 확인합니다.

실제 GUI 세션도 별도로 `Journal.load_session()`으로 복원해 6 commits·1 branch·review c001·live c005·revision 7과 17본 그래프 평가를 확인했습니다. 출력 3개의 크기·SHA-256이 세션 receipt와 일치하며, [기계 판독 결과](../samples/recorded/validation.json)를 포함합니다.

## 실제 화면

- [Animation Assets](screenshots/01_animation_assets.jpg)
- [Motion Network](screenshots/02_motion_network.jpg)
- [Agent Review](screenshots/03_agent_review.jpg)
- [Agent & MCP](screenshots/04_agent_mcp.jpg)
- [FBX Preflight](screenshots/05_fbx_preflight.jpg)
- [FBX Export receipt](screenshots/06_fbx_export_receipt.jpg)
- [Events & Physics](screenshots/07_events.jpg)
- [Graph Scene receipt](screenshots/08_graph_scene.jpg)
- [Graph Bake → 개별 에셋](screenshots/09_graph_baked_asset.jpg)

캡처는 같은 검수 세션의 서로 다른 시점을 보여 줍니다. c001은 키 변경, c002는 제어 값 기록, c003은 Graph Bake, c004는 FBX 재가져오기, c005는 이벤트 구간 이동입니다. 작업 경로는 검수 환경의 예시이며 자신의 프로젝트 경로를 사용합니다.

## 이력 목록 갱신 개선

이력 행마다 전체 세션 snapshot을 복사하던 경로를 제거하고, 같은 UI 갱신에서 이미 읽은 view를 재사용했습니다. 6개 commit·17본·60프레임 Bake·9,333 scalar keys의 같은 headless fixture에서 목록 재구성 3회 평균은 1,316ms에서 0.056ms로 줄었습니다. 전체 refresh는 첫 실행 2,612→972ms, 이후 실행 2,101→800ms였습니다. 전체 refresh 수치는 각 1회 측정이며 운영체제 GUI 완료 시간이나 일반적인 성능 보증으로 해석하지 않습니다.

## 수치·데이터 보존 검사

기본 5클립의 `.tscn`과 별도 `.tres`를 실제 AnimationPlayer로 각각 **5,865개 본·프레임 포즈** 비교했습니다. 그래프 샘플은 각 저장 경로에서 **17본 × 61프레임 = 1,037개 포즈**를 원본 평가 결과와 비교했습니다. 정확한 최대 오차·SHA-256·설정은 [기본 manifest](../samples/generated/native_sample_manifest.json)와 [그래프 manifest](../samples/generated/graph_sample_manifest.json)에 있습니다.

인라인 명령은 **65,536자**, Raw diff는 **49,152자**까지 표시합니다. 전체 Journal·MCP·세션은 이 표시 한도로 자르지 않습니다. 선택 단계의 전체 명령 배열을 저장하는 검사는 파일이 기대한 full-precision JSON과 바이트 단위로 일치하는지 확인합니다. 숫자 재파싱에서는 Godot JSON 파서의 이진 부동소수점 반올림을 고려해 1e-12 상대 허용 오차를 적용했고, 관찰한 최대 절대 오차는 약 1e-14였습니다.

## 검증의 범위

Godot native 입출력과 자체 샘플에서 검증했습니다. Roblox·Unreal·외부 DCC에 실제 import한 호환성 결과, 모든 FBX 기능, Windows/macOS 실행 결과는 포함하지 않습니다. 물리·능동 ragdoll·IK solver·리타게팅·AnimationTree 자동 컴파일·외부 LLM 연결은 현재 패키지의 실행 기능이 아닙니다.

Graph Scene은 **현재 파라미터를 고정해 프레임별로 Bake한 AnimationPlayer 씬**입니다. 이벤트·물리 설정은 저작 데이터이며 동적 물리 시뮬레이션을 실행하지 않습니다. 대량의 키를 가진 FBX 가져오기·출력과 Graph Scene 검증은 동기 작업이므로 처리 중 에디터 응답이 지연될 수 있습니다. 처리 시간·프레임레이트에 대한 성능 보증은 포함하지 않습니다.

포즈 비교와 입력 한계는 [FBX_PIPELINE.md](FBX_PIPELINE.md), 이력 계약은 [CORE_VALIDATION.md](CORE_VALIDATION.md), 그래프 동작은 [GRAPH_RUNTIME.md](GRAPH_RUNTIME.md), 전송·도구 검사는 [MCP.md](MCP.md)를 확인하세요.

## 오프라인 안내 문서 검사

`docs/index.html`의 로컬 링크·이미지·SVG 참조, 중복 ID, ARIA 탭 연결, inline JavaScript 구문을 검사했습니다. 외부 CSS/JS/CDN 의존성은 없습니다. 실제 브라우저 렌더와 탭/확대 조작 검수는 완료하지 못했습니다. 연결된 브라우저의 보안 정책이 로컬 `file://` 열기를 허용하지 않아 중단했습니다. 위 Godot 네이티브 화면·마우스·FBX 검사 결과와 구분합니다.
