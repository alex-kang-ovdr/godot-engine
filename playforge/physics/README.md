# PlayForge Physics (`Godot-Refactoring-Physics`)

`alex-kang-ovdr/godot-engine` 포크의 물리 엔진 최적화(Jolt Physics Stage 1–6 코어 패치)와 벤치마크·비교·시각화 도구 일체를 통합 관리하는 워크스페이스입니다.

## 디렉터리 구조

| 경로 | 역할 |
|---|---|
| `thirdparty/jolt_physics/`, `modules/jolt_physics/`, `modules/playforge_core/` | Jolt Physics Stage 1–6 코어 최적화 (무박싱 MultiMesh 배치 동기화, 락프리 JobSystem, AVX2/FMA SIMD, 4B 옥타헤드럴 GSK, 64비트 63-컬러 아일랜드 분할, 해석적 Box/Primitive SAT, MSD Radix `SortContacts`, 8-wide AVX2 SoA `ConvexHullShape`, 순차 패킹 속도 솔버, 경량 Mesh BVH) |
| `playforge/tests/project/jolt/` | Jolt 헤드리스 회귀·결정론·안전성 테스트 스위트 (`jolt_api`, `jolt_contacts`, `jolt_determinism`, `jolt_stage5_safety`) |
| `playforge/physics/addons/playforge_havok_physics/` | Havok Physics 2025.1.1 r1 (`hknp`) 비교 기준선용 C++ GDExtension 소스 및 빌드 스크립트 (`build.ps1`, 상용 SDK 바이너리 미포함) |
| `playforge/physics/havok_profile/` | 대규모 복셀 폭파(629~21,319 바디) Jolt vs Havok 결정론 벤치마크 프로젝트·결과·수동 시각 테스트(`Run_Explosion_Visual_Test.bat`) |
| `playforge/physics/havok_profile/physics_tests/` | 원본 `D:\HavokSDK\PhysicsTests` 75종 4-엔진 벤치마크 하네스(`PhysicsBench_x64.exe`) + 실시간 3D 웹 실행기(`PhysicsWebWorker_x64.exe`, `web_server.mjs`, `web/index.html`, `Run_PhysicsTests_Web.bat`) |
| `playforge/physics/docs/` | 벤치마크 종합 리포트(`HAVOK_VS_JOLT_BENCHMARK.md`, `PHYSICSTESTS_4ENGINE_BENCHMARK.md`), 75종 인터랙티브 대시보드(`physicstests_4engine_dashboard.html`), 단계별 최적화 강의노트(`physics_optimization_lecture_note.html`) |

## 빠른 실행

```powershell
# 1. PhysicsTests 75종 4-엔진 하네스 + 실시간 3D 웹 워커 빌드 (저장소 HEAD Jolt 기준)
powershell -NoProfile -ExecutionPolicy Bypass -File playforge\physics\havok_profile\physics_tests\build.ps1

# 2. 원본 PhysicsTests 75데모 실시간 3D 웹 실행기 (http://127.0.0.1:18140/)
playforge\physics\havok_profile\physics_tests\Run_PhysicsTests_Web.bat 18140

# 3. 75종 대시보드 HTML 재생성
python playforge\physics\havok_profile\physics_tests\build_dashboard.py

# 4. Godot 헤드리스 Jolt 회귀·결정론 테스트
python playforge\tests\run.py --only jolt_api,jolt_contacts,jolt_determinism,jolt_stage5_safety
```

> 외부 SDK(`D:\HavokSDK\PhysicsTests`, `D:\HavokSDK\hk2025_1_1_r1`)는 로컬 빌드 시 읽기 전용으로만 참조되며, 상용 바이너리·빌드 산출물(`bin/`, `build_obj/`, `build_staging/`)은 `.gitignore`로 제외됩니다.
