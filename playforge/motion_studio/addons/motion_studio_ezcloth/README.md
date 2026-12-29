# Motion Studio EzCloth

## Layered 압박과 Sleep

외부 기준 메시가 다른 천을 누르는 단방향 바인딩이다. 작은 우선순위 번호가 큰 번호를 누른다. 기준 메시의 우선순위가 같거나 크면 기존 연결을 유지하고 요청을 거절한다. 반대로 누르려면 기준 메시와 시뮬레이션 대상을 교환한다.

```gdscript
var options := {
    "reference_priority": 0,
    "priority": 1,
    "direction": Cloth.LayeredDirection.MIN_NORMAL,
    "mode": Cloth.LayeredMode.PRESS_AND_SLEEP,
    "outwardHint": Vector3.FORWARD,
    "minGapCm": 0.3,
    "stiffness": 0.18,
}
var bound := cloth.bind_layered_external(reference, triangles, options)
# reference와 step의 목표는 같은 좌표계의 미터 단위다.
cloth.update_layered_reference(reference)
cloth.step(targets, frame, shapes, dt, false)
cloth.remove_layered_vertices(deleted_indices)
var state := cloth.read_layered_state()
```

- `PRESS`는 연결된 입자도 계속 시뮬레이션한다. `PRESS_AND_SLEEP`은 움직일 수 있는 입자만 잠그고 애니메이션 목표에 법선 간격을 적용한다. 원래 고정된 입자는 해제되지 않는다. Sleep은 일반 표면과 XPBD 경로에서 지원하며 packedConstraints, constraintProfile, rail 경로에서는 요청을 거절한다. 잠든 입자가 있을 때 전체 솔버 설정을 바꾸려면 연결을 해제하고 다시 바인딩한다.
- 직접 매핑할 때는 `update_layered_reference(reference)` 후 `set_layered_pressure(links, options)`를 호출한다. 한 링크는 대상 입자, 기준 삼각형 정점 3개, 무게중심 좌표 3개, 법선 부호, 최소 간격과 최대 간격(cm), 각각의 강도 순으로 실수 12개다. 최대 간격을 -1로 두면 최소 간격만 적용한다. 자동 바인딩의 `outwardHint`와 수동 바인딩의 법선 부호는 눌리는 방향을 가리킨다.
- 기준 정점 인덱스를 유지하고 삭제 이벤트마다 `remove_layered_vertices(indices)`를 호출한다. 참조한 삼각형에 속한 링크만 끊어지며 마지막 링크가 사라질 때 원래 질량과 이동 상태를 복원한다. 참조 배열의 뒤를 줄이면 범위를 벗어난 링크도 해제된다. 정점을 재정렬하거나 다시 장착할 때는 새 연결을 넘긴다.
- `read_layered_state()`는 대상별 `link_counts`, `sleeping`과 현재 움직일 수 있는 입자 수 `active_count`를 반환한다. 링크 변경 시 조회하면 프레임마다 배열을 복사할 필요가 없다.

## DistanceSpring · Dist

입자의 이동 반경과 법선 방향 이탈을 제한한다. 기본 기준점은 `advance`로 받은 목표 위치다.
설정과 LOD에는 `enableDistanceSpring`을 사용한다. 기존 `enableReferencePose`, `enableDistance`, `enableLocalRange`와 각 snake_case 키도 읽는다.

| 설정 | 의미 |
| --- | --- |
| `distanceSpringStiffness` | 반경 제약 강성 |
| `distanceSpringMaxCm` | 이동 반경 상한(cm). 음수면 이 상한으로 제한하지 않는다 |
| `distanceSpringNormalStiffness` | 법선 방향 강성 |
| `distanceSpringMinNormalCm`, `distanceSpringMaxNormalCm` | 법선 방향 하한과 상한(cm) |
| `distanceSpringMask` | 입자별 가중치. 설정 또는 `constraintProfile`에 지정 |

기존 `referencePose*`, `distance*`, `localRange*`와 해당 snake_case 키도 호환된다.
`read_spring_counts()`의 `distance_spring`, `reference_pose`, `distance`는 같은 수를 반환한다.

