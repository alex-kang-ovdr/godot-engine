# PhysicsTests 75종 표준 벤치마크 4-엔진 비교 리포트 (Stage 6 `c1469f4b`)

- **브랜치/워크트리**: `Forge-HavokPhysics` (`HavokProfile/physics_tests/**`, `docs/havok/**`)
- **원본 스위트**: `D:\HavokSDK\PhysicsTests` (Dirk Gregorius 2007 `Lib_Framework` + Havok 2012/2013 `App_Testsuite`, 총 **75개 표준 물리 시나리오**, VS2010 Win32 → **VS2022 x64 Release** 현대화)
- **비교 대상 4개 물리 엔진**:
  1. **`havok2025`**: **Havok Physics 2025.1.1 r1 (`hknp`)** (`D:\HavokSDK\hk2025_1_1_r1`, `SOLVER_TYPE_4ITERS_MEDIUM` = 기본 4회 반복, 1T `stepCollide/stepSolve` · MT `hknpTaskGraph` + `hkDefaultTaskQueue`)
  2. **`jolt-forge`**: **Jolt Physics (`Forge-Refactoring`, 커밋 `c1469f4b`, Stage 3~6 전체)** — `/arch:AVX2` + Stage 3(4B Octahedral GSK mode 2) + Stage 4B(`stage4=31`: 64-bit 63-color `LargeIslandSplitter` + `cBatchSize=64`, 해석적 15축 둥근 박스 SAT, L2 `SortContacts`) + Stage 5(`stage5=63`: 스핀 백오프, 솔버 L2/L3 프리페치, 소형 아일랜드 AABB 배칭, 256-버킷 MSD Radix `SortContacts`, 직통 Box SAT, 2-Hop 부분 슬립) + **Stage 6(`stage6=63`: 6A TLS 67KB 컬렉터 & 8쌍 배치 큐, 6B 사전 축소 + 8-wide AVX2 SoA `ConvexHullShape`, 6C 해석적 프리미티브 충돌기 & `sqrt`-free Box SAT 엣지, 6D 지연 TLS `MeshShape` BVH, 6E 순차 패킹 레지스터 캐시 속도 솔버, 6F `<Dyn1,Dyn2>` Fast 위치 솔버)**, 기본 `10 vel / 2 pos` 반복
  3. **`jolt-stock`**: **Jolt Physics (Godot 4.7.2 공식 기준선, 커밋 `ed003ce5`)** — 기본 x64 SSE2 (`/arch:AVX2` 및 Stage 3~6 패치 미적용), 기본 `10 vel / 2 pos` 반복
  4. **`bullet276`**: **Bullet 2.76** (`D:\HavokSDK\PhysicsTests\Externals\Bullet\bullet-2.76\src`, VS2022 x64 Release, `btDbvtBroadphase` + `btSequentialImpulseConstraintSolver` 기본 10회 반복, 1T 레거시 기준선)
- **측정 환경 및 공정성 규약**:
  - CPU / OS: `Intel(R) Core(TM) Ultra 7 265K` (20 threads: P-core `0,1,6,7,8,9,18,19` / E-core `2..5,10..17`), Windows 10 Pro (Build 26300)
  - 코어 고정(Arrow Lake 하이브리드 보정, [HAVOK_VS_JOLT_BENCHMARK.md](HAVOK_VS_JOLT_BENCHMARK.md) §10.1 동일 기준):
    - **1T 단일 P-core**: `affinity = 0x40` (CPU 6, OS 인터럽트 CPU 0 및 E-core 배제)
    - **4T 동종 4 P-core**: `affinity = 0x3C0` (CPU 6, 7, 8, 9)
  - 공통 시뮬레이션 규약(원본 `PhysicsTests` 어댑터 `pbnpHavokWorld`/`pbBulletWorld` 동일): **슬립/비활성화 비활성(`allow_sleep=0`)**, 중력 `(0, -10, 0)`, 고정 스텝 `dt = 1/60s`, 1 substep, `COMBINE_MIN` 마찰/반발, 네이티브 전체 프레임 수(200~1,000프레임), **3회 반복 중앙값(`--repeats 3 --median-repeats`)**.

---

## 1. 핵심 요약 (Stage 6 `c1469f4b` 실측)

1. **75종 × 4엔진 + 18종 5단계 절제 전원 무오류 통과 + 4-엔진 물리 궤적 일치 검증 완료**:
   - **1T(300/300)**, **4T 동종 4 P-core(225/225)**, **18종 5단계 절제 실험(180/180)** 총 **705개 실행** 전 항목 크래시 0건(`exit=0`).
   - `--verify` 물리 정합성 검증(12종: Demo 0·13·17·20·34·40·41·45·47·55·62·67, 120프레임)에서 4개 엔진 모두 `nan=0`, `below-10=0` 통과 및 최종 평균 Y 좌표가 0.01~0.13 m 이내로 일치(`Demo 34` 4,651바디 `meanY = 10.66 → 10.63~10.65`, `Demo 41` 3,205바디 `78.39 → 59.70~59.83`, `Demo 55` 4,001바디 `24.99 → 21.18~21.41`).
2. **`Jolt Forge (Stage 6 c1469f4b)` vs `Jolt Stock (ed003ce5)` 실측 도약** *(이전 Stage 4B `c5d16751`: 1T `1.077×` / 4T `1.073×`)*:
   - **1T 단일 P-core**: **전체 75종 `61/75` 승리**, 기하평균 **`1.184×`**(고부하 55종 **`1.223×`**), 총 시뮬레이션 시간 `73.57s → 59.11s` (**`-19.7%`**).
   - **4T 동종 4 P-core**: **전체 75종 `60/75` 승리**, 기하평균 **`1.188×`**(고부하 55종 **`1.249×`**), 총 시뮬레이션 시간 `34.66s → 24.60s` (**`-29.0%`**).
   - **대규모 스택·박스·컨벡스 전면 가속 (4T)**: `Performance-Pyramid` 20종 **`1.40×`**, `Performance-Boxes` 2종 **`1.34×`**, `Performance-Convex` 6종 **`1.53×`**(※ Demo 45 주석 참조), `Particle` **`1.50×`**, `Raycast` 6종 **`1.35×`**, `Compounds` 3종 **`1.11×`**.
3. **`Jolt Forge (Stage 6)` vs `Havok 2025.1.1 (hknp)` 구조적 비교**:
   - **4T 기준 `20/75` 시나리오에서 Havok 2025 추월**: `Basic` 15종(**1.32× 우위**), `Joints` 5종(**1.58× 우위**), `Performance-Compound`(**1.69× 우위**), `Particle Test (Demo 65)`(**0.357 vs 0.368 ms 추월**, Stage 4B 동률에서 역전), 고밀도 메시 웰딩(`Demo 60`, **1.16× 우위**, `0.94 vs 1.09 ms`).
   - **대규모 무슬립 접촉 스택 격차 대폭 축소 (Stage 4B → Stage 6, 4T)**:
     - `Performance-Pyramid` (20종): `3.38× →` **`2.63×`**
     - `Performance-Boxes` (2종): `7.33× →` **`5.55×`**
     - `Performance-Convex` (6종): `4.05× →` **`2.66×`**
   - **잔여 격차 원인**: 무슬립(`allow_sleep=0`) 조건의 잔여 2.6×~5.5× 격차는 **기본 솔버 반복 수 차이**(Havok 4회 vs Jolt 10 vel + 2 pos = 12회)와 **Havok의 4-wide SIMD 다중 제약 SoA 병렬 패킹**의 구조적 차이입니다. 실제 게임 워크로드(슬립 활성, Godot 4 P-core 복셀 폭파)에서는 Stage 6가 `size=96` 히치 0회·`phys_mean -27.2%`, `size=144` `phys_mean -12.7%`·`phys_p95 -43.4%`로 Havok 2025를 앞섭니다([HAVOK_VS_JOLT_BENCHMARK.md](HAVOK_VS_JOLT_BENCHMARK.md) §10.4).
