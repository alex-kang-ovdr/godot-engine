# Godot-Refactoring-YEBIS: YEBIS 스타일 고품질 광학 포스트프로세싱 확장 리서치 및 설계

- 작성일: 2026-12-14
- 문서 버전: **v3** (Addon 단독 구현성 감사 및 엔진 변경 리스크 Zone A/B/C 분리 · UE 5.5~5.7+ / Unity 6.x / `Forge-Refactoring` G04 반영)
- 브랜치 / 워크트리: `Godot-Refactoring-YEBIS` (`D:/Github/GoDotProjects-worktrees/Godot-Refactoring-YEBIS`)
- 기준 엔진: `D:/Github/godot-engine` `Godot-Refactoring` (`2f72c8ee57`, Godot 4.7.2-stable 기반)
- 대상 저장소: `godot-engine` 포크 내 PlayForge 확장 (`playforge/yebis/`)

---

## §1. 개요 및 기준 환경

### 1.1 목적과 배경
Silicon Studio의 **YEBIS(YEBIS 3 / YEBIS 4)**는 물리 기반 카메라·렌즈 광학 시뮬레이션에 특화된 AAA 포스트프로세싱 미들웨어다. 한편, 최신 상용 엔진 표준인 **Unreal Engine 5.5~5.7+** 및 **Unity 6 (6.0~6.3 → 6.7 LTS)**는 단순 이펙트 품질을 넘어 **Render Graph 기반 자원/서브패스 관리**, **Local Exposure**, **2D Strip / 3D LUT 사전 베이크**, **Temporal Upscaler(TSR/STP/FSR2/DLSS) 전후 실행 경계**, **모바일 On-Tile Uber 패스**, **Alpha-Preserving 포스트프로세싱**까지 파이프라인 계약을 정형화하고 있다.

본 v3 문서는 Godot 4.7.2(`Godot-Refactoring`)의 **데스크탑(`Forward+`) · 모바일(`Forward Mobile`) · 저사양/웹(`Compatibility GLES3`)** 소스와 공개 Addon API(`RenderSceneBuffersRD::_bind_methods`)를 직접 대조한 결과, UE 5.5~5.7+ / Unity 6.x 최신 기준·로드맵, 그리고 내부 [`04_Compositor_Render_Passes.md`](../../GoDotProjects-worktrees/Forge-Refactoring/docs/forge-refactoring/plans/04_Compositor_Render_Passes.md) (G04) 계약을 통합 검토하여 **`PlayForgeYebis`의 Zone A(순수 Addon) / Zone B(경량 선택 패치) / Zone C(고리스크 제외) 경계와 Phase 0~4 구현 로드맵**을 확정한다.

### 1.2 핵심 설계 원칙 (확장 우선 · 엔진 최소 침습)
1. **확장 우선(Extension-First)**: Phase 0~3 전 구간은 Godot 4.7.2의 `Compositor` / `CompositorEffect` + `RenderingDevice` GLSL 셰이더 + GDScript/GDExtension 애드온(`addons/playforge_yebis/`)으로 구현한다. (`[엔진 수정] 0건`, `[엔진 추가] 0건`)
2. **플랫폼/렌더러 자동 스케일링**: 하나의 `YebisProfile` 리소스가 실행 중인 백엔드(`Forward+`, `Forward Mobile`, `Compatibility GLES3`)를 자동 판별해 **Compute(Desktop) ↔ Raster Uber(Mobile) ↔ CanvasLayer Shader(GLES3)** 파이프라인으로 투명하게 스케일링한다.
3. **고도 기본 기능 재사용**: Godot 4.7.2에 이미 내장된 `AgX`/`ACES` 톤매핑, `FXAA`/`SMAA`, `FSR2`/`MetalFX`, `glow_map` 마스크 등은 불필요하게 재구현하지 않고 조합·보완한다.
4. **Render-Graph-Lite & G04 계약 준수**: `YebisPassGraph` + `YebisResourcePool`로 패스 입출력·리사이즈·카메라 컷 히스토리 리셋·비활성 오버헤드를 선언적으로 관리하여 G04 게이트 기준과 정합한다.
5. **최소 엔진 패치 승격 게이트(Zone B · Phase 4 선택)**: 실측 결과 공개 `CompositorEffect` API만으로 해결할 수 없는 병목·시각 결함(예: FSR2/SMAA 이후 필름 그레인·왜곡을 위한 `POST_TONEMAP` 훅, `RenderSceneBuffersRD` getter 2줄, FSR2 카메라 컷 리셋)이 입증된 지점만 Zone B 최소 패치로 분리하고, 고리스크 코어 개조(Zone C)는 영구 제외한다.

---

## §2. Silicon Studio YEBIS 3 / YEBIS 4 핵심 기능 체계 분석

YEBIS의 시각적 차별성은 개별 필터의 나열이 아니라 **선형 HDR 공간에서의 일관된 물리 광학 4대 기둥**에서 나온다.

### 2.1 4대 광학 기둥

| 기둥 | YEBIS 핵심 기능 | 물리/광학 원리 및 특징 | Godot 4 기본 기능 대비 차별점 |
| --- | --- | --- | --- |
| **1. HDR Optical Glare & Lens Flare** | - 에너지 보존 Bloom<br>- **Star Streak** (다방향 회절 광선)<br>- **Ghost / Halo** (렌즈 내면 반사)<br>- **Anamorphic Flare** (수평 시네마틱 스트릭)<br>- **Wave-Optics Diffraction** (YEBIS 4 조리개 회절)<br>- Lens Dirt/Dust Mask + 오클루전 대응 | 조리개 날 수(`N`)에 따라 `2N`(홀수) 또는 `N`(짝수) 갈래의 회절 스파이크가 생성되며, 광학계 렌즈 요소의 굴절률·곡률에 따른 색분리 Ghost/Halo가 화면 중심 대칭 투영으로 발생 | Godot `Glow`는 7단 가우시안 블러 + 단순 `glow_map` 곱셈만 지원. Star Streak, Ghost/Halo, Anamorphic, 회절 패턴, Karis Fireflies 억제 없음 |
| **2. Physically-Based Bokeh DoF** | - 물리 렌즈 CoC (`f`, `F-stop`, 센서 폭, 초점거리)<br>- **임의 다각형 N-blade 조리개**<br>- **Onion Ring** (YEBIS 4 비구면 렌즈 연마 링)<br>- **Cat's Eye / Mechanical Vignetting** (화면 가장자리 구경식)<br>- **축상 색수차(Longitudinal CA)**<br>- 전경/배경 분리 및 할로 억제 | 화면 주변부로 갈수록 보케 디스크가 렌즈 경통에 가려 타원/고양이눈 형태로 잘리며, 전경(Near) 아웃포커싱이 배경(Far) 위로 번지되 초점면 누출(bleeding)을 타일 최대/최소 CoC로 차단 | Godot `BokehDOF`는 Box / Hexagonal / Circular 3종 고정. N-blade 커스텀, Cat's Eye, Onion Ring, Longitudinal CA, 정밀 전경/배경 할로 방지 부재 |
| **3. HDR Auto Exposure, Tone Mapping & Color Grading** | - **로그 휘도 히스토그램(Log Luminance Histogram)** 측광<br>- 상/하위 이상치(%) 클리핑<br>- 중앙중점(Center-weighted) / 스팟 측광<br>- **명→암 / 암→명 비대칭 적응 속도**<br>- Filmic / ACES / AgX / Neutral 톤매핑<br>- 3D LUT + Lift/Gamma/Gain + 색온도(Kelvin) | 인간 시각/카메라 측광계처럼 극단적 소면적 태양·스파크 하이라이트에 노출이 급격히 어두워지지 않도록 히스토그램 백분위수 기반으로 평균 휘도를 산출 | Godot `Luminance`는 단순 선형 `max(R,G,B)` 산술 평균(`luminance_reduce.glsl:47`)과 단일 `adjust_speed`만 사용 → 고휘도 점광원에 노출 펌핑(pumping) 발생 |
| **4. Motion Blur & Optical Lens Aberrations** | - **Per-Object + Camera Velocity** 모션 블러<br>- Tile-Max / Neighbor-Max 속도장 확장<br>- **횡상/방사형 색수차(Lateral/Radial CA)**<br>- **광학 비네팅($\cos^4\theta$)**<br>- 배럴/핀쿠션 왜곡<br>- **Halation(적색 할레이션)** + 필름 그레인<br>- DLSS/FSR 등 업스케일러 파이프라인 연동 | 고속 이동 오브젝트의 실루엣 경계가 번지도록 타일별 지배 속도(Dominant Velocity)를 전파하고, 렌즈 굴절률 분산과 필름 감광층 난반사(Halation)를 재현 | Godot 4.7.2는 **모션 블러 내장 기능 전무**. 방사형 색수차, 렌즈 왜곡, 물리 비네팅, 필름 그레인, 할레이션 내장 기능 전무 |

