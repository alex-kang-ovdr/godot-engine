# Havok Physics 2025.1.1 ↔ Jolt Physics 성능·히치·메모리 비교 리포트

- **브랜치/워크트리**: `Forge-HavokPhysics` (실험 기능 브랜치 · `experimental: true`, `integrateToTrunk: false`)
- **통합 방식**: **GDExtension (`PhysicsServer3DExtension`)** — Godot 4.7.2 공식 바이너리 소스 수정 없이 `HavokPhysicsServer3D` 동적 라이브러리로 물리 서버 완전 교체
- **측정 환경**:
  - CPU: `Intel(R) Core(TM) Ultra 7 265K` (20 threads)
  - GPU: `NVIDIA GeForce RTX 4070 Ti` (Vulkan Forward+, 1440×900, VSync off)
  - 엔진: `Godot 4.7.2-stable (official)`
  - 비교 대상:
    - **Jolt Physics** (Godot 4.7.2 내장, `max_bodies=65536`, `max_body_pairs=131072`, `max_contact_constraints=131072`)
    - **Havok Physics 2025.1.1 r1** (`forge/Godot/addons/playforge_havok_physics`, 20 워커 스레드, `bodyBufferCapacity=65536`, `motionBufferCapacity=65536`)
- **시나리오**: `Forge-ISM-profile`의 결정론적 복셀 지형(`seed=1337`, `size 24/48/96/144` → `629 / 2,410 / 9,428 / 21,319` 동적 리지드바디) + 60Hz 고정 스텝 300틱 2단계 결정론적 물리 폭파(틱 30 중앙 폭파 + 틱 150 양측 2차 폭파), 크기당 2회 반복.

---

## 1. 핵심 요약

1. **엔진 커스텀 없이 GDExtension 통합 성공**: `PhysicsServer3DExtension` 구현체(`HavokPhysicsServer3D`)로 Godot 4.7.2 공식 바이너리에 Havok 2025.1.1을 20스레드 병렬 파이프라인으로 완전 통합했습니다.
2. **100% 결정론 검증 통과**: 두 엔진 모두 `size 24 ~ 144(21,319 바디)` 전 구간에서 2회 반복 실행 시 틱 60·180·300의 1cm 양자화 위치 해시가 **100% 일치**했습니다.
3. **고부하(9,428 ~ 21,319 바디)에서 Havok의 뚜렷한 우위**:
   - **물리 틱 p50**: `size=96`에서 **1.34× 빠름**(13.90 → 10.40 ms), `size=144`에서 **1.27× 빠름**(30.07 → 23.62 ms). Havok 순수 C++ 스텝(충돌+솔버)은 21,319 바디 기준 **5.16 ms**(Collide 2.44 ms + Solve 2.29 ms)에 불과합니다.
   - **프레임 히치 (`size=144`)**: Jolt는 30ms 물리 틱으로 인해 60Hz catch-up 스파이럴에 빠져 `frame_p50 = 82.76 ms`(~12 FPS), 50ms 초과 심각 히치 **67.5회**가 발생한 반면, Havok은 `frame_p50 = 1.04 ms`, `frame_p95 = 16.16 ms`, 50ms 초과 히치 **6.0회(11.3× 감소)**로 유지했습니다.
   - **메모리 프로파일**: 동일 65,536 바디 상한 조건에서 Havok은 프로세스 Private Bytes 피크가 전 구간 **58 ~ 126 MB 더 낮았으며**(size 144 기준 1,162 MB vs Jolt 1,220 MB), 씬 해제 후 누수 없이 복구(`+0.64 MB` on warm repeat)되었습니다.
4. **소규모(629 ~ 2,410 바디)**: 두 엔진 모두 60Hz 예산 내 여유롭게 동작하며 히치 0회로 대등합니다.

---

## 2. 결정론 검증 결과 (2회 반복 상태 해시 일치)

| 크기 | 블록 수 | 지형 레이아웃 해시 | Jolt `hash_end` (rep0 / rep1) | Havok `hash_end` (rep0 / rep1) | 결정론 |
|---:|---:|---:|---|---|---|
| 24 | 629 | `711236125` | `1247904155` / `1247904155` | `2906108917` / `2906108917` | **양측 100% 일치** |
| 48 | 2,410 | `4078198733` | `3606000523` / `3606000523` | `2544036446` / `2544036446` | **양측 100% 일치** |
| 96 | 9,428 | `3827066910` | `265782276` / `265782276` | `1100377522` / `1100377522` | **양측 100% 일치** |
| 144 | 21,319 | `598475029` | `519827234` / `519827234` | `654704613` / `654704613` | **양측 100% 일치** |

---

## 3. 성능 비교 (2회 반복 평균, 낮을수록 좋음)

| 크기 | 블록 | 월드 빌드 (Jolt / Havok) | 물리 틱 p50 (Jolt / Havok) | Havok 순수 스텝 p50 (Collide + Solve) | 프레임 p50 (Jolt / Havok) | 프레임 p95 (Jolt / Havok) | 프레임 p99 (Jolt / Havok) |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 24 | 629 | 2.40 / 3.74 ms | 1.26 / 1.24 ms | 0.43 ms (0.21 + 0.19) | 0.19 / 0.19 ms | 0.33 / 0.34 ms | 1.00 / 0.87 ms |
| 48 | 2,410 | 5.37 / 3.85 ms | 3.66 / 3.13 ms | 0.93 ms (0.43 + 0.42) | 0.20 / 0.20 ms | 0.34 / 0.43 ms | 2.59 / 2.04 ms |
| 96 | 9,428 | 15.59 / 12.86 ms | 13.90 / 10.40 ms (**1.34×**) | 2.17 ms (1.04 + 0.93) | 0.25 / 0.25 ms | 0.65 / 0.62 ms | 10.26 / 6.24 ms (**1.64×**) |
| 144 | 21,319 | 33.41 / 27.58 ms (**1.21×**) | 30.07 / 23.62 ms (**1.27×**) | **5.16 ms** (2.44 + 2.29) | **82.76 / 1.04 ms** | **116.82 / 16.16 ms** (**7.2×**) | **139.75 / 43.56 ms** (**3.2×**) |

> **참고**: `물리 틱 p50`은 Godot `Performance.TIME_PHYSICS_PROCESS` 기준이며 물리 서버 스텝 + GDScript `MultiMesh` 트랜스폼 동기화(`sync_p50`: size 144 기준 Jolt 8.79 ms / Havok 8.00 ms)가 모두 포함됩니다.

---

## 4. 히치 / 스터터 프로파일 (2회 반복 평균)

| 크기 | 블록 | >16.67ms 프레임 (Jolt / Havok) | >33.33ms 프레임 (Jolt / Havok) | >50.0ms 프레임 (Jolt / Havok) | 프레임 최대 스파이크 (Jolt / Havok) | 폭파 직후 물리 스파이크 (Jolt / Havok) |
|---:|---:|---:|---:|---:|---:|---:|
| 24 | 629 | 0 / 0 | 0 / 0 | 0 / 0 | 3.49 / 3.21 ms | 3.30 / 0.86 ms |
| 48 | 2,410 | 0 / 0 | 0 / 0 | 0 / 0 | 8.79 / 6.08 ms | 10.48 / 4.82 ms |
| 96 | 9,428 | 3.5 / 1.5 | 0.5 / 0 | 0 / 0 | 34.10 / 29.21 ms | 30.06 / 31.30 ms |
| 144 | 21,319 | **81.5 / 45.0** | **79.0 / 10.0** (**7.9×**) | **67.5 / 6.0** (**11.3×**) | **139.75 / 87.72 ms** | 65.75 / 74.08 ms |

- **관찰**: 21,319개 바디가 한 틱에 동시 기상하는 1차 폭파 직후 순간 물리 스파이크는 Havok(74.1 ms)이 Jolt(65.8 ms)보다 약간 높으나, 이후 지속 시뮬레이션에서 Havok이 5.16 ms 순수 스텝으로 빠르게 수렴하면서 전체 프레임 히치(>33ms 7.9×, >50ms 11.3×)를 크게 줄였습니다.

---

## 5. 메모리 프로파일

| 크기 | 블록 | OS Private 피크 (Jolt / Havok) | 빌드 직후 증분 rep1 (Jolt / Havok) | 피크 증분 rep1 (Jolt / Havok) | Godot Static 피크 (Jolt / Havok) |
|---:|---:|---:|---:|---:|---:|
| 24 | 629 | 1,164.0 / 1,038.1 MB | +68.3 / +10.0 MB | +72.0 / +14.6 MB | 124.0 / 88.8 MB |
| 48 | 2,410 | 1,167.9 / 1,057.3 MB | +69.3 / +9.3 MB | +70.9 / +11.0 MB | 126.6 / 89.5 MB |
| 96 | 9,428 | 1,195.2 / 1,098.9 MB | +79.3 / +17.9 MB | +80.2 / +17.9 MB | 136.5 / 91.6 MB |
| 144 | 21,319 | **1,220.0 / 1,162.3 MB** | **+104.5 / +10.2 MB** | **+104.5 / +10.4 MB** | **153.1 / 95.1 MB** |

