# PlayForge Material · FortLab

Godot 4.7용 독립형 캐릭터 재질·마스터 셰이더 라이브러리 애드온입니다. 다른 PlayForge 재질 애드온이나 엔진 C++ 수정 없이 단독 설치·동작합니다.

## 설치 및 사용

1. 배포 ZIP을 프로젝트 루트에 풀거나 이 디렉터리를 `res://addons/playforge_material_fortlab/`로 복사합니다.
2. 필요 시 **프로젝트 설정 → 플러그인 → PlayForge Material · FortLab**을 활성화합니다(코드 전용 사용 시 비활성 상태로도 동작).
3. `PlayForgeMaterialFortLab`(`library.gd`)로 27종 아키타입과 3종 내재화 PoC 셰이더(`skin_sss`, `derez_holo`, `superlevel_fx`)를 생성합니다.

```gdscript
const Materials := preload("res://addons/playforge_material_fortlab/library.gd")
var cloth := Materials.create("MF_ClothSimWPO_v2", 0.6)
var skin := Materials.create_extra("skin_sss")
var bus := Materials.Bus.new()
bus.bind(cloth)
```

## 포함 항목

- `IDS` 27종: CharacterParent, AnimeShading, AnimeOutline, VRM MToon, Eye, Hair Aniso, Cloth WPO, GMap/Swatch, Vertex Hide, ThinFilm/Fuzz/Silk 등
- `EXTRA_SHADERS` 3종 (기존 루트 `shaders/`에서 내재화): `ml_skin_sss.gdshader`, `ml_derez_holo.gdshader`, `ml_superlevel_fx.gdshader`
- `Bus`, `Mannequin`, `Textures`, `layers/material_layers.gdshaderinc`

## 검증

```sh
godot --headless --script res://tests/fortlab/test_fortlab_standalone.gd
```
