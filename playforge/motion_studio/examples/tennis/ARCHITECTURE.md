# 랠리온 | Rally On 아키텍처

## 게임 모듈

- `main.gd`는 경기 흐름과 입력을 조정합니다. 상태는 서브 대기(`READY`), 토스(`TOSS`), 공 비행·랠리(`FLIGHT`), 포인트 정리(`BREAK`), 경기 종료(`MATCH`)로 진행합니다. 물리 틱마다 타이머, 선수, 공과 카메라를 갱신합니다.
- `player.gd`는 `Maps/History/RallyPlayer.json`의 그래프와 클립을 선수에 연결하고, 필수 모션 상태를 확인합니다. 라켓 본의 위치와 지정한 타점으로 타격 시점을 맞추며, 걷기·달리기 상태에 맞춰 보폭 애니메이션을 재생합니다.
- `shot_plan.gd`는 방향키와 드래그 조준, 파워, 서브·리턴 목표, 로브와 슬라이스를 계산합니다. 목표점과 비행 시간에 맞춰 초기 속도를 반복 조정하고, 로브는 비행 틱과 상대 접촉 시점을 바꿉니다.
- `singles.gd`는 BallSimulator 선택, 공의 코트 판정과 단식 점수 규칙을 담당합니다. 코트 단위는 미터, 진행은 초당 60틱(`HZ`) 기준입니다. 라인·서비스 박스 판정, 폴트·렛, 포인트·게임·매치와 서브 교대를 여기서 처리합니다. GDScript 경로(A)는 기준 비행 적분, BallSimulator 경로(B)는 네이티브 시뮬레이션입니다.
- `court.gd`는 코트 장면, 공·그림자·예상 착지 표시와 카메라 추적을 맡고, `hud.gd`는 점수와 타격 안내를 그립니다. `checks.gd`는 네트, 서브 구역, 단식 경계, 듀스와 선수 모션 확인 항목을 제공합니다.

## 입력, 샷, 이동

Space를 누르고 있으면 파워를 충전하고 놓을 때 서브나 타격을 예약합니다. 방향키와 타격 중 마우스 드래그로 조준합니다. 리턴에서는 Ctrl을 누르면 로브, Shift 또는 아래 방향 드래그는 슬라이스를 선택합니다. 높은 로브를 받으면 타격 모션을 스매시로 자동 선택합니다. `M`은 자동 이동 보조, `WASD`는 보조를 끈 상태의 선수 이동입니다. `P`/`Esc`는 일시 정지하고 `R`은 재시작합니다.

공 궤적과 선수 동작은 Godot 물리 틱에 맞춰 60 Hz로 진행됩니다. 충전량은 샷 파워에, 방향과 접촉 위치는 목표 코트 지점에 반영됩니다. A 경로의 `Flight.tick()`과 B 경로의 C++ `BallSimulator`는 각각 매 틱 중력·항력·마그누스 회전을 적용하고, 네트 통과와 두 번의 바운스를 계산합니다. B는 OVERDARE Studio 공 물리의 마그누스 힘과 구-평면 마찰 임펄스 계산을 테니스 공에 맞게 이식한 Windows GDExtension입니다. `shot_plan.gd`가 목표와 비행 시간을 정하면 `singles.gd`의 `shoot()`가 공통 기준 `Flight` 적분을 반복해 초기 속도를 계산합니다. 비교 시 그 같은 발사 조건을 A와 B에 각각 적용합니다. 점수는 테니스 포인트를 누적해 게임과 매치로 진행하며, 듀스·서브 순서·코트 방향도 함께 갱신합니다.

선수 위치는 클립의 루트 이동에 맡기지 않고 `player.gd`의 속도와 위치 보간으로 조정합니다. 타점까지 남은 틱이 적거나 목표가 가까우면 보폭과 정지 거리를 낮추고, 먼 급격한 방향 전환은 감속 후 반대 방향으로 움직입니다. 속도 기준은 `GamePlayConstants.h`와 `Character.cpp` 값을 참고한 근사입니다. `STEP`, `RUN`, `RUSH`, `STOP_DISTANCE`와 `move_to()`의 감속·회전 계수를 조정할 수 있습니다. 캐릭터별 능력치나 루트 모션의 정지 동작까지 원본과 동일한 것은 아닙니다. 샷 궤적은 `shot_plan.gd`, 공 물리·코트 판정은 `singles.gd`, 선수별 타점과 동작은 `main.gd`의 `IMPACT`와 `prepare_return()`에서 조정합니다.

## 데스크톱, 웹과 도구 경계

게임 규칙, 선수 모션 연결, 코트와 HUD는 GDScript입니다. BallSimulator 계산은 `addons/ball_simulator/ball_simulator.cpp` 하나를 공유하는 Windows GDExtension과 별도 WebAssembly 모듈입니다. `ball_simulator.gd`가 플랫폼별 호출을 감싸며, 웹판은 `page.js`가 `ball_simulator.wasm`을 로드하고 GDScript는 JavaScriptBridge로 경로를 전달합니다. A/B 비교는 같은 샷의 초기 위치·속도·회전으로 양쪽 궤적을 계산해 최대 경로 오차, 착지 오차와 판정 차이를 표시합니다. `B` 키는 다음 샷부터 A와 B를 전환합니다. 이 비교는 이식한 두 구현의 결과를 살피는 것으로, 원본 실행과 실제 측정이 동일하다고 보증하지 않습니다.

