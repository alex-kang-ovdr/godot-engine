# PhysicsTests 75종 표준 벤치마크 4-엔진 비교 리포트

- **브랜치/워크트리**: `Forge-HavokPhysics` (`HavokProfile/physics_tests/**`, `docs/havok/**`)
- **원본 스위트**: `D:\HavokSDK\PhysicsTests` (Dirk Gregorius 2007 `Lib_Framework` + Havok 2012/2013 `App_Testsuite`, 총 **75개 표준 물리 시나리오**, VS2010 Win32 → **VS2022 x64 Release** 현대화)
- **비교 대상 4개 물리 엔진**:
  1. **`havok2025`**: **Havok Physics 2025.1.1 r1 (`hknp`)** (`D:\HavokSDK\hk2025_1_1_r1`, `SOLVER_TYPE_4ITERS_MEDIUM` = 기본 4회 반복, 1T `stepCollide/stepSolve` · MT `hknpTaskGraph` + `hkDefaultTaskQueue`)
  2. **`jolt-forge`**: **Jolt Physics (`Forge-Refactoring-Physics`, 커밋 `c5d16751`)** — `/arch:AVX2` + Stage 3(4B Octahedral GSK warm-start mode 2) + Stage 4B(`PLAYFORGE_JOLT_STAGE4=31`: 64-bit 63-color `LargeIslandSplitter` + `cBatchSize=64`, 해석적 15축 둥근 박스 SAT `sCollideBoxVsBox`, L2 슈와츠안 `SortContacts`), 기본 `10 vel / 2 pos` 반복
  3. **`jolt-stock`**: **Jolt Physics (Godot 4.7.2 공식 기준선, 커밋 `ed003ce5`)** — 기본 x64 SSE2 (`/arch:AVX2` 미적용, Stage 3/4/4B 패치 미적용), 기본 `10 vel / 2 pos` 반복
  4. **`bullet276`**: **Bullet 2.76** (`D:\HavokSDK\PhysicsTests\Externals\Bullet\bullet-2.76\src`, VS2022 x64 Release, `btDbvtBroadphase` + `btSequentialImpulseConstraintSolver` 기본 10회 반복, 1T 레거시 기준선)
- **측정 환경 및 공정성 규약**:
  - CPU / OS: `Intel(R) Core(TM) Ultra 7 265K` (20 threads: P-core `0,1,6,7,8,9,18,19` / E-core `2..5,10..17`), Windows 10 Pro (Build 26300)
  - 코어 고정(Arrow Lake 하이브리드 보정, [HAVOK_VS_JOLT_BENCHMARK.md](HAVOK_VS_JOLT_BENCHMARK.md) §10.1 동일 기준):
    - **1T 단일 P-core**: `affinity = 0x40` (CPU 6, OS 인터럽트 CPU 0 및 E-core 배제)
    - **4T 동종 4 P-core**: `affinity = 0x3C0` (CPU 6, 7, 8, 9)
  - 공통 시뮬레이션 규약(원본 `PhysicsTests` 어댑터 `pbnpHavokWorld`/`pbBulletWorld` 동일): **슬립/비활성화 비활성(`allow_sleep=0`)**, 중력 `(0, -10, 0)`, 고정 스텝 `dt = 1/60s`, 1 substep, `COMBINE_MIN` 마찰/반발, 네이티브 전체 프레임 수(200~1,000프레임), **3회 반복 중앙값(`--repeats 3 --median-repeats`)**.

---

## 1. 핵심 요약

1. **75종 × 4엔진 전원 무오류 통과 + 물리 궤적 일치 검증 완료**:
   - **1T(300/300)**, **4T 동종 4 P-core(225/225)**, **Stage 3/4B 절제 실험(102/102)** 총 627개 실행 전 항목 크래시 0건(`exit=0`).
   - `--verify` 물리 정합성 검증(Demo 0·13·17·20·34·41·47·55·67)에서 4개 엔진 모두 NaN 0건, 바닥 관통 0건, 최종 평균 Y 좌표가 소수점 둘째 자리 수준으로 일치(예: `10 pyramids of height 30` 4,651바디 `meanY = 10.66 → 10.63~10.65`, `400 revolute chains × 10` 4,001바디 `meanY = 24.99 → 21.18~21.41`).
2. **`Jolt (Forge-Refactoring-Physics c5d16751)` vs `Jolt (Godot 4.7.2 Stock ed003ce5)` 실측 성과**:
   - **전체 75종**: 1T에서 **50/75 승리**(기하평균 **1.077×**, 총 시뮬레이션 시간 `91.34s → 85.35s`, **-6.6%**), 4T 4 P-core에서 **53/75 승리**(기하평균 **1.073×**, 총 시간 `35.34s → 33.10s`, **-6.3%**).
   - **메시 레이캐스트·파티클 대폭 가속 (`/arch:AVX2` + FMA/BMI BVH 순회)**: Raycast 6종 기하평균 **1.43× (1T)** / **1.36× (4T)**, 메시 레이캐스트(`Demo 70~72`) 최대 **1.76×**, 레이캐스트 파티클(`Demo 65`) **1.62× (1T)** / **1.53× (4T)**.
   - **대규모 박스 충돌 (`Stage 4B` 해석적 15축 둥근 박스 SAT + L2 `SortContacts`)**: 4T 절제 실험에서 `3200 falling boxes into a basket (Demo 41)`이 `Stock 7.53 ms → Stage 3 6.34 ms → Stage 4B 5.86 ms`로 **1.29× 단축**(특히 Stage 4B 단독으로 p50 `-16.6%`).
