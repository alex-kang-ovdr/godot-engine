# Unity 확장 Cloth 시뮬레이션 vs Godot 4.7.2 기능 비교

- 작성일: 2026-11-26
- 브랜치 / 워크트리: `Forge-Refactoring-Cloth` (`D:/Github/GoDotProjects-worktrees/Forge-Refactoring-Cloth`)
- 기준 엔진: `D:/Github/godot-engine` `Forge-Refactoring` (`814b87c8386`, Godot 4.7.2-stable + Jolt Physics 내장)

---

## 1. 비교 대상 요약

### Unity 측 (빌트인 + 대표 Cloth 확장 생태계)

| 제품 | 포지션 | 핵심 패러다임 | 주요 용도 |
| --- | --- | --- | --- |
| **Unity Built-in Cloth** | 엔진 기본 컴포넌트 | `SkinnedMeshRenderer` 결합 파티클 솔버(NvCloth/PhysX 계열) | 기본 망토·깃발(기능·성능 한계로 실무에선 확장 선호) |
| **Magica Cloth 2** | Unity 캐릭터 의상·헤어 사실상 표준 확장 | **하이브리드 (BoneCloth · MeshCloth · BoneSpring · MeshSpring)** + Proxy(Virtual) Mesh + DOTS(Jobs/Burst) | 치마·드레스·망토·헤어·리본·액세서리 전반 |
| **Obi Cloth 7** | 고정밀 통합 물리 확장 | **XPBD 파티클 솔버** + Burst(CPU) / Compute(GPU) 비동기 백엔드 | 사실적 의류, 찢어지는 천(Tearable), 강체 양방향 상호작용, 깃발·천막 |
| **Kawaii Physics / Dynamic Bone / VRM SpringBone** | 초경량 보조 모션 확장군 | 본 체인 Verlet / 스프링 | 대량 군중·모바일 헤어·꼬리·장신구·단순 치마 본 |

### Godot 4.7.2 측 (포크 기준 소스 대조)

