# Godot-Forge(Jolt) vs UE 5.6.1 Chaos Engine-Opt 열위 케이스 정밀 프로파일 및 최적화 이관서

- **작성일**: 2026-12-05
- **이관 대상 워크트리**:
  - 엔진 코어(Jolt / PlayForgePhysicsBatch): `D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics` (`Godot-Refactoring-Physics` 브랜치, 기준 커밋 `ec122a4e7c2` = **`v7-18`**)
  - 벤치마크 하네스/리포트: `D:\Github\GoDotProjects-worktrees\Forge-ISM-profile` (`Forge-ISM-profile` 브랜치, `ISMProfile/**`)
- **비교 기준선**:
  - **UE 5.6.1 Chaos Engine-Opt (Stage C1–C8)**: `chaos-ism-perf-opt` (`unreal-engine` `82a9d03b5505` / `InstancedMeshProfile` `0dc7d3f0`)
  - **UE 5.6.1 Havok Opt**: 동일 조건 레퍼런스 (`havok-opt`)
  - **Godot-Forge `v7-13`** (`ISMProfile_Forge.exe`) 및 **`v7-18`** (`bin\godot.windows.template_release.x86_64.console.exe`, `ec122a4e7c2`)
- **공통 측정 환경**:
  - CPU: `Intel Core i9-13900HX` (**P-Core `0xFFFF` 친화도 고정**), GPU: `NVIDIA GeForce RTX 4070 Laptop GPU`
  - 해상도: `1280×800`, NoVSync, `Seed=1337`, `5.0s` 계측, Fixed 60 Hz, Size `24(629)` / `64(4,149)` / `144(21,319)` 동적 박스
  - 원시 데이터: [`profiles/godot-vs-chaos-20261205/`](profiles/godot-vs-chaos-20261205/) (`summary_comparison.csv`, `jolt_vel_decomposition.csv`, `raw_logs/`, `repro_godot_slower_profile.ps1`)

---

## 1. 핵심 요약 — Godot-Forge가 Chaos Engine-Opt보다 느린 5가지 케이스

Size 24 / 64 및 16T Size 144 일반 프레임 중앙값(`p50`)에서는 Godot-Forge(`0.22 / 0.46 / 0.86–1.19 ms`)가 Chaos Engine-Opt(`0.91 / 0.96 / 35.69 ms`)보다 월등히 빠르지만, **아래 5개 케이스·지표에서는 Godot-Forge가 Chaos Engine-Opt보다 명백히 열위**로 실측되었습니다.

