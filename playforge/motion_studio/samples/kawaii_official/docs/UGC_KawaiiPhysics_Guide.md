# MotionStudio KawaiiPhysics UGC 제작 가이드

KawaiiPhysics 공식 샘플(v1.21.0)을 Godot로 재구성한 결과를 바탕으로, MotionStudio에서 흔들림 본(머리카락·스커트·액세서리)을 설정하는 방법을 정리했다. 화면은 모두 실제 MotionStudio 앱에서 찍었다. 같은 캐릭터와 설정을 UE 공식 샘플(원본), Godot 재구성(스튜디오)과 나란히 놓고 비교할 수 있다.

| 항목 | 내용 |
| --- | --- |
| 대상 | MotionStudio로 캐릭터를 올리고 KawaiiPhysics를 설정하는 UGC 제작자 |
| 기준 원본 | pafuhana1213/KawaiiPhysics `20260624-v1.21.0` 샘플 맵 `L_KawaiiPhysicsSample`, UE 5.6 |
| 설정 형식 | KawaiiPhysics v6 `kawaii_modifiers.json` (`schemaVersion: 6`) |
| 예제 키트 | `.local-assets/ugc_kit/<case>/` (GLB + JSON 5종, `tools/kps_pipeline.py ugc-kit`로 생성) |
| 증거 샷 | `.local-assets/evidence/` (원본·스튜디오·모션 스튜디오, `EVIDENCE.md` 색인) |

---

## 1. 증거 샷 세 가지

| 구분 | 무엇인가 | 카메라 |
| --- | --- | --- |
| **원본** | UE 5.6 에디터 PIE로 돌린 공식 샘플 맵 | 공식 맵에 예제별로 추가한 `CAM_<예제번호>` (1600x900, 수평 FOV 60) |
| **스튜디오** | 같은 맵·캐릭터·KawaiiPhysics 설정을 Godot에 재구성한 장면 (`scenes/kps_compare.tscn`) | 원본과 같은 카메라, 같은 시뮬레이션 프레임(60 fps 고정, frame 60/120) |
| **모션 스튜디오** | MotionStudio 앱에서 UGC 흐름(GLB 가져오기 → 배치 → 설정 JSON 적용)으로 같은 캐릭터와 설정을 돌린 화면 | 앱 기본 추적 카메라 |

원본과 스튜디오는 같은 카메라라서 픽셀 단위로 겹쳐 볼 수 있다. Godot 에디터나 실행 화면에서 `kps_compare.tscn`을 열고 Overlay / Difference / Wipe 모드를 고른다. 모션 스튜디오 화면은 같은 설정이 제작 도구에서도 같은 구조로 동작한다는 증거다. 카메라와 배경이 다르니 픽셀 비교 대상은 아니다.

![1-1 기본 예제: 원본 · 스튜디오 · 모션 스튜디오](images/01_basic_hair_3way.jpg)

---

## 2. 준비물

### 2.1 캐릭터 GLB

MotionStudio의 GLB 가져오기는 다음 조건을 검사한다.

| 조건 | 이유 |
| --- | --- |
| glTF 2.0 **바이너리(.glb)**, 256 MiB 이하 | 가져오기 상한 |
| 텍스처·버퍼가 **모두 GLB 안에 포함**(외부 URI 없음) | 캐시 폴더로 복사한 뒤 원본과 SHA-256을 비교 |
| **Skeleton3D 1개 + AnimationPlayer 1개**, 클립 1개 이상 | 동작 상태(Idle/Walk/Run/Jump)에 연결할 클립이 필요. 흔들림만 보여 줄 소품도 1초짜리 정지 클립을 넣는다 |
| 미터 단위, Y-up | Godot 기준. UE에서 내보낼 때는 균등 배율 0.01 |
| 스킨 가중치가 정점마다 합 1 | 아래 주의 참고 |

