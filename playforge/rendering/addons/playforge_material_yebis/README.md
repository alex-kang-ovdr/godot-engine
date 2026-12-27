# PlayForge Material · YEBIS

Godot 4.7용 독립형 광학 후처리 애드온입니다. 다른 PlayForge 재질 애드온이나 엔진 C++ 수정 없이 단독 설치·동작합니다.

## 설치 및 사용

1. 배포 ZIP을 프로젝트 루트에 풀거나 이 디렉터리를 `res://addons/playforge_material_yebis/`로 복사합니다.
2. **프로젝트 설정 → 플러그인 → PlayForge Material · YEBIS**를 활성화하면 에디터 우측 도크(`YEBIS Studio`)가 추가됩니다.
3. Forward+ / Forward Mobile에서는 `YebisCompositorEffect`를 `WorldEnvironment`의 `Compositor`에 추가하고, Compatibility(GLES3)에서는 `YebisCompatOverlay` 노드를 사용합니다.

## 주요 클래스

- `YebisProfile` (및 `Yebis*Settings` 리소스군): Vanilla, Cinematic, Glare, Bokeh, Motion Blur, Mobile Balanced 프리셋
- `YebisCompositorEffect`: Forward+ Compute / Mobile Composite 파이프라인
- `YebisCompatOverlay`: GLES3 폴백(2D Strip LUT, Halation, Vignette, Grain, Radial CA)
- `YebisColorLutBaker`: `.cube` → 1024×32 스트립 / 32³ 3D LUT 베이커
- `YebisVolume3D`, `YebisPassGraph`, `YebisResourcePool`

## 검증

```sh
godot --headless --script res://tests/yebis/test_yebis_contracts.gd
```