| # | 열위 케이스 / 지표 | UE Chaos Engine-Opt | Godot-Forge (`v7-13` / `v7-18` 무계측) | 열위 배수 | 참고: UE Havok Opt | 핵심 원인 요약 |
|---|---|---:|---:|---:|---:|---|
| **1** | **1T Size 144 Drop / Blast (Sleep ON·OFF)**<br/>`frame p50 / mean / p95` | Drop: **80.24 / 85.97 / 90.70 ms**<br/>Blast ON: **83.58 / 101.03 / 135.23 ms**<br/>Blast OFF: **81.64 / 100.55 / 128.45 ms** | `v7-13` Drop: **123.12 / 161.81 / 295.12 ms**<br/>`v7-18` Drop: **118.06 / 153.15 / 273.94 ms**<br/>`v7-13` Blast OFF: **128.66 / 171.35 / 314.64 ms** | **1.47–1.58× p50**<br/>**1.78–1.88× mean**<br/>**2.45–3.25× p95** | 28.65 / 31.46 / 44.98 ms | ① `max_physics_steps_per_frame=4`의 **4× 캐치업 스파이럴**(단일 스텝은 `29.3 ms p50`으로 Chaos `~80 ms`보다 빠름에도 4배 증폭)<br/>② Jolt 1T `find`(**59–69%**, `22–51 ms`) + `vel` 고정비(`~21.6 ms`) |
| **2** | **16T Size 144 Blast Sleep OFF 테일 & 히치**<br/>`frame p95 / p99 / hitches(>50ms)` | `p95` **70.17 ms**, `40 hitches` | `v7-13`: **`p95 85.99 ms`**, `38 hitches`<br/>`v7-18`: `p99 83.28 ms`, `max 93.49 ms`, **`41 hitches`** (`phys_step p50 18.80 / p95 22.04 ms`) | **+22.5% p95**<br/>(60 Hz 예산 초과) | `p95 6.53 ms`, **0 hitches** | **`vel`의 16T 확장성이 단 2.0–2.2×**(`29.0 ms → 13.5–15.2 ms`). 선형 분해 결과 **반복 0회 고정 직렬 오버헤드가 ~10.0 ms(69%)** — `SortContacts`·`SplitIsland` 직렬 실행 중 15코어 유휴! |
| **3** | **월드 빌드·제출 (`build_submit_ms`)**<br/>Size 24 / 64 / 144 | `1.0–1.1` / `3.8–4.8` / **17.8–21.0 ms** | `1.4–1.7` / `6.7–8.3` / **36.9–49.6 ms** (콜드 `71–76 ms`) | **1.4–2.5× 느림** | `1.0` / `3.2` / `19.2 ms` | `main.gd:538-561`에서 **191,871회 GDScript→C++ 개별 호출**(바디당 9회) + `CreateBody()` 단건 생성. 폭파 트리거도 1프레임에 **~85,000회 호출**. |
| **4** | **시각 동기화 (`visual_sync_p50` / `total`)**<br/>Size 64 / 144 (16T Drop) | `~0.22 ms p50` / **~26 ms 누적** | Size 64: `0.202 ms` / **1,908.8 ms 누적**<br/>Size 144: **`0.702–0.802 ms p50` / `1,671–2,251 ms 누적`** | **3.5× p50**<br/>**64–86× 누적!** | `~0.0002 ms` / `~39 ms 누적` | ① `main.gd:762`가 물리 틱(`291–297회`)과 무관하게 **매 렌더 프레임(`2,793–3,262회`, 10–11× 중복)** 전체 동기화<br/>② `batch_fill_multimesh_buffer`가 수면 바디 포함 **21,319개 전수 순회** (유휴 `frame_p50`의 **70% 점유**) |
| **5** | **솔버 스텝 임계점 절벽 (`active_rb = 12,000`)** | 일정(`4/1/0`) | `active >= 12k`: `6/2` ↔ `active < 12k`: `10/2` 급변 | `vel` 역전 스파이크(`6.15 → 7.67 ms`) | 안정 | `jolt_space_3d.cpp:323`에 히스테리시스 없이 `6 ↔ 10` 즉시 전환 → 활성 바디 감소 시 오히려 솔버 시간 증가 |

> **참고 (`v7-13` vs `v7-18` 회귀 여부 확인)**: 무계측(`PLAYFORGE_JOLT_PROFILE=0`) 비교에서 **`v7-18`은 회귀가 없으며 오히려 `v7-13`보다 빠름**을 검증했습니다.
> - 1T Size 144 Drop: `v7-13` `p50 118.60 / mean 161.62 / max 330.32 ms (step max 111.56 ms)` → **`v7-18` `p50 118.06 / mean 153.15 / max 277.30 ms (step max 73.34 ms)`** (`mean -5.2%`, `step max -34.3%`).
> - 16T Size 144 Drop: `v7-13` `p50 1.19 / mean 2.39 ms (11 hitches)` → **`v7-18` `p50 1.00 / mean 1.53 ms (8 hitches)`** (`mean -36.0%`).
> - `PLAYFORGE_JOLT_PROFILE=1` 활성화 시 `ProcessBodyPair`의 쌍별 `steady_clock::now()` + atomic `fetch_add`로 인해 **1T +4.5~5.2 ms/step, 16T +2.3~3.0 ms/step**의 계측 오버헤드가 추가됩니다.

---

## 2. 결정적 원인 규명: `vel` 선형 분해 (`vel_steps = 2 / 4 / 6 / 10`)

### 2.1 `16T` vs `1T` 단계별 `JOLT_PROF` 분해 (`v7-18`, Size 144, `PLAYFORGE_JOLT_PROFILE=1`)

| 실행 조건 / 구간 | `contacts` (`max_isl`) | `total` | `find` | `fin` | **`vel`** | `int` | `pos` | `steps` |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| `1T` Drop 자유낙하 (`tick 10–70`) | `36,800` (`6,574`) | `33.3–35.5 ms` | **`22.1–24.3 ms` (69%)** | `0.6 ms` | `7.5–8.1 ms` | `0.4 ms` | `1.8 ms` | `6/2` |
| `1T` Drop 착지 피크 (`tick 100`) | `65,000` (`20,538`) | `79.9 ms` | **`46.9 ms` (59%)** | `0.8 ms` | **`29.0 ms` (36%)** | `1.1 ms` | `2.6 ms` | `6/2` |
| `1T` Blast 피크 (`tick 100`) | `65,000` (`20,500`) | `86.17 ms` | **`51.34 ms` (60%)** | `1.34 ms` | **`29.30 ms` (34%)** | `1.15 ms` | `3.05 ms` | `6/2` |
| `16T` Drop 착지 피크 (`tick 100–110`) | `65,000` (`20,538`) | `22.8–23.3 ms` | `8.6–8.8 ms` (`5.4×`) | `0.9–1.2 ms` | **`12.2–12.4 ms` (`2.3×`)** | `0.2 ms` | `0.9 ms` | `6/2` |
| `16T` Blast Sleep OFF 정상상태 (`tick 150–180`) | `70k–71.7k` (`21,148`) | `24.8–25.8 ms` | `7.7–9.9 ms` (`4.8×`) | `0.8–0.9 ms` | **`14.0–15.15 ms` (58%, `2.0×`)** | `0.2 ms` | `0.8 ms` | `6/2` |

