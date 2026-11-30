# PlayForge Motion Studio × Animation Studio 통합 분석 및 구현 계획안

- **작성일**: 2026-11-27
- **브랜치**: `Forge-Refactoring-MotionStudio` (Base: `Forge-Refactoring-AnimationStudio` @ `87681f141ca`, Baseline 배치 커밋: `5876a971c25`)
- **대상 엔진**: Godot `4.7.2` 로컬 포크 (`Forge-Refactoring-engine`, `4.7.2.stable.custom_build.31e7ebb19`) 및 Godot `4.7.2` Web Editor (WASM)
- **분석 대상**:
  - 기존 확장: `playforge/animation_studio/` (`addons/animation_studio/`, C++ GDExtension, 30종 내재화 캐릭터, Hero Lua/AI, 4족 Locomotor, Havok 1:1 비교)
  - 신규 배치 확장: `playforge/motion_studio/` (`PlayForge_Motion_Studio_Godot_Addon_v0_3_0_20261127.zip`, `addons/playforge_motion/`, `tools/mcp_server.py`, 샘플·테스트 148개 파일)

---

## 1. 엔진 영향 범위 및 변경 성격 총괄

본 통합 계획의 전 단계(Phase 0 ~ Phase 5)는 **Godot 4.7.2 공개 확장 API(`EditorPlugin`, `EditorUndoRedoManager`, `SkeletonModifier3D`, `FBXDocument`, `GDExtension`, `TCPServer`)** 위에서 동작하도록 설계하며, **Godot 엔진 코어는 전혀 수정하지 않는다.**

- **`[엔진 수정]`**: **없음 (0건)** — `core/`, `scene/`, `servers/`, `modules/`, `editor/`, `main/` 수정 없음
- **`[엔진 추가]`**: **없음 (0건)** — Godot 엔진 코어 신규 파일·클래스·모듈 추가 없음
- **`[확장 추가]`**: 완료된 베이스라인 `playforge/motion_studio/` (148파일) 및 통합 브리지·컴파일러·통합 테스트 스크립트 (`playforge/animation_studio/addons/animation_studio/motion_bridge/` 등)
- **`[확장 수정]`**: 기존 `playforge/animation_studio/addons/animation_studio/` 플러그인·도크·인스턴스·저널, `playforge/motion_studio/addons/playforge_motion/` 웹/윈도우 호환 보강, `playforge/tests/run.py` 통합 테스트 러너

---

## 2. 현행 두 시스템의 정밀 비교 분석

두 프로젝트는 동일한 설계 계보(`playforge.motion-journal/v1`, NaturalMotion 스타일 저작·검토 흐름)에서 분기했으나, **서로 정확히 상호 보완적인 영역**을 완성해 왔다.

### 2.1 기능·아키텍처 대조표

