# EzCloth LOD 사용과 측정

캐릭터의 LOD 변경 이벤트에서 각 Cloth 인스턴스에 `set_character_lod`를 호출한다.
기존 에셋은 설정 전까지 원래 시뮬레이션과 충돌 순서를 사용한다.
Cloth와 Collision은 독립적으로 결정된다. 파츠 키는 캐릭터 제작자가 정한다.

```gdscript
const Policy = preload("res://addons/motion_studio_ezcloth/runtime/cloth_lod.gd")
var policy := Policy.new()

func setup():
    policy.character_levels[2] = {"cloth": 1, "collision": 2}
    policy.global_cloth_override = Policy.AUTO
    policy.global_collision_override = Policy.AUTO
    policy.part_overrides["tie"] = {"cloth": 2, "collision": 4}
    policy.part_overrides["skirt"] = {"collision": 0}

func character_lod_changed(level: int):
    for id in cloth_by_part:
        cloth_by_part[id].set_character_lod(level, policy, id)
```

파츠 필드 생략은 상위 설정 상속, `"auto"`는 캐릭터 매핑 직접 사용이다.
`policy.apply(cloth, character_name, distance_m, part_id)`는 캐릭터명 또는 거리 기반 대안이다.
Cloth 0은 원본 튜닝을 사용하고 1~3은 `set_preset`으로 변경할 수 있다. 4는 애니메이션 포즈로 복귀한다.
사전 제작된 constraintProfile은 단일 솔브와 기존 제약 구성을 유지하고 갱신 주기를 변경한다.
iterations는 일반 스프링 경로에서 사용한다. 기존 packed 및 XPBD 전용 경로의 내부 반복 규칙은 유지한다.
SimMesh 해상도는 바뀌지 않는다.

## 충돌체 데이터

- Collision -1은 기존 경로, 0~2는 64·32·16면, 3은 Simple, 4는 OFF다.
- 기존 동적 캡슐에서는 두 끝 구의 지지 평면으로 근사 Hull을 만든다. 반경 5m 초과 지면은 해석적으로 처리한다.
- 명시적 0~3은 동일한 최종 투영 단계에서 비교한다. 3은 해석적 캡슐이며 -1의 서브스텝 충돌과 처리 순서가 다르다.
- 공유 `EzClothCollisionSet`의 `lod_mask`는 하위 네 비트로 0~3을 지정한다. 예를 들어 3은 LOD 0과 1, 8은 LOD 3이다. 생략 시 모든 단계에서 활성화된다. -1은 마스크 선택을 적용하지 않는다.
- 실제 피부 기반 형상은 `Policy.skin_hulls(vertices, joints, weights, inverse_bind, selected_bones)`로 바인드 공간에서 준비한다.
  위치는 미터 단위이며 inverse_bind는 동일한 공간을 본 로컬로 변환한다. 본 인덱스는 드라이버 배열과 같아야 한다.
  반환 배열에 LOD 3용 캡슐을 추가해 `configure`에 한 번 전달하고 매 프레임 `set_driver_poses`를 갱신한다.
  공유 세트와 동적 캡슐에 동일 부위를 중복 등록하지 않는다. 마스크가 있는 복수 형상은 명시적 LOD를 선택한 뒤 사용한다.

## 재현

웹의 `replay.html?id=ten_02` 실시간 모드에서 벤치마크를 시작한다. 동일 클립을 0프레임에서 재시작하며 8프레임 준비 후 최대 60프레임을 측정한다.
캐릭터 회전이나 점프가 진행 중이면 정지한 후 측정한다. 실행 중 설정 변경은 무시하며 취소·완료 시 기존 LOD와 재생 프레임으로 복귀한다.

- Cloth는 네이티브 solve 구간 평균이고 충돌 시간을 포함한다. P95는 같은 시간의 95백분위다. 렌더링, 본 매핑, 품질 검사는 제외된다.
- 접촉은 동적 형상에서 프레임당 보정한 횟수다. 삼각형 옵션은 동적 형상에 대해 무게중심 접촉을 추가한다.
- 침투는 공통 캡슐 대비 최대 침투 깊이, 간격은 가장 가까운 캡슐에 대한 양의 간격 평균이다. 입자와 삼각형 중심을 측정한다. 피부 표면의 실제 관통이나 주름의 시각 품질과 동일한 지표는 아니다.
- 사용자 지정 공유 세트는 충돌 시간에 포함되지만 공통 캡슐 품질 기준에는 포함되지 않는다.

헤드리스 회귀 검사는 쇼케이스에서 `res://demo/web_debug/verify_lod.gd -- <live 입력 폴더>`를 실행한다.
애드온의 `tests/cloth_lod_test.gd`, `tests/cloth_lod_native_test.gd`와 `native/tests/hull_contact_test.cpp`가 정책과 충돌체 단위 검사를 담당한다.