### RestPos와 RefPos 선택

`configure` 이후 심메시의 바인드 공간 위치(m)와 단위 법선을 등록한다. 인덱스와 가중치는 입자당 1~4개로 개수가 동일해야 한다. 0인 영향은 건너뛰며 양수 가중치는 정규화한다.
포즈가 갱신되면 `advance` 또는 `advance_from_bones` 전에 행렬 배열을 전달한다. 각 행렬은 현재 본의 전역 변환에 바인드 전역 변환의 역행렬을 곱한 값이다. 결과 공간은 솔버의 목표점과 같아야 한다.

```gdscript
# 초기화 또는 심메시 LOD 교체 시
if not solver.bind_reference_skin(vertices, normals, indices, weights):
    return false

# 포즈 갱신 시
if not solver.update_reference_pose(palette, mode == "RefPos"):
    return false
```

- **RestPos**는 모든 기준점에 `palette[0]`만 적용한다. 캐릭터가 이동해도 부위의 초기 형상이 유지된다.
- **RefPos**는 위치에 본 가중치를 적용한다. 법선에는 각 본의 역전치 행렬을 적용한 후 가중합을 정규화한다.
- 고정점과 볼륨의 목표, Standard의 자연 길이는 기존 입력을 유지한다. 새 포즈를 보낼 때까지 마지막 기준면을 재사용한다.
- `get_reference_positions()`, `get_reference_normals()`로 기준면을 확인한다. `clear_reference_skin()` 또는 재구성으로 바인딩을 지운다.
- 쇼케이스의 이브·타키 가슴은 척추와 각 측면 본에 심메시 자체 가중치를 적용한다. 렌더 메시의 스키닝 결과를 읽지 않는다.

## 부모 심메시 파티클을 따르는 고정점

두 Cloth를 구성한 후 자식의 고정점과 부모 파티클 번호를 같은 순서로 한 번 등록한다. 아래 예에서는 자식 0번과 3번이 부모 12번과 13번을 각각 따라간다.

```gdscript
var bound := child.bind_parent_fixed_points(parent, PackedInt32Array([0, 3]), PackedInt32Array([12, 13]))
```

- 같은 좌표계와 스레드에서 부모를 먼저 갱신하고 자식을 갱신한다. 자식은 부모의 마지막 솔버 위치를 직접 읽는다. 자식의 힘은 부모에 전달되지 않는다. 스키닝 표면과 파티클 사이의 오프셋은 보존하지 않는다.
- 자식은 역질량이 0인 고정점만 허용한다. 부모는 자유 입자도 가능하다. 자식 인덱스 중복, 범위 오류, 순환 참조가 있으면 기존 연결을 유지하고 false를 반환한다.
- 부모를 해제하거나 다시 구성하면 자식을 갱신하기 전에 다시 등록한다. 유효하지 않은 부모를 참조하면 갱신이 실패한다. 자식을 재구성하면 등록이 초기화된다. `child.clear_parent_fixed_points()`를 호출하면 원래 입력 위치를 따라가는 고정점으로 돌아간다.
- 네이티브 `EzClothSolver`에도 동일한 메서드가 있다. 이때 첫 인수는 부모 솔버다.

## 동적 부착, 국소 힘, 바람

좌표와 벡터는 솔버 입력 포즈와 같은 좌표계를 쓴다. 입자는 시뮬레이션 메시의 인덱스, 본은 `configure`에 전달한 관절 배열의 인덱스로 지정한다. 최초 포즈를 초기화한 뒤 입력을 전달한다.

```gdscript
# 드래그 중에는 같은 입자의 목표를 갱신한다. 놓을 때 한 번 해제한다.
mesh_solver.set_dynamic_attachment(particle, target_m, 0.8)
mesh_solver.remove_dynamic_attachment(particle)

# 다음 물리 갱신에만 적용할 힘
mesh_solver.apply_local_force(particle, Vector3.RIGHT * 2.0)
bone_solver.apply_local_force(joint, Vector3.UP * 0.5)

for solver in [mesh_solver, bone_solver]:
    solver.set_wind(Vector3.RIGHT * 3.0)
    solver.wind_scale = 0.4
```

