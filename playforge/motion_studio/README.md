# MotionStudio (Godot 4.8 Addon + Separated Sample Projects)

이 저장소 폴더(`playforge/motion_studio`)는 **순수 MotionStudio 애드온(`addons/motion_studio/`)**, 공용 스키마(`schemas/`), 그리고 프로젝트 독립형 Headless CLI/SDK/MCP 도구(`tools/`, `ms.cmd`)를 제공합니다.

애드온 내부(`addons/motion_studio/`)에는 특정 예제·데모 전용 기능, UI, 프리셋 분류, 하드코딩된 캐릭터 에셋 경로가 전혀 포함되어 있지 않습니다.

## 디렉터리 구조

- `addons/motion_studio/` — 독립 배포 가능한 Godot 4.8 애드온 (`plugin.cfg`, `plugin.gd`, `map_studio.*`, `runtime/`, `cook/`, `native/`, `tools/`)
- `schemas/` — MotionFlow v6 공용 JSON Schema (`behavior.schema.json`, `character.schema.json`, `st.schema.json`, `layout.schema.json`, `ragdoll.schema.json`, `motionflow.interchange.schema.json`)
- `tools/` — 공용 Python SDK(`motionflow_sdk.py`), CLI(`motion_cli.py`), MCP 서버(`motion_studio_mcp.py`), 샘플 애드온 링크 유틸(`link_samples_addon.py`)
- `samples/` — 애드온과 완전히 분리된 5개의 독립 Godot 4.8 샘플/데모 프로젝트:
  - `samples/hero/` — Hero 프로젝트 (23 behaviors, `Hero.bundles.json`, `scripts/hero_*.gd`)
  - `samples/ninja/` — Ninja 프로젝트 (16 behaviors, HandIK/Ragdoll/PoseMatching, `scripts/ninja_behavior.gd`)
  - `samples/soldier/` — Soldier 프로젝트 (2 behaviors, `Soldier.bundles.json`, `scripts/soldier_behavior.gd`)
  - `samples/rally_on/` — Rally On 테니스 게임 데모 (`examples/tennis/`, `addons/ball_simulator/`, `Play.cmd`, `Edit.cmd`, `Replay.cmd`)
  - `samples/havok_demos/` — 나머지 7개 데모 그룹 (15 behaviors: AnimatedAttachments, AnimationBundles, AnimationSets, Layering, Orcs, Retargeting, SiegeFiend)

## 시작하기

1. 새 클론/워크트리에서는 먼저 샘플 프로젝트에 `addons/motion_studio` 링크를 생성합니다:
   ```cmd
   python tools\link_samples_addon.py
   ```
2. 각 샘플 폴더의 `Studio.bat` 또는 `Edit.cmd`로 해당 독립 Godot 프로젝트를 엽니다.
3. Headless CLI는 `--root` 옵션(또는 `MOTION_STUDIO_ROOT` 환경 변수)으로 원하는 Godot 프로젝트를 지정합니다:
   ```cmd
   ms.cmd --root samples\hero validate --all --contract --json
   ms.cmd --root samples\ninja ls --json
   ms.cmd --root samples\soldier inspect Soldier_FireTeamLeader_Layers --json
   ms.cmd --root samples\havok_demos cook --changed --no-pack --json
   ```
4. 전체 자동화 테스트 실행:
   ```cmd
   Run_MotionStudio_Tests.bat --no-pause
   python tests\verify_m0_fixtures.py
   python tests\test_motion_cli_and_sdk.py
   ```
