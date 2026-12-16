# MaterialLab 포팅 의사결정 가이드 (Godot 4.7.2 Mobile + YEBIS + NPR)

## 1. 포팅 트랙 기준표

| 적용 방식 | 채택 기준 | 대표 대상 (`SourceAssets`) | Godot 구현 형태 |
|---|---|---|---|
| **샘플** (`Godot Example`) | 단일 아키타입 효과 검증·레퍼런스 씬 비교 | `CharacterDeRezShader`, `Superlevel_Galaxy`, `F_MED_Dazzle`, `M_MED_Pencil_A` | `playforge/material_lab/demo/` 또는 `playforge/yebis/demo/npr/` 씬 |
| **애드온** (`Reusable Addon`) | 복수 캐릭터 공용 셰이더·마테리얼 함수·팔레트 버스 | `M_CharacterParent_2023`, `M_MASTER_AnimeShading`, `M_AnimeOutline`, `Eye_System`, `Base_CharacterGMapColor`, `MF_ClothSimWPO_v2` | `addons/playforge_npr/` 및 신규 `playforge_material_lab` `.gdshaderinc` |
| **엔진 검토** (`Engine Mod`) | Godot 4.7 Spatial Shader 미제공 렌더 버퍼/셰이딩 모델 의존 | `Character_SubsurfaceProfile` (`MSM_SubsurfaceProfile`), `M_Hair_2021` (`MSM_Hair`), `Stencil_ID_Definitions` (`CustomStencil`), `Character_Rim_Suite` (`PreSkinnedPosition`), `SceneColor_Blur` (`SceneTexture`) | `Godot` 엔진 브랜치 C++/RD 패치 필요성 대조 후 채택 |
| **보류** (`Hold`) | 대용량 에셋 풀, UE 전용 ControlRig, RVT 15MB 캐시, 중복 레거시 | `Player_Female_Medium_Library` (33k 파일), `Core_Base_Head_3L_Rig`, `VT_ClothSimWPO_RVT` | 선별 아키타입만 추출하고 일괄 이식 보류 |

## 2. UE 5.4 핵심 기술 vs Godot 4.7.2 대응 매핑

| UE 기능 / 노드 | Godot 애드온/셰이더 대체안 | 엔진 수정 필요 여부 | YEBIS / NPR 연계 |
|---|---|---|---|
| `MSM_FromMaterialExpression` | 기능별 정적 `.gdshader` 프리셋 분기 | 불필요 | `playforge_npr` 셰이더 아키텍처 확장 |
| `MSM_SubsurfaceProfile` | Pre-Integrated Skin LUT + 2-Lobe Specular | **검토** (Screen-Space SSS 훅) | `ml_skin_sss.gdshader` + NPR Stage 01 |
| `MSM_Hair` (Marschner) | Kajiya-Kay Dual-Lobe + Strand Tangent Jitter | **검토** (Forward+ Hair 모델) | `ml_hair_aniso.gdshader` + NPR Stage 04 |
| `CustomStencil` (`Stencil_ID`) | 저해상도 SubViewport 마스크 / Pass 분리 | **검토** (RD 스텐실 ID 버퍼) | YEBIS Selective Post / NPR Outline |
| `PreSkinnedPosition` / `LocalBounds` | 정점 컬러 / UV2 바인드포즈 베이크 | **검토** (Skinning 전 정점 Varying) | Rim gradient / Procedural FPMesh Offset |
| `CurveAtlasRowParameter` | 2D LUT Strip (`height=N`) / `Texture2DArray` | 불필요 | YEBIS LUT Baker / NPR Ramp 통합 |
| `MaterialCollectionParameter` (MPC) | `ProjectSettings` Global Shader Uniforms | 불필요 | YEBIS Exposure / Sun 방향 실시간 동기화 |
| `DitherTemporalAA` | Alpha Scissor + Bayer 4x4 디더 (`ALPHA_HASH`) | 조건부 (Mobile TAA 여부) | LOD 페이드·반투명 헤어 경량 처리 |