- Jolt는 `max_bodies=65536` 설정 시 스페이스당 고정 풀을 크게 선할당(약 68~104 MB)하고 해제 시 반납합니다.
- Havok은 `hkDynamicBlockStreamAllocator(16 MiB KEEP_BLOCKS)` + 자체 힙을 사용하며, 워밍업 이후(rep1) 추가 메모리 증분이 10~18 MB 수준으로 안정적이고, `size=144` 종료 후 잔여 증분이 `+0.64 MB`로 누수가 없습니다.

---

## 6. 1단계 최적화 적용 결과 — C++ 배치 동기화 브리지 (`--batch-sync`)

엔진 코어 타입(ABI)을 전혀 변경하지 않고, `playforge_havok_physics` GDExtension에 **`HavokPhysicsStats.sync_multimesh_from_bodies(multimesh_rid, body_rids, custom_data)`** 배치 동기화 API를 추가해 Jolt Physics와 Havok Physics 양쪽 모두에서 패치 전/후 효과를 실측했습니다.

- **Havok 경로**: `m_fast_bodies[rid]` O(1) 플랫 테이블 → `hknpWorld::getBodyTransform()` 직접 읽기 → 재사용 `PackedFloat32Array` 버퍼 연속 기록 → `RenderingServer::multimesh_set_buffer()` (Variant/가상함수/GDScript 루프 0회)
- **Jolt 경로**: C++ 타이트 루프에서 `PhysicsServer3D::body_get_state()` ptrcall 일괄 호출 → 재사용 `PackedFloat32Array` 기록 → `RenderingServer::multimesh_set_buffer()` (GDScript 루프·프로퍼티 조회 제거, 단 GDExtension 경계 `Variant` 박싱은 잔존)
- **결정론 & 시각 동일성 검증**: 패치 전·후 Jolt/Havok 전 구간(24/48/96/144) 상태 해시 **100% 동일**, `size=48` 틱 55 증거 스크린샷(`shot-*-batch-size48-t055.png`) 픽셀 수준 일치 확인.

### 6.1 동기화 시간 (`sync_p50_ms`, 2회 평균)

| 크기 | 블록 | Jolt 패치 전 → 후 | Jolt 개선 | Havok 패치 전 → 후 | Havok 개선 |
|---:|---:|---:|---:|---:|---:|
| 24 | 629 | 0.288 → **0.195 ms** | **1.48×** | 0.242 → **0.046 ms** | **5.3×** |
| 48 | 2,410 | 1.038 → **0.659 ms** | **1.58×** | 0.874 → **0.135 ms** | **6.5×** |
| 96 | 9,428 | 3.931 → **2.438 ms** | **1.61×** | 3.533 → **0.475 ms** | **7.4×** |
| 144 | 21,319 | 8.790 → **4.987 ms** | **1.76×** | 8.002 → **1.038 ms** | **7.7×** |

### 6.2 `size=144` (21,319 동적 바디) 체감 프레임·히치 전/후 비교 (2회 평균)

| 지표 | Jolt 패치 전 | **Jolt + Batch** | Jolt 개선 | Havok 패치 전 | **Havok + Batch** | Havok 개선 |
|---|---:|---:|---:|---:|---:|---:|
| `frame_mean_ms` | 80.56 ms | **20.42 ms** | **3.94× 빠름** | 5.09 ms | **0.63 ms** | **8.1× 빠름** |
| `frame_p50_ms` | 82.76 ms | **8.75 ms** | **9.46× 빠름** | 1.04 ms | **0.36 ms** | **2.9× 빠름** |
| `frame_p95_ms` | 116.82 ms | **89.01 ms** | **-23.8%** | 16.16 ms | **0.74 ms** | **21.8× 빠름** |
| `frame_p99_ms` | 139.75 ms | **116.57 ms** | **-16.6%** | 43.56 ms | **7.47 ms** | **5.8× 빠름** |
| `hitch > 16.67ms` | 81.5회 | 89.0회 | catch-up 완화 | 45.0회 | **6.5회** | **6.9× 감소** |
| `hitch > 33.33ms` | 79.0회 | **60.5회** | **-23.4%** | 10.0회 | **2.0회** | **5.0× 감소** |
| `hitch > 50.0ms` | 67.5회 | **40.5회** | **-40.0%** | 6.0회 | **1.0회** | **6.0× 감소** |

> **Jolt 추가 개선 시사점**: 현재 GDExtension 경계에서는 Jolt도 `body_get_state()` C++ 배치 호출만으로 `frame_mean` **3.94×**, `frame_p50` **9.46×**, 50ms 초과 히치 **40% 감소** 효과를 얻었습니다. 동일한 배치 함수를 커스텀 포크의 `modules/playforge_core/`에 직접 배치해 `PhysicsServer3D` 내부 트랜스폼을 `Variant` 박싱 없이 직접 읽은 결과는 아래 7절에서 확인합니다.

---

## 7. 2단계 최적화 적용 결과 — 커스텀 Godot 포크 코어 패치 (`jolt-custom-batch` / `havok-custom-batch`)

커스텀 Godot 포크(`d:\Github\GoDotProjects\godot-engine`, 브랜치 `Forge-godot-engine`)에 **ABI 불변(Variant·Vector3·Transform3D 메모리 레이아웃 변경 없음)·멀티플랫폼 호환** 코어 패치 4종을 적용하고 `template_release` 바이너리를 빌드해 **Jolt Physics가 커스텀 엔진에서 얼마나 개선되는지**, 그리고 **Havok Physics 2025.1.1과 비교해 어떤 위치에 도달하는지** 동일 결정론 시나리오(`seed=1337`, 300틱, 2회 반복)로 검증했습니다.

### 7.1 적용한 커스텀 엔진 패치 4종

1. **Jolt 네이티브 락프리 `JPH::JobSystemThreadPool` 전환** (`modules/jolt_physics/jolt_physics_server_3d.{h,cpp}`, `spaces/jolt_job_system.cpp`)
   - 데스크톱/모바일(`!defined(WEB_ENABLED)`)에서 Godot `WorkerThreadPool` 래퍼와 전역 `SpinLock`(`timings_lock`) 경합을 우회하고 Jolt 고유의 락프리 work-stealing 큐(`JPH::JobSystemThreadPool`)를 직접 구동합니다. (웹/WASM은 기존 `JoltJobSystem` 유지, 디버그 타이밍 락은 `EngineDebugger::is_profiling("servers")` 활성화 시에만 기록)
2. **`JoltSpace3D::_pre_step` 활성 바디 루프 병렬화** (`modules/jolt_physics/spaces/jolt_space_3d.cpp`)
   - 매 물리 틱 단일 스레드로 순회하던 활성 바디 전처리(`_pre_step`)를 활성 리지드바디 512개 이상일 때 256바디 청크 단위로 `WorkerThreadPool::add_group_task` 병렬 실행합니다.
3. **`PhysicsServer3D::batch_fill_multimesh_buffer` + `PhysicsServer3DWrapMT` 포워딩 + `PlayForgePhysicsBatch` 무박싱 동기화** (`servers/physics_3d/physics_server_3d.{h,cpp}`, `physics_server_3d_wrap_mt.h`, `modules/jolt_physics/jolt_physics_server_3d.cpp`, `modules/playforge_core/playforge_physics_batch.{h,cpp}`)
   - `JoltPhysicsServer3D::batch_fill_multimesh_buffer()`가 `Variant`/`Transform3D` 박싱과 가상함수 디스패치 없이 `JPH::Body::GetWorldTransform()`에서 `MultiMesh` 16-float 스트라이드 버퍼로 직접 기록하며, 2,048바디 이상일 때 512바디 청크로 멀티스레드 병렬 패킹합니다.
   - `PhysicsServer3DWrapMT` 래퍼가 해당 가상함수를 내부 `physics_server_3d`로 직접 포워딩하도록 연결했습니다.
4. **무분기(branchless) `AABB::intersects_convex_shape` / `inside_convex_shape`** (`core/math/aabb.h`)
   - 절두체 평면마다 3축 분기로 `min/max` 꼭짓점을 고르던 루프를 `center·normal + half_extents·|normal|` 무분기 내적으로 치환했습니다.

### 7.2 6종 구성 전 구간 동기화 시간 (`sync_p50_ms`, 2회 평균)

