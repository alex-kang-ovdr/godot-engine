# PlayForge Cloth — Phase 1 · 2 · 3 (`BoneCloth` + 통합 `StaticMesh / SkeletalMesh` + `Cloth Studio`)

`Forge-Refactoring-Cloth` 브랜치의 1·2·3단계 구현이다. **Godot 엔진 코어 패치 0건**으로 동작하는 MIT C++ GDExtension(`PlayForgeClothWorld`)과 통합 StaticMesh/SkeletalMesh Cloth 런타임(`PlayForgeCloth3D`), 공용 데이터 에셋(`ClothAssetData`), 통합 에디터 확장(`PlayForge Cloth Studio`), 데모·헤드리스 회귀 시험을 포함한다.

## 변경 범위 구분 (엔진 vs 확장)

- **`[엔진 수정]`**: 없음 (0건)
- **`[엔진 추가]`**: 없음 (0건)
- **`[확장 수정]`**:
  - `native/cloth_solver_backend.h` (`ColliderDesc`: 이전 프레임 속도·마찰 필드)
  - `native/mesh_cloth_backend.h`, `native/mesh_cloth_backend.cpp` (`XPBDMeshClothInstance`, `MeshClothParams`: UV-Seam Weld, Floating Island Auto-Bind, Multi-Triangle `DeformedSurfaceTarget`, `StitchConstraint`, TransferMotion 2점 램프, `FixupVariableTimeStep`, 접촉 마찰, 양방향 법선 리미트)
  - `native/playforge_cloth_world.h`, `native/playforge_cloth_world.cpp` (`PlayForgeClothWorld`: `Skin` BindPose, `Reference Bone`, `attach_deformed_surface`, `set_deformed_surface_explode`, `update_mesh_cloth_config`, `get_mesh_cloth_debug_data`, Static+Skeletal 혼합 병렬 배치)
  - `addons/playforge_cloth/cloth_data.gd` (`ClothData`: `import_from_vertex_colors`, `fill_gradient`, X-미러 대칭 페인트, Undo 스냅샷, `stitch_weight`)
  - `addons/playforge_cloth/cloth_collider_3d.gd` (`ClothCollider3D`: 콜라이더별 `friction` 오버라이드)
  - `addons/playforge_cloth/editor_plugin.gd`, `addons/playforge_cloth/plugin.cfg` (`PlayForge Cloth Studio` 통합 에디터 플러그인)
- **`[확장 추가]`**:
  - `addons/playforge_cloth/cloth_solver_profile.gd` (`ClothSolverProfile`: `Silk`/`Cotton`/`Leather`/`HeavyCape`/`Flag`/`Curtain` 공용 프리셋)
  - `addons/playforge_cloth/cloth_section_config.gd` (`ClothSectionConfig`: `RIGID` / `SIM_AND_RENDER` / `SIM_ONLY` / `DEFORMED_BY_SIM`)
  - `addons/playforge_cloth/cloth_asset_data.gd` (`ClothAssetData`: StaticMesh · SkeletalMesh 공용 `.tres` 에셋)
  - `addons/playforge_cloth/playforge_cloth_3d.gd` (`PlayForgeCloth3D`: Static/Skeletal 자동 감지, Split Render Proxy, `skeleton_updated` 0-프레임 지연 연동, `SIMULATE ↔ BYPASS` 원본 복귀)
  - `addons/playforge_cloth/cloth_studio_panel.gd` (`PlayForgeClothStudioPanel`: 4탭 통합 Studio 도크)
  - `addons/playforge_cloth/cloth_gizmo_plugin.gd` (`PlayForgeClothGizmoPlugin`: Collider/Wind 3D 기즈모)
  - `demo/unified_cloth_builder.gd` (`UnifiedClothBuilder`), `demo/unified_cloth_lab.gd`, `demo/unified_cloth_lab.tscn` (Static 3종 + Skeletal 2종 통합 데모)
  - `tests/test_unified_cloth.gd` (10개 통합 자동 검증 스위트), `tests/capture_unified_cloth_lab.gd`

## 빌드 및 검증 명령

```powershell
# 1. C++ GDExtension 빌드 (Godot 4.7 호환 godot-cpp 필요)
$env:GODOT_CPP_DIR = "D:\Github\GoDotProjects-worktrees\godot-ball-simulator-plugin\third_party\godot-cpp"
py -3 -m SCons -C playforge/cloth/native platform=windows target=template_debug arch=x86_64 -j8

# 2. Phase 3 통합 StaticMesh + SkeletalMesh 검증 (10개 테스트, 25 Static + 25 Skeletal 혼합 병렬 배치 포함)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_unified_cloth.gd

# 3. Phase 1 / Phase 2 회귀 검증 (11 + 7 = 18개 테스트)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_bone_cloth_core.gd
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe --headless --path playforge/cloth --script res://tests/test_mesh_cloth_phase2.gd

# 4. 실시간 데모 실행 (Phase 3 통합 5-스테이션 / Phase 2 / Phase 1)
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64.exe --path playforge/cloth res://demo/unified_cloth_lab.tscn
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64.exe --path playforge/cloth res://demo/mesh_cloth_lab.tscn
D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64.exe --path playforge/cloth
```
