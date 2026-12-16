# Material Lab Gallery

Godot 4.7.2에서 `demo/gallery.tscn`을 실행하세요. 배포된 갤러리 ZIP은 압축을 풀고 project.godot을 열면 F5로 시작합니다. 저장소에서는 상위 엔진 폴더의 Run-MaterialLab-Gallery.cmd를 실행합니다. 기존 10종 PoC는 demo/material_lab_poc.tscn과 Run-MaterialLab.cmd에서 그대로 사용합니다.

**Add-ons 27**과 **Samples 46** 탭에서 이름을 검색하거나 목록을 선택합니다. 화면을 좌우로 드래그해 회전합니다. 하단 슬라이더로 효과를 조절하고 Auto rotate로 자동 회전을 켭니다. 실행 인자 `-- --material=MF_ThinFilm_TechArt`처럼 ID로 직접 시작할 수도 있습니다.

## 범위

- 애드온은 [독립 설치 및 API 설명](addons/playforge_material_lab/README.md)과 [ID 목록](addons/playforge_material_lab/ids.gd)을 제공합니다.
- [샘플 ID 목록](samples/ids.gd)에서 1~17은 개별 표면 셰이더, 18~40은 팔레트·물성·절차적 패턴을 조합한 스타일 연구, 41~46은 마네킹·망토·몬스터 표면·펫·LUT 연구입니다. `preload("res://samples/library.gd").create(id, 0.45)`로 재질을 가져옵니다.
- 카탈로그의 식별자는 대조용입니다. 모든 시연은 자체 생성한 도형·관절 모델과 재질을 사용합니다. 원본 메시, 리그, 텍스처, 개별 인스턴스 전체와 외부 플러그인은 포함하지 않습니다. 발광·오디오 반응 등의 데모는 시간과 슬라이더로 구동됩니다. 캐릭터 묶음은 대표 재질 효과만 다룹니다.
- Skin으로 20본 스키닝 모델을 전환하고 YEBIS로 후처리 끄기·분할·켜기를 비교합니다. 같은 저장소 계열의 playforge/yebis 호환 화면 셰이더와 playforge/npr의 공통 셰이더 함수를 사용합니다. 상용 SDK와의 동등성은 검증하지 않았습니다.

## 저장소에서 재검증

Godot 콘솔 실행 파일을 `godot`으로 지정한 환경에서 프로젝트 루트 기준으로 실행합니다. 이미지 검사는 Python과 Pillow를 사용합니다.

```powershell
python tools/build_gallery.py
python tools/run_gpu.py tests/gallery.gd --resolution 480x270
python tests/check_gallery.py
python tools/package_gallery.py (Get-Command godot).Source
```

검사는 카탈로그 순서와 ID 73개, 조절값 0.45와 0.83에서 캡처한 146장, 빈 화면·중복·변화 여부, 로그 오류 및 경고를 확인합니다. 패키지 검사는 임시 프로젝트에 애드온만 설치한 뒤 독립 실행, 갤러리 검색·전환·슬라이더와 양발 위치, 기존 PoC 10종을 확인합니다. 검토 DB는 변경하지 않습니다.


## 품질과 성능 재검증

Windows의 별도 데스크톱에서 다음 명령을 실행합니다. 다른 Godot 경로는 --godot으로 지정합니다.

```powershell
python tools/run_gpu.py tests/quality.gd
python tools/run_gpu.py tests/engine_gpu.gd
python tools/run_gpu.py tests/batching.gd --resolution 480x270
python tools/run_gpu.py tests/benchmark.gd
./tools/build_android.ps1
./tools/build_android.ps1 -Benchmark
```

2026-12-16 RTX 4070 Laptop GPU에서 항목당 48프레임을 측정했습니다. 73개 항목의 드로우콜 합계는 492회에서 156회로 줄고, 항목별 GPU 시간 중앙값은 0.033ms에서 0.044ms로 늘었습니다. 별도 실행 간 편차가 있어 속도 향상을 확정할 수 없습니다. 일반 빌드에서 정적 모델 일괄 렌더링은 lab_instancing 기능 태그로 켭니다. 스키닝 모델은 제외합니다.

Android 벤치마크 앱은 실행 시 두 모드를 차례로 측정하고 종료합니다. 실기기 결과는 아직 없습니다. 앱 종료 후 tools/import_android.ps1로 수집합니다. 웹 리포트는 15초마다 측정 상태를 읽으며 Android 결과가 없으면 Windows 측정 환경을 표시합니다.

## 레퍼런스 대조

로컬 카탈로그의 첫 번째 자료와 조절값 0.45의 갤러리 결과를 대조했습니다. M_Character_Hair_MASTER의 원본 구에는 불규칙한 가닥 사이로 반사가 나뉩니다. 샘플은 구리색 세로 결 위에 밝은 띠가 연속되어 가닥별 투명도와 반사 분포에 차이가 있습니다. Accessories_Capes의 자료는 회색 체크 구여서 샘플의 청색 천, 테두리, 바람 변형을 판정할 근거가 부족합니다. 동일 조명·포즈의 원본 렌더가 필요합니다. 피부와 눈의 원본 일치도도 미확인입니다.
