# 실제 GUI 작업 기록 예제

Motion Studio의 **기록 열기**에서 `Native_v02_Review_Session.json`을 선택합니다. 현재 작업은 c005 / revision 7이고, 처음에는 c001을 읽기 전용으로 검토합니다. **Live**로 현재 작업에 돌아가거나 선택한 단계에서 **Fork**해 새 분기로 편집할 수 있습니다.

| 단계 | 실제 수행한 작업 |
|---|---|
| c000 | 기본 5클립 문서 |
| c001 | Walk_Fwd / UpperLeg_L / rotation.x / 15f를 20°로 편집 |
| c002 | 그래프 Speed를 3.4로 기록 |
| c003 | 30 FPS·60프레임 그래프 결과를 Network_Bake 클립으로 생성 |
| c004 | 출력 FBX를 다시 가져와 GUI_Graph_Baked 클립 추가 |
| c005 | Push 이벤트를 48–60f에서 58–70f로 이동 |

함께 들어 있는 세 파일은 세션의 출력 receipt에 대응합니다. `GUI_Graph_Baked.fbx`는 c003에서 출력한 그래프 Bake 클립, `GUI_Roundtrip_v02.fbx`는 재가져온 클립의 출력, `GUI_Graph_Baked.tscn`은 c004 시점 그래프의 독립 AnimationPlayer 씬입니다. 씬은 Godot에서 열고 F6으로 재생할 수 있습니다.

이 파일들은 실제 GUI 검수 예제입니다. receipt와 원본 provenance의 경로는 당시 검수 환경을 기록하므로 다른 컴퓨터에서 그 절대 경로가 존재한다고 가정하지 않습니다. 파일은 이 폴더에서 직접 선택하세요. Replay·Undo는 이미 저장한 출력 파일을 삭제하거나 재실행하지 않습니다.

세션은 원본 기록을 그대로 보존했습니다. 불러온 과거 작업은 Replay/Fork로 탐색하며, 현재 프로세스의 native Undo 스택을 과거 전체 작업으로 재구축하지 않습니다.

검증: 실제 Journal 복원 1회로 6 commits·1 branch·review c001·live c005·revision 7을 확인했습니다. 현재 그래프는 17본을 정상 평가했고, 세 출력 모두 receipt의 크기와 SHA-256이 일치했습니다. [기계 판독 결과](validation.json)를 참고하세요.
