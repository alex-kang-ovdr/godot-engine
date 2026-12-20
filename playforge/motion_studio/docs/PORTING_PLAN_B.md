# UE Motion Studio를 Godot 애드온으로 옮기는 계획

2026-12-20 · Godot 4.7.2 · 기준 `origin/PlayHub-Platform`의 `f1c8a64866`

## 결정

기존 Motion Studio의 **코어와 브리지 플러그인 분리 방식**을 유지한다. Godot 프로젝트 한 개가 재생과 프리뷰를 맡고, NM·Kawaii·ezCloth를 각각 독립 애드온으로 설치한다. 에디터에서 활성화한 기능만 다음 실행에 등록한다. 실행 중의 체크박스는 현재 프리뷰에만 적용한다. 에디터, 런타임, 네이티브 솔버의 교체 범위가 서로 다르므로 세 층을 분리한다.

현 단계에서 검증할 수 있는 범위는 등록·해제, 모션 입력, 기능별 프리뷰다. UE 전체 프로젝트 빌드, 상용 SDK 연동, 리타기팅, 실물 캐릭터 비교 및 성능 동등성은 후속 단계다.

## UE 쪽 근거와 이관 경계

| 기능 | 확인한 구조 | Godot에 옮길 범위 |
|---|---|---|
| ezCloth | `MotionStudioClothModule.cpp`의 `StartupModule`에서 `ModifierTypes`와 `ClothEffectTypes`에 등록하고 `ShutdownModule`에서 두 키를 해제한다. 실제 인스턴스는 `FEzClothStaticInstance::Create`가 만든다. | 문서의 `EzCloth.StaticMesh` 식별자와 버전을 보존한다. 프리뷰 어댑터, 바인딩 데이터, 솔버를 분리한다. |
| Kawaii | UE 작업 기록상 `KawaiiPhysics`가 계산하고 `MotionStudioKawaii`가 Studio에 연결한다. 로컬 변환기의 `kawaiiPhysicsChains`에서 본 이름, 감쇠, 강성, 각도와 반경 필드를 확인했다. | 체인 설정을 Resource로 변환한다. 헤어·치마용 본 변형과 충돌 처리를 분리한다. |
| NM | UE 작업 기록에 `MotionStudioNM`이 있고 Over Smash의 전신 피격과 발 디딤은 `MotionRuntime.cpp`, 그래프와 게임 Lua에도 걸쳐 있다. | NaturalMotion 사례를 참고한 능동 물리 동작을 이식한다. 전용 라이브러리 사용 여부는 미확인이다. 판정·피격 이벤트와 시각적 균형 회복을 분리한다. |

로컬 확인 근거는 `FemaleCharacterStudio-2026-12-20/history/patches/0011-phaseg-edge-simd-experiment.patch`의 3587행 부근, `export_oda_motions.py`, `cloth_kawaii.py`, `vision_model.py`다. Kawaii와 NM의 UE 모듈 전체 소스 및 등록 함수는 이 PC에서 직접 확인하지 못했다.