- **DynamicAttachment**는 움직일 수 있는 입자만 받는다. 강도는 60 Hz 기준 0~1이며 기본값은 1이다. 예측 위치를 목표로 당긴 다음 스프링과 접촉 제약이 위치를 조정할 수 있다. `clear_dynamic_attachments()`로 모두 해제한다. 기존 고정점과 토폴로지는 유지된다.
- **ApplyLocalForce**는 같은 인덱스에 여러 번 호출하면 힘을 합산한다. 입자는 현재 역질량을 곱하고 본은 단위 질량을 쓴다. 한 번의 갱신에 포함된 모든 서브스텝에 적용한다. 본의 고정 스텝이 아직 누적되지 않았으면 다음 갱신까지 보류한다. 포즈 리셋은 대기 중인 힘을 지운다.
- **WindScale**은 `windScale` 또는 `wind_scale`로 설정한다. 범위는 0~100이고 기본값은 1이다. `set_wind`는 건조 상태 기준 바람 가속도(m/s²)를 유지한다. 입자에는 `wind × wind_scale / mass_scale`, 본에는 `wind × wind_scale`이 적용된다. 기존 가속도 인자에 같은 바람을 중복해서 더하지 않는다.
- `configure`로 솔버를 다시 구성하면 부착, 대기 중인 힘, 바람 벡터가 초기화된다. 절단이나 LOD 전환으로 인덱스가 바뀌면 새 인덱스로 다시 등록한다.

## 볼륨 영역 분리와 본 접촉

`softBody.volume.separation`에 서로 독립적인 영역 쌍을 등록한다. 영역 번호는 볼륨 빌드에 성공한 연결 성분의 순서이며 0부터 시작한다. 한 영역이나 입자를 여러 쌍에 중복 등록할 수 없다.

```gdscript
settings.softBody.volume.separation = [{
    "regions": PackedInt32Array([0, 1]),
    "axisBones": PackedInt32Array([0, 1]),
    "gapM": 0.0015
}]
```

`advance_from_bones`는 Sync 적용 전 두 본의 위치 차이로 축을 정한다. 일반 표면은 `axisBones` 대신 `axisLocal: Vector3.RIGHT`처럼 프레임 기준 방향을 지정한다. 첫 영역이 축의 양의 방향에 놓인다. 두 본이 같은 위치에 있으면 해당 프레임은 분리를 생략한다.

코어는 충돌 계산 후 출력 표면 전체와 고정점을 같은 만큼 평행 이동한다. 각 영역이 부족한 간격의 절반씩 이동하며 시뮬레이션 속도에는 반영하지 않는다. 렌더 본에도 `get_region_shift(region)`의 월드 이동량을 한 번 적용한다. `set_region_separation_enabled(false)`로 재설정 없이 분리만 끌 수 있다.

본 솔버의 `collisionSoftDepthM`은 0부터 `boneRadius`까지 설정한다. 기본값 0은 기존 접촉을 유지한다. 외곽에서는 침투 깊이에 따라 한 번 보정한 뒤 내부 반경만 반복 투영한다. 두 값은 미터 단위이며 표면의 `particleRadius`는 센티미터 단위다.

## 네이티브 본 솔버와 A~E 예제

[가이드](docs/pipelines/guide.html)는 도식과 의사코드만 담은 단일 HTML이다.
애드온 폴더에서 `python docs/pipelines/build_guide.py <출력폴더>`를 실행하면 가이드만 배포한다.
A~C의 망토와 가슴 배치는 설명용 예시다. 아래 개발 검증용 스크립트는 작은 격자와 본으로 동작을 검사한다.

