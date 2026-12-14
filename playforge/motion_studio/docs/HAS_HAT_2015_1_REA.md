# Havok Animation Studio (HAS) & Havok Animation Tool (HAT) 2015.1 REA 역공학 분석 및 MotionStudio 1:1 패리티 설계서

> **분석 기준 버전**: Havok Animation Studio (Behavior) 2015.1.0-r1 / Havok Animation Tool `v2015.1.0.1` (`HavokAnimationTool_2015-1-0_20151205-220052`)
> **적용 대상**: `playforge/motion_studio/` (Godot 4.8-stable 확장, 엔진 코어 무수정)

---

## 1. 1차 근거 자료 (Primary Evidence)

모든 조작·단축키·레이아웃·상태머신·타임라인·뷰어·연동 명세는 추측 없이 아래 3종의 2015.1 공식 1차 자료에서 직접 역공학 추출하였다.

| 구분 | 원본 경로 | 추출 항목 |
|---|---|---|
| 공식 2015.1 매뉴얼 PDF | `D:\SDK\hk2015_1_0\Docs_AnimationStudio\hk2015_1_0_r1\Docs\Havok_2015-1-0_AnimationStudio_Manual.pdf` (256p, 145 TOC) | State Machines (p.11, p.36–47), Transition Effects & Conditions (p.43–45), Ragdolls & Transitions (p.58–59), Script in HAT (p.96–97), Remote Debugging (p.130–133), Internal State Save/Restore (p.141–142) |
| 설치된 HAT 2015.1 바이너리·레이아웃 | `C:\Program Files (x86)\Havok\Havok Animation Tool 2015.1.0.0-r1\` | `AnimationTool.exe` (`v2015.1.0.1`), `BehaviorEditor.dll`, `FlowView.dll`, `Timeline.dll`, `Render.dll`, `RemoteDebug.dll`, `VisualDebuggerClient.dll`, `Commands.dll` (195 커맨드 리플렉션), `Resources\Layouts\Layout - *.xml` (6종) |
| HAT 2015.1 공식 C#/WPF/WinForms 소스 | `D:\SDK\hk2015_1_0\HAT_Source\hk2015_1_0_r1\Tools\HavokBehaviorTool\Source\` | `hkAnimationTool.xaml(.cs)`, `hkKeyboardShortcutList.Designer.cs`, `hkBehaviorEditorKbd.cs`, `hkBehaviorEditorMouse.cs`, `hkBehaviorEditorToolbar.cs`, `hkFlowViewKbd.cs`, `hkFlowViewMouse.cs`, `hkAssetViewerKbd.cs`, `hkOrbitCamera.cs`, `hkTimeline.xaml(.cs)`, `hkTimelineCanvas.cs`, `hkPanZoomCanvas.cs`, `hkClipTimeline.cs`, `hkPlaybackControl.cs`, `hkVdbPlaybackHandler.cs`, `hkVdbCameraHandler.cs`, `hkVdbConnectionHandler.cs`, `ConnectDialog.cs`, `hkActiveNodeList.xaml.cs`, `hkInternalStatePanel.cs`, `hkReviewList.xaml.cs` |

---

## 2. 워크스페이스 구조 및 6대 레이아웃 프리셋

설치된 HAT `Resources\Layouts\Layout - *.xml` 6종을 전수 분석한 결과, HAT은 **18개 도킹 패널**을 아래 6개 프리셋으로 배치한다.

| 레이아웃 프리셋 | 왼쪽 도크 | 중앙 상단 | 중앙 하단 | 오른쪽 도크 |
|---|---|---|---|---|
| **Default** | Characters · Assets · Version Control | 3D Viewport + Playback Control (탭) | Timeline · Output · Find Results · Rebuild Errors · Reviews | Behavior Editor (Graph/Flow) · Variables · Events · Active Nodes · Node Internal State |
| **Graph Editing** | Characters · Assets | Behavior Editor (Graph/Flow 최대화) | Scratchpad · Reviews · Find Results · Rebuild Errors | 3D Viewport (소형) · Variables · Events |
| **Debug** | Characters · Script Debugger | 3D Viewport + Playback Control (분할) | Timeline · Node Internal State · Output · Rebuild Errors | Active Nodes · Behavior Editor · Events · Variables |
| **Movie** | Characters | 3D Viewport + Playback Control | Timeline (확장, 클립 흐름·이벤트 집중) | Active Nodes · Node Internal State · Behavior Editor |
| **Scripting** | Characters · Script Debugger | Behavior Editor / Script Inspector | Output · Rebuild Errors · Timeline | Variables · Events · Node Internal State |
| **Legacy** | Characters · Assets | Behavior Editor · 3D Viewport (병렬) | Scratchpad · Output · Timeline | Variables · Events · Active Nodes |

---

## 3. 영역별 역공학 분석 결과

### 3.1 상태머신 / 비헤이비어 편집기 (`GraphView` · `FlowView` · `Scratchpad`)
- **근거**: `hkBehaviorEditorKbd.cs`, `hkBehaviorEditorMouse.cs`, `hkBehaviorEditorToolbar.cs`, `hkFlowViewKbd.cs`, `hkFlowViewMouse.cs`, Manual p.36–47.
- **이중 뷰 모드**:
  - **Graph View (`G`)**: 상태머신 내부의 상태(State) 노드와 방향성 전이(Transition / Wildcard `*`) 화살표 편집 뷰.
  - **Flow View (`F` / `Shift+F`)**: 루트 또는 선택 노드를 기점으로 `StateMachine → State → Blend/Layer/Modifier → Clip` 계층 포즈 흐름을 좌→우 트리로 시각화하고 펼치기/접기(`+/-`), 연결·해제, 색상 스와치 하이라이트 제공.
- **툴바 (`hkBehaviorEditorToolbar.cs`)**: `Parent` (상위 SM 이동), `Zoom Extents` (`Shift+Z`), `Zoom Selected` (`Ctrl+Shift+Z`), `Graph View (G)` / `Flow View (F)` 전환, `Organize` (자동 레이아웃 정렬), `Create` 팔레트(빈 상태·클립 상태·블렌드 상태·레이어 상태·전이), `Options`.
- **핵심 조작**:
  - `Ctrl+RMB` (빈 캔버스): 커서 위치에 즉시 빈 상태 생성.
  - `Shift+LMB` (상태 또는 전이): 시뮬레이션 중 해당 전이/상태로 진입하는 **이벤트를 실시간 발화(`hkEvent.Raise`)**. 상태 클릭 시 현재 활성 상태에서 해당 상태로 들어가는 전이(또는 Wildcard 전이)를 자동 탐색해 이벤트를 발화.
  - `LMB` 상태 경계 드래그: 새 전이 생성 (`CreateT`) / 전이 양끝 드래그: 전이 재연결 (`DragT1`/`DragT2`).
  - `LMB` 빈 공간 드래그: 다중 선택 마키 라쏘(`Ctrl`: XOR 토글, `Shift`: 추가, `Alt+Shift`: 제외).
  - `MMB` 드래그 (또는 `LMB+RMB`): 캔버스 패닝.
  - `RMB` 드래그(>8px) 또는 `Wheel`: 포인터 기준 줌. `Alt+RMB`: 전체 보기(`ZoomExtentsAll`).
  - `Double-Click` 상태: 하위 Generator(Clip/Blend/Sub-SM) 드릴다운 및 `Scratchpad`(속성 편집기) 포커스. `Ctrl+Double-Click`: Scratchpad 즉시 오픈. `Double-Click` 전이: Transition Effect 선택(`Shift+Double-Click`: 전이 Event 선택).
  - `XButton1` (마우스 뒤로): 상위 상태머신 이동.
  - **실시간 활성 하이라이트**: 시뮬레이션 또는 Movie 스크럽 중 현재 활성 상태와 직전 승자 전이를 캔버스에서 실시간 글로우 강조.

### 3.2 연동 / 리모트 디버깅 (`ConnectDialog` · `hkVdbConnectionHandler`)
- **근거**: `ConnectDialog.cs`, `hkVdbConnectionHandler.cs`, Manual p.130–133.
- **3가지 연결 모드**:
  1. **Local Connection**: 툴 내장 로컬 시뮬레이션(MotionStudio 내부 3D 뷰포트 캐릭터).
  2. **Remote Connection (`Network > Connect...`, `Shift+N`)**: Host/IP + Port(MotionStudio MCP/VDB 기본 `127.0.0.1:17643`)로 실행 중인 게임/외부 프로세스에 TCP 연결, 원격 캐릭터 목록 조회, `Enable Debug` 체크로 실시간 상태·변수·이벤트 동기화.
  3. **File Connection (Movie `.mst`)**: 녹화된 테이크/무비 파일(`.mst`)을 로드해 오프라인 프레임 단위 타임라인·포즈·내부상태 분석.

### 3.3 3D 뷰어 카메라 및 디버그 오버레이 (`hkOrbitCamera` · `hkVdbCameraHandler`)
- **근거**: `hkOrbitCamera.cs`, `hkVdbCameraHandler.cs`, Manual p.133.
- **정확한 HAT 카메라 조작**:
  - `LMB Drag`: 궤도 회전 (`Orbit`, `-0.005 rad/px`)
  - `MMB Drag`: 수평/수직 평행이동 (`Pan`, `0.005`)
  - `RMB Drag`: 줌/돌리 (`Dolly`, `0.005`)
  - `Mouse Wheel`: 줌/돌리 (`0.001 * delta`)
  - `W` / `S`: 카메라 전진 / 후진 (돌리)
  - `A` / `D`: 카메라 좌 / 우 패닝
  - `Q` / `Z`: 카메라 상 / 하 패닝
  - `T`: **카메라 트래킹 토글** (`Orbit` ↔ 직전 Tracking 카메라)
  - `Y`: **현재 캐릭터 AABB 전체 맞춤** (`ZoomToAabb` / `Zoom Extents Current Character`)
- **6종 카메라 모드** (`hkVdbCameraHandler.cs`): `Orbit`, `Tracking`, `Bone Tracking`, `Bone Locking`, `Input Control`(캐릭터 WASD 입력 모드), `Freeze`.
  - *MotionStudio 충돌 방지 설계*: 플레이/시뮬레이션 중 `Input Control` 모드(기본 플레이)에서는 캐릭터 `WASD/Space` 입력을 유지하고(기존 75-step `RallyPlayer.json` 리플레이 100% 호환), `Viewport Camera` 모드(또는 편집/무비/일시정지 상태)에서 `W/A/S/D/Q/Z` 자유 카메라와 `LMB/MMB/RMB/Wheel` HAT 오빗·팬·돌리를 완벽 수행.
- **7종 뷰포트 디버그 오버레이**:
  - `DisplayMesh` (캐릭터 스킨 메시 표시)
  - `RenderSkeleton` (3D 스켈레톤 본 라인/관절 오버레이)
  - `BoneNames` (주요 본 3D→2D 투영 라벨)
  - `LocalFrames` (본별 XYZ 로컬 좌표축 트라이포드)
  - `DisplayExtractedMotion` (루트 모션 궤적 트레일)
  - `WorldFromModelTripod` (캐릭터 루트 월드 변환 XYZ 축)
  - `CharacterBoundingBox` (캐릭터 AABB 와이어프레임 박스)

### 3.4 애니메이션 클립 흐름 타임라인 & 재생/레코드 UI (`hkTimeline` · `hkPlaybackControl` · `hkVdbPlaybackHandler`)
- **근거**: `hkTimeline.xaml(.cs)`, `hkTimelineCanvas.cs`, `hkPanZoomCanvas.cs`, `hkClipTimeline.cs`, `hkPlaybackControl.cs`, `hkVdbPlaybackHandler.cs`.
- **9상태 재생/레코드 상태머신 (`hkVdbPlaybackHandler.State`)**:
  `Disabled` · `SimulationReady` · `SimulationPlaying` · `SimulationPaused` · `SimulationPausedWithScriptBreakpoint` · `SimulationStoppedWithScriptError` · `Recording` · `MoviePlaying` · `MoviePaused` · `RemoteConnection`.
- **HAT 핵심 레코드→무비 자동 전환 워크플로우**:
  1. `Space`: 시뮬레이션 시작/일시정지 (Movie 로드 상태면 Movie 재생/일시정지, `Always Record`가 켜져 있으면 시뮬레이션과 동시에 자동 녹화 시작).
  2. `Ctrl+Space`: 루트 상태머신으로 리셋 후 시뮬레이션 시작/중지 (`Simulate from Root`).
  3. `Shift+Space`: **Toggle Movie State** — `Live/Ready → Recording 시작` → `Recording 중지 & 즉시 Movie(Paused) 모드 진입` → `Movie 언로드 & Live 복귀`.
  4. `[` / `]`: 이전 프레임 / 다음 프레임 1틱 스텝.
  5. `Ctrl+[` / `Ctrl+]`: 첫 프레임 / 마지막 프레임 이동.
  6. **재생 배속(Playback Speed)** (`0.1x`, `0.25x`, `0.5x`, `1.0x`, `1.5x`, `2.0x`), **루프(Loop)**, **Always Record**, **Save Movie (`.mst`)**, **Load Movie (`.mst`)**.
- **클립 흐름 타임라인 캔버스 (`hkTimelineCanvas.cs` & `hkPanZoomCanvas.cs`)**:
  - 상단 고정 트랙: **`User Raised Events`** (`#B0BAC4` 배경 + 이벤트 마커 점 + 라벨).
  - 수평 노드-활성 구간 바 (정확한 HAT 공식 HEX 색상):
    - `Clip`: `#AECAE9`
    - `Blend / Layer`: `#5FABE5`
    - `State Machine`: `#C0EDC2`
    - `Modifier / Modifier Generator`: `#EEC18F`
    - `Transition`: `#F0F0F0`
    - `Behavior File Reference`: `#4BD7AF`
    - `Generator / Script`: `#F0F078`
  - **9종 노드 타입 필터 체크박스**: `Script`, `Clip`, `Blend/Layer`, `Transition`, `State Machine`, `Generator`, `Modifier`, `Modifier Generator`, `Behavior File Reference` + `Track Vertical Extents` + `Zoom Extents`.
  - **노란색 현재 프레임 커서**: 기본 `#FDE578`, 드래그 시 `#FDE500`.
  - **타임라인 마우스 조작**: `LMB` 클릭/드래그 = 프레임 스크럽(자동 일시정지 + 3D 포즈/Active Nodes/Internal State/Graph 하이라이트 동기화), `MMB` 드래그 = X/Y 패닝, `RMB` 드래그 = 앵커 기준 X/Y 줌, `Wheel` = 마우스 X 기준 줌.
  - **호버 툴팁**: 노드 바 (`Name / Type / Start Frame / End Frame / Duration`), 이벤트 마커 (`Event / Frame`).

