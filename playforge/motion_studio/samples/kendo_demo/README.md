# Over Smash · NM

Godot 4.7.2에서 over_smash.tscn을 열고 F6으로 실행한다. F5는 기존 ODA 프리뷰를 유지한다. Space는 재시작, M은 가드 모드, D는 방향, N은 NM 전환, S는 0.25배속, L은 반복이다. 후방 공격은 가드를 무시한다.

## 스키닝과 물리 제어

기본 대전은 TEN White와 Pro Pleats다. 위쪽 A와 B 메뉴에서 각각 캐릭터를 선택하면 현재 패턴을 처음부터 재생한다. Outfit + Hair 8종은 의상과 헤어에, Hair only 4종은 헤어에만 Kawaii Physics를 적용한다. Cloth ON/OFF는 양쪽의 보조 물리를 함께 전환한다. A/B 키는 각 선수의 NM 물리 반응에만 영향을 준다.

프로젝트 루트에서 아래 명령으로 로컬 에셋을 준비한다. Character Studio의 assembler.py와 Godot-MotionStudio-kawaii 워크트리의 런타임이 필요하다.

    py -3 -X utf8 addons/motion_studio_nm/demo/prepare_skin.py "<Character Studio 폴더>" --ten --runtime "<Kawaii 프로젝트>/addons/motion_studio_kawaii/runtime"

local/nm에 TEN 가중치와 Bip001 본이 있는 GLB, Kawaii v6 설정 JSON, 로컬 런타임 스크립트가 생성된다. exchange.tscn에서 F6을 누른 뒤 TEN_CLOTH가 두 번 출력되는지 확인한다. verify_ten.gd를 --headless --fixed-fps 60 --script 옵션으로 실행하면 양쪽에서 각각 12개 프리셋의 본 움직임과 검 접촉, Cloth 토글을 검사한다. Kawaii의 본 체인 방식이며 EzCloth 네이티브 솔버와 별개다. v7 전용 테이퍼 캡슐은 이 경로에서 사용하지 않으며 collidableBones에 따른 구 충돌을 사용한다.

기존 에셋은 유지된다. 실행 인자 `-- --oda`는 Amber와 Nutty001(없으면 Jade), `-- --eve`는 기존 캐릭터 세트를 선택한다. TEN 파일이 없으면 이전 로딩 순서로 대체하며 로컬 에셋이 전혀 없으면 절차형 캐릭터를 쓴다. 아래 추출 예시는 이전 ODA 구성용이다.

Over Smash live 4888 v14의 ActionGameServer.lua에서 일반 피격 36cm/0.24초, 강타 가드 붕괴 92.5cm/0.52초, 감속 곡선 t(2-t), 가드 피해율 8%, 재방어 1초를 옮겼다. 기본 피해는 3으로 고정했다. KatanaEcho 전환 0.23초와 DuelImpact의 React 0.24초를 사용한다.

MotionRuntime의 피격과 복원 제어를 Godot RigidBody3D 16개와 PinJoint3D 15개에 연결했다. 120Hz 발 디딤 목표를 물리 틱마다 위치와 회전 PD 제어로 추적한다. 골반, 흉곽, 양팔에 충격을 주고 복귀 구간에서 물리 자세의 가중치를 줄인다. 접지 목표에 다리 IK를 적용하며 게임의 밀림과 피해는 자세와 독립적으로 계산한다. UE 솔버와 수치 동등성을 검증하지 않았다. 자기 충돌과 네트워크 대전은 지원하지 않는다.

## 재현

로컬 입력은 Git 제외 경로 local/nm에 둔다. 프로젝트 루트에서 실행한다. 추출기는 지정 버전의 UE 체크아웃과 Oodle DLL을 사용한다. 인코딩은 imageio-ffmpeg가 필요하다.

```powershell
$d = 'addons/motion_studio_nm/demo'
$g = 'D:/Github/GoDot-Engine/Godot_v4.7.2-stable_win64_console.exe'
py -3 -X utf8 "$d/extract_nutty.py"
py -3 -X utf8 "$d/extract_diffuse.py" D:/Github/Master-client
py -3 -X utf8 "$d/prepare_skin.py" D:/Github/output/FemaleCharacterStudio-2026-12-20
& $g --headless --path . --script "res://$d/verify.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd"
py -3 "$d/encode.py" captures/OverSmash-NM-OFF-ON.mp4
```

verify.gd는 판정 및 재디딤 16개 조합과 바닥이 없는 경우를 검사한다. compare.gd는 6개 조건을 OFF와 ON으로 각각 90프레임씩 실제 물리 틱에 맞추어 기록한다. 60Hz 녹화를 30fps로 재생한다. step은 지면 감지 제어기의 착지 이동량이다. 강체 블렌딩과 IK 이후 메시의 실측 이동량과 차이가 날 수 있다.

## 가드 비교 데모

guard.tscn을 F6으로 실행한다. N은 양쪽 NM, A는 공격자, B는 방어자를 전환한다. M은 일반 가드와 가드 붕괴를 전환한다. 1은 머리와 상단 방어, 2는 손목과 쓸어 올리기, 3은 허리와 측면 방어다. P로 다음 패턴을 고정하고 C로 자동 순환한다. D로 좌우를 바꾼다.

