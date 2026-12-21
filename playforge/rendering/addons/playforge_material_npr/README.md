# PlayForge Material · NPR

Godot 4.7용 독립형 스타일라이즈드/NPR 셰이더 애드온입니다. 다른 PlayForge 재질 애드온이나 엔진 C++ 수정 없이 단독 설치·동작합니다.

## 설치 및 사용

1. 배포 ZIP을 프로젝트 루트에 풀거나 이 디렉터리를 `res://addons/playforge_material_npr/`로 복사합니다.
2. 필요 시 **프로젝트 설정 → 플러그인 → PlayForge Material · NPR**을 활성화합니다(코드 전용 사용 시 비활성 상태로도 동작).
3. `PlayForgeMaterialNpr`(`materials.gd`)로 툰/수동 조명/외곽선 재질을 생성합니다.

```gdscript
var npr := PlayForgeMaterialNpr.new()
var mat := npr.make(0, Color.WHITE, 0.45, 0.0)
npr.set_sun(Vector3(0.4, 0.8, 0.4).normalized())
npr.set_width(2.0)
```

## 포함 셰이더

- `npr.gdshader`, `unlit.gdshader`, `outline.gdshader`: 기본 툰·수동 IBL·역외피 외곽선
- `cel_print.gdshader`, `local_hatch.gdshader`, `hatching.gdshaderinc`, `hatch_tone.gdshaderinc`: 망점·수채화·해칭
- `coast.gdshader`, `petals.gdshader`: 카툰 수면·투명 꽃잎
- `selection.gdshader`, `selection_blocker.gdshader`, `selection_target.gdshader`: 가려짐 선택 마스크
- `local_luts.gd` (`PlayForgeNprLocalLuts`): `extra_roots` 인자 또는 `NPR_COLORAMA` / `NPR_AMPLIFY_LUT` 환경 변수로 지정한 스트립 LUT를 16³ `.cube`로 변환 (로컬 경로 하드코딩 없음)

## 검증

```sh
godot --headless --script res://tests/npr/test_npr_standalone.gd
```
