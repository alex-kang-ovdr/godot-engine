# PlayForge YEBIS Optical Post-Processing 사용자 가이드 (Zone A v1.0)

- 기준 버전: **PlayForge YEBIS v1.0 (Zone A Pure Addon — `[엔진 수정]` 0건)**
- 지원 엔진: **Godot 4.7.2-stable** (공식 바이너리 및 `Godot-Refactoring` 포크 모두 호환)
- 지원 렌더러: **Forward+ (Desktop)** · **Forward Mobile (Mobile)** · **Compatibility (GLES3)**
- 아키텍처·설계 정본: [`../../YEBIS_POSTPROCESS_RESEARCH.md`](../../YEBIS_POSTPROCESS_RESEARCH.md)
- 인터랙티브 On/Off 비교 & 성능 Diff 쇼케이스: [`showcase/index.html`](showcase/index.html)

---

## 1. 3분 빠른 시작 (Quick Start)

### 1.1 프로젝트에 애드온 설치
1. `playforge/yebis/addons/playforge_yebis/` 폴더를 대상 Godot 4.7 프로젝트의 `res://addons/playforge_yebis/`로 복사합니다.
2. **프로젝트 → 프로젝트 설정 → 플러그인**에서 `PlayForge YEBIS Optical Post-Processing`을 활성화합니다.
3. 모바일/고휘도 HDR 품질을 위해 **프로젝트 설정 → Rendering → Viewport → HDR 2D (`rendering/viewport/hdr_2d`)**를 `On`으로 권장합니다.

### 1.2 씬 적용 방법
1. 씬의 `WorldEnvironment` 노드를 선택합니다.
2. `Environment` 리소스의 **Tonemap → Mode**를 **`Linear`** 로 설정합니다(YEBIS 마스터링 모드: YEBIS 내부의 ACES 2.0 / AgX / Filmic + 2D Strip LUT가 동작한 뒤 Godot이 최종 sRGB 인코딩만 1회 수행).
   > **엔진 기본 톤매퍼를 그대로 쓰고 싶다면?** `YebisProfile.tonemap_mode`를 `ENGINE_PASSTHROUGH`로 두고 `Environment.tonemap_mode`를 `AgX` 또는 `ACES`로 유지하세요.
3. `WorldEnvironment → Compositor`에 새 `Compositor` 리소스를 만들고, `Compositor Effects` 배열에 **`YebisCompositorEffect`** 를 추가합니다.
4. `YebisCompositorEffect.profile`에 프리셋(예: `YebisProfile.create_preset_cinematic()`) 또는 커스텀 `.tres` `YebisProfile`을 할당합니다.
5. **Compatibility (GLES3)** 대상까지 지원하려면 씬 루트에 **`YebisCompatOverlay`** 노드를 추가하고 같은 `YebisProfile`을 연결합니다(`auto_activate_on_gles3_only = true` 기본값으로 Forward+/Mobile에서는 자동 비활성화됨).

---

## 2. 렌더러별 권장 설정 (Desktop vs Mobile vs GLES3)

| 항목 | Desktop (`Forward+`) | Mobile (`Forward Mobile`) | Low-end / Web (`Compatibility GLES3`) |
| --- | --- | --- | --- |
| **추천 `quality_tier`** | `AUTO` (`DESKTOP_HIGH` / `DESKTOP_ULTRA`) | `AUTO` (`MOBILE_BALANCED`) | `AUTO` (`COMPAT_LITE`) |
| **HDR 설정** | 기본 `RGBA16F` | `rendering/viewport/hdr_2d = true` 권장 | sRGB 8-bit (`YebisCompatOverlay`) |
| **안티앨리어싱** | MSAA / FXAA / SMAA / TAA 자유 선택 | **MSAA OFF + FXAA 또는 SMAA 권장** *(Zone C 제약)* | FXAA 비활성(오버레이 단독) |
| **Motion Blur 방식** | Per-Object Velocity (`R16G16F`) + Camera Reprojection | **Depth + Prev-ViewProj Camera-Only Reprojection** (6-tap) | 미지원 (비활성) |
| **Bokeh DoF 샘플** | 28-tap (`HIGH`) / 40-tap (`ULTRA`) | 14-tap + Onion Ring 자동 생략 | 미지원 (비활성) |
| **Color Grading LUT** | `32³` 3D LUT / `1024×32` 2D Strip LUT | `1024×32` 2D Strip LUT (단일 Final Raster 패스) | `1024×32` 2D Strip LUT (`CanvasLayer` 1-pass) |