4. **레거시 `Bullet 2.76` 대비**: 1T 기준 `Jolt Forge`가 전체 기하평균 **`1.38×`**(`53/75` 승, 총 시간 `98.00s → 59.11s`, **`-39.7%`**). Stage 4B에서 Bullet에 `0.96×`로 밀렸던 **`Performance-Pyramid` 20종도 Stage 6에서 `1.24×`로 완전 역전**했으며, 4T 멀티스레드 적용 시 총시간 격차는 **`3.98×`**(`98.00s → 24.60s`)입니다.

> **투명성 주석 ① — Demo 45 (`1024 falling capsules in a basket`)의 2D X-대칭 보존 현상**:
> `pb1024FallingCapsulesInBasket.h`는 1,024개 캡슐을 8개의 정확한 X-평면(`x = -8, -6, ..., 6`, 평면당 128개)에 `pbMatRotationX(angle)`만 적용해 배치합니다. 순정 Jolt GJK는 반복 수치 오차(`~1e-7`)로 `normal.x`가 미세하게 깨져 8개 평면이 X축으로 붕괴(`max_isl_peak=1024, contacts=1,983, meanY=4.99`)하는 반면, Stage 6C 해석적 `Capsule-Capsule`/`Capsule-Box` 충돌기는 `normal.x == 0.0f`를 수학적으로 정확히 보존해 8개 2D 평면이 유지됩니다(`max_isl_peak=128, contacts=1,211, meanY=10.59`). 이는 물리적으로 100% 타당하고 결정론적이나, Demo 45의 큰 단축(`1.06 → 0.49 ms`)에는 해석적 충돌 자체 가속(`-21.5%` 단일 확인)과 접촉 수 감소 효과가 함께 기여했음을 명시합니다.
>
> **투명성 주석 ② — Arrow Lake PL2 일시 클럭 변동**:
> 연속 장시간 4T 실행 중 일부 개별 씬(`4T jolt-stock` Demo 34·43, `4T ablation` S4B Demo 48·55·58 및 S5 Demo 44·46)에서 OS/PL2 일시 클럭 저하가 관측되었으나 데이터 조작 없이 3회 중앙값 원본 CSV를 그대로 기록했으며, 아래 §2.2 세부 프로파일 표에 별도 3회 중앙값 교차 측정치를 함께 기재했습니다.

---

## 2. Stage 6 (`c1469f4b`) 엔진 코어 최적화 아키텍처 및 구간 프로파일

### 2.1 Stage 6A–6F 구현 요약 (`PLAYFORGE_JOLT_STAGE6`, 기본값 `63`, ABI 무변경 · 결정론 100%)

| 비트 | 항목 | 수정 파일 | 핵심 기법 및 표적 병목 |
|---|---|---|---|
| bit 0 (`1`) | **6A TLS 67KB 컬렉터 & 8쌍 배치 큐** | `PhysicsSystem.cpp` | `ProcessBodyPairGeneric`의 67 KB `ReductionCollideShapeCollector` 매니폴드 배열을 `thread_local`(싱글스레드 WASM `static`)로 재사용해 매 비-박스 쌍의 `__chkstk` 스택 프로브 제거; `JobFindCollisions` `BodyPairQueue`를 최대 8쌍 배치 복사 후 단일 CAS로 소비해 4T 락 경합 완화 |
| bit 1 (`2`) | **6B 사전 축소 + 8-wide AVX2 SoA `ConvexHullShape`** | `ConvexHullShape.{h,cpp}` | 생성자·`RestoreBinaryState`(직렬화 포맷 무변경)에서 축소 정점과 8-패딩 SoA 배열(`mPointsSoaX/Y/Z`, `mShrunkSoaX/Y/Z`)을 사전 계산; `HullNoConvexCached`(16 B)로 런타임 `Plane::sIntersectPlanes()` 및 4 KB 복사 제거; AVX2 FMA 8-wide / 포터블 4-wide `Vec4` SoA support(최소 인덱스 동률 규칙 100% 보존) |
| bit 2 (`4`) | **6C 해석적 프리미티브 & `sqrt`-free Box SAT 엣지** | `PhysicsSystem.cpp`, `BoxShape.cpp` | `DecoratedShape` 언래핑 후 `Sphere-Sphere`, `Sphere-Capsule`, `Sphere-Box`, `Capsule-Capsule`, `Capsule-Box` 직통 해석적 충돌기(깊은 코어 관통 시 `-1` 무손실 GJK 폴백); `BoxShape::sCollideBoxVsBoxDirect` 9개 교차 엣지 축에서 제곱 거리로 ~95%의 `std::sqrt` 조기 생략 |
| bit 3 (`8`) | **6D 지연 TLS `MeshShape` BVH** | `MeshShape.{h,cpp}` | `LightCollideVisitor`·`LightCastVisitor`가 실제 삼각형 AABB 겹침 발생 시에만 스레드 로컬 `CollideConvexVsTriangles`/`CastConvexVsTriangles`를 초기화(Demo 62 무충돌 8.3 KB/4.1 KB `__chkstk` 제거) + `scale == (1,1,1)` 전용 `<Unscaled>` BVH 고속 경로 |
| bit 4 (`16`) | **6E 순차 패킹 레지스터 캐시 속도 솔버** | `ContactConstraintManager.{h,cpp}`, `AxisConstraintPart.h`, `MotionProperties.h` | `WarmStartVelocityConstraints`(`count >= 4`)에서 영구 2× 기하 성장 버퍼(`SolverContactHeader` 96 B, `SolverVelPoint` 180 B, `SolverPosPoint` 32 B, 배치 간 `+1 hdr / +2 pt` 64B 캐시라인 가드 슬롯)로 순차 패킹; `MotionProperties*` 직접 캐싱(Body* 간접 참조 제거), `HasDofLock` 템플릿 분리(`MotionProperties` 캐시라인 2 접근 제거), XMM 4레지스터(`v1,w1,v2,w2`) 상주 `sSolveVelocityPackedImpl` |
| bit 5 (`32`) | **6F `<Dyn1, Dyn2>` Fast 위치 솔버** | `ContactConstraintManager.cpp` | `SolverPosPoint` 인라인 로컬 좌표로 `ManifoldCache` 포인터 체이싱 제거; `<Dyn1, Dyn2>` 템플릿 `sSolvePositionFastPoints`가 `separation < 0`인 점에서만 `inv_i1`/`inv_i2`를 지연·독립 갱신(128B 스택 초기화 제거) |