- [모션 스튜디오 Cloth 연동 방안 검토](t3-thread://v2/b06387cd-9c81-4245-8bb1-828902b8f24d/ab22da2a-383c-4338-969e-a6af167080b2)에서 UE 브리지 구조와 [이관 아카이브](https://drive.google.com/drive/folders/1Md2So32_dG9I_1ZMx41mRPFu3s8kGGR4)를 확인했다. 아카이브 내용은 수령 때 manifest와 재대조한다.
- [Motion Studio 기반 Over Smash 리마스터 샘플](t3-thread://v2/b06387cd-9c81-4245-8bb1-828902b8f24d/36e2f48b-5092-4161-9747-1afb788b291f)의 `ChangeHistory/bundles/0001.zip`은 게임 패치 9개와 Studio 패치 2개의 출처다. 첫 Studio 패치가 누적본이므로 적용 기준을 먼저 확인한다.

## 구현 배치와 실행 순서

프로젝트 기준 경로는 `forge/Projects/Godot-MotionStudio/`다. 공통 변경은 `Godot-MotionStudio`에서 관리한다. `ezCloth`는 이 브랜치의 공통 기반을 이어받아 해당 애드온을 개발한다. Rally On의 동명 애드온 및 기존 웹 Motion Studio와 분리한다.

| 상대 경로 | 현재 동작 | 후속 개발 |
|---|---|---|
| `core/oda_motion.gd` | ODA v1 검증, 기준 포즈 변환, 보간 | 그래프 문서 입출력, 스키마 변환과 원본 필드 보존 |
| `studio/preview.gd` | 클립 재생·탐색, 3D 본 표시, 제공자 검색과 순서 결정 | Skeleton3D 연결, Inspector, 고정 시간 간격의 비교 재생 |
| `addons/motion_studio_nm/` | 평지 기준 양발 접촉 표시, 진입 2cm·이탈 4cm | 지면 질의, 4방향 피격, 가드, 골반·다리 반응 및 재접지 |
| `addons/motion_studio_kawaii/` | 5구간 샘플 체인의 감쇠·길이·각도 제한 | 실제 KP 본, 충돌체, 체인 간 제약과 월드 감쇠 |
| `addons/motion_studio_ezcloth/` | 7×9 기준 격자와 고정점 거리별 흑백 가중치 | 이식 솔버, 표면·본 바인딩, 충돌과 프리셋 |
| `tests/` | 에디터 등록 왕복, 설치 조합 8개, 모션·기능 검증 | 캐릭터별 비교 로그, 수치 회귀 검사와 패키지 검사 |

1. UE의 `.uplugin`과 모듈 수명주기는 Godot의 `plugin.cfg`와 [EditorPlugin](https://docs.godotengine.org/en/stable/classes/class_editorplugin.html)으로 대응한다. [공식 Autoload 등록 방식](https://docs.godotengine.org/en/stable/tutorials/plugins/editor/making_plugins.html#registering-autoloads-singletons-in-plugins)을 사용한다. 플러그인 해제 후 폴더를 지운다. 경로와 UID 모두 확인하고 자기 소유 등록만 해제한다.
2. `provider.gd`는 런타임 그룹 `motion_studio_features`에 참여한다. `describe()`가 API 버전, ID, 표시명, 우선순위, 구현 스크립트를 반환한다. 호스트는 API 1을 지원하고 중복 ID는 한 번만 등록한다. 제공자는 계산 상태를 공유하지 않는다. 프리뷰마다 효과 인스턴스를 생성한다.
3. 현재는 기본 포즈를 읽고 NM(10), Kawaii(20), ezCloth(30) 순서로 가이드를 그린다. 클립 전환·탐색·기능 전환 시 이전 프레임 상태를 초기화한다. 입력을 다시 열 때 실패하면 기존 문서를 유지한다.
4. 실물 캐릭터 단계에서는 애니메이션 → NM 전신 자세 → Kawaii 또는 ezCloth의 본 보정 → 표면 변형 → 디버그 표시 순서로 적용한다. [SkeletonModifier3D](https://docs.godotengine.org/en/stable/classes/class_skeletonmodifier3d.html)로 본 변경을 적용하고, 같은 본 체인의 두 솔버 동시 쓰기를 거부한다. 서로 다른 체인의 실행은 허용한다. 비활성 기능의 설정과 알 수 없는 문서 필드는 재저장 때도 보존한다.
5. GDScript로 기능 경계와 기준 입력을 먼저 고정한다. C++ 솔버가 필요하면 UE 의존부와 수학·제약 계산부를 분리하고 [godot-cpp GDExtension](https://docs.godotengine.org/en/stable/tutorials/scripting/cpp/gdextension_cpp_example.html)으로 감싼다. 플랫폼별 빌드와 라이선스를 검증하고 바이너리 미지원 시 해당 제공자만 끈다. 에디터 모듈은 배포 실행에 요구하지 않는다.

## 이관 자료 관리

- 두 워크트리 밖의 `D:\Github\output\MotionStudio\incoming\` 아래에 `cloth/`, `kawaii/`, `nm/`을 나눠 원본과 해시를 보관하는 방안을 권장한다. 이 디렉터리는 수령 시 만든다. 기존 `D:\Github\output\FemaleCharacterStudio-2026-12-20`은 읽기 전용 입력으로 사용한다. `local/`과 `captures/`는 Git에서 제외한다.
- UE `Sandbox/StudioPlugins/MotionStudioCloth/`의 등록 코드와 `Plugins/ProceduralCloth/`의 솔버 코드를 구분한다. `.uasset`, `.hkt`, UE 전용 DLL과 패치를 Godot 런타임에 직접 복사하지 않는다. 재배포가 허용된 변환본만 선별한다.
- ODA의 `refPoseCm`만 `(x,z,-y) × 0.01`로 바꾼다. `lt`는 기준 골반 높이를 곱하고 `q`는 내보낸 월드 회전 차이를 그대로 보간한다. GLB는 이미 미터 단위다. 메타데이터의 `radiusCm` 등 별도 cm 필드만 변환한다.
- ezCloth 원본은 단계 00~10과 최적화 0001~0020을 구분한다. 추가 0021은 기준 파일과 해시 확인 전 적용을 보류한다. TEN 헤어 9종의 본 매핑·SoftFloat v3를 구형 Surface 설정으로 덮지 않는다. 치마 8종·장발 2종은 별도 프로필로 대조한다.

## 단계별 완료 조건

| 단계 | 작업 및 통과 기준 |
|---|---|
| 0 · 현재 | Godot 4.7.2 에디터에서 각 플러그인을 켜기 → 끄기 → 다시 켜기 순서로 검증한다. 설치 조합 8개에서 ODA 12클립·415개 샘플을 검사한다. |
| 1 · 공통 | UE 그래프 1종을 불러오고 다시 저장해 미지원 필드 보존을 확인한다. 동일 캐릭터 2개가 독립적으로 재생되고 탐색·리셋 뒤 잔류 변형이 없어야 한다. |
| 2 · ezCloth | 중앙 기준 2열 체인 → 치마·망토 → TEN 9종 순서로 도입한다. 고정점 이동, 가중치 0·15·30% 지점의 0·0.5·1, 본 수와 표면 바인딩, 관통 및 하강 시 과도한 접힘을 비교한다. |
| 3 · Kawaii | 동일 리그에 체인을 복원하고 고정 길이·각도·충돌을 확인한다. 같은 모션과 카메라에서 Kawaii, ezCloth Surface, ezCloth Bones를 비교한다. |
| 4 · NM | 약한 가드, 강타, 비가드, 4방향 피격에서 접촉·재디딤·균형 복귀·재방어를 검증한다. 이동과 공격 판정은 게임 권한을 유지하고 시각 반응의 ON/OFF로 결과가 달라지지 않아야 한다. |
| 5 · 통합 | 고정된 샘플, 워밍업, 프레임 수에서 CPU P50/P95, 최대 변위, 관통과 오류를 기록한다. 에디터 없는 배포본과 애드온 누락 조합을 재검사한다. 최신 트렁크와 전체 QA 게이트를 통과한 후 통합한다. |

기준값은 대상 하드웨어에서 다시 측정한다. 이전 UE 성능 수치를 Godot 합격값으로 사용하지 않는다. 실패 시 해당 애드온을 비활성화하고 공통 재생과 원본 데이터가 보존되는지 확인한다.
