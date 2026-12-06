# PlayForge Physics (`Godot-Refactoring-Physics`)

`alex-kang-ovdr/godot-engine` 포크의 물리 엔진 최적화(Jolt Physics Stage 1–6 코어 패치)와 벤치마크·비교·시각화 도구 일체를 통합 관리하는 워크스페이스입니다.

## 디렉터리 구조

| 경로 | 역할 |
|---|---|
| `thirdparty/jolt_physics/`, `modules/jolt_physics/`, `modules/playforge_core/` | Jolt Physics Stage 1–6 코어 최적화 (무박싱 MultiMesh 배치 동기화, 락프리 JobSystem, AVX2/FMA SIMD, 4B 옥타헤드럴 GSK, 64비트 63-컬러 아일랜드 분할, 해석적 Box/Primitive SAT, MSD Radix `SortContacts`, 8-wide AVX2 SoA `ConvexHullShape`, 순차 패킹 속도 솔버, 경량 Mesh BVH) |
| `playforge/tests/project/jolt/` | Jolt 헤드리스 회귀·결정론·안전성 테스트 스위트 (`jolt_api`, `jolt_contacts`, `jolt_determinism`, `jolt_stage5_safety`) |
| `playforge/physics/addons/playforge_havok_physics/` | Havok Physics 2025.1.1 r1 (`hknp`) 비교 기준선용 C++ GDExtension 소스 및 빌드 스크립트 (`build.ps1`, 상용 SDK 바이너리 미포함) |
| `playforge/physics/godot_physicstest/` | **Godot PhysicsTest 92-TC 통합 앱 정본 (SSOT)** — Godot-Physics 및 UE-Havok 비교 세션 공용 앱 (92개 TC `#00~#91` 1:1 정합, 터치 스크롤 모달 선택창 + 9종 카테고리 점프, 상단 제목 폭 최적화, Android `resources.arsc` 앱 이름 패치 `Godot Physics`/`Godot Havok` + `export_android_apk.ps1` 통합 빌드) |
| `playforge/physics/havok_profile/` | 대규모 복셀 폭파(629~21,319 바디) Jolt vs Havok 결정론 벤치마크 프로젝트·결과·수동 시각 테스트(`Run_Explosion_Visual_Test.bat`) |
| `playforge/physics/havok_profile/physics_tests/` | 원본 PhysicsTests 75종 4-엔진 하네스 + 내장 소스(`thirdparty/physicstests/`) + **Prebuilt 4-엔진 바이너리(`prebuilt/`: `PhysicsBench_x64.exe`, `PhysicsWebWorker_x64.exe`, `pb_havok2025.dll`, `pb_jolt_forge.dll`, `pb_jolt_stock.dll`)** + 실시간 3D 웹 실행기(`web_server.mjs`, `web/index.html`, `Run_PhysicsTests_Web.bat`) |
| `playforge/physics/docs/` | 벤치마크 종합 리포트(`HAVOK_VS_JOLT_BENCHMARK.md`, `PHYSICSTESTS_4ENGINE_BENCHMARK.md`), 75종 인터랙티브 대시보드(`physicstests_4engine_dashboard.html`), 단계별 최적화 강의노트(`physics_optimization_lecture_note.html`) |

## 빠른 실행 (다른 PC에서 `git pull` 직후 경로 지정 없이 바로 실행)

`thirdparty/physicstests/`(원본 75종 벤치마크 + Bullet 2.76 소스)와 `prebuilt/`(Havok 2025 DLL 포함 4-엔진 실행 바이너리), `godot/addons/playforge_havok_physics/prebuilt/`(Havok 2025 GDExtension DLL)이 **전부 저장소에 내장**되어 있어 외부 SDK나 경로 지정 없이 바로 실행할 수 있습니다.

```powershell
# 1. 원본 PhysicsTests 75데모 실시간 3D 웹 실행기 (빌드 불필요, prebuilt 즉시 실행 / Node.js만 필요)
playforge\physics\havok_profile\physics_tests\Run_PhysicsTests_Web.bat
playforge\physics\havok_profile\physics_tests\Run_PhysicsTests_Web.bat 18140 tunnel

# 2. 원본 PhysicsTests 4-엔진 네이티브 OpenGL GUI 실행 (빌드 불필요, prebuilt 즉시 실행)
playforge\physics\havok_profile\physics_tests\Run_PhysicsTests_GUI.bat

# 3. Jolt 코어 수정 후 로컬 재빌드 (외부 PhysicsTests·Havok SDK 없이도 prebuilt pb_havok2025.dll 재사용으로 4-엔진 빌드 가능)
powershell -NoProfile -ExecutionPolicy Bypass -File playforge\physics\havok_profile\physics_tests\build.ps1

# 4. 75종 대시보드 HTML 재생성 / Godot 헤드리스 Jolt 회귀 테스트
python playforge\physics\havok_profile\physics_tests\build_dashboard.py
python playforge\tests\run.py --only jolt_api,jolt_contacts,jolt_determinism,jolt_stage5_safety

# 5. Godot PhysicsTest 92-TC 통합 Android APK 빌드 (SSOT 정본, Godot-Physics / UE-Havok 세션 공용)
powershell -NoProfile -ExecutionPolicy Bypass -File playforge\physics\godot_physicstest\export_android_apk.ps1 -Variant unified -OutputName GodotPhysicsTest.apk
powershell -NoProfile -ExecutionPolicy Bypass -File playforge\physics\godot_physicstest\export_android_apk.ps1 -Variant havok -OutputName GodotPhysicsTest_Havok.apk
```

## 다른 PC 환경 변수 오버라이드 (모두 선택 사항)

- `NODE_EXE`: Node.js 20+ 경로 수동 지정 (미지정 시 레포 `artifacts\local-runtime\node24`, `Program Files\nodejs`, `PATH` 자동 탐색)
- `GODOT_BIN`: 복셀 폭파 시각 테스트(`Run_Explosion_Visual_Test.bat`)용 Godot 실행 파일 경로 (미지정 시 `godot-engine\bin\`, `PATH` 자동 탐색)
- `VCVARS64`: 재빌드 시 MSVC `vcvars64.bat` 수동 지정 (미지정 시 `vswhere.exe`로 Community/Professional/Enterprise/BuildTools 자동 탐색)
- `HAVOK_ROOT`: Havok 2025 SDK에서 `pb_havok2025.dll`을 직접 재빌드할 때만 필요 (미지정 시 내장 `prebuilt\pb_havok2025.dll` 자동 사용)
- `PHYSICSTESTS_ROOT`: 내장 `thirdparty\physicstests` 대신 외부 원본 경로를 쓸 때만 지정