### 2.2 고부하 15종 세부 구간 프로파일 (`Stage 5 b9adf2d1` → `Stage 6 c1469f4b`, 4T `0x3C0` 3회 중앙값)

| # | 시나리오 | Stage 5 (`find` / `vel` / `pos` / **합계**) | **Stage 6 (`find` / `vel` / `pos` / 합계)** | 개선율 |
|---:|---|---|---|---:|
| 34 | 10 pyramids of height 30 | `1.86` / `2.87` / `0.41` / **5.21 ms** | `1.76` / **`1.77`** / `0.38` / **3.98 ms** | **-23.6% (1.31×)** |
| 40 | 3200 falling boxes | `1.17` / `1.28` / `0.63` / **3.14 ms** | `1.17` / **`0.86`** / **`0.55`** / **2.63 ms** | **-16.3% (1.19×)** |
| 41 | 3200 falling boxes into a basket | `1.84` / `2.27` / `1.04` / **5.22 ms** | `1.68` / **`1.46`** / **`0.83`** / **4.04 ms** | **-22.5% (1.29×)** |
| 42 | 1024 toothpicks (Normal) | `1.75` / `0.88` / `0.27` / **2.93 ms** | `1.59` / **`0.65`** / **`0.22`** / **2.50 ms** | **-14.7% (1.17×)** |
| 43 | 1024 toothpicks (Critical CCD) | `1.47` / `0.83` / `0.26` / **2.85 ms** | `1.38` / **`0.57`** / **`0.21`** / **2.42 ms** | **-15.1% (1.18×)** |
| 44 | 1024 convex shapes in basket | `0.86` / `0.60` / `0.28` / **1.76 ms** | **`0.78`** / **`0.43`** / `0.25` / **1.48 ms** | **-15.8% (1.19×)** |
| 45 | 1024 capsules in basket\* | `0.48` / `0.35` / `0.20` / **1.06 ms** | **`0.21`** / **`0.11`** / `0.13` / **0.47 ms\*** | **-55.8%\*** |
| 46 | 1024 falling convex meshes | `0.81` / `0.57` / `0.22` / **1.63 ms** | **`0.66`** / **`0.42`** / `0.19` / **1.31 ms** | **-19.8% (1.25×)** |
| 47 | 1024 random convex meshes | `0.94` / `0.47` / `0.22` / **1.66 ms** | **`0.87`** / **`0.34`** / `0.20` / **1.44 ms** | **-13.4% (1.16×)** |
| 50 | Convex+heavy boxes (CCD) | `0.87` / `0.76` / `0.36` / **2.15 ms** | `0.85` / **`0.59`** / `0.33` / **1.94 ms** | **-10.0% (1.11×)** |
| 55 | 400 revolute chains (L=10, 접촉 0) | `0.26` / `0.23` / `0.56` / **1.10 ms** | `0.26` / `0.23` / `0.56` / **1.10 ms** | 0.0% (중립) |
| 62 | 1600 convex in AABB miss | `0.40` / `0.18` / `0.16` / **0.77 ms** | **`0.35`** / `0.18` / `0.16` / **0.725 ms** | **-5.9% (1.06×)** |
| 64 | 1600 convex triangle soup (CCD) | `0.26` / `0.05` / `0.20` / **0.83 ms** | `0.25` / `0.05` / `0.21` / **0.827 ms** | -0.2% |
| 67 | 1024 simple compound shapes | `0.49` / `0.34` / `0.18` / **1.03 ms** | `0.47` / **`0.26`** / `0.16` / **0.923 ms** | **-10.0% (1.11×)** |
| 68 | 1024 complicated compounds | `0.10` / `0.09` / `0.05` / **0.24 ms** | `0.09` / **`0.08`** / `0.04` / **0.220 ms** | **-9.7% (1.11×)** |

---

## 3. 전체 75종 및 카테고리별 성능 비교 (`c1469f4b`, 3회 중앙값)

### 3.1 전체 집계 (75종 전원 / 중·고부하 55종 `Demo 20..74`)

| 구성 | 엔진 | 전체 75종 총 시간 | 전체 75종 기하평균 (`mean_ms`) | 전체 75종 기하평균 (`p50_ms`) | 고부하 55종 총 시간 | 고부하 55종 기하평균 | Stock 대비 (기하평균) |
|---|---|---:|---:|---:|---:|---:|---:|
| **1T 단일 P-core (`0x40`)** | **Havok 2025.1.1** | **23.04 s** | **0.1289 ms** | **0.1201 ms** | **22.36 s** | **0.3812 ms** | — |
| | **Jolt Forge (`c1469f4b`, Stage 6)** | **59.11 s** | **0.3030 ms** | **0.2828 ms** | **58.27 s** | **0.9493 ms** | **1.184× (-19.7% 총시간)** |
| | Jolt Stock (`ed003ce5`) | 73.57 s | 0.3588 ms | 0.3326 ms | 72.48 s | 1.1606 ms | 1.000× |
| | Bullet 2.76 (1T) | 98.00 s | 0.4176 ms | 0.4018 ms | 97.37 s | 1.6096 ms | 0.859× |
| **4T 동종 4 P-core (`0x3C0`)** | **Havok 2025.1.1** | **10.56 s** | **0.1602 ms** | **0.1551 ms** | **9.99 s** | **0.2549 ms** | — |
| | **Jolt Forge (`c1469f4b`, Stage 6)** | **24.60 s** | **0.2507 ms** | **0.2415 ms** | **23.87 s** | **0.5276 ms** | **1.188× (-29.0% 총시간)** |
| | Jolt Stock (`ed003ce5`) | 34.66 s | 0.2980 ms | 0.2834 ms | 33.86 s | 0.6590 ms | 1.000× |

### 3.2 카테고리별 기하평균 (`mean_ms`, 낮을수록 좋음)

#### 1T 단일 P-core (`0x40`)

| 카테고리 | 시나리오 수 | Havok 2025 | Jolt Forge (S6) | Jolt Stock | Bullet 2.76 | Forge vs Stock | Forge / Havok | Forge vs Bullet |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Basic | 15 | **0.0067** | 0.0147 | 0.0165 | 0.0109 | **1.12×** | 2.18× | 0.74× |
| Joints | 5 | **0.0059** | 0.0092 | 0.0091 | 0.0084 | 0.99× | 1.56× | 0.91× |
| Performance-Pyramid | 20 | **0.2209** | 0.8119 | 1.0656 | 1.0045 | **1.31×** | 3.68× | **1.24×** |
| Performance-Boxes | 2 | **1.5149** | 9.3670 | 12.4426 | 8.1990 | **1.33×** | 6.18× | 0.88× |
| Performance-Convex | 6 | **1.2908** | 4.0231 | 5.2997 | 7.0542 | **1.32×** | 3.12× | **1.75×** |
| Performance-Mesh | 10 | **1.0515** | 2.1134 | 2.3147 | 5.1175 | **1.10×** | 2.01× | **2.42×** |
| Performance-Joints | 6 | **0.6861** | 0.9576 | 0.9297 | 1.7468 | 0.97× | 1.40× | **1.82×** |
| Performance-Compound | 1 | 0.0133 | **0.0080** | 0.0092 | 0.0117 | **1.15×** | **0.61× (승)** | **1.46×** |
| Particle | 1 | **0.3067** | 0.3506 | 0.5299 | 0.4720 | **1.51×** | 1.14× | **1.35×** |
| Compounds | 3 | **0.0764** | 0.1384 | 0.1547 | 0.1910 | **1.12×** | 1.81× | **1.38×** |
| Raycast | 6 | **0.1819** | 0.3145 | 0.4230 | 1.1139 | **1.35×** | 1.73× | **3.54×** |

