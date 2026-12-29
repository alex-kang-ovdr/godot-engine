# Google Benchmark · Fast Anything V4 도입 및 Jolt-Forge v7-50 병목 분석

- **측정 일시**: 2026-12-29
- **대상 브랜치**: `Godot-Refactoring-Physics` (HEAD `2a8dc269f8`, Jolt-Forge v7-50)
- **하드웨어**: 32 논리 코어 x86_64 @ 2,419 MHz (L1D 48 KiB ×16, L1I 32 KiB ×16, L2 2 MiB ×16, L3 36 MiB ×1)
- **컴파일러 / 툴체인**: MSVC 19.44.35222 (VS 2022 17.14, `/O2 /Oi /Ot /MD /arch:AVX2`), CMake + Google Benchmark `v1.10.0`, Portable Node `v24.24.0` + `@el4cteo/fast-anything@4.0.1`, Python `3.13.3`

---

## 1. 도입 구성 및 재현 명령

외부 의존성과 캐시(`build_staging/`, `.fast-anything/`)는 모두 [physics_tests/.gitignore](../havok_profile/physics_tests/.gitignore)에 등록해 Git 워킹트리를 깨끗하게 유지합니다.

| 도구 | 버전 | 용도 | 실행 / 재현 명령 |
| --- | --- | --- | --- |
| **Google Benchmark** | `v1.10.0` | C++/AVX2+FMA+F16C/Jolt 단위 마이크로벤치마크 | `.\microbench\build_microbench.ps1` 후 `.\bin\PhysicsMicroBench_x64.exe --benchmark_repetitions=5 --benchmark_report_aggregates_only=true --benchmark_out=.\microbench\results\microbench_gbench.json --benchmark_out_format=json` |
| **Fast Anything V4** | `4.0.1` | Python·독립 C++ 병목 스캔, call-replay 기반 격리 사본 검증 | `.\tools\fast-anything.ps1 doctor` (내부적으로 포터블 Node `v24.24.0` 자동 부트스트랩) |