> **주의: UE 5.6 glTF 내보내기의 스킨 가중치 손상.** 본 영향 수가 가변인 섹션(이 샘플에서는 `test_kano1` 몸통, 본 260개)은 UE glTF 내보내기가 가중치를 깨뜨려 내보낸다. 정점별 가중치 합이 0~1459/255로 흩어지고, Godot에서는 팔다리가 바닥 원점 쪽으로 찢어져 보인다. 같은 메시를 **FBX로도 내보내 가중치를 옮겨 담으면** 해결된다. 이 샘플 파이프라인은 `ue-reexport-kano` 단계에서 FBX를 함께 내보내고, 위치가 같은 정점끼리 가중치를 복사한다(`scripts/kps_world.gd` `_repair_skin_weights`). 키트의 GLB는 이미 고친 파일이다. 재구성 테스트의 "skinned meshes carry normalized weights" 항목이 이 문제를 잡아낸다.

### 2.2 KawaiiPhysics 설정 `kawaii_modifiers.json`

모디파이어(UE AnimGraph의 KawaiiPhysics 노드 하나) 목록이다. 길이 단위는 **UE와 같은 cm**이고, 회전은 UE Rotator(pitch/yaw/roll, 도)를 쓴다. 코덱이 Godot 좌표로 바꿔 준다.

```json
{
  "schemaVersion": 6,
  "modifiers": [
    {
      "type": "KawaiiPhysics",
      "name": "main:AnimGraphNode_KawaiiPhysics",
      "rootBone": "L_skirtA_spo",
      "additionalRootBones": ["R_skirtA2", "R_skirtB2"],
      "excludeBones": [],
      "physicsSettings": {
        "damping": 0.1, "stiffness": 0.05,
        "worldDampingLocation": 0.8, "worldDampingRotation": 0.8,
        "radius": 5.0, "limitAngle": 60.0
      },
      "gravity": {"x": 0, "y": 0, "z": 0},
      "dummyBoneLength": 5.0,
      "limits": [
        {"type": "Capsule", "drivingBone": "L_leg1", "radius": 5.0, "length": 6.0,
         "offsetLocation": {"x": 7.5, "y": 0, "z": 0},
         "offsetRotation": {"pitch": -90, "yaw": -85.79, "roll": 85.79}}
      ],
      "syncBones": [
        {"bone": "L_leg2", "targetRoots": [{"bone": "L_skirtA2", "includeChildBones": true}],
         "globalScale": {"x": 0.5, "y": 0.5, "z": 0.5},
         "applyDirectionX": "None", "applyDirectionY": "Positive", "applyDirectionZ": "Positive"}
      ],
      "boneConstraints": [],
      "alpha": 1.0
    }
  ]
}
```

| 필드 | 의미 | 샘플에서 쓴 값 |
| --- | --- | --- |
| `rootBone` / `additionalRootBones` | 시뮬레이션할 체인의 시작 본(자식 전체 포함) | 트윈테일 `TwintailA_L`, 스커트 `L_skirtA1` + 추가 11개 |
| `excludeBones` | 체인에서 뺄 본 | 스커트 고정 본 5개 |
| `physicsSettings.damping` | 속도 감쇠(0~1). 클수록 빨리 멈춘다 | 0.1 (기본), 0.135~0.15 (kano) |
| `physicsSettings.stiffness` | 원래 포즈로 돌아가려는 힘(0~1) | 0.05 (기본), 0.007~0.035 (kano) |
| `worldDampingLocation/Rotation` | 캐릭터가 이동·회전할 때 체인이 끌려가는 정도(1이면 관성 없음) | 0.8 |
| `radius` | 본 충돌 반지름(cm) | 1.1~10 |
| `limitAngle` | 부모 방향 기준 최대 꺾임 각(도). 0이면 제한 없음 | 30~130 |
| `gravity` | 중력(cm/s²). KawaiiPhysics 기본값은 0이고 흔들림은 관성으로 만든다 | 0 |
| `dummyBoneLength` | 끝 본 뒤에 붙이는 가상 본 길이(cm). 끝부분의 흔들림을 살린다 | 0~20 |
| `limits[]` | 충돌체: `Sphere`, `Capsule`, `Box`, `Planar`(+ `TaperedCapsule`) | 머리·다리·몸통 |
| `syncBones[]` | 소스 본의 움직임을 대상 체인에 그대로 밀어 넣는다(다리 → 스커트) | 4-8 예제 |
| `boneConstraints[]` | 두 본 사이 거리 유지(XPBD). 스커트 고리가 벌어지지 않게 한다 | 4-5 예제 12쌍, kano 스커트 48쌍 |