| 크기 | 블록 | Jolt 기본 | Jolt + GDExt Batch | **Jolt + 커스텀 포크 (2단계)** | Havok 기본 | Havok + GDExt Batch | **Havok + 커스텀 포크 (2단계)** |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 24 | 629 | 0.288 ms | 0.195 ms | **0.090 ms (3.2×)** | 0.242 ms | 0.046 ms | **0.046 ms (5.3×)** |
| 48 | 2,410 | 1.038 ms | 0.659 ms | **0.226 ms (4.6×)** | 0.874 ms | 0.135 ms | **0.130 ms (6.7×)** |
| 96 | 9,428 | 3.931 ms | 2.438 ms | **0.577 ms (6.8×)** | 3.533 ms | 0.475 ms | **0.430 ms (8.2×)** |
| 144 | 21,319 | 8.790 ms | 4.987 ms | **1.098 ms (8.0×)** | 8.002 ms | 1.038 ms | **0.943 ms (8.5×)** |

### 7.3 `size=96` (9,428 동적 바디) 6종 구성 종합 비교 (2회 평균)

| 지표 (`size=96`, 9,428 바디) | Jolt 기본 | Jolt + 1단계 | **Jolt + 2단계 커스텀** | Havok 기본 | Havok + 1단계 | **Havok + 2단계 커스텀** |
|---|---:|---:|---:|---:|---:|---:|
| `build_ms` | 15.59 ms | 15.64 ms | **12.14 ms (-22%)** | 12.86 ms | 12.80 ms | **11.08 ms** |
| `sync_p50_ms` | 3.931 ms | 2.438 ms | **0.577 ms (6.8×)** | 3.533 ms | 0.475 ms | **0.430 ms (8.2×)** |
| `phys_p50_ms` | 13.90 ms | 11.79 ms | **10.88 ms (-22%)** | 10.40 ms | 6.24 ms | **8.73 ms** |
| `phys_p95_ms` (폭파 피크) | 30.06 ms | 29.26 ms | **23.41 ms (-22%)** | 31.30 ms | 32.43 ms | **28.38 ms** |
| `frame_p99_ms` | 10.26 ms | 8.52 ms | **5.87 ms (1.75×)** | 6.24 ms | 2.98 ms | **3.55 ms** |
| `frame_max_ms` | 34.10 ms | 26.96 ms | **12.96 ms (2.63×)** | 29.21 ms | 26.45 ms | **11.26 ms (2.59×)** |
| `hitch > 16.67ms` | 3.5회 | 2.5회 | **0회 (히치 완전 제거)** | 1.5회 | 1.5회 | **0회 (히치 완전 제거)** |
| `mem_delta_peak_mb` | 83.36 MB | 82.06 MB | **57.33 MB (-31%)** | 28.21 MB | 33.47 MB | **17.30 MB (rep1: 4.47)** |
| 결정론 해시 (`state_hash_end`) | `265782276` | `265782276` | **`265782276` (100% 일치)** | `1100377522` | `1100377522` | **`1100377522` (100% 일치)** |

### 7.4 `size=144` (21,319 동적 바디) 6종 구성 종합 비교 (2회 평균)

| 지표 (`size=144`, 21,319 바디) | Jolt 기본 | Jolt + 1단계 | **Jolt + 2단계 커스텀** | Havok 기본 | Havok + 1단계 | **Havok + 2단계 커스텀** |
|---|---:|---:|---:|---:|---:|---:|
| `build_ms` | 33.41 ms | 32.49 ms | **28.01 ms (-16%)** | 27.58 ms | 29.14 ms | **25.06 ms** |
| `sync_p50_ms` | 8.790 ms | 4.987 ms | **1.098 ms (8.0×)** | 8.002 ms | 1.038 ms | **0.943 ms (8.5×)** |
| `phys_p50_ms` | 30.07 ms | 33.99 ms | **26.92 ms (-10.5%)** | 23.62 ms | 20.29 ms | **20.11 ms** |
| `phys_p95_ms` (폭파 피크) | 65.75 ms | 63.38 ms | **54.24 ms (-17.5%)** | 74.08 ms | 75.93 ms | **73.64 ms** |
| `frame_mean_ms` | 80.56 ms | 20.42 ms | **1.46 ms (55.2×)** | 5.09 ms | 0.63 ms | **0.77 ms** |
| `frame_p50_ms` | 82.76 ms | 8.75 ms | **0.40 ms (206.9×)** | 1.04 ms | 0.36 ms | **0.40 ms** |
| `frame_p95_ms` | 116.82 ms | 89.01 ms | **9.31 ms (12.5×)** | 16.16 ms | 0.74 ms | **1.04 ms** |
| `frame_p99_ms` | 139.75 ms | 116.57 ms | **17.39 ms (8.0×)** | 43.56 ms | 7.47 ms | **8.55 ms** |
| `hitch > 16.67ms` | 81.5회 | 89.0회 | **38.5회 (-52.8%)** | 45.0회 | 6.5회 | **7.0회** |
| `hitch > 33.33ms` | 79.0회 | 60.5회 | **19.5회 (4.1× 감소)** | 10.0회 | 2.0회 | **2.0회** |
| `hitch > 50.0ms` | 67.5회 | 40.5회 | **9.0회 (7.5× 감소)** | 6.0회 | 1.0회 | **1.0회** |
| `mem_delta_peak_mb` | 102.20 MB | 97.15 MB | **71.05 MB (-30.5%)** | 38.20 MB | 49.85 MB | **33.64 MB (rep1: 10.04)** |
| 결정론 해시 (`state_hash_end`) | `519827234` | `519827234` | **`519827234` (100% 일치)** | `654704613` | `654704613` | **`654704613` (100% 일치)** |

### 7.5 결론 및 아키텍처 권장사항

1. **커스텀 포크 패치로 Jolt Physics가 극적으로 개선됨**:
   - **9,428 동적 바디(`size=96`)**: Jolt의 프레임 최대 시간이 `34.10 ms → 12.96 ms`로 줄어 **16.67ms 초과 히치가 0회**가 되었으며, 폭파 직후 물리 스파이크(`23.41 ms`)는 오히려 Havok(`28.38 ms`)보다 낮습니다.
   - **21,319 동적 바디(`size=144`)**: 기본 Jolt에서 발생하던 60Hz catch-up 스파이럴(`frame_p50 = 82.76 ms`)이 완전히 해소되어 **`frame_p50 = 0.40 ms`(207× 개선), `frame_p95 = 9.31 ms`(12.5× 개선), 50ms 초과 심각 히치 7.5× 감소(67.5 → 9.0회), 메모리 피크 증분 30.5% 감소(102.2 → 71.1 MB)**를 달성했습니다.
   - **결정론 100% 보존**: 락프리 `JobSystemThreadPool`과 병렬 `_pre_step`, 병렬 배치 동기화를 적용한 뒤에도 전 구간(24/48/96/144) 상태 해시가 기존 Jolt와 비트 단위로 동일합니다.
2. **Havok Physics vs 패치된 Jolt Physics의 역할 분담**:
   - **웹(WASM) · 모바일(Android/iOS) · 일반 3D 게임(~1만 동적 바디 이하)**: 추가 바이너리 용량 **0 MB**, MIT 오픈소스, 멀티플랫폼 호환을 유지하면서 히치 0회(`size=96`)를 달성한 **2단계 커스텀 엔진 Jolt Physics + `PlayForgePhysicsBatch`**가 최적의 기본 엔진입니다.
   - **PC/콘솔 초대규모 파괴 시뮬레이션(2만+ 동적 충돌 바디 지속 활성)**: 21,319 바디에서도 `frame_p95 = 1.04 ms`, `hitch > 50ms = 1.0회`, 순수 물리 스텝 `5.68 ms`를 유지하는 **Havok Physics 2025.1.1 GDExtension 플러그인**이 여전히 가장 높은 상한선을 제공합니다.

---

## 8. 3단계 최적화 적용 결과 — Jolt AVX2/FMA SIMD · `ContactListener` 락프리/Fast-Path · 경량 4B 옥타헤드럴 GSK 워밍업 (`jolt-stage3-clean`)

2단계 커스텀 포크에 이어, `Forge-godot-engine`에 아래 3단계 패치를 단계별 커밋으로 적용하고 `Box(size=24/48/96/144)` 및 `32정점 ConvexHull(size=48/96)`로 A/B 및 순수 타이밍을 검증했습니다.

