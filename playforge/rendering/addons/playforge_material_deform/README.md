# PlayForge Material Deform

Godot 4 공간 셰이더에서 필요한 변형과 표면 효과만 골라 쓰는 라이브러리입니다.
`addons/playforge_material_deform` 폴더를 대상 프로젝트의 같은 경로로 연결하거나 복사합니다.
에디터 플러그인 활성화, EzCloth 바이너리, 별도 텍스처가 필요하지 않습니다.
저장소의 커팅랩은 Motion Studio 루트에서 `python tools/link_samples_addon.py`를 실행하면 공용 원본에 연결됩니다.

## 구형 영역 변형 예제

아래 예제는 정적 메시에서 좌우 대칭인 영역 두 곳을 위로 움직입니다.
리깅된 메시에서는 첫 인수로 원본 바인드 좌표를 전달합니다. 커팅랩은 이를 `CUSTOM0.xyz`에 저장합니다.

```glsl
shader_type spatial;
#include "res://addons/playforge_material_deform/shaders/regions.gdshaderinc"

uniform vec4 region = vec4(0.2, 0.0, 0.0, 0.18);
uniform vec3 offset = vec3(0.0, 0.02, 0.0);

void vertex() {
    vec3 bind_pos = VERTEX;
    if (deform_regions_enabled) {
        msd_regions(bind_pos, region, region, offset, vec3(0.0),
            0.035, VERTEX, NORMAL, TANGENT, BINORMAL);
    }
}
```

영역은 양의 X 쪽 중심 xyz와 반지름 w로 지정합니다. 변위는 메시 로컬 좌표이며
중앙선에서 `seam_width`만큼 부드럽게 줄어듭니다. 두 번째 변위를 0으로 두면 첫 영역만 동작합니다.
좌우별 방향, 시간에 따른 진폭과 감쇠는 호출자가 정합니다. 반환값은 두 영역의 가중치입니다.

## 모듈과 입력

| 파일 | 기능과 호출 규약 |
| --- | --- |
| regions.gdshaderinc | `msd_regions`가 정점과 법선, 접선 기저를 함께 보정합니다. |
| surface.gdshaderinc | `msd_surface_delta(link, stride)`로 격자 변위를 보간합니다. 상위 비트는 기점, 16번 비트는 삼각형 선택, 하위 16비트는 8비트 가중치 두 개입니다. `surface_lod`가 음수면 호출을 건너뜁니다. 세 인덱스는 모두 배열 범위 안이어야 합니다. 기본 용량은 112개입니다. 크기는 아래의 공용 규격에서 변경합니다. `msd_surface_normal`에는 뷰 공간 위치와 변위를 전달합니다. |
| interaction.gdshaderinc | `msd_contact_vertex`와 `msd_contact_fragment`로 누르기와 당기기를 처리합니다. 중심은 바인드 좌표, 변위는 월드 좌표입니다. 당김은 반경별 변위 9개와 양수인 반경 및 한계를 사용합니다. 장력은 로컬 float로 받은 다음 varying으로 전달합니다. |
| damage.gdshaderinc | `msd_dent`는 충격과 절단에 의한 함몰 변위를, `msd_cut_lip`은 절단 가장자리까지의 부호 있는 거리를 반환합니다. 최대 8개 경로에 각각 9개 점을 넣습니다. 첫 점의 w가 음수이면 원형 충격입니다. |
| wetness.gdshaderinc | `wet_spots`는 바인드 위치 xyz와 세기 w로 최대 16개를 받습니다. `msd_wet_mask`와 `msd_droplets`가 젖음과 물방울의 법선 변화 xy, 피복률 z, 반짝임 w를 계산합니다. |
| noise.gdshaderinc | 해시, 섬유 노이즈, 셀 노이즈를 제공합니다. damage와 wetness가 자동으로 포함합니다. |

길이는 미터 기준입니다. 바인더는 배열 크기와 활성 개수를 검사합니다. 재질의 색, 거칠기, 텍스처,
패턴 투영 및 편집 UI는 재질 셰이더에 둡니다. 웹 내보내기에는 `*.gdshaderinc`를 포함합니다.

## 런타임과 품질 선택

```gdscript
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
const Profile = preload("res://addons/playforge_material_deform/runtime/deform_profile.gd")

func configure(mat: ShaderMaterial) -> void:
    var profile := Profile.new()
    profile.quality = Profile.Quality.MEDIUM
    profile.damage = false
    Deform.apply_profile(mat, profile)
    Deform.press(mat, Vector3(0, 1, 0), Vector3(0, 0, -0.01))
```

프로필은 재질 생성 후나 옵션이 바뀔 때 적용합니다. 커팅랩에서는 `suit.apply_deform_profile(profile)`로 의상과 복부 레이어에 한 번에 적용합니다.
기본값은 다섯 기능이 모두 켜진 HIGH입니다. 품질 설정은 물리 솔버의 스텝 수나 입자 수에 영향을 주지 않습니다.

| 단계 | 적용 범위 |
| --- | --- |
| LOW | 물방울과 젖음 얼룩 노이즈, 금속 도장 파편과 잔흠집, 격자 법선 보정을 생략합니다. |
| MEDIUM | 물방울 계산만 생략합니다. |
| HIGH | 기존 표면 효과를 모두 계산합니다. |

새 셰이더에서는 `deform_interaction_enabled`, `deform_damage_enabled`, `deform_wetness_enabled`, `deform_surface_enabled`, `deform_regions_enabled`를 각 기능 진입 전에 확인합니다. 격자 법선 보정은 `deform_quality > 0`일 때 호출합니다. 재질 전용 텍스처와 피부 표현, 투영은 소비 프로젝트가 담당합니다.

`press`, `pull`, `cuts`, `closure`, `wet`, `surface_lod`, `surface_motion`은 필요한 값만 갱신합니다.
배열은 활성 개수와 별개로 전체 용량을 채워 전달합니다. 잘못된 당김·젖음·절단 입력은 해당 효과를 끄고 false를 반환합니다. 잘못된 복구율·격자 배열은 기존 값을 유지합니다.

## 개발과 검증

`playforge/rendering`에서 실행합니다. 배열 규격의 원본은 `runtime/deform_limits.gd`입니다.
용량 변경 시 생성기를 실행하고 호스트의 격자 인덱스와 배열 생산 코드도 검증합니다.

```sh
python tools/generate_deform_limits.py
python tools/generate_deform_limits.py --check
python tests/deform/run.py --godot <Godot-console>
```

독립 테스트는 임시 Godot 프로젝트에 애드온과 테스트만 복사합니다.
여러 워크트리에서 개발하면 소비 프로젝트의 `playforge/rendering/addons/playforge_material_deform`을 이 원본으로 연결합니다.
Windows에서는 디렉터리 정션을, 그 외 환경에서는 심볼릭 링크를 사용합니다. 통합 체크아웃에서는 같은 저장소의 실제 디렉터리를 그대로 사용합니다.