3. **`Jolt Forge` vs `Havok 2025.1.1 (hknp)` 구조적 비교**:
   - **4T 4 P-core 기준 Jolt Forge가 20/75 시나리오에서 Havok 2025 추월**: 소·중규모 `Basic` 15종(**1.40× 우위**, `0.0339 vs 0.0474 ms`), `Joints` 5종(**1.52× 우위**, `0.0410 vs 0.0623 ms`), `Compound asteroids`(**1.98× 우위**), 고밀도 메시 웰딩(`Demo 60`, **1.19× 우위**, `1.06 vs 1.26 ms`). Jolt의 락프리 `JobSystemThreadPool` 디스패치 오버헤드(~15–30 µs)가 Havok `hknpTaskGraph` 워커 깨우기(~35–68 µs)보다 가볍기 때문입니다.
   - **대등 구간 (`1.00× ~ 1.30×`)**: `Particle Test` (`0.356 vs 0.354 ms`, **1.00× 동률**), `Compounds` (`1.16×`), `Performance-Joints` 400체인 (`1.28×`), `Raycast` (`1.30×`).
   - **대규모 무슬립 접촉 스택 (`Performance-Pyramid 3.38×`, `Performance-Convex 4.05×`, `Performance-Boxes 7.33×`)**: Havok 2025가 압도적으로 우세합니다. 이는 **기본 솔버 반복 수 차이**(Havok 4회 vs Jolt 10 vel + 2 pos = 12회), **Havok의 4-wide SIMD 제약 솔버 패킹**, 그리고 **무슬립(`allow_sleep=0`) 극한 조건**이 결합된 결과이며, `Forge-Refactoring-Physics` Stage 5+의 다음 최적화 표적(솔버 SIMD 배치화 및 적응형 반복/슬립)을 명확히 가리킵니다.
4. **레거시 `Bullet 2.76` 대비**: 1T 기준 `Jolt Forge`가 전체 기하평균 **1.26×**(총 시간 `120.88s → 85.35s`, **-29.4%**), 메시·레이캐스트·조인트·컨벡스에서 **2.1× ~ 3.7×** 빠르며, 4T 멀티스레드 적용 시 격차는 **3.65×**(총 시간 `120.88s → 33.10s`)까지 확대됩니다.

---

## 2. `D:\HavokSDK\PhysicsTests` 분석 및 x64 4-엔진 하네스 아키텍처

원본 `D:\HavokSDK\PhysicsTests`는 VS2010 Win32 전용 프로젝트로 32-bit 인라인 어셈블리(`__asm rdtsc`), 2012년 구형 Havok/PhysX/Bullet 바이너리에 묶여 있었습니다. 이를 원본 파일 수정 없이 외부 읽기 전용으로 참조하며 `HavokProfile/physics_tests/`에 현대화 x64 하네스를 구축했습니다.

```mermaid
flowchart LR
    EXE["PhysicsBench_x64.exe (VS2022 x64 Release)<br/>CLI Headless + OpenGL GUI (F1-F4)"]
    PT["D:\HavokSDK\PhysicsTests (Read-Only)<br/>75 Benchmarks + Lib_Framework"]
    HK["Havok 2025.1.1 r1 (hknp)<br/>pbHavok2025World (Static Libs)"]
    BT["Bullet 2.76 (x64)<br/>pbBullet276World (Static Lib)"]
    JF["pb_jolt_forge.dll<br/>c5d16751 (/arch:AVX2 + Stage 3/4B)"]
    JS["pb_jolt_stock.dll<br/>ed003ce5 (Stock SSE2)"]

    PT --> EXE
    EXE --> HK
    EXE --> BT
    EXE -- "C-ABI (pbJoltBridge.h)" --> JF
    EXE -- "C-ABI (pbJoltBridge.h)" --> JS
```

- **이중 Jolt DLL 격리 (`pbJoltBridge.h`)**: `jolt-stock(ed003ce5)`과 `jolt-forge(c5d16751)`는 동일한 `JPH::*` 심볼과 전역 팩토리(`JPH::Factory::sInstance`)를 공유하므로 단일 링크가 불가합니다. 빌드 스크립트(`build.ps1`)가 `git archive`로 두 커밋을 읽기 전용 스냅샷 추출한 뒤 각각 독립 DLL(`pb_jolt_stock.dll`, `pb_jolt_forge.dll`)로 빌드해 런타임에 동시 로드·전환합니다.
- **어댑터 정합성 보정**:
  - 6종 형상(`Sphere`, `Capsule`, `Box`, `Polytope/ConvexHull`, `TriangleMesh`, `Compound`) + 3종 조인트(`Spherical`, `Prismatic`, `Revolute` + 모터/리밋 + 연결 바디 간 충돌 비활성화) + `pbPlunger` 피벗 키네마틱 + `pbParticlesOnInclinedPlanes` 레이캐스트 파티클 + `PB_CRITICAL_QUALITY`(CCD `LinearCast`/Swept) + `PB_WELDING_QUALITY`(내부 엣지 웰딩)을 4개 엔진 모두에 동일 규약으로 구현했습니다.
  - `pbBenchmark::~pbBenchmark()`가 바닥 바디를 먼저 파괴할 때 조인트 댕글링이 발생하지 않도록 Jolt·Bullet 양쪽 `destroyBody()`에 연결 제약 사전 해제 로직을 추가했습니다.

---

## 3. 전체 75종 및 카테고리별 성능 비교

### 3.1 전체 집계 (75종 전원 / 중·고부하 55종 `Demo 20..74`, 3회 중앙값)

| 구성 | 엔진 | 전체 75종 총 시간 | 전체 75종 기하평균 (`mean_ms`) | 전체 75종 기하평균 (`p50_ms`) | 고부하 55종 총 시간 | 고부하 55종 기하평균 | Stock 대비 (기하평균) |
|---|---|---:|---:|---:|---:|---:|---:|
| **1T 단일 P-core (`0x40`)** | **Havok 2025.1.1** | **29.04 s** | **0.1509 ms** | **0.1239 ms** | **28.23 s** | **0.4558 ms** | — |
| | **Jolt Forge (`c5d16751`)** | **85.35 s** | **0.3850 ms** | **0.3241 ms** | **84.30 s** | **1.2633 ms** | **1.077× (-6.6% 총시간)** |
| | Jolt Stock (`ed003ce5`) | 91.34 s | 0.4147 ms | 0.3456 ms | 90.09 s | 1.3705 ms | 1.000× |
| | Bullet 2.76 (1T) | 120.88 s | 0.4866 ms | 0.4312 ms | 120.13 s | 1.9335 ms | 0.852× |
| **4T 동종 4 P-core (`0x3C0`)** | **Havok 2025.1.1** | **11.68 s** | **0.1816 ms** | **0.1702 ms** | **11.02 s** | **0.2888 ms** | — |
| | **Jolt Forge (`c5d16751`)** | **33.10 s** | **0.3092 ms** | **0.2875 ms** | **32.24 s** | **0.6791 ms** | **1.073× (-6.3% 총시간)** |
| | Jolt Stock (`ed003ce5`) | 35.34 s | 0.3318 ms | 0.2975 ms | 34.42 s | 0.7134 ms | 1.000× |