1. **P0-2 (`70892ae8`) — x86_64 데스크톱 Jolt AVX2/FMA/SSE4.2 SIMD 활성화** (`modules/jolt_physics/SCsub`): MSVC `/arch:AVX2` / GCC·Clang `-mavx2 -mfma -msse4.2 -mlzcnt -mbmi` 적용.
2. **P0-1 + P0-3 (`c9050da1`) — `JoltContactListener3D` 락프리 & Fast-Path** (`modules/jolt_physics/spaces/jolt_contact_listener_3d.{h,cpp}`): `OnContactRemoved`의 20스레드 전역 `write_mutex` 2중 경합을 `atomic<bool>` 가드로 우회하고, `OnContactAdded`/`OnContactPersisted`에서 `IsSensor()`·`GetUserData()` 단일 역참조 및 대칭 레이어 fast-path 적용.
3. **경량 4B 옥타헤드럴 GSK 하이브리드 워밍업 (`e7a83dd7`)** (`thirdparty/jolt_physics/...`, `modules/playforge_core/playforge_physics_batch.{h,cpp}`): `CachedBodyPair`를 32B로 유지하면서 무-`sqrt` 4바이트 옥타헤드럴 분리/관통축을 저장해 `BodyPairContactCache` 미스 페어를 워밍업(Mode 2 기본 활성, 런타임 `0/1/2` A/B 전환 및 협역 계측 API 제공).

### 8.1 단계별 Jolt 진화 vs Havok 2025.1.1 (`size=96` / `size=144`, 순수 타이밍, 2회 평균)

| 지표 | Jolt 기본 | Jolt 2단계 | **Jolt 3단계 (AVX2+P0+4B GSK)** | Havok 2025.1.1 (커스텀) |
|---|---:|---:|---:|---:|
| `size=96` `phys_p50_ms` | 13.90 ms | 10.88 ms | **7.469 ms (-46.3%, Havok 추월)** | 8.73 ms |
| `size=96` `hitch > 16.67ms` | 3.5회 | **0회** | **0회** | **0회** |
| `size=144` `phys_p50_ms` | 30.07 ms | 26.92 ms | **16.627 ms (-44.7%, Havok 추월)** | 20.11 ms |
| `size=144` `phys_p95_ms` (폭파 피크) | 65.75 ms | 54.24 ms | **56.38 ms** | 73.64 ms |
| `size=144` `frame_p50_ms` | 82.76 ms | 0.40 ms | **0.390 ms (212×)** | 0.395 ms |
| `size=144` `frame_p95_ms` | 116.82 ms | 9.31 ms | **8.82 ms (13.2×)** | 1.04 ms |
| `size=144` `frame_p99_ms` | 139.75 ms | 17.39 ms | **15.77 ms (8.9×, 60Hz 이내)** | 8.55 ms |
| `size=144` `hitch > 16.67ms` | 81.5회 | 38.5회 | **28.5회 (-65.0%)** | 7.0회 |
| `size=144` `hitch > 33.33ms` | 79.0회 | 19.5회 | **12.0회 (6.6× 감소)** | 2.0회 |
| `size=144` `hitch > 50.0ms` | 67.5회 | 9.0회 | **4.0회 (16.9× 감소)** | 1.0회 |

### 8.2 Narrow-Phase CPU A/B 계측 (`np_cpu_ms`, 2회 평균)

| 시나리오 | 2단계 (SSE2, Mode 0) | 3단계 AVX2+P0 (Mode 0) | **3단계 AVX2+P0 + 4B GSK (Mode 2)** | 개선율 |
|---|---:|---:|---:|---:|
| **Box `size=96`** (9,428) | 15,245 ms | 11,182 ms (-26.7%) | **11,061 ms** | **-27.4%** |
| **Box `size=144`** (21,319) | 38,091 ms | 26,945 ms (-29.3%) | **26,931 ms** | **-29.3%** |
| **ConvexHull 32정점 `size=96`** | 18,253 ms | 14,869 ms (-18.5%) | **14,873 ms** (EPA **-20.4%**) | **-18.5%** |

---

## 9. 웹(WASM) 수정 전/후 프로파일링 및 웹·안드로이드 런타임 용량 추적 (`Forge-Refactoring-Physics`)

모바일·웹 타깃에서도 용량 증가를 최소화하면서 물리 성능을 끌어올리기 위해 `Forge-Refactoring-Physics` 브랜치에 아래 패치를 적용하고, **공식 4.7.2(수정 전)** → **3단계** → **4B단계**의 성능과 런타임 바이너리 용량 변화를 지속적으로 추적했습니다.

1. **웹 싱글스레드(`WEB_ENABLED && !THREADS_ENABLED`) `JPH::JobSystemSingleThreaded` 직결** (`modules/jolt_physics/jolt_physics_server_3d.cpp`)
2. **모바일/웹 Jolt 핫 6개 파일만 `-O3` 승격** (`modules/jolt_physics/SCsub`: `PhysicsSystem.cpp`, `BoxShape.cpp` *(4B 추가)*, `ConvexShape.cpp`, `ContactConstraintManager.cpp`, `BroadPhaseQuadTree.cpp`, `QuadTree.cpp` — 나머지 124개 Jolt 파일은 `-Os`/`-Oz` 유지)
3. **4B단계 해석적 15축 민코프스키 Box-vs-Box SAT + L2 `SortContacts`** — 단일 스레드 WASM에서도 GJK/EPA 대신 직접 SAT 경로를 타고 `SortContacts` 캐시 미스를 줄여 추가 성능 향상을 확보했습니다.

### 9.1 웹(Chrome WebGL2 · WASM SIMD128 `nothreads`) 단계별 실측

| 규모 (동적 바디) | 지표 | 공식 4.7.2 (수정 전) | 3단계 커스텀 (`a86f1aa6`) | **4B단계 커스텀 (SAT+Sort)** | 공식 대비 개선 |
|---|---|---:|---:|---:|---:|
| **`size=24` (629)** | `sync_p50` / `phys_p50` / `phys_p95` | 0.50 / 5.40 / 33.30 ms | 0.10 / **2.20** / **5.50 ms** | **0.10 / 2.60 / 14.80 ms** | **5.0× / 2.08× / 2.25×** |
| **`size=48` (2,410)** | `sync_p50` / `phys_p50` / `phys_p95` | 2.50 / 16.10 / — ms | 0.30 / 9.40 / — ms | **0.30 / 7.50 / 20.00 ms** | **8.3× / 2.15× (-53.4%)** |
| **`size=96` (9,428)** | `sync_p50` / `phys_p50` / `frame_p50` | 4.90 / 72.50 / 203.70 ms | 0.60 / 43.40 / 122.40 ms | **0.90 / 40.40 / 125.70 ms** | **5.4× / 1.79× (-44.3%)** |
| **결정론 해시** | `size=96` (`state_hash_end`) | `265782276` | `265782276` (PC 일치) | **`4251236037` (PC 4P-core x86_64 AVX2와 비트 100% 일치)** | **크로스플랫폼 100% 일치** |

### 9.2 웹 WASM · 안드로이드 ARM64 런타임 용량 추적 (지속 관찰 기준선)

| 타깃 런타임 | 지표 | 공식 4.7.2 (기준) | 3단계 (`a86f1aa6` / `0c65b1f3`) | **4B단계 (현재)** | 공식 대비 증감 | 변화 원인 (실측 검증) |
|---|---|---:|---:|---:|---:|---|
| **Web `index.wasm`** (`nothreads`, SIMD128) | Raw | 39,514,754 B (37.68 MiB) | 29,909,562 B (28.52 MiB) | **29,923,513 B (28.54 MiB)** | **-9.59 MB (-24.3%)** | 3단계→4B 증분은 **`+13,951 B` (+13.6 KB, +0.047%)**: `BoxShape::sCollideBoxVsBox` SAT + `-O3` 승격 + 64-bit `LargeIslandSplitter` + `SortContacts` + `JoltTempAllocator` 자동 증설 |
| | Gzip-9 | 10,153,810 B (9.68 MiB) | 9,294,628 B (8.86 MiB) | **9,298,998 B (8.87 MiB)** | **-855 KB (-8.4%)** | 3단계→4B `+4,370 B` |
| | **Brotli-9** | 7,996,785 B (7.63 MiB) | 7,486,369 B (7.14 MiB) | **7,486,373 B (7.14 MiB)** | **-510 KB (-6.4%)** | 3단계→4B **`+4 B` (실질 0 B 증가)** — 실제 CDN 전송 용량 변동 없음 |
| **Android ARM64 `libgodot_android.so`** | Raw | 71,114,944 B (67.82 MiB) | *(참고: 59,143,424 B\*)* | **61,861,744 B (59.00 MiB)** | **-9.25 MB (-13.0%)** | **순차 클린 빌드 기준선**. `-Os` + OpenXR/WebXR/MobileVR/Camera 제거로 공식 대비 `-9.25 MB` 순감. 4B 자체 Jolt `.text` 증분은 `BoxShape.o` 전체 14.3 KB 포함 **~+15~20 KB** 수준 |
| | **APK 압축(Deflate-9)** | 24,023,949 B (22.91 MiB) | *(참고: 20,304,778 B\*)* | **21,362,592 B (20.37 MiB)** | **-2.66 MB (-11.1%)** | 동일 (APK 설치 용량 순감) |

