# IMP-12 ADR: 물리 수동 스텝·네이티브 스냅샷 복구·조인트 안정성 (PHY-01 ~ PHY-05)

- **작성일**: 2026-11-30
- **대상 브랜치**: `Godot-Refactoring-Physics` (`D:/Github/GoDotProjects-worktrees/Godot-Refactoring-Physics`)
- **기준 커밋**: `2ae083f300a` (Jolt 1~6단계 최적화 완료 상태)
- **연계 계획서**: `docs/forge-refactoring/plans/12_Physics_Step_Snapshot_Stability.md`, `items/12_Physics_Step_Snapshot_Stability.md`, `patches/JoltPhysics.md`

---

## 1. Backend Capability Matrix (PHY-01 실측 결과)

| 백엔드 (`backend_id`) | 등급 (`capability_tier`) | 수동 스텝 (`space_step`) | 자동 루프 중복 방지 | 네이티브 내부 상태 스냅샷 | 리플레이 이벤트 억제 (`suppress_events`) | 동종 호스트 결정론 | 크로스플랫폼 결정론 | 비고 |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | --- |
| **`JoltPhysics3D`** | **C2** | 지원 (`OK`) | 지원 | **지원** (`EStateRecorderState::All` + `CachedBodyPair::mGskOct` + Godot 동적 부가 상태) | **지원** (충돌 응답·표면속도는 유지, 접촉/Area 콜백만 억제) | **검증 완료** (GSK 0/1/2 비트 일치, 프로세스 간 일치) | **미보장 (`false`)** | 데스크톱 x86_64 AVX2/FMA 활성화로 이기종 간 동일 결과 미가정. 네트워크는 서버 보정 계약 전제 |
| **`GodotPhysics3D`** | **C1** | 지원 (`OK`) | 지원 | 미지원 (`ERR_UNAVAILABLE`) | 지원 (`call_queries` 스킵) | 미보장 (`false`) | 미보장 (`false`) | Transform 단독 저장을 완전 스냅샷으로 표기하지 않음(계획서 §4·§10 준수) |
| **`PhysicsServer3DDummy` / 기본 구현** | **C0** | 미지원 (`ERR_UNAVAILABLE`) | 해당 없음 | 미지원 (`ERR_UNAVAILABLE`) | 미지원 | 미보장 (`false`) | 미보장 (`false`) | 기존 GDExtension·Dummy 하위 클래스 ABI/컴파일 호환 유지 |

---

## 2. 엔진·확장 변경 분류 (파일 및 클래스별)

### `[엔진 수정]` (Godot 코어·모듈·Jolt 서드파티 기존 파일 수정 — 15개 파일)
- `servers/physics_3d/physics_server_3d.h`, `servers/physics_3d/physics_server_3d.cpp` (`PhysicsServer3D`):
  - 공간 단위 수동 스텝·스냅샷·capability·상태 해시 9종 가상 메서드 및 GDScript 바인딩 추가 (`space_set_manual_step`, `space_is_manual_step`, `space_step`, `space_flush_queries`, `space_get_step_count`, `space_get_capabilities`, `space_capture_snapshot`, `space_restore_snapshot`, `space_compute_state_hash`). 비순수 기본 구현(C0 / `ERR_UNAVAILABLE`)으로 하위 클래스 무파괴 보장.
- `servers/physics_3d/physics_server_3d_wrap_mt.h` (`PhysicsServer3DWrapMT`):
  - 9종 API의 멀티스레드 래퍼 동기 포워딩(`FUNC2S`, `FUNC1RC`, `FUNC4R`, `FUNC1S`, `FUNC2RC`, `FUNC2R`) 추가.
- `modules/godot_physics_3d/godot_space_3d.h` (`GodotSpace3D`), `modules/godot_physics_3d/godot_physics_server_3d.h`, `modules/godot_physics_3d/godot_physics_server_3d.cpp` (`GodotPhysicsServer3D`):
  - C1 등급 수동 스텝·자동 루프 스킵 가드·`step_count` 추적·capability 조회 구현.
- `modules/jolt_physics/spaces/jolt_contact_listener_3d.h`, `modules/jolt_physics/spaces/jolt_contact_listener_3d.cpp` (`JoltContactListener3D`):
  - 리플레이 중 충돌 응답·표면속도는 유지하면서 접촉/Area 콜백만 억제하는 `suppress_events` 경로와 스냅샷 복구 시 잔여 버퍼 정리용 `reset_for_restore()` 추가.
- `modules/jolt_physics/objects/jolt_body_3d.h`, `modules/jolt_physics/objects/jolt_body_3d.cpp` (`JoltBody3D`, `JoltBody3D::SnapshotExtraState`):
  - Jolt `SaveState`에 포함되지 않는 Godot 측 바디 동적 상태(`kinematic_transform`, `constant_force`, `constant_torque`, `total_gravity`, 표면속도, 감쇠, `sleep_allowed`/`custom_integrator`) 직렬화/복원 및 복원 후 `call_queries` 재큐잉 추가.
- `modules/jolt_physics/spaces/jolt_space_3d.h`, `modules/jolt_physics/spaces/jolt_space_3d.cpp` (`JoltSpace3D`, `JoltBufferStateRecorder`):
  - 수동 스텝 모드·`step_count`·`constraint_count` 추적, `LocalVector<uint8_t>` 직결 무복사 `JoltBufferStateRecorder` 기반 `SaveState`/`RestoreState`, FNV-1a 64비트 `settings_hash`/`topology_hash`/`compute_state_hash`, 호환성 불일치 시 거절 가드 구현.