| 흐름 | 계산 순서 | 예제 |
|---|---|---|
| A | 애니메이션 → 파티클 → 본 매핑 | [a_particle.gd](docs/pipelines/examples/a_particle.gd) |
| B | 애니메이션 → 본 솔버 | [b_bone.gd](docs/pipelines/examples/b_bone.gd) |
| C | 애니메이션 → 본 솔버 → 파티클 → 보조 본 매핑 | [c_combined.gd](docs/pipelines/examples/c_combined.gd) |
| D | 심 메시 → 파티클 → 가중 변위 전달 → 렌더 메시 | [d_mapped.gd](docs/pipelines/examples/d_mapped.gd) |
| E | 렌더 정점 → 파티클 → 같은 정점 버퍼 | [e_direct.gd](docs/pipelines/examples/e_direct.gd) |

`EzClothBoneSolver`는 기존 ezcloth 확장에 포함된다. Kawaii 플러그인이나 프로필을 읽지 않는다.
기존 DLL과 WASM은 다시 빌드해야 한다. [SkeletonModifier3D 어댑터](runtime/bone_modifier.gd)를
Skeleton3D 아래에 추가하고 실제 본 이름을 부모부터 지정한다.

```gdscript
var modifier = preload("res://addons/motion_studio_ezcloth/runtime/bone_modifier.gd").new()
rig.add_child(modifier)
var ok = modifier.configure(["Root", "Tip"], PackedVector3Array([Vector3.DOWN * 0.2, Vector3.DOWN * 0.1]),
        {"targetFramerate": 60, "angularLimit": 25.0, "damping": 0.18})
if ok:
    modifier.acceleration = Vector3(1.0, -9.8, 0)
```

본마다 가상 끝점 벡터 하나를 로컬 미터 단위로 준다. 길이는 0보다 커야 한다.
본 이름과 계층은 설정 시에만 조회하며 리그 계층을 바꾸면 다시 설정한다.
직접 호출할 때는 `configure(parents, local_tips, settings)`에 부모 인덱스 배열을 넘긴다.
루트는 −1이며 각 부모는 자식보다 먼저 와야 한다. `advance(world_pose, acceleration, dt, reset)`는
매 프레임 새로 샘플링한 월드 포즈 배열, 월드 가속도(m/s²), 초 단위 시간과 리셋 여부를 받아
월드 포즈 배열을 반환한다. 빈 결과는 잘못된 입력이다. 반사되거나 전단된 기저는 지원하지 않는다.

| 옵션 | 기본값 | 의미 |
|---|---:|---|
| targetFramerate / maxSubsteps | 60 / 8 | 고정 주파수(1~240 Hz)와 한 호출의 최대 적분 횟수(1~32) |
| damping / stiffness | 0.15 / 0.08 | 한 스텝당 속도 감쇠와 입력 자세 복원 비율(0~1) |
| alpha / angularLimit | 1 / 45 | 출력 블렌드(0~1)와 부모를 따라간 기준 자세에 대한 회전 상한(도) |
| teleportDistance / teleportRotation | 1 / 120 | 루트 이동(m)과 회전(도) 초기화 기준. 0은 해당 감지 비활성화 |

첫 호출, 명시적 리셋, dt=0, 루트 순간이동은 체인 전체를 입력 자세로 초기화한다.
여러 체인의 리셋이나 설정을 분리하려면 인스턴스를 별도로 만든다.
C의 `bind_surface`는 타깃당 본 하나와 로컬 점 하나를 저장한다. 본을 먼저 갱신한 다음
`advance_from_bones`를 호출한다. 출력 본을 다시 같은 프레임의 본 솔버 입력으로 쓰지 않는다.
본 솔버의 충돌과 Sync Bone은 선택 기능이다. Kawaii 플러그인이나 전용 JSON은 필요 없다.
검증 스크립트는 [본 제약](tests/bone_solver_test.gd)과 [결합 및 초기화](tests/bone_pipeline_test.gd)에서 확인할 수 있다.

### 공통 충돌체와 Sync Bone

본과 파티클은 같은 `EzClothCollisionSet` 객체를 참조할 수 있다. 충돌체는 시작할 때 한 번 구성하고,
각 프레임에 드라이버 본을 읽은 후 월드 변환을 한 번만 갱신한다. 물리 출력 전의 애니메이션 포즈를 사용한다.

