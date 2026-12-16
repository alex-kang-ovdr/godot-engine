# Godot 엔진 후보 경로 검토

검토일: 2026-12-16
대상: `docs/material_lab/catalog.csv`의 `decision=엔진 검토` 9개. 소스 대조는 Godot 4.7.2 및 `D:\Github\godot-engine`, 실시간 A/B 캡처는 Godot 4.7.2 Forward Mobile 렌더러에서 수행했다.

## 경로 판단

현재 Material Lab 포팅 목표에는 9개 모두 Godot 셰이더/메시 데이터/마스크·포스트 대안 경로가 있다. 따라서 현 범위에서 엔진 수정이 필수인 항목은 없다. `route`는 제품에서 어떤 경로를 택할지 뜻하며, 아래 GPU A/B는 해당 경로 입력을 바꿨을 때 실제 렌더 결과 픽셀이 달라지는지 검사했다. 시각적 동등성·품질을 승인한 테스트는 아니다.

| Catalog ID | GPU A/B 경로 및 증거 | 제품 경로 / 엔진 수정 경계 |
| --- | --- | --- |
| `MFC_EyeShader_MSM_Eye` | 기존 `Eye_System` 셰이더(`ml_eye_refraction.gdshader`)와 표준 재질 비교. 1,829개 샘플 픽셀 변경, RGB 누적차 3770.412. 해당 셰이더의 `light()`, clearcoat와 홍채 시차는 엔진 전용 모델을 요구하지 않는다. | **커스텀 spatial 셰이더.** UE MSM_Eye BRDF와 물리적 동등성이 필요할 때만 별도 셰이딩 모델을 검토한다. |
| `M_Hair_2021_HairLightingModel` | 기존 이중 Kajiya–Kay 셰이더와 표준 재질 비교. 1,756 픽셀, 차 1083.139. Godot `material.cpp:1904`와 Forward Mobile의 `LIGHT_ANISOTROPY_USED`는 내장 anisotropy 경로도 확인한다. | **현재 이중 로브 셰이더**, 필요 시 내장 anisotropy. UE MSM_Hair Marschner 다중 산란과 같다는 뜻은 아니다. 동등성이 필수일 때 BRDF 확장 검토. |
| `Character_SubsurfaceProfile` | 기존 `ml_skin_sss.gdshader`의 `ml_mode=0` 커스텀 wrap/scatter와 `ml_mode=1` 표준 근사 비교. 1,394 픽셀, 차 251.679. `material.cpp:828,1942`에도 Godot 표준 skin SSS 생성 코드가 있다. | **모바일은 LUT/커스텀 light**, 엔진 표준 SSS는 별도 비교 대상. UE 프로파일 에셋식 화면공간 확산·아티스트 제어가 필수일 때 렌더러별 추가 기능 검토. |
| `SceneColor_Blur` | 캔버스 `hint_screen_texture`를 직접 읽는 경우와 `textureLod(..., 3)` 블러 비교. 1,053 픽셀, 차 133.996. `material.cpp:1054,1801`는 화면 텍스처 기반 재질 경로를 생성한다. | **스크린 텍스처 또는 공유 다운샘플 블러 패스.** GPU A/B는 복사 비용·멀티패스 공유 효율을 재지 않았다. 그런 최적화가 목표면 YEBIS/애드온 또는 포스트 패스에서 측정한다. |
| `Stencil_ID_Definitions` | 일반 재질 UV 기반 ID 마스크 경로와 표준 재질 비교. 1,829 픽셀, 차 1636.870. 이는 스텐실 자체가 아니라 현재 결정된 마스크 대안의 GPU 확인이다. | **SubViewport/UV/렌더 레이어 마스크.** RD 저수준 stencil attachment 지원과 게임 재질에서 UE CustomStencil ID를 쓰는 API는 다르다. 각 메시에서 공유 스텐실 버퍼를 직접 읽고 써야 할 때만 엔진/렌더러 훅을 검토한다. |
| `Character_Rim_Suite` | `M_CharacterParent_2023`의 `ml_rim_strength=0`과 `2.5` 비교. 476 픽셀, 차 72.084. 기존 `light()` Fresnel 림이 실제 이미지에 영향을 줬다. | **커스텀 light() 림.** 고정 마스크는 UV/버텍스 컬러에 베이크한다. Godot에 UE `PreSkinnedPosition` 전용 내장값은 없으므로, 스키닝 전 좌표가 런타임 필수이고 메시 채널로 저장할 수 없는 경우에만 엔진 varying을 검토한다. |
| `DitherTemporalAA_Core` | 기존 `ml_derez_holo.gdshader`에서 `ml_wipe_height=-0.4`와 `0.55` 비교. 1,557 픽셀, 차 5188.194. Discard/에지 이동 효과를 캡처했다. | **Alpha Scissor/공간 노이즈·디더 셰이더.** 이력 버퍼 기반 TAA 커버리지 디더와 다르며, 시간 이력 안정성이 제품 요구라면 렌더러 기능이 필요하다. |
| `MF_FPMeshCameraOffset` | 기존 `VRM4U_MToon`의 `ml_fov_z_flatten=0`과 `0.4` 비교. 22개 샘플 픽셀, 차 12.104. `POSITION` 재계산 경로의 미세한 투영 차이를 감지했다. | **뷰공간/투영 위치 변형.** 변화량이 작으므로 이는 변형 경로가 렌더됐다는 근거일 뿐 카메라 클리핑 해결 품질 근거는 아니다. 실제 FOV/메시/카메라 범위에서 별도 시각 검토가 필요하다. |
| `F_MED_TheHerald` | `COLOR`를 읽는 spatial 셰이더에서 기본 메시와 반구별 버텍스 컬러를 넣은 메시 비교. 1,829 픽셀, 차 3087.624. | **메시 채널에 바인드포즈 마스크/구형 법선을 베이크.** Godot에는 UE `PreSkinnedNormal/Pos` 같은 전용 built-in이 없다. 카탈로그는 UE `.uasset` 함수명 수준이므로 자산 변환 후 실제 메시 채널 및 스키닝 결과는 확인해야 한다. 런타임 프리스킨 값이 꼭 필요하고 베이크가 불가능하면 엔진 입력 추가를 검토한다. |

