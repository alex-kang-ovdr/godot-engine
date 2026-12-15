# MotionFlow 프로젝트 설정 (`graph.behavior.json` 통합 완료 — 구 `project.settings.json` 제안서)

- **작성일**: 2026-12-15
- **최신 합의 상태 (2026-12-15 통합 완료)**: Unreal Motion Studio와 Godot MotionStudio 양측 모두 **v6 비헤이비어 루트 `graph.behavior.json` (`version: 6`, `kind: "Behavior"`, 닫힌 6개 키 + `interchange` 블록)** 으로 통합했습니다.
  - Godot 프로젝트 루트 정본: `Content/graph.behavior.json` (구 `Content/project.settings.json` 대체)
  - 캐릭터별 선택 오버라이드: `Content/Behaviors/<Stem>.behavior.json` (미존재 시 `Content/graph.behavior.json` 상속, `*.st.json`의 `semantic_hash` 불변)
  - JSON Schema: `schemas/behavior.schema.json` (구 `schemas/project_settings.schema.json` 대체)
- **엔진 코어 변경**: `[엔진 수정] 없음 (0건)` · `[엔진 추가] 없음 (0건)`

---

## 1. 결론 및 3대 원칙 (`project.settings.json` 단일 파일)

**프로젝트 저장소에 영속 저장하는 설정 파일은 `project.settings.json` 하나만 사용합니다.**  
`.hkb` 대응 그래프 파일(`*.st.json` / `graph.st.json`, `*.character.json`) 본문에는 단위·좌표계·평가 FPS를 중복 저장하지 않고 `project.settings.json`을 상속하며, **Import/Export 설정은 별도 파일로 저장하지 않고 실행 시점 옵션 + 교환 파일 헤더 스냅샷**으로만 처리합니다.

| 구분 | 저장 위치 | `units / coordinates / evaluation` 처리 |
|---|---|---|
| **1. 프로젝트 설정 (`project.settings.json`)** | `Content/project.settings.json` *(Godot)*<br>`MotionGraphs/project.settings.json` *(Unreal)* | **유일한 영속 SSOT [Git 추적]** — 프로젝트 내 모든 캐릭터·ST·Ragdoll이 상속 |
| **2. `.hkb` 대응 그래프 (`*.st.json` / `graph.st.json`)** | 각 캐릭터/그래프 폴더 | **저장 안 함 (`project.settings.json` 상속)** — 상태·전이·초 단위 블렌드만 유지 |
| **3. Import/Export 설정** | **별도 설정 파일 미생성** *(CLI 인자 · 에디터 실행 옵션)* | 실행 시 대상 지정(`--profile` 등), Export 산출물(`format="MotionFlow"`) 헤더에만 스냅샷 기록 |

### `.hkb` 대응 파일과 Import/Export를 분리하는 이유
1. **중복·드리프트 제거**: 57개 캐릭터(또는 UE 다수 `MotionGraphs/<이름>/`)에 동일 좌표·단위·FPS를 복제하지 않아 설정 수정 시 불필요한 Git diff가 발생하지 않습니다.
2. **상태머신 로직의 공간 중립성**: `*.st.json` / `graph.st.json`은 초 단위 전이·블렌드 로직만 유지해 `semantic_hash`가 안정적으로 보존됩니다.
3. **프로젝트 정본 비오염**: 일회성 Import/Export 옵션(예: Unreal `cm/left/+X/+Z/30fps` 대상 내보내기)이 프로젝트의 `project.settings.json`을 덮어쓰지 않습니다.

---

## 2. 엔진별 저장 위치 (대칭 배치 & `DefaultMotionStudio.ini` 대비 장점)

### 2.1 Godot MotionStudio (현재 적용 위치)
```text
playforge/motion_studio/
├─ schemas/
│  └─ project_settings.schema.json   # ProjectSettings JSON Schema
└─ Content/
   ├─ project.settings.json          # ★ 유일한 프로젝트 설정 SSOT [Git 추적]
   ├─ Characters/*.character.json    # (.hkb 대응 — 설정 미포함, 상속)
   ├─ StateMachines/*.st.json        # (.hkb 대응 — 설정 미포함, 상속)
   └─ Ragdolls/*.ragdoll.json
```

### 2.2 Unreal Motion Studio (권장 대칭 위치)
```text
<UE 프로젝트 루트>/
└─ MotionGraphs/
   ├─ project.settings.json          # ★ 유일한 프로젝트 설정 SSOT (cm/degree/second, left/+X/+Z, 30fps) [Git 추적]
   └─ <프로젝트명>/
      ├─ graph.st.json               # (.hkb 대응 — 설정 미포함, 상속)
      ├─ graph.bt.json
      ├─ graph.character.json
      └─ graph.layout.json
```
*(프로젝트 내부 특정 그래프만 FPS/단위가 다른 예외가 필요할 때만 `<프로젝트명>/project.settings.json` 선택 오버라이드를 허용할 수 있습니다.)*

### 2.3 왜 `Config/DefaultMotionStudio.ini` 대신 `MotionGraphs/project.settings.json`인가?