| 영역 | `playforge/animation_studio/` (기존 확장) | `playforge/motion_studio/` (v0.3.0 신규 배치) | 통합 방향 |
| :--- | :--- | :--- | :--- |
| **에디터 UX 방식** | `_has_main_screen() = false` 표준 Godot 3D 뷰포트 + 상단 5종 오버레이 필 + 3종 도킹 패널 (`AnimStudio · 계층`, `AnimStudio · 상태`, `Animation Flow`) | `_has_main_screen() = true` (`Motion Studio`) 5탭 전담 작업 공간 (`Animation Assets` / `Motion Network` / `Events & Physics` / `Agent Review` / `Agent & MCP`) + 자체 `SubViewport` 스틱 프리뷰 | **듀얼 워크플로 통합**: 3D 씬/AI/군중 제어는 표준 3D 뷰포트+도크 유지, 키프레임/커브/그래프/IK/FBX/MCP 정밀 저작은 통합 `Motion Studio` 워크스페이스에서 선택된 `AnimationStudioInstance`에 실시간 연동 |
| **캐릭터·스킨 자산** | **30종 실제 스킨 캐릭터** (`.glb` + `HeroMotionData` `.res`, 최대 114본 Soldier, Hero 85본, 4족 28본 등, SDK 의존성 0) | 17본 합성 `Forge Biped` 스틱/캡슐 프리뷰 (`default_document.json`, 5클립) | `MotionAssetBridge`로 30종 실제 캐릭터의 `Skeleton3D`/클립을 `MotionModel`에 로드하고, 편집 결과를 실제 GLB 스킨 3D 뷰포트에 즉시 반영 |
| **키프레임·곡선 저작** | 미구현 (클립 재생·시간 스크러빙·16-bit 비교 위주) | **완성**: 본별 TRS 키, Curves/Dope Sheet, 다중 선택(최대 1,024키)·그룹 드래그·복사/붙여넣기·linear/step/cubic+tangent, 부모 포즈 ghost 비교 | `playforge_motion`의 `KeyBatch`·`MotionTimeline`·`MotionModel`을 공용 키 저작 코어로 채택 |
| **FBX & 네이티브 입출력** | 내부 `.glb`/`.res` 로드 전용 (FBX 임포트/익스포트 없음) | **완성**: 실제 `FBXDocument` ASCII/Binary 임포트, ASCII FBX 7.4 익스포트, Root Motion (`preserve`/`in_place`/`extract`), `.tres` `AnimationLibrary` & `.tscn` 익스포트 + receipt 해시 | `MotionIO`·`GraphExport`를 그대로 통합해 30종 로스터 및 신규 캐릭터 FBX 왕복 파이프라인 확보 |
| **포즈 그래프 & IK** | 런타임 `PoseGraph` (`InertialBlender` 5차 다항식, `PingPong`, `EnforcedDuration`, `SynchronizedStart`, `ReturnToPrevious`, 상체 마스크 슬롯) + `PoseGraphModifier` + 지형 `TerrainIK` + 4족 FBIK | 저작/평가 `MotionGraph` (`clip`/`param`/`blend`/`blend2`/`layer`/`ik`/`output` DAG, 불변 `PreparedGraph` 1.36ms) + `AnalyticIK` (Skeleton 공간 2-Bone IK) + Graph Bake | **저작→런타임 컴파일러(`MotionRuntimeCompiler`)** 신설: 저작 DAG/전이를 `PoseGraph` + `PoseGraphModifier` + `TwoBoneIK3D`/지형 IK로 컴파일 |
| **물리·행동 이벤트·AI** | **완성**: `ActiveRagdollJoint`(6DOF+PD 토크), `HeroLuaController`(10종 Lua·90 도킹 라인·파쿠르), `HeroSpatialAnalysis`+`HeroAiPathfinder`+`HeroAiBehaviorDriver`, 4족 `QuadrupedLocomotor` | `Events & Physics`는 저작 메타데이터 전용 (물리 시뮬레이션·상태 전이 자동 구동 미구현) | `Events & Physics` 저작값(`Drive`/`Limit`/`Balance`/`Push`/`Reach`/`Recover` 구간)을 `ActiveRagdollJoint` 및 `HeroLuaController`/`PoseGraph` 이벤트 콜백에 실연동 |
| **고성능 군중 & 압축** | **완성**: C++ GDExtension `AnimationStudioPoseSampler` + `AnimationStudioCrowdEvaluator` (8T 병렬, 16-bit `QuantizedClip`, 메모리 73% 절감, 17.5배 가속) | GDScript 전용 (`PreparedGraph` 캐시) | Bake된 클립 또는 편집된 클립을 원클릭 `QuantizedClip`으로 베이크해 C++ GDExtension 군중 평가기에 투입 |
| **작업 이력 & Undo** | `authoring/motion_journal.gd` (`MotionJournal`, FNV-1a, `snappedf` 반올림) + `motion_commands.gd` (8명령, 인메모리 Undo, `EditorUndoRedoManager` 미연동) | `core/motion_journal.gd` + `controller.gd` (**네이티브 `EditorUndoRedoManager.GLOBAL_HISTORY` 연동**, 제스처 락/취소, `SessionPrecision` IEEE754 float64 무손실 복원, SHA-256 canonical source hash, 원자적 `replace_review_step`) | **`playforge_motion`의 `Controller`/`MotionJournal`/`SessionPrecision`으로 단일화** (기존 `animation_studio` v3 저널 기능·4단계 시나리오를 상위 호환 어댑터로 흡수) |
| **Agent / MCP 서버** | `motion_commands.gd` 내부 8개 메서드 계약만 존재 (실제 TCP 브리지/stdio 서버 없음) | **완성**: `mcp_bridge.gd` (`127.0.0.1` 토큰 인증 TCP 서버) + `tools/mcp_server.py` (실제 MCP `2025-11-25` stdio 서버 **15개 도구**) + `MotionAgentPanel` (변경 전후 표·`STALE PREVIEW` 게이트) | 실제 15개 MCP 도구를 통합 애드온의 표준 브리지로 승격하고, 3D 인스턴스·로스터·AI·벤치마크 제어 도구 5종 추가(총 20종) |
| **검증·플랫폼 현황** | Windows 로컬 포크 12종+ 스위트, Havok 1:1 5시나리오(`Δ0틱`) + DX11 47종 결정론, Chrome Web Editor WASM 검증 | Linux Godot 4.7.2 검증 (20종 스위트). **이번 배치 시 Windows 로컬 포크에서 `test_core`(50/50), `test_keys_v03`(58/58), `test_graph_v03`(37/37), `test_io`(25/25) 즉시 통과 확인** | 전 20종 테스트 Windows 검증 + `playforge/tests/run.py` 등록 + `web_editor` WASM 호환(`TCPServer` 가드) 확보 |

### 2.2 통합 시 반드시 해소해야 할 핵심 스키마·계약 충돌 5건