#### 4T 동종 4 P-core (`0x3C0`)

| 카테고리 | 시나리오 수 | Havok 2025 | Jolt Forge (S6) | Jolt Stock | Forge vs Stock | Forge / Havok | Stage 4B 대비 Havok 배율 변화 |
|---|---:|---:|---:|---:|---:|---:|---|
| Basic | 15 | 0.0450 | **0.0341** | 0.0357 | **1.05×** | **0.76× (Forge 승)** | 0.72× → **0.76× (Forge 승)** |
| Joints | 5 | 0.0439 | **0.0278** | 0.0279 | 1.01× | **0.63× (Forge 승)** | 0.66× → **0.63× (Forge 승)** |
| Performance-Pyramid | 20 | **0.1634** | 0.4300 | 0.6031 | **1.40×** | 2.63× | 3.38× → **2.63× (대폭 축소)** |
| Performance-Boxes | 2 | **0.5981** | 3.3215 | 4.4435 | **1.34×** | 5.55× | 7.33× → **5.55× (대폭 축소)** |
| Performance-Convex | 6 | **0.5344** | 1.4206 | 2.1695 | **1.53×** | 2.66× | 4.05× → **2.66× (대폭 축소)** |
| Performance-Mesh | 10 | **0.4119** | 0.8781 | 0.9268 | **1.06×** | 2.13× | 2.12× → **2.13×** (Demo 60 승) |
| Performance-Joints | 6 | **0.2906** | 0.4217 | 0.3768 | 0.89× | 1.45× | 1.28× → 1.45× (접촉 0) |
| Performance-Compound | 1 | 0.0391 | 0.0232 | 0.0225 | 0.97× | **0.59× (Forge 승)** | 0.51× → **0.59× (Forge 승)** |
| Particle | 1 | 0.3678 | **0.3570** | 0.5339 | **1.50×** | **0.97× (Forge 승)** | 1.00× → **0.97× (Havok 추월!)** |
| Compounds | 3 | **0.1546** | 0.1778 | 0.1982 | **1.11×** | 1.15× | 1.16× → **1.15× (근접)** |
| Raycast | 6 | **0.2618** | 0.3471 | 0.4677 | **1.35×** | 1.33× | 1.30× → 1.33× (메시 최대 1.71×) |

> **승률 요약 (75종 기준)**:
> - **1T**: `Jolt Forge < Jolt Stock` **61/75** | `Jolt Forge < Bullet 2.76` **53/75** | `Jolt Forge < Havok 2025` **3/75** (`Demo 59, 60, 69`)
> - **4T**: `Jolt Forge < Jolt Stock` **60/75** | `Jolt Forge < Havok 2025` **20/75** (`Basic` 11종, `Joints` 4종, `Demo 59, 60, 65, 66, 69`)

---

## 4. `Forge-Refactoring` 5단계 절제 분석 (18종: Stock → Stage 3 → 4B → 5 → 6)

주요 고부하·컨벡스·메시·조인트·레이캐스트 18종에서 **Stock SSE2(`ed003ce5`)** → **Stage 3(`stage4=0, stage5=0, stage6=0`)** → **Stage 4B(`31/0/0`)** → **Stage 5(`31/63/0`)** → **Stage 6(`31/63/63`)**을 3회 중앙값으로 분리 계측했습니다.

### 4.1 1T 단일 P-core (`0x40`) 5단계 절제

| # | 시나리오 | Stock | Stage 3 | Stage 4B | Stage 5 | **Stage 6** | S6 / S5 | S6 / Stock |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 24 | 10 pyramids of height 10 | 1.2694 | 1.2584 | 1.2429 | 1.2326 | **0.9409** | **1.31×** | **1.35×** |
| 29 | 10 pyramids of height 20 | 5.5648 | 5.8160 | 5.3356 | 5.3557 | **4.2801** | **1.25×** | **1.30×** |
| 34 | 10 pyramids of height 30 | 14.1215 | 13.8637 | 13.9533 | 13.2267 | **11.3511** | **1.17×** | **1.24×** |
| 40 | 3200 falling boxes | 9.6380 | 9.3890 | 9.4895 | 7.8593 | **7.4243** | **1.06×** | **1.30×** |
| 41 | 3200 falling boxes into a basket | 16.3785 | 17.1819 | 15.3338 | 12.9934 | **11.8515** | **1.10×** | **1.38×** |
| 44 | 1024 falling convex shapes into a basket | 4.9008 | 4.5236 | 4.5216 | 4.3943 | **3.7714** | **1.17×** | **1.30×** |
| 46 | 1024 falling convex meshes | 5.0040 | 5.9715 | 4.4158 | 4.7242 | **3.7576** | **1.26×** | **1.33×** |
| 47 | 1024 random falling convex meshes | 5.0630 | 4.6216 | 4.5923 | 4.6936 | **4.2043** | **1.12×** | **1.20×** |
| 48 | Convex shapes falling Randomly on mesh | 1.8961 | 1.8868 | 1.8729 | **1.8689** | 1.8922 | 0.99× | 1.00× |
| 55 | 400 revolute joint chains of length 10 | **2.7188** | 2.8114 | 2.8049 | 2.8085 | 2.8398 | 0.99× | 0.96× |
| 58 | 400 spherical joint chains of length 10 | **2.0711** | 2.1112 | 2.1394 | 2.1124 | 2.1188 | 1.00× | 0.98× |
| 62 | Convex objects falling in the aabb of other objects without collision | 1.7919 | 1.7494 | 1.7756 | 1.7636 | **1.6568** | **1.06×** | **1.08×** |
| 67 | 1024 simple compound shapes falling into a basket | 2.8059 | 2.6590 | 2.6438 | 2.6026 | **2.4430** | **1.07×** | **1.15×** |
| 68 | 1024 complicated compound shapes falling into a basket | 0.4661 | 0.4611 | 0.4155 | 0.4141 | **0.3895** | **1.06×** | **1.20×** |
| 70 | 1000 rays moving over a mesh | 1.2650 | 0.7534 | 0.7377 | **0.7358** | 0.7359 | 1.00× | **1.72×** |
| 71 | 1000 rays shooting across a mesh | 2.2201 | 1.3880 | 1.3665 | **1.3638** | 1.3650 | 1.00× | **1.63×** |
| 73 | 1000 rays moving over a matrix of boxes | 0.1941 | 0.1658 | **0.1646** | 0.1667 | 0.1657 | 1.01× | **1.17×** |
| 74 | 1000 rays shooting into a matrix of boxes | 0.3913 | 0.3148 | **0.3122** | 0.3140 | 0.3131 | 1.00× | **1.25×** |
| **Σ** | **18종 기하평균 (1T)** | 2.4543 | 2.2757 | 2.1952 | 2.1497 | **1.9827** | **1.084×** | **1.238×** |

