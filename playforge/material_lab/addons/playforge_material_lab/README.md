# PlayForge Material Lab

Godot 4.7.2 Mobile용 런타임 라이브러리입니다. 프로젝트 루트에 `addons/playforge_material_lab`을 그대로 복사합니다. 에디터 플러그인을 활성화할 필요가 없습니다.

```gdscript
extends MeshInstance3D

const Materials := preload("res://addons/playforge_material_lab/library.gd")
var bus := Materials.Bus.new()
var seconds := 0.0

func _ready() -> void:
    var cloth := Materials.create("MF_ClothSimWPO_v2", 0.6)
    material_override = cloth
    bus.bind(cloth)

func _process(delta: float) -> void:
    seconds += delta
    bus.update(seconds, Vector3(1, 1, 0), 0.8, 0.65)
```

- `Materials.IDS`에 27개 ID가 있습니다. `Materials.create(id, amount)`는 호출할 때마다 새 ShaderMaterial을 반환합니다. `Materials.adjust(material, id, amount)`로 0~1 범위를 조절합니다. M_AnimeOutline은 next_pass를 사용합니다.
- `Materials.Bus`는 월드별로 생성합니다. 등록한 재질에 시간, 태양 방향, 노출, 바람을 전달합니다. 바람 세기를 전달하면 옷감의 ml_wind_amp를 갱신합니다. 옷감은 UV.y=0 쪽을 고정하고 세분화된 평면에서 움직입니다.
- `Materials.Mannequin.build(material, broad)`는 두 체형의 13본 Skeleton3D를 지원합니다. 각 조각은 BoneAttachment3D에 붙습니다. 스킨 가중치나 외부 리그가 필요 없습니다.
- 캐릭터 마스터의 ml_use_maps를 켜면 ml_s_map RGB를 스페큘러·금속·거칠기로, ml_m_map RGBA를 피부·림·발광·직물 가장자리로 사용합니다. 기본 상태에서는 절차 패턴을 사용합니다.
- GMap과 부위 숨김에는 정점 RGBA 마스크를 넣으세요. 숨김은 선택한 채널이 hide_threshold 이상인 픽셀을 폐기합니다. 바탕 메시의 기본 흰색 정점은 네 채널이 모두 켜진 값입니다.
- `Materials.Textures.swatch(group, index)`는 skin 150, team 55, hair 5, special 37색을 생성합니다. `Materials.Textures.make(kind, seed)`는 atlas, palette, rainbow, noise, grey, black, specular, sky를 지원합니다. sky는 2D 그라디언트입니다.
- 재사용 함수는 `#include "res://addons/playforge_material_lab/layers/material_layers.gdshaderinc"`로 불러옵니다. 애드온은 엔진 수정과 외부 원본 에셋에 의존하지 않습니다.
