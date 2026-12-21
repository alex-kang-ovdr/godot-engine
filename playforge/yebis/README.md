# PlayForge YEBIS Optical Post-Processing (`playforge/yebis/`)

- 문서 버전: **v3 / Zone A v1.0 구현 완료** (`[엔진 수정]` 0건 · `[엔진 추가]` 0건)
- 브랜치: `Godot-Refactoring-YEBIS` (기준: `Godot-Refactoring` `2f72c8ee57`, Godot 4.7.2-stable)
- 리서치·설계 정본: [`../YEBIS_POSTPROCESS_RESEARCH.md`](../YEBIS_POSTPROCESS_RESEARCH.md)
- 사용자 가이드: [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md)
- On/Off 비교 & 성능 Diff 쇼케이스: [`docs/showcase/index.html`](docs/showcase/index.html)

## Addon 단독 구현 경계 (Zone A / B / C)

| 구간 | 엔진 수정 | 범위 / 유지보수 리스크 | 포함 기능 및 우회 전략 |
| --- | --- | --- | --- |
| **Zone A (v1.0 구현 완료)** | **0건 (Pure Addon)** | **없음** (공식 4.7.2 바이너리 호환) | HDR Glare/Flare(Bloom·Star·Anamorphic·Ghost·Dirt), 물리 Bokeh DoF(N-blade·Curvature·Squeeze·Cat's Eye·Onion Ring·Axial CA), 64-bin Histogram AE + Local Exposure, `32³`/`1024×32` LUT 베이크 + ACES 2.0, Motion Blur(Desktop Per-Object / Mobile Depth Camera), Optical Lens, `YebisVolume3D`, `YebisPassGraph`/`YebisResourcePool`, GLES3 `YebisCompatOverlay` |
| **Zone B (v1.1+ 선택)** | **소형 훅 (~80~150줄)** | **낮음** | `EFFECT_CALLBACK_TYPE_POST_TONEMAP`, `RenderSceneBuffersRD` getter 2줄, FSR2 `reset_accumulation` 카메라 컷 연결 |
| **Zone C (영구 제외)** | **대규모 개조** | **매우 높음** | Mobile Per-Object 모션 벡터, Mobile On-Tile Subpass 편입, Mobile MSAA 깊이 리졸브, 내장 `ToneMapper`/`BokehDOF` 교체, GLES3 Compute 이식 |

## 현재 구현 상태
- [x] `Godot-Refactoring-YEBIS` 브랜치 및 워크트리 생성
- [x] 데스크탑/모바일/GLES3 + 오픈소스 + UE 5.5~5.7 / Unity 6.x / G04 + Zone A/B/C 감사 완료 (`YEBIS_POSTPROCESS_RESEARCH.md` v3)
- [x] **Zone A v1.0 전체 파이프라인 구현 완료** (`addons/playforge_yebis/`, 12종 GLSL 셰이더, `YebisOpticalLab` 3D 씬, `YebisCompatOverlay`)
- [x] **계약 테스트 통과** (`tests/test_yebis_zone_a_contracts.gd` → `ALL_CONTRACTS_PASSED`, 0 오류/0 누수)
- [x] **기능별 7종 고도화 PBR 쇼케이스 무대 구축** (`demo/yebis_showcase_stages.gd` · YEBIS/UE5/Unity 6 사례 기반 · [`demo/assets/ASSET_CREDITS.md`](demo/assets/ASSET_CREDITS.md))
- [x] **On/Off 7쌍(14종) GPU Showcase 촬영 & Physics Comparison 스타일 웹 UI 구축** (`docs/showcase/index.html`)
- [x] **고도화 PBR 씬 기준 PC(`Forward+`) · Mobile(`Forward Mobile`) · GLES3 On/Off 성능 계측 완료** (`docs/showcase/perf_summary.json`)
- [x] **Zone A 파이프라인 GPU/CPU/VRAM 최적화 완료** (Full ALL ON 추가 GPU 비용 PC `+0.838 → +0.376 ms` **-55.1%**, Mobile `+0.427 → +0.212 ms` **-50.4%**, Half-Res Bokeh + Single-CL + PassGraph 캐시)
- [x] **한국어 사용자 가이드 작성 완료** (`docs/USER_GUIDE.md`)