1. **문서 스키마 불일치 (`events[].track`, `animationLibrary` 유무, `edges` 유무)**
   - `animation_studio` `MotionCommands`: `events[].track`이 문자열(`"Behaviour / Balance"`, `"External Force"`, `"Behaviour / Action"`), `nodes`에 `edges`/`animationLibrary` 없음.
   - `motion_studio` `MotionModel`: `schema: "playforge.motion-document/v1"`, `events[].track`이 정수 `0..2`, `animationLibrary`·`edges` 필수.
   - **해결**: 정규 스키마를 `playforge.motion-document/v1`로 통일하고, `track` 정수 `0/1/2`와 UI 표시명(`Behaviour / Balance`, `External Force`, `Behaviour / Action`) 간 양방향 매핑 테이블을 고정. 구 v3 세션 JSON 로드시 자동 마이그레이션 수행.
2. **키 예산(`MAX_KEYS = 100,000`)과 대형 스켈레톤(Hero 85본 / Soldier 114본)**
   - `MotionModel`의 스켈레톤 제한(`1–128본`)은 30종 로스터 전체(최대 114본)를 이미 수용한다.
   - 단, 85본 × 9채널 × 60프레임 = 45,900키이므로 31클립(`hero_arena_motion.res`)을 한 번에 전부 JSON 키로 전개하면 100,000키 한도와 20 MiB 문서 제한을 초과한다.
   - **해결**: `MotionAssetBridge`에서 **지연 로딩(On-Demand Clip Hydration)** 전략을 적용 — 편집 대상 클립(1~3개) 또는 선택 프레임 구간만 `MotionModel` 편집 문서로 하이드레이션하고, 미편집 클립은 `HeroMotionData`/`AnimationLibrary` 참조(read-only catalog)로 유지. 또한 키 경감(keyframe decimation/tolerance) 옵션을 제공해 85~114본 클립 편집 시 문서 크기를 수 MB 이내로 유지.
3. **회전 표현 차이 (Quaternion vs Euler `Rz*Ry*Rx` Degrees)**
   - `animation_studio` (`HeroMotionData`, Godot `Animation`, `QuantizedClip`)는 Quaternion 기반이며, `motion_studio` (`MotionModel`, `MotionIO`)는 절대 로컬 TRS + `EULER_ORDER_ZYX` (`Rz * Ry * Rx`) degree 기반이다.
   - **해결**: `MotionAssetBridge` 변환 시 `MotionIO._degrees()`/`rotation_basis()`와 동일한 `EULER_ORDER_ZYX` 규칙 + 연속 프레임 `wrapf(..., -180, 180)` 언래핑을 적용해 왕복 오차 `< 0.001°`를 단위 테스트로 보증.
4. **전역 클래스명(`class_name`) 충돌**
   - `playforge/animation_studio/addons/animation_studio/authoring/motion_journal.gd`가 `class_name MotionJournal`을 선언하고 있고, `playforge/motion_studio/addons/playforge_motion/core/motion_journal.gd`는 `preload` 익명 스크립트다.
   - 두 애드온이 동일 프로젝트에 공존할 때 혼선을 막기 위해 통합 시 단일 저널 모듈로 합치거나 `PlayForgeMotion*` 네임스페이스로 명확히 정리한다.
5. **Godot Web Editor (WASM) 호환성**
   - `mcp_bridge.gd`의 `TCPServer.listen(0, "127.0.0.1")` 및 `FileAccess.set_unix_permissions()`는 브라우저 WASM 환경에서 제한된다.
   - **해결**: `OS.has_feature("web")` 분기를 추가해 웹 에디터에서는 MCP TCP 리스너를 비활성화(안내 배지 표시)하고, 3D 뷰포트·도크·키 편집·그래프·IK·Agent 패널은 WASM에서도 오류 0건으로 동작하게 유지.

---

## 3. 목표 통합 아키텍처