| 비교 항목 | `MotionGraphs/project.settings.json` (권장) | `Config/DefaultMotionStudio.ini` (대안) |
|---|---|---|
| **CLI·MCP `--root` 독립성** | `--root <MotionGraphs>`(임시 테스트 폴더 포함)만으로 즉시 로드·검증 | `MotionGraphs/` 바깥 `Config/` 탐색 + `.ini` 별도 파서 필요 |
| **양 엔진 대칭성** | 파일명·JSON Schema·검증 규칙 100% 동일 (`Content/` ↔ `MotionGraphs/`) | 엔진별 설정 포맷(`.ini` vs `.json`) 이원화 |
| **UE 에디터 UI 연동** | C++ `MotionStudio`가 이 JSON 1개를 읽고 저장하면 UI·CLI가 동일 SSOT 공유 | 에디터 전용에 치우쳐 headless CLI와 분리 |

---

## 3. 공통 JSON 규격 및 실제 예시 (`project.settings.json`)

### 3.1 공통 검증 규칙
- `units.length`: `"m"` | `"cm"` | `"mm"`
- `units.angle`: `"radian"` | `"degree"`
- `units.time`: `"second"` | `"ms"`
- `coordinates.handedness`: `"right"` | `"left"`
- `coordinates.forward`, `coordinates.up`: `"+X"` | `"-X"` | `"+Y"` | `"-Y"` | `"+Z"` | `"-Z"` *(반드시 직교해야 하며 `+X`/`-X` 같은 평행 축은 검증 거부)*
- `evaluation.fps`: `> 0`인 양수

### 3.2 양 엔진 `project.settings.json` 전문

**Godot ([Content/project.settings.json](file:///D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/Content/project.settings.json))**
```json
{
  "coordinates": {
    "forward": "-Z",
    "handedness": "right",
    "up": "+Y"
  },
  "evaluation": {
    "fps": 60
  },
  "format": "MotionGraph",
  "kind": "ProjectSettings",
  "profile": "godot.motionflow/1",
  "units": {
    "angle": "radian",
    "length": "m",
    "time": "second"
  },
  "version": 1
}
```

**Unreal 대응 ([MotionGraphs/project.settings.json])**
```json
{
  "coordinates": {
    "forward": "+X",
    "handedness": "left",
    "up": "+Z"
  },
  "evaluation": {
    "fps": 30
  },
  "format": "MotionStudio",
  "kind": "ProjectSettings",
  "profile": "unreal.motionflow/1",
  "units": {
    "angle": "degree",
    "length": "cm",
    "time": "second"
  },
  "version": 1
}
```

---

## 4. Import/Export 시 변환 동작 (별도 설정 파일 없이 실행 옵션으로 처리)

| 작업 | Source | Target | 산출물 / 원본 보존 |
|---|---|---|---|
| **Godot → Unreal Export** | `Content/project.settings.json` (`m/rad/right/-Z/+Y/60`) | 실행 옵션/타겟 프로필 (`unreal.motionflow/1`: `cm/deg/left/+X/+Z/30`) | `length_scale=100.0`, `handedness_flip=true`, `60→30fps`; 교환 JSON 헤더에만 Target 스냅샷 기록 (`project.settings.json` 무변경) |
| **Unreal → Godot Import** | 외부 교환 JSON 헤더 (`cm/deg/left/+X/+Z/30`) | 현재 `Content/project.settings.json` (`m/rad/right/-Z/+Y/60`) | `length_scale=0.01`, `handedness_flip=true`, `30→60fps`; 프로젝트 내부 `*.st.json`에는 공간 설정 미기록 |

---

## 5. Godot 측 구현·검증 현황

- **`[엔진 수정]` 없음 (0건) · `[엔진 추가]` 없음 (0건)**
- [project.settings.json](file:///D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/Content/project.settings.json) + [project_settings.schema.json](file:///D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/schemas/project_settings.schema.json) 생성 완료
- [motion_v6_codec.gd](file:///D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/runtime/motion_v6_codec.gd), [motionflow_sdk.py](file:///D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/tools/motionflow_sdk.py), [motion_cli.py](file:///D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/tools/motion_cli.py) 연동 (`ms settings project --json`, `ms settings plan --json`)
- **검증 통과**: `verify_m0_fixtures.py` PASS(`15 checks` + `M0_GODOT_ALL_PASS count=10`), `test_motion_cli_and_sdk.py` **9/9 OK**, `Run_MotionStudio_Tests.bat` **11/11 PASS (78 pass / 0 fail)**

---

## 6. 언리얼 팀 합의 요청 항목 (3건)

1. 언리얼 측도 `Config/*.ini`가 아닌 **`MotionGraphs/project.settings.json` 단일 파일**로 두어 `--root` 기반 CLI/MCP와 대칭을 맞출지 승인해 주세요.
2. **`.hkb` 대응 그래프(`graph.st.json` / `*.st.json`)에는 공간 설정을 저장하지 않고**, `project.settings.json` 상속 + Import/Export는 실행 옵션 및 교환 파일 헤더로만 다루는 원칙에 동의해 주세요.
3. 공통 **`{units, coordinates, evaluation}`** 스키마(직교 축 검사 및 `fps > 0` 강제) 검증 규칙을 양측 공통 기준으로 채택할지 확인해 주세요.
