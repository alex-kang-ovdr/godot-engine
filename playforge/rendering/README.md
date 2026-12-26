# PlayForge Material Addons (`playforge/rendering/`)

Godot 4.7.2용 모듈형 재질·렌더링 애드온 정본(SSOT)입니다. 엔진 C++ 수정 없이 애드온을 개별 ZIP으로 선택 설치할 수 있습니다.

## 애드온 목록

| 애드온 | 역할 | 의존성 |
|---|---|---|
| [playforge_material_yebis](addons/playforge_material_yebis/README.md) | 광학 후처리(Glare, Bokeh DoF, Motion Blur, LUT Baker, GLES3 폴백) | 없음 |
| [playforge_material_npr](addons/playforge_material_npr/README.md) | 툰/외곽선/망점/해칭/카툰 수면/선택 마스크/LUT 로더 | 없음 |
| [playforge_material_fortlab](addons/playforge_material_fortlab/README.md) | FortLab(구 FortMaterial) 27종 아키타입 + PoC 3종(`skin_sss`, `derez_holo`, `superlevel_fx`) | 없음 |
| [playforge_material_unreal](addons/playforge_material_unreal/README.md) | Paragon 매니페스트·Eve/Tachy GLB 바인더·Web `.pck` 로더·스튜디오/아레나 스테이지·턴테이블·Cutting Lab 찢김 셰이더 | `playforge_material_deform` |
| [playforge_material_studio](addons/playforge_material_studio/README.md) | 설치된 애드온만 동적 감지해 Uniform/뷰 모드를 동기화하는 선택 브리지 | 없음 |
| [playforge_material_deform](addons/playforge_material_deform/README.md) | 메시 변형 기반 재질 효과 | 없음 |

`unreal` ZIP·링크·동기화 선택에는 `deform` 의존성이 함께 포함됩니다. 단독 선택도 가능합니다.

자세한 규약은 [docs/UNIFORM_CONTRACT.md](docs/UNIFORM_CONTRACT.md)를 참고하세요.

## 도구 명령

```sh
# 공용 소형 .gdshaderinc 해시 검증 / 동기화
python tools/sync_shared_inc.py --check --strict

# 개별 ZIP 6종 + 통합 Suite ZIP 1종 생성 및 빈 Godot 4.7.2 샌드박스 7종 검증 (선택 실에셋 인자 포함)
python tools/package_addons.py --verify --godot <Godot_v4.7.2_console.exe> [--glb-dir <nm_dir>] [--paragon-dir <paragon_textures_dir>]

# 대상 Godot 프로젝트에 원하는 애드온만 Junction/Symlink 연결
python tools/link_rendering_addons.py --target <project_dir> --addons yebis,npr,deform

# GoDotProjects 등 소비 저장소로 선택한 애드온 단방향 배포
python tools/sync_to_godotprojects.py --dest <addons_dir> --addons all --dry-run
```
