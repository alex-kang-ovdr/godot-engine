# Motion Studio Kawaii Physics

Godot 4.7.2용 독립 애드온이다. Motion Studio의 ODA 재생 화면에는 머리·골반을 따라가는 보조 본을 생성한다. 스킨이 있는 모델에서는 `Skeleton3D`에 모디파이어를 붙여 실제 본 자세를 바꾼다. NM과 ezCloth를 설치하지 않아도 동작한다.

## GrayChan · Kano 샘플 맵

[에셋과 Motion Studio 데이터 준비 방법](web/README.md)에 따라 모델과 전시 데이터를 준비한 뒤
[Godot 장면](web/main.tscn)을 실행한다. 웹에서도 같은 장면의 상단 뷰포트와 하단 테스트 패널에서
각 캐릭터의 물리 설정, 동작, 충돌체를 비교할 수 있다. OVDR-18256의 KawaiiDemo 전시 63개에 리그 129개와 배경 부품 195개를 배치한다. 에디터에서는 전체를, 실행 중에는 선택한 전시를 볼 수 있다.

## 미리보기

프로젝트 설정에서 **Motion Studio · Kawaii**를 활성화하고 **프로젝트 → 도구 → Kawaii Physics Preview**를 선택한다. 또는 `demo/kawaii.tscn`을 실행한다.

- **Open GLB**로 스켈레톤 하나를 포함한 GLB를 연다. 같은 폴더의 `graph.modifiers.json`, `kawaii_modifiers.json`, GLB의 `extras.kawaiiPhysicsChains` 순서로 설정을 찾는다. 별도 설정 경로는 아래 실행 예처럼 두 번째 인수로 전달할 수 있다. GLB는 최대 256 MiB, JSON 청크는 최대 4 MiB이며 외부 이미지와 버퍼를 참조할 수 없다.
- **Load JSON**은 현재 리그에 프로필을 적용한다. **Chain** 목록에서 루트 본을 고르고 감쇠, 강성, 각도, 반경, 시간 배율, 알파를 조절한다. 변경 시 현재 입력 포즈에서 물리를 다시 시작한다. **Reset settings**는 열 때의 설정을 복원하고 **Save JSON**은 현재 문서 형식으로 저장한다. GLB 내장 설정은 extras 객체를 JSON으로 저장한다.
- **Physics**로 물리를 켜고 끈다. **Input pose**는 회색 입력 본, **Bones**는 하늘색 시뮬레이션 선, **Colliders**는 주황색 충돌체를 표시한다. **Constraints**는 본 제약·동기화 연결을, **Angles**는 제한각을, **Forces**는 중력과 단순 외력 방향을 표시한다. 디버그 선은 알파 블렌딩 전 시뮬레이션 위치다.
- **Pause → Step**으로 1/60초씩 진행한다. **Restart**는 0프레임부터 워밍업을 다시 적용한다. 오른쪽 드래그로 회전하고 가운데 드래그로 이동하며 휠로 확대한다. 애니메이션이 없으면 모델을 좌우로 움직인다.
- 외부 자료가 없을 때도 내장 트윈테일·치마 예제가 동작한다. 프로젝트의 `local/kawaii/<예제명>/`에 GLB와 설정을 함께 두면 목록에 추가된다. 이 폴더와 ODA 원본은 버전 관리에서 제외한다.

### Tapered Capsule 확인

**Built-in / Twin tails + skirt → Skirt → Colliders**에서 골반 아래 주황색 충돌체를 확인한다. Kawaii가 직접 처리하며 ezCloth가 필요하지 않다. 이 예제는 위쪽 반경 14cm, 아래쪽 반경 10cm, 두 중심 사이 거리 24cm다.

v6의 `radius0`은 로컬 +Y 끝(UE +Z), `radius1`은 −Y 끝(UE −Z)에 대응한다. 축 위 최근접점에서 두 반경을 선형 보간하고 본 반경을 더한다. 중심 간 거리가 반경 차이 이하이면 큰 쪽 구 하나로 계산하고 표시한다. 양쪽 반경이 모두 0인 충돌체는 건너뛴다.

## 런타임 연결

```gdscript
const Profile := preload("res://addons/motion_studio_kawaii/runtime/kawaii_profile.gd")
const Solver := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")

func attach_kawaii(rig: Skeleton3D, path: String) -> void:
    var profile := Profile.new()
    if not profile.read(path):
        push_error(profile.error)
        return
    var modifier := Solver.new()
    rig.add_child(modifier)
    modifier.profile = profile
```

일반 재생은 Godot의 모디파이어 콜백을 이용한다. 고정 프레임을 수동으로 검사할 때만 `active = false`로 바꾸고 매 프레임 애니메이션 입력 자세를 복원한 뒤 `step_simulation(dt)`를 한 번 호출한다. 탐색 후에는 `reset_dynamics()`를 호출한다. 상태 범위가 있는 그래프는 호스트가 `set_modifier_state(name)`을 호출한다. 빈 상태 이름은 모든 체인을 허용한다.

UE v6는 cm, Z-up이다. 벡터는 `(x,z,-y) × 0.01`로 변환하고 Godot 내부에서는 미터를 사용한다. `KawaiiProfile`은 원본 문서와 알 수 없는 필드를 유지한다. 런타임은 체인 순서, 추가·제외 루트, 더미 본, 세분화, 월드 감쇠, 워밍업, 구·캡슐·테이퍼 캡슐·박스·평면, 본 동기화와 XPBD 제약을 처리한다.

## 이관 근거와 검증 범위

OVDR-18256의 KawaiiDemo 그래프를 입력으로 사용했다. 공통 Motion Studio 기반은 `01f6cc69b42d`이며 Godot의 기존 `playforge/motion_studio/addons/motion_studio/runtime/kawaii_*.gd` 구현을 독립 애드온에 맞게 이식했다. 기존 에디터, 네이티브 플러그인, 게임 스크립트에 의존하지 않는다.

로컬 검증 자료는 KawaiiPhysics v1.21.0 재구성 키트 5개와 포팅 키트 3개다. 원본과 변환된 캐릭터는 커밋에 포함하지 않는다. 테스트는 Godot 안에서 동일 시점 재생, 길이 유지, 충돌 및 재시작을 확인한다. 전시별 60프레임의 본과 물리 상태, 비교 대상 전환과 치마 방향도 검사한다. UE의 월드·공유 충돌, 애니메이션 노티파이 기반 외력, UE와의 프레임별 수치 동등성은 검증 범위 밖이다.

프로젝트 루트에서 실행한다. `godot`은 Godot 4.7.2 실행 파일을 가리킨다.

```powershell
$addon = 'res://addons/motion_studio_kawaii'
godot --path . "$addon/demo/kawaii.tscn"
godot --path . "$addon/demo/kawaii.tscn" -- D:/samples/character.glb D:/samples/graph.modifiers.json
foreach ($test in 'profile','physics','tapered_capsule','preview','live','demo') {
    godot --headless --fixed-fps 60 --quit-after 180 --path . --script "$addon/tests/$test.gd"
}
# 외부 키트를 local/kawaii 아래에 배치한 경우
godot --headless --path . --script "$addon/tests/characters.gd" -- res://local/kawaii
```

각 검사에서 마지막 PASS 행과 종료 코드 0을 확인한다. Godot에서 단언이 실패해도 제한 프레임에 도달하면 종료 코드가 0일 수 있으므로 SCRIPT ERROR 및 오류 로그도 함께 확인한다.