### 3.2 카테고리별 기하평균 (`mean_ms`, 낮을수록 좋음)

#### 1T 단일 P-core (`0x40`)

| 카테고리 | 시나리오 수 | Havok 2025 | Jolt Forge | Jolt Stock | Bullet 2.76 | Forge vs Stock | Forge / Havok | Forge vs Bullet |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Basic | 15 | **0.0074** | 0.0167 | 0.0182 | 0.0119 | **1.09×** | 2.24× | 0.71× |
| Joints | 5 | **0.0066** | 0.0100 | 0.0096 | 0.0085 | 0.96× | 1.52× | 0.85× |
| Performance-Pyramid | 20 | **0.2530** | 1.1623 | 1.2213 | 1.1188 | **1.05×** | 4.59× | 0.96× |
| Performance-Boxes | 2 | **1.9500** | 16.1644 | 16.8772 | 11.7891 | **1.04×** | 8.29× | 0.73× |
| Performance-Convex | 6 | **1.4294** | 5.9975 | 6.4538 | 8.6483 | **1.08×** | 4.20× | **1.44×** |
| Performance-Mesh | 10 | **1.4094** | 2.7433 | 2.8403 | 6.5451 | **1.04×** | 1.95× | **2.39×** |
| Performance-Joints | 6 | **0.8491** | 1.0465 | 1.0301 | 2.2330 | 0.98× | 1.23× | **2.13×** |
| Performance-Compound | 1 | 0.0134 | **0.0090** | 0.0094 | 0.0121 | **1.04×** | **0.67× (승)** | **1.34×** |
| Particle | 1 | **0.3448** | 0.4175 | 0.6765 | 0.5347 | **1.62×** | 1.21× | **1.28×** |
| Compounds | 3 | **0.0933** | 0.1711 | 0.1741 | 0.2355 | **1.02×** | 1.83× | **1.38×** |
| Raycast | 6 | **0.2170** | 0.3712 | 0.5294 | 1.3743 | **1.43×** | 1.71× | **3.70×** |

#### 4T 동종 4 P-core (`0x3C0`)

| 카테고리 | 시나리오 수 | Havok 2025 | Jolt Forge | Jolt Stock | Forge vs Stock | Forge / Havok | 비고 |
|---|---:|---:|---:|---:|---:|---:|---|
| Basic | 15 | 0.0474 | **0.0339** | 0.0408 | **1.20×** | **0.72× (Forge 승)** | 경량 씬 디스패치 우위 |
| Joints | 5 | 0.0623 | **0.0410** | 0.0393 | 0.96× | **0.66× (Forge 승)** | 경량 조인트 씬 우위 |
| Performance-Pyramid | 20 | **0.2053** | 0.6933 | 0.6995 | **1.01×** | 3.38× | 무슬립 4 vs 12 솔버 반복 |
| Performance-Boxes | 2 | **0.6514** | 4.7749 | 4.9438 | **1.04×** | 7.33× | 무슬립 대규모 박스 접촉 |
| Performance-Convex | 6 | **0.5257** | 2.1318 | 2.1796 | **1.02×** | 4.05× | 1,024 컨벡스/캡슐/메시 |
| Performance-Mesh | 10 | **0.4766** | 1.0095 | 1.0172 | **1.01×** | 2.12× | Demo 60 Welding은 Forge 승 |
| Performance-Joints | 6 | **0.3321** | 0.4250 | 0.4082 | 0.96× | 1.28× | 400체인 대등(1.20~1.41×) |
| Performance-Compound | 1 | 0.0413 | **0.0209** | 0.0256 | **1.22×** | **0.51× (Forge 승)** | 1.98× 빠름 |
| Particle | 1 | **0.3543** | 0.3558 | 0.5449 | **1.53×** | **1.00× (동률)** | AVX2 레이캐스트 효과 |
| Compounds | 3 | **0.1483** | 0.1714 | 0.1715 | 1.00× | 1.16× | 근접 경쟁 |
| Raycast | 6 | **0.2657** | 0.3443 | 0.4698 | **1.36×** | 1.30× | 메시 레이캐스트 최대 1.76× |

> **승률 요약 (75종 기준)**:
> - **1T**: `Jolt Forge < Jolt Stock` **50/75** | `Jolt Forge < Bullet 2.76` **42/75** | `Jolt Forge < Havok 2025` **4/75** (`Demo 52, 59, 60, 69`)
> - **4T**: `Jolt Forge < Jolt Stock` **53/75** | `Jolt Forge < Havok 2025` **20/75** (Basic 13종, Joints 4종, `Demo 59, 60, 66, 69`)

---

## 4. `Forge-Refactoring-Physics` 최적화 단계별 절제 분석 (Stage 3 vs Stage 4B)

`thirdparty/jolt_physics` 내부 패치(`ed003ce5 → c5d16751`)의 기여도를 분리하기 위해 주요 고부하·레이캐스트 17종에서 **Stock SSE2 (`ed003ce5`)** vs **Forge Stage 3 (`c5d16751`, `/arch:AVX2` + 4B GSK mode 2, `--stage4 0`)** vs **Forge Stage 4B Full (`c5d16751`, `--stage4 31`)**를 3회 중앙값으로 실측했습니다.

