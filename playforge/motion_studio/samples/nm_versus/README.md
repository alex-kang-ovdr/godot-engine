# Over Smash · NM

Godot 4.7.2에서 over_smash.tscn을 열고 F6으로 실행한다. F5는 기존 ODA 프리뷰를 유지한다. Space는 재시작, M은 가드 모드, D는 방향, N은 NM 전환, S는 0.25배속, L은 반복이다. 후방 공격은 가드를 무시한다.

## 스키닝과 물리 제어

피격자는 SKM_PC_ODA_Nutty001 LOD0의 17본, 6개 메시 섹션과 원본 가중치를 사용한다. 원본 디퓨즈 PNG 6장에 데모용 색상을 적용했다. 라이브 플레이어는 계정별 외형을 사용하므로 특정 QA 계정과의 외형 일치는 확인되지 않았다. 공격자는 Character Studio의 longsleeve_leggings 프리셋을 ODA로 변환했다. 로컬 에셋이 없으면 절차형 캐릭터로 실행한다.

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

1~3으로 공방을 선택하고 C로 자동 순환한다. M은 마지막 타격의 가드 유지와 붕괴를 전환한다. A와 B는 공방 중 공격 역할이 바뀌어도 각각 Amber와 Nutty를 제어한다. N은 양쪽 NM을 전환한다. D는 좌우 반전이다. 동작은 게임용으로 구성한 절차형 연속기다.

```powershell
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_exchange.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --exchange
py -3 "$d/encode.py" captures/Kendo-Counter-Exchange-NM.mp4 --exchange
```

## 전후 스텝과 헤어

전진은 앞발부터, 후퇴는 뒷발부터 이동하고 반격 때 진행 방향을 바꾼다. 검이 닿은 직후 다음 물리 틱에 반동을 시작한다. 가드 붕괴 때는 0.925m를 세 번에 나눠 물러난다.

Amber의 F_Hair_015에는 전용 HKT가 없다. hair.gd는 머리 단일 본에 연결된 015의 정점에만 적용된다. 얼굴 정점 전체를 감싸는 방향별 평면에서 1mm 바깥을 초기 위치로 잡고, 인접 정점 거리 제약을 푼 뒤 정점마다 안쪽 변위와 최대 이동 거리를 제한한다. 최대 22mm는 데모 조정값이다. 검사는 정점 단위이며 삼각형 사이의 교차나 목·어깨 충돌까지 검사하지 않는다.

기존 captures/exchange의 NM ON 프레임을 보존해야 변경 전후 비교를 만들 수 있다. --before는 Windows Arial Bold를 사용한다.

```powershell
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_steps.gd"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_hair.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --footwork
py -3 "$d/encode.py" captures/Footwork-NM.mp4 --footwork
py -3 "$d/encode.py" captures/Footwork-Before-After.mp4 --before
```

## 이브·타키 캐릭터 이식

동일 PC의 `C:/Temp/BladeDemo-REA/Recheck/EVE-tint.blend`, `Tachy-tint.blend`와 원본 GLB 스켈레톤을 읽기 전용으로 변환해 `local/nm/eve.glb`(201본, 5메시), `local/nm/tachy.glb`(213본, 2메시)로 내보냈다. 아카이브 사본과 SHA-256 매니페스트는 `D:/Github/output/MotionStudio/incoming/character_pack/`에 저장된다. `eve.glb` 또는 `tachy.glb`가 없으면 기존 `amber`/`jade`/`Nutty001`으로 폴백한다.

- `prepare_character.py`: CUE4Parse GLB의 켤레 쿼터니언 스켈레톤을 복원해 단일 리그로 통합하고, `ME03_162`/`voice` 활성 표정 모프를 중립 `Basis`로 초기화하며, 0-알파 가림막 면을 제거하고 복합 셰이더 노드를 glTF 2.0 `Principled BSDF` 텍스처로 베이크한다.
- `avatar.gd`: `Bip001-*` 본 매핑, 실손가락 그립, `ALPHA_DEPTH_PRE_PASS` 헤어 머티리얼 보정 및 하이힐 접지 높이(`ankle_h = 0.153m`)를 적용한다.
- `hair.gd`: 이브 앞머리 선택 정점 스프링 + 포니테일 9본 체인(`Ab-TL-HairB*`), 타키 10개 헤어 체인 40본(`Ab_Hair_*`)에 머리 로컬 좌표계 기반 Local Range + Distance 제약 및 얼굴 기준면 최소 간격(`1mm`)을 적용한다.