---

## 3. MotionStudio 작업 순서

아래 순서는 `tools/kps_capture_motionstudio.gd`가 자동으로 재현하는 흐름과 같다.

![MotionStudio 전체 화면 (05 kano 전체 설정, 시뮬레이션 중)](images/05_full_setup_kano_app.jpg)

1. **장면 만들기**: 왼쪽 아래 `▸ 장면 · 에셋 구성`을 펼치고 `바닥 추가`, `조명 추가`를 누른다.
2. **GLB 가져오기**: `File ▸ Import GLB...`로 캐릭터 `.glb`를 고른다. 성공하면 상태 줄에 `가져오기 완료 · <이름>-<해시> · 클립 N개 · 미터 단위`가 표시되고, `캐릭터 에셋` 목록에 `<파일명>-<SHA 앞 12자>`가 생긴다.
3. **캐릭터 배치**: 에셋을 선택하고 `캐릭터 배치`를 누른다. 왼쪽 트리에 `Character / Model / AnimationPlayer`가 생긴다.
4. **클립 연결**: `동작 상태 & 클립 바인딩`에서 상태(Idle, Walk, Run, Jump)와 클립을 하나씩 골라 `모션 연결`을 누른다. 흔들림 확인만 할 때는 모든 상태에 같은 클립을 연결해도 된다. 그래프의 상태 박스에 `Idle · Run`처럼 연결된 클립 이름이 표시된다.
5. **카메라 추가**: `카메라 추가`(추적 카메라)를 누른다. 바닥·카메라·캐릭터·클립 연결이 모두 갖춰져야 시뮬레이션을 시작할 수 있다.
6. **KawaiiPhysics 설정 적용**: 설정 JSON은 로컬 MCP 브리지로 넣는다.
   - `Network ▸ Toggle Local MCP Server` (`Shift+N`)를 켠다. 빠른 실행 막대(`Disp ▾ ▸ History & Theme Bar`)의 버튼이 `MCP 연결`로 바뀐다.
   - 터미널에서 다음을 실행한다.
     ```sh
     cd samples/kawaii_official   # MotionStudio를 실행 중인 Godot 프로젝트 (다르면 --project <폴더>)
     python tools/ms_load_kawaii.py .local-assets/ugc_kit/04_sync_bone/kawaii_modifiers.json
     # -> {"isError": false, "chains": 1, "format": "kawaii_modifiers_v6", "ok": true}
     ```
   - 같은 명령에 `.glb`를 주면 GLB `extras.kawaiiPhysicsChains`에 넣어 둔 설정을 읽는다.
   - 브리지는 개발 빌드에서만 열리고 `127.0.0.1:17643`, 세션 토큰(`.local-assets/map-mcp.key`)으로만 접속을 받는다.
7. **확인**: 오른쪽 `KawaiiPhysics` 탭에서 모디파이어·충돌체·SyncBone·XPBD 값을 확인하고 고친다(아래 4장). `Space`로 시뮬레이션을 시작한다. `Disp ▾` 메뉴에서 **Kawaii Colliders** 오버레이, **X-Ray Bones**, **Skinning Heatmap** 보기 모드를 켠다.

### Skinning Heatmap 읽는 법

정점마다 스킨 가중치 × 본 역할을 더해 색으로 보여 준다. **빨강**은 KawaiiPhysics가 움직이는 본에 묶인 정점, **청록·파랑**은 체인 루트(고정점)와 섞인 경계, **회청색**은 애니메이션만 따르는 정점이다. 흔들려야 할 부위가 회청색이면 `rootBone`이 빠진 것이다. 몸통이 빨갛게 번지면 가중치가 체인 본에 잘못 칠해진 것이다. 본 하나만 볼 때는 MCP `set_view_mode {"mode": "heatmap", "inspect_bone": <본 번호>}`로 그 본의 가중치만 표시한다.

### KawaiiPhysics 탭 읽는 법

