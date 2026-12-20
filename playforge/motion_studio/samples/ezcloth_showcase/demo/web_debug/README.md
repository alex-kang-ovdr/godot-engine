# Motion Studio 웹 뷰어

상단에서 두 화면을 전환한다.

- [NM 헤어 조정](http://127.0.0.1:18478/)에서 EVE·TACHY의 모션 41개와 GDScript 헤어 솔버를 실시간으로 조정한다. 반투명 버튼은 헤어와 속눈썹의 재질을 함께 바꾼다. 로컬 서버에는 마지막으로 저장한 튜닝 한 벌이 남는다.
- [파라곤·TEN 실시간 물리](http://127.0.0.1:18478/replay.html)에서 파라곤 5종과 TEN 2종의 달리기, 킥, 점프를 선택한다. 기본 모드에서는 Godot 웹 확장이 데스크톱과 같은 EzCloth C++ 소스를 실행한다. 스킨, 애니메이션, 제약 및 충돌체 입력을 읽고 브라우저 안에서 입자와 렌더 메시를 계산한다. 정지 상태에서 바람이나 중력을 바꾸면 동작의 첫 프레임부터 선택 지점까지 다시 계산한다.
- [기록 재생](http://127.0.0.1:18478/replay.html?mode=recorded)에서는 기존 Windows 기준 기록을 비교할 수 있다. 캐릭터와 동작은 주소에 유지된다. 예를 들어 `?id=countess_default&clip=1`은 킥이다. 마우스 드래그로 회전하고 휠이나 핀치로 확대한다.

실시간 모드는 1/60초 고정 간격으로 계산한다. 한 번 그릴 때 최대 네 스텝까지 처리하므로 WebGL이 느린 장치에서는 진행 속도도 느려질 수 있다. 프레임 탐색은 한 번에 최대 여덟 스텝씩 복원한다. 좌우 바람은 월드 X축 가속도(m/s²)이고 중력은 원본 설정에 곱하는 배율이다. 물리 초기화는 두 값을 기본으로 돌리고 동작을 처음부터 시작한다.

실시간 화면의 µs는 직전 30회 물리 스텝의 평균이다. 브라우저 타이머의 해상도에 따라 개별 스텝이 0으로 측정될 수 있다. 기록 모드에서는 Windows 캡처 시점의 해당 스텝 시간을 표시한다. 둘 다 보조 체인이 있으면 그 비용도 포함한다. 입자 수와 와이어는 주 시뮬레이션 메시 기준이다. 각 동작의 첫 프레임은 초기화에 쓰며 측정에서 제외한다. NM 프로파일러는 헤어 뼈 적용 등까지 포함하므로 직접 비교하지 않는다.

재생용 재질은 간소화한 색상과 최대 512px의 텍스처를 사용한다. 알파 카드가 있는 모델에만 반투명 전환을 제공한다. Gideon과 TEN 두 모델은 기본 색상을 사용한다.

## 빌드와 실행

파라곤과 TEN은 같은 웹 빌드에 들어간다. 두 캐릭터 그룹을 빌드하려면 파라곤 스튜디오의 `runtime/sparrow_rogue.gd`와 `update_settings`를 지원하는 `runtime/cloth.gd` 및 네이티브 확장이 필요하다. 캐릭터 목록과 변환한 메시 파일은 프로젝트의 `local/paragon_characters/`에 둔다. 데스크톱의 `demo/paragon_ten.tscn`을 실행할 때는 `demo/sparrow_rogue.gd`, `runtime/cloth_history.gd`와 `addons/paragon_materials`도 필요하다.

이 디렉터리에서 PowerShell로 실행한다. Godot 4.7.2와 같은 버전의 Web 내보내기 템플릿, Python 3 및 `imageio-ffmpeg`, Node.js 24가 필요하다. 웹용 자산은 저장소 밖에 생성한다. NM 원본 폴더에는 `eve.glb`, `tachy.glb`, `stellarblade_fighter_motions.json`이 필요하다.

```powershell
$env:GODOT_BIN = 'D:/Github/GoDot-Engine/Godot_v4.7.2-stable_win64_console.exe'
$env:EZCLOTH_NM_ASSETS = 'D:/Github/GoDotProjects-worktrees/Godot-MotionStudio-NM/forge/Projects/Godot-MotionStudio/local/nm'
$env:EZCLOTH_WEB_OUT = 'D:/Github/output/MotionStudio/ezcloth-web'
$env:EZCLOTH_ODA_MOTION = 'D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json'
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

`verify_live.gd`는 데스크톱에서 실시간 경로를 사용해 21클립의 좌표, 바람 반응과 리셋 재현성을 검사한다. 브라우저에서는 정지 후 같은 프레임에서 바람과 중력을 조정하고 복원하여 전체 입자와 표시 메시의 해시 변화를 확인할 수 있다. 데스크톱과 WebAssembly 간의 비트 일치를 전제하지 않는다.

`nm/verify_web_viewer.gd`는 테스트 프로젝트의 `res://local/nm`에 NM 원본 세 파일이 있는 상태에서 실행한다. 헤어 카드의 고정과 분리, 속눈썹 재질 전환, 점프, 카메라, 튜닝 저장과 복원을 확인한다.
