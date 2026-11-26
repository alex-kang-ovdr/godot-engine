# PlayForge Cloth — Phase 1 (`BoneCloth` + `ClothWorld`)

`Forge-Refactoring-Cloth` 브랜치의 1단계 구현이다. 엔진 코어 패치 0건으로 동작하는 MIT C++ GDExtension(`PlayForgeClothWorld`)과 Godot `SkeletonModifier3D` 기반 `BoneCloth` 애드온·데모·헤드리스 회귀 시험을 포함한다.

## 구성

- `native/cloth_solver_backend.h`, `native/cloth_solver_backend.cpp` — 엔진 독립 `IClothSolverBackend` 인터페이스와 C++ XPBD `XPBDBoneClothInstance` 솔버
  - Structural(종방향) · **Lateral(횡방향, 치마 360° 루프 지원)** · Shear(대각) · 2-hop Bending · LRA(Tether) 제약
  - **Backstop** · `MaxDistance` · 원뿔 각도 제한
  - **Sphere / Tapered Capsule / Plane + Inside 모드 + Edge-Collider 충돌**
  - **World Inertia 감쇠 · 이동/회전 속도 상한 · Teleport 자동 감지(RESET/KEEP) · Anchor 기준좌표**
  - 전역 바람 + 난류 + **Moving Wind**, 스냅샷 저장/복구(`capture_snapshot`/`restore_snapshot`)
- `native/playforge_cloth_world.h`, `native/playforge_cloth_world.cpp`, `native/register_types.cpp` — 영구 C++ 워커 스레드 풀 배치 병렬 평가(`step_batch_parallel`), Distance/Frustum Culling, `Skeleton3D` 포즈 입출력 브리지
- `addons/playforge_cloth/` — `ClothModifier3D`(`SkeletonModifier3D`), `ClothCollider3D`, `ClothWindZone3D`
- `demo/cloth_lab.tscn` — 좌측 Godot 내장 `SpringBoneSimulator3D` vs 우측 `PlayForgeBoneCloth` 실시간 A/B 비교 씬
- `tests/test_bone_cloth_core.gd` — 8종 헤드리스 기능·결정성 검증 스위트
- `tests/test_cloth_crowd_benchmark.gd` — 100캐릭터 × 32본(3,200 클로스 본 + 500 콜라이더) 군중 성능 벤치마크

## 빌드 및 검증 명령

```powershell
# 1. C++ GDExtension 빌드 (x64 MSVC Developer Prompt, Godot 4.7 호환 godot-cpp 필요)
set GODOT_CPP_DIR=D:\Github\GoDotProjects-worktrees\godot-ball-simulator-plugin\third_party\godot-cpp
py -3 -m SCons -C playforge/cloth/native platform=windows target=template_debug arch=x86_64 -j8

# 2. 헤드리스 핵심 기능 검증 (8개 테스트)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_bone_cloth_core.gd

# 3. 100캐릭터 군중 성능 벤치마크 (SpringBone3D vs C++ 1T vs C++ 8T vs 8T+Culling)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_cloth_crowd_benchmark.gd

# 4. 실시간 A/B 데모 실행
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64.exe --path playforge/cloth
```