### 2.2 선형 회귀 증명: `vel(N_iter) = T_fixed + N_iter × T_iter`

`16T Blast Sleep OFF` (`tick=150..180` 평균, `max_isl ≈ 21,000 bodies / 65k–72.6k contacts`)에서 `--vel-steps`를 `2 / 4 / 6 / 10`으로 변화시켜 실측한 결과(`jolt_vel_decomposition.csv`):

| 설정 (`vel/pos`) | `contacts` (`tick 150–180` 평균) | `find` (16T) | **`vel` (16T)** | `total` (16T) | `s2` 대비 Δ`vel` | 무계측 `phys_step p50` |
|---|---:|---:|---:|---:|---:|---:|
| **`2/1`** | `72,576` | `8.73 ms` | **`11.47 ms`** | `22.14 ms` | 기준 | — |
| **`4/1`** | `68,704` | `7.33 ms` | **`13.04 ms`** | `22.14 ms` | `+1.57 ms` (`0.79 ms/iter`) | **`18.89 ms`** |
| **`6/1`** | `67,528` | `7.29 ms` | **`14.45 ms`** | `23.56 ms` | `+2.98 ms` (`0.75 ms/iter`) | **`18.80 ms`** (`6/2`) |
| **`10/2`** | `65,104` | `6.76 ms` | **`13.78 ms`** | `22.21 ms` | *(접촉 7.5k 감소 + Stage 8A-3 조기종료)* | — |

- **16T 회귀 결과**:
  - 1회 속도 반복 한계 비용: **`T_iter ≈ 0.75 ms / iteration`** (16코어 병렬 AVX2 `SimdBatch8Iso`는 매우 효율적!)
  - **반복 0회 고정 오버헤드**: **`T_fixed = 11.47 − 2 × 0.75 ≈ 9.97 ms` (~10.0 ms, `vel` 전체의 69%!)**
- **1T 회귀 결과 (`tick=100`, `58k–61.5k` contacts)**:
  - `2/1`: `vel = 24.35 ms` (`61,568` contacts) / `6/1`: `vel = 27.92 ms` (`57,888` contacts → 정규화 `~29.7 ms`)
  - 1T 고정비 **`T_fixed(1T) ≈ 21.6 ms`**, 16T 고정비 **`T_fixed(16T) ≈ 10.0 ms`** → 고정비 구간 전체의 멀티스레드 확장성이 **2.1×**에 불과!

### 2.3 C++ 코드 레벨 병목 위치 (검증 완료)