## GPU 실행 및 산출물

아래 격리 데스크톱 CLI를 지정된 해상도·타임아웃으로 실행했다. 로그에는 Vulkan 1.4, NVIDIA GeForce RTX 4070 Laptop GPU, Forward Mobile이 기록됐다. 각 ID는 `results/probes/<ID>_a.png`와 `_b.png` 프레임을 남긴다. 검증 결과 JSON은 실행 시 `results/engine_candidates.json`에 쓰고, 추적 보존본은 `docs/material_lab/engine_candidates.json`이다.

```powershell
python -B -X utf8 tools/run_gpu.py tests/engine_gpu.gd --resolution 480x270 --timeout 90
```

실행 결과: 9개 모두 `gpu_pass`, `ENGINE_GPU_OK 9`, exit code 0. 비교는 2픽셀 간격 표본에서 RGB 차가 0.035를 넘은 픽셀 수와 전체 누적차를 계산한다. 한 항목당 단일 장면/파라미터 A/B이므로 카메라·재질 아티스트 검수, UE 원본과 동등성, 성능/비용, 실제 모바일 GPU 호환성까지 입증하지 않는다. 특히 스텐실 항목은 스텐실 구현이 아닌 명시한 마스크 대안만 확인했다.

엔진 소스: `D:\Github\godot-engine\scene\resources\material.cpp` (표준 재질 SSS, anisotropy 및 screen texture 생성), `D:\Github\godot-engine\servers\rendering\renderer_rd\shaders\forward_mobile\scene_forward_mobile.glsl`, `D:\Github\godot-engine\servers\rendering\renderer_rd\shaders\scene_forward_lights_inc.glsl` (anisotropy 렌더 경로). 저수준 렌더 디바이스의 기능 존재는 spatial 재질의 공개 API 가용성이나 모든 기기 지원을 뜻하지 않는다.
