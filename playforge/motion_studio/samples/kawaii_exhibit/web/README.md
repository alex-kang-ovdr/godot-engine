# KawaiiDemo · GrayChan과 Kano

Godot에서 [main.tscn](main.tscn)을 열고 F6으로 실행하거나 웹 데모를 실행합니다.
같은 장면에 GrayChan과 Kano가 각각 왼쪽과 오른쪽에 배치됩니다. 두 캐릭터는
Kawaii 애드온을 사용하며 각자의 Motion Studio 프로필과 물리 상태를 유지합니다.

| 캐릭터 | 동작 | 체인 | 시뮬레이션 본 |
| --- | --- | --- | --- |
| GrayChan | Run, Idle | Twintails, Fringe, Skirt, Tie | 41 |
| Kano | Run | BackHair, FrontSideHair, BeltAndRibbons, Skirt | 124 |

## 에셋 및 Motion Studio 데이터 준비

Godot 4.7.2와 Node.js를 사용합니다. 모델과 원본 그래프는 프로젝트의 `local/kawaii-map/`에만
저장합니다. 새 체크아웃에서는 아래 두 명령을 실행한 다음 장면을 엽니다.

```powershell
# Godot-MotionStudio 프로젝트 디렉터리
node addons/motion_studio_kawaii/web/prepare-models.mjs
node addons/motion_studio_kawaii/web/prepare-graphs.mjs
```

- `KAWAII_ASSETS`는 KawaiiPhysics v1.21.0 재구성 키트의 `.local-assets` 경로입니다.
  `ugc_kit/01_basic_hair/GrayChan.glb`의 Run에 `ue_export/anims/ThirdPersonIdle.glb`의
  Root 이하 본 트랙을 이름으로 연결합니다. Kano는 `ugc_kit/05_full_setup_kano/test_kano1.glb`를 그대로 사용합니다.
  두 GLB의 확장자를 `.bytes`로 지정해 런타임에서 직접 읽습니다.
- `KAWAII_DEMO`는 OVDR sandbox-game의 `KawaiiDemo` 디렉터리입니다. 검증한 소스는
  `ad0616a5`의 `MotionGraphs/Kawaii_07_GrayChan`과 `Kawaii_07_Kano`입니다.
  각 그래프에서 behavior, bt, character, layout, modifiers, st 문서 6개를 복사합니다.
  Godot은 st의 상태 이름과 순서, modifiers의 체인과 충돌 설정을 사용합니다.
  동작 전환은 수동이며 UE 행동 트리와 모든 전시 구역을 재현하지는 않습니다.
- 모델 및 그래프 원본은 Git에서 제외합니다. 웹 빌드의 PCK에는 시연용 두 모델과
  각 모델의 st, modifiers 데이터가 들어갑니다. 별도 배포 전 원본 사용 조건을 확인하세요.

## 실행과 조작

데스크톱 장면에서 1과 2로 캐릭터를 선택하고 3으로 나란히 보기를 전환합니다.
Tab은 동작 전환, C는 충돌체, Space는 재생 전환, 오른쪽 화살표는 한 프레임 진행입니다.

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
# 웹 서버 실행 후 Playwright와 Chromium이 설치된 환경에서 실행
node addons/motion_studio_kawaii/web/verify.mjs
# 별도 모델 불러오기 포함
node addons/motion_studio_kawaii/web/verify.mjs local/kawaii/01_basic_hair/GrayChan.glb local/kawaii/01_basic_hair/kawaii_modifiers.json
```

`PLAYWRIGHT_PATH`로 playwright 패키지 경로를, `CHROME_BIN`으로 Chrome 실행 파일을 지정할 수 있습니다.
`DEMO_URL`로 테스트 주소를 변경할 수 있으며 파일 입력은 127.0.0.1에서만 검사합니다.
빌드 로그와 1360px, 390px 화면 캡처는 `local/test-results/`에 저장됩니다.
