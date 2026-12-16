# 랠리온 | Rally On 샘플 프로젝트

이 폴더는 MotionStudio 애드온(`addons/motion_studio`)을 사용하는 독립 Godot 4.8 테니스 샘플 프로젝트입니다.
`Play.cmd`를 실행해 단식 경기를 시작하고 `Edit.cmd`로 `Maps/History/RallyPlayer.json`을 MotionStudio에서 엽니다. `Replay.cmd`는 해당 맵을 구성한 편집 이력을 재생합니다. 게임은 시작할 때 이력 파일과 `.local-assets/RallyPlayer/`의 캐릭터·코트 자료를 읽습니다.

`Studio.bat`는 일반 2D·3D·Game 화면과 독립된 MotionStudio 편집 탭을 Godot 편집기에 엽니다. 상단 `열기` 또는 프로젝트 도구 메뉴의 `MotionStudio · 비헤이비어 열기`로 이력을 선택하고, 새 비헤이비어는 빈 맵에서 시작합니다. 저장하면 새 이력 이름이 탭 제목에 표시됩니다.

Space를 누르고 있다가 놓으면 서브나 타격을 합니다. 방향키와 드래그로 조준하고, 리턴에서 Ctrl은 로브, Shift는 슬라이스입니다. 높은 로브를 리턴하면 스매시를 자동 선택합니다. `M`으로 자동 이동 보조를 켜고 끄며, 보조를 끈 상태에서는 `WASD`로 움직입니다. `P` 또는 `Esc`는 일시 정지, `R`은 재시작입니다.

웹 테스트, 게임 규칙·이동 보간 조정과 BallSimulator A/B 비교는 [아키텍처 문서](examples/tennis/ARCHITECTURE.md)를 참고하세요. `B` 키로 A 기준 GDScript 계산과 B BallSimulator 계산을 전환하고, 웹 `물리` 탭에서 같은 발사 조건의 궤적 오차를 비교할 수 있습니다. `연출` 탭에는 카메라 선택, 최근 6초 하이라이트(0.5배 재생·1틱·복귀), 점수를 유지하는 파워샷·슬라이스·로브·스매시 단발 테스트가 있습니다. 이력의 필수 상태와 이벤트 ID는 `examples/tennis/player.gd`에 지정되어 있으므로 이름을 바꾸면 게임과 연결되지 않을 수 있습니다.
