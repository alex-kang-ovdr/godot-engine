# PlayForge Cloth — Phase 1 & 2 (`BoneCloth` + `Skinned MeshCloth` + `ClothWorld`)

`Forge-Refactoring-Cloth` 브랜치의 1·2단계 구현이다. 엔진 코어 패치 0건으로 동작하는 MIT C++ GDExtension(`PlayForgeClothWorld`)과 Godot `SkeletonModifier3D` 기반 `BoneCloth`·`Skinned MeshCloth` 애드온·에디터 3D 페인트 플러그인·데모·헤드리스 회귀 시험을 포함한다.

## 구성

- `native/cloth_solver_backend.h`, `native/cloth_solver_backend.cpp` — 엔진 독립 `IClothSolverBackend` 인터페이스와 C++ XPBD `XPBDBoneClothInstance` 솔버
  - Structural(종방향) · **Lateral(횡방향, 치마 360° 루프 지원)** · Shear(대각) · 2-hop Bending · LRA(Tether) 제약
  - **Backstop** · `MaxDistance` · 원뿔 각도 제한
  - **Sphere / Tapered Capsule / Plane + Inside 모드 + Edge-Collider 충돌**
  - **World Inertia 감쇠 · 이동/회전 속도 상한 · Teleport 자동 감지(RESET/KEEP) · Anchor 기준좌표**
  - 전역 바람 + 난류 + **Moving Wind**, 스냅샷 저장/복구(`capture_snapshot`/`restore_snapshot`)
- `native/mesh_cloth_backend.h`, `native/mesh_cloth_backend.cpp` — Phase 2 C++ XPBD `XPBDMeshClothInstance` 솔버
  - 공간 격자 클러스터링 **Proxy Mesh 자동 리덕션** + 무게중심·법선 오프셋 렌더 바인딩(Skinmap)
  - 4본 LBS 스키닝 평가 + **Stretch · True Dihedral Bend · Geodesic/Euclidean LRA · 정점별 Backstop/MaxDistance**
- `native/playforge_cloth_world.h`, `native/playforge_cloth_world.cpp`, `native/register_types.cpp` — 영구 C++ 워커 스레드 풀 배치 병렬 평가(`step_batch_parallel`, `step_mesh_batch_parallel`), Distance/Frustum Culling, `Skeleton3D` 본 출력 및 `RenderingServer::mesh_surface_update_vertex_region()` GPU 업로드
- `addons/playforge_cloth/` — `ClothModifier3D`, `MeshClothModifier3D`, `ClothData`(RGBA 마스크 임포트·3D 브러시 페인트), `ClothCollider3D`, `ClothWindZone3D`, `editor_plugin.gd`(3D 뷰포트 페인트 플러그인)
- `demo/cloth_lab.tscn` — Phase 1 좌측 `SpringBoneSimulator3D` vs 우측 `PlayForgeBoneCloth` A/B 씬
- `demo/mesh_cloth_lab.tscn` — Phase 2 4,036 렌더 정점 `Skinned MeshCloth` Soft Bend vs Dihedral Bend 실시간 비교 씬
- `tests/test_bone_cloth_core.gd` — Phase 1 11개 핵심 기능·결정성 검증 스위트
- `tests/test_cloth_crowd_benchmark.gd` — Phase 1 100캐릭터 × 32본 군중 성능 벤치마크
- `tests/test_mesh_cloth_phase2.gd` — Phase 2 7개 핵심 기능·페인트·50캐릭터(125,000 렌더 정점) 군중 벤치마크 스위트

## 빌드 및 검증 명령

```powershell
# 1. C++ GDExtension 빌드 (x64 MSVC Developer Prompt, Godot 4.7 호환 godot-cpp 필요)
set GODOT_CPP_DIR=D:\Github\GoDotProjects-worktrees\godot-ball-simulator-plugin\third_party\godot-cpp
py -3 -m SCons -C playforge/cloth/native platform=windows target=template_debug arch=x86_64 -j8

# 2. Phase 1 핵심 기능 검증 (11개 테스트) & 100캐릭터 군중 벤치마크
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_bone_cloth_core.gd
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_cloth_crowd_benchmark.gd

# 3. Phase 2 Skinned MeshCloth 검증 (7개 테스트, 125k 정점 군중 포함)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_mesh_cloth_phase2.gd

# 4. 실시간 A/B 데모 실행 (Phase 1 / Phase 2)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64.exe --path playforge/cloth
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64.exe --path playforge/cloth res://demo/mesh_cloth_lab.tscn
```
