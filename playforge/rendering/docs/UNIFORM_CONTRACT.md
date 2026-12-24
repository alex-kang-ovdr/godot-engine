# PlayForge Material 모듈 아키텍처 & Uniform 규약

`playforge/rendering/`은 **완전 독립 4종 애드온 + 선택 브리지 1종**으로 구성된 모듈형 렌더링 패키지입니다.
모든 애드온은 다른 애드온의 폴더를 `preload()`하거나 `#include`하지 않으며, 엔진 C++ 수정 없이 Godot 4.7.2에서 단독 설치·동작합니다.

## 1. 모듈 구성 (`playforge_material_*`)

| 폴더명 | 역할 | 의존성 | 플러그인 노드/클래스 |
|---|---|---|---|
| `addons/playforge_material_yebis` | 광학 후처리(Glare, Bokeh DoF, Motion Blur, LUT Baker, GLES3 폴백) | 없음 | `YebisProfile`, `YebisCompositorEffect`, `YebisCompatOverlay`, `YebisColorLutBaker`, `YebisVolume3D` |
| `addons/playforge_material_npr` | 툰/수동 조명, 역외피 외곽선, 망점/해칭, 카툰 수면, 선택 마스크, LUT 로더 | 없음 | `PlayForgeMaterialNpr`, `PlayForgeNprLocalLuts` |
| `addons/playforge_material_fortlab` | 캐릭터 아키타입·마스터 셰이더 27종 + PoC 3종(`skin_sss`, `derez_holo`, `superlevel_fx`), Bus, 마네킹 | 없음 | `PlayForgeMaterialFortLab` |
| `addons/playforge_material_unreal` | Paragon 매니페스트·Eve/Tachy GLB 재질 매핑, Web `.pck` 로더, 바인더, 스튜디오/아레나 스테이지, 턴테이블, Cutting Lab 찢김 셰이더 | 없음 | `UnrealMaterialBinder`, `UnrealMaterialLibrary`, `UnrealBladeMaterials`, `UnrealMaterialStudio`, `UnrealStageBackground`, `UnrealStageTurntable`, `UnrealTearMaterials` |
| `addons/playforge_material_studio` *(선택)* | 설치된 애드온만 `ResourceLoader.exists()`로 동적 감지해 통합 제어하는 브리지 | 없음 (soft-discovery) | `PlayForgeMaterialStudioBridge`, `PlayForgeMaterialRegistry`, `PlayForgeMaterialBus` |

## 2. 표준 Uniform 연동 규약

`PlayForgeMaterialBus` 및 `PlayForgeMaterialStudioBridge`는 각 셰이더가 **실제 선언한 uniform만** `Shader.get_shader_uniform_list()`로 조회해 갱신합니다.
애드온 간 코드 import 없이 아래 이름만 지키면 단일 버스로 모든 재질을 동기화할 수 있습니다.

| 개념 | 표준 이름 | 기존 호환 별칭 (자동 인식) | 타입 / 범위 |
|---|---|---|---|
| 디버그 뷰 모드 | `debug_view_mode` | — | `int` (`0` Lit, `1` Albedo, `2` Lighting, `3` Detail) |
| 시간 | `pf_time` | `ml_time` | `float` (초) |
| 주광 방향 | `pf_sun_direction` | `sun_direction`, `sun` | `vec3` (정규화 방향) |
| 노출 / 톤 보정 | `pf_exposure` | `exposure` (`>= 0.0`), `ml_tod_clamp` (`0.0..1.0`) | `float` |
| 바람 세기 | `pf_wind` | `wind`, `ml_wind_amp` (`clamp(wind * 0.24, 0.0, 0.5)`) | `float` |

## 3. 프로젝트별 선택 조합 예시

- **카툰 모바일 게임**: `playforge_material_npr` (+ 선택 `playforge_material_yebis`)
- **캐릭터 커스터마이징 게임**: `playforge_material_fortlab`
- **UE(Paragon / Eve·Tachy) 임포트 프로젝트**: `playforge_material_unreal` (+ 선택 `playforge_material_yebis`)
- **통합 쇼케이스 / QA 랩**: 4종 전체 + `playforge_material_studio`

## 4. 공용 소형 `.gdshaderinc` 동기화 정책

56줄 공용 BRDF/림 헬퍼는 `_shared_src/npr_common.gdshaderinc`를 정본으로 두고, 각 배포 애드온 내부에 자립 사본을 유지합니다.

```sh
python playforge/rendering/tools/sync_shared_inc.py --check --strict
python playforge/rendering/tools/sync_shared_inc.py --sync
```

## 5. Cutting Lab 찢김/변형 셰이더 계약 (`playforge_material_unreal`)

`layered_pbr_tear.gdshader` 및 `suit_tear.gdshader`는 `CUSTOM0` (`ARRAY_CUSTOM_RGB_FLOAT`)에 저장된 바인드 포즈 좌표를 기준으로 다음 공통 인터랙션 uniform 계약을 사용합니다.

- 찢김/구멍: `cut_count` (`int`), `closure[8]` (`float`), `bounds[8]` (`vec4`), `paths[72]` (`vec4`, 컷당 9샘플), `torso_frame` (`mat3`)
- 물 분사: `wet_count` (`int`), `wet_spots[16]` (`vec4`), `wet_time` (`float`)
- 눌림/당김: `press_center` / `press_offset` (`vec3`), `pull_active` (`bool`), `pull_center` (`vec3`), `pull_radius` / `pull_limit` (`float`), `pull_offsets[9]` (`vec3`)
- 내부 피부 노출(선택): `skin_diffuse`, `skin_normal`, `skin_patch` (`vec4`), `has_skin` (`bool`)