### 2.2 YEBIS 3 → YEBIS 4 진화 및 플랫폼 스케일링 철학
- **YEBIS 3 → YEBIS 4**: 레거시 플랫폼 의존 구조를 전면 재설계하여 최신 GPU(Compute / Tile 친화 파이프라인) 효율을 극대화하고, Wave-Optics 기반 회절·Onion Ring·업스케일러(DLSS 등) 중간 파이프라인 연동을 표준화했다.
- **데스크탑 vs 모바일 스케일링**:
  - **데스크탑 / 콘솔**: 풀 물리 파동광학 회절, 다중 Ghost/Halo 요소, 정밀 N-blade + Cat's Eye 보케, Per-Object Tile-Max 모션 블러, 3D LUT + 할레이션.
  - **모바일**: 고비용 파동광학/다중 샘플 물리 시뮬레이션을 경량 근사 패스(1/4 해상도 Dual-Filter Bloom + Anamorphic Streak + Depth Camera Motion Blur + 단일 패스 Final Composite)로 대체해 30/60 FPS 열·대역폭 예산을 지키면서 **"YEBIS 특유의 색감·광학 공기감(Warmth, Glare, Lens Look)"**을 유지한다.

---

## §3. Unreal Engine 5.5~5.7+ & Unity 6.x 최신 기준 및 로드맵 분석

Godot 4.7.2 기준 설계를 상용 엔진 최상위 표준과 대조하기 위해, **Unreal Engine 5.5~5.7+** 및 **Unity 6 (6.0~6.3 → 6.7 LTS)**의 현재 아키텍처와 공식 로드맵을 데스크탑/모바일로 구분해 분석했다.

### 3.1 Unreal Engine 5.5 ~ 5.7+ (Desktop SM6/TSR/Lumen vs Mobile Vulkan/Metal) & 로드맵
- **Desktop 표준 기능**:
  - **Auto Exposure & Local Exposure**: 히스토그램 기반 EV100 측광(Metering Mask, Speed Up/Down 분리) + **Local Exposure (Bilateral Grid)**로 고대비 씬의 암부·명부 디테일을 동시 보존한다. 특히 UE 5.6에서 Convolution Bloom과 Local Exposure 조합 시 발생하던 `PostProcessBloomSetup.cpp` 크래시가 수정되어 실무 조합 안정성이 확립되었다.
  - **Bloom & Glare**: 6-level Gaussian Bloom과 **FFT Convolution Bloom**(임의 PSF 커널 기반 물리 글레어), Image-based Lens Flares.
  - **Cinematic Diaphragm DoF**: Blade Count, **Anamorphic Squeeze**(타원형 아나모픽 보케), Sensor Width/F-stop, TSR 연동 시간적 노이즈 억제.
  - **Color Grading & ACES 2.0 / OCIO 로드맵**: `CombineLUTs` 패스가 White Balance / Color Wheels / Tone Curve / `.cube` LUT를 **32³ 3D LUT에 사전 베이크**해 최종 패스에서 1-tap 적용한다. UE 5.5~5.7 로드맵은 기존 ACES 1.x 근사에서 **OpenColorIO(OCIO) + ACES 2.0(CIECAM16 기반 출력 변환 및 색조 균일성 개선)**으로 전환하는 방향이다.
  - **Post Process Volume & 주입점**: `Priority`·`Blend Radius`·`Unbound` 기반 공간 블렌딩 및 `Before Translucency`, `Before Tonemapping`, `After Tonemapping`, `Replacing Tonemapper` 다중 주입점 제공.
- **Mobile 경로 & 로드맵**:
  - Mobile Deferred/Forward(Vulkan/Metal TBDR)에서 경량 Quarter-res Bloom, 간소화 Circle/Gaussian DoF, Mobile HDR + ACES Tonemap을 수행하며, UE 5.5~5.7은 Nanite/Lumen 모바일 확장에 맞춰 저대역폭 모바일 포스트 패스의 데스크탑 패리티 격차를 좁히는 중이다.

### 3.2 Unity 6 (6.0 ~ 6.3 → 6.7 LTS) URP / HDRP & 로드맵
- **파이프라인 통합 로드맵**:
  - **URP 중심 단일화**: Unity 6는 모바일~XR~하이엔드 PC/콘솔까지 **URP**를 단일 주력 파이프라인으로 통합 중이다. Built-in Render Pipeline은 **6.5부터 Deprecation이 시작되어 6.7 LTS에서 지원 종료**되며, HDRP는 하이엔드 유지보수·특수 플랫폼 중심으로 전환되었다.
- **Render Graph + Native RenderPass (6.0 → 6.1~6.3)**:
  - URP 17+에 도입된 **Render Graph**가 중간 렌더 타겟 수명·메모리 배리어·앨리어싱을 자동 관리하고, 모바일 TBDR에서는 여러 패스를 **Native RenderPass 서브패스로 자동 병합(On-Tile Post-Processing)**하여 DRAM 대역폭과 발열을 절감한다. 6.2~6.3에서는 `AddBlitPass` 유틸과 Compatibility Mode compiler flag 분리(`URP_COMPATIBILITY_MODE`)로 오버헤드를 더 줄였다.