- `modules/jolt_physics/jolt_physics_server_3d.h`, `modules/jolt_physics/jolt_physics_server_3d.cpp` (`JoltPhysicsServer3D`):
  - C2 등급 9종 오버라이드 및 `step()`/`flush_queries()`의 수동 모드 공간 자동 실행 차단 가드 추가.
- `thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.cpp` (`ContactConstraintManager::CachedBodyPair`):
  - 3단계 패치로 추가된 `mGskOct`(4B 옥타헤드럴 GSK 워밍업 축)를 `SaveState`/`RestoreState`에 직렬화해 GSK 모드 1/2 활성 상태에서도 100% 비트 일치 롤백 보장.

### `[엔진 추가]`
- `[엔진 추가]` 없음 (0건)

### `[확장 수정]` (기존 회귀 테스트 러너 — 1개 파일)
- `playforge/tests/run.py`:
  - `jolt_manual_step_snapshot`, `jolt_joint_stability` 스위트 및 `imp12` 소스 마커 3건 등록.

### `[확장 추가]` (신규 회귀 테스트·문서 — 5개 파일)
- `playforge/tests/project/jolt/jolt_manual_step_snapshot.tscn`, `playforge/tests/project/jolt/test_jolt_manual_step_snapshot.gd`
- `playforge/tests/project/jolt/jolt_joint_stability.tscn`, `playforge/tests/project/jolt/test_jolt_joint_stability.gd`
- `playforge/docs/IMP12_PHYSICS_MANUAL_STEP_SNAPSHOT_ADR.md`

---

## 3. 로드맵 §13 패치 규칙 기록

| 항목 | 내용 |
| --- | --- |
| **대체 불가 API 이유** | Godot `PhysicsServer3D`는 전역 `step()`만 제공하며 개별 공간의 수동 틱 진행, 메인 루프 중복 스텝 차단, Jolt 내부 `ManifoldCache`/제약 웜스타트(`SaveState`/`RestoreState`) 접근, 리플레이 중 접촉/Area 콜백 억제 인터페이스가 공개되어 있지 않음. |
| **회귀 fixture** | `jolt_manual_step_snapshot` (21 checks), `jolt_joint_stability` (6 checks), `source_markers` (imp12 3건), `GodotPhysics3D` C1 스모크 검증. |
| **upstream 상태** | 미제안 (Godot upstream에 per-space `space_step`/snapshot 표준 API 부재). |
| **제거 조건** | Godot upstream `PhysicsServer3D`가 공간별 수동 스텝·네이티브 스냅샷·이벤트 억제 계약을 공식 제공하면 포크 패치 제거. |

---

## 4. 실측 검증 결과 (2026-11-30, Windows x86_64 `template_release`)

- **빌드**: `python -m SCons platform=windows target=template_release arch=x86_64 debug_symbols=no scu_build=yes winrt=no accesskit=no d3d12=no disable_path_overrides=no -j32` (경고/오류 0건)
- **전체 물리 회귀 스위트 (`playforge/tests/run.py`)**: **91 pass / 0 fail (ALL GREEN)**
  - `source_markers`: 18/18 pass
  - `jolt_api`: 21/21 pass
  - `jolt_determinism` (x2 + cross-process): 13/13 pass
  - `jolt_contacts`: 7/7 pass
  - `jolt_stage5_safety`: 5/5 pass
  - `jolt_manual_step_snapshot`: 21/21 pass
    - 수동 공간 메인 루프 중복 스텝 0건, 200회 모드 전환 + 1,000틱 수동 스텝 정확 일치
    - GSK 모드 0/1/2 모두 스냅샷 복구 후 60틱 리플레이 64비트 해시 **100% 비트 일치** (`constant_force`, `constant_torque`, `kinematic_transform` 포함)
    - **48 동적 바디 100회 랜덤 롤백 + 1/4/8틱 리플레이**: 100/100 비트 일치, 스냅샷 크기 **28,383 B (28.4 KB)**, 캡처 p95 **105 µs**, 복원 p95 **49 µs**, 8틱 리플레이 p95 **2.058 ms**
    - `settings_hash` / `topology_hash` 불일치 시 `ERR_INVALID_DATA` 거절 및 토폴로지 정렬 후 `OK` 복구
    - `suppress_events=true` 리플레이 중 Area/접촉/동기화 콜백 **0건** + 물리 상태 비트 일치, 이후 `space_flush_queries()`로 transform 동기화만 반영
  - `jolt_joint_stability` (G0/PHY-05 코퍼스): 6/6 pass
    - G0-1: 8단 박스 쌓기(360틱, `drift < 0.15m`, 8/8 수면 수렴)
    - G0-2: 깊은 침투 복구(NaN 0건, 속도 유한, 분리 완료)
    - G0-3: 수면 바디 지지체 제거 시 즉시 기상·낙하
    - G0-4: 수동 스텝 공간 레이캐스트 레이어/마스크 필터링
    - G0-5: Pin 8링크 체인 + 6DOF 4링크 로프 + ConeTwist/Hinge 래그돌(제약 16개) 300틱 안정성 + 120틱 스냅샷 복구 후 80틱 리플레이 **100% 비트 일치**
- **`GodotPhysics3D` C1 런타임 검증**: `capability_tier="C1"`, `supports_manual_step=true`, `supports_native_snapshot=false`, `space_step() == OK`, `space_capture_snapshot().ok == false`, `space_restore_snapshot() == ERR_UNAVAILABLE` 실측 확인.
- **미검증 범위**: Android ARM64 / iOS / Web WASM 빌드·실기기 검증, 27번 네트워크 물리(`Forge-Multiplayer`) 실전 연동 리시뮬레이션.