---

## 3. 5대 광학 모듈 파라미터 레퍼런스

### 3.1 HDR Optical Glare & Lens Flare (`YebisGlareSettings`)
- **`threshold` / `soft_knee`**: `1.0 ~ 1.25` / `0.55` 권장. Karis Average 13-tap 프리필터가 파이어플라이 반짝임을 억제합니다.
- **`bloom_intensity` / `bloom_radius`**: Dual Kawase 4단 피라미드 블룸 강도/반경 (`0.35 ~ 0.55` 권장).
- **`anamorphic_intensity` / `anamorphic_stretch` / `anamorphic_tint`**: 수평 아나모픽 렌즈 플레어 스트릭 (`0.25 ~ 0.65`, Stretch `4.5 ~ 5.8`).
- **`star_intensity` / `star_rays` / `star_angle_deg` / `star_length`**: 조리개 회절 스타 스트릭 (`2/4/6/8` 갈래; Mobile Tier에서는 대역폭 절약을 위해 자동 생략).
- **`ghost_intensity` / `ghost_count` / `halo_intensity` / `ghost_chromatic_shift`**: 화면 중심 대칭 다중 렌즈 반사 고스트 및 색분리 헤일로.
- **`lens_dirt_intensity` / `lens_dirt_texture`**: 미할당 시 내장 절차적 렌즈 더스트 마스크를 사용하며, 커스텀 텍스처를 지정할 수도 있습니다.

