# Motion Studio 웹 뷰어

## Countess 본 접촉 보정 (P2)

Godot에서 `LiveSolver.configure()` 후 `bone_mode = true`일 때 사용한다. 두 옵션의 기본값은 꺼짐이다. 캐릭터를 다시 설정하면 초기화된다. 지원하지 않는 캐릭터에 활성화를 요청하면 `false`를 반환한다.

```gdscript
solver.set_patch_contact(true, false)  # 국소 보정만
solver.set_patch_contact(false, true)  # 프레임 사이 교차 검사만
solver.set_patch_contact(true, true)   # 두 기능 함께 사용
solver.set_patch_contact(false, false) # 끄고 이력 해제
```

실시간 뷰어에서 사용하는 전체 `apply_tuning()` 입력에도 `local_patch_contact`, `swept_patch_contact` 불리언을 넣을 수 있다. 개별 전환에는 위 API를 사용한다.

- 국소 보정은 Countess Default 헤어의 본 6개와 Shogun 허리 천의 본 12개를 머리 구체와 허벅지 캡슐에서 최대 6 mm 밀어낸다.
- 이동 구간 검사는 각각 4쌍과 2쌍에 한정한다. 상대 이동이 1 cm 이상이고 양 끝점이 충돌체 밖일 때 최근접 시점을 추정해 최대 3 mm 보정한다. 회전하거나 양 끝 반경이 다른 캡슐에서는 근삿값이다. 탐색, 클립 변경, 리셋 시 이력을 끊는다.
- 화면에 쓰는 본의 위치만 바꾼다. SimMesh와 표면 매핑은 그대로 유지된다. 물리 입자나 모든 삼각형의 연속 충돌을 보장하지 않는다.

샘플 프로젝트 루트에서 `godot --headless --path . --script res://tests/patch_contact_test.gd -- <dist/live 절대경로>`로 모션별 검사를 실행한다. 메시 교차 비교는 `tests/export_display_contact.gd`의 출력 경로와 프레임 수 뒤에 선택적으로 `--stress`와 `--local`, `--swept`, `--both` 중 하나를 붙이고 `tools/check_display_contact.py`로 검사한다.

## 화면 전환

상단에서 두 화면을 전환한다.

