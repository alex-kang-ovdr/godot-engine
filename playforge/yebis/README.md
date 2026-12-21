# PlayForge NPR Lab

Godot 4.7.2에서 [project.godot](project.godot)를 열고 F5로 [NPR Lab](demo/npr/lab.tscn)을 실행한다. 기본 렌더러는 Forward Mobile이다. 기존 [YEBIS Optical Lab](demo/yebis_optical_lab.tscn)은 해당 장면에서 F6으로 실행한다.

[선정 카탈로그](docs/npr/CATALOG.md) · [내재화 판단](docs/npr/PORTING.md) · [기존 검토 기록](NPR_MOBILE_REVIEW.md) · [에셋 출처](demo/assets/ASSET_CREDITS.md)

## T3 Code에서 실행

D:\Github 터미널에서 `.\GoDotProjects-worktrees\Godot-Refactoring-NPR\Run-NPR.cmd`를 실행하면 별도 Godot 창에 12번 마을이 열린다. 마지막에 장면 번호를 붙이면 원하는 장면으로 시작한다. 예를 들어 `.\GoDotProjects-worktrees\Godot-Refactoring-NPR\Run-NPR.cmd 14`는 선착장 장면을 연다. 로컬 자료가 없거나 번호가 유효하지 않으면 1번으로 시작한다. Godot 에디터에서 실행할 때는 프로젝트를 연 뒤 F5를 누른다.

## 조작

- 왼쪽 장면 목록과 숫자 1~9로 전환한다. 드래그로 모델을 돌리고 H로 패널을 감춘다. 조명 각도를 고정하려면 Animate light + pose를 끈다.
- Standard PBR로 기준 재질을 비교한다. Ink outline, Skin thickness, Energy correction, Manual light와 IBL은 해당 재질에서만 동작한다. YEBIS는 색보정과 품질에 따른 글레어를 적용한다.
- 우측에서 중립·따뜻한 주광원·차가운 주광원을 고른다. Windows에서 LUT 폴더를 고르고 Select look에서 프리셋을 선택하면 색보정이 켜진다. 예를 들어 Amplify / Base에서 BlueContrast를 선택한다. LUT / Off로 해제한다.
- 01~07은 기사·마법사, 피부, 외곽선, GGX, 애니메이션풍 초상, 재질 갤러리, 군중 장면이다. 08은 조명 비교, 09와 10은 로컬 Owl과 CiciToon이다. CiciToon 얼굴 버튼은 클로즈업을 전환한다. 구매 자료가 없을 때 로컬 장면은 비활성화된다.

- 11 Low poly grove는 나무·울타리·바위를 묶어 렌더링한다. 12 Painted village는 Standard PBR을 끄면 Unlit paint로 원화와 NPR 명암을 비교할 수 있다. 13 Print patterns는 점·선·연필 패턴을 같은 크기의 구체에 적용한다.

- 14 Tidal cove에서 Animate light + pose로 파도와 배를 멈추고 Contact foam으로 배·바위 주변의 포말을 비교한다. Standard PBR은 정적인 수면을 사용한다.
- 15 Cel print trio는 왼쪽부터 애니메이션풍, 망점 인쇄, 수채화풍이다. Ink outline과 Ink width를 조절해 세 표현을 비교한다.
- 16 Fairy kingdom은 탑·꽃·바위를 배치한 장면이다. 17 Cartoon house는 외벽과 지붕의 경계, 창틀과 외곽선을 드래그로 돌려 볼 수 있다.

- 18 Hidden outline은 벽 뒤에 가려진 기사만 강조한다. Solid highlight로 채움 강도를 바꾸고 Show mask로 가려진 부분(주황)과 보이는 부분(초록)을 구분한다.
- 19 Crosshatch는 기사에만 빗금 효과를 적용한다. Larger hatch로 색상을 살린 굵은 패턴을 비교한다. 18·19의 Mask / Half와 Full은 마스크 해상도를 전환하며 Effect off는 마스크 뷰포트를 제거한다. 19의 Material only는 개별 재질에서만 빗금을 그린다.
- 20 Polyart hero와 21 Modular outfits에서 Alternate gear 또는 Alternate outfit으로 같은 골격에 다른 조합을 입힌다. Compare both는 서로 다른 두 조합을 나란히 보여 준다. 드래그로 뒤를 확인하고 Animate light + pose로 어깨 움직임을 멈출 수 있다.

## P1 로컬 샘플 준비

UE 5.6과 로컬 구매 자료가 있는 Windows PC에서 프로젝트 루트 기준으로 실행한다. 변환물은 기본 APK에서 제외된다. 11~21은 장면 목록에서 선택한다.

```powershell
./tests/npr/environment/run_export.ps1
./tests/npr/patterns/run_export.ps1
./tests/npr/amplify/run_export.ps1
./tests/npr/coast/run_export.ps1
./tests/npr/fairy/run_export.ps1
./tests/npr/house/run_export.ps1
./tests/npr/selection/run_export.ps1
./tests/npr/polyart/extract.ps1
./tests/npr/modular/run_export.ps1
& 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe' --path . --rendering-method mobile -s res://tests/npr/ports.gd
& 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe' --path . --rendering-method mobile -s res://tests/npr/next_ports.gd
& 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe' --path . --rendering-method mobile -s res://tests/npr/final_ports.gd
& 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe' --path . --rendering-method mobile --disable-vsync -s res://tests/npr/selection_bench.gd
```

[11~13번](tests/npr/ports.gd), [14~17번](tests/npr/next_ports.gd), [18~21번 검사](tests/npr/final_ports.gd)는 인스턴스 수와 렌더링 차이를 확인하고 results/port_*.png를 저장한다. Amplify의 기본 입력은 demo/npr/private/amplify이며 NPR_AMPLIFY_LUT로 대체할 수 있다.

## 구조 및 검증

- [재질 팩토리](addons/playforge_npr/materials.gd)와 [셰이더](addons/playforge_npr/shaders/npr.gdshader)는 엔진 소스 변경 없이 작동한다. [수동 경로](addons/playforge_npr/shaders/unlit.gdshader)는 단일 주광원과 근사 큐브맵을 사용한다. 피부 산란·GGX 보정은 실시간 근사다.
- [벤치마크](tests/npr/bench.gd)는 6개 장면 전후 쌍과 1·10·30·50명 × 외곽선 × YEBIS 조합으로 28개 케이스를 측정한다. HUD 버튼은 짧은 측정 결과를 user://npr_benchmark.json에 저장한다.
- 최초 실행 전 에디터에서 가져오기를 마친다. PowerShell 7에서 `./tests/npr/verify.ps1 -Full`로 3개 렌더러 캡처, 기능별 화면 변화, 정면 백색 환경 18개 조합, 전체 벤치마크를 실행한다. 전체 측정은 케이스당 준비 120프레임 후 600프레임씩 3회다. GPU 계측이 안 되면 null로 남긴다.
- 로컬 샘플을 다시 만들려면 UE 5.6이 설치된 PC에서 [Owl 변환](tests/npr/owl/run_export.ps1)과 [CiciToon 변환](tests/npr/cici/run_export.ps1)을 실행한다. `./tests/npr/verify.ps1 -LocalSamples`로 구매 샘플과 LUT 검사를 추가한다. 경로는 각 스크립트와 NPR_COLORAMA 환경 변수로 지정한다.
- [Android 빌드](tests/npr/export_android.ps1)는 Godot 4.7.2 Android 템플릿, SDK, JDK 17을 사용한다. 기본 결과는 results/npr.apk다. 저장소에는 캐시와 측정 출력, 구매 자료를 포함하지 않는다.