```powershell
py -3 -u "$d/prepare_character.py"
& $g --headless --path . --script "res://$d/verify.gd"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_exchange.gd"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_steps.gd"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_hair.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --preview
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --character
py -3 "$d/encode.py" D:/Github/output/MotionStudio/incoming/nm/Character-Exchange-NM-OFF-ON.mp4 --character
```

## 캐릭터 모션 이관 및 EzCloth 헤어 라이브 튜닝

이브 앞머리(`CH_P_EVE_Hair_Seperate_001-1_Hair_V01`)에 8개 체인 × 3본 = 24개 `EzHair_*` 본을 직접 심어 `eve.glb`를 **225본**(기존 201본 + 24본)으로 확장하고, `btCloth::Spring` 구조의 `simMesh -> Skeleton3D 본` 매핑 솔버(`ezcloth_hair.gd`)와 인게임 라이브 튜닝 패널(`ezcloth_tuner.gd`)을 추가했다. 원본 `UAnimSequence` 12종(이브 6종, 타키 6종)을 `local/nm/character_motions.json`으로 이관해 `character_motion.tscn`에서 재생한다.

- `prepare_character.py`: 이브 앞머리 8개 섹터(`EzHair_Side_R/L`, `EzHair_Bang_R2/R1/CR/CL/L1/L2`)에 24개 본을 추가하고 두피→모발 끝 스무스 스킨 가중치를 기록한다.
- `extract_character_motions.py`: ActorX `.psa` → Godot 좌표계 변환을 검증해 12개 클립(보스 스켈레톤 `CH_M_NA_21` 3종은 `0.872` 자동 리타게팅 및 접지 보정)을 내보낸다. 헤어 본은 EzCloth가 전담하도록 트랙에서 제외한다.
- `ezcloth_hair.gd`: Verlet 적분 + `StandardLink`(구조/측면/전단) + `BendLink` + `StretchLink` + `DistanceLink`(Local Range + 얼굴 기준면 바깥 전용 클램프) + 포니테일/등 캡슐 충돌을 푼 뒤 본 포즈에 매핑한다.
- `ezcloth_tuner.gd`: **T**로 라이브 튜닝 드로어를 열고 **V**로 3D `simMesh` 와이어프레임을 토글한다. 프리셋(`Natural`, `Silky`, `Stiff`, `Wind Test`)과 10개 슬라이더 및 `character_motion.gd`의 `@export` 인스펙터 값을 지원한다.
- `character_motion.tscn`: **Space** 재시작, **P / 1~3** 릴 전환, **N** NM 16강체 ON/OFF, **E** EzCloth ON/OFF, **V** `simMesh`, **T** 라이브 튜닝 드로어, **C** 카메라 전환, **S** 0.25배속, **L** 반복.

```powershell
py -3 -u "$d/prepare_character.py"
py -3 -u "$d/extract_character_motions.py"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_hair.gd"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_sb_motion.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --sb-preview
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --sb-motion
py -3 "$d/encode.py" D:/Github/output/MotionStudio/incoming/nm/Character-Motion-EzCloth-Live.mp4 --sb-motion
```

## 외부 잔털 카드 중심 반투명 헤어 셰이더 (2-Pass)

이브(`MI_EVE_HR_01_TypeA.001`, `MI_EVE_HR_01_Tail_TypeA`)와 타키(`MI_CH_M_NA_21_Hair_New`)의 헤어 텍스처는 UV 왼쪽(`U < 0.50`, U0~U3)이 두꺼운 내부 볼륨 카드, 오른쪽(`U >= 0.50`, U4~U7)이 외부 잔털·가느다란 날림 카드이며, 타키의 `MI_CH_M_NA_21_Hair_New2`(556 폴리곤)는 100% 외부 잔털 전용 카드다.