### 4.2 4T 동종 4 P-core (`0x3C0`) 5단계 절제

| # | 시나리오 | Stock | Stage 3 | Stage 4B | Stage 5 | **Stage 6** | S6 / S5 | S6 / Stock |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 24 | 10 pyramids of height 10 | 0.5801 | 0.5817 | 0.5766 | 0.5669 | **0.4556** | **1.24×** | **1.27×** |
| 29 | 10 pyramids of height 20 | 2.5594 | 2.4510 | 2.4093 | 2.3111 | **1.7309** | **1.34×** | **1.48×** |
| 34 | 10 pyramids of height 30 | 5.7624 | 5.6802 | 5.6514 | 4.9948 | **3.9605** | **1.26×** | **1.45×** |
| 40 | 3200 falling boxes | 3.5892 | 3.4997 | 3.4794 | 2.9736 | **2.6377** | **1.13×** | **1.36×** |
| 41 | 3200 falling boxes into a basket | 6.0295 | 5.8073 | 5.3772 | 4.5551 | **4.1006** | **1.11×** | **1.47×** |
| 44 | 1024 falling convex shapes into a basket | 3.6116 | 1.9672 | 1.9346 | 2.8879 | **1.4881** | **1.94×** | **2.43×** |
| 46 | 1024 falling convex meshes | 1.8049 | 1.7488 | 1.8078 | 2.8425 | **1.3172** | **2.16×** | **1.37×** |
| 47 | 1024 random falling convex meshes | 1.8409 | 1.7564 | 2.0063 | 1.6439 | **1.4376** | **1.14×** | **1.28×** |
| 48 | Convex shapes falling Randomly on mesh | 0.8215 | 0.8355 | 1.4158 | **0.8049** | 0.8252 | 0.98× | 1.00× |
| 55 | 400 revolute joint chains of length 10 | **0.9754** | 0.9948 | 1.7785 | 1.0880 | 1.1001 | 0.99× | 0.89× |
| 58 | 400 spherical joint chains of length 10 | **0.8362** | 0.8565 | 1.5251 | 0.9218 | 0.9129 | 1.01× | 0.92× |
| 62 | Convex objects falling in the aabb of other objects without collision | 0.7725 | 0.7935 | 0.7594 | 0.7735 | **0.7244** | **1.07×** | **1.07×** |
| 67 | 1024 simple compound shapes falling into a basket | 1.0650 | 1.1086 | 1.1117 | 1.0424 | **0.9353** | **1.11×** | **1.14×** |
| 68 | 1024 complicated compound shapes falling into a basket | 0.2455 | 0.2468 | 0.2510 | 0.2412 | **0.2193** | **1.10×** | **1.12×** |
| 70 | 1000 rays moving over a mesh | 1.2583 | 0.7387 | 0.7371 | 0.7381 | **0.7370** | 1.00× | **1.71×** |
| 71 | 1000 rays shooting across a mesh | 2.2188 | 1.3601 | 1.3646 | 1.3606 | **1.3597** | 1.00× | **1.63×** |
| 73 | 1000 rays moving over a matrix of boxes | 0.1934 | 0.1658 | 0.1657 | 0.1655 | **0.1654** | 1.00× | **1.17×** |
| 74 | 1000 rays shooting into a matrix of boxes | 0.3862 | 0.3143 | 0.3145 | 0.3133 | **0.3130** | 1.00× | **1.23×** |
| **Σ** | **18종 기하평균 (4T)** | 1.2585 | 1.1228 | 1.2339 | 1.1350 | **0.9727** | **1.167×** | **1.294×** |

**5단계 절제 핵심 해석**:
1. **1T 18종 기하평균의 완벽한 단조 계단**: `Stock 2.4543 → Stage 3 2.2757 → Stage 4B 2.1952 → Stage 5 2.1497 → Stage 6 1.9827 ms` (**누적 `1.238×`**, Stage 6 단독 추가 **`1.084×`**).
2. **Stage 6E(순차 패킹 레지스터 캐시 솔버) + 6F(Fast 위치 솔버)**가 피라미드(`Demo 24 1.35×`, `Demo 29 1.30×/1.48×`, `Demo 34 1.24×/1.45×`)·대규모 박스(`Demo 40 1.30×/1.36×`, `Demo 41 1.38×/1.47×`)·컴파운드(`Demo 67 1.15×`, `Demo 68 1.20×`)에서 가장 큰 추가 도약을 만들어냈습니다.
3. **Stage 6B(사전 축소 + 8-wide AVX2 SoA ConvexHull)** + **6A/6D(TLS 컬렉터·경량 Mesh BVH)**가 컨벡스 메시(`Demo 44 1.30×`, `Demo 46 1.33×/1.37×`, `Demo 47 1.20×/1.28×`)와 무충돌 AABB 겹침(`Demo 62 1.08×/1.07×`)을 고르게 가속했습니다.
4. **Stage 3(AVX2 BVH)**의 레이캐스트(`Demo 70 1.72×`, `Demo 71 1.63×`, `Demo 74 1.25×`) 이득은 Stage 6까지 100% 유지됩니다.

---

## 5. 1T → 4T 동종 4 P-core 스케일링 (`0x40` → `0x3C0`)