전일본검도연맹의 [죽도 잡는 법과 중단](https://www.kendo.or.jp/wp/wp-content/uploads/2020/10/kendojugyonotenkai_digest_04_all.pdf#page=35), [기본기 지도 자료](https://www.kendo.or.jp/news/20131107-9/)를 참고했다. 손가락 본이 없는 원본에 호완을 씌워 손잡이에 양손을 고정했다. 자세와 속도는 게임용 절차 모션이다. 검도 기술 심사나 모션 캡처 기준으로 검증하지 않았다. 반격까지 이어지는 연속기는 포함하지 않는다.

공격자 반동은 데모에서 추가했다. 두 검은 손잡이를 제외한 선분의 최단 거리로 접촉을 판단한다. 칼날 중심 간격 3cm와 허용 오차 1mm를 사용한다. 접촉 전에는 가드 피해와 충격을 발생시키지 않는다. 두 검을 자유 강체로 시뮬레이션하지 않는다.

프로젝트 루트에서 위의 $g, $d 변수를 사용한다.

```powershell
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --patterns
py -3 "$d/encode.py" captures/Kendo-Patterns-NM.mp4 --patterns
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --guard
py -3 "$d/encode.py" captures/Guard-Attacker-Defender-NM.mp4 --guard
```

## 연속 공방

exchange.tscn을 열고 F6으로 실행한다. 첫 공격을 막은 쪽이 반격하고, 처음 공격한 쪽이 받아친다. 검이 빗나가면 후속 공격과 가드 피해를 중단한다. 검 접촉 사이에 캐릭터 위치와 강체를 초기화하지 않는다.

1. 머리 → 허리 반격 → 손목
2. 손목 → 머리 반격 → 허리
3. 허리 → 머리 반격 → 머리

1~3으로 공방을 선택하고 C로 자동 순환한다. M은 마지막 타격의 가드 유지와 붕괴를 전환한다. A와 B는 공방 중 공격 역할이 바뀌어도 각각 상단 A와 B 메뉴에서 선택한 캐릭터를 제어한다. N은 양쪽 NM을 전환한다. D는 좌우 반전이다. 동작은 게임용으로 구성한 절차형 연속기다.

```powershell
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_exchange.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --exchange
py -3 "$d/encode.py" captures/Kendo-Counter-Exchange-NM.mp4 --exchange
```

## 전후 스텝과 헤어

전진은 앞발부터, 후퇴는 뒷발부터 이동하고 반격 때 진행 방향을 바꾼다. 검이 닿은 직후 다음 물리 틱에 반동을 시작한다. 가드 붕괴 때는 0.925m를 세 번에 나눠 물러난다.

이전 ODA 구성에서 Amber의 F_Hair_015에는 전용 HKT가 없다. hair.gd는 머리 단일 본에 연결된 015의 정점에만 적용된다. 얼굴 정점 전체를 감싸는 방향별 평면에서 1mm 바깥을 초기 위치로 잡고, 인접 정점 거리 제약을 푼 뒤 정점마다 안쪽 변위와 최대 이동 거리를 제한한다. 최대 22mm는 데모 조정값이다. 검사는 정점 단위이며 삼각형 사이의 교차나 목·어깨 충돌까지 검사하지 않는다.

기존 captures/exchange의 NM ON 프레임을 보존해야 변경 전후 비교를 만들 수 있다. --before는 Windows Arial Bold를 사용한다.

```powershell
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_steps.gd"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_hair.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --footwork
py -3 "$d/encode.py" captures/Footwork-NM.mp4 --footwork
py -3 "$d/encode.py" captures/Footwork-Before-After.mp4 --before
```

## 작업 이력 아카이브 (`Godot-MotionStudio-KendDemo`)

이 브랜치는 `Godot-MotionStudio-NM`(베이스 커밋 `01f6cc69b4`)에서 수행한 **Over Smash NM · Kendo 검도 공방 데모** 작업 이력을 별도로 보존한 로컬 아카이브 브랜치다. 스텔라블레이드 대전·모션 그래프·웹 뷰어 전용 파일은 제외하고 Kendo/Over Smash 실행·회귀 검증에 필요한 최소 파일만 담았다.

### 마일스톤 요약

1. **1차 Over Smash NM 이관**: `OverSmash-4888-v14` 전투 판정(일반 피격 36cm, 강타 가드 붕괴 92.5cm, 가드 피해율 8%, 재방어 1초)과 4방향 재디딤을 Godot 4.7.2(`over_smash.tscn`)에 포팅.
2. **2차 원본 스키닝 및 16강체 NM**: UE 원본 `Nutty001`(17본, 2,100 정점) 및 `longsleeve_leggings` 스키닝 적용, `RigidBody3D` 16개·`PinJoint3D` 15개 전신 강체 솔버 연결.
3. **3차 공격자/방어자 양쪽 NM · 검도 그립 및 3패턴**: `guard.tscn`에서 칼날 실제 접촉 판정(간격 3cm ±1mm), 양손 호완 그립, 머리/손목/허리 공격·방어 3패턴 추가.
4. **4차 연속 공방 3종**: `exchange.tscn`에서 방어 → 반격 → 재반격 연속기(머리·손목·허리 조합) 구현 및 강체 상태 유지.
5. **5차 검도 전후 스텝 · 즉시 반동 · 헤어 Local Range**: 전진 앞발/후퇴 뒷발 리드 전환, 충돌 직후 다음 물리 틱 반동, 가드 붕괴 3단계 밀림, `hair.gd` 얼굴 기준면 1mm 이상 Local Range 스프링 적용.

### 아카이브 영상 및 로그 (`D:/Github/output/MotionStudio/incoming/nm/`)

- `OverSmash-NM-OFF-ON.mp4`
- `Guard-Attacker-Defender-NM.mp4`
- `Kendo-Patterns-NM.mp4`
- `Kendo-Counter-Exchange-NM.mp4`
- `Footwork-NM.mp4`
- `Footwork-Before-After.mp4`
- `nm-verify.log`, `guard-verify.log`, `exchange-verify.log`, `steps-verify.log`, `steps-verify_steps.log`, `steps-verify_exchange.log`