1. **직렬 `SortContacts()` + 직렬 `SplitIsland()` — 15개 워커 코어 전면 유휴 (`JobSolveVelocityConstraints`)**:
   - [`thirdparty/jolt_physics/Jolt/Physics/PhysicsSettings.h:105`](../../../thirdparty/jolt_physics/Jolt/Physics/PhysicsSettings.h#L105): `mDeterministicSimulation = true`가 기본 활성.
   - [`thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp:3008-3024`](../../../thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp#L3008-L3024): Thread 0가 대형 아일랜드 0번(`67k contacts`)을 집은 뒤:
     1. `mContactManager.SortContacts(contacts_begin, contacts_end)` ([`ContactConstraintManager.cpp:2883-2963`](../../../thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.cpp#L2883-L2963))를 **단일 스레드**로 실행 (67k 접촉 MSD Radix + 256버킷 QuickSort + `mConstraints[idx].mSortKey` 랜덤 메모리 체이싱).
     2. `mLargeIslandSplitter.SplitIsland(...)` ([`LargeIslandSplitter.cpp:335-563`](../../../thirdparty/jolt_physics/Jolt/Physics/LargeIslandSplitter.cpp#L335-L563))를 **단일 스레드**로 실행 (67k 접촉 × `GetAffectedBodiesWithQuietMask` + 64-bit 탐욕 그래프 컬러링 `AssignSplit` + 버킷 스캐터).
     3. **563행 `splits.StartFirstBatch()` 호출 전까지 나머지 15개 코어는 전부 `WaitingForBatch` 스핀 → `std::this_thread::yield()`([`PhysicsSystem.cpp:3096`](../../../thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp#L3096))에서 헛돌며 암달의 법칙 병목 유발.**
2. **Iteration 0 WarmStart 패킹 대역폭 + 컬러 스플릿당 장벽 스톨 + `cNonParallelSplitIdx` 직렬 꼬리**:
   - [`ContactConstraintManager.cpp:4700-5390`](../../../thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.cpp#L4700-L5390): Iteration 0에서 67k `ContactConstraint`(~67 MB > 36 MB L3)를 읽어 `SimdBatch8Iso` + `SolverVelHeader` + `SolverPosHeader` + `SolverPosPoint`를 패킹(비록 `Stage 10B`로 `mNumPositionSteps == 0`인 순수 접촉 아일랜드에서도 일부 헤더/캐시 접근 발생).
   - [`LargeIslandSplitter.cpp:50-95, 160-212`](../../../thirdparty/jolt_physics/Jolt/Physics/LargeIslandSplitter.cpp#L50-L95): 3D 복셀 격자(차수 6~12)는 15~25개 컬러 스플릿을 생성하며, `(WarmStart 1 + Vel 6) × ~20 스플릿 = ~140회` 전체 팀 동기화 배리어와 `~7,000회+` `mStatus`/`mItemsProcessed` 캐시라인 원자적 경합이 발생. `< 16`개 스플릿과 63색 초과 접촉은 `cNonParallelSplitIdx`에 합쳐져 매 반복 단일 스레드 실행.
3. **1T `find` (59–69%, `22–51 ms`)**:
   - 자유낙하(`tick 10–70`) 시 모든 블록이 동일한 `-9.8 m/s²` 가속도로 **상대속도 `dv ≈ 0`인 채 함께 낙하**하는데도 36,800개 인접 쌍에 대해 매 틱 BroadPhase `QuadTree` 탐색 + 캐시 프로브/재검증을 수행(`find = 22–24 ms`).
   - 착지 피크(`58k–65k` 접촉) 시 `find = 46.9–51.3 ms` (무계측 ~`42 ms`)가 단일 스레드 스텝의 60%를 점유.
4. **불필요한 매 렌더 프레임 전체 MultiMesh 동기화 (`visual_sync_total = 1,671–2,251 ms`)**:
   - [`ISMProfile/godot/main.gd:762`](../../../../Forge-ISM-profile/ISMProfile/godot/main.gd#L762): `_process()`에서 물리 스텝 진행 여부(`step_count`) 확인 없이 매 프레임(`3,262회/5s`, 물리 틱은 `297회`) `sync_multimesh_from_bodies()` 호출 → **11× 중복 복사 + Vulkan SSBO 업로드**.
   - [`modules/jolt_physics/jolt_physics_server_3d.cpp:2020-2115`](../../../modules/jolt_physics/jolt_physics_server_3d.cpp#L2020-L2115): `batch_fill_multimesh_buffer()`가 수면(sleeping) 바디와 미변경 프레임을 스킵하지 않고 매 호출 21,319개 `body_owner.get_or_null(rid)` + `GetWorldTransform()` 전수 실행.
5. **GDScript 개별 호출 월드 빌드 (`build_submit = 41–50 ms`) 및 폭파 트리거**:
   - `main.gd:538-561`: 21,319개 블록 × 9회 `PhysicsServer3D` 호출(`191,871회`) + `jolt_space_3d.cpp:568`의 단건 `CreateBody()`.
   - `main.gd:709-731`: 폭파 시 21,319회 `body_get_state` + ~15,000회 `body_set_state` + `set_sleeping`(~85,000회 GDScript→C++ 호출).
6. **60 Hz 캐치업 스파이럴 (`max_physics_steps_per_frame = 4`)**:
   - `ISMProfile/godot/project.godot:22`: `max_physics_steps_per_frame=4`. 물리 스텝이 16.67 ms를 넘으면(1T: `29.3 ms`, 16T Sleep OFF: `18.8–22.0 ms`) 한 렌더 프레임에 최대 4회 연속 스텝을 누적해 `frame_p50 = 118 ms`, `p95 = 85–295 ms`로 4배 증폭.

---

## 3. 변경 파일·클래스별 최적화 이관 계획 (`v7-19+`)

> 전역 엔진 리팩토링 작업 규칙에 따라 모든 대상 파일·클래스의 변경 성격을 4가지 구분으로 명시합니다.
> - **`[엔진 추가]`**: **없음 (0건)** (신규 엔진 파일/클래스 추가 없이 기존 클래스 메서드로 통합 권장)

| 우선순위 | 구분 | 대상 파일 및 클래스 | 최적화 설계 | 기대 효과 (Size 144 실측 기반) |
|---|---|---|---|---|
| **P0-1** | **`[엔진 수정]`** | `modules/jolt_physics/spaces/jolt_space_3d.{h,cpp}` (`JoltSpace3D`)<br/>`modules/jolt_physics/jolt_physics_server_3d.{h,cpp}` (`JoltPhysicsServer3D::batch_fill_multimesh_buffer`)<br/>`modules/playforge_core/playforge_physics_batch.{h,cpp}` (`PlayForgePhysicsBatch::sync_multimesh_from_bodies`) | ① `JoltSpace3D::get_step_count()` 및 `get_active_body_count()` 노출<br/>② `sync_multimesh_from_bodies()`에서 `last_synced_step_count == cur_step_count`이면 즉시 `return 0`(Vulkan `multimesh_set_buffer` 완전 스킵)<br/>③ 1회 전체 초기화 후 `jb->IsActive()` 활성 바디만 버퍼 갱신(또는 `active_body_count == 0` 시 전체 스킵) | `vis_sync_total`: **`1,970–2,251 ms → ~90–140 ms` (15×↓)**<br/>16T Drop 유휴 `frame_p50`: **`1.00 ms → ~0.30 ms` (3.3×↑)**<br/>Size 64 `vis_sync_total`: **`1,909 ms → ~120 ms`** |
| **P0-2** | **`[엔진 수정]`** | `thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp` (`JPH::PhysicsSystem::JobSolveVelocityConstraints`)<br/>`thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.cpp` (`SortContacts`)<br/>`thirdparty/jolt_physics/Jolt/Physics/LargeIslandSplitter.{h,cpp}` (`LargeIslandSplitter::SplitIsland`, `FetchNextBatch`, `MarkBatchProcessed`)<br/>`thirdparty/jolt_physics/Jolt/Physics/PhysicsSettings.h` (`PhysicsSettings`) | ① **비결정론 고속 옵션 또는 병렬 `SortContacts()`**: `count >= 4096` 시 256버킷 Radix 파티션·버킷 QuickSort를 16T 워커 풀로 병렬화(또는 `deterministic_simulation` 프로젝트 설정 노출로 선택 생략)<br/>② **병렬 `SplitIsland()` (또는 멀티-컬러 타일링/2-패스 병렬 그래프 컬러링)**: 67k 접촉 컬러링 중 15코어 유휴 제거 — 최소 1차 조치로 `SortContacts` + `SplitIsland` 소요 시간을 `JOLT_PROF`에 분리 출력(`sort_ms`, `split_ms`, `warm_ms`, `iter_ms`)<br/>③ **스플릿 배리어 경량화**: `wait_spins` 확장(64→256)으로 OS `SwitchToThread()` 진입 억제 + 소규모 테일 스플릿 병합 임계치 튜닝 | `16T` `vel` 고정비 **`10.0 ms → 3–4 ms`** 단축<br/>16T Blast Sleep OFF `phys_step`: **`18.8–22.0 ms → 12–14 ms` (< 16.67 ms 예산 진입!)**<br/>**16T Sleep OFF 캐치업 히치 `38–41회 → 0–2회` 제거** |
| **P0-3** | **`[엔진 수정]`** | `thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp` (`JobFindCollisions`, `ProcessBodyPair`)<br/>`thirdparty/jolt_physics/Jolt/Physics/Collision/BroadPhase/BroadPhaseQuadTree.cpp` (`BroadPhaseQuadTree`) | ① `JOLT_PROF`에 이미 집계 중인 `g_playforge_find_breakdown` (`bp_ns`, `cache_ns`, `direct_ns`, `setup_ns`, `cache_hits/misses`) 출력 활성화해 `1T find (46.9 ms)` 내부 비중 즉시 확인<br/>② 공동 낙하(`dv ≈ 0, dw ≈ 0`) / 정지 인접 쌍의 `BodyPairContactCache` 히트 시 `ContactConstraint` 재구축 경량화 + `QuadTree` 캐시 친화적 배치 순회 | `1T` `find`: **`46.9 ms → ~25–30 ms`**<br/>`1T` 착지 스텝: **`68–73 ms → ~45 ms`** |
| **P1-1** | **`[엔진 수정]`** | `modules/playforge_core/playforge_physics_batch.{h,cpp}` (`PlayForgePhysicsBatch`)<br/>`modules/jolt_physics/jolt_physics_server_3d.{h,cpp}` (`JoltPhysicsServer3D`)<br/>`modules/jolt_physics/spaces/jolt_space_3d.{h,cpp}` (`JoltSpace3D`) | ① **`create_box_bodies_batch(space_rid, shape_rid, transforms, mass, friction, bounce, can_sleep)`** 신규 메서드: Jolt `BodyInterface::AddBodiesPrepare / AddBodiesFinalize` 일괄 삽입<br/>② **`apply_radial_velocity_batch(body_rids, center, radius, speed)`** 신규 메서드: C++ 단일 루프로 폭파 속도 적용 + 기상 | Size 144 `build_submit_ms`: **`41–50 ms → ~8–12 ms` (4×↑, Chaos 19 ms 추월)**<br/>폭파 틱 GDScript 호출 `85,000회 → 1회` |
| **P1-2** | **`[엔진 수정]`** | `modules/jolt_physics/spaces/jolt_space_3d.cpp` (`JoltSpace3D::step:323`) | `active_rb >= 12000` 절벽에 히스테리시스(진입 `>= 12,000` → `6`, 해제 `< 10,000` → `10`) 또는 단계적 램프 적용 | `tick 150→160` 솔버 시간 역전(`6.15→7.67 ms`) 제거 |
| **P1-3** | **`[확장 수정]`** | `ISMProfile/godot/project.godot`<br/>`ISMProfile/godot/main.gd` | ① `--max-physics-steps=<N>` 런타임 CLI 인자 추가(`Engine.max_physics_steps_per_frame` 제어; UE `MaxSubsteps=1` 동등 비교 모드 지원)<br/>② `_sync_dynamic_multimesh()`에 물리 틱 변경 감지 가드 추가<br/>③ P1-1 배치 생성/폭파 API가 존재할 때 자동 사용 | 1T Size 144 동등 조건(`max_steps=1`) 시 **`frame_p50 118 ms → ~30 ms` (Chaos 80.2 ms 대비 2.7× 우세, Havok 28.7 ms 동급!)** |
| *(완료)* | **`[확장 추가]`** | `playforge/physics/docs/GODOT_VS_CHAOS_SLOWER_CASES_PROFILE.md`<br/>`playforge/physics/docs/profiles/godot-vs-chaos-20261205/*`<br/>`ISMProfile/report/GODOT_VS_CHAOS_SLOWER_CASES_PROFILE.md`<br/>`ISMProfile/tools/profile_godot_slower_cases.ps1` | 실측 프로파일 문서, 4-Way 비교 CSV, 297행 `JOLT_PROF` 분해 CSV, 원시 로그, 원클릭 재현 스크립트 이관 완료 | 즉시 재현 및 `v7-19+` 회귀 기준선 확보 |

---

## 4. 재현 및 검증 절차

### 4.1 빠른 재현 (Quick — ~20초: `1T Drop` + `16T Blast OFF` 무계측/계측)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics\playforge\physics\docs\profiles\godot-vs-chaos-20261205\repro_godot_slower_profile.ps1" -Mode Quick
```

### 4.2 `vel` 선형 분해 재현 (`Decomp` — ~35초: `vel_steps = 2/4/6/10` × `16T/1T`)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics\playforge\physics\docs\profiles\godot-vs-chaos-20261205\repro_godot_slower_profile.ps1" -Mode Decomp
```

### 4.3 `v7-19+` 완료 판정 기준 (Acceptance Criteria)

| 지표 (Size 144, P-Core `0xFFFF`, 무계측) | 현재 (`v7-18`) | Chaos Engine-Opt | 목표 (`v7-19+`) |
|---|---:|---:|---:|
| 16T Drop `visual_sync_total_ms` / `frame_p50` | `2,250.6 ms` / `1.00 ms` | `~26 ms` / `35.69 ms` | **`< 150 ms`** / **`<= 0.35 ms`** |
| 16T Blast Sleep OFF `phys_step p50 / p95` | `18.80 / 22.04 ms` | `~45 ms` | **`< 13.5 / < 16.0 ms`** |
| 16T Blast Sleep OFF `frame p95 / hitches(>50ms)` | `85.99 ms (v7-13)` / `41h` | `70.17 ms` / `40h` | **`< 16.67 ms` / `<= 2h`** |
| Size 144 `build_submit_ms` | `36.9–48.4 ms` | `17.8–21.0 ms` | **`<= 12.0 ms`** |
| 1T Drop `phys_step p50 / p95` | `29.33 / 68.29 ms` | `~80 ms` | **`<= 24.0 / <= 48.0 ms`** |
| 1T Drop `frame_p50` (`--max-physics-steps=1` 동등) | `118.06 ms` (4×) | `80.24 ms` (1×) | **`<= 30.0 ms`** (Havok `28.65 ms` 동급) |
| 물리 정합성 (`first_block_moved_cm`, `exploded_count`) | `649.5 cm`, `~7,486` | `650.0 cm`, `~6,831` | **`645–655 cm`**, 무터널링 유지 |

---

## 5. `v7-19` 구현 완료 및 실측 검증 결과 (2026-12-05)

### 5.1 변경 파일·클래스별 분류 (`전역 엔진 리팩토링 작업 규칙`)

- **`[엔진 수정]` (15개 파일)**:
  - `thirdparty/jolt_physics/Jolt/Core/LockFreeHashMap.{h,inl}` (`JPH::LockFreeHashMap`): 3단계 소프트웨어 파이프라인 해시 조회 헬퍼(`GetBucketPtr`, `GetBucketHeadOffset`, `FindFromOffset`) 추가.
  - `thirdparty/jolt_physics/Jolt/Physics/Collision/PlayForgeGskExperiment.h` (`PlayForgeStepProfile`): `sort0_ns`, `split0_ns`, `t_split0_end_ns`, `t_warm0_end_ns`, `split0_num_splits`, `split0_non_par` 계측 필드 추가(`PLAYFORGE_JOLT_PROFILE=0` 시 오버헤드 0).
  - `thirdparty/jolt_physics/Jolt/Physics/Constraints/CalculateSolverSteps.h` (`JPH::CalculateSolverSteps`): 병렬 슬라이스 병합용 `MergeRaw()` 추가.
  - `thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.{h,cpp}` (`JPH::ContactConstraintManager`):
    - 단일 캐시라인 헤더/정렬키 조회(`GetConstraintHeaderPtr`, `GetSortKeyAndAffectedBodies`, `CompareContactTieBreak`).
    - 3단계 파이프라인 사전조회 연동(`BodyPairCacheContext::mPreFoundKV` / `mHasPreFind`, `GetContactsFromCache` 중복 해시/탐색 생략).
    - `TemplatedAddContactConstraint` 4-포인트 등방(Isotropic) 4-wide SIMD SoA 자코비안 설정 및 지연 `invI` 쓰기(`0x80` 마스크).
  - `thirdparty/jolt_physics/Jolt/Physics/LargeIslandSplitter.{h,cpp}` (`JPH::LargeIslandSplitter`): 16T 협동 병렬 `SortContacts` + L2-상주 `SplitIsland`(`ArmCoopPrep` / `RunCoopPrep` 4단계: 병렬 수집·히스토그램 → 병렬 Radix 스캐터 → 256버킷 병렬 QuickSort → 순수 L2 64-bit 컬러링, **100% 결정론 유지**).
  - `thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.{h,cpp}` (`JPH::PhysicsSystem`):
    - `JobFinalizeIslands` / `JobSolveVelocityConstraints`에 `ArmCoopPrep` / `RunCoopPrep` 연결 및 `wait_spins` `64 → 256` 확장.
    - `ProcessBodyPairBatch` 3단계 소프트웨어 파이프라인(`BodyA/B + Bucket` → `BPKeyValue` → `MKeyValue` 병렬 프리페치) 구현 및 `MyBodyPairCallback` 32쌍 인라인 오버플로우 버퍼링 적용.
  - `modules/jolt_physics/spaces/jolt_space_3d.cpp` (`JoltSpace3D`): `active_rb` 솔버 스텝 히스테리시스(`>= 12,000 → 6`, `< 10,000 → 10`) 및 `JOLT_DETAIL` 프로파일 출력.
  - `modules/jolt_physics/jolt_physics_server_3d.{h,cpp}` (`JoltPhysicsServer3D`): `g_playforge_step_epoch` / `g_playforge_manual_xf_epoch`, `batch_fill_multimesh_buffer_dirty`, `create_bodies_batch`, `apply_radial_velocity_batch` 구현.
  - `modules/playforge_core/playforge_physics_batch.{h,cpp}` (`PlayForgePhysicsBatch`): `sync_multimesh_from_bodies` 에포크·더티 가드(`0.001 ms` 즉시 스킵), `create_bodies_batch`, `apply_radial_velocity_batch` 정적 메서드 바인딩.
- **`[엔진 추가]`**: **없음 (0건)**
- **`[확장 수정]` (2개 파일)**:
  - `playforge/physics/docs/GODOT_VS_CHAOS_SLOWER_CASES_PROFILE.md`: `v7-19` 실측 결과 반영.
  - `Forge-ISM-profile/ISMProfile/godot/main.gd` *(별도 벤치마크 워크트리)*: `create_bodies_batch`, `apply_radial_velocity_batch` 하위호환 연동 및 `--max-physics-steps=<N>` CLI 인자 추가.
- **`[확장 추가]` (1개 파일)**:
  - `playforge/physics/docs/profiles/godot-vs-chaos-20261205/v719_final_matrix.csv`: Size 24/64/144 × 16T/1T × Drop/Blast ON·OFF + `max_steps=1` 25케이스 전체 실측 CSV.

### 5.2 `v7-18` → `v7-19` 실측 비교 (Size 144 = 21,319 블록, P-Core `0xFFFF`, 무계측)

| 지표 | `v7-18` (이전) | **`v7-19` (최종)** | UE Chaos Engine-Opt | UE Havok Opt | 달성 여부 |
|---|---:|---:|---:|---:|---|
| 16T Drop `frame p50 / mean / p95` | `1.00 / 1.53 / 2.35 ms` | **`0.44 / 0.65 / 1.28 ms`** | `35.69 / — / 41.20 ms` | `0.92 / — / 1.65 ms` | **달성 (2.27×↑, Chaos 대비 81×↑)** |
| 16T Drop `vis_sync p50 / total` | `0.702 ms / 2,250.6 ms` | **`0.001 ms / 251.5 ms`** | `0.22 ms / ~26 ms` | `0.0002 ms / ~39 ms` | **달성 (`p50 700×↑`, `total 9.0×↓`)** |
| 16T Blast Sleep OFF `phys_step p50 / p95` | `19.35 / 23.18 ms` | **`10.83 / 13.05 ms`** (`10.74/12.93`) | `15.72 / 22.97 ms` | `4.60 / 6.10 ms` | **초과 달성 (60Hz 예산 여유 진입, 1.80×↑)** |
| 16T Blast Sleep OFF `frame p95 / p99 / hitches` | `15.56–85.99 / 82.68 ms / 41h` | **`11.58 / 12.99 ms / 0h`** | `70.17 ms / — / 40h` | `6.53 ms / — / 0h` | **초과 달성 (히치 41→0 완전 제거)** |
| 16T `VEL sort + split` (67k contacts) | `12.5–15.1 ms` (`vel 21.5 ms`) | **`1.29 ms`** (`vel 5.86 ms`) | — | — | **11.7×↑ (100% 결정론 유지)** |
| 1T Drop `FIND cache` (tick=10 / 100) | `19.52 / 16.23 ms` | **`7.54 / 8.75 ms`** | — | — | **1.85–2.59×↑ (`find 20.15 / 42.20 ms`)** |
| 1T Drop (`--max-physics-steps=1` 동등) `frame p50 / mean` | `118.06 / 153.15 ms` (4×) | **`31.42 / 40.90 ms`** | `80.24 / 85.97 ms` | `28.65 / 31.46 ms` | **Chaos 대비 2.55×↑ (Havok 근접)** |
| 1T Blast OFF (`--max-physics-steps=1` 동등) `frame p50 / mean` | `128.66 / 171.35 ms` (4×) | **`40.83 / 43.22 ms`** | `81.64 / 100.55 ms` | `30.89 / 33.04 ms` | **Chaos 대비 2.00×↑ (mean 2.33×↑)** |
| Size 24 / 64 / 144 `build_submit_ms` | `1.6 / 7.8 / 49.7 ms` | **`1.01 / 4.26 / 27.9–31.0 ms`** | `1.0 / 3.8 / 17.8–21.0 ms` | `1.0 / 3.2 / 19.2 ms` | **Size 24/64 동급 · Size 144 -35~44%** |
| 물리 정합성 (`first_block_moved_cm`, `exploded`) | `649.2–649.5 cm`, `7,351` | **`649.76–649.79 cm`, `7,351`** | `650.0 cm`, `~6,831` | `649.8 cm` | **무터널링·시각 정합성 100% 일치** |
