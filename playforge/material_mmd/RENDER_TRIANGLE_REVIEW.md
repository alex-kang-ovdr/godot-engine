# 렌더 메시 교차 검수 · 2026-12-23

## 엘렌 캠퍼스

- 허리 고정선의 높이 오프셋을 35mm로 설정했다. 상단 SimMesh의 좌우 폭은 289.2mm에서 300.3mm로 넓혔다. 바깥쪽 레일 보정은 첫 두 줄에서 16mm, 6mm로 줄인다. 16개 체인과 80개 본을 유지하고 스키닝 정점은 72개에서 88개로 늘렸다.
- 1차 보정 후 후방 강풍과 오른쪽 강풍 진입 시 Mat_17과 Mat_15 사이에 267쌍이 남았다. 이동량에 따라 최대 18mm의 바깥쪽 여유를 주자 541개 자세에서 치마의 신규 교차가 0쌍으로 줄었다. 정면 강풍 60번째 프레임에서 치마 관련 정점의 최대 변위는 82mm였다.
- 공통 보정은 기준 자세에서 가까운 본의 이동량을 평활화하고 상대 변위와 몸 안쪽으로 향하는 이동을 제한한다. 작은 장식용 체인은 기존 설정을 유지한다. 물리 입자와 보정된 스킨 본은 강풍에서 위치가 다를 수 있다.

## 검사 범위와 해석

Godot 4.7.2의 MMD Fit을 사용했다. 기준 자세에 무풍, 정면·왼쪽·후면·오른쪽 강풍(세기 3), 해제, 회전, 점프, 복귀를 순서대로 추가했다. 단계마다 60Hz로 1초씩 진행했다. 수정 전후 비교에는 단계별 1·11·21·31·41·51·60 프레임과 기준 자세를 사용했다. 최종 검사는 모든 프레임을 포함했다.

10종의 렌더 삼각형 267,100개를 스키닝한 뒤 BVH로 후보를 좁혀 삼각형끼리 검사했다. 공유 인덱스, 퇴화면, 경계 접촉은 제외하며 공면 겹침은 별도로 기록했다. 각 자세에서 기준 자세 또는 동일 자세의 천 비활성 대조군에 이미 있던 쌍을 제외하고 Ez 가중치가 있는 삼각형의 신규 교차를 집계했다. 같은 쌍도 프레임마다 다시 센다. 교차선 길이는 관통 깊이를 나타내지 않는다. 겹쳐 입은 옷이나 헤어 카드의 접촉도 포함돼 수치만으로 화면에 보이는 결함 수를 확정할 수 없다. 검사는 오프라인에서 실행하고 웹에서는 본 보정만 실행한다.

| 캐릭터 | 수정 전 64자세 | 수정 후 64자세 | 최종 541자세 | 일반 메시와 교차 | 같은 부위 | 다른 천 부위 |
|---|---:|---:|---:|---:|---:|---:|
| bronya | 31,558 | 12,005 | 102,800 | 83,659 | 19,141 | 0 |
| ellen_campus | 32,734 | 19,680 | 151,363 | 100,301 | 51,062 | 0 |
| firefly | 64,679 | 22,759 | 188,638 | 76,954 | 88,286 | 23,398 |
| furina | 57,536 | 12,785 | 102,454 | 17,603 | 54,250 | 30,601 |
| hayakawa | 61,006 | 25,763 | 210,807 | 186,304 | 24,503 | 0 |
| himeko | 4,704 | 2,256 | 18,251 | 17,705 | 546 | 0 |
| kiana | 6,390 | 504 | 4,085 | 751 | 3,334 | 0 |
| kiana_hof | 179,405 | 80,474 | 644,607 | 189,604 | 361,120 | 93,883 |
| mei | 21,070 | 10,583 | 85,601 | 57,658 | 27,943 | 0 |
| theresa | 9,880 | 4,219 | 33,011 | 15,632 | 17,379 | 0 |
| 합계 | 468,962 | 191,028 | 1,541,617 | 746,171 | 647,564 | 147,882 |

잔여 교차가 많은 곳은 Kiana HoF 치마 내부, Hayakawa 헤어와 의상, 엘렌 헤어다. 모든 프리셋과 임의의 사용자 입력에 대한 무관통 보장은 없다.

## 재현

프로젝트 루트에서 x64 개발자 PowerShell과 NumPy를 사용한다. $godot은 Godot 실행 파일, $profiles는 캐릭터별 MMD Fit이 포함된 JSON, $out은 절대 경로로 지정한다. MMD_ASSETS_ROOT 아래 assets 폴더에 캐릭터별 GLB와 JSON이 필요하다.

~~~powershell
New-Item -ItemType Directory -Force $out | Out-Null
cl.exe /std:c++17 /EHsc /O2 /LD tools/render_triangle_pairs.cpp /Fe:"$out/pairs.dll"
cl.exe /std:c++17 /EHsc /O2 tools/render_triangle_pairs.cpp tools/test_render_triangle_pairs.cpp /Fe:"$out/test.exe"
& "$out/test.exe"
foreach ($slug in "bronya","ellen_campus","firefly","furina","hayakawa","himeko","kiana","kiana_hof","mei","theresa") {
    & $godot --headless --single-threaded-scene --max-fps 0 --path . --script res://tools/capture_render_poses.gd -- $profiles "$out/cap" $slug 1
    if ($LASTEXITCODE) { throw $slug }
}
python tools/audit_render_triangles.py "$out/cap" "$out/results" "$out/pairs.dll" --jobs 4
$ellen = "$out/results/ellen_campus"
if ((Import-Csv "$ellen/frames.csv").Count -ne 541) { throw "Incomplete frames" }
if (Import-Csv "$ellen/contacts.csv" | Where-Object { $_.part_a -eq "skirt" -or $_.part_b -eq "skirt" }) { throw "Ellen skirt crossing" }
~~~

frames.csv는 프레임별 집계, contacts.csv는 부위·소재별 집계, pairs.npz는 전체 삼각형 쌍 ID와 교차 측정값 및 대조군을 보관한다.
