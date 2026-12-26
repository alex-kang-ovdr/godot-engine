# Motion Studio Deform

Godot 4 공간 셰이더에서 필요한 변형과 표면 효과만 골라 쓰는 라이브러리입니다.
`addons/motion_studio_deform` 폴더를 같은 경로로 연결하거나 복사합니다.
에디터 플러그인 활성화, EzCloth 바이너리, 별도 텍스처가 필요하지 않습니다.
저장소의 커팅랩은 Motion Studio 루트에서 `python tools/link_samples_addon.py`를 실행하면 공용 원본에 연결됩니다.

## 구형 영역 변형 예제

아래 예제는 정적 메시에서 좌우 대칭인 영역 두 곳을 위로 움직입니다.
리깅된 메시에서는 첫 인수로 원본 바인드 좌표를 전달합니다. 커팅랩은 이를 `CUSTOM0.xyz`에 저장합니다.

```glsl
shader_type spatial;
#include "res://addons/motion_studio_deform/shaders/regions.gdshaderinc"

uniform vec4 region = vec4(0.2, 0.0, 0.0, 0.18);
uniform vec3 offset = vec3(0.0, 0.02, 0.0);

void vertex() {
    vec3 bind_pos = VERTEX;
    vec2 weights = msd_regions(bind_pos, region, region, offset, vec3(0.0),
        0.035, VERTEX, NORMAL, TANGENT, BINORMAL);
}
```

영역은 양의 X 쪽 중심 xyz와 반지름 w로 지정합니다. 변위는 메시 로컬 좌표이며
중앙선에서 `seam_width`만큼 부드럽게 줄어듭니다. 두 번째 변위를 0으로 두면 첫 영역만 동작합니다.
좌우별 방향, 시간에 따른 진폭과 감쇠는 호출자가 정합니다. 반환값은 두 영역의 가중치입니다.

## 모듈과 입력

| 파일 | 기능과 호출 규약 |
| --- | --- |
| regions.gdshaderinc | `msd_regions`가 정점과 법선, 접선 기저를 함께 보정합니다. |
| surface.gdshaderinc | `msd_surface_delta(link, stride)`로 격자 변위를 보간합니다. 상위 비트는 기점, 16번 비트는 삼각형 선택, 하위 16비트는 8비트 가중치 두 개입니다. `surface_lod`가 음수면 호출을 건너뜁니다. 세 인덱스는 모두 배열 범위 안이어야 합니다. 기본 112개이며 include 전에 `MSD_SURFACE_CAPACITY`를 정의해 변경합니다. `msd_surface_normal`에는 뷰 공간 위치와 변위를 전달합니다. |
| interaction.gdshaderinc | `msd_contact_vertex`와 `msd_contact_fragment`로 누르기와 당기기를 처리합니다. 중심은 바인드 좌표, 변위는 월드 좌표입니다. 당김은 반경별 변위 9개와 양수인 반경 및 한계를 사용합니다. 장력은 로컬 float로 받은 다음 varying으로 전달합니다. |
| damage.gdshaderinc | `msd_dent`는 충격과 절단에 의한 함몰 변위를, `msd_cut_lip`은 절단 가장자리까지의 부호 있는 거리를 반환합니다. 최대 8개 경로에 각각 9개 점을 넣습니다. 첫 점의 w가 음수이면 원형 충격입니다. |
| wetness.gdshaderinc | `wet_spots`는 바인드 위치 xyz와 세기 w로 최대 16개를 받습니다. `msd_wet_mask`와 `msd_droplets`가 젖음과 물방울의 법선 변화 xy, 피복률 z, 반짝임 w를 계산합니다. |
| noise.gdshaderinc | 해시, 섬유 노이즈, 셀 노이즈를 제공합니다. damage와 wetness가 자동으로 포함합니다. |

길이는 미터 기준입니다. 입력 배열 개수는 호출자가 제한합니다. 재질의 색, 거칠기, 텍스처,
패턴 투영 및 편집 UI는 재질 셰이더에 둡니다. 웹 내보내기에는 `*.gdshaderinc`를 포함합니다.