- **URP Uber Shader + 2D Strip LUT + Alpha-Preserving + STP**:
  - **Uber Post Pass**: Bloom 합성 + Lens Distortion + Chromatic Aberration + Vignette + Color Grading(**`1024×32` 2D Strip LUT** 사전 베이크) + Tonemap + Film Grain + Dithering을 **단일 풀스크린 패스**로 병합.
  - **Alpha-Preserving Post-Processing (URP 17+)**: 포스트프로세싱 후에도 알파 채널을 1로 덮어쓰지 않고 보존해 3D UI·PiP·캐릭터 프리뷰 합성을 지원.
  - **STP (Spatial-Temporal Post-Processing)**: 크로스플랫폼(Compute 지원 모바일 포함) 시공간 업스케일러를 파이프라인에 기본 통합.
  - **HDRP Physical Camera (Desktop 참조)**: Blade Count, Curvature, **Barrel Clipping(Cat's Eye)**, Anamorphism, Spectral CA LUT, Panini Projection, `Volume`/`VolumeProfile` 블렌딩.

### 3.3 5대 기준 비교 매트릭스 (Desktop vs Mobile 분리)

| 비교 항목 | YEBIS 3 / 4 | Unreal 5.5~5.7+ | Unity 6 (HDRP / URP) | Godot 4.7.2 내장 | **`PlayForgeYebis` 목표 (v2)** |
| --- | --- | --- | --- | --- | --- |
| **Glare / Bloom / Flare** | Star Streak + Ghost/Halo + Anamorphic + Wave Diffraction | Gaussian + **FFT Convolution Bloom** + Image Flare | Dual-Filter Bloom + Flare (HDRP/SRP) | 7단 Gaussian Glow + `glow_map` | **Dual-Filter + Star Streak + Ghost + Anamorphic** (Phase 4 Ultra: PSF/FFT 옵션) |
| **Local Exposure** | 톤 압축 보조 | **Bilateral Grid Local Exposure** (5.6 안정화) | 수동/커스텀 패스 | **없음** | **Desktop Bilateral Grid / Mobile 2-level 경량** (v2 추가) |
| **Auto Exposure** | 로그 히스토그램 + 이상치 절사 + 명암 분리 | **Histogram EV100 + Metering Mask** | Histogram (HDRP) / Fixed·Curve (URP) | 단순 선형 `max(R,G,B)` 산술 평균 | **Desktop 64-bin 히스토그램 / Mobile 1/8 Log-Avg** + 명암 분리 적응 |
| **Bokeh DoF** | N-blade + Onion Ring + Cat's Eye + Long. CA | **Diaphragm N-blade + Anamorphic Squeeze** | Physical Camera (**Curvature·Barrel Clipping·Squeeze**) | Box / Hex / Circular 3종 고정 | **N-blade + Curvature + Squeeze + Cat's Eye + Onion Ring + Tile-Max 전경 분리** |
| **Motion Blur** | Per-Object + Camera Tile-Max | Per-Object Velocity + Tile-Max | Camera + Per-Object (URP/HDRP) | **내장 없음** (속도 버퍼만 존재) | **Desktop JFA Per-Object / Mobile Depth Camera Reprojection** |
| **Color Grading / LUT** | 3D LUT + Color Balance | `CombineLUTs` (**32³ 3D LUT 베이크**) | **`1024×32` 2D Strip LUT** (URP) / 3D LUT | 1D/3D LUT 정적 로드 | **파라미터 통합 사전 베이크 (`32³` Desktop / `1024×32` Mobile)** + `.cube` |
| **Tone Mapping** | Filmic / ACES / AgX | ACES 1.3 → **ACES 2.0(CIECAM16) / OCIO** | ACES / Neutral / Custom | **AgX / ACES / Filmic** 내장 | 엔진 `AgX`/`ACES` 재사용 + **ACES 2.0 근사·YEBIS Filmic** 마스터링 선택 |
| **Mobile TBDR 최적화** | 경량 근사 프로파일 | Mobile HDR 저대역폭 패스 | **Render Graph Subpass + Uber Pass** | Raster Glow/DoF, 단 `CompositorEffect` 시 서브패스 해제 | **피라미드 공유 + 단일 `CompositorEffect` + Raster Uber Final Pass** |
| **Alpha-Preserving** | 알파 보존 합성 옵션 | 제한적(SceneCapture 등) | **URP 17+ 공식 지원** | 투명 배경 시 DoF 강제 비활성 | **Composite 패스 알파 보존 옵션** (Phase 3~4) |
| **Upscaler 전후 순서** | DLSS 연동 파이프라인 | TSR 이전(DoF/MB/Bloom) ↔ 이후(Grain/CA) | **STP/DLSS** 연동 | FSR2/MetalFX 이후 후처리 훅 부재 | **Pre-Upscale 광학 ↔ Post-Tonemap(Phase 4 훅 후보) 분리 설계** |
| **Volume 공간 블렌딩** | 카메라/존 전환 | `PostProcessVolume` (Priority/Radius) | `Volume` / `VolumeProfile` | `Environment` 단일 전역 (보간 없음) | **`YebisVolume3D`** (Priority · Blend Distance · Unbound) |
| **리소스 그래프·수명** | 내부 프레임워크 | **RDG (Render Dependency Graph)** | **Render Graph** | 수동 RID 관리 (`CompositorEffect`) | **`YebisPassGraph` + `YebisResourcePool`** (G04 계약 정합) |

---

## §4. Godot 4.7.2 내장 포스트프로세싱 & `CompositorEffect` 소스 대조 분석 (데스크탑 vs 모바일 vs 호환성)

실제 `D:/Github/godot-engine` (`Godot-Refactoring`, `2f72c8ee57`) C++/GLSL 소스를 직접 검증한 결과, 데스크탑과 모바일 간에는 단순 성능 차이를 넘어 **아키텍처 수준의 제약 차이 5가지**가 존재한다.

### 4.1 3개 렌더러 구조 비교표

| 구분 | Desktop — **Forward+** (`forward_clustered`) | Mobile — **Forward Mobile** (`forward_mobile`) | Low-end / Web — **Compatibility** (`drivers/gles3`) |
| --- | --- | --- | --- |
| **그래픽 API** | Vulkan / D3D12 / Metal (`RenderingDevice`) | Vulkan / Metal (`RenderingDevice`, TBDR) | OpenGL 3.3 / OpenGL ES 3.0 / WebGL 2.0 |
| **메인 컬러 버퍼 Storage 쓰기** | **가능** (`can_be_storage = true`, `TEXTURE_USAGE_STORAGE_BIT` 포함) | **불가** (`_render_buffers_can_be_storage() == false`) | 미해당 (`CompositorEffect` 미지원) |
| **기본 컬러 포맷 / HDR 범위** | `RGBA16F` (`R16G16B16A16_SFLOAT`) 풀 HDR | 기본 UNORM + `luminance_multiplier = 2.0` (`[0, 2]` 클램핑), `use_hdr_2d = true` 시 HDR | sRGB 8-bit LDR (또는 제한적 HDR) |
| **`CompositorEffect` 콜백** | 5종 전부 (`PRE_OPAQUE`, `POST_OPAQUE`, `POST_SKY`, `PRE_TRANSPARENT`, `POST_TRANSPARENT`) | **3종만** (`PRE_OPAQUE`, `PRE_TRANSPARENT`, `POST_TRANSPARENT`). `POST_OPAQUE` 경고, `POST_SKY` 미호출 | **미지원** (전면 무시됨) |
| **TBDR 서브패스 최적화 영향** | 해당 없음 (Clustered Forward) | `PRE_TRANSPARENT` 또는 `POST_TRANSPARENT` 활성 시 `using_subpass_post_process = false` 강제 | 해당 없음 |
| **모션 벡터 (`R16G16_SFLOAT`)** | `needs_motion_vectors = true` 시 Per-Object + Camera 자동 생성 | `ce_needs_motion_vectors` **미연결** (생성 안 됨) | 미지원 |
| **MSAA 깊이 리졸브 (`access_resolved_depth`)** | 지원 (`R32_SFLOAT` 리졸브) | **미지원** (경고 출력: `render_forward_mobile.cpp:905-908`) | 미지원 |
| **내장 Post-Processing** | Compute Glow, Compute Bokeh DoF, Compute Luminance, Tonemap(AgX/ACES/Filmic), 1D/3D LUT, FXAA/SMAA, FSR2/MetalFX | Raster Glow(Mip Down/Up), Raster Bokeh DoF, Raster Luminance, Tonemap Mobile, 1D LUT, FXAA/SMAA | Glow, Tonemap + 1D LUT, SSAO만 (`post_effects.h`, `post.glsl`). **DoF·Auto Exposure 없음** |

### 4.2 소스 코드 직접 검증으로 확인한 5대 핵심 제약

1. **Mobile `can_be_storage == false` → Compute `imageStore` 메인 버퍼 쓰기 불가**
   - 근거: [`render_forward_mobile.cpp:464-467`](../servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp#L464-L467)에서 `RenderForwardMobile::_render_buffers_can_be_storage()`가 항상 `false`를 반환하고, [`render_scene_buffers_rd.cpp:795-808`](../servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp#L795-L808)에서 `p_storage == false`일 때 `RD::TEXTURE_USAGE_STORAGE_BIT`를 부여하지 않는다.
   - 결과: 데스크탑용 `imageStore` 셰이더는 모바일 메인 버퍼에서 실패하므로, 모바일은 [`bokeh_dof.cpp:53-62`](../servers/rendering/renderer_rd/effects/bokeh_dof.cpp#L53-L62)와 동일하게 **프래그먼트 셰이더 + Framebuffer(`draw_list_begin` / Fullscreen Triangle) 경로**를 사용해야 한다.

2. **Mobile `needs_motion_vectors` 미연결 → Per-Object 모션 블러 불가**
   - 근거: Forward+([`render_forward_clustered.cpp:1729, 1810-1811`](../servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp#L1729))는 `ce_needs_motion_vectors`를 확인하지만, Forward Mobile([`render_forward_mobile.cpp:859-863`](../servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp#L859-L863))은 `render_target_get_override_velocity`만 확인하고 `ce_needs_motion_vectors`를 참조하지 않는다.
   - 결과: 모바일 순수 확장에서는 **Depth Buffer + `prev_view_proj * inv_view_proj` 행렬 재투영 기반 Camera-Only 모션 블러로 자동 폴백**한다.

3. **Compositor 콜백 순서 제약 및 `POST_TONEMAP` 부재**
   - 근거: [`scene/resources/compositor.h:43-50`](../scene/resources/compositor.h#L43-L50)에는 5종 콜백만 존재하며, Forward+([`render_forward_clustered.cpp:2458-2550`](../servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp#L2458-L2550))와 Mobile([`render_forward_mobile.cpp:1381-1387`](../servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp#L1381-L1387)) 모두 `POST_TRANSPARENT` 이후 `_render_buffers_post_process_and_tonemap()`을 호출한다.
   - 또한 Mobile에서 `POST_TRANSPARENT` 효과가 존재하면 `using_subpass_post_process = false`가 강제되므로([`render_forward_mobile.cpp:901-903`](../servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp#L901-L903)), **단일 `YebisCompositorEffect` 내부에서 최소 패스로 통합**해야 한다.

4. **Mobile `luminance_multiplier = 2.0` UNORM 스케일링 주의**
   - 근거: [`render_scene_buffers_rd.cpp:861-865`](../servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp#L861-L865)에서 `(force_hdr || can_be_storage) ? 1.0 : 2.0` 반환. `use_hdr_2d = true` 미사용 시 `> 2.0` HDR 하이라이트가 포화되므로 역보정 및 프로젝트 가이드가 필수다.

5. **Godot 4.7.2 공개 Addon API 실측 범위 (`RenderSceneBuffersRD` · 실행 순서 · 3D LUT 연동)**
   - **노출 API**: [`render_scene_buffers_rd.cpp:51-83`](../servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp#L51-L83)의 `RenderSceneBuffersRD::_bind_methods()` 확인 결과 `create_texture`, `get_color_layer`, `get_depth_layer`, `get_velocity_layer`, `get_internal_size`, `get_target_size`, `get_scaling_3d_mode`, `get_msaa_3d`, `get_use_taa` 등이 GDScript/GDExtension Addon에 완전 노출되어 있다. 반면 `get_luminance_multiplier()`와 `can_be_storage`는 미노출이므로, Addon에서는 `rd.texture_get_format(color_image)`의 포맷/usage 비트로 우회 판별한다.
   - **프레임 실행 순서**: [`render_forward_clustered.cpp:2458-2550`](../servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp#L2458-L2550) 기준 `POST_TRANSPARENT`(L2458) → `FSR2 / MetalFX Temporal / TAA`(L2461-2543, L2493 `reset_accumulation = false` FIXME 존재) → `_render_buffers_post_process_and_tonemap()`(L2550) 순으로 실행된다.
   - **네이티브 3D LUT 연동**: `Environment.adjustment_color_correction`은 `ImageTexture3D`를 네이티브로 지원하므로, `YebisColorLutBaker`가 베이크한 `32³` 3D LUT를 엔진 `ToneMapper`에 직접 주입하면 **FSR2/TAA/SMAA 이후 단계에서도 추가 패스 0개·엔진 수정 0건**으로 색보정을 적용할 수 있다.

6. **Godot 4.7.2 내장 기능 재사용 가능 영역 vs YEBIS 갭(Gap)**
   - **재사용 가치 높음**: `Environment.TONE_MAPPER_AGX`(`tonemap_agx_white = 16.29`, `tonemap_agx_contrast = 1.25`, [`environment.h:119-120`](../scene/resources/environment.h#L119-L120)), `ACES`/`FILMIC`, 8/10-bit Debanding([`tonemap_mobile.glsl:824-829`](../servers/rendering/renderer_rd/shaders/effects/tonemap_mobile.glsl#L824-L829)), FXAA/SMAA, FSR2/MetalFX, `CameraAttributesPhysical`.
   - **신규 구현 필요 갭**: Star Streak / Ghost / Anamorphic / Karis Anti-Firefly / Local Exposure / 64-bin 히스토그램 AE / N-blade·Squeeze·Curvature·Cat's Eye·Onion Ring Bokeh / Motion Blur / Radial CA·Distortion·Physical Vignette·Halation·Grain / `32³` & `1024×32` LUT 베이크 / `YebisVolume3D`.

---

## §5. 기존 널리 사용되는 Godot 4 오픈소스 기능 확장 생태계 조사

| 분류 | 프로젝트 / 작성자 | 라이선스 / 구현 방식 | Desktop (`Forward+`) | Mobile (`Forward Mobile`) | Compat (`GLES3`) | 장점 및 참고 포인트 | 한계 (YEBIS 관점) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Motion Blur** | `sphynx-owner/JFA_driven_motion_blur_addon` | MIT / `CompositorEffect` (Compute, Guertin + JFA) | **O** | **X** | **X** | JFA 타일 속도 확장·경계 처리 품질 우수 | 모바일 미지원, 단일 기능 전용 |
| **Motion Blur** | `darkalardev/Godot-4.6-Motion-Blur` | Open Source / `CompositorEffect` (Compute) | **O** | **X** | **X** | 카메라+스카이+오브젝트 속도 통합 처리 | 모바일/GLES3 대응 없음 |
| **Lens Flare** | `gtibo/Godot-4-lens-flare-post-process` / ARez | MIT / `CompositorEffect` + `DirectionalLight3D` | **O** | 조건부 | **X** | 에디터 뷰포트 즉시 동작, Ghost/God Ray | 전 화면 HDR Emissive Glare/Streak 부족 |
| **Compositor 레퍼런스** | `BastiaanOlij/RERadialSunRays` / `godot-demo-projects` / `hafunui` | MIT / `CompositorEffect` 표준 예제 | **O** | 조건부 | **X** | 정석 `RenderSceneBuffersRD`·`UniformSetCacheRD` 패턴 | 단일 샘플 목적 |
| **Compositor 래퍼** | `sphynx-owner/Easy-Compositor-Addon` / `PPMagic` / `HotSpudLab/godot-post-effect-stack` | MIT / `CompositorEffect` 스택 | **O** | 제한적 | **X** | 다중 이펙트 스택 연결 구조 참고 | 물리 광학·Local Exposure·LUT 베이크 부재 |
| **Look / 볼륨 UX** | `youssof20/filtr` | MIT / Look 스택 + 에디터 독 + `FiltrZone` | **O** | **O** | **O** | 에디터 프리뷰 독 + 3D 볼륨 블렌딩 UX 우수 | sRGB/Canvas 공간 기반 (선형 HDR 불가) |
| **색보정 / 화면효과** | `ArseniyMirniy/Godot-4-Color-Correction-and-Screen-Effects` | Open Source / Screen Shader | **O** | **O** | **O** | 할레이션·비네팅·색수차·색온도 GLES3 호환 | `SCREEN_TEXTURE` 기반이라 Depth/HDR 한계 |
| **간편 노드 이펙트** | `KorinDev/Godot-Post-Process-Plugin` | MIT / `CanvasLayer` ColorRect | **O** | **O** | **O** | 간편 드래그앤드롭, GLES3 호환 | UI 포함 블러/왜곡 위험, 비HDR |

**종합 결론**: 개별 기능 오픈소스는 존재하나 **(1) 선형 HDR 통합 파이프라인 + (2) Desktop Compute / Mobile Raster Uber / GLES3 Fallback 3-Tier 자동 스케일링 + (3) UE/Unity 6 수준의 LUT 베이크·Local Exposure·리소스 수명 그래프**를 갖춘 확장은 부재하다.

---

## §6. UE 5.5~5.7+ · Unity 6 · `Forge-Refactoring` G04 기준 계획 검토 및 v1 → v2 보강 6대 사항

초안(v1) 계획을 Unreal Engine 5.5~5.7+, Unity 6.x URP/HDRP, 그리고 내부 `Forge-Refactoring` G04([`04_Compositor_Render_Passes.md`](../../GoDotProjects-worktrees/Forge-Refactoring/docs/forge-refactoring/plans/04_Compositor_Render_Passes.md)) 완료 기준에 비춰 검토한 결과, 아래 **6가지 핵심 보강 사항**을 아키텍처와 로드맵에 편입한다.

1. **Local Exposure(국소 노출 보정) 추가 (UE 5.6+ 표준)**
   - 전역 히스토그램 AE만으로는 실내/실외 경계나 역광 씬의 암부·명부 디테일이 동시에 뭉개진다.
   - **Desktop**: Compute 기반 경량 Bilateral Grid Local Exposure(1/4 해상도 휘도 그리드).
   - **Mobile**: 2-level 다운샘플 로그 휘도 대비 보정(대역폭 최소화).
2. **Color Grading LUT 통합 사전 베이크 파이프라인 (UE `CombineLUTs` + Unity 6 `1024×32` 2D Strip LUT 표준) + ACES 2.0**
   - White Balance(색온도/틴트), Lift/Gamma/Gain, Shadows/Midtones/Highlights, Split Toning, Channel Mixer 및 외부 `.cube` 3D LUT를 **매 프레임 계산하지 않고 파라미터 변경 시에만 1회 베이크**한다.
   - **Desktop**: `32×32×32` `RGBA16F` **3D LUT** 1-tap 샘플링.
   - **Mobile / GLES3**: `1024×32` **2D Strip LUT** 1-tap 샘플링(3D 텍스처 캐시 미스·대역폭 절감).
   - 톤매퍼 목록에 Godot 기본 `AgX`/`ACES`/`Filmic` 외에 **ACES 2.0(CIECAM16 근사)** 옵션을 추가한다.
3. **Anamorphic Bokeh Squeeze · Blade Curvature · Alpha-Preserving 모드 추가 (UE Diaphragm DoF + Unity 6 URP 17+ 표준)**
   - 조리개 날 수 `N` 외에 **Blade Curvature**(원형↔다각형 연속 보간)와 **Anamorphic Squeeze**(수직 타원 보케)를 `YebisDofSettings`에 포함한다.
   - Unity 6 URP 17+처럼 Final Composite 패스에서 **Alpha-Preserving 모드**(`preserve_alpha`)를 지원해 3D 캐릭터 턴테이블/PiP/UI 오버레이 합성에 대응한다. (단, Godot 코어 [`renderer_scene_render_rd.cpp:498`](../servers/rendering/renderer_rd/renderer_scene_render_rd.cpp#L498)이 `transparent_bg`에서 내장 DoF를 끄는 것과 별개로, YEBIS DoF는 자체 `YebisCompositorEffect`에서 알파 보존 블렌딩 여부를 선택 가능하게 설계)
4. **Render-Graph-Lite & `Forge-Refactoring` G04 정합 (`YebisPassGraph` + `YebisResourcePool`)**
   - G04(§4~§9)의 `PassDescriptor`, `Resource allocator`, `Capture/debugger` 계약을 `playforge_yebis` 내부에 경량 구현한다:
     - `YebisPassDescriptor`: `pass_id`, `reads`, `writes`, `resolution_scale`, `history_policy` (`reset_on_camera_cut`), `capability` (`compute` / `raster` / `gles3`).
     - `YebisResourcePool`: `RenderSceneBuffersRD` 리사이즈, 뷰포트 1,000회 생성/삭제 시 stale RID 및 VRAM 누수 **0건**, 모든 효과 비활성 시 CPU 관리 비용 **p95 ≤ 0.2 ms** 목표 준수.
     - 카메라 컷·텔레포트 감지(`cam_transform` 급변 또는 명시적 `notify_camera_cut()`) 시 Auto Exposure 히스토리와 Motion Blur 이전 프레임 행렬을 즉시 리셋한다.
5. **Temporal Upscaler(FSR2 / MetalFX / TAA) 전후 실행 경계 명확화**
   - UE(TSR) 및 Unity 6(STP)의 파이프라인 순서에 맞춰 효과를 두 구간으로 명확히 구분한다:
     - **Pre-Upscale (내부 해상도, `POST_TRANSPARENT`)**: Motion Blur, Bokeh DoF, Histogram AE, Local Exposure, HDR Glare.
     - **Post-Upscale / Post-Tonemap (타겟 출력 해상도)**: Film Grain, Chromatic Aberration, Lens Distortion, Halation, Debanding.
   - 이유: FSR2/TAA 이전에 필름 그레인이나 렌즈 왜곡을 적용하면 시간적 재투영이 그레인을 뭉개거나 고스팅을 유발한다. 따라서 **YEBIS 마스터링 모드**(`Environment.tonemap_mode = LINEAR` + YEBIS Final Composite에서 톤매핑·LUT·그레인 일괄 처리)를 기본 확장 해법으로 채택하되, **FSR2/MetalFX 활성 프로젝트에서는 Phase 4 `POST_TONEMAP` 엔진 훅 승격 여부를 실측으로 판정**한다.
6. **Desktop Ultra 옵션 PSF / FFT Convolution Glare (UE 5.6+ 대응)**
   - Phase 1의 Karis Dual-Filter Bloom + Star Streak + Ghost로 대부분의 게임 룩을 저비용 달성한 뒤, Phase 4에서 Desktop Ultra/Virtual Production 용도로 커스텀 조리개 PSF 이미지 기반 Convolution Glare 옵션을 검토한다.

---

## §7. 데스크탑 vs 모바일 vs 저사양/웹(GLES3) 아키텍처 및 성능 예산 설계

### 7.1 3-Tier 품질 및 실행 백엔드 매트릭스 (v2)

| 기능 기둥 | Tier 1: **Desktop High/Ultra** (`Forward+` · RD Compute) | Tier 2: **Mobile Balanced** (`Forward Mobile` · RD Raster Uber) | Tier 3: **Compat Lite** (`GLES3` · CanvasLayer Overlay) |
| --- | --- | --- | --- |
| **패스 실행 방식** | Compute Shader (`imageLoad`/`imageStore`, Shared Memory 타일 최적화) | Fragment Raster (`draw_list` + Fullscreen Triangle, TBDR On-Tile Uber 병합) | 단일 `ColorRect` Screen Shader (엔진 내장 Glow + Tonemap 보조) |
| **타겟 버퍼 포맷** | `RGBA16F` 풀 해상도 + `R11G11B10F` 다운샘플 피라미드 | `R11G11B10F` 1/2~1/4 해상도 피라미드 공유 (`use_hdr_2d = true` 권장) | 8-bit sRGB `SCREEN_TEXTURE` |
| **1. HDR Glare / Flare** | Karis 13-tap Dual-Filter Bloom (6단) + **4/8-way Star Streak** + **Multi-Ghost/Halo** + **Anamorphic** + Lens Dirt *(Phase 4 Ultra: PSF Convolution)* | Karis Dual-Filter Bloom (4단, 1/2 시작) + **Anamorphic 2-pass** + 경량 **2-Ghost** + Lens Dirt | 엔진 내장 Glow 사용 + 오버레이 Halation 근사 |
| **2. Bokeh Depth of Field** | **Tile-Max CoC** + 전경/배경 분리 + **임의 N-blade / Curvature / Anamorphic Squeeze** + **Cat's Eye** + **Onion Ring** + **Longitudinal CA** | **1/2 해상도 Gather Bokeh** (12~16샘플, N-blade·Squeeze 근사) + 선택적 Cat's Eye | **비활성** (필요 시 단순 방사형 비네트 블러 옵션만) |
| **3. Exposure & Local Exposure** | **64-bin Shared-Memory 히스토그램** (상하위 5% 클리핑, 명/암 분리 적응) + **Bilateral Grid Local Exposure** | **1/8 해상도 Raster Log-Average/16-bin** + **2-level 경량 Local Exposure** | 고정 Exposure |
| **4. Color Grading & Tonemap** | **`32³` 3D LUT 사전 베이크** + `.cube` + AgX / ACES 1.3 / **ACES 2.0** / YEBIS Filmic | **`1024×32` 2D Strip LUT 사전 베이크** (Final Uber Pass 통합) | `1024×32` 2D Strip LUT 또는 셰이더 Lift/Gamma/Gain |
| **5. Motion Blur** | **Per-Object + Camera Velocity** (`R16G16_SFLOAT` + Tile-Max/Neighbor-Max JFA, 12~16샘플) | **Depth + Prev-ViewProj Camera Reprojection** (6~8샘플, Tile 패스 생략) | **비활성** |
| **6. Optical Lens & Alpha** | Final Pass 통합: Radial CA + Distortion + Physical Vignette + Halation + Temporal Film Grain + `preserve_alpha` | **Uber Final Pass 1회 통합**: Tonemap + 2D Strip LUT + Radial CA + Vignette + Film Grain + `preserve_alpha` | 단일 패스: Grading + Radial CA + Vignette + Grain |
| **GPU / CPU 예산 목표** | **GPU ≤ 2.2 ms** @ 1440p / 비활성 CPU 오버헤드 **p95 ≤ 0.2 ms** | **GPU ≤ 1.8 ms** @ 1080p / 비활성 CPU 오버헤드 **p95 ≤ 0.2 ms** | **GPU ≤ 0.8 ms** @ 720p |

### 7.2 모바일 TBDR 대역폭 절감 및 `POST_TONEMAP` 부재 대응 전략
- **다운샘플 피라미드 공유**: HDR Glare, Local Exposure, Histogram/Log-Avg AE가 **동일한 1/2 → 1/4 → 1/8 `R11G11B10F` 체인**을 공유한다.
- **Mobile Uber Final Pass**: Unity 6 URP와 동일하게 `Auto Exposure + Local Exposure + Bloom 합성 + Tonemap + 2D Strip LUT + CA + Vignette + Film Grain`을 단일 프래그먼트 패스로 결합한다.
- **`POST_TONEMAP` 부재 대응**: Phase 0~3에서는 `Environment.tonemap_mode = LINEAR`로 두고 YEBIS Final Composite에서 톤매핑과 렌즈 효과를 일괄 수행(UI 제외 3D 뷰포트만 적용)하거나, 엔진 기본 `AgX` 사용 시 광학 패스만 제공한다. FSR2/SMAA 이후 후처리가 꼭 필요한 경우만 Phase 4 최소 엔진 패치를 검토한다.

---

## §8. Addon 단독 구현성 감사 및 엔진 변경 리스크 3구간 분리 (Zone A / B / C)

**핵심 결론**: **"Addon 확장만으로 구현 가능한가?" → 핵심 목표의 약 85~90%는 순수 Addon(`CompositorEffect` + RD GLSL + `EditorPlugin`, `[엔진 수정] 0건`)만으로 100% 구현 가능**하며, 커스텀 엔진 빌드 없이 공식 Godot 4.7.2 바이너리에서도 그대로 동작한다. 반면 엔진 코어를 건드리면 유지보수·업스트림 머지·회귀 리스크가 급증하는 영역은 **Zone C로 영구 격리·우회**하고, 실익이 입증된 소형 훅만 **Zone B로 분리**한다.

### 8.1 3구간 분리 매트릭스

| 구간 | 대상 기능 목록 | 구현 방식 / 엔진 변경 규모 | 유지보수 · 회귀 리스크 | 판정 / 우회 전략 |
| --- | --- | --- | --- | --- |
| **Zone A**<br>**(100% Pure Addon)** | - **HDR Optical Glare / Flare** (Karis Bloom · Star Streak · Multi-Ghost · Anamorphic · Dirt · Desktop PSF)<br>- **Physically-Based Bokeh DoF** (N-blade · Curvature · Squeeze · Cat's Eye · Onion Ring · Long. CA · Tile-Max 전경 분리 · `preserve_alpha`)<br>- **64-bin Histogram AE + Local Exposure** (Desktop Bilateral Grid / Mobile 2-level) + Camera-Cut 리셋<br>- **Color Grading LUT 사전 베이크** (`32³` 3D / `1024×32` 2D Strip + `.cube` + ACES 2.0)<br>- **Motion Blur** (Desktop Per-Object+Camera JFA / Mobile Depth Camera Reprojection)<br>- **Optical Lens** (Radial CA · Vignette · Distortion · Halation · Grain — TAA/FSR2 OFF 시 통합)<br>- **`YebisVolume3D`**, **`YebisPassGraph` / `YebisResourcePool`**, **GLES3 `YebisCompatOverlay`**, 에디터 프리셋 스튜디오 | **순수 Addon**<br>(`[엔진 수정] 0건`) | **없음 (0)**<br>공식 Godot 4.7.2 바이너리 호환, 업스트림 업그레이드 영향 없음 | **v1.0 (Phase 0~3) 필수 구현 범위**.<br>단, Mobile Bokeh는 MSAA OFF + FXAA/SMAA 조합 가이드, 색보정은 `adjustment_color_correction` 3D LUT 네이티브 주입 또는 `tonemap_mode = LINEAR` 마스터링 활용 |
| **Zone B**<br>**(경량 · 저리스크 선택 패치)** | 1. **`EFFECT_CALLBACK_TYPE_POST_TONEMAP` 콜백 추가** (`compositor.h/cpp`, `renderer_scene_render_rd.cpp`)<br>2. **`RenderSceneBuffersRD` getter 2줄 바인딩** (`get_luminance_multiplier()`, `can_be_storage`)<br>3. **FSR2/MetalFX `reset_accumulation` 카메라 컷 연결** (`render_forward_clustered.cpp:2493` FIXME 해소) | **소형 코어 패치**<br>(~80~150줄 수준, 기존 콜백 enum/호출 지점 1개 확장) | **낮음**<br>기존 효과 동작 변경 없음, 업스트림 충돌 극소 | **v1.1+ (Phase 4) 실측 게이트**.<br>**FSR2/MetalFX/TAA + SMAA 활성 환경**에서 타겟 해상도 Film Grain·Lens Distortion·Radial CA가 반드시 필요한 경우에만 승격 |
| **Zone C**<br>**(대규모 변경 · 고리스크 영구 제외)** | 1. **`Forward Mobile` Per-Object 모션 벡터 파이프라인 추가** (모바일 셰이더 퍼뮤테이션·MRT·VRAM 증가)<br>2. **`Forward Mobile` Vulkan On-Tile Subpass 내부로 커스텀 패스 편입** (엔진 렌더패스/코어 전면 개편)<br>3. **`Forward Mobile` MSAA 깊이 리졸브(`access_resolved_depth`)** (모바일 드라이버 파편화 · PR #78598 난제)<br>4. **엔진 내장 `Environment`/`ToneMapper`/`BokehDOF`/`Glow` C++ 직접 교체**<br>5. **`Compatibility (GLES3)`에 `CompositorEffect`/Compute 이식** (GL ES 3.0 / WebGL 2.0 스펙 한계) | **대규모 코어 개조**<br>(수천 줄, 셰이더/프레임버퍼 파이프라인 침습) | **매우 높음**<br>모바일 드라이버 크래시·메모리 폭발·기존 게임 회귀·업스트림 머지 충돌 심화 | **명시적 제외 (Do-Not-Touch)**.<br>① Mobile Depth Camera Reprojection 고정<br>② 단일 `YebisCompositorEffect` + 피라미드 공유 + Uber Final Pass로 대역폭 우회<br>③ Mobile MSAA OFF 프로파일 권장<br>④ Opt-in Addon 분리 유지<br>⑤ `YebisCompatOverlay` 1-pass 폴백 |

### 8.2 로드맵 출시 경계 원칙
- **v1.0 출시 목표 (Phase 0~3)**: **Zone A(100% Pure Addon, `[엔진 수정] 0건`)만으로 완성**하여 엔진 빌드 의존성 없이 어떤 Godot 4.7.2 프로젝트에도 즉시 드롭인 적용할 수 있도록 보장한다.
- **v1.1+ 고도화 (Phase 4, 선택)**: FSR2/TAA 실무 검증에서 타겟 해상도 Post-Tonemap 후처리 또는 카메라 컷 accumulation 리셋이 정량적으로 요구될 때만 **Zone B를 독립 패치**로 승격하며, **Zone C는 영구 제외**한다.

---

## §9. 파일·클래스별 변경 성격 분류표 (전역 엔진 리팩토링 작업 규칙 준수)

### 9.1 현재 리서치 단계 및 Phase 0~3 구현 계획 (Zone A · 엔진 코어 수정 0건)
- **`[엔진 수정]`**: **없음 (0건)**
- **`[엔진 추가]`**: **없음 (0건)**
- **`[확장 수정]`**: `playforge/YEBIS_POSTPROCESS_RESEARCH.md`, `playforge/yebis/README.md` (v1 → v3 개정 반영)
- **`[확장 추가]`** *(구현 예정 포함)*:

| 구분 | 경로 (예정 포함) | 클래스 / 리소스 | 역할 및 비고 |
| --- | --- | --- | --- |
| **에디터 진입점** | `playforge/yebis/addons/playforge_yebis/plugin.cfg`, `playforge_yebis_plugin.gd` | `PlayForgeYebisPlugin` (`EditorPlugin`) | 프리셋 독, 실시간 A/B 스플릿 비교, GPU/VRAM/Pass 디버거(G04) |
| **패스 그래프 (G04)** | `.../graph/yebis_pass_descriptor.gd`, `yebis_pass_graph.gd`, `yebis_resource_pool.gd` | `YebisPassDescriptor`, `YebisPassGraph`, `YebisResourcePool` | 선언적 패스 의존성 검증, 리사이즈/해제, Camera-Cut 히스토리 리셋 |
| **설정 리소스** | `.../resources/yebis_profile.gd` | `YebisProfile` (`Resource`) | 3-Tier 자동 스케일링 마스터 리소스 |
| **세부 설정** | `.../resources/yebis_glare_settings.gd`, `yebis_dof_settings.gd`, `yebis_exposure_settings.gd`, `yebis_local_exposure_settings.gd`, `yebis_motion_lens_settings.gd` | `YebisGlareSettings`, `YebisDofSettings`, `YebisExposureSettings`, `YebisLocalExposureSettings`, `YebisMotionLensSettings` | 4대 기둥 + Local Exposure + Anamorphic Squeeze·Curvature 파라미터 |
| **LUT 베이크** | `.../grading/yebis_color_lut_baker.gd` | `YebisColorLutBaker` | `.cube` 파싱 + Grading 파라미터를 `32³` 3D LUT / `1024×32` 2D Strip LUT로 사전 베이크 |
| **공간 볼륨** | `.../nodes/yebis_volume_3d.gd` | `YebisVolume3D` (`Node3D`) | Priority · Blend Distance · Unbound 기반 존 블렌딩 (UE/Unity Volume 호환) |
| **코어 실행기** | `.../compositor/yebis_compositor_effect.gd` | `YebisCompositorEffect` (`CompositorEffect`) | 백엔드 감지 + `YebisPassGraph` 기반 Desktop Compute / Mobile Raster 듀얼 디스패처 |
| **셰이더군** | `.../shaders/compute/*.glsl`, `.../shaders/raster/*.glsl` | — | Desktop Compute 패스 & Mobile Raster/Uber 패스 |
| **GLES3 폴백** | `.../fallback/yebis_compat_overlay.gd`, `yebis_compat_post.gdshader` | `YebisCompatOverlay` (`CanvasLayer`) | `Compatibility (GLES3)` 2D Strip LUT / CA / Vignette / Grain 폴백 |
| **검증 씬/테스트** | `playforge/yebis/demo/yebis_optical_lab.tscn`, `playforge/yebis/tests/*.gd` | `YebisOpticalLab` | HDR·보케·고속 오브젝트 A/B 검증 + 뷰포트 1,000회 생성/삭제 누수 테스트 |

### 9.2 Phase 4 선택적 승격 후보 (Zone B · `Forge-Refactoring` G04-4 기준, 실측 필요 시에만 분리)
| 태그 | 대상 파일 · 클래스 | 검토 사유 |
| --- | --- | --- |
| `[엔진 수정]` *(Zone B 후보)* | `scene/resources/compositor.h`, `servers/rendering/renderer_rd/renderer_scene_render_rd.cpp` | `EFFECT_CALLBACK_TYPE_POST_TONEMAP` 추가 (FSR2/SMAA 이후 타겟 해상도에서 Grain·Distortion·CA 적용 필요 시) |
| `[엔진 수정]` *(Zone B 후보)* | `servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp` | `get_luminance_multiplier()` / `can_be_storage` getter 바인딩 2줄 노출 |
| `[엔진 수정]` *(Zone B 후보)* | `servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp:2493` | FSR2/MetalFX `reset_accumulation` 카메라 컷 리셋 프로퍼티 연결 |
*(참고: Zone C 항목 — `Forward Mobile` Per-Object 모션 벡터, `Forward Mobile` On-Tile Subpass 편입, `Forward Mobile` MSAA 깊이 리졸브, 내장 `ToneMapper`/`BokehDOF` C++ 교체, GLES3 Compute 이식 — 은 유지보수·회귀 리스크로 인해 승격 후보에서 제외한다.)*

---

## §10. 단계별 구현 로드맵 (Phase 0 ~ Phase 4) 및 G04 게이트 연계

| 단계 | 범위 / 구간 | 핵심 구현 내용 | `Forge-Refactoring` G04 연계 | 완료 검증 기준 |
| --- | --- | --- | --- | --- |
| **Phase 0** | **Zone A** (v1.0) | `playforge/yebis/` 스캐폴드 + `YebisOpticalLab` 씬 + `YebisPassGraph`/`YebisResourcePool` + Forward+/Mobile/GLES3 패스스루 | **G04-1 · G04-2 · G04-3** (계약, 수명, Camera-Cut 리셋) | 3개 렌더러 기동 에러 0건, 뷰포트 1,000회 생성/삭제 RID 누수 0건, 비활성 CPU p95 ≤ 0.2 ms |
| **Phase 1** | **Zone A** (v1.0) | **HDR Optical Glare & Lens Flare** (Karis Bloom + Star Streak + Multi-Ghost + Anamorphic + Lens Dirt, Compute/Raster 이중 경로) | **G04-5** (플랫폼 프로파일 분기) | 1/2~1/8 피라미드 공유 확인, Desktop ≤ 0.8 ms / Mobile ≤ 0.7 ms 목표 |
| **Phase 2** | **Zone A** (v1.0) | **Physically-Based Bokeh DoF** (N-blade·Curvature·Squeeze·Cat's Eye·Onion Ring·Tile-Max 분리) + **Histogram AE & Local Exposure** + **`YebisColorLutBaker`** (`32³` 3D / `1024×32` 2D Strip + `.cube` + ACES 2.0) | **G04-3 · G04-6** | 초점면 누출/점광원 노출 펌핑 억제 A/B 스크린샷, LUT 변경 시 1회 베이크 검증 |
| **Phase 3** | **Zone A** (v1.0) | **Motion Blur** (Desktop Per-Object JFA / Mobile Depth Camera Reprojection) + **Mobile Uber Final Pass** + Optical Lens + `preserve_alpha` + `YebisVolume3D` + GLES3 폴백 | **G04-5 · G04-6** | 카메라 컷 후 잔상(stale history) 0건, 3-Tier 전체 프레임 타임 예산 충족 |
| **Phase 4** | **Zone A + Zone B** (v1.1+) | 프리셋 스튜디오 + G04 Pass/VRAM 디버거 + Desktop Ultra PSF Convolution 옵션 + **Zone B 선택 패치(G04-4) 승격 여부 판정** | **G04-4** (최소 코어 패치 게이트) | FSR2/SMAA 실측 증거 기반 Zone B 승격 여부 최종 결정 (Zone C 영구 제외) |

---

## §11. 참고 출처 및 내부 소스 참조 목록

### 내부 엔진·로드맵 소스
- Godot 4.7.2 (`Godot-Refactoring` @ `2f72c8ee57`): [`compositor.h`](../scene/resources/compositor.h), [`environment.h`](../scene/resources/environment.h), [`camera_attributes.h`](../scene/resources/camera_attributes.h), [`renderer_scene_render_rd.cpp`](../servers/rendering/renderer_rd/renderer_scene_render_rd.cpp), [`render_forward_clustered.cpp`](../servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp), [`render_forward_mobile.cpp`](../servers/rendering/renderer_rd/forward_mobile/render_forward_mobile.cpp), [`render_scene_buffers_rd.cpp`](../servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp), [`bokeh_dof.cpp`](../servers/rendering/renderer_rd/effects/bokeh_dof.cpp), [`luminance_reduce.glsl`](../servers/rendering/renderer_rd/shaders/effects/luminance_reduce.glsl), [`tonemap.glsl`](../servers/rendering/renderer_rd/shaders/effects/tonemap.glsl), [`tonemap_mobile.glsl`](../servers/rendering/renderer_rd/shaders/effects/tonemap_mobile.glsl), [`post_effects.h`](../drivers/gles3/effects/post_effects.h)
- PlayForge 로드맵 G04: [`04_Compositor_Render_Passes.md`](../../GoDotProjects-worktrees/Forge-Refactoring/docs/forge-refactoring/plans/04_Compositor_Render_Passes.md)

### 외부 레퍼런스 (YEBIS · Unreal 5.5~5.7 · Unity 6 · Godot 4)
- Silicon Studio YEBIS 3 / YEBIS 4 공식 기술 문서 및 시연 자료
- Epic Games Unreal Engine 5.5~5.7+ Post Process / Local Exposure / Convolution Bloom / Diaphragm DoF / OpenColorIO & ACES 2.0 로드맵
- Unity 6 (6.0~6.3 → 6.7 LTS) URP/HDRP Render Graph, Alpha-Preserving Post-Processing, STP, Physical Camera & Pipeline Roadmap
- Godot 4 커뮤니티 오픈소스: `sphynx-owner/JFA_driven_motion_blur_addon`, `sphynx-owner/Easy-Compositor-Addon`, `darkalardev/Godot-4.6-Motion-Blur`, `gtibo/Godot-4-lens-flare-post-process`, `BastiaanOlij/RERadialSunRays`, `youssof20/filtr`, `ArseniyMirniy/Godot-4-Color-Correction-and-Screen-Effects`, `KorinDev/Godot-Post-Process-Plugin`, `HotSpudLab/godot-post-effect-stack`, `peterprickarz/PPMagic`, `hafunui/Compositor-Effect-Example`