| 구성요소 | 소스 위치 | 실제 구현 |
| --- | --- | --- |
| **`SoftBody3D`** | [soft_body_3d.h](../scene/3d/physics/soft_body_3d.h), [soft_body_3d.cpp](../scene/3d/physics/soft_body_3d.cpp) | `MeshInstance3D` 상속, 표면 0 단일 메시의 정점을 CPU에서 `RenderingServer`로 매 프레임 업로드 |
| **`JoltSoftBody3D`** (권장 백엔드) | [jolt_soft_body_3d.h](../modules/jolt_physics/objects/jolt_soft_body_3d.h), [jolt_soft_body_3d.cpp](../modules/jolt_physics/objects/jolt_soft_body_3d.cpp) | Jolt XPBD 래핑. **단, Jolt 내부 기능의 극히 일부만 노출** |
| **`GodotSoftBody3D`** (기본 물리 백엔드) | [godot_soft_body_3d.h](../modules/godot_physics_3d/godot_soft_body_3d.h), [godot_soft_body_3d.cpp](../modules/godot_physics_3d/godot_soft_body_3d.cpp) | 구 Bullet 스타일 PBD 링크 솔버 + DynamicBVH |
| **`SpringBoneSimulator3D`** | [spring_bone_simulator_3d.h](../scene/3d/spring_bone_simulator_3d.h), [spring_bone_simulator_3d.cpp](../scene/3d/spring_bone_simulator_3d.cpp) | `SkeletonModifier3D` 기반 VRM SpringBone 스타일 단선 Verlet 본 체인 + Sphere/Capsule/Plane 콜라이더 |
| **Jolt 내장 코어 (미노출 잠재 자산)** | [SoftBodySharedSettings.h](file:///D:/Github/godot-engine/thirdparty/jolt_physics/Jolt/Physics/SoftBody/SoftBodySharedSettings.h), [SoftBodyMotionProperties.h](file:///D:/Github/godot-engine/thirdparty/jolt_physics/Jolt/Physics/SoftBody/SoftBodyMotionProperties.h) | **Skinned 제약(MaxDistance + Backstop), Dihedral Bend, LRA(Tether), Cosserat Rod, CustomUpdate, Save/Restore State**가 이미 C++로 내장되어 있으나 Godot가 호출하지 않음 |

---

## 2. 영역별 1:1 기능 비교 매트릭스

### 2.1 시뮬레이션 모드 & 솔버 구조

| 기능 | Unity Built-in Cloth | Magica Cloth 2 | Obi Cloth 7 | Godot `SoftBody3D` (Jolt/Godot) | Godot `SpringBoneSimulator3D` |
| --- | --- | --- | --- | --- | --- |
| 메시 정점 시뮬레이션 (Mesh Cloth) | O (`SkinnedMeshRenderer` 필수) | O (`MeshCloth`, 일반·스킨 메시 모두) | O (`ObiCloth`, `ObiSkinnedCloth`) | O (단, **표면 0만**, 비스킨 메시 전제) | X (본 전용) |
| 본 기반 시뮬레이션 (Bone Cloth) | X | O (`BoneCloth` + 횡방향 메시 연결) | X (별도 Bone/Rod 조합) | X | O (단선 체인만, **횡방향 연결 없음**) |
| 본/메시 스프링 (Jiggle/Bounce) | X | O (`BoneSpring`, `MeshSpring`) | 제한적(파티클 제약 조합) | X | 부분적 (회전 기반 스프링만, 위치 신축 없음) |
| Cosserat Rod (비틀림 포함 머리카락·끈) | X | 유사(회전·비틀림 보정) | O (`ObiRod` 별도 에셋) | X (Jolt 내부엔 존재, 미노출) | X (단축 축잠금만) |
| 솔버 방식 | NvCloth/PhysX PBD | 커스텀 XPBD/제약 + Jobs/Burst | XPBD (서브스텝·병렬/순차 선택) | Jolt: XPBD / GodotPhysics: PBD | 단순 1-step Verlet (서브스텝 없음) |

### 2.2 물리 제약 조건 (Constraints)

| 기능 | Unity Built-in Cloth | Magica Cloth 2 | Obi Cloth 7 | Godot `SoftBody3D` (Jolt) | Godot `SpringBoneSimulator3D` |
| --- | --- | --- | --- | --- | --- |
| Stretch / Distance 제약 | O | O (버텍스별 곡선/가중치) | O (XPBD compliance) | O (전역 단일 `linear_stiffness`) | O (본 길이 고정) |
| Shear 제약 | O | O | O | O (Jolt `mShearCompliance` = Stretch 동일값) | X |
| Bending 제약 (주름·꺾임 저항) | O (`bendingStiffness`) | O (Angle + Triangle Bending) | O (Bending + Max Bending) | **X** (`jolt_soft_body_3d.cpp:222`에서 `EBendType::None` 고정) | X (강성 복원력만) |
| Tether / LRA (과신장 방지) | O (`useTethers`) | O (Tether + Distance Restoration) | O (Tether Constraints) | **X** (Jolt 내부 `ELRAType` 미노출) | N/A (고정 길이) |
| Volume / Pressure (부피·내압) | X | X (표면 의상 중심) | O (Volume / Balloon) | O (`pressure_coefficient`, Volume 제약은 미노출) | X |
| Max Distance / Motion Constraint | O (정점별 `maxDistance`) | O (정점별 최대 이동 거리 + 원뿔 각도 제한) | O (`ObiSkinnedCloth` skin radius) | **X** (이진 `pin_point`만 존재) | X (회전 평면 축 잠금만, 원뿔 각도 제한 없음) |
| **Backstop (인체 관통 방어)** | O (`collisionSphereDistance`) | **O (정점 법선 기반 Backstop 거리·반경)** | O (Skin Backstop) | **X** (Jolt 내부 `Skinned::mBackStopDistance/Radius` 미노출) | X |
| 정점별 가중치/질량/강성 제어 | O (`ClothSkinningCoefficient`) | O (브러시 페인트 + 텍스처 맵 + Depth 커브) | O (Blueprint 파티클별 질량·반경·스킨) | **X** (전역 스칼라 + 이진 Pin만) | O (체인별 `Curve` 4종 또는 조인트별 개별 설정) |
| Tearable Cloth (찢어짐) | X | X | **O (`ObiTearableCloth`)** | X | X |

### 2.3 캐릭터 스키닝·애니메이션 연동

| 기능 | Unity Built-in Cloth | Magica Cloth 2 | Obi Cloth 7 | Godot `SoftBody3D` | Godot `SpringBoneSimulator3D` |
| --- | --- | --- | --- | --- | --- |
| `Skeleton3D` / SkinnedMesh 직접 결합 | O (필수 통합) | **O (스킨 포즈 기준 부분 시뮬 + 원복 블렌드)** | **O (`ObiSkinnedCloth` + Skinmap)** | **X** (MeshInstance3D 상속이지만 스키닝 미연동, 진입 시 `set_as_top_level(true)`로 변환 분리) | O (`SkeletonModifier3D`로 파이프라인 내장) |
| 고정점 부착 방식 | 정점 가중치 `maxDistance=0` | Fixed/Move/Invalid 정점 상태 | 고정 파티클 / `ObiParticleAttachment` | 정점 인덱스별 `NodePath`(`BoneAttachment3D` 등) 수동 연결 | `root_bone` ~ `end_bone` 자동 체인 |
| 애니메이션 직후 동기 평가 | O | O (`Normal` / `UnityPhysics` / `Unscaled` 갱신 모드) | O (LateUpdate / FixedUpdate 선택) | 물리 틱 종속 (`frame_pre_draw`에 결과 복사, 1프레임 지연 가능) | O (`Skeleton3D::_process_modifiers()` 내부 동기 실행) |
| 의상 교체 / 런타임 빌드 | 제한적 | **O (런타임 빌드·아바타 드레싱·본 병합 지원)** | O (Blueprint 런타임 인스턴스화) | 런타임 메시 교체 시 전체 물리 바디 재생성(`_try_rebuild`) | 런타임 본/설정 재구성 가능 |

### 2.4 충돌 처리 (Collision)

| 기능 | Unity Built-in Cloth | Magica Cloth 2 | Obi Cloth 7 | Godot `SoftBody3D` (Jolt) | Godot `SpringBoneSimulator3D` |
| --- | --- | --- | --- | --- | --- |
| 씬 일반 물리 바디 충돌 | X (수동 지정만) | 선택적 (주로 전용 콜라이더 사용) | O (`ObiCollider` 래핑 — Box/Sphere/Capsule/Mesh/Terrain) | **O (Jolt/Godot 월드 Rigid/Static/Character 자동 충돌)** | X (전용 `SpringBoneCollision3D`만) |
| 경량 캐릭터 전용 콜라이더 | Sphere(쌍), Capsule | Sphere, Capsule(테이퍼드 포함), Plane | Sphere, Capsule, Box, Mesh, SDF | 일반 `PhysicsBody3D` 공유 | Sphere, Capsule, Plane (**Inside 모드 지원** — 치마/외투 내부 가두기 가능) |
| **Edge / Surface 충돌 (뚫림 방지)** | Vertex만 | **O (Vertex 모드 + Edge 모드)** | **O (Surface Collision — Simplex/Edge/Triangle)** | Vertex/Point 반경(`soft_body_point_radius`)만 | 본 Tail 구체 반경만 (세그먼트-콜라이더 아님) |
| **Self-Collision (자기 충돌)** | O (파티클 거리 기반, 무거움) | **O (Point-Triangle & Edge-Edge)** | **O (파티클/서피스 자기 충돌)** | **X** | **X** |
| **Inter-Collision (다겹 의상 상호 충돌)** | O (전역 Cloth 간) | **O (상호 충돌 Sync/Group)** | **O (통합 솔버 내 모든 Actor 간 자동)** | 부분적 (GodotPhysics/Jolt Soft-Soft는 제한적·불안정, Jolt는 Soft-Soft 미지원) | **X** (체인 간 충돌 없음) |
| **양방향 강체 상호작용 (2-Way Coupling)** | X | X (캐릭터 → 천 단방향) | **O (천 ↔ RigidBody 양방향 충격량)** | O (Jolt `UpdateRigidBodyVelocities`) | X (단방향) |

### 2.5 관성·순간이동·바람·공기역학

| 기능 | Unity Built-in Cloth | Magica Cloth 2 | Obi Cloth 7 | Godot `SoftBody3D` | Godot `SpringBoneSimulator3D` |
| --- | --- | --- | --- | --- | --- |
| World Inertia 스케일 (이동/회전 감쇠) | O (`worldVelocityScale`, `worldAccelerationScale`) | **O (World/Local Inertia, 이동·회전 속도 상한, Smoothing)** | O (Solver World Inertia Scale) | **X** | 제한적 (`center_from`: World/Node/Bone 전환만, 비율 조절 없음) |
| Teleport 감지 및 자동 리셋 | 수동 (`ClearTransformMotion()`) | **O (거리·회전 임계값 자동 감지: Reset / Keep 선택)** | 수동 / Solver 위치 보정 | **X** (순간이동 시 폭발·늘어짐 취약) | 수동 (`reset()` 호출 필요) |
| Anchor (탈것·엘리베이터 기준좌표) | X | **O (`Inertia Anchor` + 가중치)** | O (Solver를 부모에 배치) | **X** | O (`CENTER_FROM_NODE` / `CENTER_FROM_BONE`) |
| 바람 (Wind) | O (`externalAcceleration`, `randomAcceleration`) | **O (Global/Area WindZone, 난류·주파수·Depth가중치·Moving Wind)** | **O (`ObiAmbientForceZone`, `ObiSphericalForceZone`, 난류)** | O (`Area3D`의 선형 방향·거리 감쇠 바람만, **난류/노이즈 없음**) | 제한적 (전역 `external_force` 단일 Vector3만) |
| 공기역학 (Drag / Lift) | X (단순 damping) | O (Drag / Air resistance + Normal 기반) | **O (삼각형 법선 기반 Lift + Drag)** | **X** (`drag_coefficient`는 **미구현 no-op**, `jolt_soft_body_3d.cpp:642` 주석 명시) | 단순 `drag` 감쇠만 |

### 2.6 저작 워크플로·최적화·성능

| 기능 | Unity Built-in Cloth | Magica Cloth 2 | Obi Cloth 7 | Godot `SoftBody3D` | Godot `SpringBoneSimulator3D` |
| --- | --- | --- | --- | --- | --- |
| **Proxy / Virtual Mesh (저해상도 시뮬 → 고해상도 렌더)** | X (동일 메시) | **O (자동 Polygon Reduction + 자동 Skinning 바인딩)** | **O (저해상도 Blueprint → 고해상도 Skinmap)** | **X** (렌더 메시 = 물리 메시 1:1, 고폴리곤 시 급격한 저하) | 본 스키닝 간접 구동 (메시 해상도 무관) |
| 에디터 페인팅 도구 | O (씬 뷰 브러시 Select/Paint) | **O (브러시 페인트 + 텍스처 마스크 임포트 + 프리셋)** | **O (전용 Blueprint 에디터 + 브러시 + 프로퍼티 맵)** | **X** (기즈모에서 정점 핸들 개별 클릭 토글만, `soft_body_3d_gizmo_plugin.cpp`) | 인스펙터 `Curve` + 기즈모 표시 |
| 멀티 서피스 / 복합 메시 지원 | 단일 SkinnedMesh | **O (다중 Mesh/Renderer 통합 시뮬레이션)** | O (다중 Actor 통합 Solver) | **X** (`surface 0` 하드코딩, `soft_body_3d.cpp:444,497`, `jolt_soft_body_3d.cpp:131`) | N/A (스켈레톤 단위) |
| 멀티스레딩 / SIMD | 제한적 (내부 PhysX) | **O (Unity Jobs + Burst SIMD 전면 병렬)** | **O (Burst CPU + GPU Compute Shader 비동기)** | Jolt 내부 JobSystem 병렬 (`Optimize()`), 단 렌더링 업로드는 메인 스레드 CPU 루프 | **X** (메인 스레드 단일 순차 루프) |
| Frustum / Distance Culling & LOD | X (수동 제어) | **O (Camera Frustum + Distance Culling + Stop-Motion FPS)** | O (카메라 비가시성/거리 기반 시뮬 정지) | **X** (수면 `sleep`만 존재, 카메라 거리·프러스텀 컬링 없음) | **X** (활성 시 매 프레임 연산) |
| 멀티스레드 물리 데드락 위험 | 없음 | 없음 | 없음 | **주의**: `jolt_soft_body_3d.cpp:127`에 `physics/3d/run_on_separate_thread` 활성화 시 `mesh_surface_get_arrays()` 데드락 TODO 존재 | 없음 |

---

## 3. Godot 4.7.2 실 소스 대조에서 확인된 결정적 갭(Gap) 8가지

1. **캐릭터 스키닝 의상(Skinned Cloth) 경로 부재**
   - `SoftBody3D`는 `MeshInstance3D`를 상속하지만 진입 시 `set_as_top_level(true)` + 단위 `Transform3D()`로 씬 계층에서 분리된다([soft_body_3d.cpp:298-299](../scene/3d/physics/soft_body_3d.cpp#L298-L299)).
   - 스켈레톤 포즈를 기준으로 의상을 부분 시뮬레이션(`MaxDistance` + `Backstop`)하는 기능이 없어, 캐릭터 망토·치마를 만들려면 정점마다 `BoneAttachment3D`를 수동 Pin해야 하며 관절 변형·관통 방어가 사실상 불가능하다.
2. **Bending · LRA(Tether) · Backstop 미지원 (`JoltSoftBody3D`)**
   - `jolt_soft_body_3d.cpp:222`에서 `EBendType::None`으로 고정되어 굽힘 강성이 없고, LRA(과신장 방지)와 Backstop(인체 뚫림 방지)도 전혀 생성하지 않는다.
3. **Proxy Mesh / Reduction 부재 + Surface 0 단일 제한**
   - 렌더 메시의 정점을 그대로 물리 파티클로 쓰며 표면 0만 처리한다([soft_body_3d.cpp:497](../scene/3d/physics/soft_body_3d.cpp#L497)). 18,000+ 정점 캐릭터 의상에서 그대로 사용하면 성능 붕괴가 발생한다.
4. **에디터 저작 도구(Weight Paint / Mask Texture) 부재**
   - [soft_body_3d_gizmo_plugin.cpp](../editor/scene/3d/gizmos/physics/soft_body_3d_gizmo_plugin.cpp)는 정점 핸들을 하나씩 클릭해 `pinned` boolean만 토글한다. 정점별 강성·질량·최대 이동거리·백스톱을 브러시나 버텍스 컬러/텍스처로 지정할 방법이 없다.
5. **Self-Collision · Inter-Collision · Edge Collision 부재**
   - 겹치는 치마 자락이나 다겹 의상 간 자기/상호 충돌이 없고, 콜라이더 충돌도 점(Vertex) 기준이라 얇은 메시에서 뚫림(slip-through)이 쉽게 발생한다.
6. **SpringBoneSimulator3D의 "천(Cloth)" 표현 한계**
   - [spring_bone_simulator_3d.cpp:1820-1879](../scene/3d/spring_bone_simulator_3d.cpp#L1820-L1879)는 독립된 본 체인별 1-step Verlet만 수행한다.
   - Magica Cloth 2의 `BoneCloth`처럼 인접 체인 간 **횡방향(Lateral) 거리·각도 제약**을 걸 수 없어, 치마·망토 본 체인들이 서로 벌어지거나 겹치며 천처럼 이어져 보이지 않는다.
7. **관성 제어·순간이동 방어·컬링·공기역학 미비**
   - `drag_coefficient`는 `JoltSoftBody3D`와 `GodotSoftBody3D` 모두 미구현 no-op이다([jolt_soft_body_3d.cpp:642-649](../modules/jolt_physics/objects/jolt_soft_body_3d.cpp#L642-L649)).
   - World Inertia 비율, 속도 상한, 자동 Teleport 감지/리셋, Frustum/Distance Culling, 난류 바람/Moving Wind가 없다.
8. **군중 스케일 멀티스레드 부족**
   - `SpringBoneSimulator3D`는 메인 스레드 순차 루프이며, `SoftBody3D`는 매 프레임 CPU에서 버텍스 노멀 재계산 + 전체 버텍스 버퍼 업로드(`mesh_surface_update_vertex_region`)를 수행한다.

---

## 4. 숨겨진 핵심 기회: Godot에 이미 내장된 Jolt SoftBody 기능

Godot 4.7.2의 `thirdparty/jolt_physics`를 직접 확인한 결과, **Unity의 Cloth 핵심 제약 상당수가 이미 Jolt C++ 라이브러리에 구현되어 있으나 Godot 래퍼(`JoltSoftBody3D`)가 호출하지 않고 있음**이 확인되었다.

| 기능 | Jolt Physics 내부 지원 (`thirdparty/jolt_physics`) | Godot 4.7.2 노출 여부 | 비고 |
| --- | --- | --- | --- |
| **Skinned Constraints (`mMaxDistance`, `mBackStopDistance`, `mBackStopRadius`)** | **O** (`SoftBodySharedSettings::Skinned`, `SkinVertices()`) | **X** | 캐릭터 의상 뚫림 방지의 핵심! `inHardSkinAll=true`로 순간이동 리셋까지 기본 제공 |
| **Dihedral / Distance Bend Constraints** | **O** (`EBendType::Distance`, `EBendType::Dihedral`) | **X** (`None` 하드코딩) | 1줄 + 속성 노출만으로 주름·꺾임 강성 확보 |
| **Long Range Attachments (LRA / Tether)** | **O** (`ELRAType::EuclideanDistance`, `GeodesicDistance`) | **X** | 고무줄처럼 늘어나는 현상 즉시 억제 |
| **Cosserat Rods (`RodStretchShear`, `RodBendTwist`)** | **O** | **X** | 비틀림 저항이 있는 머리카락·끈·꼬리·식생 |
| **Per-Vertex Attributes (`VertexAttributes`)** | **O** (정점별 compliance·shear·bend·LRA) | **X** (단일 전역값) | 버텍스 컬러/텍스처 웨이트와 바로 연결 가능 |
| **애니메이션 직후 즉시 스텝 (`CustomUpdate`)** | **O** (`SoftBodyMotionProperties::CustomUpdate`) | **X** | 스켈레톤 갱신 직후 1프레임 지연 없는 의상 시뮬 |
| **상태 저장/복구 (`SaveState`/`RestoreState`)** | **O** | **X** | Rewind/네트워크 롤백·결정성 검증에 활용 가능 |
| **양면 충돌 / 버텍스 반경** | **O** (`SetFacesDoubleSided`, `SetVertexRadius`) | 반경만 전역 ProjectSetting | Z-fighting 방지 |
| **Self-Collision / Inter-Cloth Collision** | **X** (Jolt SoftBody 자체 미지원) | **X** | 필요 시 별도 XPBD/공간해시 솔버 필요 |
| **Proxy Mesh Reduction / BoneCloth 횡방향 제약** | **X** (Jolt 역할 외) | **X** | GDExtension/에디터 도구 계층에서 구현 |

---

## 5. Havok Cloth (`hcl*`) ↔ Godot 4.7.2 통합 연결 인터페이스

> **로컬 SDK 확인**: `D:/SDK/hk2015_1_0/hk2015_1_0_r1/Source`에는 `Ai · Animation · Behavior · Common · ContentTools · Geometry · Physics · Script`만 포함되어 있으며 **Havok Cloth(`hcl*`) 헤더·라이브러리는 미포함**이다. 따라서 Havok Cloth 직접 링크는 별도 SDK·상용 라이선스가 필요하지만, 엔진 통합 경계(어느 Godot 클래스와 API를 연결하는가)는 아래와 같이 명확히 정의되며 백엔드 독립 추상화 설계의 기준이 된다.

### 5.1 `SoftBody3D` / `PhysicsServer3D` 비적합 사유

[physics_server_3d.h](file:///D:/Github/godot-engine/servers/physics_3d/physics_server_3d.h#L577-L636)의 `soft_body_*` API와 [soft_body_3d.cpp](../scene/3d/physics/soft_body_3d.cpp#L298-L300)는 스켈레톤 본 행렬 입출력(`hclTransformSet`), 상태 전환(`Simulate ↔ Skin`), 다중 버퍼/프록시 매핑을 표현할 수 없고 진입 시 `set_as_top_level(true)`로 계층을 분리한다. 따라서 **`SkeletonModifier3D` 상속 노드 + 공유 `Resource` + 배치 `World` 매니저** 구조로 연결해야 한다.

### 5.2 영역별 Class & API 1:1 매핑

| 영역 | Godot 4.7.2 Class & API | Havok Cloth (`hcl*`) 대응 Class & API | 역할 |
| --- | --- | --- | --- |
| **실행 훅** | `SkeletonModifier3D` (`_process_modification(double p_delta)`, `has_process() -> true`, `get_skeleton()`) | `hclWorld::stepSimulation(dt)` / `hclClothInstance::stepSimulation()` | `Skeleton3D::_process_modifiers()` 순서상 애니메이션·IK 직후 동기 실행 |
| **본 포즈 입력** | `Skeleton3D` (`get_bone_count()`, `find_bone()`, `get_bone_global_pose()`, `get_bone_global_rest()`) + `Node3D::get_global_transform()` | `hclTransformSet` (`setTransformSet()`, `hclTransformSetUsage` Read 채널) | 애니메이션 본 행렬 및 월드 변환을 Havok 입력 세트로 복사 |
| **본 출력 (Bone Cloth)** | `Skeleton3D` (`set_bone_global_pose()` 또는 `set_bone_pose()`) — 이후 `SkinReference`가 `RenderingServer::skeleton_bone_set_transform()` 자동 반영 | `hclTransformSet` (Write 채널), `hclSimpleMeshBoneDeformOperator` | 시뮬레이션된 의상·헤어 본 포즈를 스켈레톤에 기록 |
| **메시 버텍스 출력 (Mesh Cloth)** | `MeshInstance3D`, `ArrayMesh` (`ARRAY_FLAG_USE_DYNAMIC_UPDATE`, `ARRAY_FLAG_COMPRESS_ATTRIBUTES` 해제), `RenderingServer` (`mesh_get_surface()`, `mesh_surface_make_offsets_from_format()`, `frame_pre_draw`, `mesh_surface_update_vertex_region()`, `mesh_set_custom_aabb()`) | `hclBuffer`, `hclBufferDefinition`, `hclBufferLayout`, `hclBufferUsage` (`POSITION`/`NORMAL`/`TANGENT`), `hclSkinOperator`, `hclSimulateOperator` | 변형 정점·법선을 GPU 버퍼로 업로드하고 AABB를 갱신해 프러스텀 컬링 유지 |
| **에셋·수명 관리** | `Resource`, `ResourceFormatLoader` (`_load`), `EditorImportPlugin`, `Node::_enter_tree()` / `_exit_tree()` | `hkSerializeUtil::load()`, `hclClothContainer`, `hclClothData` (불변 공유), `hclClothInstance` (개체별), `hclWorld::addClothInstance()` / `removeClothInstance()` | 동일 의상 블루프린트 공유 및 개체별 인스턴스 수명 관리 |
| **콜라이더 연동** | `Skeleton3D` 본 + `SpringBoneCollisionSphere3D/Capsule3D/Plane3D` (또는 전용 콜라이더 노드), 환경 충돌 시 `PhysicsDirectSpaceState3D::intersect_shape()` / `PhysicsServer3D::body_get_state()` | `hclCollidable` (`hclSphereShape`, `hclCapsuleShape`, `hclTaperedCapsuleShape`, `hclPlaneShape`), `hclSimClothInstance` | 신체 콜라이더는 본 `TransformSet`으로 갱신, 주변 환경 강체는 AABB 선별 주입 |
| **병렬 · 외력 · 관성 · LOD** | `WorkerThreadPool` (`add_group_task()`), `Area3D` (`wind_force_magnitude`/`wind_source_path`), `VisibleOnScreenNotifier3D` + `Camera3D` 거리 | `hclWorld::startStepSimulation()` / `finishStepSimulation()`, `hclClothInstance::transferMotion()`, `reset()`, `setCurrentState()` | 워커 배치 병렬 스텝, 텔레포트 관성 차단, 근거리 `Simulate` ↔ 원거리 `Skin Only` LOD 전환 |

### 5.3 프레임 파이프라인 순서

```text
1. AnimationPlayer / AnimationTree / PoseGraph  → Skeleton3D 기본 포즈 갱신
2. Skeleton3D::_process_modifiers(delta)
   ├─ (선행 모디파이어) RetargetModifier3D / TwoBoneIK3D
   └─ ClothModifier3D::_process_modification(delta)
       ├─ [입력] Skeleton3D::get_bone_global_pose() → TransformSet 기록
       ├─ [입력] 콜라이더 Transform · Area3D/Wind · 순간이동 감지
       ├─ [실행] ClothWorld 배치 스텝 (워커 스레드 병렬 + Frustum/Distance Culling)
       ├─ [출력 A - Bone Cloth] TransformSet → Skeleton3D::set_bone_global_pose()
       └─ [출력 B - Mesh Cloth] 시뮬레이션 버퍼 → vertex/normal CPU 버퍼 준비
3. RenderingServer::frame_pre_draw
   └─ mesh_surface_update_vertex_region() + mesh_set_custom_aabb()
```

---

## 6. 최종 권장 아키텍처 및 단계별 로드맵 (`PlayForgeCloth`)

### 6.1 대안 비교 및 채택 판단

| 후보 | 판정 | 근거 |
| --- | --- | --- |
| **A. Havok Cloth (`hcl*`) 직접 통합** | **비추천** | 로컬 SDK 미포함, 상용 라이선스·바이너리 배포 제약, Android·iOS·Web(WASM) UGC 런타임 이식 곤란(`AnimationStudio`도 네이티브 내재화로 SDK 런타임 의존 제거) |
| **B. `SoftBody3D` 코어 패치 단독** | **부분적** | Jolt의 `Skinned`·`Backstop`·`DihedralBend`·`LRA` 노출만으로는 BoneCloth 횡방향 제약·Proxy 리덕션·Self-Collision·에디터 페인팅·컬링을 충족하지 못함 |
| **C. 자체 MIT C++ GDExtension 하이브리드 (`PlayForgeCloth`)** | **채택 (1순위)** | **엔진 코어 패치 0건** 착수, PC·모바일·웹 전 플랫폼 이식, `AnimationStudioCrowdEvaluator` 영구 워커 풀 패턴 재사용, 백엔드 추상화(`IClothSolverBackend`)로 향후 Jolt·Havok 어댑터 교체 가능 |

### 6.2 `PlayForgeCloth` 아키텍처 (Magica Cloth 2 기능 × Havok Cloth 구조)

```text
[에디터 저작]
  ClothPaintPlugin (@tool) ─▶ ClothData (Resource: 프록시 메시, 정점별 MaxDistance/Backstop/제약)
                                     │
[런타임 노드]                         ▼
  Skeleton3D ─▶ ClothModifier3D (SkeletonModifier3D 상속)
                  ├─ 입력: Skeleton3D 포즈 + ClothCollider3D(Sphere/TaperedCapsule/Plane) + Wind
                  ├─ 실행: ClothWorld (C++ 영구 워커 풀 배치 병렬 + Frustum/Distance Culling)
                  │         └─ IClothSolverBackend (기본: 자체 C++ XPBD / 선택: Jolt·Havok 어댑터)
                  └─ 출력: [BoneCloth] Skeleton3D::set_bone_global_pose()
                           [MeshCloth] RenderingServer::mesh_surface_update_vertex_region() + AABB
```

### 6.3 단계별 실행 로드맵

1. **Phase 1 — `BoneCloth` + `ClothWorld` (최우선 PoC)**
   - `SpringBoneSimulator3D`의 핵심 공백 해소: 인접 체인 간 **횡방향(Lateral) 거리·굽힘 제약**, **Tapered Capsule/Sphere/Plane + Edge 충돌**, **World Inertia 감쇠 · 속도 상한 · Teleport 자동 리셋 · Anchor 기준좌표**, **Frustum/Distance Culling**, **C++ 영구 워커 풀 병렬 평가**.
   - 통과 조건: 치마/망토 본 체인 횡방향 연속성·순간이동 무폭발·100체 동시 병렬 평가 성능 계측.
2. **Phase 2 — `Skinned MeshCloth` + Proxy Reduction + 에디터 페인트 도구**
   - 고폴리곤 렌더 메시 ↔ 저해상도 프록시 메시 자동 리덕션·스킨 바인딩.
   - XPBD 제약 세트: **Stretch · Shear · Dihedral Bend · LRA(Tether) · MaxDistance · Backstop**.
   - `Simulate ↔ Skin Only` 상태 전환 LOD 및 에디터 3D 브러시/마스크 텍스처 페인트 플러그인.
3. **Phase 3 — 고급 물리 & 선택적 Jolt 코어 개방 (Track B)**
   - 공간 해시 기반 **Self-Collision / Inter-Collision** + 난류·Moving Wind.
   - 월드 강체와 **양방향 충돌(2-Way Coupling)**이 필요한 깃발·천막 등에 한해, Jolt에 이미 내장된 `EBendType::Dihedral`·`ELRAType`·`Skinned(Backstop/MaxDistance)`·`SaveState/RestoreState`를 `SoftBody3D`/`JoltSoftBody3D`에 최소 패치(SSOT E3 ADR)로 선별 노출.

---

## 7. Phase 1 구현 및 검증 기록 · 2026-11-27

엔진 코어 패치 0건으로 [playforge/cloth](cloth/README.md)에 `PlayForgeCloth` 1단계(`BoneCloth` + `ClothWorld` 영구 워커 풀)를 구현하고 Windows x64 C++ GDExtension DLL을 빌드·검증했다.

- **핵심 구현**:
  - 엔진 독립 백엔드([cloth_solver_backend.h](cloth/native/cloth_solver_backend.h), [cloth_solver_backend.cpp](cloth/native/cloth_solver_backend.cpp)): `IClothSolverBackend` + `XPBDBoneClothInstance` (Structural · Lateral 360° 루프 · Shear · 2-hop Bending · LRA Tether · Backstop · Cone Limit · Sphere/Tapered Capsule/Plane + Inside + Edge 충돌 · World Inertia/속도 상한/Teleport 자동 리셋/Anchor · 난류/Moving Wind · 비트 결정성 스냅샷)
  - GDExtension 월드([playforge_cloth_world.h](cloth/native/playforge_cloth_world.h), [playforge_cloth_world.cpp](cloth/native/playforge_cloth_world.cpp)): 영구 C++ 워커 스레드 풀 배치 병렬 평가(`step_batch_parallel`), Distance/Frustum Culling, `SIMULATE ↔ SKIN_ONLY` 상태 전환
  - 애드온·데모([cloth_modifier_3d.gd](cloth/addons/playforge_cloth/cloth_modifier_3d.gd), [cloth_collider_3d.gd](cloth/addons/playforge_cloth/cloth_collider_3d.gd), [cloth_wind_zone_3d.gd](cloth/addons/playforge_cloth/cloth_wind_zone_3d.gd), [cloth_lab.tscn](cloth/demo/cloth_lab.tscn)): `SkeletonModifier3D` 기반 실시간 A/B 랩(좌 `SpringBoneSimulator3D` vs 우 `PlayForgeBoneCloth`)
- **검증 결과 (Godot 4.7.2 공식 빌드 `ed1daf0bf` · PlayForge 포크 `31e7ebb19` 양쪽 + RTX 4070 GPU 실렌더링)**:

| 시험 | 결과 | 측정 근거 |
| --- | --- | --- |
| 핵심 기능 회귀 ([test_bone_cloth_core.gd](cloth/tests/test_bone_cloth_core.gd)) | **11/11 PASS** | 횡방향 신장 `SpringBone3D 57.2% → PlayForge 28.7%`(절반 축소), 테이퍼드 캡슐+엣지 충돌 최대 관통 `0.00006 m`, Inside 구체 포함 `0.3950 m <= 0.42 m`, Backstop 방어 `0.7743 m → 0.0149 m`, 100m+180° 텔레포트 자동 리셋 무폭발, 20 m/s Anchor 이동 드리프트 `0.0199 m`, 6 m/s Moving Wind 펄럭임 `0.3700 m`, Distance/Frustum Culling `2/2`, `SKIN_ONLY` 오차 `0.000000 rad`, 스냅샷 복원 결정성 오차 **`0.00000000 m`** |
| 100캐릭터 군중 벤치마크 ([test_cloth_crowd_benchmark.gd](cloth/tests/test_cloth_crowd_benchmark.gd)) | **PASS** | 100캐릭터 × 32본(3,200 클로스 본 + 500 콜라이더): `SpringBoneSimulator3D` p50 **3.442 ms** / p95 **4.897 ms** vs `PlayForgeClothWorld` C++ 1T `9.895 ms`(solve `9.118 ms`) vs **8T p50 2.430 ms / p95 3.188 ms**(solve `1.522 ms`, **5.99배 병렬 가속**, 단선 SpringBone보다 1.42배 빠름) vs **8T+Culling(50/50) p50 1.202 ms**(2.86배 빠름) |
| GPU A/B 시각 검수 ([capture_cloth_lab.gd](cloth/tests/capture_cloth_lab.gd)) | **PASS** | 1280×720 OpenGL 3.3 실렌더링 0 오류 확인 (`SpringBone3D 45.6%` vs `PlayForge XPBD 26.5%`, `Max Pen 0.0000 m`, `Solve 0.081 ms`) |

---

## 8. Phase 2 구현 및 검증 기록 (`Skinned MeshCloth` + Proxy Reduction + 에디터 페인트) · 2026-11-27

엔진 코어 패치 0건으로 [playforge/cloth](cloth/README.md)에 2단계 `Skinned MeshCloth` 파이프라인을 추가하고 Windows x64 GDExtension DLL에 통합 빌드·검증했다.

- **핵심 구현**:
  - **C++ XPBD Skinned MeshCloth & Proxy Reduction** ([mesh_cloth_backend.h](cloth/native/mesh_cloth_backend.h), [mesh_cloth_backend.cpp](cloth/native/mesh_cloth_backend.cpp)):
    - 공간 격자 정점 클러스터링 기반 **Proxy Mesh 자동 리덕션** + 무게중심·법선 오프셋 기반 고해상도 렌더 메시 바인딩(Skinmap)
    - 4본 LBS 스키닝 평가 + **Stretch · True Dihedral Bend · Geodesic/Euclidean LRA Tether · 정점별 Backstop/MaxDistance · Tapered Capsule/Edge 충돌**
    - 워커 스레드 병렬 풀에서 시뮬레이션·고해상도 정점 복원·옥타헤드럴 법선 버퍼 패킹까지 일괄 처리 후 `RenderingServer::mesh_surface_update_vertex_region()` + `mesh_set_custom_aabb()` 업로드 ([playforge_cloth_world.cpp](cloth/native/playforge_cloth_world.cpp))
  - **저작 리소스 · 모디파이어 · 에디터 플러그인**:
    - [cloth_data.gd](cloth/addons/playforge_cloth/cloth_data.gd): 정점별 `FIXED`/`MOVE`/`INVALID` · `MaxDistance` · `Backstop` · `Stiffness` 저장, **RGBA 마스크 텍스처 임포트(`import_from_mask_texture`)**, 3D 구체 브러시 페인트(`paint_sphere`)
    - [mesh_cloth_modifier_3d.gd](cloth/addons/playforge_cloth/mesh_cloth_modifier_3d.gd): `SkeletonModifier3D` 기반 `SIMULATE ↔ SKIN_ONLY` LOD 전환(`SKIN_ONLY` 시 원본 메시·GPU 스킨 복원으로 0.000 ms CPU)
    - [editor_plugin.gd](cloth/addons/playforge_cloth/editor_plugin.gd): Godot 3D 뷰포트 좌클릭 드래그 3D 브러시 페인트 + 실시간 정점 컬러 오버레이 + 마스크 텍스처 임포트 하단 도크
    - [mesh_cloth_lab.tscn](cloth/demo/mesh_cloth_lab.tscn): 4,036 렌더 정점(1,536 치마 + 2,500 망토) 캐릭터 2체 Soft Bend(0.05) vs Dihedral Bend(0.80) 실시간 비교 씬
- **검증 결과 (Godot 4.7.2 공식 `ed1daf0bf` · PlayForge 포크 `31e7ebb19` 양쪽 + RTX 4070 GPU 실렌더링)**:

| 시험 | 결과 | 측정 근거 |
| --- | --- | --- |
| Phase 1 BoneCloth 회귀 ([test_bone_cloth_core.gd](cloth/tests/test_bone_cloth_core.gd)) | **11/11 PASS** | 기존 Phase 1 항목 무회귀 확인 |
| Phase 2 MeshCloth 검증 ([test_mesh_cloth_phase2.gd](cloth/tests/test_mesh_cloth_phase2.gd)) | **7/7 PASS** *(공식 & 포크 양쪽)* | • 프록시 리덕션: 2,500 렌더 정점 → **109 프록시 정점(95.6% 절감)**, `bends=244`, `lra=102`, `buffer_ready=true`<br>• True Dihedral Bend 저항: `bend=0.01` 끝단 `y=0.3192 m (6.3°)` vs **`bend=0.95` 끝단 `y=0.9523 m (0.5°)`**<br>• Geodesic LRA 과신장 방지: 35 m/s² 중력 하 `max_lra_stretch_ratio = 1.0300` (상한 1.035)<br>• 스키닝 고정·Backstop 방어: `inward_no_bs = 0.8856 m` → **`inward_with_bs = 0.0153 m`**, Spine 회전 추종 `0.1669 m`<br>• RGBA 마스크 임포트 + 3D 브러시 페인트: `import_fixed=600`, `brush_painted=175`, 페인트 고정 끝단 드리프트 **`0.00000 m`**<br>• LOD·텔레포트·스냅샷 결정성: `SKIN_ONLY` GPU 스킨 복원(CPU 0.000 ms), 120m+180° 텔레포트 자동 리셋, 스냅샷 복원 오차 **`0.00000000 m`**<br>• 50캐릭터 군중(**125,000 렌더 정점** → 4,050 프록시 정점): 1T `20.373 ms` → **8T 총 `3.871 ms` (solve `3.707 ms`, 5.50배 가속)**, **8T+Culling(25/25) `2.041 ms`** |
| Phase 2 GPU 시각 검수 ([capture_mesh_cloth_lab.gd](cloth/tests/capture_mesh_cloth_lab.gd)) | **PASS** | 1280×720 OpenGL 3.3 실렌더링 0 오류 (`4,036 → 413 Proxy Verts (89.8% Reduced)`, `GPU Upload 0.008 ms`, `Max Pen 0.0000 m`) |