> **PowerShell 주의사항**: PowerShell 5.1은 `--` 토큰을 자체 옵션 종료자로 소비하므로 `fast-anything` 호출 시 `"--"`(따옴표) 또는 `node.exe cli.js ... "--" <cmd>` 형태로 전달해야 합니다.
> **Windows Clang 주의사항**: VS 2022 17.14(MSVC STL 14.44) 환경에서 `clang++ 18.1.3`은 `STL1000: expected Clang 19.0.0 or newer` 오류가 발생하므로, Windows C++ 스캔은 `vcvars64.bat` 로드 후 MSVC `cl` 명령을 사용하는 것이 안정적입니다.
> **Fast Anything 스냅샷 주의사항**: `--cwd` 디렉토리만 `.gitignore`를 준수해 격리 스냅샷으로 복사합니다. 외부 상대 경로 리소스(예: `..\..\results\`)를 읽는 스크립트는 환경변수/폴백 경로를 두거나 스냅샷 대상 디렉토리에 입력 데이터를 포함해야 합니다.

---

## 2. 시스템 레벨 병목 (`PLAYFORGE_JOLT_PROFILE=1`, 16T, 120f)

`PhysicsBench_x64.exe --headless --demos 24,34,41,49,71,90,92 --threads 16 --frames 120` 기준:

| 데모 | Jolt-Forge 16T (ms) | Havok 2025 16T (ms) | 비율 (Havok/Forge) | `find` | `fin` | `vel` | `int` | `pos` | 활성 바디 / 접촉 / 아일랜드 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `#24` 10 pyr H=10 | 0.4436 (prof 0.402) | 0.2519 | **0.57×** | 39% (0.156) | 2% | **46%** (0.186) | 4% | 6% | 550 / 1,160 / 10 |
| `#34` 10 pyr H=30 | 2.3583 (prof 2.895) | 1.2822 | **0.54×** | **50%** (1.444) | 2% | **41%** (1.191) | 6% | 0% | 4,650 / 9,148 / 10 |
| `#41` 3,200 boxes | 0.5659 (prof 0.538) | 0.4933 | **0.87×** | 23% (0.124) | 7% | **49%** (0.264) | 12% | 5% | 3,200 / 258 / 3,094 |
| `#49` Convex+Mesh | 0.5424 (prof 0.509) | 0.4780 | **0.88×** | **48%** (0.243) | 7% | 25% (0.128) | 8% | 6% | 1,700 / 997 / 1,601 |
| `#71` 1,000 rays | 0.1962 (prof 0.184) | 0.1949 | **0.99×** | - | - | - | - | - | 20k-tri 메시 레이캐스트 |
| `#90` Voxel S144 | 8.3423 (prof 14.309) | 6.8890 | **0.83×** | **74%** (10.552) | 2% | 20% (2.852) | 4% | 0% | 21,319 / 43,963 / 146 |
| `#92` Strandbeest+Perc | 0.3343 (prof 0.271) | 0.1954 | **0.58×** | 20% (0.053) | 1% | **41%** (0.110) | 3% | **33%** (0.089) | 166 / 91 / 2 |

> `#90`의 `PLAYFORGE_JOLT_PROFILE=1` 측정치는 `setup_ns`·`bp_ns` 원자 계측 오버헤드로 인해 비-프로파일(`8.34 ms`) 대비 높게 나타납니다(`14.31 ms`). 비율 해석 중심으로 활용했습니다. `#71`의 `JOLT_PROF_AVG` 음수 `find` 수치는 레이캐스트 전용 스텝에서 `t_fin_end_ns`가 미갱신된 계측 버그입니다.

핵심 패턴:
- **대규모 강체/복셀 (`#34`, `#49`, `#90`)**: **`find`(BroadPhase+NarrowPhase+Setup)**가 48~74% 지배.
- **스택·바스켓 (`#24`, `#34`, `#41`)**: **`vel`(Contact Velocity Solver)**이 41~49% 지배.
- **폐루프 조인트 (`#92`)**: **`vel` 41% + `pos` 33%**가 전체 74% 지배.

---

## 3. Google Benchmark 마이크로벤치마크 결과 (5회 반복 집계)

소스: [pf_physics_microbench.cpp](../havok_profile/physics_tests/microbench/pf_physics_microbench.cpp) · 원본 JSON: [microbench_gbench.json](../havok_profile/physics_tests/microbench/results/microbench_gbench.json)

### 3.1 PlayForge AVX2+FMA+F16C 접촉 솔버 커널 (L1/L2/L3 스윕)

| 벤치마크 (배치 수 × 16pt) | Median | Mean | CV | 처리량 (Items/s) | 대역폭 (Bytes/s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `SolveIsoFp16/64` (256 KiB) | 10.68 us | 11.18 us | 11.8% | 97.54M pt/s | 5.81 Gi/s |
| `SolveIsoFp16/512` (2.0 MiB) | 94.91 us | 93.81 us | 2.1% | 88.97M pt/s | 5.30 Gi/s |
| `SolveIsoFp16/4096` (16.0 MiB) | 804.81 us | 789.42 us | 5.4% | 82.45M pt/s | 4.91 Gi/s |
| `SolveIsoFp32/64` (400 KiB) | 10.40 us | 10.54 us | 5.9% | 99.19M pt/s | 9.24 Gi/s |
| `SolveIsoFp32/512` (3.1 MiB) | 86.50 us | 86.93 us | 5.3% | 95.48M pt/s | 8.89 Gi/s |
| `SolveIsoFp32/4096` (25.0 MiB) | 734.80 us | 745.06 us | 6.1% | 91.66M pt/s | 8.54 Gi/s |
| **`SolveGenFp32/64`** (688 B/pt) | **9.91 us** | 9.83 us | 2.5% | **104.11M pt/s** | 16.68 Gi/s |
| **`SolveGenFp32/512`** | **70.11 us** | 71.34 us | 7.4% | **115.14M pt/s** | 18.44 Gi/s |
| **`SolveGenFp32/4096`** | **678.41 us** | 680.75 us | 2.9% | **97.54M pt/s** | 15.62 Gi/s |
| `WarmStartIsoFp16/64` | 2.59 us | 2.58 us | 3.2% | 390.43M pt/s | 23.27 Gi/s |
| `WarmStartIsoFp16/512` | 21.49 us | 21.30 us | 4.8% | 384.43M pt/s | 22.91 Gi/s |
| `WarmStartIsoFp16/4096` | 215.64 us | 214.42 us | 2.6% | 307.52M pt/s | 18.33 Gi/s |
| `PackIsoArms8_F16C` (SIMD, 8,192 arms) | **2.33 us** | 2.32 us | 3.1% | **3.50G arms/s** | - |
| `PackIsoArms8_F16C` (Scalar, 8,192 arms) | 4.11 us | 4.30 us | 11.2% | 2.00G arms/s | - |

> **핵심 발견 #1 (예상 뒤집힘)**: 단일 스레드(36 MiB L3 내) 활성 솔버 루프에서 **`SolveIsoFp16`이 `SolveIsoFp32`보다 2.7~9.7%, `SolveGenFp32`보다 7.8~35.4% 더 느립니다.**
> - 원인: [PlayForgeAvx2Kernels.cpp](../../../../thirdparty/jolt_physics/Jolt/Physics/Constraints/PlayForgeAvx2Kernels.cpp)의 `IsoFp16`은 매 솔버 반복마다 `vcvtph2ps`로 레버암 18개를 재변환하고 `invI`를 곱하는 반면, `GenFp32`는 `invI*(r×axis)`가 사전 계산되어 FP32로 바로 FMA됩니다.
> - 주의: 이 측정은 **단일 스레드(L3 히트)** 기준입니다. 16코어 메모리 대역폭 포화 구간(`#90` 63k 접촉)에서는 FP16 256B의 대역폭 절감 효과가 다를 수 있으므로, `Standard(FP32)` vs `MegaScale(FP16)` 실측 A/B와 **사전 스케일된 `FP32` 경로** 검증이 필요합니다.

> **핵심 발견 #2 (WarmStart L2→L3 캐시 절벽)**: `WarmStartIsoFp16`은 512→4096 배치 구간에서 처리량이 `384.4M -> 307.5M pt/s`(**-20.0%**) 하락합니다.

> **핵심 발견 #3 (패킹 가속)**: `PlayForgePackIsoArms8`은 스칼라 대비 **`1.76×`** 빠릅니다(`2.33 us` vs `4.11 us`). `#90` `setup` 경로에 스칼라 패킹이 남아있다면 전환 이득이 분명합니다.

### 3.2 ConvexHull AVX2 vs Scalar · NarrowPhase · BroadPhase · Raycast · Step

| 벤치마크 | Median | CV | 비교 / 비고 |
| --- | ---: | ---: | --- |
| `ConvexHull_Support_AVX2` (16 / 32 / 64 / 128v) | 5.17 / **12.47** / 27.24 / 52.00 ns | 1.8~10.5% | **16v→32v에서 2.41× 급락** (2.39~2.55G v/s) |
| `ConvexHull_Support_Scalar` (16 / 32 / 64 / 128v) | 39.48 / 90.14 / 231.56 / 395.86 ns | 2.2~15.0% | AVX2가 7.2~8.5× 우위 |
| `ConvexHull_MaxDot_AVX2` (16 / 32 / 64 / 128v) | 3.97 / **5.29** / **7.53** / **12.76** ns | 1.9~3.4% | **10.19G v/s** (`Support` 128v 대비 **4.07× 빠름**) |
| `ConvexHull_MaxDot_Scalar` (16 / 32 / 64 / 128v) | 13.43 / 28.03 / 44.47 / 96.94 ns | 1.9~6.0% | AVX2가 5.3~7.6× 우위 |
| `TriOutsidePlanes_AVX2` (12 / 32 / 64p) | 6.38 / 8.86 / 16.89 ns | 0.8~3.7% | 최대 3.82G planes/s |
| `NarrowPhase_BoxVsBox` | **109.39 ns** | 1.1% | 기준 |
| `NarrowPhase_ConvexVsConvex` (32v) | **1,283.43 ns** | 2.3% | BoxVsBox 대비 **11.7×** 비용 |
| `BroadPhase_CollideAABox` (512 / 4,096 / 20,000) | 443.6 / 386.6 / 544.4 ns | 2.7~16.4% | 20k 바디에서도 쿼리당 0.54 us (로그 스케일) |
| `MeshShape_CastRay_100x100` (256 rays) | 70.67 us | 2.0% | 레이당 **276 ns** (3.67M rays/s) |
| `Step_PyramidH10_1T` (55 boxes, steady) | 128.73 us | 5.5% | 스텝당 2.34 us/box |
| `Step_HingeBallLoop_1T` (53b, 28H+48B) | 72.27 us | 1.3% | `pos` 33% 포함 폐루프 조인트 스텝 |

> **핵심 발견 #4 (`ConvexHullSupportSoA` 32v+ 성능 절벽)**: [PlayForgeAvx2Kernels.cpp:1548-1591](../../../../thirdparty/jolt_physics/Jolt/Physics/Constraints/PlayForgeAvx2Kernels.cpp#L1548-L1591)에서 `16v`는 분기 없는 `movemask + ctz` 빠른 경로(`5.17 ns`)를 타지만, **`32v` 이상은 벡터 인덱스 추적(`blendv_epi8`) + 스택 덤프(`dots[8]`, `idxs[8]`) + 스칼라 8원소 루프로 떨어져 `MaxDot` 대비 4.07× 느려집니다.** `32v`~`128v`에서도 `best_dot`만 추적한 뒤 마지막에 `cmp + movemask + ctz`로 인덱스를 찾는 방식으로 교체하면 `#46/#47/#49` Convex 탐색을 약 **2~3×** 단축할 여지가 큽니다.

> **핵심 발견 #5 (`#90` `bp` 계측의 실체)**: `BroadPhaseQuadTree::CollideAABox` 자체는 20,000 바디에서도 `544 ns/query`로 매우 빠릅니다. 따라서 `#90` `find = 74%`의 주 병목은 QuadTree 순회 자체보다 **수만 쌍의 NarrowPhase(`BoxVsBox`) + Contact Manifold Setup(`5.07 ms`) + 콜백 내 동기화/캐시 미스**입니다.

---

## 4. Fast Anything V4 실습 결과 (Python 툴링 & 독립 C++ 커널)

### 4.1 독립 C++ 물리 핫스팟 (`microbench/fa_cpp_bench/jolt_hotspot_kernel.cpp`, MSVC `cl.exe`)

- **스캔 결과 (`scan` / `optimize` 자동 계측)**:
  - `find_aabb_overlaps`: **59.4%** self time (6 calls, **nested loop line 53 검출**, call-replay **5건 캡처**)
  - `batch_convex_support`: **18.2%** self time (nested loop line 106 검출)
  - `rand01`: 10.1% / `xorshift32`: 5.5% / `main`: 5.2% / `solve_contact_iso`: 0.7%
- **리소스 (`resources`, 5 runs)**: `159.1 ms` elapsed (`133.4–168.5 ms`), `2.1 MiB` peak memory, `5.1 MiB` RSS, `156.3 ms` CPU, `0 B` read I/O.
- **격리 사본 최적화 검증 (`a1`: Z축 Sweep-and-Prune + 조기 종료, 원본 미수정)**:
  - 판정: **Verified** (7 runs/side interleaved, **95% 신뢰구간 `3.210–3.819×`**, noise `5.6%`)
  - 시간: **`103.0 ms → 30.6 ms` (`-72.4 ms`, `-70.3%`, `3.36×` 속도)**
  - CPU: `93.8 ms → 31.3 ms` (`-66.7%`) · 메모리: `2.1 MiB → 2.1 MiB` (`1.00×` 변화 없음)
  - 검증: `build OK · 7 calls checked (1 distinct recorded + 6 generated) · output & argument mutations matched`

### 4.2 Python 리포트·패커 툴링 (`microbench/fa_python_bench/bench_physics_tools.py`)

- **스캔 결과**:
  - `aggregate_speedups`: **37.7%** self time (nested loop line 39, **80 calls / ~1 distinct argument set** 검출)
  - `pack_pck_digest`: **25.4%** self time (**루프 내 파일 읽기 40회, 8 ms 검출**)
  - `load_csv_rows`: 0.4% / `<module>`: 0.7%
- **리소스 (`resources`, 5 runs)**: `359.8 ms` elapsed (`357.9–387.5 ms`), `9.4 MiB` peak memory, `16.8 MiB` RSS, `359.4 ms` CPU, `13.2 MiB` read I/O.
- **격리 사본 최적화 검증 (`a1`: O(N²) 리스트 검색 → O(1) dict 인덱싱)**:
  - 판정: **Inconclusive** (`inconclusive replay. Cases missed every planted bug`)
  - 해석: Fast Anything V4는 단순 출력 일치뿐 아니라 **변이 테스트(planted bug detection)**로 리플레이 케이스의 다양성을 검사합니다. 동일 입력 1개로 80회 반복한 벤치마크였기 때문에 자동 승격을 보류했습니다. **실전 Python 리포트/쿠커 적용 시 서로 다른 입력 케이스(빈 CSV, 중복 키, 멀티 스레드 조합 등)를 다양화해야 게이트를 통과합니다.**

### 4.3 두 도구 역할 비교 및 실전 평가

| 기준 | Google Benchmark `v1.10.0` | Fast Anything V4 `4.0.1` |
| --- | --- | --- |
| **강점** | ns 단위 SIMD/캐시 계층(`L1/L2/L3`) 정량화, 기존 `jolt_forge.lib` 직접 링크, `items_per_second`/`bytes_per_second` | 자동 핫스팟 스캔, 중첩 루프·루프 내 I/O 검출, 격리 사본 패치 + A/A 노이즈 제어 + 변이 테스트 검증 |
| **적합 대상** | Jolt-Forge 핵심 AVX2/F16C/NarrowPhase/BroadPhase 커널 | Python 리포트/쿠커 도구(`build_dashboard.py`, `pack_pck.py`) 및 독립 단일 파일 C++ 알고리즘 실험 |
| **제약** | 병목 원인을 직접 작성한 벤치마크 범위 안에서만 측정 | Windows에서 `clang 18` + MSVC 14.44 비호환(`STL1000`), `.gitignore` 대상 데이터 스냅샷 제외, 대형 CMake/엔진 전체 자동 패치는 제한 |

---

## 5. 도출된 Jolt-Forge v7-51+ 최적화 우선순위

1. **P0 — `PlayForgeAvx2ConvexHullSupportSoA` `32v+` 경로 개선** ([PlayForgeAvx2Kernels.cpp:1548-1591](../../../../thirdparty/jolt_physics/Jolt/Physics/Constraints/PlayForgeAvx2Kernels.cpp#L1548-L1591))
   - 근거: `Support` 128v(`52.00 ns`, `2.48G v/s`)가 `MaxDot` 128v(`12.76 ns`, `10.19G v/s`) 대비 **4.07×** 느림. `16v→32v` 절벽(`2.41×`).
   - 방안: `best_dot`만 SIMD로 누적 후 최종 1회 `cmp + movemask + ctz`(또는 32v/64v 언롤 fast path)로 전환해 스택 덤프와 스칼라 8-원소 루프 제거.
2. **P0 — `IsoFp16` vs `IsoFp32` vs 사전 스케일 `GenFp32` 재검토** ([PlayForgeAvx2Kernels.cpp:1234-1510](../../../../thirdparty/jolt_physics/Jolt/Physics/Constraints/PlayForgeAvx2Kernels.cpp#L1234-L1510))
   - 근거: 단일 스레드 활성 루프에서 `GenFp32`가 `IsoFp16`보다 **7.8~35.4%**, `IsoFp32`가 **2.7~9.7%** 빠름(`vcvtph2ps` × 18개 매 반복 + `invI` 곱셈 비용).
   - 방안: `#24`/`#34`/`#41`/`#90`에서 16T `MegaScale(FP16)` vs `Standard(FP32)` vs **`invI`-사전곱 `IsoFp32`** A/B 측정을 수행해, L3 상주 중소규모 씬(`#24`, `#34`, `#41`)은 FP32 직결 경로로 자동 전환(또는 `invI` 사전 스케일) 검토.
3. **P1 — `#90`/`#34` `FindCollisions` 콜백 내 `setup`(NarrowPhase + Contact Packing) 단축**
   - 근거: `BroadPhaseQuadTree::CollideAABox`는 20k 바디에서 `544 ns/query`로 충분하나 `#90` `find`가 74%, `#34` `find`가 50% 차지. `PlayForgePackIsoArms8`은 스칼라 대비 `1.76×` 빠름.
   - 방안: `ContactConstraintManager::TemplatedAddContactConstraint` 내 스칼라 레버암 패킹·메모리 초기화 잔존 구간을 전수 조사해 8-wide SIMD(`PlayForgePackIsoArms8`) 및 쓰기 프리페치로 통합.
4. **P2 — `#92` 폐루프 조인트 `pos` 33% 구간 프로파일링 & `build_dashboard.py` 인덱싱**
   - 근거: `#92`에서 `pos = 0.089 ms (33%)`, `vel = 0.110 ms (41%)`.
   - 방안: `PhysicsBench` 프로파일링에 `pos_steps` 내 contact vs joint(Hinge/Point) 분리를 추가하고, `build_dashboard.py`/`pack_pck.py` 등 Python 툴링 리팩토링 시 Fast Anything V4(다중 입력 케이스 포함) 검증 루프 적용.