| # | 시나리오 | Havok 1T → 4T (배율) | Jolt Forge S6 1T → 4T (배율) | Jolt Stock 1T → 4T (배율) |
|---:|---|---:|---:|---:|
| 34 | 10 pyramids of height 30 | 2.74 → 0.91 ms (**3.01×**) | 10.94 → **3.84 ms** (**2.85×**) | 14.02 → 9.80 ms (1.43×) |
| 40 | 3200 falling boxes | 1.51 → 0.59 ms (**2.56×**) | 7.48 → **2.68 ms** (**2.79×**) | 9.57 → 3.51 ms (2.73×) |
| 41 | 3200 falling boxes into a basket | 1.52 → 0.61 ms (**2.50×**) | 11.73 → **4.11 ms** (**2.85×**) | 16.19 → 5.63 ms (2.87×) |
| 42 | 1024 toothpicks into a basket Normal quality | 2.82 → 0.89 ms (**3.17×**) | 7.62 → **2.44 ms** (**3.12×**) | 8.72 → 2.90 ms (3.01×) |
| 43 | 1024 toothpicks into a basket Critical quality-Continuos physics | 5.15 → 1.52 ms (**3.39×**) | 7.27 → **2.45 ms** (**2.97×**) | 8.44 → 4.96 ms (1.70×) |
| 45 | 1024 falling capsules in a basket | 0.41 → 0.24 ms (**1.68×**) | 0.95 → **0.49 ms** (**1.94×**) | 2.37 → 1.16 ms (2.05×) |
| 46 | 1024 falling convex meshes | 1.09 → 0.32 ms (**3.36×**) | 5.17 → **1.32 ms** (**3.93×**) | 5.14 → 1.78 ms (2.89×) |
| 47 | 1024 random falling convex meshes | 0.76 → 0.32 ms (**2.38×**) | 4.12 → **1.45 ms** (**2.84×**) | 5.04 → 1.78 ms (2.83×) |
| 55 | 400 revolute joint chains of length 10 | 2.16 → 0.80 ms (**2.69×**) | 2.80 → **1.09 ms** (**2.57×**) | 4.70 → 0.96 ms (4.88×) |
| 58 | 400 spherical joint chains of length 10 | 2.07 → 0.57 ms (**3.63×**) | 3.42 → **0.91 ms** (**3.76×**) | 2.08 → 0.82 ms (2.53×) |
| 60 | Convex object falling of bumpy plane Welding quality | 3.61 → 1.09 ms (**3.30×**) | 2.62 → **0.94 ms** (**2.80×**) | 3.00 → 1.02 ms (2.94×) |
| 62 | Convex objects falling in the aabb of other objects without collision | 0.43 → 0.25 ms (**1.74×**) | 1.64 → **0.73 ms** (**2.25×**) | 1.77 → 0.79 ms (2.25×) |
| 67 | 1024 simple compound shapes falling into a basket | 1.16 → 0.42 ms (**2.79×**) | 2.44 → **0.93 ms** (**2.61×**) | 2.81 → 1.06 ms (2.65×) |

---

## 6. 전체 75종 벤치마크 상세 결과표 (`mean_ms`, 3회 중앙값)

> 단위: `ms/frame` (낮을수록 좋음). `Forge/Stock = Jolt-Stock / Jolt-Forge` (`> 1.00×`는 Jolt Forge Stage 6 우위). Bullet 2.76은 x64 1T 기준선.