### 3.5 실시간 검사·제어 도크 (`Active Nodes` · `Node Internal State` · `Events` · `Variables` · `Reviews`)
- **Active Nodes (`hkActiveNodeList.xaml.cs`)**: 현재 프레임/틱에서 활성화된 `StateMachine → State → Blend/Layer → Clip → Modifier` 계층과 가중치를 HAT 타입 색상 뱃지로 표시. 클릭 시 선택, 더블클릭 시 Graph/Scratchpad 포커스.
- **Node Internal State (`hkInternalStatePanel.cs`, Manual p.141)**: 활성 상태, 로컬 시간/진행률, 클립 길이, 블렌드 가중치, 전이 조건 평가(승자/후순위/실패), 접지 센서, 속도/위치/회전, 플래그 스냅샷을 읽기 전용 키-값 트리로 실시간 표시(Movie 스크럽 시 해당 프레임 상태로 즉시 동기화).
- **Events (`Shift+E`)**: 그래프의 모든 이벤트 전이 목록 + 원클릭 `Raise` 발화 버튼(발화 즉시 시뮬레이션에 전달되고 타임라인 `User Raised Events` 트랙에 기록).
- **Variables (`Shift+V`)**: 그래프 변수 목록, 편집 모드 초기값 수정 및 시뮬레이션 중 실시간 토글(`set_flag`).
- **Reviews (`hkReviewList.xaml.cs`)**: 노드/단계 설명에서 `#태그`(예: `#todo`, `#bug`, `#blend`, `#polish`)를 자동 파싱해 카테고리 필터·클릭 점프 지원.
- **Rebuild (`Ctrl+E`) & Find (`Ctrl+F`)**: 그래프 유효성 검사(도달 불가 상태, 미바인딩 클립, 본 매핑 오류, 시작 상태 누락 → `Rebuild Errors` 패널) 및 상태/전이/변수/이벤트 통합 검색(`Find Results` 패널).