```gdscript
var settings = {
    "colliders": [
        {"type": "capsule", "source": 0, "radius": 0.045, "height": 0.22},
        {"type": "plane", "transform": Transform3D.IDENTITY}
    ],
    "boneRadius": 0.008, "collisionSubdivisions": 2,
    "syncBones": [{"source": 1, "target": 0, "scale": Vector3(0, 0.25, 0),
                   "direction": Vector3.UP}]
}
var ok = modifier.configure(["ChestHelper"], PackedVector3Array([Vector3.FORWARD * 0.09]),
                            settings, ["UpperArm", "Shoulder"])
if ok:
    cloth.set_collision_set(modifier.get_collision_set()) # cloth.configure 이후
```

- `source`는 드라이버 배열의 인덱스이고 `target`은 시뮬레이션 본 배열의 인덱스다.
  충돌체의 `transform`은 드라이버 기준이며 source를 생략하면 월드 기준이다. 거리 단위는 m이고
  크기는 명시한 수치를 사용한다. 변환의 스케일은 충돌체 크기에 적용되지 않는다.
- `sphere`는 radius를 사용하고 inner=true면 내부로 제한한다. `capsule`과 `taperedCapsule`은
  로컬 Y축을 따라 양 끝 중심 사이 거리 height를 사용한다. 테이퍼는 −Y 쪽 radius와 +Y 쪽 endRadius를 준다.
  `box`는 halfExtents, `plane`은 로컬 +Y 법선을 사용한다.
- 본 끝점에 더해 collisionSubdivisions(0~8)개 중간점을 검사한다. 길이와 회전 상한이 우선이다.
  고정 루트나 각도 범위 때문에 빠져나올 수 없는 경우와 샘플 사이에는 관통이 남을 수 있다.
- 직접 호출할 때는 매 프레임 `bones.set_driver_poses(world_poses, rig.global_transform)` 후
  `bones.advance()`와 `cloth.solver.advance_from_bones()` 순으로 실행한다. 후자는 자체 세트가
  없으면 본의 세트를 사용한다. 파티클만 쓸 때는 `get_collision_set().set_driver_poses(world_poses)`로 갱신한다.
  명시적으로 공유한 객체를 재구성할 때는 그 객체의 configure를 사용한다. 솔버를 다시 configure하면 다시 연결한다.
- 공통 제약은 파티클 계산 후 위치와 이력을 보정하며 고정점과 collisionMask를 존중한다.
  기존 캡슐 입력은 기존 속도·마찰 계산을 유지한다. 같은 형상을 두 경로에 중복 등록하지 않는다.
- Sync Bone은 초기화 시점의 스켈레톤 공간 기준 위치에서 변위를 구한다. scale을 곱한 뒤
  direction의 0은 양방향, 1은 양수, −1은 음수만 전달한다. attenuation=true이면
  innerDistance와 outerDistance 사이에서 감쇠율이 0부터 maxAttenuation(기본 1)까지 증가한다.
  루트는 이동하고 하위 본은 부모와의 거리를 유지한다. 리셋 시 기준 위치를 다시 잡는다.

[형상 및 감쇠](tests/bone_features_test.gd) · [외부 드라이버](tests/bone_driver_test.gd) · [충돌체 공유](tests/shared_collision_test.gd)

Godot 4.7.2용 애드온이다. Motion Studio에서 ezCloth를 켜면 ODA 모션에 7×9 격자를 붙여 시뮬레이션한다. 네이티브 확장이 없으면 화면에 `ezCloth grid (native build missing)`을 표시하고 기존 가중치 격자로 돌아간다.

## 공통 솔버 API

캐릭터와 의상은 [Cloth](runtime/cloth.gd)를 통해 같은 `EzClothSolver` 인스턴스 형식을 쓴다. 네이티브 클래스 이름을 직접 참조하는 외부 프로젝트는 이 이름으로 바꾸고, DLL과 WASM을 런타임 스크립트와 함께 갱신해야 한다. 독립 시트 API인 `EzClothFreeSheet`는 별도 확장에 남아 있다.