| # | 시나리오 | 1T Stock | 1T Stage 3 | 1T Stage 4B | 1T S4B/Stk | 4T Stock | 4T Stage 3 | 4T Stage 4B | 4T S4B/S3 | 4T S4B/Stk |
|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 24 | 10 pyramids of height 10 | 1.5007 | 1.4584 | 1.5033 | 1.00× | 0.5968 | 0.5875 | **0.5867** | 1.00× | **1.02×** |
| 29 | 10 pyramids of height 20 | 7.1382 | 7.2844 | 7.3318 | 0.97× | 2.6401 | 3.5005\* | **2.4949** | — | **1.06×** |
| 34 | 10 pyramids of height 30 | 21.1055 | 19.5459 | **18.9727** | **1.11×** | 6.1024 | 7.1665\* | **5.8906** | — | **1.04×** |
| 40 | 3200 falling boxes | 13.6899 | 12.5434 | **12.0456** | **1.14×** | 3.7570 | 3.7463 | **3.5541** | **1.05×** | **1.06×** |
| 41 | 3200 falling boxes into a basket | 25.2367 | 27.0356 | **24.8659** | **1.01×** | 7.5322 | 6.3426 | **5.8560** | **1.08×** | **1.29×** |
| 44 | 1024 falling convex shapes in basket | 6.4634 | **6.0842** | 6.3421 | **1.02×** | 2.0375 | 2.0408 | **2.0205** | **1.01×** | **1.01×** |
| 46 | 1024 falling convex meshes | 6.1834 | **5.9406** | 6.2130 | 1.00× | 1.8644 | **1.8262** | 1.8304 | 1.00× | **1.02×** |
| 47 | 1024 random falling convex meshes | 6.7624 | 6.2063 | **6.0283** | **1.12×** | 1.8972 | 1.8580 | **1.8294** | **1.02×** | **1.04×** |
| 48 | Convex shapes falling randomly on mesh | 3.8200 | **2.4210** | 2.4552 | **1.56×** | 0.8448 | 0.8475 | **0.8438** | 1.00× | 1.00× |
| 55 | 400 revolute joint chains (L=10) | **3.6869** | 3.8656 | 3.8875 | 0.95× | **0.9926** | 1.0138 | 1.0059 | 1.01× | 0.99× |
| 58 | 400 spherical joint chains (L=10) | **2.5917** | 2.6707 | 2.6436 | 0.98× | **0.8586** | 0.8717 | 0.8707 | 1.00× | 0.99× |
| 67 | 1024 simple compound shapes | 3.8432 | **3.4223** | 3.4557 | **1.11×** | **1.1136** | 1.1559 | 1.1517 | 1.00× | 0.97× |
| 68 | 1024 complicated compound shapes | 0.5837 | 0.5253 | **0.4802** | **1.22×** | 0.2624 | **0.2582** | 0.2588 | 1.00× | **1.01×** |
| 70 | 1000 rays moving over a mesh | 1.5330 | 0.9038 | **0.9004** | **1.70×** | 1.2685 | 0.7449 | **0.7415** | 1.00× | **1.71×** |
| 71 | 1000 rays shooting across a mesh | 2.8659 | **1.6396** | 1.7320 | **1.65×** | 2.2245 | **1.3686** | 1.3742 | 1.00× | **1.62×** |
| 73 | 1000 rays moving over box matrix | 0.2218 | 0.1977 | **0.1957** | **1.13×** | 0.1960 | 0.1661 | **0.1659** | 1.00× | **1.18×** |
| 74 | 1000 rays shooting into box matrix | 0.4886 | 0.3907 | **0.3680** | **1.33×** | 0.3895 | **0.3160** | 0.3170 | 1.00× | **1.23×** |

> \* 참고: 4T `Stage 3` 단독 실행에서 Demo 29/34는 일시적 OS 백그라운드 스파이크가 유입되었으며, 별도 비트 격리 재측정(`stage4=0 vs 2 vs 8 vs 16 vs 24 vs 31`, 2회 반복)에서 Demo 34는 `stage4=0 6.26 ms` vs `stage4=31 6.23 ms`로 Stage 4B가 일관되게 빠르거나 동등했습니다.

**절제 실험 핵심 해석**:
1. **Stage 3 (`/arch:AVX2` + 4B Octahedral GSK warm-start mode 2)**가 **메시 레이캐스트(`1.62×~1.71×`)**, **박스 매트릭스 레이캐스트(`1.18×~1.33×`)**, **컨벡스-메시 충돌(`Demo 48 1.56×`, `Demo 47 1.12×`, `Demo 68 1.22×`)** 개선의 핵심 동력입니다.
2. **Stage 4B (`sCollideBoxVsBox` 15축 해석적 둥근 박스 SAT + L2 슈와츠안 `SortContacts` + 64-bit `LargeIslandSplitter`)**는 **대규모 박스-박스 충돌**에서 Stage 3 위에 추가 이득을 얹습니다: `Demo 41` (`3200 falling boxes in basket`, 4T) **+8% 추가 개선(`6.34 → 5.86 ms`, p50 `7.81 → 6.51 ms -16.6%`)**, `Demo 40` (`3200 falling boxes`, 4T) **+5% 추가 개선(`3.75 → 3.55 ms`, p50 `-10.6%`)**.
3. **순수 조인트 체인(`Demo 55, 58`)**은 충돌 비중이 극히 낮고 힌지/포인트 제약 솔버가 지배적이므로 Stage 3/4B 영향이 ±1~3%로 중립입니다.

---

## 5. 1T → 4T 동종 4 P-core 스케일링 및 Havok 2025 격차 분석

### 5.1 주요 고부하 씬 멀티스레드 스케일링 (`0x40` 1T → `0x3C0` 4T)