```mermaid
flowchart TB
    subgraph UnifiedEditor["통합 PlayForge Motion Studio EditorPlugin (표준 3D 도크 + 확장 저작 워크스페이스)"]
        EP["editor_plugin.gd [확장 수정]\n(표준 3D 뷰포트 도크 + Motion Studio 메인/하단 연동)"]
        DOCKS["표준 3D 도크 3종 [확장 수정]\nAnimStudio · 계층 / 상태 / Animation Flow"]
        WS["Motion Studio 5탭 워크스페이스 [확장 수정]\nAssets(다중키·곡선) / Network(GraphEdit·IK) / Events / Review / Agent·MCP"]
        AGENT["MotionAgentPanel [확장 수정]\n(변경 전후 표 · Stale Gate · 4단계 시나리오)"]
        EP --> DOCKS
        EP --> WS
        WS --> AGENT
    end

    subgraph AuthoringCore["단일 저작 코어 (Single Source of Truth)"]
        CTRL["MotionController (controller.gd) [확장 수정]\n(EditorUndoRedoManager · Gesture Lock · Session Save/Load)"]
        JRN["MotionJournal + SessionPrecision [확장 수정]\n(Immutable Snapshots · Branch · float64 Overlay · SHA-256)"]
        MDL["MotionModel + KeyBatch [확장 수정]\n(playforge.motion-document/v1 · 26종 원자적 명령)"]
        GRF["MotionGraph + AnalyticIK [확장 수정]\n(PreparedGraph · 2-Bone IK · Diagnostics)"]
        IO["MotionIO + GraphExport [확장 수정]\n(ASCII/Binary FBX · .tres/.tscn · Root Motion)"]
        CTRL --> JRN --> MDL
        CTRL --> GRF
        CTRL --> IO
    end

    subgraph BridgeLayer["신규 통합 브리지 레이어 (motion_bridge/)"]
        AB["MotionAssetBridge [확장 추가]\n(HeroMotionData/30종 GLB ↔ MotionModel On-Demand 변환)"]
        RC["MotionRuntimeCompiler [확장 추가]\n(MotionGraph + Transitions/Events/Physics → PoseGraph/ActiveRagdoll/QuantizedClip)"]
        SB["MotionSceneBinding [확장 추가]\n(선택 AnimationStudioInstance ↔ Controller 실시간 양방향 포즈 동기화)"]
    end

    subgraph RuntimeAndMCP["고성능 런타임 · 3D 씬 · 외부 MCP"]
        INST["AnimationStudioInstance (3D 씬) [확장 수정]\nHero Arena(Lua+AI) · Quadruped · 30종 Roster · Real GLB Skin"]
        RT["PoseGraph · InertialBlender · ActiveRagdollJoint [확장 수정]\n+ C++ GDExtension AnimationStudioCrowdEvaluator (16-bit 8T)"]
        MCP["MCPBridge (TCP 127.0.0.1) + mcp_server.py [확장 수정]\n(15개 저작 도구 + 5개 3D/런타임/벤치마크 도구 = 20종)"]
    end

    DOCKS <--> CTRL
    WS <--> CTRL
    CTRL <--> AB
    GRF --> RC
    CTRL <--> SB
    SB <--> INST
    AB <--> INST
    RC --> RT
    RT --> INST
    MCP <--> CTRL
    MCP <--> SB
```

---

## 4. 파일 및 클래스별 변경 명세 (4분류 표기)

### 4.1 엔진 코어 영역
- **`[엔진 수정]`**: 없음 (0건)
- **`[엔진 추가]`**: 없음 (0건)

### 4.2 신규 추가 확장 파일 및 클래스 (`[확장 추가]`)

| 파일 경로 | 클래스 / 모듈명 | 변경 성격 | 역할 및 책임 |
| :--- | :--- | :---: | :--- |
| `playforge/motion_studio/**` *(배치 완료, 커밋 `5876a971c25`)* | `PlayForgeMotionStudio` v0.3.0 (148파일) | `[확장 추가]` | 독립 실행 가능한 Motion Studio v0.3.0 베이스라인·샘플·테스트·MCP 서버 보존 |
| `playforge/animation_studio/addons/animation_studio/motion_bridge/motion_asset_bridge.gd` | `MotionAssetBridge` | `[확장 추가]` | `CharacterRosterStore` / `HeroMotionData` / Godot `Animation` / `Skeleton3D` ↔ `MotionModel` canonical `animationLibrary` 양방향 변환, On-Demand 클립 하이드레이션, 키 경감, `EULER_ORDER_ZYX` 언래핑 |
| `playforge/animation_studio/addons/animation_studio/motion_bridge/motion_runtime_compiler.gd` | `MotionRuntimeCompiler` | `[확장 추가]` | 저작 `MotionGraph` + `transitions` + `events` + `physics`를 런타임 `PoseGraph` + `InertialBlender` + `PoseGraphModifier` + `ActiveRagdollJoint` + `QuantizedClip`으로 컴파일·적용 |
| `playforge/animation_studio/addons/animation_studio/motion_bridge/motion_scene_binding.gd` | `MotionSceneBinding` | `[확장 추가]` | 에디터에서 선택된 `AnimationStudioInstance`와 `MotionController`를 연결해 3D 뷰포트 실제 GLB 스킨에 실시간 평가 포즈·IK 타깃/폴 기즈모·부모 ghost 포즈를 반영 |
| `playforge/animation_studio/addons/animation_studio/motion_bridge/motion_legacy_migrator.gd` | `MotionLegacyMigrator` | `[확장 추가]` | 구 `animation_studio` v3 문서(`events[].track` 문자열, `animationLibrary` 부재)를 `playforge.motion-document/v1`로 무손실 마이그레이션 |
| `playforge/animation_studio/tests/motion_studio_integration_verify.gd` | `MotionStudioIntegrationVerify` | `[확장 추가]` | 30종 로스터↔MotionModel 왕복 오차, `MotionRuntimeCompiler`→`PoseGraph`/`ActiveRagdoll`/`QuantizedClip`, `EditorUndoRedoManager`, 확장 MCP 20도구 통합 회귀 테스트 |