> **\* Android 3단계(59.14 MB) → 4B단계(61.86 MB, +2.59 MiB) 차이 원인 검증 결과**: `task-965` 로그와 `modules/modules_enabled.gen.h` 대조 결과, 3단계 측정 당시 Web WASM과 Android ARM64 빌드를 동일 체크아웃에서 병렬 실행하면서 Web(`vulkan=False`)이 생성한 `modules_enabled.gen.h`(`MODULE_GLSLANG_ENABLED` 미정의)를 Android가 그대로 사용해 `rendering_device.cpp`의 GLSLang 경로와 `libmodule_glslang.a`(6.26 MB)가 `-Wl,--gc-sections`로 탈락한 경합 아티팩트였습니다. 4B단계에서 Web→Android **순차 클린 빌드**로 교정해 Vulkan/GLSLang이 온전히 링크된 **`61,861,744 B`(Deflate-9 `21,362,592 B`)**을 안드로이드 정식 추적 기준선으로 확정했습니다. (향후 동일 체크아웃에서 서로 다른 플랫폼 SCons 빌드를 병렬 실행하지 않도록 운영 규칙화)

---

## 10. 4단계 / 4B단계 최적화 및 동종 4코어(4 P-core) 비교 실측 (`Forge-Refactoring-Physics`)

3단계(20스레드)에서 Jolt는 `phys_p50`에서 Havok을 추월했으나, **21,319 동적 바디 폭파의 `frame_p95` 히치**에서는 여전히 Havok이 앞섰습니다. 중·저사양 실기기 기준 공정 비교를 위해 **동종 4코어(4 P-core)** 환경에서 병목의 근본 원인을 분석하고 4단계·4B단계 패치를 설계·검증했습니다.

### 10.1 공정 측정 보정 — Arrow Lake 하이브리드 토폴로지 (`0x0F` vs `0x3C0`)

- `GetSystemCpuSetInformation` 실측 결과, `Core Ultra 7 265K`의 논리 코어는 P-core와 E-core가 교차 배치되어 있습니다:
  - **P-core (8개)**: `CPU 0, 1, 6, 7, 8, 9, 18, 19`
  - **E-core (12개)**: `CPU 2, 3, 4, 5, 10, 11, 12, 13, 14, 15, 16, 17`
- 흔히 쓰는 `0x0F`(CPU 0~3) 마스크는 **2 P-core + 2 E-core 하이브리드**가 되어 메인 스레드가 E-core에 배정될 때마다 ~1.7× 편차가 발생했습니다.
- 따라서 **OS 인터럽트(CPU 0)까지 배제한 동종 4 P-core 마스크 `0x3C0` (CPU 6, 7, 8, 9)**에 고정하고, Jolt(`JoltPhysicsServer3D`)와 Havok(`HavokPhysicsServer3D`) 양쪽에 `PLAYFORGE_PHYSICS_THREADS=4` + 프로세스 Affinity 팝카운트 상한을 동일 적용했습니다.

### 10.2 적용한 4단계 / 4B단계 패치 5종 (`PLAYFORGE_JOLT_STAGE4`, 기본 `31` = 전체 활성)

| 비트 | 패치 | 대상 파일 | 설계 요점 및 실측 교훈 |
|---:|---|---|---|
| bit 0 (`1`) | **`JoltTempAllocator` 스텝 간 자동 증설** | `modules/jolt_physics/spaces/jolt_temp_allocator.{h,cpp}` | 고정 32 MiB를 초과할 때 스텝 내부 fallback `malloc/free` 경합 대신, 스텝 경계(`top == 0`)에서 2배수로 최대 128 MiB까지 자동 증설 |
| bit 1 (`2`) | **`LargeIslandSplitter` 64-bit 63색 + `cBatchSize=64`** | `thirdparty/jolt_physics/Jolt/Physics/LargeIslandSplitter.{h,cpp}` | `SplitMask`를 `uint32`(31색)→`uint64`(63색)로 확장해 거대 폭파 아일랜드의 직렬 꼬리(`non-parallel split`)를 절반으로 축소하고, 배치 크기를 `16→64`로 키워 워커 간 atomic 경합 4× 감소 |
| bit 2 (`4`) | **초대규모(`>=12,000` 활성 바디) 적응형 속도 반복** | `modules/jolt_physics/spaces/jolt_space_3d.{h,cpp}` | 12,000 활성 바디 이상에서만 `vel=6 / pos=2` 적용(11,999 이하 100% stock `10/2` 비트 일치). *실험 교훈*: `pos=2→1` 축소는 미세 관통 진동으로 슬립 진입을 깨뜨려 `size=96` settle이 2.8× 악화(`8.87→24.62 ms`)했고, `vel=4`는 `size=144` tail 수렴을 늦춰 모두 기각 |
| bit 3 (`8`) | **해석적 15축 민코프스키 둥근 박스 SAT (`sCollideBoxVsBox`)** | `thirdparty/jolt_physics/Jolt/Physics/Collision/Shape/BoxShape.{h,cpp}` | Box-vs-Box에서 GJK/EPA + 가상 `GetSupportingFace` 대신 Box 1 로컬 프레임 15축 해석적 SAT + 인라인 면 클리핑을 직접 수행. *핵심 버그 수정*: Jolt `BoxShape`는 `mConvexRadius=0.04m` 둥근 모서리이므로 날카로운 OBB SAT는 대각 인접 복셀에서 `+47,584`개 유령 접촉을 유발 → 6연산 민코프스키 조기 기각과 정확한 둥근 엣지 분리식 `(fabs(tp)-(ra_in+rb_in))*inv_len - cr_sum`을 추가해 틱 0 접촉 수 **`36,789 == 36,789` 정확 일치** 달성 |
| bit 4 (`16`) | **L2 캐시 슈와츠안 `ContactConstraintManager::SortContacts`** | `thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.cpp` | `count >= 64`일 때 `{ uint64 mSortKey; uint32 mIdx; }`를 `thread_local`(싱글스레드 WASM은 `static`) 연속 버퍼에 패킹해 정렬(100% 비트 일치). 거대 접촉 배열 간접 참조 캐시 미스 제거 |

> **환경변수 게이트 서브페이즈 프로파일러(`PLAYFORGE_JOLT_PROFILE=1`)**: 기본값 꺼짐(오버헤드 0)으로 `PhysicsSystem.cpp` 배리어 시각(`find`, `fin`, `vel`, `int`, `pos`, `rest`)과 아일랜드/접촉/슬립 수를 출력해 실측 기반 최적화를 수행했습니다.

### 10.3 동종 4 P-core (`0x3C0` · 4스레드 · `--batch-sync`) 전 구간 비교 (2회 평균)

| 규모 (바디) | 구성 | `phys_mean` | `phys_p50` | `phys_p95` | `frame_mean` | `frame_p50` | `frame_p95` | `hitch >16 / >33 / >50ms` | 결정론 해시 (2회 일치) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| **`size=48`** (2,410) | Jolt 3단계 (`STAGE4=0`) | 6.81 ms | 6.00 ms | 12.71 ms | 0.60 ms | 0.33 ms | 1.44 ms | 0.0 / 0.0 / 0.0 | `3606000523` |
| | Jolt 4단계 Bit-Exact (`3`) | 4.32 ms | 3.30 ms | **9.21 ms** | 0.55 ms | 0.26 ms | 1.48 ms | 0.0 / 0.0 / 0.0 | `3606000523` (비트 일치) |
| | **Jolt 4B단계 Full (`31`)** | **4.18 ms** | **3.03 ms (-49.5%)** | 9.32 ms | 0.55 ms | **0.25 ms** | 1.50 ms | 0.0 / 0.0 / 0.0 | `734334350` |
| | Havok 2025.1.1 (4P) | 3.93 ms | 2.50 ms | 10.55 ms | 0.52 ms | 0.25 ms | 1.46 ms | 0.0 / 0.0 / 0.0 | `2544036446` |
| **`size=96`** (9,428) | Jolt 3단계 (`STAGE4=0`) | 17.32 ms | 14.42 ms | 34.02 ms | 1.20 ms | 0.27 ms | 8.98 ms | 8.0 / 1.0 / 0.0 | `265782276` |
| | Jolt 4단계 Bit-Exact (`3`) | **15.89 ms** | 13.29 ms | **30.13 ms** | 1.12 ms | 0.27 ms | 8.14 ms | **3.5 / 0.0 / 0.0** | `265782276` (비트 일치) |
| | **Jolt 4B단계 Full (`31`)** | 17.72 ms | **13.21 ms** | 35.32 ms | **1.08 ms** | 0.28 ms | **7.30 ms (-18.7%)** | 5.0 / 0.5 / 0.0 | `4251236037` |
| | Havok 2025.1.1 (4P) | 18.45 ms | 11.90 ms | 44.99 ms | 0.96 ms | 0.33 ms | 4.82 ms | 5.5 / 1.5 / 0.0 | `1100377522` |
| **`size=144`** (21,319) | Jolt 3단계 (`STAGE4=0`) | 46.32 ms | 41.32 ms | 72.39 ms | 42.76 ms | 16.06 ms | 139.45 ms | 82.0 / 67.0 / 61.0 | `519827234` |
| | Jolt 4단계 Bit-Exact (`3`) | 44.06 ms | 40.92 ms | 75.85 ms | 26.99 ms | 1.51 ms | 116.92 ms | 79.5 / 62.5 / 55.5 | `519827234` (비트 일치) |
| | Jolt 4단계 Final (`7`) | 43.92 ms | 40.37 ms | **65.72 ms** | 28.12 ms | 7.30 ms | 116.25 ms | 82.0 / 62.5 / 58.0 | `2376585130` |
| | Jolt 4B단계 Bit-Exact (`19`) | **43.67 ms** | **40.16 ms** | 69.76 ms | 26.17 ms | 1.35 ms | 117.04 ms | **77.5** / 63.5 / 57.5 | `519827234` (비트 일치) |
| | **Jolt 4B단계 Full (`31`)** | 44.85 ms | 41.54 ms | 77.53 ms | **21.04 ms (-50.8%)** | **0.86 ms (-94.6%, 18.7×)** | **99.37 ms (-28.7%)** | 81.5 / **61.5 / 53.5** | `2816533075` |
| | Havok 2025.1.1 (4P) | 40.05 ms | 27.41 ms | 117.47 ms | 3.09 ms | 0.45 ms | 13.92 ms | 35.0 / 11.5 / 9.0 | `654704613` |