---

## 4. HAT 2015.1 ↔ MotionStudio 1:1 단축키·마우스 조작 매트릭스

| 분류 | 단축키 / 마우스 | HAT 2015.1 공식 기능 (`hkKeyboardShortcutList` / 소스) | MotionStudio 구현 모듈 |
|---|---|---|---|
| **Global / File** | `F1` | User Guide / Keyboard Shortcuts Reference | `HatShortcuts` (`F1` 단축키 참조 다이얼로그) |
| **Global / File** | `Ctrl+N` / `Ctrl+O` / `Ctrl+S` | New / Open / Save Modified | `map_studio.gd` (`new` / `load_history` / `save_history`) |
| **Global / Edit** | `Ctrl+Z` / `Ctrl+Y` | Undo / Redo | `map_studio.gd` (`undo` / `redo`) |
| **Global / Edit** | `Ctrl+E` | Rebuild All Graphs (유효성 검증·리빌드) | `map_studio.gd` + `HatInspectorDocks` |
| **Global / Edit** | `Ctrl+F` | Find / Select (통합 검색 포커스) | `HatInspectorDocks` Find 다이얼로그/도크 |
| **Global / Edit** | `Shift+N` | Network > Connect... (Local/Remote/File 연동) | `HatInspectorDocks` Connect 다이얼로그 |
| **Global / Edit** | `F2` / `R` | Rename Selected / Auto-Rename | `graph_panel.gd` (상태/트리 이름 변경·자동 명명) |
| **Global / Edit** | `Delete` / `Shift+Delete` | Remove This Use / Delete | `graph_panel.gd` (선택 상태/전이 삭제) |
| **Global / Nav** | `X` / `C` / `V` | Select Back / Select Parent / Select Forward | `map_studio.gd` 선택 히스토리 스택 |
| **Global / Nav** | `Shift+E` / `Shift+V` / `Shift+C` | Select First Event / Variable / Character | `HatInspectorDocks` 탭 포커스 |
| **Playback/Record** | `Space` | Simulate/Pause (또는 Movie Play/Pause, Always Record 시 녹화) | `HatTimelinePanel` + `map_studio.gd` |
| **Playback/Record** | `Ctrl+Space` | Reset to Root & Simulate/Stop | `HatTimelinePanel` + `map_studio.gd` |
| **Playback/Record** | `Shift+Space` | Record Start → Stop & Load Movie → Unload Movie | `HatTimelinePanel` + `take.gd` |
| **Playback/Record** | `[` / `]` | Previous Frame / Next Frame | `HatTimelinePanel` |
| **Playback/Record** | `Ctrl+[` / `Ctrl+]` | First Frame / Last Frame | `HatTimelinePanel` |
| **3D Viewer** | `LMB` / `MMB` / `RMB` / `Wheel` | Orbit (`-0.005`) / Pan (`0.005`) / Dolly (`0.005`) / Wheel Dolly | `HatViewportCamera` |
| **3D Viewer** | `W` `S` / `A` `D` / `Q` `Z` | Camera Forward/Back / Pan Left/Right / Pan Up/Down | `HatViewportCamera` (Viewport Camera 모드) |
| **3D Viewer** | `T` / `Y` | Toggle Camera Tracking / Zoom Extents Character AABB | `HatViewportCamera` |
| **Graph / Flow** | `G` / `F` / `Shift+F` | Show Graph View / Show Flow View / Make Selected Flow Root | `graph_panel.gd` |
| **Graph / Flow** | `Ctrl+A` / `Shift+A` / `Ctrl+Shift+A` | Select All / Select All States / Select All Transitions | `graph_panel.gd` |
| **Graph / Flow** | `Shift+Z` / `Ctrl+Shift+Z` | Zoom Extents All / Zoom Extents Selected | `graph_panel.gd` |
| **Graph / Flow** | `Ctrl+RMB` / `Alt+RMB` | Add Empty State at Cursor / Zoom Extents All | `graph_panel.gd` |
| **Graph / Flow** | `Shift+LMB` (State/Transition) | Live Raise Event (실시간 이벤트 발화) | `graph_panel.gd` → `studio.perform("event", ...)` |
| **Graph / Flow** | `Double-Click` / `Ctrl+DblClick` | Drill down Generator / Focus Scratchpad | `graph_panel.gd` |
| **Graph / Flow** | `MMB` Drag / `RMB` Drag / `Wheel` | Pan / Zoom / Wheel Zoom | `graph_panel.gd` |
| **Asset Tree** | `0`–`9` / `` ` `` / `F3` | Expand Hierarchy Depth 0–9 / Collapse / Re-Sort | `map_studio.gd` (`tree`) |
| **Timeline** | `LMB` / `MMB` / `RMB` / `Wheel` | Scrub Frame Cursor / Pan XY / Zoom XY / Wheel Zoom X | `HatTimelinePanel` |

---

## 5. 변경 범위 분류 (엔진 리팩토링 4분류 기준)

| 구분 | 파일 / 클래스 | 역할 |
|---|---|---|
| **`[엔진 수정]`** | **없음 (0건)** | Godot 엔진 코어(`core/`, `scene/`, `servers/`, `modules/`) 무수정 |
| **`[엔진 추가]`** | **없음 (0건)** | Godot 엔진 코어 신규 파일·클래스 없음 |
| **`[확장 추가]`** | `playforge/motion_studio/docs/HAS_HAT_2015_1_REA.md` | 본 2015.1 REA 역공학 분석 및 패리티 명세서 |
| **`[확장 추가]`** | `playforge/motion_studio/addons/motion_studio/hat_shortcuts.gd` (`HatShortcuts`) | HAT 2015.1 단축키 정본 테이블 및 `F1` Keyboard Shortcuts 참조 다이얼로그 |
| **`[확장 추가]`** | `playforge/motion_studio/addons/motion_studio/hat_viewport_camera.gd` (`HatViewportCamera`) | HAT 3D 뷰어 카메라 6모드(`Orbit`/`Tracking`/`BoneTracking`/`BoneLocking`/`InputControl`/`Freeze`), `LMB/MMB/RMB/Wheel/WASDQZ/T/Y`, 7종 3D 디버그 오버레이 |
| **`[확장 추가]`** | `playforge/motion_studio/addons/motion_studio/hat_timeline_panel.gd` (`HatTimelinePanel`) | HAT `hkTimeline` + `hkPlaybackControl` + `hkTimelineCanvas`(9필터, 공식 HEX 바, `User Raised Events`, 노란 커서, 스크럽·팬·줌, 레코드→무비 자동 전환, `.mst` 저장/로드) |
| **`[확장 추가]`** | `playforge/motion_studio/addons/motion_studio/hat_inspector_docks.gd` (`HatInspectorDocks`) | `Active Nodes`, `Node Internal State`, `Events`, `Variables`, `Reviews` (`#hashtag`), `Output/Rebuild Errors/Find Results`, `ConnectDialog (Shift+N)` |
| **`[확장 추가]`** | `playforge/motion_studio/tests/hat_parity.gd` | HAT 패리티 전 기능·단축키·레이아웃·타임라인·뷰어·연동 자동 회귀 테스트 |
| **`[확장 추가]`** | `playforge/motion_studio/tools/capture_hat_screenshots.gd` | RTX GPU (`opengl3`) 증거 스크린샷 4종 자동 캡처 스크립트 |
| **`[확장 추가]`** | `playforge/motion_studio/runtime/pie_live_link.gd` (`PieLiveLink`) | PIE 멀티 인스턴스 TCP NDJSON Live Link 서버 (동적 포트 `17650..17669`, `user://motion_studio_live/session_<pid>.json` 자동 탐색, N개 모션 스튜디오 동시 구독·30Hz 포즈/텔레메트리 브로드캐스트·실시간 이벤트/변수/스냅샷 원격 제어) |
| **`[확장 추가]`** | `playforge/motion_studio/addons/motion_studio/hat_live_link_client.gd` (`HatLiveLinkClient`) | MotionStudio 인스턴스별 독립 TCP Live Link 클라이언트 및 PIE 세션 자동 탐색(`discover_pie_sessions`) |
| **`[확장 추가]`** | `playforge/motion_studio/tests/has_pie_live_link.gd` | HAS 2015.1 런타임 패리티 + 듀얼 PIE 인스턴스 × 듀얼 MotionStudio 동시 TCP 실시간 연동 자동 회귀 테스트 |
| **`[확장 추가]`** | `playforge/motion_studio/tools/capture_pie_live_screenshots.gd` | RTX GPU (`opengl3`) 듀얼 MotionStudio 동시 PIE 연동 및 HAS 확장 UI 증거 스크린샷 3종 자동 캡처 스크립트 |
| **`[확장 수정]`** | `playforge/motion_studio/runtime/motion_graph.gd` | HAS 2015.1 타입 변수(`bool`/`int`/`float`), 수치 비교 조건(`var_eq`/`var_neq`/`var_gt`/`var_gte`/`var_lt`/`var_lte`), 와일드카드(`*`) 우선순위 타이브레이크, `disabled`/`delay_state_change`/`uninterruptible`/`abut_end`/`allow_self`/`self_mode`/`trigger_enter`/`trigger_exit`/`event_name`+`when` 결합, `sm_config`/`set_var`/`state_notify`/`triggers` 연산 추가 |
| **`[확장 수정]`** | `playforge/motion_studio/runtime/character_controller.gd` | HAS 런타임 실행기 확장(`start_mode` `default`/`sync`/`random`, 상태 진입/종료 알림 `enter_event`/`exit_event`, 사이클릭/비사이클릭 클립 트리거, `FLAG_DELAY_STATE_CHANGE`·`uninterruptible`·`abut_end`·`allow_self`/`self_mode`, 이전 상태 복귀 `return_prev_event`, 랜덤 전이 `random_trans_event`, 내부 상태 `get_internal_state`/`restore_internal_state`, `PieLiveLink` 자동 등록) |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_studio/map_builder.gd` | `edit_graph` 내 `"set_var"` 연산 지원 |
| **`[확장 수정]`** | `playforge/motion_studio/examples/tennis/player.gd` | Rally On 플레이어(`RallyPlayer_YOU`/`RallyPlayer_CPU`)의 `PieLiveLink` 자동 등록 및 실시간 이벤트 수신 연결 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_studio/graph_panel.gd` | 도킹/플로팅 이중 모드, `Graph View (G)` + `Flow View (F)` + `Organize`, HAT 툴바·단축키·마우스 제스처, HAS 전이 플래그·트리거 인터벌·수치 변수 조건 스크래치패드, `트리거·알림` 다이얼로그, `Shift+LMB` PIE 실시간 이벤트 라우팅 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_studio/hat_timeline_panel.gd` | `ingest_live_frame` 실시간 PIE 스트림 수신, PIE 라이브 `Shift+Space` 녹화 → 자동 Movie 스크럽 전환, `REMOTE_CONNECTION` 상태 동기화 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_studio/hat_inspector_docks.gd` | `Variables` 도크 `bool`/`int`/`float` 추가 및 로컬·PIE 실시간 편집, `Events` 도크 커스텀 이벤트 발송 및 PIE 라우팅, `Node Internal State` Snapshot/Restore, `ConnectDialog (Shift+N)` PIE Live Instances 자동 탐색·연결 테이블 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_studio/map_studio.gd` | HAT 상단 메뉴바·6대 레이아웃·통합 단축키, `HatLiveLinkClient` 연동, 상단 PIE 인스턴스 선택 드롭다운·`+ Studio` 멀티 창 생성·`PIE LIVE` 배지, 실시간 3D 포즈 미러링·그래프/타임라인/인스펙터 실시간 동기화 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_history/plugin.gd` | Godot 에디터 `"MotionStudio · 새 멀티 인스턴스 탭 추가"` 메뉴 및 멀티 인스턴스 탭 동시 오픈 지원 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_history/motion_tab.gd` | 독립 `layout_key` 기반 다중 MotionStudio 탭 생성 및 `"+ 새 스튜디오 탭 (멀티 인스턴스)"` 버튼 추가 |
| **`[확장 수정]`** | `playforge/motion_studio/addons/motion_studio/take.gd` | 프레임별 `event`, `weights`, `travel`, `active_nodes` 메타데이터 선택 기록(기존 `.mst` v1 포맷 검증과 100% 하위 호환) |
| **`[확장 수정]`** | `playforge/tests/run.py` | `motion_studio_hat_parity`, `motion_studio_has_pie_live_link` 스위트 등록 |

---

## 6. HAS 2015.1 런타임 패리티 및 PIE 멀티 인스턴스 · 멀티 모션 스튜디오 실시간 연동

### 6.1 HAS 2015.1 런타임 기능 패리티 매트릭스

| HAS 2015.1 개념 (Manual 참조) | MotionStudio 구현 (`motion_graph.gd` / `character_controller.gd`) | UI 편집 경로 |
|---|---|---|
| **Typed Behavior Variables** (`hkbVariableValueSet`: `bool`/`int32`/`real`) | `variables[id]` + `type` (`bool`/`int`/`float`) + `var_eq`/`var_neq`/`var_gt`/`var_gte`/`var_lt`/`var_lte` + `set_variable()` 실시간 편집 | `Variables` 도크 (`+ bool/int/float`, 체크박스/스핀박스 실시간 송신) |
| **Start State Modes** (`START_STATE_MODE_DEFAULT`/`SYNC`/`RANDOM`) | `graph.start_mode` + `graph.sync_var` + `_choose_start_state()` | 그래프 툴바 `트리거·알림` 다이얼로그 |
| **Wildcard (`*`) Tie-Break Priority** (Manual p.38) | 동일 우선순위 시 명시적 상태-대-상태 전이가 `*` 와일드카드 전이보다 항상 우선 (`from != "*"` 타이브레이크) | `Graph View` / `Scratchpad` |
| **Transition Flags** (`FLAG_DISABLED`, `FLAG_DELAY_STATE_CHANGE`, `FLAG_UNINTERRUPTIBLE_WHILE_PLAYING`, `FLAG_ABUT_AT_END_OF_FROM_GENERATOR`) | `disabled`, `delay_state_change`, `uninterruptible`, `abut_end` 런타임 틱 평가 및 지연 상태 커밋 | `Scratchpad` HAS 체크박스 4종 |
| **Self-Transitions** (`FLAG_ALLOW_SELF_TRANSITION_BY_DEFAULT`, `SELF_TRANSITION_MODE_*`) | `allow_self` + `self_mode` (`continue` / `reset` / `blend`) | `Scratchpad` `Allow Self` + `Self Mode` |
| **Trigger Intervals & Event+Condition Conjunction** (Manual p.39, p.44) | `trigger_enter` / `trigger_exit` (초) + `event_name`과 `when` 조건의 AND 결합 | `Scratchpad` `Interval(s)` + `Event+Cond` |
| **State Enter/Exit Notify Events** (Manual p.47) | `node.enter_event` / `node.exit_event` → 전이 커밋 시 `emitted_events` 발행 | `트리거·알림` 다이얼로그 |
| **Clip Triggers** (`hkbClipGenerator::m_triggers`, Manual p.38) | `node.triggers[]` (`time`, `event`, `relative_to_end`, `acyclic` / cyclic 루프 랩어라운드 감지) | `트리거·알림` 다이얼로그 |
| **Return to Previous State & Random Transition** (Manual p.46) | `graph.return_prev_event` (`previous_state` 복귀), `graph.random_trans_event` | `트리거·알림` 다이얼로그 |
| **Internal State Save/Restore** (Manual p.74) | `get_internal_state()` / `restore_internal_state()` (상태·시간·변수·이전상태·트랜지션·재생 위치 스냅샷/복원) | `Node Internal State` 도크 `Snapshot` / `Restore` |

### 6.2 PIE 멀티 인스턴스 × 멀티 모션 스튜디오 동시 작업 아키텍처

```text
┌────────────────────────────── PIE / Game Process(es) ──────────────────────────────┐
│  PieLiveLink TCP NDJSON Server (동적 포트 17650..17669, 프로세스당 자동 바인딩)      │
│  Session Discovery 광고: user://motion_studio_live/session_<pid>.json (2s 하트비트) │
│                                                                                    │
│  등록 PIE 인스턴스들:                                                               │
│   • Hero_Alpha / RallyPlayer_YOU  (CharacterController / RallyPlayer)              │
│   • Hero_Beta  / RallyPlayer_CPU  (CharacterController / RallyPlayer)              │
│   • ... (다수 PIE 인스턴스 및 다수 실행 프로세스 동시 지원)                           │
└──────────────────────────┬───────────────────────────────┬─────────────────────────┘
                           │ TCP NDJSON (~30Hz pose+state) │ TCP NDJSON (~30Hz pose+state)
                           │ + raise_event / set_variable  │ + raise_event / set_variable
                           │ + snapshot / restore          │ + snapshot / restore
              ┌────────────▼────────────┐     ┌────────────▼────────────┐
              │ MotionStudio #1 (Tab/창) │     │ MotionStudio #2 (Tab/창) │
              │ HatLiveLinkClient #1    │     │ HatLiveLinkClient #2    │
              │ 구독: Hero_Alpha        │     │ 구독: Hero_Beta (또는 공용)│
              │ • 실시간 3D 포즈 미러링  │     │ • 실시간 3D 포즈 미러링  │
              │ • 실시간 그래프 하이라이트│     │ • 실시간 그래프 하이라이트│
              │ • Events / Shift+LMB    │     │ • Events / Shift+LMB    │
              │ • Variables 실시간 변경  │     │ • Variables 실시간 변경  │
              │ • PIE 타임라인 녹화→무비 │     │ • PIE 타임라인 녹화→무비 │
              └─────────────────────────┘     └─────────────────────────┘