### 3.2 Physically-Based Bokeh DoF (`YebisDofSettings`)
- **물리 카메라 파라미터**: `focus_distance`(m), `focal_length_mm`(35~85mm), `f_stop`(1.4~4.0), `sensor_width_mm`(36mm 풀프레임 기준).
- **조리개 & 보케 캐릭터**:
  - `blade_count` (`3 ~ 10`): 다각형 조리개 날 수 (예: 6각 시네마 보케).
  - `blade_curvature` (`0.0 ~ 1.0`): `0`에 가까울수록 날카로운 다각형, `1`에 가까울수록 원형 보케.
  - `anamorphic_squeeze` (`0.5 ~ 2.0`): `1.35 ~ 1.6` 설정 시 아나모픽 타원 보케 구현.
  - `cats_eye_strength` (`0.0 ~ 1.0`): 화면 가장자리 기계적 구경식(Cat's Eye) 시뮬레이션.
  - `onion_ring_strength` / `longitudinal_ca` / `bokeh_highlight_boost`: 비구면 연마 링 및 축상 색수차, HDR 하이라이트 원판 강조.

### 3.3 64-bin Histogram Auto Exposure & Local Exposure (`YebisExposureSettings` / `YebisLocalExposureSettings`)
- **`low_percentile` / `high_percentile`**: 기본 `0.10 ~ 0.90`. 상·하위 10% 극단 광원/암부를 절사해 단일 점광원 때문에 노출이 출렁이는 현상을 방지합니다.
- **`speed_up` / `speed_down`**: 밝아질 때(`3.2`)와 어두워질 때(`1.4`)의 비대칭 적응 속도.
- **Local Exposure (UE 5.6+ 스타일)**: `highlight_contrast` / `shadow_contrast` / `detail_strength`로 고대비 실내외 경계의 암부·명부 디테일을 동시 보존합니다.

### 3.4 Color Grading LUT Baker & Tone Mapping (`YebisGradingSettings` / `YebisColorLutBaker`)
- `temperature_kelvin`, `tint`, `saturation`, `contrast`, `lift/gamma/gain`, `split_shadow_color/split_highlight_color`, 그리고 외부 **`.cube` 3D LUT 파일(`cube_lut_path`)** 을 파라미터 변경 시 해시 캐시로 1회만 베이크합니다.
- `YebisProfile.tonemap_mode`: `ACES_2_0`(고휘도 색조 유지 롤오프), `ACES_1_3`, `AGX`, `YEBIS_FILMIC`, `ENGINE_PASSTHROUGH` 선택 지원.

### 3.5 Motion Blur & Optical Lens (`YebisMotionLensSettings`)
- **`motion_blur_enabled` / `shutter_angle` / `motion_blur_samples`**: 셔터 각도(`180°` 표준 영화) 및 최대 속도 제한(`max_velocity = 0.04`).
- **광학 렌즈 & 필름**: `radial_ca_intensity`(방사형 색수차), `lens_distortion`(배럴/핀쿠션 왜곡), `vignette_intensity`($\cos^4\theta$ 물리 비네팅), `halation_intensity`(적색 할레이션), `film_grain_intensity`.

---

## 4. 코드 사용 예제 (`YebisVolume3D` · `notify_camera_cut()`)

### 4.1 카메라 컷 / 텔레포트 시 잔상 즉시 리셋
```gdscript
# 컷신 전환이나 플레이어 텔레포트 직후 호출
@onready var world_env: WorldEnvironment = $WorldEnvironment

func teleport_player(target_xform: Transform3D) -> void:
	$Player.global_transform = target_xform
	for fx in world_env.compositor.compositor_effects:
		if fx is YebisCompositorEffect:
			fx.notify_camera_cut()
```
*(참고: 카메라 위치가 한 프레임에 `3.5m` 이상 급변하거나 회전이 `0.75 rad` 이상 급변하면 `YebisResourcePool`이 자동으로 Camera-Cut을 감지해 히스토리를 리셋합니다.)*

### 4.2 `YebisVolume3D` 공간 볼륨 블렌딩
```gdscript
var base_profile := YebisProfile.create_preset_cinematic()
var volumes := get_tree().get_nodes_in_group(&"yebis_volumes")
var blended := YebisVolume3D.evaluate_volumes(volumes, $Camera3D.global_position, base_profile)
yebis_effect.profile = blended
```

---

## 5. 에디터 `YEBIS Studio` 독 & 기능별 7종 전용 쇼케이스 씬
1. 에디터 우측 상단 도킹 패널의 **`YEBIS Studio`** 탭을 엽니다.
2. 현재 편집 중인 씬에 `WorldEnvironment` + `YebisCompositorEffect`가 있으면 버튼 한 번으로 6종 프리셋(`Vanilla OFF`, `Cinematic`, `Glare/Flare`, `N-Blade Bokeh`, `Motion Blur`, `Mobile Balanced`)을 즉시 전환할 수 있습니다.
3. **`A/B Split-Screen`** 슬라이더를 `0.5`로 움직이면 뷰포트 좌측은 Vanilla, 우측은 YEBIS 적용 상태로 실시간 비교됩니다.

### 5.1 기능별 7종 전용 3D 쇼케이스 무대 (`demo/yebis_optical_lab.tscn`)
데모 씬을 F5로 직접 실행하면 **숫자키 `1`~`7`**로 무대를 전환하고 **`Space`**로 YEBIS On/Off를 즉시 비교할 수 있습니다. (에셋·라이선스 목록: [`../demo/assets/ASSET_CREDITS.md`](../demo/assets/ASSET_CREDITS.md))

| 무대 ID | 레퍼런스 사례 | 핵심 에셋 / HDRI / PBR 텍스처 | 강조 기능 |
| --- | --- | --- | --- |
| `01_cinematic` | UE5 Sun Temple / Unity Fontainebleau | `DragonAttenuation.glb`, `Knight`, `Mage`, `Lantern`, `venice_sunset_1k.hdr`, `cobblestone_floor_02` | ACES 2.0 + AE + Local Exposure + Bokeh + Glare 통합 |
| `02_glare` | Silicon Studio YEBIS 3/4 Night Auto | `CarConcept.glb`, `Lantern.glb`, `shanghai_bund_1k.hdr`, `asphalt_02` | Karis Bloom + 6-Ray Star + Cyan Anamorphic + 6-Ghost + Dirt |
| `03_bokeh` | YEBIS / Unity HDRP Bokeh | `DamagedHelmet.glb`, `Lantern.glb`, 56개 HDR 점광원, `dikhololo_night_1k.hdr` | 6-Blade 육각 보케 + Squeeze 1.35 + Cat's Eye + Onion Ring + Axial CA |
| `04_motion` | YEBIS GT / Unreal Speed Tunnel | 추월 `CarConcept.glb` 2대, LED 리브 터널, `concrete_floor_02`, `asphalt_02` | Forward+ Per-Object Velocity + Camera Reprojection (240° 셔터) |
| `05_grading` | Unreal Engine 5.6 Local Exposure | 어두운 석조 방(`spellbook`, `crown`, `mug`, `Knight`) → 태양광(`DragonAttenuation`, `kloppenheim_06_puresky_1k.hdr`) | 64-bin Histogram AE + Local Exposure 명암 동시 복원 + 2D Strip LUT |
| `06_mobile` | Unity 6 URP / Forward Mobile | `Rogue_Hooded`, `Knight`, 아케인 룬 포탈, `venice_sunset_1k.hdr` | Raster Final Composite + Depth Camera MB + Mobile Balanced Budget |
| `07_compat` | Compatibility GLES3 / WebGL 2 Look-Dev | `DamagedHelmet`, `RobotExpressive`, `crown_gold`, `studio_small_09_1k.hdr` | `YebisCompatOverlay` 1-Pass (2D Strip LUT + Halation + Radial CA + Grain) |

---

## 6. 실측 성능 계측 (PC `Forward+` vs `Forward Mobile` vs `GLES3` On/Off Diff)

계측 씬: **`01_cinematic` (Grand Sunset Courtyard PBR — 163,790 Primitives · Forward+ 166 Draw Calls / Mobile 77 Draw Calls)**  
계측 조건: **Godot 4.7.2-stable · 1280×720 · VSync OFF · 60 Pre-Warmup + 20 Warmup + 60 Measured Frames · NVIDIA GeForce RTX 4070 Laptop GPU**  
*(주의: `Forward Mobile` 수치는 PC GPU에서 모바일 렌더러 경로를 실행해 계측한 패리티 값이며, 실제 모바일 단말에서는 해상도·대역폭에 비례해 절대 ms는 증가하되 PC 대비 절감 비율과 패스 구조가 유지됩니다.)*

| 기능 구성 | PC GPU (p95) | **PC On/Off Diff** | Mobile GPU (p95) | **Mobile On/Off Diff** | **VRAM Diff (PC / Mob)** | **GLES3 GPU Diff** |
| --- | --- | --- | --- | --- | --- | --- |
| `00_baseline_off` (YEBIS OFF) | 0.587 ms (0.595) | +0.000 ms (+0.0%) | 0.573 ms (0.578) | +0.000 ms (+0.0%) | +0.00 / +0.00 MB | +0.000 ms |
| `01_composite_lut_lens` (Composite+LUT+Lens) | 0.648 ms (0.654) | **+0.061 ms** (+10.4%) | 0.601 ms (0.605) | **+0.028 ms** (+4.8%) | +0.25 / +0.25 MB | +0.130 ms |
| `02_glare_flare` (HDR Glare/Flare 단독) | 0.698 ms (0.705) | **+0.111 ms** (+18.9%) | 0.658 ms (0.664) | **+0.085 ms** (+14.8%) | +0.25 / +0.25 MB | +0.100 ms |
| `03_bokeh_dof` (Bokeh DoF 단독) | 0.849 ms (0.857) | **+0.262 ms** (+44.7%) | 0.686 ms (0.693) | **+0.113 ms** (+19.8%) | +0.25 / +0.25 MB | +0.097 ms |
| `04_exposure_local` (Histogram AE+Local) | 0.614 ms (0.621) | **+0.027 ms** (+4.6%) | 0.663 ms (0.617) | **+0.090 ms** (+15.8%) | +0.25 / +0.25 MB | +0.098 ms |
| `05_motion_blur` (Motion Blur 단독) | 0.670 ms (0.701) | **+0.083 ms** (+14.2%) | 0.611 ms (0.659) | **+0.038 ms** (+6.7%) | +4.00 / +0.25 MB | +0.102 ms |
| `06_cinematic_stack` (Cinematic 통합) | 0.904 ms (0.915) | **+0.318 ms** (+54.1%) | 0.789 ms (0.793) | **+0.216 ms** (+37.6%) | +4.00 / +0.25 MB | +0.093 ms |
| `07_full_all_on` (전체 ALL ON) | 0.962 ms (0.993) | **+0.376 ms** (+64.0%) | 0.785 ms (0.832) | **+0.212 ms** (+37.0%) | +4.00 / +0.25 MB | +0.096 ms |

### 성능 최적화 & 튜닝 핵심 포인트
- **Zone A Pure Addon 최적화 내역 (시각 품질 무손실)**:
  1. **Half-Res Bokeh Gather + Full-Res CoC 실루엣 합성**: Bokeh gather를 `W/2 × H/2`(`bokeh_half`, `RGBA16F`)에서 수행하고 풀해상도 `work_b` 할당을 제거했으며, `yebis_final_composite`에서 풀해상도 `src_coc`로 전경 실루엣을 보호 합성해 `03_bokeh_dof` GPU 추가 비용을 **PC `+0.732 → +0.262 ms` (-64.2%), Mobile `+0.327 → +0.113 ms` (-65.4%)**로 절감했습니다.
  2. **단일 Compute List 배치 + 그래프 캐시 (`_cached_graph_key`)**: PassGraph 매 프레임 재컴파일을 제거하고, 모든 컴퓨트 패스를 단일 `compute_list_begin/end` 및 `compute_list_add_barrier`로 병합(독립 패스 병렬 스케줄)해 CPU 오버헤드(`07_full_all_on` Mobile CPU `0.380 → 0.258 ms`)를 줄였습니다.
  3. **Glare 대칭 듀얼 탭 · Motion Blur 적응 샘플 · 5-Tap Local Exposure**: Glare Streak의 `pow()`를 곱셈 감쇠 + 대칭 탭으로 전환하고(`02_glare_flare` PC `-15.3%`), Motion Blur 조기 종료·적응 탭을 적용해(`05_motion_blur` PC `-33.1%`), Full ALL ON 추가 GPU 비용이 **PC `-55.1%` (`+0.838 → +0.376 ms`), Mobile `-50.4%` (`+0.427 → +0.212 ms`)** 감소했습니다.
- **가장 비용이 큰 패스는 Bokeh DoF** (`+0.262 ms` PC / `+0.113 ms` Mobile)입니다. 액션/모바일 게임에서는 기본 탐험 시 `dof.enabled = false`로 두고 컷신·조준 시에만 켜면 전체 추가 비용이 **`~0.10~0.15 ms` 수준**으로 유지됩니다.
- **Mobile Motion Blur**는 엔진 `velocity` 버퍼(`+4.00 MB`) 없이 Depth 재투영으로 동작하므로 **VRAM 증가가 `+0.25 MB`**에 불과하며 GPU 비용도 `+0.038 ms`로 매우 가볍습니다.
- **고도화 PBR 씬 기준 전체 스택 절감률**: Full ALL ON 추가 비용 기준 Mobile(`+0.212 ms`)이 PC(`+0.376 ms`) 대비 **-43.6%** 낮으며 총 GPU 렌더 시간은 **0.785 ms**입니다.

---

## 7. 자동 검증 · Showcase 실행 명령 & FAQ

### 7.1 계약 테스트 및 성능 계측 재실행
```powershell
# 1. Zone A 계약 테스트 (PassGraph, LUT Baker, Volume3D, Camera-Cut)
& "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe" --headless --path "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-YEBIS\playforge\yebis" --script "res://tests/test_yebis_zone_a_contracts.gd"

# 2. On/Off 페어 14종 GPU Showcase 재촬영
& "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe" --path "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-YEBIS\playforge\yebis" --rendering-method forward_plus --script "res://tests/capture_yebis_showcase.gd" -- --shot-group desktop
& "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe" --path "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-YEBIS\playforge\yebis" --rendering-method mobile --script "res://tests/capture_yebis_showcase.gd" -- --shot-group mobile
& "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe" --path "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-YEBIS\playforge\yebis" --rendering-method gl_compatibility --script "res://tests/capture_yebis_showcase.gd" -- --shot-group compat

# 3. 기능별 성능 계측 (PC / Mobile / GLES3)
& "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe" --path "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-YEBIS\playforge\yebis" --rendering-method forward_plus --script "res://tests/benchmark_yebis_perf.gd" -- --out perf_desktop.json
& "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe" --path "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-YEBIS\playforge\yebis" --rendering-method mobile --script "res://tests/benchmark_yebis_perf.gd" -- --out perf_mobile.json
```

### 7.2 Zone A 제약 FAQ
- **Q. 모바일에서 MSAA를 켜면 왜 경고가 뜨나요?**  
  Godot 4.7.2 `Forward Mobile`은 `access_resolved_depth`를 아직 지원하지 않습니다(Zone C). 모바일에서는 **MSAA를 끄고 FXAA/SMAA를 사용**하세요.
- **Q. FSR2/TAA와 필름 그레인/왜곡을 같이 쓰면 그레인이 뭉개지나요?**  
  Zone A에서는 `POST_TRANSPARENT`(FSR2/TAA 이전)에서 실행되므로, FSR2/TAA를 강하게 쓸 경우 `film_grain_intensity`를 낮추거나(`<= 0.008`), 추후 Zone B(`EFFECT_CALLBACK_TYPE_POST_TONEMAP`) 패치 승격 시 Post-Upscale로 이동할 수 있습니다.