| 입력 | 설정 | 동작 |
|---|---|---|
| 삼각형 메시 | 기본값 | 메시에서 스프링과 거리 제약을 만든다. |
| 패킹한 메시 제약 | `packedConstraints = true` | 접힘과 고정점 제약에 최적화된 서브스텝과 표면 투영을 사용한다. |
| 파츠별 휴면 | `partialSleep = true` (패킹 시 기본) | 입력과 위치·이력이 그대로이고 직전 계산도 같은 상태를 반환한 독립 파츠만 쉰다. 레이어 링크·공유 충돌체·충돌 LOD 사용 시 끈다. 현재 프레임은 `get_collision_stats().part_sleeping`으로 확인한다. |
| 국소 신장 재검사 | `sparseStretch = false` (기본) | 패킹된 표면의 신장 배치가 64개 이상이고 보정이 일부에 집중될 때 켠다. 첫 순회는 전체를 검사하고 이후 보정된 끝점과 연결된 배치를 원래 순서로 재검사한다. 전체가 움직이는 장면에서는 마스크 관리 비용을 먼저 측정한다. |
| 미리 만든 제약 | `constraintProfile` | 한 서브스텝에서 제공된 링크만 사용한다. 프로필이 패킹 옵션보다 우선한다. |

프로필의 `links`는 입자 인덱스 두 개, 원래 길이(cm), 역질량 합으로 정규화한 강성 순서의 실수 배열이다. `tethers`, `quads`, `normalCm`은 선택 항목이다. `transferMotion`을 켜면 11개 값의 `motion` 배열이 필요하다. 프로필 교체 및 입력 방식 변경 시 `configure()`를 다시 호출한다.

- `solver.set_mass_scale(scale)`은 초기 질량을 기준으로 움직이는 입자의 질량과 역질량을 갱신한다.
- `solver.set_standard_rest_scale(scale)`은 기존 Standard 연결의 목표 길이에 배율을 곱한다. 기본값은 1이며 입력 값 0.97은 3% 수축을 뜻한다.
- 두 배율은 독립적이다. 젖음, 풍력, 부위별 계수는 호출하는 샘플이 계산한다.

## TEN 데모 실행

이 PC에서는 아래 명령을 `ezCloth` 워크트리 루트에서 실행한다. Godot 에디터에서 [데모 씬](demo/ten.tscn)을 열고 F6으로 실행해도 된다.

```powershell
$g = 'D:/Github/GoDot-Engine/Godot_v4.7.2-stable_win64_console.exe'
$p = 'forge/Projects/Godot-MotionStudio'
$a = 'res://addons/motion_studio_ezcloth'
& $g --path $p "$a/demo/ten.tscn"
```

- TEN_02 또는 TEN_03과 Run, Kick, Jump를 선택한다. 오른쪽 드래그로 회전하고 휠로 확대한다.
- Space로 멈추고 시간 막대에서 프레임을 선택한다. 뒤로 이동할 때 클립 시작부터 다시 계산한다.
- Simulation은 같은 프레임에서 솔버 출력과 기본 스키닝을 전환한다. 주황색은 헤어, 청록색은 치마다. Peak offset은 현재 표시한 정점과 기본 스키닝 사이의 최대 거리다.

## 재빌드 및 입력 생성

Windows x86-64에서 Visual Studio 2022 C++ 도구, Git, Python 3.13, SCons 4.11로 검증했다. DLL을 사용하는 Godot 프로세스를 닫고 빌드한다. [패치 이력과 SHA-256](docs/HISTORY.md)을 기준으로 다음 입력을 워크트리 밖에 준비한다.