| # | 시나리오 | Havok 1T → 4T (배율) | Jolt Forge 1T → 4T (배율) | Jolt Stock 1T → 4T (배율) |
|---:|---|---:|---:|---:|
| 34 | 10 pyramids of height 30 (4,651바디) | 3.41 → 1.03 ms (**3.31×**) | 15.41 → 6.30 ms (**2.45×**) | 16.50 → 6.48 ms (**2.55×**) |
| 40 | 3200 falling boxes | 1.70 → 0.67 ms (**2.54×**) | 9.61 → 3.84 ms (**2.50×**) | 10.69 → 4.10 ms (**2.61×**) |
| 41 | 3200 falling boxes into a basket | 2.23 → 0.63 ms (**3.52×**) | 27.20 → 5.94 ms (**4.58×**) | 26.64 → 5.96 ms (**4.47×**) |
| 42 | 1024 toothpicks in basket (Normal) | 3.76 → 1.00 ms (**3.78×**) | 10.81 → 3.36 ms (**3.22×**) | 11.76 → 3.28 ms (**3.59×**) |
| 43 | 1024 toothpicks in basket (CCD Critical) | 5.70 → 1.76 ms (**3.24×**) | 8.65 → 3.13 ms (**2.76×**) | 9.17 → 3.29 ms (**2.79×**) |
| 47 | 1024 random falling convex meshes | 0.99 → 0.33 ms (**2.99×**) | 6.43 → 1.85 ms (**3.48×**) | 6.63 → 1.91 ms (**3.47×**) |
| 55 | 400 revolute joint chains (L=10, 4,001바디) | 3.48 → 0.89 ms (**3.92×**) | 3.79 → 1.07 ms (**3.55×**) | 3.46 → 1.02 ms (**3.38×**) |
| 58 | 400 spherical joint chains (L=10, 4,001바디) | 2.09 → 0.64 ms (**3.25×**) | 2.59 → 0.91 ms (**2.86×**) | 2.63 → 0.89 ms (**2.96×**) |
| 60 | Debris on bumpy plane (Welding) | 5.19 → 1.26 ms (**4.11×**) | 3.70 → **1.06 ms** (**3.49×**) | 3.81 → 1.12 ms (**3.42×**) |
| 67 | 1024 simple compound shapes | 1.66 → 0.49 ms (**3.36×**) | 3.49 → 1.22 ms (**2.86×**) | 3.57 → 1.22 ms (**2.92×**) |

> **참고**: `Demo 70~74` Raycast 시나리오는 벤치마크 코드가 메인 스레드 루프에서 `castRay()`를 1,000회 순차 호출하므로 4T 스케일링이 `~1.0×`인 것이 정상입니다.

### 5.2 `Forge-Refactoring-Physics` Stage 5+에 대한 공학적 시사점

`PhysicsTests` 75종 결과는 기존 Godot 복셀 폭파 벤치마크([HAVOK_VS_JOLT_BENCHMARK.md](HAVOK_VS_JOLT_BENCHMARK.md))와 상호 보완적인 구조적 진단을 제공합니다.

1. **이미 추격 완료·우위 확보 영역**: 경량~중규모 씬 디스패치(`Basic/Joints` **1.4~2.85× 우위**), 웰딩 메시(`Demo 60` **1.19× 우위**), 레이캐스트 파티클(`Demo 65` **1.00× 동률**), 대규모 400 조인트 체인(`Demo 55` **1.20× 근접**), 컴파운드(`1.16×`), 레이캐스트(`1.30×`).
2. **남은 핵심 병목 — 대규모 접촉 솔버 (`Performance-Pyramid 3.38×`, `Boxes 7.33×`, `Convex 4.05×`)**:
   - **원인 ① 기본 솔버 반복 수 3× 차이**: Havok `SOLVER_TYPE_4ITERS_MEDIUM`은 4회 반복인 반면 Jolt 기본값은 속도 10회 + 위치 2회 = 12회 반복입니다. 무슬립(`allow_sleep=0`) 조건에서 4,650개 피라미드 박스가 매 프레임 12회 솔버 패스를 수행하므로 솔버 비중이 절대적입니다.
   - **원인 ② 4-wide SIMD 제약 배치화**: Havok `hknp`는 독립 접촉 제약 4개를 SIMD 레인에 병렬 패킹(SoA)해 솔버 루프를 실행하는 반면, Jolt는 제약 단위 스칼라 루프(매니폴드 내부 4점만 벡터화) 구조입니다.
   - **Stage 5+ 우선순위 제언**: Stage 3~4B로 협역 충돌(Box SAT·GSK)·레이캐스트(AVX2)·정렬(SortContacts)이 크게 개선된 만큼, 다음 단계는 **접촉 솔버 반복 수 적응형 스케일링 / 솔버 SIMD 배치화 / 바디·서브아일랜드 단위 슬립 개선**에 집중하는 것이 최대 ROI를 제공합니다.

---

## 6. 전체 75종 벤치마크 상세 결과표 (`mean_ms`, 3회 중앙값)

> 단위: `ms/frame` (낮을수록 좋음). `Forge/Stock = Jolt-Stock / Jolt-Forge` (`> 1.00×`는 Jolt Forge 우위). Bullet 2.76은 x64 1T 기준선.