### 10.4 `size=144` 서브페이즈 실측과 남은 `frame_p95` 격차의 구조적 원인

1. **4B단계의 실측 성과 (4 P-core `size=144`)**:
   - **협역 충돌(`find`) -15% ~ -32% 단축**: `BoxShape::sCollideBoxVsBox` 적용 후 틱 120 `12.35 → 8.38 ms`, 틱 200 `11.14 → 8.56 ms`, 틱 300 `17.44 → 14.64 ms`.
   - **60Hz 예산(16.67 ms) 돌파 — 연속 150틱(틱 50~200) 전원 16.67 ms 이하**: 틱 120~200 단일 스텝이 `18.0~21.7 ms → 11.3~15.8 ms`로 떨어지며 `blast2(틱 150~209)` 평균 `-31.2%` (`35.98 → 24.75 ms`), `frame_p50` **18.7× 단축(`16.06 → 0.86 ms`)**, `frame_mean` **-50.8% (`42.76 → 21.04 ms`)**, `frame_p95` **-28.7% (`139.45 → 99.37 ms`)** 달성.
   - **정렬·배치 경합 해소(`SortContacts` + `cBatchSize=64`)**: 100% 비트 일치 조건(`STAGE4=19`)만으로도 틱 300 솔버 `vel` 구간이 `23.40 → 19.41 ms` (`-4.0 ms`) 단축.
   - **피크 물리 스파이크(`phys_p95`) 전 구간 Havok 우위**: 4 P-core 기준 `size=48` (`9.32 vs 10.55 ms`), `size=96` (`35.32 vs 44.99 ms`), `size=144` (`77.53 vs 117.47 ms`) 전 구간에서 Jolt가 Havok보다 낮은 피크 물리 시간을 기록했습니다.
2. **왜 틱 210~299에서 Havok이 여전히 `frame_p95` 우위인가 (16.67ms 절벽 + 아일랜드 슬립)**:
   - 2차 폭파 직후 파편이 바닥에 안착하는 후반부(틱 210~299)에 **Havok은 바디 단위 비활성화(`hknpDeactivationManager`)**로 정지한 바디부터 즉시 슬립시켜 단일 스텝이 `16.67 ms` 아래로 내려가는 반면, **Jolt는 아일랜드 단위 전원 조건(`all_can_sleep &= ...`)**을 요구해 거대 접촉 아일랜드 안에 단 1개의 바디만 움직여도 17,000+ 바디 전체가 깨어 있어 단일 스텝이 `35~48 ms`에 머뭅니다.
   - Godot 고정 60Hz 루프는 물리 스텝이 `16.67 ms`를 넘기면 한 렌더 프레임에 최대 8회(`max_physics_steps_per_frame`) 물리 스텝을 몰아서 실행하는 "16.67 ms 절벽"을 유발하므로, `size=144` 후반부에서 `frame_p95`가 증폭됩니다.
   - **회귀 테스트 검증**: `playforge/tests/run.py --only jolt_api,jolt_determinism,jolt_contacts` 실행 결과 **41 pass / 0 fail (ALL GREEN)** 통과 (`test_jolt_api.gd`에 Box+Cylinder 혼합 파일 적용으로 SAT 경로와 GJK/EPA+4B GSK 경로 동시 검증).

### 10.5 5단계 최적화(5A 4종 + 5C-1 직통 SAT + 5B 2-Hop 부분 슬립) 및 동종 4 P-core 최종 실측

4B단계 이후 남은 `size=144` 폭파 피크(`vel`/`pos` L3 캐시 미스, 스핀 배리어 OS 양보, `ProcessBodyPair` 67 KB 스택 프레임·3단 `UserData` 디스패치, 거대 접촉 아일랜드 전원 슬립 제약)를 겨냥해 **5단계 패치 6종(`PLAYFORGE_JOLT_STAGE5`, 기본값 `63` = 전체 활성, ABI 변경 0)**과 신규 안전성 회귀 테스트(`jolt_stage5_safety`)를 구현·검증했습니다.

#### 적용한 5단계 패치 6종

| 비트 | 패치 | 대상 파일 | 핵심 설계 및 실측 근거 |
|---:|---|---|---|
| bit 0 (`1`) | **5A-1 하이브리드 스핀 백오프** | `PhysicsSystem.cpp`, `PlayForgeGskExperiment.h` | `LargeIslandSplitter` 대기 루프에서 즉각 `std::this_thread::yield()` 대신 `PlayForgeCpuPause() × 8`(x86 `_mm_pause` / ARM `yield` / WASM no-op)을 최대 64회 스핀 후 OS 양보로 폴백 |
| bit 1 (`2`) | **5A-2 L2/L3 소프트웨어 프리페치** | `ContactConstraintManager.cpp` | `36k × ~850 B ≈ 31 MB` 접촉 제약 배열이 L3 캐시(30 MB)를 초과하는 절벽을 완화하기 위해 `WarmStart`·`SolveVelocity`·`SolvePosition` 루프에서 `idx+2` 제약(3캐시라인)과 `idx+1` 바디 포인터를 사전 프리페치 |
| bit 2 (`4`) | **5A-3 소형 아일랜드 `NotifyBodiesAABBChanged` 배칭** | `PhysicsSystem.{h,cpp}` | 폭파 후 1만+ 소형 파편 아일랜드의 BroadPhase 락 경합을 줄이기 위해 `<= 64` 바디 아일랜드의 AABB 갱신을 스택 256-바디 버퍼(`BodiesToUpdateBounds`)로 배칭 |
| bit 3 (`8`) | **5A-4 256-버킷 MSD Radix + L1 QuickSort** | `ContactConstraintManager.cpp` | `SortContacts`(`count >= 512`)에서 64-bit `mSortKey` 상위 8비트로 256버킷 선분할 후 버킷별 L1-hot `QuickSort` 수행(100% 비트 일치) |
| bit 4 (`16`) | **5C-1 직통 Box-vs-Box SAT + `ProcessBodyPairGeneric` 아웃오브라인 분리** | `BoxShape.{h,cpp}`, `PhysicsSystem.{h,cpp}`, `jolt_space_3d.cpp` | Godot의 `JoltCustomUserDataShape`(`User1`) 패스스루를 직통 언래핑해 `BoxShape::sCollideBoxVsBoxDirect`를 직접 호출하고, 기존 67 KB `StaticArray<MyManifold, 32>` 스택 프레임(MSVC `__chkstk` 유발)을 `noinline ProcessBodyPairGeneric`으로 분리 |
| bit 5 (`32`) | **5B 보수적 2-Hop Quiet-Core 부분 슬립 + `remove_object` Wake-on-Delete** | `PhysicsSystem.cpp`, `jolt_space_3d.cpp` | 조인트가 없는 거대 접촉 아일랜드(`>= 256` 바디, `can_sleep >= 32`)에서 O(1) 스탬프 테이블 기반 2-Hop 필터로 깨어 있는 바디에서 2홉 이상 떨어진 정지 바디만 부분 비활성화(순서 무관 결정론, 솔버 핫루프 오버헤드 0). 추가로 `jolt_stage5_safety` 작성 중 발견한 **순정 Godot의 지지 블록 삭제 시 상단 타워 공중 부유 버그**를 `JoltSpace3D::remove_object()`의 `ActivateBodiesInAABox` 호출로 수정 |

