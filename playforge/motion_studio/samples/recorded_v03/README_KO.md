# 실제 Native 편집기 작업 기록 · v0.3

이 폴더에는 Godot 편집기에서 **다중 키 이동 → Undo/Redo → Two-bone IK 설정 → Graph Bake → Agent 수정안 적용 → 최종 Bake·FBX·Scene 출력**을 수행한 세션과 실제 파일을 담았습니다. 저장된 파일을 별도 headless 실행에서 다시 읽어 **49/49 검사**를 통과했습니다.

## 먼저 열 파일

| 파일 | 용도 | 실제 크기 |
|---|---|---:|
| [Native_v03_Review_Session.json](Native_v03_Review_Session.json) | 6개 commit, Review 위치, 4개 출력 receipt, 정밀 숫자 복원 정보를 포함한 편집 세션 | 15,508,851 bytes |
| [GUI_IK_Baked_v03_Final.fbx](GUI_IK_Baked_v03_Final.fbx) | 최종 편집 가능한 Bake 클립의 실제 ASCII FBX 7.4 출력 | 442,764 bytes |
| [GUI_IK_Graph_v03_Final.tscn](GUI_IK_Graph_v03_Final.tscn) | 17본 Skeleton3D와 AnimationPlayer를 담은 독립 재생 씬 | 126,418 bytes |
| [validation.json](validation.json) | 체크별 결과, 실제 파일 SHA-256, 포즈 오차, 출처와 legacy 구분 | 자동 검증 결과 |

PlayForge Motion Studio에서 세션 JSON을 불러오면 **Review `c002`**가 선택되어 있습니다. 이때 표시되는 포즈·문서는 과거 검토 상태입니다. 저장된 Live 위치는 **`c005`, revision 7**입니다. Live로 돌아가면 최종 Bake 클립을 개별 에셋으로 확인할 수 있습니다.

Final `.tscn`은 Godot에서 장면으로 열어 실행할 수 있습니다. `Network_Bake_03` 애니메이션이 자동 재생되며, 애드온의 그래프 평가기를 매 프레임 실행하지 않습니다. FBX는 애드온의 기존 Import 경로 또는 Godot의 FBX 기능으로 가져올 수 있습니다.

## 세션에 기록된 과정

| Commit | Revision | 기록된 작업 |
|---|---:|---|
| `c000` | 0 | 기본 문서 |
| `c001` | 1 | Walk / `UpperLeg_L.rotation.x`의 키 2개를 함께 +5프레임 이동. `key_15`: 15→20, `key_30`: 30→35 |
| `c002` | 4 | `Foot IK` 활성화와 왼쪽 다리 Root·Mid·Tip, Target·Pole·영향도 설정 |
| `c003` | 5 | 초기 IK 결과를 30 FPS·60프레임의 편집 가능한 클립으로 Bake |
| `c004` | 6 | Agent 명령 묶음: Speed 3.4, Blend 0.72, `stabilise.strength` 0.72 |
| `c005` | 7 | Agent 파라미터가 반영된 그래프를 최종 클립으로 Bake |

Revision 2와 3은 저장된 `c001 → c000 → c001` Undo/Redo navigation입니다. 키 이동을 중복 commit으로 만들지 않았습니다. 한 키 묶음 이동이 하나의 의미 명령과 하나의 commit, 두 개의 변경으로 남아 있는지 확인했습니다.

Review는 snapshot을 읽어 과정을 검토합니다. 이전 단계에서 작업을 이어가려면 Fork를 사용합니다. 세션에 보존된 저작·navigation 이력과 현재 Godot 에디터의 메모리 내 Undo 스택은 별개의 상태입니다.

### 실제 IK 설정

| 항목 | 저장된 의미 값 |
|---|---|
| Root / Mid / Tip | `UpperLeg_L` → `LowerLeg_L` → `Foot_L` |
| Target | `[-0.12, 0.38, 0.15]` m |
| Pole | `[-0.12, 0.41, 0.56]` m |
| 영향도 | 1.0 |
| 좌표 공간 | Skeleton 공간, Y-up |

표의 소수는 읽기 쉽게 표시한 값입니다. 파일에는 편집기에서 얻은 실제 숫자를 보존합니다. Root와 Mid의 회전으로 Tip 위치를 풀며, 구간 길이와 local translation/scale을 유지합니다.

## 최종 출력의 출처

**최종 Bake 클립**은 `clip:graph_83143203`이며 `c004`의 revision 6 문서를 source로 삼아 `c005`에 추가됐습니다. 17본의 translation/rotation/scale을 축별로 저장한 **153개 scalar track, 9,333개 key**입니다. FPS는 30, 구간은 0–60프레임이며 시작과 끝을 포함한 샘플 수는 61개입니다.

최종 FBX receipt는 그 클립이 있는 **`c005`, revision 7**을 가리킵니다. 출력 범위는 `work`, Root Motion 정책은 `in_place`입니다. 이 fixture의 source 그래프는 이미 제자리 포즈이므로, 해당 출력 정책이 샘플 포즈를 추가로 바꾸지 않는 것도 확인했습니다.

**최종 Graph Scene**은 `c005`, revision 7의 `output`을 직접 샘플링합니다. 파라미터는 Speed 3.4 / Blend 0.72 / Turn 0.1로 고정됩니다. 내부 파생 클립 ID는 `clip:graph_135237424`입니다.

Bake의 source인 `c004`와 Scene의 source인 `c005`는 같은 그래프 파라미터를 사용합니다. 그러나 `c005`에는 새 클립이 추가되어 문서가 다르므로, 두 source 문서 hash는 다릅니다. 다음 두 hash를 실제 세션 복원 결과와 각각 대조했습니다.