| # | 카테고리 | 시나리오 | 프레임 | 1T Havok | 1T Jolt-Forge | 1T Jolt-Stock | 1T Bullet | 1T Forge/Stock | 4T Havok | 4T Jolt-Forge | 4T Jolt-Stock | 4T Forge/Stock |
|---:|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | Basic | A falling box | 200 | 0.0017 | 0.0035 | 0.0040 | 0.0024 | 1.15× | 0.0367 | 0.0165 | 0.0730 | 4.42× |
| 1 | Basic | Falling convex shapes on triangle mesh plane | 300 | 0.0043 | 0.0136 | 0.0131 | 0.0241 | 0.96× | 0.0452 | 0.0287 | 0.0273 | 0.95× |
| 2 | Basic | Varying restitution | 400 | 0.0024 | 0.0036 | 0.0035 | 0.0036 | 0.98× | 0.0356 | 0.0171 | 0.0453 | 2.65× |
| 3 | Basic | Varying friction on cubes | 400 | 0.0034 | 0.0090 | 0.0098 | 0.0066 | 1.09× | 0.0364 | 0.0243 | 0.0220 | 0.90× |
| 4 | Basic | Varying friction on slabs | 400 | 0.0036 | 0.0091 | 0.0094 | 0.0067 | 1.03× | 0.0380 | 0.0202 | 0.0207 | 1.03× |
| 5 | Basic | Varying friction on poles | 400 | 0.0037 | 0.0101 | 0.0095 | 0.0061 | 0.95× | 0.0382 | 0.0209 | 0.0223 | 1.06× |
| 6 | Basic | Friction test | 250 | 0.0126 | 0.0417 | 0.0817 | 0.0343 | 1.96× | 0.0452 | 0.0418 | 0.0446 | 1.07× |
| 7 | Basic | A tilted box moving along the tilted axis | 200 | 0.0018 | 0.0034 | 0.0033 | 0.0019 | 0.97× | 0.0337 | 0.0153 | 0.0158 | 1.03× |
| 8 | Basic | Friction on varying slopes | 250 | 0.0063 | 0.0182 | 0.0195 | 0.0167 | 1.07× | 0.0436 | 0.0296 | 0.0315 | 1.07× |
| 9 | Basic | Sliding box on inclined box | 600 | 0.0024 | 0.0052 | 0.0056 | 0.0037 | 1.08× | 0.0363 | 0.0177 | 0.0188 | 1.06× |
| 10 | Basic | Sliding box on inclined plane | 600 | 0.0044 | 0.0085 | 0.0075 | 0.0055 | 0.88× | 0.0385 | 0.0197 | 0.0202 | 1.02× |
| 11 | Basic | Box sliding on wedge on triangle mesh plane | 600 | 0.0064 | 0.0146 | 0.0133 | 0.0079 | 0.91× | 0.0411 | 0.0290 | 0.0261 | 0.90× |
| 12 | Basic | Penetration recovery | 400 | 0.0109 | 0.0421 | 0.0537 | 0.0124 | 1.28× | 0.0481 | 0.0584 | 0.0671 | 1.15× |
| 13 | Basic | Plunger Normal quality | 1000 | 0.3574 | 0.5128 | 0.5687 | 0.3059 | 1.11× | 0.1412 | 0.3132 | 0.3253 | 1.04× |
| 14 | Basic | Plunger Critical quality-Continous Physics | 1000 | 0.3900 | 0.4236 | 0.5472 | 0.3594 | 1.29× | 0.1674 | 0.3039 | 0.3317 | 1.09× |
| 15 | Joints | A 30 links chain | 600 | 0.0244 | 0.0282 | 0.0238 | 0.0305 | 0.85× | 0.0509 | 0.0377 | 0.0356 | 0.95× |
| 16 | Joints | A 30 links suspension bridge | 600 | 0.0231 | 0.0507 | 0.0530 | 0.0379 | 1.05× | 0.0609 | 0.0672 | 0.0901 | 1.34× |
| 17 | Joints | A slider crank | 600 | 0.0036 | 0.0055 | 0.0054 | 0.0051 | 0.98× | 0.0679 | 0.0482 | 0.0358 | 0.74× |
| 18 | Joints | A heavy box with mass 500 hanging on a lighter rope | 300 | 0.0024 | 0.0035 | 0.0033 | 0.0027 | 0.94× | 0.0666 | 0.0233 | 0.0333 | 1.43× |
| 19 | Joints | A heavy box swinging by sperichal constraints | 300 | 0.0025 | 0.0036 | 0.0036 | 0.0029 | 0.98× | 0.0672 | 0.0408 | 0.0243 | 0.60× |
| 20 | Performance-Pyramid | 1 pyramids of height 10 | 400 | 0.0280 | 0.1285 | 0.1282 | 0.1442 | 1.00× | 0.1188 | 0.1897 | 0.1942 | 1.02× |
| 21 | Performance-Pyramid | 2 pyramids of height 10 | 400 | 0.0648 | 0.3003 | 0.3100 | 0.2771 | 1.03× | 0.1721 | 0.3270 | 0.3316 | 1.01× |
| 22 | Performance-Pyramid | 3 pyramids of height 10 | 400 | 0.0925 | 0.4115 | 0.4365 | 0.3641 | 1.06× | 0.2121 | 0.3879 | 0.4001 | 1.03× |
| 23 | Performance-Pyramid | 5 pyramids of height 10 | 400 | 0.1614 | 0.6732 | 0.7657 | 0.6749 | 1.14× | 0.2341 | 0.5947 | 0.6133 | 1.03× |
| 24 | Performance-Pyramid | 10 pyramids of height 10 | 400 | 0.3096 | 1.4166 | 1.3675 | 1.2930 | 0.97× | 0.1713 | 0.5810 | 0.5930 | 1.02× |
| 25 | Performance-Pyramid | 1 pyramids of height 20 | 400 | 0.1121 | 0.5085 | 0.5876 | 0.5103 | 1.16× | 0.1351 | 0.5099 | 0.4304 | 0.84× |
| 26 | Performance-Pyramid | 2 pyramids of height 20 | 400 | 0.2480 | 1.0747 | 1.1957 | 1.0780 | 1.11× | 0.1684 | 0.6514 | 0.6991 | 1.07× |
| 27 | Performance-Pyramid | 3 pyramids of height 20 | 400 | 0.3397 | 1.5936 | 1.7443 | 1.5853 | 1.09× | 0.2087 | 0.8818 | 0.9347 | 1.06× |
| 28 | Performance-Pyramid | 5 pyramids of height 20 | 400 | 0.5418 | 2.6113 | 2.7965 | 2.4361 | 1.07× | 0.2770 | 1.4526 | 1.4970 | 1.03× |
| 29 | Performance-Pyramid | 10 pyramids of height 20 | 400 | 1.1098 | 5.8054 | 6.0745 | 5.6650 | 1.05× | 0.4784 | 2.7336 | 2.7682 | 1.01× |
| 30 | Performance-Pyramid | 1 pyramids of height 30 | 400 | 0.3137 | 1.3292 | 1.3155 | 1.2128 | 0.99× | 0.1880 | 0.8743 | 0.8686 | 0.99× |
| 31 | Performance-Pyramid | 2 pyramids of height 30 | 400 | 0.5243 | 2.3557 | 2.4787 | 2.1446 | 1.05× | 0.2585 | 1.2723 | 1.3396 | 1.05× |
| 32 | Performance-Pyramid | 3 pyramids of height 30 | 400 | 0.7949 | 3.7694 | 5.0148 | 3.5449 | 1.33× | 0.3461 | 1.9143 | 1.8811 | 0.98× |
| 33 | Performance-Pyramid | 5 pyramids of height 30 | 400 | 1.4454 | 6.8790 | 7.0748 | 6.7001 | 1.03× | 0.5812 | 3.2261 | 3.2315 | 1.00× |
| 34 | Performance-Pyramid | 10 pyramids of height 30 | 400 | 3.4074 | 15.4117 | 16.5011 | 15.8310 | 1.07× | 1.0291 | 6.3012 | 6.4837 | 1.03× |
| 35 | Performance-Pyramid | 5 pyramids of height 5 | 400 | 0.0321 | 0.1555 | 0.1516 | 0.1559 | 0.97× | 0.0744 | 0.1075 | 0.1082 | 1.01× |
| 36 | Performance-Pyramid | 10 pyramids of height 5 | 400 | 0.0995 | 0.3514 | 0.3533 | 0.3087 | 1.01× | 0.0978 | 0.1750 | 0.1759 | 1.01× |
| 37 | Performance-Pyramid | 20 pyramids of height 5 | 400 | 0.1420 | 0.6904 | 0.7362 | 0.6590 | 1.07× | 0.1029 | 0.2936 | 0.2976 | 1.01× |
| 38 | Performance-Pyramid | 30 pyramids of height 5 | 400 | 0.2087 | 1.1188 | 1.0317 | 1.0743 | 0.92× | 0.1258 | 0.4297 | 0.4216 | 0.98× |
| 39 | Performance-Pyramid | 50 pyramids of height 5 | 400 | 0.3980 | 1.9159 | 1.8552 | 1.8523 | 0.97× | 0.1701 | 0.6631 | 0.6583 | 0.99× |
| 40 | Performance-Boxes | 3200 falling boxes | 600 | 1.7028 | 9.6069 | 10.6915 | 9.6755 | 1.11× | 0.6697 | 3.8415 | 4.0989 | 1.07× |
| 41 | Performance-Boxes | 3200 falling boxes into a basket | 600 | 2.2330 | 27.1979 | 26.6417 | 14.3644 | 0.98× | 0.6336 | 5.9350 | 5.9627 | 1.00× |
| 42 | Performance-Convex | 1024 toothpicks into a basket Normal quality | 500 | 3.7643 | 10.8101 | 11.7643 | 16.4713 | 1.09× | 0.9967 | 3.3567 | 3.2797 | 0.98× |
| 43 | Performance-Convex | 1024 toothpicks into a basket Critical quality-Continuos physics | 500 | 5.6967 | 8.6547 | 9.1748 | 13.8637 | 1.06× | 1.7559 | 3.1338 | 3.2855 | 1.05× |
| 44 | Performance-Convex | 1024 falling convex shapes into a basket | 500 | 1.0239 | 4.8325 | 5.2724 | 8.4346 | 1.09× | 0.4056 | 2.0195 | 2.0699 | 1.02× |
| 45 | Performance-Convex | 1024 falling capsules in a basket | 500 | 0.4718 | 2.9240 | 2.9026 | 2.9689 | 0.99× | 0.2525 | 1.2044 | 1.2583 | 1.04× |
| 46 | Performance-Convex | 1024 falling convex meshes | 500 | 0.8347 | 5.4767 | 6.5967 | 7.5537 | 1.20× | 0.3565 | 1.9845 | 2.0015 | 1.01× |
| 47 | Performance-Convex | 1024 random falling convex meshes | 500 | 0.9863 | 6.4280 | 6.6315 | 9.6863 | 1.03× | 0.3303 | 1.8484 | 1.9086 | 1.03× |
| 48 | Performance-Mesh | Convex shapes falling Randomly on mesh | 500 | 1.0825 | 2.3958 | 2.4603 | 7.1369 | 1.03× | 0.4992 | 0.8875 | 0.8943 | 1.01× |
| 49 | Performance-Mesh | Convex shapes falling on mesh with heavy boxes (Normal) | 500 | 1.5043 | 2.3573 | 2.3186 | 9.3223 | 0.98× | 0.5105 | 1.0421 | 0.9520 | 0.91× |
| 50 | Performance-Mesh | Convex shapes falling on mesh with heavy boxes (Critical CCD) | 500 | 3.3001 | 6.5428 | 6.9859 | 9.8333 | 1.07× | 0.6201 | 2.5821 | 2.3305 | 0.90× |
| 51 | Performance-Mesh | Convex shapes falling on irregular mesh | 500 | 1.5935 | 3.1674 | 3.0991 | 16.8003 | 0.98× | 0.5086 | 1.1909 | 1.2009 | 1.01× |
| 52 | Performance-Mesh | Convex shapes falling regularly on mesh | 500 | 1.6205 | 1.5777 | 1.6363 | 7.3899 | 1.04× | 0.4720 | 0.7163 | 0.7201 | 1.01× |
| 53 | Performance-Joints | 100 revolute joint chains of length 5 | 400 | 0.3073 | 0.3954 | 0.3728 | 0.5789 | 0.94× | 0.1615 | 0.1725 | 0.1647 | 0.95× |
| 54 | Performance-Joints | 400 revolute joint chains of length 5 | 400 | 1.2567 | 1.6482 | 1.6437 | 3.3436 | 1.00× | 0.4644 | 0.5634 | 0.5471 | 0.97× |
| 55 | Performance-Joints | 400 revolute joint chains of length 10 | 400 | 3.4765 | 3.7898 | 3.4555 | 8.5124 | 0.91× | 0.8860 | 1.0661 | 1.0215 | 0.96× |
| 56 | Performance-Joints | 100 spherical joint chains of length 5 | 400 | 0.2130 | 0.2354 | 0.2570 | 0.4680 | 1.09× | 0.1075 | 0.1431 | 0.1301 | 0.91× |
| 57 | Performance-Joints | 400 spherical joint chains of length 5 | 400 | 0.6278 | 0.8726 | 0.8349 | 2.1168 | 0.96× | 0.2927 | 0.4384 | 0.4351 | 0.99× |
| 58 | Performance-Joints | 400 spherical joint chains of length 10 | 400 | 2.0878 | 2.5898 | 2.6292 | 7.5940 | 1.02× | 0.6416 | 0.9058 | 0.8872 | 0.98× |
| 59 | Performance-Compound | Compound asteroids in space near a planet | 600 | 0.0134 | 0.0090 | 0.0094 | 0.0121 | 1.04× | 0.0413 | 0.0209 | 0.0256 | 1.22× |
| 60 | Performance-Mesh | Convex object falling of bumpy plane Welding quality | 500 | 5.1854 | 3.7040 | 3.8141 | 5.7773 | 1.03× | 1.2627 | 1.0624 | 1.1156 | 1.05× |
| 61 | Performance-Mesh | Convex object falling of bumpy plane Debris quality | 500 | 3.0574 | 3.8382 | 4.3068 | 6.0214 | 1.12× | 0.8161 | 1.0855 | 1.1719 | 1.08× |
| 62 | Performance-Mesh | Convex objects falling in AABB of other objects without collision | 200 | 0.4938 | 2.1841 | 2.2177 | 5.5107 | 1.02× | 0.2620 | 0.8147 | 0.8450 | 1.04× |
| 63 | Performance-Mesh | Convex shapes dropped in triangle soup | 500 | 0.5085 | 1.5946 | 1.6467 | 2.3855 | 1.03× | 0.2392 | 0.6154 | 0.6354 | 1.03× |
| 64 | Performance-Mesh | Convex shapes dropped in triangle soup (continuous) | 500 | 0.5598 | 2.6401 | 2.8184 | 3.8838 | 1.07× | 0.2467 | 0.9331 | 0.9847 | 1.06× |
| 65 | Particle | Particle Test | 1000 | 0.3448 | 0.4175 | 0.6765 | 0.5347 | 1.62× | 0.3543 | 0.3558 | 0.5449 | 1.53× |
| 66 | Compounds | Simple compound shape falling | 200 | 0.0018 | 0.0029 | 0.0030 | 0.0028 | 1.03× | 0.0417 | 0.0150 | 0.0152 | 1.02× |
| 67 | Compounds | 1024 simple compound shapes falling into a basket | 400 | 1.6554 | 3.4864 | 3.5674 | 6.7643 | 1.02× | 0.4922 | 1.2189 | 1.2205 | 1.00× |
| 68 | Compounds | 1024 complicated compound shapes falling into a basket | 400 | 0.2772 | 0.5006 | 0.4998 | 0.6995 | 1.00× | 0.1588 | 0.2762 | 0.2713 | 0.98× |
| 69 | Raycast | 200 rays on some shapes | 800 | 0.0380 | 0.0343 | 0.0496 | 0.2325 | 1.44× | 0.0722 | 0.0472 | 0.0467 | 0.99× |
| 70 | Raycast | 1000 rays moving over a mesh | 800 | 0.6466 | 0.9318 | 1.4858 | 1.9461 | 1.59× | 0.6117 | 0.7926 | 1.3630 | 1.72× |
| 71 | Raycast | 1000 rays shooting across a mesh | 800 | 0.8668 | 1.6138 | 2.7228 | 2.5486 | 1.69× | 0.8973 | 1.4328 | 2.5181 | 1.76× |
| 72 | Raycast | 1000 rays shooting across a mesh and some cylinders | 800 | 0.3219 | 0.6676 | 1.0233 | 4.2787 | 1.53× | 0.3894 | 0.5727 | 0.8515 | 1.49× |
| 73 | Raycast | 1000 rays moving over a matrix of boxes | 800 | 0.0816 | 0.1871 | 0.2303 | 0.7528 | 1.23× | 0.1188 | 0.1683 | 0.1973 | 1.17× |
| 74 | Raycast | 1000 rays shooting into a matrix of boxes | 800 | 0.1868 | 0.4060 | 0.4654 | 1.8139 | 1.15× | 0.1919 | 0.3223 | 0.3993 | 1.24× |