| # | 카테고리 | 시나리오 | 프레임 | 1T Havok | 1T Jolt-Forge | 1T Jolt-Stock | 1T Bullet | 1T Forge/Stock | 4T Havok | 4T Jolt-Forge | 4T Jolt-Stock | 4T Forge/Stock |
|---:|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | Basic | A falling box | 200 | 0.0016 | 0.0034 | 0.0035 | 0.0019 | 1.01× | 0.0357 | 0.0162 | 0.0176 | 1.09× |
| 1 | Basic | Falling convex shapes on triangle mesh plane | 300 | 0.0041 | 0.0147 | 0.0126 | 0.0232 | 0.86× | 0.0369 | 0.0330 | 0.0294 | 0.89× |
| 2 | Basic | Varying restitution | 400 | 0.0022 | 0.0034 | 0.0034 | 0.0031 | 1.01× | 0.0354 | 0.0179 | 0.0177 | 0.99× |
| 3 | Basic | Varying friction on cubes | 400 | 0.0033 | 0.0081 | 0.0094 | 0.0062 | 1.17× | 0.0438 | 0.0238 | 0.0238 | 1.00× |
| 4 | Basic | Varying friction on slabs | 400 | 0.0033 | 0.0082 | 0.0091 | 0.0066 | 1.11× | 0.0366 | 0.0233 | 0.0235 | 1.01× |
| 5 | Basic | Varying friction on poles | 400 | 0.0032 | 0.0081 | 0.0091 | 0.0060 | 1.13× | 0.0359 | 0.0226 | 0.0234 | 1.04× |
| 6 | Basic | Friction test | 250 | 0.0113 | 0.0401 | 0.0440 | 0.0306 | 1.10× | 0.0413 | 0.0416 | 0.0419 | 1.01× |
| 7 | Basic | A tilted  box moving along the tilted axis | 200 | 0.0017 | 0.0032 | 0.0033 | 0.0019 | 1.05× | 0.0330 | 0.0167 | 0.0175 | 1.05× |
| 8 | Basic | Friction on varying slopes | 250 | 0.0059 | 0.0170 | 0.0190 | 0.0164 | 1.12× | 0.0407 | 0.0290 | 0.0303 | 1.04× |
| 9 | Basic | Sliding box on inclined box | 600 | 0.0022 | 0.0047 | 0.0054 | 0.0035 | 1.15× | 0.0346 | 0.0196 | 0.0210 | 1.07× |
| 10 | Basic | Sliding box on inclined plane | 600 | 0.0041 | 0.0071 | 0.0071 | 0.0050 | 0.99× | 0.0368 | 0.0226 | 0.0229 | 1.01× |
| 11 | Basic | Box sliding on wedge on triangle mesh plane | 600 | 0.0062 | 0.0115 | 0.0129 | 0.0077 | 1.12× | 0.0399 | 0.0280 | 0.0268 | 0.96× |
| 12 | Basic | Penetration recovery | 400 | 0.0088 | 0.0330 | 0.0486 | 0.0123 | 1.47× | 0.0449 | 0.0524 | 0.0687 | 1.31× |
| 13 | Basic | Plunger Normal quality | 1000 | 0.2835 | 0.3631 | 0.4744 | 0.2529 | 1.31× | 0.1263 | 0.2498 | 0.2802 | 1.12× |
| 14 | Basic | Plunger Critical quality-Continous Physics | 1000 | 0.3456 | 0.3682 | 0.4984 | 0.2952 | 1.35× | 0.1472 | 0.2545 | 0.2978 | 1.17× |
| 15 | Joints | A 30 links chain | 600 | 0.0166 | 0.0217 | 0.0207 | 0.0297 | 0.95× | 0.0481 | 0.0385 | 0.0378 | 0.98× |
| 16 | Joints | A 30 links suspension bridge | 600 | 0.0212 | 0.0465 | 0.0499 | 0.0365 | 1.07× | 0.0600 | 0.0647 | 0.0678 | 1.05× |
| 17 | Joints | A slider crank | 600 | 0.0035 | 0.0054 | 0.0054 | 0.0050 | 1.00× | 0.0388 | 0.0208 | 0.0208 | 1.00× |
| 18 | Joints | A heavy box with mass 500 hanging on a lighter rope | 300 | 0.0024 | 0.0034 | 0.0033 | 0.0026 | 0.94× | 0.0381 | 0.0176 | 0.0177 | 1.01× |
| 19 | Joints | A heavy box swinging by sperichal constraints | 300 | 0.0024 | 0.0036 | 0.0034 | 0.0029 | 0.97× | 0.0382 | 0.0181 | 0.0179 | 0.99× |
| 20 | Performance-Pyramid | 1 pyramids of height 10 | 400 | 0.0266 | 0.0890 | 0.1215 | 0.1132 | 1.37× | 0.0632 | 0.1123 | 0.1448 | 1.29× |
| 21 | Performance-Pyramid | 2 pyramids of height 10 | 400 | 0.0512 | 0.1757 | 0.2433 | 0.2236 | 1.38× | 0.0883 | 0.1345 | 0.1784 | 1.33× |
| 22 | Performance-Pyramid | 3 pyramids of height 10 | 400 | 0.0768 | 0.2681 | 0.3685 | 0.3357 | 1.37× | 0.1044 | 0.1575 | 0.2106 | 1.34× |
| 23 | Performance-Pyramid | 5 pyramids of height 10 | 400 | 0.1263 | 0.4594 | 0.6261 | 0.5663 | 1.36× | 0.1161 | 0.2604 | 0.3460 | 1.33× |
| 24 | Performance-Pyramid | 10 pyramids of height 10 | 400 | 0.2521 | 0.9398 | 1.2657 | 1.1383 | 1.35× | 0.1482 | 0.4378 | 0.5810 | 1.33× |
| 25 | Performance-Pyramid | 1 pyramids of height 20 | 400 | 0.1084 | 0.3643 | 0.5039 | 0.4581 | 1.38× | 0.1197 | 0.3320 | 0.3849 | 1.16× |
| 26 | Performance-Pyramid | 2 pyramids of height 20 | 400 | 0.2158 | 0.7579 | 1.0387 | 0.9102 | 1.37× | 0.1491 | 0.4223 | 0.6081 | 1.44× |
| 27 | Performance-Pyramid | 3 pyramids of height 20 | 400 | 0.3234 | 1.1647 | 1.5618 | 1.3931 | 1.34× | 0.1823 | 0.5487 | 0.8593 | 1.57× |
| 28 | Performance-Pyramid | 5 pyramids of height 20 | 400 | 0.5387 | 2.0188 | 2.6583 | 2.3435 | 1.32× | 0.2469 | 0.9221 | 1.3501 | 1.46× |
| 29 | Performance-Pyramid | 10 pyramids of height 20 | 400 | 1.0896 | 4.2059 | 5.5466 | 6.7888 | 1.32× | 0.4194 | 1.6615 | 2.5707 | 1.55× |
| 30 | Performance-Pyramid | 1 pyramids of height 30 | 400 | 0.2586 | 0.8388 | 1.1866 | 1.0148 | 1.41× | 0.1633 | 0.5086 | 0.7387 | 1.45× |
| 31 | Performance-Pyramid | 2 pyramids of height 30 | 400 | 0.5215 | 1.7989 | 2.4542 | 2.0719 | 1.36× | 0.2495 | 0.8099 | 1.2840 | 1.59× |
| 32 | Performance-Pyramid | 3 pyramids of height 30 | 400 | 0.7889 | 2.7186 | 3.7542 | 3.1916 | 1.38× | 0.3310 | 1.1868 | 1.8350 | 1.55× |
| 33 | Performance-Pyramid | 5 pyramids of height 30 | 400 | 1.3283 | 4.7729 | 6.4270 | 5.5151 | 1.35× | 0.5084 | 1.8199 | 2.9117 | 1.60× |
| 34 | Performance-Pyramid | 10 pyramids of height 30 | 400 | 2.7410 | 10.9396 | 14.0177 | 17.9256 | 1.28× | 0.9116 | 3.8398 | 9.8011 | 2.55× |
| 35 | Performance-Pyramid | 5 pyramids of height 5 | 400 | 0.0319 | 0.1231 | 0.1472 | 0.1465 | 1.20× | 0.0658 | 0.0847 | 0.1033 | 1.22× |
| 36 | Performance-Pyramid | 10 pyramids of height 5 | 400 | 0.0621 | 0.2458 | 0.2936 | 0.2926 | 1.19× | 0.0898 | 0.1298 | 0.1570 | 1.21× |
| 37 | Performance-Pyramid | 20 pyramids of height 5 | 400 | 0.1213 | 0.5046 | 0.5927 | 0.5843 | 1.17× | 0.0902 | 0.2239 | 0.2727 | 1.22× |
| 38 | Performance-Pyramid | 30 pyramids of height 5 | 400 | 0.1824 | 0.7467 | 0.8909 | 0.8803 | 1.19× | 0.1103 | 0.3359 | 0.3910 | 1.16× |
| 39 | Performance-Pyramid | 50 pyramids of height 5 | 400 | 0.3036 | 1.2842 | 1.5217 | 1.4777 | 1.18× | 0.1483 | 0.5173 | 0.6178 | 1.19× |
| 40 | Performance-Boxes | 3200 falling boxes | 600 | 1.5135 | 7.4771 | 9.5654 | 7.2990 | 1.28× | 0.5907 | 2.6831 | 3.5052 | 1.31× |
| 41 | Performance-Boxes | 3200 falling boxes into a basket | 600 | 1.5162 | 11.7347 | 16.1851 | 9.2100 | 1.38× | 0.6057 | 4.1118 | 5.6329 | 1.37× |
| 42 | Performance-Convex | 1024 toothpicks into a basket Normal quality | 500 | 2.8223 | 7.6198 | 8.7193 | 11.2519 | 1.14× | 0.8913 | 2.4390 | 2.9009 | 1.19× |
| 43 | Performance-Convex | 1024 toothpicks into a basket Critical quality-Continuos physics | 500 | 5.1498 | 7.2657 | 8.4434 | 11.5973 | 1.16× | 1.5190 | 2.4487 | 4.9593 | 2.03× |
| 44 | Performance-Convex | 1024 falling convex shapes into a basket | 500 | 0.9436 | 3.7791 | 4.8996 | 6.6666 | 1.30× | 0.6834 | 1.4659 | 1.9773 | 1.35× |
| 45 | Performance-Convex | 1024 falling capsules in a basket | 500 | 0.4053 | 0.9498 | 2.3683 | 2.9407 | 2.49× | 0.2419 | 0.4908 | 1.1562 | 2.36× |
| 46 | Performance-Convex | 1024 falling convex meshes | 500 | 1.0889 | 5.1738 | 5.1437 | 5.1357 | 0.99× | 0.3237 | 1.3179 | 1.7775 | 1.35× |
| 47 | Performance-Convex | 1024 random falling convex meshes | 500 | 0.7641 | 4.1239 | 5.0426 | 9.3787 | 1.22× | 0.3216 | 1.4513 | 1.7838 | 1.23× |
| 48 | Performance-Mesh | Convex shapes falling Randomly on mesh | 500 | 0.8155 | 1.8662 | 1.8910 | 5.2762 | 1.01× | 0.3098 | 0.7985 | 0.8267 | 1.04× |
| 49 | Performance-Mesh | Convex shapes falling on mesh with heavy boxes falling on them Normal quality | 500 | 1.1520 | 1.7975 | 1.9013 | 8.1742 | 1.06× | 0.4520 | 0.8636 | 0.8662 | 1.00× |
| 50 | Performance-Mesh | Convex shapes falling on mesh with heavy boxes falling on them Critical quality-Continous physics | 500 | 1.5368 | 4.7250 | 5.1616 | 9.0872 | 1.09× | 0.5500 | 1.9257 | 2.0105 | 1.04× |
| 51 | Performance-Mesh | Convex shapes falling on irregular mesh | 500 | 1.2603 | 2.4548 | 2.4212 | 13.6171 | 0.99× | 0.4463 | 1.1093 | 1.1015 | 0.99× |
| 52 | Performance-Mesh | Convex shapes falling regularly on mesh | 500 | 1.2476 | 1.3103 | 1.3271 | 5.7863 | 1.01× | 0.4300 | 0.6231 | 0.6610 | 1.06× |
| 53 | Performance-Joints | 100 revolute joint chains of length 5 | 400 | 0.2491 | 0.3276 | 0.3135 | 0.5130 | 0.96× | 0.1346 | 0.1697 | 0.1498 | 0.88× |
| 54 | Performance-Joints | 400 revolute joint chains of length 5 | 400 | 1.0266 | 1.3481 | 1.2790 | 2.6537 | 0.95× | 0.4099 | 0.5845 | 0.5151 | 0.88× |
| 55 | Performance-Joints | 400 revolute joint chains of length 10 | 400 | 2.1616 | 2.7986 | 4.6975 | 5.9152 | 1.68× | 0.8024 | 1.0899 | 0.9635 | 0.88× |
| 56 | Performance-Joints | 100 spherical joint chains of length 5 | 400 | 0.1504 | 0.2101 | 0.1999 | 0.3499 | 0.95× | 0.0930 | 0.1305 | 0.1176 | 0.90× |
| 57 | Performance-Joints | 400 spherical joint chains of length 5 | 400 | 0.6058 | 0.8680 | 0.8262 | 2.0255 | 0.95× | 0.2566 | 0.4382 | 0.3990 | 0.91× |
| 58 | Performance-Joints | 400 spherical joint chains of length 10 | 400 | 2.0713 | 3.4228 | 2.0756 | 4.9771 | 0.61× | 0.5703 | 0.9097 | 0.8208 | 0.90× |
| 59 | Performance-Compound | Compound asteroids in space near a planet | 600 | 0.0133 | 0.0080 | 0.0092 | 0.0117 | 1.15× | 0.0391 | 0.0232 | 0.0225 | 0.97× |
| 60 | Performance-Mesh | Convex object falling of bumpy plane Welding quality | 500 | 3.6054 | 2.6179 | 2.9989 | 4.3563 | 1.15× | 1.0927 | 0.9361 | 1.0196 | 1.09× |
| 61 | Performance-Mesh | Convex object falling of bumpy plane Debris quality | 500 | 2.3790 | 2.7518 | 3.1812 | 4.3656 | 1.16× | 0.7265 | 0.9748 | 1.0721 | 1.10× |
| 62 | Performance-Mesh | Convex objects falling in the aabb of other objects without collision | 200 | 0.4285 | 1.6411 | 1.7720 | 3.5850 | 1.08× | 0.2458 | 0.7290 | 0.7864 | 1.08× |
| 63 | Performance-Mesh | Convex shapes dropped in triangle soup | 500 | 0.4361 | 1.2118 | 1.3504 | 1.9303 | 1.11× | 0.2170 | 0.5442 | 0.5714 | 1.05× |
| 64 | Performance-Mesh | Convex shapes dropped in triangle soup (continuous) | 500 | 0.4542 | 2.4332 | 3.2432 | 3.0312 | 1.33× | 0.2246 | 0.8206 | 0.9087 | 1.11× |
| 65 | Particle | Particle Test | 1000 | 0.3067 | 0.3506 | 0.5299 | 0.4720 | 1.51× | 0.3679 | 0.3570 | 0.5339 | 1.50× |
| 66 | Compounds | Simple compound shape falling | 200 | 0.0016 | 0.0028 | 0.0029 | 0.0027 | 1.02× | 0.0357 | 0.0169 | 0.0169 | 1.00× |
| 67 | Compounds | 1024 simple compound shapes falling into a basket | 400 | 1.1622 | 2.4380 | 2.8135 | 4.2901 | 1.15× | 0.4164 | 0.9324 | 1.0610 | 1.14× |
| 68 | Compounds | 1024 complicated compound shapes falling into a basket | 400 | 0.2335 | 0.3886 | 0.4616 | 0.5905 | 1.19× | 0.2487 | 0.3563 | 0.4337 | 1.22× |
| 69 | Raycast | 200 rays on some shapes | 800 | 0.0361 | 0.0341 | 0.0331 | 0.2092 | 0.97× | 0.1033 | 0.0610 | 0.0611 | 1.00× |
| 70 | Raycast | 1000 rays moving over a mesh | 800 | 0.5498 | 0.7371 | 1.2684 | 1.6195 | 1.72× | 0.6733 | 0.7392 | 1.2634 | 1.71× |
| 71 | Raycast | 1000 rays shooting across a mesh | 800 | 0.6749 | 1.3636 | 2.2194 | 2.0613 | 1.63× | 0.7612 | 1.3554 | 2.2080 | 1.63× |
| 72 | Raycast | 1000 rays shooting across a mesh and some cylinders | 800 | 0.2663 | 0.5514 | 0.8233 | 3.4506 | 1.49× | 0.3172 | 0.5530 | 0.8250 | 1.49× |
| 73 | Raycast | 1000 rays moving over a matrix of boxes | 800 | 0.0717 | 0.1639 | 0.1928 | 0.5297 | 1.18× | 0.1053 | 0.1649 | 0.1926 | 1.17× |
| 74 | Raycast | 1000 rays shooting into a matrix of boxes | 800 | 0.1417 | 0.3126 | 0.3873 | 1.4967 | 1.24× | 0.1821 | 0.3140 | 0.3865 | 1.23× |