### 4.3 기존 확장 수정 파일 및 클래스 (`[확장 수정]`)

| 파일 경로 | 클래스 / 모듈명 | 변경 성격 | 주요 변경 내용 |
| :--- | :--- | :---: | :--- |
| `playforge/motion_studio/addons/playforge_motion/io/mcp_bridge.gd` | `MotionMcpBridge` | `[확장 수정]` | `OS.has_feature("web")` 가드 추가, 3D 인스턴스·로스터·AI·벤치마크용 MCP 도구 5종(`scene_list_instances`, `scene_select_instance`, `scene_load_roster_clip`, `runtime_compile_and_apply`, `runtime_run_crowd_benchmark`) 디스패치 확장 |
| `playforge/motion_studio/tools/mcp_server.py` | `Server` (`TOOLS`) | `[확장 수정]` | 확장 MCP 5종 도구 스키마 추가(총 20종) 및 Windows 경로/소켓 검증 보강 |
| `playforge/motion_studio/addons/playforge_motion/ui/motion_preview.gd` | `MotionPreview` | `[확장 수정]` | 기본 스틱 리그 외에 `CharacterRosterStore` GLB 스킨 `Skeleton3D` 프리뷰 모드 선택 지원 (또는 표준 3D 뷰포트 미러링) |
| `playforge/motion_studio/addons/playforge_motion/ui/motion_studio.gd` | `MotionStudio` | `[확장 수정]` | `MotionSceneBinding` 및 `MotionAssetBridge` 연동(로스터 30종 클립 가져오기, `QuantizedClip` 내보내기, 3D 뷰포트 라이브 동기화 토글) |
| `playforge/animation_studio/addons/animation_studio/editor_plugin.gd` | `EditorPlugin` (`Animation Studio`) | `[확장 수정]` | `MotionController` 생명주기 및 `EditorUndoRedoManager` 연동, `Motion Studio` 워크스페이스 진입(도구 메뉴/버튼) 및 선택 인스턴스 자동 바인딩 |
| `playforge/animation_studio/addons/animation_studio/animation_studio_instance.gd` | `AnimationStudioInstance` | `[확장 수정]` | 기존 `motion_authoring`을 통합 `MotionController` + `MotionSceneBinding`으로 교체, `Events & Physics` 저작값의 `ActiveRagdollJoint`/이벤트 콜백 실구동 및 편집 포즈 오버라이드 훅 추가 |
| `playforge/animation_studio/addons/animation_studio/authoring/motion_journal.gd` | `MotionJournal` | `[확장 수정]` | `playforge_motion`의 `MotionJournal` + `SessionPrecision` 코어를 위임/통합하는 단일 래퍼로 정리 (중복 구현 제거) |
| `playforge/animation_studio/addons/animation_studio/authoring/motion_commands.gd` | `MotionCommands` | `[확장 수정]` | 8종 레거시 명령을 `MotionModel` 26종 명령으로 통합 위임하고, 기존 4단계 Agent 시나리오·`frame_trace` 호환 유지 |
| `playforge/animation_studio/addons/animation_studio/docks/agent_replay_panel.gd` | `AgentReplayPanel` | `[확장 수정]` | `MotionAgentPanel`의 변경 전후 표(3열 `Tree`), `STALE PREVIEW` 게이트, 로컬 MCP 브리지 시작/중지 제어 통합 |
| `playforge/animation_studio/addons/animation_studio/docks/event_timeline_canvas.gd` | `EventTimelineCanvas` | `[확장 수정]` | 드래그 이동·구간 리사이즈(`motion_event_timeline.gd` 제스처 모델) 및 `EditorUndoRedoManager` 통합 반영 |
| `playforge/animation_studio/addons/animation_studio/docks/flow_bottom_panel.gd` | `FlowBottomPanel` | `[확장 수정]` | 하단 패널에 `MotionTimeline`(Curves/Dope Sheet) 빠른 편집 탭 또는 `Motion Studio` 전체 워크스페이스 점프 버튼 추가 |
| `playforge/animation_studio/addons/animation_studio/docks/state_dock.gd` | `StateDock` | `[확장 수정]` | 선택 캐릭터의 FBX Import/Export, `Motion Studio` 편집 열기, 컴파일된 `PoseGraph`·`ActiveRagdoll` 실구동 상태 표시 |
| `playforge/animation_studio/addons/animation_studio/pose_graph.gd` | `PoseGraph` | `[확장 수정]` | `MotionRuntimeCompiler`가 주입하는 파라미터 기반 Blend/Blend2/Layer/IK 노드 및 이벤트 구간 콜백(`event_fired` 시그널) 지원 |
| `playforge/tests/run.py` | `SUITES` (테스트 러너) | `[확장 수정]` | `playforge/motion_studio/tests/` 전체 스위트(GDScript 17종 + `test_mcp.py` + `run_editor_undo.py`) 및 신규 `motion_studio_integration` 스위트 등록 |