- `prepare_character.py`: Cycles `MAP_RANGE(0.225, 0.442)`의 이진 컷아웃 압축을 제거하고 완만한 노이즈 플로어 리맵(타키 `(a-0.04)/0.90`, 이브 `(a-0.02)/0.96`)으로 중간 알파 계조를 보존했다.
- `hair_core.gdshader` (Pass 1): `U < wisp_u_cutoff` 내부 볼륨 카드를 `depth_draw_opaque` + `ALPHA_SCISSOR_THRESHOLD`로 먼저 기록해 깊이 정렬 깨짐을 차단한다.
- `hair_wisp.gdshader` (Pass 2 `next_pass` / `Hair_New2` 단독): 외부 잔털 카드(`U >= wisp_u_cutoff` 또는 `is_wisp_only=1.0`)와 내부 카드의 얇은 테두리(`tex.a < core_cutoff`)를 `blend_mix` + `depth_draw_never` + Fresnel 림/백라이트로 부드럽게 반투명 렌더링한다.
- `hair_bangs.gdshader` + 5단계 `render_priority` 소팅: `prepare_character.py`가 앞머리 아일랜드(`MI_EVE_HR_01_Bangs` 202개, `MI_CH_M_NA_21_Hair_Bangs` 209개)를 분리하고 모든 헤어 카드를 내부→외부 순으로 재정렬한다(타키 역전율 `44.2% -> 0.00%`, 이브 앞머리 `32.3% -> 1.72%`). 렌더 우선순위는 **아이섀도/눈물선/플라스틱(0) < 눈썹(1) < 뒤·두피 잔털(2) < 앞머리 본체(3) < 앞머리 잔털·`Hair_New2`(4)** 순이다.
- `ezcloth_tuner.gd` 및 `character_motion.gd` `@export`: `Bangs Opacity`, `Wisp Opacity`, `Wisp Softness`, `Wisp U Split`, `Rim Glow` 슬라이더로 캐릭터별(`BOTH`/`EVE`/`TACHY`) 실시간 조정이 가능하다.

```powershell
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --hair-compare
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --bangs-sort-qa
```

## 1v1 플레이 가능 대전 게임 · 철권 카메라 · 칼 그립 보정 (`character_versus.tscn`)

원작 `UAnimSequence` **41종**(이브 21종, 타키 20종: NPC + PC 타키모드 + 보스 `0.872×` 리타게팅, 3D 횡이동 4종 포함)을 인플레이스 루트 모션(`rm`)과 함께 `local/nm/fighter_motions.json`으로 이관하고, 크로스페이드 기반 **21상태 모션 그래프(`motion_graph.gd`)**, **철권 스타일 3D 다이나믹 카메라(`tekken_camera.gd`)**, **보정된 오른손 칼 그립(`avatar.gd`)**, 16강체 NM·EzCloth·반투명 헤어를 결합한 1v1 대전 게임이다.

