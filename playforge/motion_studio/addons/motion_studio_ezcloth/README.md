# Motion Studio EzCloth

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