- [UE 통합 폴더](https://drive.google.com/drive/folders/1Md2So32_dG9I_1ZMx41mRPFu3s8kGGR4)의 `01-MotionStudioCloth-Source.zip`, `03-Demo-Maps-Graphs-Lua.zip`을 `$archive`에 둔다. `08-FemaleCharacterStudio-Worknotes.zip`의 `worknotes/local/FemaleCharacterStudio`가 `$studio`에 해당한다.
- [최적화 폴더](https://drive.google.com/drive/folders/1Sc07pEt3Cl--pclpE8odKn2NEqReOa3f)의 `0022-phasep-aos-integrate-springs-and-collision.patch`를 `$archive`에 둔다. 통합본에 Phase O+Q가 포함돼 있다.
- 첫 빌드에서 `$archive/godot-cpp`에 4.5 바인딩 커밋 `27d9dd23c83871e0619fca5dc2cddfbfd69e926a`을 준비한다. 소스 ZIP과 패치의 해시를 대조한 뒤 임시 폴더 안에서만 패치를 적용한다. 원본 UE 헤더, 빌드 산출물, 변환한 캐릭터는 Git에 포함하지 않는다.

```powershell
$archive = 'D:/Github/output/MotionStudio/incoming/cloth'
$studio = 'D:/Github/output/FemaleCharacterStudio-2026-12-20'
$native = "$p/addons/motion_studio_ezcloth/native"
py -3 "$native/build.py" $archive
py -3 "$native/import_ten.py" $studio "$archive/03-Demo-Maps-Graphs-Lua.zip"
```

## 실행 구조

- [네이티브 솔버](native/solver.hpp)는 패치된 btCloth 헤더의 SIMD 적분, 표준 스프링, 충돌 후보와 접촉 계산을 사용한다. Stretch와 Bend는 Phase P의 순차 순회를 따른다. 캡슐 중심축의 반올림 오차가 축 방향 법선을 만들면 안정적인 수직 법선으로 보정한다.
- [Godot 연결부](native/extension.cpp)는 월드 좌표를 미터로 받고 설정에 맞게 내부 단위로 변환한다. [표면 제약](native/surface.hpp)은 애니메이션 포즈별 에지 길이, 접촉 평면, 이동 범위와 보정 속도를 계산한다. 일반 메시에는 가장 가까운 고정점을 기준으로 Stretch 링크를 만든다.
- [GDScript API](runtime/cloth.gd)에서 인스턴스마다 `configure(vertices, indices, weights, settings)`를 한 번 호출한 뒤 `step(targets, frame, shapes, dt, reset)`으로 진행한다. 인덱스는 삼각형 단위, 가중치는 0~1이다. 월드 정점과 캡슐은 미터, 그래프 설정은 UE 단위다. 결과는 `points`에 담긴다. 입력 토폴로지나 설정이 바뀌면 다시 구성한다.
- [TEN 입력 변환기](native/import_ten.py)는 Phase M 자료에서 메시, 이동 정점 마스크와 17본의 스키닝 변환만 사용한다. 기존 솔버 출력을 읽어 재생하지 않는다. TEN_02는 원본 모델과 HKT를 읽는 검증된 Studio 도구로 트윈테일 가중치를 재생성한다. 4개 체인에 각각 3열×5행을 만들고 중심선 회전을 16개 본에 매핑한다. TEN_03 장발과 두 치마는 표면 방식이다.
- UE 그래프의 XYZ는 Godot XZY로 옮긴다. Vision 원본의 Y축은 UE 내보내기에서 이미 반전된다. 원본 Vision 좌표를 직접 변환할 때는 X, Z, −Y 순서다.

## 검증

빌드 과정에서 C++ 테스트를 실행한다. 다음 명령은 위 PowerShell 변수를 재사용한다.

```powershell
$rig = "$studio/oda_rig_motions.json"
& $g --headless --path $p --script "$a/tests/phase_p_test.gd" -- $rig
& $g --headless --path $p --script "$a/tests/binding_test.gd" -- "$archive/03-Demo-Maps-Graphs-Lua.zip"
& $g --headless --path $p --script "$a/tests/ten_test.gd"
py -3 -X utf8 "$p/tests/check_addons.py" $g $rig
```

검증 범위는 폭 1·4·8, 평면 격자와 ODA 12클립, TEN 그래프 15종의 설정·충돌체, 두 캐릭터의 각 660프레임과 되감기 재현성이다. 표면의 이동 범위와 체인의 너비는 원본 메시에서 근사한다. UE의 별도 치마 부양 보정, 모든 캐릭터의 리그·텍스처, UE 편집기 UI와 플랫폼별 배포는 포함하지 않는다. Phase P의 UE 결과와 프레임별 오차 및 실행 시간은 아직 비교하지 않았다.
