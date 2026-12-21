# Fab 로컬 에셋 카탈로그

2026-12-15 조사 · [전체 CSV](catalog.csv) · [선정 기준과 구현 상태](PORTING.md)

샘플 13건 · 애드온 8건 · 엔진 검토 3건 · 보류 81건 · 관리 폴더 4건 · 설명 파일 62건

AssetPacks는 하위 프로젝트의 Content 단위, MarketplaceSamples는 Content 직속 폴더 단위로 집계했다. ZIP은 CiciToonCharacterShaderPak만 포함한다. 동일 이름의 루트 uproject는 alias로 기록했다. 폴더 수는 구매 상품 수와 다를 수 있다.

SK·SM·T·M·BP·A는 파일명 접두사 추정치다. raw는 이미지·모델·오디오 등 교환 형식의 파일 수이며 텍스처 원본 유무를 보장하지 않는다. 엔진 검토는 성능 비교 대상으로 한정한다.

| 우선 | 경로 | 자료 | UE 파일 | 교환 파일 | 검토 목적 |
|---|---|---|---:|---:|---|
| P0 | 샘플 | [Advanced_Char_Lighting](file:///F:/FabSamples/AssetPacks/Advanced08b260cd5e52V3) | 1831 | 0 | Warm·Cold·Simple 조명 비교, 주광원 한 개부터 계측 |
| P0 | 샘플 | [Cartoon_Owl_Animated_3D_Model](file:///F:/FabSamples/AssetPacks/CartoonOe5f80e759b79V1) | 166 | 1 | 깃털 실루엣과 역외피 외곽선을 거리별로 비교 |
| P0 | 애드온 | [CiciToonCharacterShaderPak](file:///F:/FabSamples/CiciToonCharacterShader/CiciToonCharacterShader.zip) | 266 | 0 | 얼굴 SDF·헤어·그림자색·재질 슬롯을 분리하고 로컬 모델로 회전광 확인 |
| P0 | 애드온 | [Colorama](file:///F:/FabSamples/MarketplaceSamples/Content/Colorama) | 118 | 112 | 16³ PNG를 YEBIS LUT로 변환하고 중립색·축 순서 검사 |
| P1 | 샘플 | [_StylizedLowPolyEnvironment](file:///F:/FabSamples/MarketplaceSamples/Content/_StylizedLowPolyEnvironment) | 151 | 0 | 평면 노멀과 거리별 색상 비교 |
| P1 | 샘플 | [Cartoon_house](file:///F:/FabSamples/AssetPacks/CartoonHe6895c3da8bfV5) | 430 | 0 | 캐릭터와 건물의 외곽선 굵기 비교 |
| P1 | 샘플 | [CartoonFairyKingdom](file:///F:/FabSamples/AssetPacks/CartoonFc5614564db6dV1) | 536 | 0 | 근경 소품 3종으로 색보정 및 원근감 비교 |
| P1 | 샘플 | [HandPaintedEnvironment](file:///F:/FabSamples/MarketplaceSamples/Content/HandPaintedEnvironment) | 443 | 0 | 손그림 배경과 캐릭터의 명도 분리 |
| P1 | 샘플 | [ModularRPGHeroesPolyart](file:///F:/FabSamples/MarketplaceSamples/Content/ModularRPGHeroesPolyart) | 401 | 0 | 분리 메시의 외곽선 이음새와 스키닝 시험 |
| P1 | 샘플 | [StylizedModularChar](file:///F:/FabSamples/MarketplaceSamples/Content/StylizedModularChar) | 175 | 0 | 모듈형 헤어·의상 경계와 가림 확인 |
| P1 | 애드온 | [AdvancedCelShader](file:///F:/FabSamples/MarketplaceSamples/Content/AdvancedCelShader) | 353 | 0 | Anime·CleanComic·Watercolour 프리셋을 재질·톤·선으로 분리해 재설계 |
| P1 | 애드온 | [AmplifyLUTPack](file:///F:/FabSamples/MarketplaceSamples/Content/AmplifyLUTPack) | 207 | 0 | 색공간과 스트립 크기를 확인하고 LUT 로더 확장 |
| P1 | 애드온 | [CartoonWaterShader](file:///F:/FabSamples/AssetPacks/CartoonW5aeeba5c4308V5) | 230 | 0 | 깊이 없이 동작하는 물결·포말을 먼저 구현 |
| P1 | 애드온 | [StylizedMaterials](file:///F:/FabSamples/MarketplaceSamples/Content/StylizedMaterials) | 48 | 0 | 재질 갤러리에서 알베도·노멀·거칠기 슬롯 표준화 |
| P1 | 엔진 검토 | [Chameleon](file:///F:/FabSamples/MarketplaceSamples/Content/Chameleon) | 335 | 0 | DepthOnlyMasking·CustomDepthHighlighter에 대응할 가림 마스크 비용 비교 |
| P1 | 엔진 검토 | [TS_PostProcess](file:///F:/FabSamples/MarketplaceSamples/Content/TS_PostProcess) | 74 | 0 | CustomDepth 없는 해칭과 마스크 버전 비교 후 선택 마스크 필요성 판정 |
| P2 | 샘플 | [Cartoon_Frog_Animated_3D_Model](file:///F:/FabSamples/AssetPacks/CartoonF1d666e68bc1eV1) | 102 | 0 | Owl 검증 후 다른 골격·동물 실루엣으로 확대 |
| P2 | 샘플 | [Cartoon_Frogs_Animated_3D_Model](file:///F:/FabSamples/AssetPacks/CartoonY1fc8d58b1235V1) | 284 | 0 | Owl 검증 후 다른 골격·동물 실루엣으로 확대 |
| P2 | 샘플 | [Cartoon_Kangaroo_Animated_3D_Model](file:///F:/FabSamples/AssetPacks/CartoonKc0ea72d409eeV1) | 316 | 0 | Owl 검증 후 다른 골격·동물 실루엣으로 확대 |
| P2 | 샘플 | [Cartoon_Squirrel_Animated_3D_Model](file:///F:/FabSamples/AssetPacks/CartoonS268e9be1b3ffV1) | 103 | 0 | Owl 검증 후 다른 골격·동물 실루엣으로 확대 |
| P2 | 샘플 | [Water_Material_2](file:///F:/FabSamples/AssetPacks/Advanced033b32ee7159V1) | 410 | 0 | 포말·반사 계산량 비교 |
| P2 | 애드온 | [AdvancedBeardSystem](file:///F:/FabSamples/AssetPacks/Advanced744e14e924d6V3) | 205 | 0 | 헤어 카드 알파 컷과 두 번째 광택 로브 비용 검토 |
| P2 | 애드온 | [AdvancedMasterMaterial](file:///F:/FabSamples/AssetPacks/Advancede5df4d74e1a6V4) | 39 | 0 | 기능별 재질 프리셋으로 분해한 뒤 셰이더 변형 수 측정 |
| P2 | 엔진 검토 | [Frosted_Glass](file:///F:/FabSamples/AssetPacks/Advancedf7e528e1361fV1) | 46 | 0 | 화면 복사와 저해상도 굴절의 대역폭 실측 후 복사 공유 필요성 판단 |
