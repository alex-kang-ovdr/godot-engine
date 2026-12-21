# KawaiiDemo · GrayChan과 Kano

Godot에서 [main.tscn](main.tscn)을 열고 F6으로 실행하거나 웹 데모를 실행합니다.
같은 장면에 GrayChan과 Kano가 각각 왼쪽과 오른쪽에 배치됩니다. 두 캐릭터는
Kawaii 애드온을 사용하며 각자의 Motion Studio 프로필과 물리 상태를 유지합니다.

| 캐릭터 | 동작 | 체인 | 시뮬레이션 본 |
| --- | --- | --- | --- |
| GrayChan | Run, Idle | Twintails, Fringe, Skirt, Tie | 41 |
| Kano | Run | BackHair, FrontSideHair, BeltAndRibbons, Skirt | 124 |

## OVDR-18256 전시 맵

[최종 아카이브](https://drive.google.com/drive/folders/1qZw9NL5vifDghUXLTJF3h9BHh-aeQdDQ)는
클라이언트 `15d3f227`이 가리키는 sandbox-game `f81010b8` 기준입니다.
`KawaiiDemoConfig.lua`의 `C.Views`를 순서대로 읽어 7개 주제의 전시 63개,
리그 129개와 배경 부품 195개를 배치합니다. 기본 화면은 별도입니다.
에디터에서는 전체 배치를 볼 수 있고 실행 중에는 선택한 전시의 리그만 시뮬레이션합니다.
카메라는 전시 크기에 맞게 조정합니다.

- [감쇠](http://127.0.0.1:18486/?stage=6), [일반 캡슐과 테이퍼 캡슐](http://127.0.0.1:18486/?stage=20),
  [치마 관통 방지](http://127.0.0.1:18486/?stage=48), [Kano 전체 설정](http://127.0.0.1:18486/?stage=60)을 바로 열 수 있습니다.
- 전시 목록에서 고르거나 이전·다음 버튼을 사용합니다. `?stage=0`은 기본 화면이고 1~63은 원본 전시 순서입니다.
  비교 대상 선택 후 나란히 보기를 끄면 한 리그만 보입니다. 물리 미적용 기준 리그 6개는 설정 편집이 잠깁니다.
- 119개 Motion Studio v6 그래프에서 초기 상태, 클립, 속도와 모디파이어를 읽습니다.
  전시 안내 문구는 UE의 예시를 설명합니다. UE 행동 트리, 월드·공유 충돌, AnimNotify 외력,
  시퀀서의 동작이나 UE와의 프레임별 수치 일치까지 보장하지 않습니다.

## 에셋 및 Motion Studio 데이터 준비

Godot 4.7.2와 Node.js를 사용합니다. 프로젝트 루트에서 다음 입력을 준비합니다.

1. 비공개 아카이브의 `01-KawaiiDemo-data.zip`을 `local/ovdr-source/data/`에 풀어
   `KawaiiDemo/Lua`와 `KawaiiDemo/MotionGraphs`가 있는지 확인합니다.
   `KAWAII_DEMO`로 KawaiiDemo 폴더를 직접 지정할 수도 있습니다.
2. `04-KawaiiDemo-FBX.zip`의 FBX 7개를 `local/ovdr-source/fbx/`에 놓습니다.
   치마와 동작, 받침대, 보드, 표지판 3종을 변환합니다. FBX는 별도 내보내기 자료이며
   UE 애니메이션 키와 압축 결과의 일치는 확인되지 않았습니다.
   02의 UE 패키지와 03의 UE 검증 자료는 웹 빌드에 포함되지 않습니다.
3. `KAWAII_ASSETS`에 KawaiiPhysics v1.21.0 재구성 키트의 `.local-assets` 경로를 지정합니다.
   `ugc_kit/01_basic_hair/GrayChan.glb`, `ugc_kit/05_full_setup_kano/test_kano1.glb`,
   `ue_export/anims/ThirdPersonIdle.glb`, `ue_export/characters/S_Chain.glb`가 필요합니다.
   GrayChan에는 기존 Run 외에 Idle의 Root 이하 본 트랙을 이름으로 연결합니다.

```powershell
node addons/motion_studio_kawaii/web/prepare-models.mjs
node addons/motion_studio_kawaii/web/prepare-graphs.mjs
node addons/motion_studio_kawaii/web/prepare-gallery.mjs
godot --headless --path . --script res://addons/motion_studio_kawaii/web/cook_skirt.gd -- res://local/ovdr-source/fbx/SKM_Skirt.fbx res://local/ovdr-source/fbx/A_CheckSkirt.fbx
godot --headless --path . --script res://addons/motion_studio_kawaii/web/cook_props.gd
```

생성물은 `local/kawaii-map/`에 저장됩니다. 원본 및 변환 에셋과 빌드 결과는 Git에서 제외합니다.
웹 PCK에는 시연에 쓰는 모델과 설정 데이터가 포함됩니다. 재배포 전 각 자료의 사용 조건을 확인하세요.

## 실행과 조작

데스크톱에서 Q/E 또는 Page Up/Down으로 전시를 바꾸고 Home으로 돌아옵니다.
기본 화면의 1과 2는 캐릭터 선택, Tab은 동작 전환입니다. 전시에서는 1과 2 또는 Tab으로 비교 대상을 바꿉니다.
3은 나란히 보기, C는 충돌체, Space는 재생 전환, 오른쪽 화살표는 한 프레임 진행입니다.

웹 버전에는 동일한 버전의 Godot Web 내보내기 템플릿이 필요합니다. 실행 파일 경로는
`GODOT_BIN`, 포트는 `PORT`로 설정할 수 있습니다.

```powershell
node addons/motion_studio_kawaii/web/build.mjs
node addons/motion_studio_kawaii/web/server.mjs
```

[로컬 데모](http://127.0.0.1:18486/)를 열고 상단 뷰포트를 드래그해 회전합니다.
휠이나 두 손가락으로 확대합니다. 하단 버튼으로 조정할 캐릭터를 선택하고
**나란히 보기**를 해제하면 해당 모델만 표시합니다. 타임라인을 옮기면 첫 프레임부터
다시 계산합니다. HTML, CSS, 앱 JS 변경은 새로고침으로 적용됩니다. Godot 코드 및
모델 변경 시에는 빌드를 다시 실행합니다.

**Skirt → Tapered Capsule**을 켜면 선택한 체인의 일반 캡슐을 한쪽 반경이
원래의 65%인 테이퍼 캡슐로 바꾸고 충돌체를 표시합니다. 끄면 원본 형상으로 돌아갑니다.
선택한 체인에 일반 캡슐이 없거나 외부 파일을 열었을 때는 이 비교 옵션이 비활성화됩니다.

**GLB 열기**에서 모델 한 개와 Kawaii 설정 JSON 한 개를 함께 선택합니다.
설정이 내장된 GLB는 단독으로 열 수 있습니다. GLB는 64 MiB, JSON은 16 MiB까지
브라우저에서 읽습니다. **설정 저장**은 선택한 캐릭터의 수정된 프로필을 내려받습니다.
바람과 재생 속도, 디버그 표시는 테스트 전용입니다.

## 검증

```powershell
godot --headless --path . --script res://addons/motion_studio_kawaii/tests/map.gd
godot --headless --path . --script res://addons/motion_studio_kawaii/tests/gallery_physics.gd
godot --headless --path . --fixed-fps 60 --script res://addons/motion_studio_kawaii/tests/gallery.gd
# 웹 서버 실행 후 Playwright와 Chromium이 설치된 환경에서 실행
node addons/motion_studio_kawaii/web/verify-gallery.mjs
node addons/motion_studio_kawaii/web/verify.mjs
# 별도 모델 불러오기 포함
node addons/motion_studio_kawaii/web/verify.mjs local/kawaii/01_basic_hair/GrayChan.glb local/kawaii/01_basic_hair/kawaii_modifiers.json
```

`PLAYWRIGHT_PATH`로 playwright 패키지 경로를, `CHROME_BIN`으로 Chrome 실행 파일을 지정할 수 있습니다.
`DEMO_URL`로 테스트 주소를 변경할 수 있으며 파일 입력은 127.0.0.1에서만 검사합니다.
빌드 로그와 1360px, 390px 화면 캡처는 `local/test-results/`에 저장됩니다.