---

## 7. 재현 방법 및 원자료

```powershell
# 1) VS2022 x64 4-엔진 바이너리 및 이중 Jolt DLL 빌드
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\build.ps1

# 2) 전체 75종 1T(0x40) + 4 P-core(0x3C0) + 17종 Stage 3/4B 절제 벤치마크 (3회 중앙값)
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\run_benchmark.ps1 -Suite all -Repeats 3

# 3) 물리 궤적 정합성 검증 (--verify)
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --headless --verify --engines all --threads 1 --affinity 0x40 --max-frames 120 --demos 0,13,17,20,34,41,47,55,67

# 4) 인터랙티브 OpenGL 4-엔진 GUI (F1 Havok2025 / F2 Jolt-Forge / F3 Jolt-Stock / F4 Bullet2.76, 1-8 스레드)
HavokProfile\physics_tests\Run_PhysicsTests_GUI.bat

# 5) 인터랙티브 웹 대시보드 재생성 및 로컬 웹 서버 실행
python HavokProfile\physics_tests\build_dashboard.py
node HavokProfile\physics_tests\serve_dashboard.mjs 18195
```

- 인터랙티브 웹 대시보드: [physicstests_4engine_dashboard.html](physicstests_4engine_dashboard.html)
- 원자료:
  - `HavokProfile/physics_tests/results/environment.json`
  - `HavokProfile/physics_tests/results/1t_pcore/summary.csv` (300 rows)
  - `HavokProfile/physics_tests/results/4t_4pcore/summary.csv` (225 rows)
  - `HavokProfile/physics_tests/results/ablation/summary.csv` (102 rows)
- 하네스 소스 및 안내: `HavokProfile/physics_tests/README.md`, `HavokProfile/physics_tests/src/`