C++ `motion_bridge`의 캐릭터 내보내기와 GDScript `tools/rally_player.gd`, `tools/rally_stadium.gd`는 로컬 모델·코트 자료를 사전 변환하는 개발 도구입니다. 이 변환은 플레이 중 실행하지 않습니다. `tools/ue_motion_export.py`는 개발 시 애니메이션 자료를 내보내는 도구로 게임 실행 의존성이 아닙니다. BallSimulator를 다시 빌드하려면 `addons/ball_simulator/build.cmd`가 진입점이며, Godot 4.8, Visual Studio 2022 C++ 도구와 ziglang 0.13.0이 필요합니다. 빌드 스크립트는 없을 때 ziglang 0.13.0을 로컬 pip 대상 폴더에 설치합니다. 이 환경 설정은 개발 빌드에만 필요하며 배포 모듈 실행에 별도 Python이 필요하지 않습니다.

웹판은 같은 GDScript 경기를 WebAssembly Godot 내에서 실행합니다. `web/match.gd`는 `JavaScriptBridge` 명령과 경기 상태를 연결하고, `web/page.js`는 브라우저 버튼·표시 UI를 담당합니다. 같은 C++ 소스의 BallSimulator Wasm 모듈은 웹에서 별도로 로드됩니다. `물리` 탭의 A/B 기준·전환·비교 버튼으로 다음 타격의 계산 경로를 선택하고 궤적과 오차를 확인합니다. `B` 키도 전환 단축키입니다. `연출` 탭은 기본·로우·전체·타점 카메라, 최근 6초 하이라이트의 0.5배 재생·1틱 이동·복귀, 파워샷·슬라이스·로브·스매시 테스트를 제공합니다. 하이라이트에는 기록된 프레임만 재생되고 경기 상태는 정지하며, `P`는 재생 일시 정지, `Esc`는 실시간 복귀, `R`은 재시작입니다. 스킬 테스트는 진행 중인 포인트 하나를 재현하며 점수는 바뀌지 않습니다. 경기 종료 후에는 실행할 수 없고 테스트 중 이동 보조 설정은 잠시 고정됩니다. 다른 웹 명령은 `pause`, `restart`, `assist`, `auto`, `sound`, `trace`, `hud`, 배속, 1틱 이동, 서브·점수 상황 지정, 점수 추가, 규칙 테스트입니다. Python `web/serve.py`는 로컬 정적 파일 서버만 제공합니다. `web/pack.gd`는 `test-results/RallyOn-Web/`에 BallSimulator Wasm, PCK와 웹 UI 파일을 모읍니다. `web/Start.cmd`는 패킹된 웹 폴더에서 서버를 시작합니다.

## 편집, 테스트, 웹 패킹

- 경기 캐릭터의 필수 모션 상태·전이는 `Maps/History/RallyPlayer.json`에 있습니다. `player.gd`의 `REQUIRED_STATES`와 `Play<상태>` 이벤트 확인을 유지하면서 클립을 수정하세요.
- MotionStudio 편집기 탭은 2D·3D·Game 화면과 독립되어 있습니다. 상단 `열기` 또는 프로젝트 도구 메뉴 `MotionStudio · 비헤이비어 열기`로 이력을 엽니다. 파일마다 탭을 하나씩 만들고, 열린 파일을 다시 선택하면 기존 탭으로 이동하며 다른 파일은 별도 탭에 엽니다. 새 비헤이비어는 빈 맵으로 시작합니다. `addons/motion_history/plugin.gd`가 탭을 만들고 `addons/motion_history/motion_tab.gd`가 `EditorDock`에 문서별 편집기를 구성합니다. 탭을 분리해 창으로 띄웠다가 편집기 메인 화면으로 다시 도킹할 수 있고, 창·탭 제목은 `Motion - 파일명` 형식입니다. 저장 후 새 이력 이름이 정해지면 제목도 갱신됩니다.
- 배포본 루트의 `Studio.bat`는 기본 `RallyPlayer.json`의 75단계 캐릭터·동작 그래프 구성 이력을 실제 Godot 편집기 탭에서 재생하고, 완료 후 메인 씬을 실행합니다. 이는 전체 경기장 제작 이력이 아닙니다. 중간에 `Esc`로 취소하면 자동 실행하지 않으며, `F5`로 직접 실행하고 `F8`로 중지할 수 있습니다.
- 게임 로직 수정은 `main.gd`, `player.gd`, `shot_plan.gd`, `singles.gd`가 주요 진입점입니다. `tests/tennis.gd`는 입력, 점수, 경기 흐름과 이동 보간을 확인합니다. `tests/ball_simulator.gd`는 양쪽 코트·방향·회전·샷 틱·거리 조합의 A/B 궤적과 착지 오차를 비교합니다. `tests/rally_tools.gd`는 파워·슬라이스·로브·스매시 테스트와 하이라이트 카메라·복귀 동작을 확인합니다. `checks.gd`는 웹 테스트 패널에서 경기 규칙과 모션을 검사합니다.
- 웹 파일은 `web/index.html`, `web/style.css`, `web/page.js`에서 편집합니다. Godot 패킹의 진입점은 `web/pack.gd`이며, 생성된 웹 폴더의 로컬 제공 진입점은 `web/Start.cmd`입니다.