| 영역 | 내용 |
| --- | --- |
| 모디파이어 선택 + `+Mod` / `Reset` | JSON의 `modifiers[]` 항목. `Reset`은 시뮬레이션 상태만 초기화 |
| 상태 줄 `Root · Limits · Sync · Pairs` | 선택한 모디파이어의 루트 본과 충돌체·SyncBone·XPBD 쌍 개수 |
| Collision Limits | 충돌체 종류, 기준 본(DrivingBone), 반지름·길이(cm). TaperedCapsule은 Radius0/Radius1 사용 |
| SyncBone | Source Bone, TargetRoots, 축별 배율(Scale XYZ), 축별 방향(Both/Positive/Negative/None), 거리 감쇠 |
| XPBD BoneConstraints | Compliance 재질(Concrete~Leather 등), 충돌 전/후 반복 수, 세분화, 자동 끝 본 제약, Sibling Net(옆 체인 연결, Closed Loop) |

물리 계수(damping, stiffness, worldDamping, limitAngle)는 아직 탭에 편집란이 없다. JSON에서 고친 뒤 6단계로 다시 적용한다.

---

## 4. 예제별 설정

예제마다 원본·스튜디오·모션 스튜디오 화면, MotionStudio 설정 화면, 충돌체/본 보기를 함께 실었다. 수치는 재구성 테스트(`tests/kps_reconstruction_test.gd`)에서 UE 포즈와 비교한 KawaiiPhysics 본의 평균 위치 오차다(frame 60 / 120, cm).

### 4.1 기본 트윈테일 (`01_basic_hair`, 원본 예제 1-1 Introduction)

- 캐릭터: GrayChan + ThirdPersonRun. 모디파이어 2개: `TwintailA_L`, `TwintailA_R`
- 설정: damping 0.1, stiffness 0.05, worldDamping 0.8/0.8, radius 3, 충돌체 없음. 가장 단순한 출발점이다.
- 재현 오차: 3.14 / 3.74 cm

![01 3-way](images/01_basic_hair_3way.jpg)

| KawaiiPhysics 탭 | X-Ray Bones |
| --- | --- |
| ![](images/01_basic_hair_settings.jpg) | ![](images/01_basic_hair_xray.jpg) |

만드는 팁: 루트 본만 지정하면 자식 체인 전체가 시뮬레이션된다. 처음에는 damping과 stiffness만 바꿔 보고, 머리카락이 몸을 뚫으면 4.2의 충돌체를 추가한다.

### 4.2 충돌체 배치 (`02_collision_source`, 원본 예제 2-3 Collision Source Type)

- 캐릭터: GrayChan. 모디파이어 1개(트윈테일 좌 + 추가 루트 1개)
- 설정: limitAngle 45, radius 5, dummyBoneLength 15. 충돌체 Sphere 1, Capsule 5, Box 2(머리·몸통·팔)
- 재현 오차: 1.25 / 6.23 cm

![02 3-way](images/02_collision_source_3way.jpg)

| KawaiiPhysics 탭 | Kawaii Colliders 오버레이 |
| --- | --- |
| ![](images/02_collision_source_settings.jpg) | ![](images/02_collision_source_colliders.jpg) |

만드는 팁: 충돌체는 DrivingBone 기준 오프셋(cm)과 회전(Rotator)으로 놓는다. Colliders 오버레이를 켠 채 반지름을 조절해 몸 표면보다 약간 크게 맞춘다. 원본 예제는 같은 충돌체를 AnimNode·DataAsset·PhysicsAsset 세 경로로 공급하는데, MotionStudio에서는 모두 `limits[]` 하나로 정리된다.

### 4.3 스커트와 Bone Constraint (`03_skirt_bone_constraint`, 원본 예제 4-5 Bone Constraint)

- 메시: SKM_Skirt + A_CheckSkirt. 모디파이어 1개(`Root`, 제외 본 5개)
- 설정: radius 10, dummyBoneLength 20, Capsule 1개(`foot_root`), **boneConstraints 12쌍**(옆 스커트 본끼리 거리 유지)
- 재현 오차: 7.02 / 4.93 cm

![03 3-way](images/03_skirt_bone_constraint_3way.jpg)

