# Kawaii Physics 웹 데모

상단 Godot WebGL 2 뷰포트에서 드래그로 회전하고 휠이나 두 손가락으로 확대합니다.
하단에서 동작과 체인을 고르고 물리 설정을 바꿉니다. 스커트의 Tapered Capsule을 보려면
물리를 켜고 **디버그 표시 → 충돌체**를 선택합니다. 타임라인을 옮기면 첫 프레임부터
물리를 다시 계산한 뒤 선택한 프레임에 정지합니다.

**GLB 열기**에서 모델 한 개와 Kawaii 설정 JSON 한 개를 함께 선택합니다.
Kawaii 설정이 내장된 GLB는 단독으로 열 수 있습니다. GLB는 64 MiB, JSON은 16 MiB까지
브라우저 안에서 읽습니다. **설정 저장**은 현재 프로필을 `kawaii_modifiers.json`으로
내려받습니다. 바람, 재생 속도와 디버그 표시는 테스트 전용입니다.

## 실행

Godot 4.7.2와 같은 버전의 Web 내보내기 템플릿, Node.js가 필요합니다.
Motion Studio 프로젝트 디렉터리에서 실행합니다. Godot 실행 파일은 `GODOT_BIN`으로 지정할 수 있습니다.

```powershell
node addons/motion_studio_kawaii/web/build.mjs
node addons/motion_studio_kawaii/web/server.mjs
```

[로컬 데모](http://127.0.0.1:18486/)를 엽니다. 포트는 `PORT`로 변경할 수 있습니다.
빌드는 애드온 런타임, 데모 스크립트와 웹 장면만 별도 프로젝트로 내보냅니다.
결과물은 `local/kawaii-web/`에 생성됩니다. HTML, CSS, 앱 JS 변경은 새로고침으로
반영되고 Godot 코드 변경은 웹 빌드를 다시 실행해야 합니다.

## 자동 검증

서버가 실행 중일 때 Playwright와 Chromium이 설치된 환경에서 실행합니다.
별도로 설치한 경우 `PLAYWRIGHT_PATH`에 playwright 패키지 경로를,
`CHROME_BIN`에 Chrome 실행 파일 경로를 지정합니다.

```powershell
node addons/motion_studio_kawaii/web/verify.mjs
node addons/motion_studio_kawaii/web/verify.mjs local/kawaii/01_basic_hair/GrayChan.glb local/kawaii/01_basic_hair/kawaii_modifiers.json
```

첫 명령은 내장 모델 재생, 한 프레임 이동, 탐색, 물리와 디버그 조작, JSON 저장,
1360px 및 390px 레이아웃을 검사합니다. 두 번째는 로컬 모델과 설정을 읽고 내장 모델로
복귀하는 과정도 확인합니다. `DEMO_URL`로 테스트 주소를 지정할 수 있습니다.
파일 입력 검사는 127.0.0.1에서만 실행합니다. 빌드 로그와 화면 캡처는
`local/test-results/`에 저장됩니다.