---

## 5. 단계별 실행 로드맵 (Phase 0 ~ Phase 5)

### Phase 0 — Windows 검증 및 통합 테스트 러너 편입 (선행 기반)
- **목표**: `playforge/motion_studio/`의 전체 20종 테스트를 Windows 로컬 포크 Godot 4.7.2에서 전수 검증하고 `playforge/tests/run.py`에 등록.
- **완료 기준**:
  - GDScript 17종 + `test_mcp.py`(12그룹) + `run_editor_undo.py`(22/22) Windows 통과(Linux 전용 경로·권한 차이가 발견되면 `[확장 수정]`으로 즉시 보정).
  - 기존 `animation_studio` 핵심 스위트(68/68 + `havok_behavior_1to1` 24/24) 회귀 0건.

### Phase 1 — 단일 저작 코어 통합 (`Controller` + `MotionJournal` + `SessionPrecision` + `EditorUndoRedoManager`)
- **목표**: 중복된 두 저널(`animation_studio/authoring/motion_journal.gd` vs `playforge_motion/core/motion_journal.gd`)을 단일화하고, `animation_studio`의 모든 도크 편집·Agent 리플레이가 Godot 네이티브 `EditorUndoRedoManager`와 IEEE754 float64 정밀도 세션을 사용하도록 통일.
- **완료 기준**:
  - `MotionLegacyMigrator`가 구 v3 세션 JSON과 `playforge.motion-document/v1` 세션을 모두 무손실 복원.
  - 도크 편집 → `Ctrl+Z` / `Ctrl+Y` → 세션 저장/재로드 왕복 검증 및 `animation_motion_v3` 전수 통과.

### Phase 2 — 30종 스킨 캐릭터 ↔ Motion Studio 양방향 자산 브리지 (`MotionAssetBridge` + `MotionSceneBinding`)
- **목표**: 17본 스틱 리그 전용이던 Motion Studio에서 `Hero`(85본), `Soldier`(114본+M4), `HavokGirl`(50본) 등 30종 내재화 캐릭터를 직접 열어 **다중 키 편집 · Curves/Dope Sheet · Two-bone IK · FBX Import/Export · Graph Bake**를 수행하고, 표준 3D 뷰포트의 실제 GLB 스킨 캐릭터에 실시간 반영.
- **완료 기준**:
  - Hero 85본 / Soldier 114본 클립의 `HeroMotionData ↔ MotionModel` 왕복 로컬 포즈 오차 `< 0.01 mm / 0.01°`.
  - On-Demand 하이드레이션으로 100,000키 예산 및 20 MiB 문서 제한 준수.
  - 편집·IK 적용 후 ASCII FBX Export → 재임포트 → GLB 스킨 3D 뷰포트 재생 검증.

### Phase 3 — 저작 그래프·이벤트·물리 → 고성능 런타임 컴파일 (`MotionRuntimeCompiler`)
- **목표**: `playforge_motion`의 `implementation_limits`였던 미구현 영역(런타임 상태머신/관성 블렌딩, 물리·능동 랙돌, 군중 가속)을 `animation_studio` 런타임으로 연결.
- **완료 기준**:
  - `MotionGraph`의 `Clip`/`Blend`/`Blend2`/`Layer`/`IK` + `transitions` → `PoseGraph` (`InertialBlender` 5차 다항식 전환, 상체 마스크) 실시간 구동.
  - `Events & Physics` (`Drive`/`Limit`/`Balance`, `Push`/`Reach`/`Recover`) → `ActiveRagdollJoint` PD 토크·관절 제한 및 `event_fired` 이벤트 콜백 실구동.
  - Graph Bake 또는 편집 클립 → 16-bit `QuantizedClip` 원클릭 베이크 → C++ GDExtension `AnimationStudioCrowdEvaluator` 200체 병렬 실행 검증.

### Phase 4 — 듀얼 UI/UX 통합 & 웹 에디터(WASM) 정합
- **목표**: 표준 3D 뷰포트 도크(3D 씬/AI/로스터/오버레이)와 Motion Studio 5탭 워크스페이스(키프레임/커브/그래프/IK/Agent/MCP)를 단일 `EditorPlugin` 안에서 끊김 없이 전환·동기화.
- **완료 기준**:
  - 3D 뷰포트에서 `AnimationStudioInstance` 클릭 시 좌/우/하단 도크와 `Motion Studio` 워크스페이스가 동일 대상·동일 저널을 바라봄.
  - `AgentReplayPanel`에 `MotionAgentPanel`의 3열 변경안 표·`STALE PREVIEW` 게이트·MCP 브리지 제어 통합.
  - 로컬 포크 데스크톱 에디터 및 Chrome Godot 4.7.2 Web Editor WASM(`OS.has_feature("web")` 가드 포함) 오류 0건 시각 검수.