> **실측으로 기각한 대안 실험 기록**:
> - *Quiet-Contact Non-Waking (1-Hop + 솔버 내 `!IsActive()` Static 취급)*: 솔버 핫루프 `IsActive()` 분기 오버헤드와 `AddContactConstraint`/`SolveVelocity` 간 유효 질량 `0.5×` 불일치로 `size=96`(`phys_mean 14.88 → 20.67 ms`, `hitch16 3.0 → 12.0`) 및 `size=144`(`phys_p95 64.08 → 74.12 ms`)가 모두 후퇴해 기각.
> - *초대규모(`>= 12k`) `vel=4 / pos=1` 축소*: 위치 보정 부족으로 접촉 수가 `+3,248`개(`35,780 → 39,028`) 늘고 `hitch16`이 `78 → 97`로 악화되어 기각(`vel=6 / pos=2` 유지).

#### 동종 4 P-core (`0x3C0` · 4스레드 · `--batch-sync`) 5단계 최종 비교 (2회 평균)

| 규모 (바디) | 구성 | `phys_mean` | `phys_p50` | `phys_p95` | `frame_mean` | `frame_p50` | `frame_p95` | `hitch >16 / >33 / >50ms` | 결정론 해시 (2회 일치) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| **`size=48`** (2,410) | Jolt 3단계 (`STAGE4=0`) | 6.81 ms | 6.00 ms | 12.71 ms | 0.60 ms | 0.33 ms | 1.44 ms | 0.0 / 0.0 / 0.0 | `3606000523` |
| | Jolt 4B단계 Full | 4.18 ms | 3.03 ms | **9.32 ms** | 0.55 ms | 0.25 ms | 1.50 ms | 0.0 / 0.0 / 0.0 | `734334350` |
| | **Jolt 5단계 Full (`63`)** | 4.40 ms | **2.69 ms (2.23×)** | 11.96 ms | **0.47 ms** | **0.23 ms** | 1.48 ms | **0.0 / 0.0 / 0.0** | `2133622870` |
| | Havok 2025.1.1 (4P) | 3.93 ms | 2.50 ms | 10.55 ms | 0.52 ms | 0.25 ms | 1.46 ms | 0.0 / 0.0 / 0.0 | `2544036446` |
| **`size=96`** (9,428) | Jolt 3단계 (`STAGE4=0`) | 17.32 ms | 14.42 ms | 34.02 ms | 1.20 ms | 0.27 ms | 8.98 ms | 8.0 / 1.0 / 0.0 | `265782276` |
| | Jolt 4B단계 Full | 17.72 ms | 13.21 ms | 35.32 ms | 1.08 ms | 0.28 ms | 7.30 ms | 5.0 / 0.5 / 0.0 | `4251236037` |
| | **Jolt 5단계 Full (`63`)** | **14.88 ms (-19.3% vs Havok)** | **10.91 ms (-8.3% vs Havok)** | **31.61 ms (-29.7% vs Havok)** | **0.89 ms** | **0.27 ms** | **5.64 ms (-37.2%)** | **3.0 / 0.5 / 0.0** | `2961385912` |
| | Havok 2025.1.1 (4P) | 18.45 ms | 11.90 ms | 44.99 ms | 0.96 ms | 0.33 ms | 4.82 ms | 5.5 / 1.5 / 0.0 | `1100377522` |
| **`size=144`** (21,319) | Jolt 3단계 (`STAGE4=0`) | 46.32 ms | 41.32 ms | 72.39 ms | 42.76 ms | 16.06 ms | 139.45 ms | 82.0 / 67.0 / 61.0 | `519827234` |
| | Jolt 4B단계 Full | 44.85 ms | 41.54 ms | 77.53 ms | 21.04 ms | 0.86 ms | 99.37 ms | 81.5 / 61.5 / 53.5 | `2816533075` |
| | **Jolt 5단계 Full (`63`)** | **38.61 ms (-3.6% vs Havok)** | **36.92 ms (-10.6%)** | **64.08 ms (-45.5% vs Havok)** | **13.50 ms (-68.4%, 3.17×)** | **0.61 ms (-96.2%, 26.3×)** | **85.38 ms (-38.8%)** | **79.0 / 60.5 / 47.5** | `536816498` |
| | Havok 2025.1.1 (4P) | 40.05 ms | 27.41 ms | 117.47 ms | 3.09 ms | 0.45 ms | 13.92 ms | 35.0 / 11.5 / 9.0 | `654704613` |

- **핵심 성과 요약 (4 P-core)**:
  - **1차 폭파 피크(틱 35) 2.04× 단축**: `55.11 → 27.05 ms` (특히 `vel` 구간 **`29.62 → 9.41 ms`, 3.15× 단축**), 연속 180틱(틱 40~220)이 16.67 ms 이하로 진입.
  - **`size=96` 전 핵심 지표 Havok 완전 추월**: `phys_mean`(`14.88 vs 18.45 ms`), `phys_p50`(`10.91 vs 11.90 ms`), `phys_p95`(`31.61 vs 44.99 ms`), `frame_mean`(`0.89 vs 0.96 ms`), `frame_p50`(`0.27 vs 0.33 ms`), `hitch16/33`(`3.0/0.5 vs 5.5/1.5`) 모두 Jolt 5단계 우위.
  - **`size=144` 3단계 대비 누적 개선**: `frame_mean` **3.17× 단축(`42.76 → 13.50 ms`)**, `frame_p50` **26.3× 단축(`16.06 → 0.61 ms`)**, `frame_p95` **-38.8% (`139.45 → 85.38 ms`)**, `phys_p95` **Havok 대비 -45.5% (`64.08 vs 117.47 ms`)**, `phys_mean` **Havok 추월(`38.61 vs 40.05 ms`)**.
  - **잔여 `size=144` `frame_p95` 격차(`85.38 vs 13.92 ms`)의 구조적 한계**: 틱 270~300 시점에는 실제로 15,000+ 바디가 아직 낙하·충돌 중(35,000+ 접촉)이며, Jolt의 850 B AoS `ContactConstraint`(31 MB > 30 MB L3) + 117회 분할 배리어로 단일 스텝이 `23~35 ms`에 걸려 16.67 ms 캐치업 절벽을 넘는 반면, Havok의 4-wide SIMD SoA 솔버는 동일 틱을 `12~15 ms`에 끝내 1틱/프레임을 유지합니다. 이를 넘는 것은 6단계 아키텍처 과제(SoA SIMD 솔버/서브아일랜드 배칭) 영역입니다.
  - **회귀·안전성 테스트**: `jolt_api`, `jolt_determinism`(프로세스 간 결정론 포함), `jolt_contacts`, `jolt_stage5_safety`(유령 대각 접촉 0건 · 17×17 부분 슬립 · 지지 블록 삭제 낙하 · 충격파 재기상) **46 pass / 0 fail (ALL GREEN)** 통과.

### 10.4 6단계 최적화 (`c1469f4b`: 순차 패킹 솔버 · SoA ConvexHull · 해석적 프리미티브 · 경량 Mesh BVH · Fast 위치 솔버)

`PhysicsTests` 75종 5단계 세부 프로파일링에서 확인된 두 핵심 병목(속도/위치 솔버 `vel+pos 50~64%`, 협역 탐색 `find 35~73%`)을 해결하기 위해 `thirdparty/jolt_physics`에 6종 코어 최적화(`PLAYFORGE_JOLT_STAGE6`, 기본값 `63`, ABI 무변경 · 결정론 100%)를 구현했습니다.

- **6A (`bit 0`)**: `ProcessBodyPairGeneric` 67 KB 매니폴드 컬렉터 TLS 재사용 + `JobFindCollisions` 8쌍 배치 CAS 소비
- **6B (`bit 1`)**: `ConvexHullShape` 생성자/`RestoreBinaryState` 사전 축소 + 8-패딩 SoA 정점 배열 + AVX2 FMA 8-wide / 포터블 `Vec4` support + `HullNoConvexCached`(16 B)
- **6C (`bit 2`)**: `Sphere/Capsule/Box` 5종 해석적 직통 충돌기 + `BoxShape::sCollideBoxVsBoxDirect` `sqrt`-free 엣지 조기 기각
- **6D (`bit 3`)**: `MeshShape` 지연 TLS `LightCollideVisitor`/`LightCastVisitor`(무충돌 시 8.3 KB/4.1 KB 스택 프로브 제거) + `<Unscaled>` BVH 고속 경로
- **6E (`bit 4`)**: `WarmStartVelocityConstraints`(`count >= 4`) 영구 2× 기하 성장 순차 패킹 버퍼(`SolverContactHeader` 96 B · `SolverVelPoint` 180 B · `SolverPosPoint` 32 B, 배치 간 캐시라인 가드 슬롯) + `MotionProperties*` 직접 캐싱 + `HasDofLock` 템플릿 분리 + XMM 레지스터 캐시 `sSolveVelocityPackedImpl`
- **6F (`bit 5`)**: `SolverPosPoint` 인라인 로컬 좌표 + `<Dyn1, Dyn2>` 템플릿 `sSolvePositionFastPoints`(지연·독립 역관성 텐서 갱신)