- **조작키**: `A/D` 전후 이동 · `W/S` 3D 횡이동(`SidestepIn`/`SidestepOut`) · `J` 약공격(3연타) · `K` 강공격(가드 크러시) · `Space` 가드/저스트 패리 · `L` 회피(iFrame + 대시어택) · `P2` 방향키/`Numpad 1~3`/`Numpad 0` · `C` 철권 3D 카메라 ↔ 클래식 2.5D 전환 · `G` 모션 그래프·카메라 2탭 라이브 튜닝 · `T` 헤어 튜닝 · `V` `simMesh` · `N` NM ON/OFF · `F1` 모드 전환(`P1 vs CPU` / `CPU vs CPU` / `P1 vs P2`) · `R` 재경기
- **루트 모션**은 기본 ON이다. `M` 키 또는 왼쪽 위 `Root Motion` 버튼으로 두 캐릭터의 걷기, 전후 회피, 좌우 스텝, 대시 공격과 일반 공격에 적용한다. ON에서는 이동 곡선에 `G` 패널의 `Root Scale`을 곱한다. OFF에서는 이동과 대시가 기존 고정 속도로 전환되고 일반 공격의 전진 이동은 꺼진다. 피격 밀림은 두 모드에서 동일하다. 재경기 시 토글과 배율을 유지한다.
- **이동 곡선**은 장면 초기화 시 계산한다. 이브의 대시 공격은 골반 이동량(`rm`)과 인플레이스 루트 오프셋(`rp.z`) 변화로 원래 루트 이동을 복원한다. 아카이브의 걷기 클립은 `rm`이 0이고 회피와 타키 대시의 루트는 제자리에 있어 발과 발끝의 이동으로 거리를 추정한다. 발 높이로 지지 비율을 계산하고 반대 방향의 동작은 제외한다. 이동 거리는 클립 시간에 맞춰 보간하며 걷기가 반복될 때 한 주기의 거리를 누적한다.
- **모션 그래프 상태(21종)**: `Idle`, `WalkFwd`, `WalkBack`, `EvadeFwd`, `EvadeBack`, `SidestepIn`, `SidestepOut`, `Light1`, `Light2`, `Light3`, `Heavy`, `DashAttack`, `ParryCounter`, `GuardHold`, `GuardHit`, `JustParry`, `HitLight`, `HitHeavy`, `ParryStagger`, `Groggy`, `KnockDown`.
- **모션 그래프 개선**: `Light1/2` 트래킹(`tracking=true`) 및 `Light3`/`Heavy`/`DashAttack`/`ParryCounter` 비추적(`tracking=false`, 횡이동 회피 + `1.20×` 사이드 퍼니시), `WalkFwd ↔ WalkBack` 위상 매칭 블렌드, 비대칭 블렌드 커브(공격/피격 `t^0.65`, 이동/복귀 `smoothstep`), 히트 확정 시 캔슬 오픈 `-0.04s` 단축, 공격 회복 `>= 0.78` 구간 가드/회피/횡이동 조기 캔슬.
- **철권 3D 카메라(`tekken_camera.gd`)**: 전투축 추적(`±26°` 클램프), 뒷벽(`X ∈ [-6.65, +6.65], Z = -4.8`) 빈 공간 노출 차단, 전신 스켈레톤 AABB 기반 프러스텀 안전 거리 계산, 이벤트별 오빗·펀치인 줌·더치 롤·슬로모션(`COMBO_PUNCH`, `SIDE_PUNISH`, `JUST_PARRY`, `GUARD_BREAK`, `KO_ORBIT`). `G` 패널 `CAMERA` 탭에서 실시간 텔레메트리와 5개 파라미터(`Orbit Yaw°`, `Zoom`, `Dutch Roll°`, `Slow-Mo`, `Damping`) 조정 가능.
- **칼 그립 보정(`avatar.gd`)**: 기존 `SC_WeaponConstraint`의 보스/NPC 회전 불일치와 `-SC.Z` 수직 오프셋을 제거하고, `Bip001-R-Hand` 로컬 공간 기준 주먹 중심(`(0, 0.0588, 0.0262)`)과 칼날 축(`pinky→index`)으로 고정했다. 원작 `Eve_Sword_Beta_Idle f=0`의 오른손 15본 그립 쿼터니언을 강제 적용해 오픈핸드 클립(`Tachy Idle`, `Groggy` 등)에서도 손가락이 손잡이를 감싸도록 보정했다(`character_motion.tscn`·`character_versus.tscn` 공통). 코너 벽 밀림 반발(`55%` 공격자 전달)도 적용했다.
- **전투 규칙**: 가드 시 정확히 `8%` 칩 대미지, 체간 0 소진 시 가드 브레이크(`Groggy` + `1.0s` 재방어 잠금), 저스트 패리 시 무대미지 + 공격자 `ParryStagger` + 즉시 `ParryCounter` 캔슬, 회피 iFrame 무적.

```powershell
py -3 -u "$d/extract_fighter_motions.py"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_versus.gd"
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --grip-qa
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --versus-preview
& $g --fixed-fps 60 --path . --script "res://$d/compare.gd" -- --versus-video
py -3 "$d/encode.py" D:/Github/output/MotionStudio/incoming/nm/Character-Versus-Gameplay.mp4 --versus
```

## 웹 캐릭터 뷰어 · 치트 · 디버그 · 프로파일러 (`web_viewer.tscn` / `web_debug/`)

상단 Godot 4.7.2 WebGL2(싱글스레드 WASM) 캐릭터 뷰어(`EVE` / `TACHY` / `BOTH`, 오빗/패닝/줌/터치, 카메라 프리셋 6종, 3D 바람 화살표 기즈모)와 하단 5탭 디버그·튜닝 워크벤치를 제공한다.