### Phase 5 — 통합 MCP 서버 20도구 확장 및 종합 회귀 검증
- **목표**: 외부 AI 에이전트가 MCP stdio(`tools/mcp_server.py`) 하나로 키프레임·그래프·IK·Bake뿐 아니라 3D 씬 인스턴스·30종 로스터·런타임 컴파일·200체 C++ 벤치마크까지 안전하게 조회·실행.
- **완료 기준**:
  - `test_mcp.py` 12그룹 + 신규 통합 MCP 5도구 검증 통과.
  - `playforge/tests/run.py` 전 스위트(기존 Animation Studio + Motion Studio v0.3 + 신규 `motion_studio_integration`) 100% PASS.

---

## 6. 착수 전 확인이 필요한 설계 결정 사항

1. **에디터 통합 형태 (UI 배치)**:
   - **(권장) 듀얼 모드 단일 플러그인**: 기본은 기존 `Animation Studio`의 **표준 3D 뷰포트 + 3종 도크**를 유지하되, 상단/도구 메뉴에서 **`Motion Studio` 메인 화면**(5탭: 다중 키/커브·GraphEdit·Events·Review·Agent/MCP)을 열어 선택된 3D 캐릭터를 정밀 편집하는 방식.
   - **대안**: `Motion Studio`의 Curves/Dope Sheet·GraphEdit·Agent 표를 모두 하단 `Animation Flow` 패널의 서브탭으로만 흡수(메인 화면 미사용).
2. **`playforge/motion_studio/` 폴더의 향후 위치**:
   - **(권장)** Phase 1~4 동안 `playforge/motion_studio/`를 독립 참조·회귀 베이스라인으로 보존하면서 `playforge/animation_studio/`에 통합을 진행하고, 통합 검증 완료 후 정리 여부를 결정.
   - **대안**: 처음부터 `playforge/motion_studio/` 자체를 메인 프로젝트로 승격해 `animation_studio` 자산을 이쪽으로 이전.
3. **착수 범위**:
   - Phase 0(Windows 전수 테스트 + `run.py` 편입)부터 순차 구현할지, 아니면 우선순위 높은 특정 Phase(예: Phase 1+2 키프레임/FBX/30종 로스터 연동 또는 Phase 5 MCP 연동)부터 바로 진행할지 결정 필요.

---

## 7. 확정 아키텍처 및 구현 완료 기록 — 런타임만 통합, 툴타임 분리 · 2026-11-27

사용자 결정(**"Motion Studio를 독립적으로 구동 가능하게 Animation 런타임 연결 — 런타임만 통합, 툴타임은 분리"**)에 따라, `playforge/animation_studio/`의 에디터 툴타임(3D 도크 3종·`AnimationStudioInstance`·Havok 비교 뷰어)과 **완전히 분리된 독립 Animation Runtime 계층**을 `playforge/motion_studio/addons/playforge_motion/runtime/`에 구축·연결했다.