#### 동종 4 P-core (`0x3C0` · 4스레드 · `--batch-sync`) 6단계 최종 비교 (2회 평균)

| 규모 (바디) | 구성 | `phys_mean` | `phys_p50` | `phys_p95` | `frame_mean` | `frame_p50` | `frame_p95` | `hitch >16 / >33 / >50ms` | 결정론 해시 (2회 일치) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| **`size=48`** (2,410) | Jolt 5단계 Full | 4.40 ms | **2.69 ms** | 11.96 ms | 0.47 ms | 0.23 ms | 1.48 ms | 0.0 / 0.0 / 0.0 | `2133622870` |
| | **Jolt 6단계 Full (`c1469f4b`)** | 5.62 ms\* | 2.84 ms | 17.57 ms\* | **0.25 ms** | **0.21 ms** | **0.35 ms (4.2×)** | **0.0 / 0.0 / 0.0** | `4172028144` |
| | Havok 2025.1.1 (4P) | 3.93 ms | 2.50 ms | 10.55 ms | 0.52 ms | 0.25 ms | 1.46 ms | 0.0 / 0.0 / 0.0 | `2544036446` |
| **`size=96`** (9,428) | Jolt 5단계 Full | 14.88 ms | 10.91 ms | 31.61 ms | 0.89 ms | 0.27 ms | 5.64 ms | 3.0 / 0.5 / 0.0 | `2961385912` |
| | **Jolt 6단계 Full (`c1469f4b`)** | **13.43 ms (-27.2% vs Havok)** | **9.63 ms (-19.1% vs Havok)** | **31.19 ms (-30.7% vs Havok)** | **0.45 ms (2.13× vs Havok)** | **0.26 ms** | **0.53 ms (9.1× vs Havok)** | **0.0 / 0.0 / 0.0 (히치 0!)** | `689399717` |
| | Havok 2025.1.1 (4P) | 18.45 ms | 11.90 ms | 44.99 ms | 0.96 ms | 0.33 ms | 4.82 ms | 5.5 / 1.5 / 0.0 | `1100377522` |
| **`size=144`** (21,319) | Jolt 3단계 (`STAGE4=0`) | 46.32 ms | 41.32 ms | 72.39 ms | 42.76 ms | 16.06 ms | 139.45 ms | 82.0 / 67.0 / 61.0 | `519827234` |
| | Jolt 5단계 Full | 38.61 ms | 36.92 ms | **64.08 ms** | 13.50 ms | **0.61 ms** | 85.38 ms | 79.0 / 60.5 / 47.5 | `536816498` |
| | **Jolt 6단계 Full (`c1469f4b`)** | **34.96 ms (-12.7% vs Havok)** | **32.75 ms (-11.3% vs S5)** | **66.45 ms (-43.4% vs Havok)** | **10.17 ms (4.20× vs S3)** | 6.70 ms | **48.03 ms (-43.7% vs S5)** | **90.5 / 32.0 / 25.5** | `1278744694` |
| | Havok 2025.1.1 (4P) | 40.05 ms | 27.41 ms | 117.47 ms | 3.09 ms | 0.45 ms | 13.92 ms | 35.0 / 11.5 / 9.0 | `654704613` |

> \* `size=48` rep 0의 `phys_max = 27.98 ms`는 첫 실행 시 영구 솔버 버퍼 초기 할당(rep 1은 `phys_p50 2.26 ms / phys_p95 7.16 ms`).

- **6단계 핵심 돌파구 (4 P-core)**:
  - **`size=96` (9,428 복셀) 히치 완전 소멸**: `hitch > 16.67 / > 33.33 / > 50 ms` **전원 0.0회**, `frame_p95` **0.53 ms**(Havok `4.82 ms` 대비 **9.1× 우위**), `phys_mean` **13.43 ms**(Havok 대비 **-27.2%**).
  - **`size=144` (21,319 복셀) `frame_p95`·심각 히치 반토막**: `frame_p95` **85.38 → 48.03 ms (-43.7%, 3단계 대비 -65.6%)**, `hitch > 33.33ms` **60.5 → 32.0회 (-47.1%)**, `hitch > 50ms` **47.5 → 25.5회 (-46.3%)**, `phys_mean` **34.96 ms**(Havok `40.05 ms` 대비 **-12.7% 우위**).
  - **회귀·안전성·웹 빌드**: Godot 헤드리스 회귀/안전성 테스트 **46/46 ALL GREEN**(프로세스 간 결정론 3/3 포함) + Web WASM(`wasm32, threads=no, wasm_simd=yes`) 증분 컴파일·링크 경고/오류 0건 통과.

---

## 11. 재현 방법

```powershell
# 0) 수동 대규모 폭파 렌더링 확인 (더블클릭 또는 콘솔 실행)
HavokProfile\Run_Explosion_Visual_Test.bat
# 1) Havok Physics 2025.1.1 GDExtension DLL 빌드 (VS2022 x64 Release)
powershell -NoProfile -ExecutionPolicy Bypass -File forge\Godot\addons\playforge_havok_physics\build.ps1

# 2) 커스텀 Godot 포크(d:\Github\GoDotProjects\godot-engine) template_release 빌드
C:\Users\taru0\AppData\Local\Programs\Python\Python313\python.exe -m SCons -C d:\Github\GoDotProjects\godot-engine platform=windows target=template_release arch=x86_64 profile=d:\Github\GoDotProjects-worktrees\Forge-HavokPhysics\tools\desktop\custom.py accesskit=no d3d12=no lto=none disable_path_overrides=no -j20

# 3) 기본(공식 Godot 4.7.2 + GDScript 동기화) Jolt vs Havok 벤치마크
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\run_benchmark.ps1 -Sizes "24,48,96,144" -Repeats 2 -Ticks 300 -Seed 1337

# 4) 1단계 최적화(공식 Godot 4.7.2 + GDExtension C++ 배치 동기화) Jolt vs Havok 벤치마크
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\run_benchmark.ps1 -Sizes "24,48,96,144" -Repeats 2 -Ticks 300 -Seed 1337 -BatchSync

# 5) 2~3단계 최적화(커스텀 Godot 포크 20스레드) Jolt vs Havok 벤치마크
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\run_benchmark.ps1 -GodotExe "d:\Github\GoDotProjects\godot-engine\bin\godot.windows.template_release.x86_64.console.exe" -Sizes "24,48,96,144" -Repeats 2 -Ticks 300 -Seed 1337 -BatchSync -TagSuffix "-custom"

# 6) 4/4B/5/6단계 동종 4 P-core (CPU 6,7,8,9 = 0x3C0, 4스레드) 공정 비교
#    PLAYFORGE_PHYSICS_THREADS=4, PLAYFORGE_JOLT_STAGE4=31, PLAYFORGE_JOLT_STAGE5=63, PLAYFORGE_JOLT_STAGE6=63
#    프로세스 ProcessorAffinity = 0x3C0 고정 실행

# 7) PlayForge Jolt 헤드리스 회귀·안전성 테스트 (46 checks)
C:\Users\taru0\AppData\Local\Programs\Python\Python313\python.exe d:\Github\GoDotProjects\godot-engine\playforge\tests\run.py --godot d:\Github\GoDotProjects\godot-engine\bin\godot.windows.template_release.x86_64.console.exe --only jolt_api,jolt_determinism,jolt_contacts,jolt_stage5_safety
```

- 원자료: `HavokProfile/results/{jolt,havok,jolt-batch,havok-batch,jolt-custom-batch,havok-custom-batch}/summary.csv`, `result.json`
- 시각 증거(폭파 전/중/후 스크린샷 20장): `HavokProfile/results/evidence/`
- **연계 표준 벤치마크 (75종 4-엔진 비교)**: `D:\HavokSDK\PhysicsTests` 75종 시나리오에 `Havok 2025.1.1`, `Jolt (Forge-Refactoring c1469f4b Stage 6)`, `Jolt (Godot 4.7.2 Stock ed003ce5)`, `Bullet 2.76`을 통합 실측한 상세 리포트는 [PHYSICSTESTS_4ENGINE_BENCHMARK.md](PHYSICSTESTS_4ENGINE_BENCHMARK.md) 및 [인터랙티브 웹 대시보드](physicstests_4engine_dashboard.html)를 참조하세요.