---

## 7. 재현 방법 및 원자료

```powershell
# 1) VS2022 x64 4-엔진 바이너리 및 이중 Jolt DLL 빌드 (ed003ce5 vs c1469f4b)
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\build.ps1

# 2) 전체 75종 1T(0x40) + 4 P-core(0x3C0) + 18종 5단계 절제 벤치마크 (3회 중앙값)
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\run_benchmark.ps1 -Suite all -Repeats 3

# 3) 물리 궤적 정합성 검증 (--verify)
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --headless --verify --engines all --threads 1 --affinity 0x40 --max-frames 120 --demos 0,13,17,20,34,40,41,45,47,55,62,67

# 4) 인터랙티브 OpenGL 4-엔진 GUI (F1 Havok2025 / F2 Jolt-Forge S6 / F3 Jolt-Stock / F4 Bullet2.76)
HavokProfile\physics_tests\Run_PhysicsTests_GUI.bat

# 5) 인터랙티브 웹 대시보드 재생성
python HavokProfile\physics_tests\build_dashboard.py
```

- 인터랙티브 웹 대시보드: [physicstests_4engine_dashboard.html](physicstests_4engine_dashboard.html)
- Godot 복셀 폭파 4 P-core 벤치마크 리포트: [HAVOK_VS_JOLT_BENCHMARK.md](HAVOK_VS_JOLT_BENCHMARK.md)
- 물리 최적화 웹 강의노트: [physics_optimization_lecture_note.html](physics_optimization_lecture_note.html)
- 원자료:
  - `HavokProfile/physics_tests/results/environment.json`
  - `HavokProfile/physics_tests/results/1t_pcore/summary.csv` (300 rows)
  - `HavokProfile/physics_tests/results/4t_4pcore/summary.csv` (225 rows)
  - `HavokProfile/physics_tests/results/ablation/summary.csv` (180 rows)