- **상단 Godot 4.7.2 WebGL2 뷰어** — `EVE` / `TACHY` / `BOTH`, 오빗/패닝/휠 줌, **모바일 멀티터치 핀치 줌·2손가락 높이 이동**, 트랙패드 `MagnifyGesture`/Ctrl+휠 줌, 카메라 프리셋 6종, 3D 바람 화살표 기즈모. 터치 드래그 중에는 단일 손가락 오빗과 브라우저 기본 핀치/스크롤을 차단한다(`pointing/emulate_mouse_from_touch=false`, `touch-action: none`).
- **상단 캐릭터 턴테이블 · 점프 바(`.stage-bar`)**: 헤더 바로 아래에 캐릭터 자체 Y축 회전 스크럽 바(`-180°~+180°`, `0°` 리셋 버튼)와 **모션 변경 없이 위치만 점프하는 `Jump ↑` 버튼**(수직 탄도 `v=4.2m/s`, `g=15.5m/s²`, 최고 `0.604m`, 헤어·포니테일 관성 반응 유지)을 배치했다.
- **튜닝 상태 저장 · 로드 · 리셋(`/api/tuning` + `localStorage`)**: 상단 바(`저장`/`로드`/`리셋`)와 클로스 탭(`저장`/`로드`/`튜닝 리셋`, 상태 배지)이 동기화되며, 서버(`D:\Github\output\MotionStudio\web-viewer\tuning_state.json`, 원자적 저장)와 브라우저 `localStorage`를 이중 저장한다. 로드 시 서버 우선, 없으면 브라우저 저장본을 자동 복원한다.
- **모션 선택**: `fighter_motions.json`에서 분할된 41개 클립 필터/검색/타임라인 스크러빙/프레임 스텝(`-1f`/`+1f`)/루프/자동 순환.
- **클로스 · 헤어 튜닝**: `btCloth` 기반 `EzCloth` 스프링 16개 슬라이더(`Natural`, `Silky`, `Free Flow`, `Stiff`, `Wind Test`, `Zero-G` 프리셋, `damping` `0.005~0.45`, `local_range_scale` `0.20~3.00`, `Bang Alpha Stiff`, `Bang Bend`, `Bang Angle °`, `Bang Lift`, `Side Wisp`, `simMesh Wire`, `Reset Cloth`) 및 2-Pass 헤어·속눈썹(`eyelash.gdshader`, `render_priority=2`) 반투명 셰이더 7개 슬라이더(`Lash Opacity`, `Tip Softness` 포함, `Alpha Stiff Map` 히트맵 토글). 상단 바 **`반투명 ON / OFF`** 버튼(하단 탭 `반투명 OFF` 체크박스와 양방향 동기화)은 헤어·속눈썹 머티리얼을 반투명 셰이더와 실제 불투명/컷아웃 머티리얼 사이에서 즉시 교체한다. `Free Flow`는 웹 뷰어 기본 프리셋으로, 회전 관성·스트랜드별 진행 파동 바람·서브스텝 감쇠 보정·실시간 등/어깨/팔 충돌체로 포니테일·장발이 자유롭게 찰랑거린다.
- **옆머리 고정 · 앞머리 분리/하늘 휘날림 · 팔 충돌체 · 포니테일 10체인 분리/뿌리 고정 · 2열 사각 심메시 · 텍스처 알파 튜닝**:
  1. **균일 2열 사각 카드 심메시(Quad-Card SimMesh)**: 이브 18체인(`232p / 846l / 98q / 95b`, `dy_err=0.0011`, `corner_deg=90.0°`)과 타키 10체인(`100p / 340l / 40q / 40b`, `dy_err=0.010`, `corner_deg=90.0°`) 모두 최소 2열(`min_cols=2`) 균일 사각 스트립과 가로 폭·대각선 전단 스프링, 평행 운송 기반 3축 리본 프레임으로 구성해 본을 구동한다.
  2. **앞머리 뱅 vs 옆머리 완전 분리 & 하늘 휘날림 · Local Range Normal Distance**: 실제 메시 결 경계(`±42°`) 기준으로 `EzHair_Bang_*`(앞머리 4체인, 전방 `dz=+0.35`, `COLOR_0.a` `1.00->0.201`)와 `EzHair_Side_*`(옆머리 4체인, 후방 `dz=-0.18`, `row <= 2` 관자놀이 고정 `max_side_mm=0.0`)의 본·스킨 가중치·물리를 완전 분리했다. 앞머리는 점프 하강 상대 공기저항(`rel_air_l`)·`fall_speed` 기반 `bang_lift` 연동, 비대칭 상향 허용 굽힘 콘(`Bang Angle °` 상한 `75°`), Local Range 확장(`max_tip_range=0.18`, 하드캡 `0.26m`)으로 바람·점프 모두에서 부드럽게 하늘로 솟는다(`lift_y_mm=87.6mm`, `jump_lift_mm=84.8mm`, `max_bang_deg=47.82°`, `r1_mm=1.8mm` vs `tip_mm=70.2mm`, `gap_mm=1.5mm`). 또한 `btClothSpringSolver.h` 규격의 부위별 Local Range 노멀 거리 제약(`use_min_normal_dist`, `min_normal_dist`, `use_max_normal_dist`, `max_normal_dist`, `normal_stiffness`)을 추가해 웹 뷰어(`Min Normal Dist` / `Max Normal Dist` / `Normal Stiff`)에서 저장·로드·리셋까지 지원한다(`nd_max_mm=16.6mm`, `nd_min_mm=0.0mm`, `nd_ok=true`, `avg_ez_ms=2.3ms`).
  3. **포니테일 팔 충돌체**: 좌/우 상완(`r=0.068m`)·전완(`r=0.056m`) 캡슐 4개와 어깨(`r=0.088m`)·손(`r=0.052m`) 구 4개를 실시간 애니메이션 본 좌표로 갱신하고, `simMesh Wire`에서 에메랄드 와이어프레임으로 표시한다. Local Range 클램핑 이후 6회 접선 슬라이드 투영을 수행해 팔 겹침·회귀 오류 없이 회피한다(`min_arm_mm=0.0`, `audit_errors=0`).
  4. **포니테일 10체인(1 Core + 9 Ring) 1:1 독립 매핑 · 뿌리 고정 · POCS 뭉침/벌어짐 방지**: `CH_P_EVE_Hair_PonyTail_2`(110개 연결 아일랜드, 17,309 정점)의 3D 커브를 정점 가중 Ward 계층 클러스터링(`k=10`)으로 분석해 내부 코어 1개(`C00 Ab-TL-HairB`, 기존 8본 `B02..09`)와 외부 링 9개(`C01~C09 EzTail_01..09`, 신규 63본)로 1:1 배타 분할했다(`eve.glb` **288본**, `cross_chain_verts=0`, `EzTail_04_03 +30°`: `chain_max=0.5553m`, `tie_root_max=0.000000m`, `other_9chains_max=0.000000m`, `face_max=0.000000m`). `Ab-TL-HairB01` 머리끈 본을 강체 고정하고(`root_drift_mm=0.0`), 체인 간 접착 링크를 제거(`inter_links=0`)한 뒤, 포니테일 `max_tip_range=0.26`(프리셋 단조성 `Stiff 78.0 < Natural 325.0 < Wind 455.0 / Silky 460.0mm`)과 평탄화 `Packed*Array` 기반 2라운드 POCS 교대 투영(`_project_colliders_and_range` ↔ `_separate_chain_groups`, `ratio=0.80`, `min_d=0.016`, `max_d=0.032`, 상대 변위 `max_rel_disp=0.04~0.20m`)으로 뭉침·벌어짐을 동시에 억제한다(`min_tail_sep_mm=16.0mm`, `tail_indep_mm=203.2mm`, 10색 구분 와이어프레임).
  5. **Cloth 부위별 선택 튜닝 · 알파 고정↔자유 영역 그래프 · 성능 최적화 · 이중 알파 수정**:
     - 부위 선택(`전체`/`앞머리`/`옆머리`/`포니테일`/`타키`): 부위별 독립 `part_params`(`enabled`, 스프링·감쇠·중력·범위·`wind_scale`·`tail_anti_clump`·`tail_anti_splay` 등) 및 `v2` 튜닝 저장/로드/리셋을 지원한다.
     - 알파 고정↔자유 영역 조절 그래프(`eval_alpha_curve`): 3개 드래그 핸들(`F` 고정 끝, `M` 전이 곡선, `L` 자유 시작/하한)과 프리셋으로 파티클 질량·복원력·바람·옆머리 잠금 및 앞머리 3D 히트맵(`Alpha Stiff Map`)을 실시간 갱신한다.
     - BladeLook 헤어 알파 이중 보정 수정 반영: PNG 베이크 알파(`tex.a`)와 물리 강성(`COLOR.a`)을 분리해 `bangs_opacity=1.0`, `wisp_opacity=1.0`, `wisp_softness=1.0`, `tip_softness=0.0`, `core_fringe_opacity=1.0`(앞머리 중복 패스 `0`)을 기본값으로 적용하고, `bangs_softness`/`u_fade`/`smoothstep` 재감쇠를 제거했다. `v1→v2` 로드 시 구 기본값 필드만 자동 치환하며 사용자 수동 튜닝값은 보존한다.
     - CPU/GPU 성능 최적화(`v=1797779231`): 정적 아레나 2배치(음영/발광) + 단일 직교 그림자(`1024px`, `max_distance=14m`) + 유휴 NM 16강체 슬립 + 평탄화 링크/본 보간 버퍼/팔 AABB 빠른 기각/쿼드 통계 캐싱으로 **헤드리스 `ez_ms` `7.48 → 2.51ms`, WebGL2 `ezcloth_ms` `9.7 → 4.4ms`, Draw Calls `177 → 54`, FPS `20 → 44`(타키 근접 `56 FPS` / `28` 드로우콜)** 로 개선했다.
  5. **텍스처 헤어 알파 반투명 튜닝**: `bake_hair_material()`에 수평 방향 3×3 마이크로 페더링, `hair_id` 섬유별 투과 변조, UV 좌/우 알파 롤오프(`u<0.5: pow(a,1.15)*0.90`, `u>=0.5 / Hair_New2: pow(a,1.28)*0.80`), 2-Pass RGB 엣지 색 번짐을 적용하고 불투명 비교 컷아웃 임계값을 `0.40`으로 낮췄다(중간 알파 비율: 이브 `16.6% -> 26.2%`, 타키 `Hair_New` `16.2% -> 23.1%`, `Hair_New2` `alpha_mid=10.7%`).
  6. **앞머리 뿌리→끝단 버텍스 알파 스티프니스 그라데이션(`COLOR_0.a`)**: `prepare_character.py`가 헤어 카드 아일랜드별 3D 엣지 Dijkstra 최단거리 기반으로 뿌리(`1.0`)→끝단 그라데이션을 `COLOR_0.a`에 베이크(`export_vertex_color="ACTIVE"`)하고 비페인팅 메시의 구 블랙 `color_attributes`를 제거해 눈·팔 어두워짐을 차단했다. `ezcloth_hair.gd`는 해당 값을 역거리 가중 샘플링해(`bang_vtx_alpha=1.00->0.201`, `sampled=true`) 파티클 질량·복원력·바람·측면/굽힘·안티킹크 콘 각도를 연속 변조하고, `hair_bangs.gdshader`는 `Tip Softness` 페더링과 `Alpha Stiff Map` 히트맵 토글을 제공한다.