| KawaiiPhysics 탭 | XPBD / Sibling Net |
| --- | --- |
| ![](images/03_skirt_bone_constraint_settings.jpg) | ![](images/03_skirt_bone_constraint_settings_xpbd.jpg) |

| Kawaii Colliders 오버레이 (Capsule + XPBD 쌍) | Skinning Heatmap |
| --- | --- |
| ![](images/03_skirt_bone_constraint_colliders.jpg) | ![](images/03_skirt_bone_constraint_heatmap.jpg) |

만드는 팁: 스커트처럼 체인이 고리 모양으로 늘어선 경우 체인끼리 묶지 않으면 다리 사이로 벌어진다. `Build Sibling Net`(+ `Closed Loop`)으로 옆 체인 쌍을 자동 생성하거나, `+Pair`로 Bone1/Bone2를 직접 넣는다. Compliance가 단단할수록(Concrete) 고리 모양이 잘 유지된다.

### 4.4 Sync Bone: 다리를 따라가는 스커트 (`04_sync_bone`, 원본 예제 4-8 Sync Bone)

- 캐릭터: test_kano1 + kano_run_cycle. 모디파이어 1개(`L_skirtA_spo` + 추가 루트 8개)
- 설정: limitAngle 60, Capsule 2개(양 허벅지), **SyncBone 1개**: Source `L_leg2` → Targets `L_skirtA2`, `L_skirtB2`, Scale 0.5, 방향 X None / Y Positive / Z Positive
- 재현 오차: 4.68 / 4.34 cm

![04 3-way](images/04_sync_bone_3way.jpg)

| KawaiiPhysics 탭 | Kawaii Colliders 오버레이 |
| --- | --- |
| ![](images/04_sync_bone_settings.jpg) | ![](images/04_sync_bone_colliders.jpg) |

만드는 팁: 충돌체만으로는 빠르게 뛸 때 다리가 스커트를 뚫는다. SyncBone은 다리 본의 이동량을 스커트 체인에 직접 더해 준다. 축별 방향을 `Positive`로 두면 바깥으로 밀어내는 방향만 반영한다. 배율 0.5부터 시작해 다리가 스커트를 뚫지 않을 만큼만 올린다.

### 4.5 전체 제작 설정 (`05_full_setup_kano`, 원본 예제 9-1 Setup Sample "kano" by TA inc.)

- 캐릭터: test_kano1 (UE에서 배율 2). 모디파이어 7개

| 모디파이어 | 루트 | damping / stiffness | limitAngle | 충돌체 | XPBD |
| --- | --- | --- | --- | --- | --- |
| 앞머리 좌 | `L_frontHairA1` (+1) | 0.135 / 0.035 | 30 | Sphere 1 | – |
| 액세서리 | `L_accA1` | 0.15 / 0.007 | 90 | Sphere 13, Capsule 2 | – |
| 스커트 | `L_skirtA1` (+11) | 0.135 / 0.035 | 130 | Capsule 4 | 48쌍 |
| 리본 | `L_ribbon1` (+1) | 0.135 / 0.035 | 60 | Sphere 1 | – |
| 뒷머리 | `L_backHairA1` (+1) | 0.1 / 0.02 | 60 | Sphere 1, Capsule 3 | – |
| 앞머리 중앙 | `C_frontHairA1` (+4) | 0.135 / 0.035 | 60 | Sphere 1 | – |
| 모자 장식 | `R_hatAccA1` (+1) | 0.135 / 0.035 | 30 | Capsule 2 | – |

- 재현 오차: 5.45 / 6.37 cm (381개 본)
- 재현하지 않은 원본 기능: ExternalForces(instanced struct), StiffnessCurve / LimitAngleCurve(곡선 대신 기본값 상수 사용)

![05 3-way](images/05_full_setup_kano_3way.jpg)

| KawaiiPhysics 탭 (스커트 모디파이어) | XPBD / Sibling Net |
| --- | --- |
| ![](images/05_full_setup_kano_settings.jpg) | ![](images/05_full_setup_kano_settings_xpbd.jpg) |