- [NM 헤어 조정](http://127.0.0.1:18478/)에서 EVE·TACHY의 모션 41개와 GDScript 헤어 솔버를 실시간으로 조정한다. 반투명 버튼은 헤어와 속눈썹의 재질을 함께 바꾼다. 로컬 서버에는 마지막으로 저장한 튜닝 한 벌이 남는다.
- [파라곤·TEN 실시간 물리](http://127.0.0.1:18478/replay.html)에서 파라곤 5종은 영웅별 동작 3개를 사용하고 TEN 2종은 기존 달리기, 킥, 점프를 사용한다. 파라곤 원본을 준비하기 전에 비교용 ODA 파일을 지정한 경우 버튼에 ODA가 표시된다. 기본 모드에서는 Godot 웹 확장이 데스크톱과 같은 EzCloth C++ 소스를 실행한다. 스킨, 애니메이션, 제약 및 충돌체 입력을 읽고 브라우저 안에서 입자와 렌더 메시를 계산한다. 정지 상태에서 바람이나 중력을 바꾸면 동작의 첫 프레임부터 선택 지점까지 다시 계산한다.
- [기록 재생](http://127.0.0.1:18478/replay.html?mode=recorded)에서는 기존 Windows 기준 기록을 비교할 수 있다. 캐릭터와 동작은 주소에 유지된다. 예를 들어 `?id=countess_default&clip=1`은 카운테스의 두 번째 동작이다. 마우스 드래그로 회전하고 휠이나 핀치로 확대한다.

실시간 모드는 1/60초 고정 간격으로 계산한다. 한 번 그릴 때 최대 네 스텝까지 처리하므로 WebGL이 느린 장치에서는 진행 속도도 느려질 수 있다. 프레임 탐색은 한 번에 최대 여덟 스텝씩 복원한다. 좌우 바람은 월드 X축 가속도(m/s²)이고 중력은 원본 설정에 곱하는 배율이다. 물리 초기화는 두 값을 기본으로 돌리고 동작을 처음부터 시작한다.

실시간 화면의 µs는 직전 30회 물리 스텝의 평균이다. 브라우저 타이머의 해상도에 따라 개별 스텝이 0으로 측정될 수 있다. 기록 모드에서는 Windows 캡처 시점의 해당 스텝 시간을 표시한다. 둘 다 보조 체인이 있으면 그 비용도 포함한다. 입자 수와 와이어는 주 시뮬레이션 메시 기준이다. 각 동작의 첫 프레임은 초기화에 쓰며 측정에서 제외한다. NM 프로파일러는 헤어 뼈 적용 등까지 포함하므로 직접 비교하지 않는다.

실시간과 기록 재생 모두 파라곤 스튜디오의 재질 라이브러리, 셰이더 5종과 조명을 사용한다. 스킨별 재질 목록에 있는 UE5 베이크 맵과 공용 디테일 맵을 불러온다. 웹 텍스처는 일반적으로 최대 512px, 헤어 알파와 얼굴·속눈썹 알베도는 최대 1024px다. 알파 맵이 있는 모델에서만 반투명 전환을 제공한다. Gideon의 현재 재질 목록은 공용 맵과 색상값을 사용한다. TEN은 기존 재질과 조명을 유지한다.

## 망토 매핑 비교

[Sparrow Rogue 달리기와 본 표시](http://127.0.0.1:18478/replay.html?id=sparrow_rogue&clip=1&mapping=bone&bones=1)는 등 뒤에서 시작한다. 파라곤 실시간 화면에서 **표면**과 **본 스키닝**을 전환해도 EzCloth 입자와 재생 위치는 유지된다. 일시정지한 채 바꾸면 같은 프레임을 비교할 수 있다. **본 표시**는 주황색 본을, **시뮬레이션 메시**는 청록색 삼각망을 표시한다. Kawaii 체인은 사용하지 않는다.

- 기본 **표면**은 시뮬레이션 삼각형에서 렌더 정점으로 직접 전달한다. **본 스키닝**은 주변 입자에서 본 변환을 구하고 GPU에서 메시를 변형한다. 표시되는 매핑 시간은 CPU에서 변환을 계산한 시간이며 실제 GPU 렌더링 시간은 제외한다.
- [Making Dynamic Capes](https://chikarahonda.artstation.com/blog/62D9/making-dynamic-capes)의 세 체인과 [AnimVerlet 튜토리얼](https://github.com/chonjay21/AnimVerlet/blob/main/LKAnimNode_AnimVerlet_Tutorial.md)의 펼쳐진 천 배치를 참고했다. 이 프로젝트는 M08_Cloak에 상단 공통 본 2개, 좌우와 중앙에 각 6개씩 총 20개를 쓴다. 밑단으로 갈수록 간격을 줄인다. 칼라 고정점은 몸체 웨이트를 유지하고 정점마다 최대 4개의 가중치를 정규화한다.
- 망토의 두 공통 본은 어깨 너비에 걸친 입자를 사용한다. 분기 직후에는 양쪽 본의 회전을 중앙 본과 일부 공유하며 각 본의 위치는 해당 천 조각에 고정한다. 아래쪽은 독립적으로 휘어진다. 본 스키닝은 근사 방식이므로 깊은 접힘은 표면 모드와 차이가 날 수 있다.
- [Countess Shogun](http://127.0.0.1:18481/replay.html?id=countess_shogun&clip=1&mapping=bone)은 허리 천 4조각에 각각 5본을 쓴다. 다른 세 캐릭터는 기존 11본 설정을 쓴다. **갑옷 2단 / 4단**은 양쪽 어깨와 허리 갑옷의 사각 격자 분할을 바꾼다. **충돌체 표시**와 크기 조절은 기존 몸체 충돌체에 적용되며 바닥의 크기는 유지한다. 어깨 장식은 마지막 판을 따라가고, 헤어는 아래쪽 끝만 움직인다.
- 바닥 원판을 좌우로 드래그하면 캐릭터와 디버그 표시가 함께 회전한다. 그 밖의 영역은 카메라를 돌린다. 휠 또는 두 손가락으로 확대한다.

프로젝트 루트에서 Godot에 `--headless --path . --script res://addons/motion_studio_ezcloth/demo/web_debug/verify_mapping.gd -- <dist/live 절대경로>`를 전달하면 본 계층과 가중치, 두 방식의 입자 일치 여부, 정점 오차를 검사한다.

같은 명령의 스크립트를 `verify_shogun.gd`로 바꾸면 쇼군 2단·4단 갑옷의 고정점, 회전 제한, 허리 본 수와 헤어 가중치를 검사한다.

## 이브·타키와 함께 실행

NM의 `demo/web_debug/build_web.py`를 `--paragon`으로 실행하면 이미 내보낸 EzCloth 뷰어와 NM을 한 서버에서 사용할 수 있다. 환경 변수 `PARAGON_DIST`는 파라곤 배포 디렉터리, `WEB_VIEWER_OUT`은 별도의 NM 출력 디렉터리다. 원본 GLB와 fighter_motions.json은 프로젝트의 `local/nm`에 둔다. 웹용 GLB 두 개가 출력의 `dist/assets`에 있으면 `--skip-glb`를 사용할 수 있다.

NM의 `demo/web_debug/server.mjs`에 `WEB_VIEWER_DIST`를 NM 출력의 `dist`로, `WEB_VIEWER_TUNING_FILE`을 저장할 JSON으로, `PORT`를 18481로 지정하면 [통합 페이지](http://127.0.0.1:18481/)가 열린다. 상단 링크는 엔진을 전환하므로 임시 설정을 유지하려면 먼저 저장한다.

## 파라곤 모션 준비

1. UE 프로젝트에서 세 영웅의 원본 AnimSequence, SkeletalMesh, Skeleton을 원래 패키지 경로로 준비하고 PythonScriptPlugin을 활성화한다.
2. `EZCLOTH_PARAGON_EXPORT_CONFIG`를 UTF-8 JSON 파일의 절대 경로로 지정한다. 예를 들어 `{"out":"D:/motions","heroes":{"sparrow":{},"countess":{},"gideon":{}}}`로 설정하면 영웅별 `*.catalog.json`을 생성한다. 경로가 다르면 각 영웅에 `root`를 지정한다.
3. UE 5.6.1의 `UnrealEditor-Cmd.exe <프로젝트.uproject> -run=pythonscript -script=<native/export_paragon_motion_ue.py 절대경로> -unattended -nullrhi`로 목록을 추출한다. 이후 각 영웅에 `mesh`와 `clips`를 지정한다. `mesh`는 해당 스켈레탈 메시의 패키지 경로이고 `clips`는 같은 스켈레톤의 동작 세 개를 화면에 표시할 순서대로 담은 배열이다. 각 항목은 원본 `path`와 짧은 `label`을 사용한다.
4. `out`을 Godot 프로젝트의 `local/paragon_motions` 절대 경로로 바꿔 다시 실행한다. 영웅별 `sparrow.motion.json`과 `sparrow.motion.bin` 같은 쌍이 생성된다. 60Hz 기준으로 루트의 수평 이동을 제거하고 높이와 회전은 보존한다. 각 스킨은 이름으로 본을 연결하고 전용 장식은 부모 변환을 상속한다.
5. 웹은 `--capture`로 다시 빌드해 기록과 실시간 입력을 맞춘다. 데스크톱 데모는 시작할 때 해당 파일을 읽는다. 기존 ODA 벤치를 재현하려면 데스크톱에서 `-- --motion <ODA 파일>`을 사용한다. 웹에서 원본 모션이 없는 영웅에만 ODA 비교를 허용하려면 `EZCLOTH_ODA_MOTION`을 명시한다.

## 빌드와 실행

파라곤과 TEN은 같은 웹 빌드에 들어간다. 두 캐릭터 그룹을 빌드하려면 파라곤 스튜디오의 `runtime/sparrow_rogue.gd`와 `update_settings`를 지원하는 `runtime/cloth.gd` 및 네이티브 확장이 필요하다. 캐릭터 목록과 변환한 메시 파일은 프로젝트의 `local/paragon_characters/`에 둔다. 데스크톱의 `demo/paragon_ten.tscn`을 실행할 때는 `demo/sparrow_rogue.gd`, `runtime/cloth_history.gd`와 `addons/paragon_materials`도 필요하다.

이 디렉터리에서 PowerShell로 실행한다. Godot 4.7.2와 같은 버전의 Web 내보내기 템플릿, Python 3 및 `imageio-ffmpeg`, Node.js 24가 필요하다. 웹용 자산은 저장소 밖에 생성한다. NM 원본 폴더에는 `eve.glb`, `tachy.glb`, `stellarblade_fighter_motions.json`이 필요하다.

```powershell
$env:GODOT_BIN = 'D:/Github/GoDot-Engine/Godot_v4.7.2-stable_win64_console.exe'
$env:EZCLOTH_NM_ASSETS = 'D:/Github/GoDotProjects-worktrees/Godot-MotionStudio-NM/forge/Projects/Godot-MotionStudio/local/nm'
$env:EZCLOTH_WEB_OUT = 'D:/Github/output/MotionStudio/ezcloth-web'
# $env:EZCLOTH_ODA_MOTION = 'D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json'
$env:EZCLOTH_ROOT = 'D:/Github/output/MotionStudio/incoming/cloth'
$env:EZCLOTH_PATCHED = "$env:EZCLOTH_ROOT/phaseP"
. D:/SDK/emsdk/emsdk_env.ps1
py -3 -B build_wasm.py
py -3 -B build_web.py --capture
node server.mjs
```

웹 확장 빌드에는 SCons와 Emscripten이 필요하다. Windows에서 Emscripten 4.0.11로 검증했다. `em++`, `python`과 Node가 PATH에 있어야 한다. `EZCLOTH_ROOT/godot-cpp`의 소스와 패치된 btCloth 헤더를 사용한다. Windows 에디터의 확장 검색을 위해 두 Windows DLL도 로컬에 준비한다. 웹 빌드는 별도 `web-native` 디렉터리에서 진행한다.

`--capture`는 현재 프로젝트의 Windows 네이티브 DLL, TEN 모션과 프록시, 파라곤 캐릭터와 로컬 재질을 사용한다. 기존 기록을 재사용할 때는 이 옵션을 생략한다. GLB와 Godot 런타임을 이미 생성했다면 `--skip-glb --skip-godot`으로 웹 UI만 갱신할 수 있다. 실행 서버에는 빌드와 같은 `EZCLOTH_WEB_OUT`을 지정한다.

외부 공유에는 별도 포트로 `EZCLOTH_STATIC_ONLY=1`을 설정한 서버를 사용한다. 공유 주소는 파일 다운로드도 허용하므로 배포 권한이 있는 자료만 넣는다. 모바일 HTTPS 주소에서는 설정을 해당 브라우저에만 저장한다.

## 검사

```powershell
$project = (Resolve-Path '../../../..').Path
& $env:GODOT_BIN --headless --path $project --script res://addons/motion_studio_ezcloth/demo/web_debug/verify_replay.gd -- "$env:EZCLOTH_WEB_OUT/dist/replay"
& $env:GODOT_BIN --headless --path $project --script res://addons/motion_studio_ezcloth/demo/web_debug/verify_live.gd -- "$env:EZCLOTH_WEB_OUT/dist/live" "$env:EZCLOTH_WEB_OUT/dist/replay"
```

`tests/paragon_motion_test.gd`는 고정된 테스트 변환으로 스킨별 트랙 매핑과 불완전한 입력 거부를 검사한다. `verify_live.gd`는 데스크톱에서 실시간 경로를 사용해 21클립의 좌표, 바람 반응과 리셋 재현성을 검사한다. 브라우저에서는 정지 후 같은 프레임에서 바람과 중력을 조정하고 복원하여 전체 입자와 표시 메시의 해시 변화를 확인할 수 있다. 데스크톱과 WebAssembly 간의 비트 일치를 전제하지 않는다.

`nm/verify_web_viewer.gd`는 테스트 프로젝트의 `res://local/nm`에 NM 원본 세 파일이 있는 상태에서 실행한다. 헤어 카드의 고정과 분리, 속눈썹 재질 전환, 점프, 카메라, 튜닝 저장과 복원을 확인한다.

## 공통 본 매핑

`addons/motion_studio_ezcloth/native/bone_mapping.hpp`의 `EzClothBoneMap`이 본 변환을 계산한다. TEN은 입자와 바디 본의 쌍, 툰은 가중치가 있는 패치와 체인, 파라곤은 표면 패치 또는 삼각형, MMD는 체인과 지지점을 입력한다. 각 어댑터가 로드 시 바인딩을 구성하고 프레임마다 솔버의 현재 좌표를 전달한다. 물리 설정과 프로필은 기존 페이지에서 관리한다.

Windows 확장과 `build_wasm.py`로 생성한 웹 확장은 같은 소스 버전을 사용한다. MMD에서는 `sync_ezcloth_extension.py --bin-dir <motion_studio_ezcloth/bin>`으로 두 바이너리를 함께 복사한 뒤 에디터 임포트와 웹 내보내기를 실행한다. 이전 확장에는 `EzClothBoneMap`이 없으므로 새 스크립트와 함께 사용할 수 없다.

`godot --headless --path . -s res://tests/bone_map_switch.gd -- <dist/live>`로 동일한 뷰어 안에서 모델 9회 로드와 매핑 모드 전환을 검사한다. 모드를 바꿀 때 입자 좌표, 리그 본 개수와 렌더 메시의 스킨 연결을 확인한다.

## TEN 본 매핑과 CPU 비교

실시간 재생 화면의 **본 매핑 ON/OFF** 또는 `replay.html?id=ten_02&mapping=bone`으로 선택한다. 기존 표면 모드는 렌더 위치와 법선을 매번 다시 만든다. 본 모드는 로드 시 원본 바디 본과 입자 인덱스 쌍마다 보조 본을 만들고 정점의 두 가중치 분포를 4개 또는 8개 슬롯으로 나눈다. 매 스텝에는 원본 본 변환에 입자와 목표점 사이의 변위만 더한다. 별도 프록시가 없는 메시에는 물리 입력용 스키닝이 남는다.

`ten_skin.gd`가 일반 TEN JSON의 입자 본과 미리 제작된 툰 리그를 함께 처리한다. 원본 클립 전용 입력이나 리본은 자동 바인딩에서 제외한다. 본 출력은 표면 전송의 정점별 이동 제한, 바닥 보정과 법선 재계산을 그대로 재현하지 않는다.

프로젝트 루트에서 다음 명령으로 비교한다. 인수는 live 폴더, 반복 횟수, 클립별 최대 프레임, 모델 ID 순이다. live 폴더 옆 replay 폴더에 해당 모델의 .bin이 필요하다.

```text
godot --headless --path . -s res://tests/bone_mapping_bench.gd -- D:/Github/output/MotionStudio/ezcloth-layered-web/dist/live 2 240 ten_02 ten_03
```

모드 0은 표면, 1은 본이다. 표본은 워밍업과 클립 초기화를 제외하고 모드 순서를 교대로 바꿔 수집한다. `step_us`, `draw_us`, `total_us`는 각각 스텝, 그리기 준비, 두 구간 합계의 중앙값과 95백분위수다. GPU 실행과 초기 바인딩은 제외한다. 입자 해시와 모드 전환 시 복원한 표면을 비교하고, 15프레임마다 CPU에서 웨이트를 재구성해 정점 차이를 mm로 기록한다. 이 검증용 계산은 측정 구간 밖에 있다.