| 대상 | Source 문서 SHA-256 |
|---|---|
| 최종 Bake recipe / `c004` | `dee6d67adc9c6fde3b54a561f5177885a871e2e3b46f001f51ce5e7053f9bf4d` |
| 최종 Graph Scene / `c005` | `6e776ab6810332d18c06100f3d3ce9fefd1d6654eaca459b272e5b0b60887afe` |

두 출력은 `playforge.motion-document/canonical-json-number-v1` scheme을 사용합니다. 정확히 정수인 JSON 숫자의 `20`/`20.0` 표현을 일관되게 만들고, 비정수는 임의 반올림하지 않습니다. 숫자 정밀도 보존을 포함한 `Controller.load_session` 경로로 문서를 복원해야 합니다. 이 세션은 native JSON 파서에서 비트가 달라질 수 있는 숫자 **666개**에 대해 선택적 `playforge.session-float64-overlay/v1` 정보를 갖습니다. 구조·경로·본문 숫자 일치 검사를 통과한 값만 원래 IEEE754 비트로 복원됩니다.

## 독립 검증 결과

검증 환경은 **Godot 4.7.2, Linux headless**입니다. 실제 `Controller.load_session`, `FBXDocument.append_from_file` / `generate_scene`, `ResourceLoader`, `AnimationPlayer.seek` / `advance`, `Skeleton3D` 포즈를 사용했습니다. 기존 `.godot` import cache에 의존하지 않고 FBX와 `.tscn` 원본을 직접 읽었습니다.

모든 포즈 비교는 **61프레임 × 17본 = 1,037개 본 샘플**을 검사했습니다. 비교 허용 오차는 위치와 basis 열벡터 차이 각각 `2e-5`입니다. 아래 basis 값은 회전 각도 단위가 아닌 변환 행렬의 열벡터 차이입니다.

| 비교 | 최대 위치 오차 | 최대 basis 열벡터 오차 |
|---|---:|---:|
| 저장된 편집 클립 local TRS ↔ source Graph | 0 | 0 |
| 저장된 편집 클립 FK world ↔ source Graph | 0 | 0 |
| FBX Import 후 canonical local | 0 | `2.46e-7` |
| FBX Import 후 canonical FK world | `2.46e-7 m` | `2.67e-7` |
| 실제 FBX AnimationPlayer local | 0 | `2.00e-7` |
| 실제 FBX Skeleton3D world | `2.46e-7 m` | `2.46e-7` |
| 실제 Graph Scene AnimationPlayer local | 0 | `3.33e-7` |
| 실제 Graph Scene Skeleton3D world | `2.67e-7 m` | `4.05e-7` |

IK의 61개 샘플에서 Tip과 요청 Target 사이 최대 거리는 **`1.91e-7 m`**, 두 구간 길이 변화의 최댓값은 **`5.96e-8 m`**였습니다. 도달 범위로 제한한 프레임은 0개이며, 실행 진단 목록도 비어 있습니다.

파일 receipt의 basename·크기·SHA-256과 source commit/revision, FBX의 내장 본 ID·클립 ID, Scene과 Animation의 source hash/scheme·샘플링 metadata를 대조했습니다. 검증 전후 세션·FBX·Scene 원본 파일 바이트와 불러온 저작 상태가 바뀌지 않은 것도 확인했습니다.

### 재실행

프로젝트 루트에서 실행합니다.

```bash
godot --headless --path . --script res://tests/test_recorded_v03.gd
```

테스트는 원본 산출물을 생성하거나 덮어쓰지 않습니다. 이 폴더의 `validation.json`만 현재 검증 결과로 갱신합니다. 최종 실행은 **49 passed / 0 failed**, exit 0이며 엔진 오류·경고가 없었습니다.

## 보존한 초기 출력과 legacy 출처

다음 두 파일도 원래 receipt와 정확히 같은 바이트로 보존했습니다.

- [GUI_IK_Baked_v03.fbx](GUI_IK_Baked_v03.fbx): 초기 `c003`의 Bake 클립 출력, 442,737 bytes.
- [GUI_IK_Graph_v03.tscn](GUI_IK_Graph_v03.tscn): 초기 `c004`의 Graph Scene, 126,238 bytes.

이 초기 recipe/Scene의 source hash에는 scheme 필드가 없습니다. 당시 Godot Variant의 기본 JSON 직렬화 바이트를 해시한 **legacy digest**이며, 세션 JSON을 다시 읽으면 정수·실수 표현이나 소수 정밀도 때문에 같은 digest를 보장하지 않습니다. 원래 숫자 hash를 새 알고리즘으로 소급 변경하지 않았습니다.

최종 검증은 보존된 초기 파일의 실제 byte hash와 receipt 일치를 확인하고, 과거 source digest를 `legacy_graph_bakes` / `historical_receipts`에 따로 남깁니다. 최종 두 출력에 대해서는 정밀 복원한 문서의 새 canonical hash까지 일치해야 통과합니다. 이 차이를 초기 파일의 byte 검증 성공과 혼동하지 않도록 결과 범위를 나누었습니다.

## 검증 범위

이 테스트는 저장된 세션·편집 클립·FBX·native 씬의 실제 데이터와 샘플 포즈를 검증합니다. UI 성능·장시간 편집 안정성·샘플 사이의 연속 그래프 일치·Unreal 또는 Roblox에서의 실제 임포트는 이 결과에 포함하지 않습니다. Graph Scene은 고정 파라미터의 샘플링 결과이고 AnimationTree 컴파일 결과가 아닙니다. 구현 계약은 [GRAPH_RUNTIME.md](../../docs/GRAPH_RUNTIME.md)를 참고하세요.