| Kawaii Colliders 오버레이 | X-Ray Bones |
| --- | --- |
| ![](images/05_full_setup_kano_colliders.jpg) | ![](images/05_full_setup_kano_xray.jpg) |

| Skinning Heatmap (앞머리·뒷머리·리본·스커트·장식이 빨강) |
| --- |
| ![](images/05_full_setup_kano_heatmap.jpg) |

만드는 팁: 부위별로 모디파이어를 나눈다. 가볍고 빨리 반응해야 하는 장식은 stiffness를 낮게(0.007), 앞머리처럼 형태를 지켜야 하는 곳은 limitAngle을 작게(30) 둔다. 스커트는 넓은 limitAngle(130)에 Bone Constraint 망으로 형태를 잡는다.

---

## 5. 점검 목록

- [ ] GLB: 스켈레톤 1개, AnimationPlayer 1개, 클립 1개 이상, 외부 리소스 없음, 256 MiB 이하
- [ ] 스킨 가중치: 정점별 합 1. UE glTF로 내보낸 본 260개급 메시는 FBX로 가중치를 다시 확인한다
- [ ] `kawaii_modifiers.json`: `schemaVersion: 6`, `rootBone`과 `limits[].drivingBone`, `syncBones[].bone`의 본 이름이 GLB와 일치(대소문자 포함)
- [ ] 단위: 길이·반지름·오프셋은 cm, 회전은 UE Rotator(도)
- [ ] 동작 상태 4개 모두 클립 연결, 바닥·카메라 추가 후 `Space`
- [ ] Kawaii Colliders 오버레이로 충돌체가 몸 표면을 덮는지, X-Ray로 체인이 끝까지 움직이는지, Heatmap으로 흔들릴 부위만 빨간지 확인
- [ ] 배율: UE 액터에 배율이 있었다면(예: kano, 스커트 x2) 중력·외력은 컴포넌트 배율로 나뉘어 적용된다(UE와 같다)

---

## 6. 재현 범위와 알려진 차이

| 항목 | 상태 |
| --- | --- |
| 카메라 | 34개 예제 카메라 위치·방향 오차 0.00000 m / 0.0000° (UE glTF 카메라 노드 대비) |
| 애니메이션 본 | 보정 후 평균 0.39 cm |
| KawaiiPhysics 본 | 전체 평균 7.62 cm. 예제별 수치는 `test-results/kps_reconstruction_report.json` |
| 화면 MAE | 0.17~0.26. 대부분 조명·재질(UE 그리드 재질, 노출) 차이 |
| 재현하지 않은 원본 기능 | 월드 충돌, 바람, ExternalForces/CustomExternalForces, 공유 충돌체, SkelCompMoveScale ≠ 1, 곡선(Curve) 파라미터, PlanarConstraint, 텔레포트 임계값 변경, Chaos Cloth(3-2) |
| MotionStudio 히트맵 | 수정함. 예전 셰이더는 GPU 스키닝 메시의 `BONE_INDICES`/`BONE_WEIGHTS`를 읽어 전체가 정적 색으로 나왔다(본 256개 상한, 가중치 4개까지만 반영). 지금은 메시의 스킨 데이터로 정점 색에 미리 구워 넣으므로 본 수·가중치 수 제한이 없다 |
| kano 재질 | 다리 셰이딩이 원본보다 어둡다. 형태와 실루엣은 일치하고, 재질 베이크 차이다 |

## 7. 다시 만들기

```sh
cd samples/kawaii_official
python tools/kps_pipeline.py all                 # UE 카메라·내보내기·캡처 → Godot 데이터·테스트·스튜디오 샷
python tools/kps_pipeline.py ugc-kit             # 예제 키트 (GLB + kawaii_modifiers.json)
python tools/kps_pipeline.py motionstudio-capture  # 모션 스튜디오 화면·설정 샷
python tools/kps_evidence_sheets.py              # 3-way 시트, EVIDENCE.md, 가이드 이미지
python tools/kps_guide_pdf.py                    # 이 문서 → PDF
```

모든 도구는 콘솔 창 없이 실행된다. Godot 렌더링 창은 화면 밖에서 포커스 없이 열리므로 마우스나 키보드 입력을 빼앗지 않는다.