```

- **동시 실행 방식**:
  1. **Godot 에디터 내**: `프로젝트 > 도구 > MotionStudio · 새 멀티 인스턴스 탭 추가` 또는 탭 상단 `+ 새 스튜디오 탭 (멀티 인스턴스)` 버튼으로 독립 `layout_key`와 독립 `HatLiveLinkClient`를 가진 스튜디오 탭을 무제한 추가.
  2. **스탠드얼론 실행**: 상단 툴바의 `+ Studio` 버튼으로 보조 `Window`에 추가 `MotionStudio` 인스턴스를 즉시 생성.
  3. **인스턴스 선택·전환**: 상단 툴바 PIE 드롭다운(`PIE: <인스턴스> @:<포트>`) 또는 `Network > Connect... (Shift+N)` 다이얼로그의 **PIE Live Instances** 탭에서 원하는 PIE 인스턴스를 선택해 실시간 연결·핫스위칭·분리.
  4. **격리 보장**: 각 `MotionStudio`에서 보낸 이벤트(`Events` 도크 / `Shift+LMB`)와 변수 수정(`Variables` 도크 `bool`/`int`/`float`)은 구독 대상 PIE 인스턴스 ID로만 라우팅되어 타 인스턴스에 영향을 주지 않으며, 두 스튜디오가 동일 PIE 인스턴스를 동시에 구독하면 양쪽 모두 실시간 상태 변경을 동시에 관측한다.