- **바람 조절**: 인터랙티브 360° Wind Vector Compass + 강도/방위각/고도각/돌풍/난류 주파수 슬라이더 + 4종 프리셋(`Calm`, `Breeze`, `Side Gale`, `Updraft Storm`) + 3D 바람 화살표 기즈모.
- **치트 · 디버그**: 16강체 NM 충격 테스트(`Hit Front/Back/Left/Right`, `Heavy Slam`), 무기/그립/턴테이블 오빗 토글, 라이브 설정 JSON 내보내기/복사/적용.
- **프로파일러**: 6×2 KPI(FPS, Frame Avg/P95, EzCloth, Anim/NM, Draw Calls, Triangles, Mem, Cloth Mesh, Min Face Gap, Peak Swing, Audit Errs) + 60샘플 타이밍 그래프 + 브리지 이벤트 로그.
- **웹 빌드 특징**: `build_web.py`는 텍스처를 1024px 이하로 축소(알파 맵은 PNG 유지, 불투명 맵은 JPEG)해 `D:\Github\output\MotionStudio\web-viewer\dist`에 내보내고, `server.mjs`는 `gzip` 캐시로 서빙한다. 웹에서는 브라우저 `fetch()`가 이미 `gzip`을 해제하므로 `web_viewer.gd`에서 `HTTPRequest.accept_gzip = false`로 이중 해제를 방지한다.

```powershell
py -3 -u "$d/web_debug/build_web.py"              # 전체 빌드 (GLB 최적화 + 41클립 분할 + Godot Web export)
py -3 -u "$d/web_debug/build_web.py" --skip-glb   # 스크립트/UI만 빠른 재빌드
& 'D:\Github\GoDotProjects\artifacts\local-runtime\node24\node.exe' "$d/web_debug/server.mjs"
& $g --headless --fixed-fps 60 --path . --script "res://$d/verify_web_viewer.gd"
```
