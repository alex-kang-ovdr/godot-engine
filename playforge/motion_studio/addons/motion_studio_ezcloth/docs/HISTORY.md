# ezCloth 작업 이력과 이관 기준

2026-12-20 14:40 KST 기준. `ezCloth`는 `Godot-MotionStudio`의 `01f6cc69b4`에서 분기했다. [포팅 계획](../../../docs/PORTING_PLAN.md)에서 보류했던 최적화 패치 `0021`의 변경은 UE 통합본에 이미 들어 있다. **통합본에 `11`과 `0021`을 다시 적용하지 않는다.** TEN 최적화 폴더에 추가된 `0022`는 별도로 관리한다.

## Godot 분기 시점의 상태

이 절은 공통 기반 `01f6cc69b4`의 상태다. 이후에 구현한 [Phase P 애드온과 TEN 데모](../README.md)는 아래 UE 통합본을 복사한 뒤 패치 `0022`를 적용한 소스를 기준으로 한다.

- [플러그인](../plugin.gd)이 등록한 [제공자](../provider.gd)는 API 1, ID `ezcloth`, 우선순위 30으로 동작한다. [프리뷰 격자](../runtime/grid.gd)는 상체에 7열 × 9행을 배치하고 고정점에서 0%, 15%, 30% 떨어진 위치의 가중치를 각각 0, 0.5, 1로 계산한다.
- [검사기](../../../tests/check_addons.py)로 Godot 4.7.2에서 에디터 등록·해제·재등록과 애드온 설치 조합 8개를 확인했다. 각 조합에서 ODA 12클립·415샘플이 통과했다. UE 솔버, 실제 의상 변형과 본 매핑은 아직 Godot에 이식하지 않았다.

## UE 작업 순서

[MotionStudio Cloth 통합본](https://drive.google.com/drive/folders/1Md2So32_dG9I_1ZMx41mRPFu3s8kGGR4)의 기준은 `motion-cloth` 브랜치의 `ccdd8fe74ab388c4a730f92026c7f02ea9262725`다. 아래 두 계열은 패치 번호를 따로 매긴다.

| 계열 | 단계 | 변경과 확인 근거 |
| --- | --- | --- |
| MotionStudioCloth | `00–04` | 자동 SimMesh, 기존 스킨을 쓰는 본 매핑, 체인 중심선 회전 보정, 프리뷰 가이드와 CPU 계측을 추가했다. |
| MotionStudioCloth | `05–10` | 격자와 루트 고정점, 본 깊이에 따른 해상도, 정점 알파 편집과 표시, 2열 체인을 도입하고 Stretch 앵커 방향을 수정했다. |
| TEN 그래프 | SoftFloat v3 | 포니테일 6종과 트윈테일 3종의 본 매핑과 하강 동작을 조정했다. `03` ZIP의 TEN 그래프 15종과 `05` ZIP의 비교 영상을 함께 참조한다. |
| FemaleCharacterStudio | `0001–0020` | SIMD, 충돌 후보 처리, 스프링 계산과 Havok 비교 재생을 단계별로 검증했다. `08` ZIP의 `history/patches/`에 이력이 있다. |
| 두 계열의 합류 | `11` / `0021` · Phase O+Q | `MotionStudioClothModule.cpp`의 접촉 보정과 스키닝을 최적화했다. 통합본 변경 이력 15절에 따르면 최적화 결과를 가져와 `11`을 만들고 TEN 그래프 15종은 그대로 유지했다. |
| FemaleCharacterStudio | `0022` · Phase P | [TEN 최적화 폴더](https://drive.google.com/drive/folders/1Sc07pEt3Cl--pclpE8odKn2NEqReOa3f)에 별도로 올라온 패치다. ProceduralCloth의 입자 적분, 충돌 후보 순회, Stretch·Bend와 캡슐 충돌 계산을 변경하고 동등성 테스트를 추가했다. |

UE 소스를 확인할 때는 `01` ZIP의 통합 결과를 사용한다. 단계별 재현이 필요하면 별도 UE 기준본에서 `02` ZIP의 `00–10` 다음에 단독 패치 `11`을 적용한다. `11`과 `0021`은 같은 최적화를 서로 다른 기준에서 기록했으므로 패치 파일의 해시는 다르다. `0022`는 대상 소스 6개의 기준 버전을 대조한 뒤 별도로 검증해야 한다.

## 아카이브 대조 결과

- 통합 폴더 15개 파일 중 `00-README.md` 자체를 제외한 14개의 Drive SHA-256이 안내문과 일치했다. [매니페스트](https://drive.google.com/file/d/1r5O_CkwTFNcj_2_s6wOrRV0kjjDihzyr/view?usp=drivesdk)는 ZIP 8개의 내부 항목 2,272건과 단독 파일 5건으로 구성된다. ZIP 전체를 풀어 내부 파일을 모두 재검사하지는 않았다.
- `08` ZIP의 매니페스트 596건 중 로컬 작업본 594건의 SHA-256이 일치했다. 여기에는 패치 20개, `oda_rig_motions.json`, `baseline_phaseN.json`, `after_phaseO.json`이 포함된다. 로컬에 없는 두 파일은 `_logs/joint/phaseO/`의 `analyze.py`와 `build.py`다. 두 계측 JSON은 TEN 최적화 폴더의 사본과도 일치했다.
- UE 기록상 Phase O+Q에서 솔버 단위 테스트 4건과 Studio 테스트 2건이 통과했다. 갤러리 테스트는 엔진 초기화 중 종료됐다. Phase P 기록에는 솔버 테스트 5건이 통과했다고 적혀 있다. 이번 확인에서는 UE 빌드와 테스트를 다시 실행하지 않았다.

| 기준 파일 | SHA-256 |
| --- | --- |
| `manifest.csv` | `f32bf9ed41c0d31a53c640acc5feade7b426dc4c6d653a70d29b339b726fe75e` |
| `01-MotionStudioCloth-Source.zip` | `7b1eb27fc3f3b5a36582df1856e9a0ff04d0ef8176e8a2431bc0424750c0b919` |
| `11-phaseO-Q-cloth-module-opt.patch` | `e96d14caaecc0ac6d077b9a32e8b492a7f5426bc473acab09c9ed624b0c31261` |
| `0021-phaseo-q-correction-and-skin-opt.patch` | `4a6569c6b9c2130818ed99ab0cd9e2495de11fbe585519c60ab7892353b0f2f6` |
| `0022-phasep-aos-integrate-springs-and-collision.patch` | `af4a179b634542175161a9e308354f56a5b2ff988bf7408c42d631a2bfbdbe29` |
| `after_phaseP.json` | `5fdb9c63709682fa9a04245ae34eb04ac25f7a0c6f6f6fbf041e5fa5f97af4cf` |
| `01` 내부의 `MotionStudioClothModule.cpp` (매니페스트) | `a67eea07efbd219528877bd94bd42a30763794b64fcaef9d230a17c0c1fb063d` |