### 7.1 엔진/확장 변경 영향 범위 (구현 완료 기준)
- **`[엔진 수정]`**: **없음 (0건)**
- **`[엔진 추가]`**: **없음 (0건)**
- **`[확장 추가]`**:
  - `playforge/motion_studio/addons/playforge_motion/runtime/pose_buffer.gd` (`PoseBuffer`) — 로컬 본 포즈 버퍼·브랜치/본 리스트 마스크·Motion canonical locals 양방향 변환
  - `playforge/motion_studio/addons/playforge_motion/runtime/inertial_blender.gd` (`InertialBlender`) — Bollo 2016 5차 다항식 관성 블렌더
  - `playforge/motion_studio/addons/playforge_motion/runtime/pose_graph.gd` (`PoseGraph`) — 단일 베이스 클립 관성 전환 + 상체 마스크 오버레이 슬롯
  - `playforge/motion_studio/addons/playforge_motion/runtime/pose_graph_modifier.gd` (`PoseGraphModifier`) — `SkeletonModifier3D` 기반 포즈 그래프 실행기
  - `playforge/motion_studio/addons/playforge_motion/runtime/pose_clip.gd` (`PoseClip`) / `pose_modifier.gd` (`PoseModifier`) — `AnimationPlayer` 공존 런타임(C++ GDExtension 선택 가속 + GDScript 폴백)
  - `playforge/motion_studio/addons/playforge_motion/runtime/crowd_evaluator.gd` (`CrowdEvaluator`, `QuantizedClip`) — 16-bit 양자화 클립 + C++ GDExtension 8워커 풀 / GDScript `WorkerThreadPool` 자동 폴백
  - `playforge/motion_studio/addons/playforge_motion/runtime/rewind_recorder.gd` (`RewindRecorder`) — 300프레임 결정론적 Rewind 링 버퍼
  - `playforge/motion_studio/addons/playforge_motion/runtime/active_ragdoll_joint.gd` (`ActiveRagdollJoint`) — 공개 `RigidBody3D` + `Generic6DOFJoint3D` PD 토크 제어 및 `physics.strength`/`limit`/`balance` 바인딩
  - `playforge/motion_studio/addons/playforge_motion/runtime/motion_runtime.gd` (`MotionRuntime`) — Motion Studio 문서(`playforge.motion-document/v1`/`v2`) → `PoseGraph`·`InertialBlender`·`AnalyticIK`·Behaviour Event 스케줄러·PD 응답·`RewindRecorder`·16-bit `CrowdEvaluator`·독립 `.tscn` Runtime Scene 컴파일러/실행기
  - `playforge/motion_studio/addons/playforge_motion/runtime/motion_runtime_player.gd` (`MotionRuntimePlayer`) — 에디터 UI 없이 게임 씬에서 단독 구동되는 `Node3D` 런타임 플레이어
  - `playforge/motion_studio/runtime_demo.tscn` / `runtime_demo.gd` — 툴타임 없이 `addons/playforge_motion/runtime/`만 로드해 실행하는 독립 런타임 데모 씬
  - `playforge/motion_studio/tools/sync_native_runtime.py` — 선택적 C++ GDExtension DLL 로컬 동기화 헬퍼 (`addons/playforge_motion/bin/` gitignore)
  - `playforge/motion_studio/tests/test_runtime_integration.gd` — 독립 Animation Runtime 31개 항목 통합 검증 스위트
- **`[확장 수정]`**:
  - `playforge/motion_studio/addons/playforge_motion/controller.gd` (`Controller`) — `compile_runtime()`, `export_runtime_scene()` (SHA-256 `runtime-scene` receipt 기록) 추가
  - `playforge/motion_studio/addons/playforge_motion/core/motion_journal.gd` (`MotionJournal`) — `_artifact_source_error()`에 `runtime-scene` 출력 기록 검증 허용
  - `playforge/motion_studio/addons/playforge_motion/io/mcp_bridge.gd` (`MotionMcpBridge`) — Web Editor(WASM)용 `OS.has_feature("web")` 가드 추가
  - `playforge/motion_studio/addons/playforge_motion/ui/motion_studio.gd` (`MotionStudio`) — 기존 5탭 구조 유지, `Motion Network`에 `Runtime: ON/OFF`·`Idle/Walk/Run` 관성 전환·`Layer Slot`·`Rewind` 스크러버·`200체 벤치`·`Runtime Scene` 출력 연동, `Events & Physics`에 실시간 PD 충격 응답 테스트 추가
  - `playforge/motion_studio/.gitignore` — `addons/playforge_motion/bin/` 제외 추가
  - `playforge/tests/run.py` — `motion_studio_*` 6종 스위트 등록 및 출력 파서 지원

### 7.2 Windows 로컬 포크 검증 결과 (`4.7.2.stable.custom_build.31e7ebb19`)
- **독립 Runtime 통합 (`test_runtime_integration.gd`)**:
  - **C++ GDExtension (8T)**: **31/31 PASS** — 200체(3,400본/틱) p50 **`0.309 ms`**, 16-bit 메모리 절감 **`73.0%`**
  - **순수 GDScript 폴백 (`bin/` 제거 클린 체크아웃 모의)**: **31/31 PASS** — 200체 p50 **`4.821 ms`** (C++ 대비 15.6배 가속), 메모리 절감 **`73.0%`**
  - **독립 런타임 데모 (`runtime_demo.tscn`)**: 툴타임 미로드 단독 기동 ExitCode 0, 오류 0건
- **Motion Studio 기존 회귀 전수 (18종 + MCP 12그룹, 회귀 0건)**:
  - `test_core` 50/50 · `test_controller` 21/21 · `test_controller_v02` 30/30 · `test_keys_v03` 58/58 · `test_graph` 36/36 · `test_graph_v03` 37/37 · `test_graph_export` 33/33 · `test_io` 25/25 · `test_ui` 82/82 · `test_visual_components_v02` 35/35 · `test_workflow_v02` 41/41 · `test_ui_limits_v02` 19/19 · `test_agent_v03` 47/47 · `test_studio_v03` 37/37 · `test_session_precision_v03` 43/43 · `test_source_hash_v03` 22/22 · `test_recorded_v03` 49/49 · `test_mcp.py` 12/12 OK
- **Animation Studio 기존 회귀**: `animation_graph_rewind` 12/12 PASS · `animation_motion_v3` 7/7 PASS (툴타임 무변경·회귀 0건)

