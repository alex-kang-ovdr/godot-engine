# Cutting Lab 실시간 중계

Node.js 22에서 이 폴더를 작업 디렉터리로 사용합니다.

```powershell
npm ci --ignore-scripts
npm test
$env:CUTTING_ALLOW_LOCAL = '1'
$env:PORT = '18931'
node server.mjs
```

상태 확인은 `GET /healthz`, WebSocket 연결은 `/live`를 사용합니다. 기본 포트는 8080입니다. 기본 허용 Origin은 `https://playhub-dev-2611.web.app`입니다. 로컬 검사에서만 `CUTTING_ALLOW_LOCAL=1`로 설정하면 명시적인 포트가 있는 HTTP localhost와 127.0.0.1도 허용합니다. Origin 검사는 사용자 인증을 제공하지 않습니다.

Cloud Run에는 이 폴더를 빌드 컨텍스트로 지정합니다. 세션과 도구 점유 상태는 프로세스 메모리에만 존재합니다. 같은 역할의 참가자가 같은 프로세스에 연결되도록 최대 인스턴스 수를 1로 설정합니다. WebSocket 연결 48개와 상태 확인 요청을 처리하도록 동시 요청 수는 64 이상을 권장합니다. 요청 제한 시간을 3600초로 설정해도 연결이 종료될 수 있으므로 클라이언트는 재연결 후 다시 join을 보내야 합니다.

- 연결 후 5초 안에 `{"type":"join","role":"eve"}`를 보냅니다. 역할은 eve, tachy, shogun 중 하나입니다.
- presence의 total은 참가한 전체 인원입니다. count와 peers는 본인을 포함한 같은 역할 참가자 수와 ID 목록입니다.
- input은 같은 역할의 다른 참가자에게만 전달됩니다. 좌표 x, y와 view 배열(종횡비, yaw, pitch, 높이, 폭, 회전)을 매번 보냅니다. 각도는 라디안입니다.
- press, pull, water는 역할별로 각 도구 하나씩 점유합니다. 충돌한 down에는 reject를 반환합니다. suit와 hair는 여러 참가자가 동시에 사용할 수 있습니다.
- down 이후 8초 안에 move가 없으면 마지막 위치에서 cancel 처리합니다. 누른 상태를 유지하려면 움직이지 않아도 move를 보내야 합니다. 역할 재참가와 연결 종료도 진행 중인 동작을 취소합니다.
- 메시지 크기는 1,024바이트로 제한합니다. 연결별로 초당 180개 이벤트와 순간 최대 120개를 허용하며 join은 초당 2개, 순간 최대 5개입니다. 잘못된 입력이나 과도한 요청은 연결을 종료합니다.

## 커팅랩 연동

실험용 고정 빌드에서만 `freeze_cutting.mjs`가 `live_overlay.js`와 `live_session.js`를 브리지에 포함합니다. 개발용 설정 편집 화면은 연결하지 않습니다. 공개 빌드는 `wss://ezcloth-cutting-live-88778617121.us-west1.run.app/live`를 사용합니다. 연결이 끊기면 원격 조작을 해제하고 자동으로 재접속합니다. 오프라인에서도 로컬 조작은 가능합니다.

로컬에서는 위의 중계 서버와 별도로 쇼케이스 디렉터리에서 고정 빌드를 실행합니다. `CUT_ROOT`에는 동결한 배포 폴더의 절대 경로를 지정합니다.

```powershell
$env:CUT_FIXED='1'
$env:CUT_PORT='18932'
node tools/serve_cutting.mjs
```

Chrome과 playwright-core가 있는 환경에서 다른 터미널로 `node tools/test_cutting_live.cjs http://127.0.0.1:18932/`를 실행합니다. 접속 수를 검증하므로 다른 세션이 없는 중계 서버에서 실행합니다.

접속 수는 연결된 탭 기준입니다. 같은 캐릭터끼리 화면 좌표와 카메라 정보를 전달하고 각 기기에서 충돌을 판정합니다. 카메라, 모션, 재생 속도와 편집 설정은 공유하지 않습니다. 모델 자세나 물리 시점이 다르면 결과가 달라질 수 있습니다. 이미 끝난 절단과 젖음 상태는 저장하거나 신규 접속자에게 재생하지 않습니다. 커서는 모델 중심 평면 기준으로 투영해 시점 차이가 크면 실제 접촉점과 차이가 날 수 있습니다.
