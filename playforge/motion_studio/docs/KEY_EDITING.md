# 다중 키 편집 · v0.3.0

**여러 애니메이션 키를 선택해 한 번에 이동·복제·삭제·보간 변경하고, 그 묶음을 한 번의 Undo로 복원합니다.** 네이티브 Curves와 Dope Sheet는 같은 선택 ID와 의미 명령을 사용합니다. Agent·MCP도 동일한 검증과 작업 기록 경로로 키 묶음을 편집합니다.

이 문서는 [설치 안내](../README_KO.md#1-설치)에 따라 Godot 4.7.2에서 Motion Studio를 연 상태를 기준으로 합니다. 개별 키의 값·접선은 기존 Key Inspector를, 클립 생성·Trim·Bake·FBX는 기존 Clip/Output 탭을 계속 사용합니다.

![여러 키를 선택하고 하나의 작업으로 편집하는 타임라인](screenshots/10_multi_key.jpg)

## 1. 바로 실행하는 편집 흐름

1. **Animation Assets → Walk_Fwd → UpperLeg_L → rotation.x**를 선택합니다.
2. 15f의 키를 클릭하고 30f 키를 Ctrl+클릭합니다. 금색 키 두 개와 상단 선택 개수를 확인합니다.
3. 타임라인 위 프레임 간격을 `5f`로 설정한 뒤 **이동**을 누릅니다. 두 키는 각각 20f·35f로 이동합니다.
4. 상단 **Undo** 또는 Godot 에디터의 Undo로 두 키를 함께 복원합니다. **Redo**도 하나의 작업으로 복원합니다.
5. 같은 선택에서 **복사**를 누르고 비어 있는 5f를 현재 프레임으로 지정한 뒤 **붙여넣기**를 누릅니다. 원래 15프레임 간격을 유지한 새 키가 5f·20f에 생깁니다.

위 예제는 기본 문서의 원래 키 배치를 사용합니다. 이미 변경한 클립에서 목적 프레임이 차 있다면 다른 프레임을 선택합니다. 클립 시작과 끝 프레임도 유효한 키 위치이지만 기존 키와 같은 채널·프레임을 공유할 수 없습니다.

## 2. 조작 표

단축키는 타임라인에 포커스가 있을 때 사용합니다. 명령 JSON이나 숫자 입력란을 편집 중이라면 해당 입력 컨트롤이 키보드를 처리합니다.

| 조작 | 결과 |
|---|---|
| 키 클릭 | 해당 키 선택. 이미 선택된 키를 클릭하면 그룹 선택을 유지 |
| Ctrl+키 클릭 | 해당 키를 선택에 추가하거나 선택에서 해제 |
| Shift+키 클릭 | 기준 키부터 클릭한 키까지 프레임 구간 선택. Dope Sheet에서는 두 키 사이 채널 행도 포함 |
| Ctrl+Shift+키 클릭 | 기존 선택을 유지하면서 해당 구간을 추가 |
| 선택된 키 드래그 | 상대 프레임 간격을 유지해 그룹 이동. 마우스 릴리스에서 한 번 적용 |
| 드래그 중 Shift | Curves의 값 이동을 잠그고 시간을 이동. 이미 바꾼 값 미리보기도 원래 값으로 복원 |
| 드래그를 시작한 뒤 Ctrl | Curves의 프레임 이동을 잠그고 같은 채널의 값 이동 |
| Esc | 미완료 드래그·이동 미리보기 취소. 원본 키와 선택 유지 |
| Ctrl+A / 전체 선택 | Curves는 현재 채널, Dope Sheet는 화면에 보이는 채널 행의 모든 키 선택 |
| Alt+← / Alt+→ | 선택 키를 1프레임 이동 |
| ← / → | 현재 프레임을 1프레임 이동 |
| Delete / 삭제 | 선택 키를 하나의 작업으로 삭제 |
| Ctrl+C / 복사 | 선택 키의 상대 시간·값·보간·접선을 내부 복사 버퍼에 저장 |
| Ctrl+V / 붙여넣기 | 현재 프레임을 첫 키의 위치로 삼아 붙여넣기 |
| Ctrl+D | 선택 구간 길이+1프레임만큼 뒤에 복제 요청 |
| 툴바 복제 | 툴바에 입력한 프레임 간격만큼 이동한 복제본 생성 |
| 보간 변경… | 선택 키에 linear·step·cubic 보간을 일괄 적용 |
| 휠 / Shift+휠 | 확대·축소 / 시간축 좌우 이동 |
| 중간 버튼 드래그 / F·Fit | 시간축 좌우 이동 / 전체 구간 보기 |
| Dope Sheet 왼쪽 채널 이름 위 휠 | 보이는 채널 행 위·아래 이동 |

Curves에서 여러 채널의 키가 선택되어 있다면 값 이동은 적용하지 않습니다. 서로 다른 본·축도 값 이동의 동일 채널로 취급하지 않습니다. Dope Sheet는 선택 채널 수와 관계없이 시간을 이동합니다.

**전체 선택**은 현재 활성 키를 유지합니다. Dope Sheet에서는 보이는 행의 키를 선택하며, 시간축 확대 때문에 화면 밖에 있는 키도 해당 행에 속하면 포함합니다. 선택 한도 1,024개를 넘으면 `MAX 1,024 KEYS`를 표시하고 기존 선택을 유지합니다.

## 3. 충돌과 원자성

하나의 채널에는 같은 프레임의 키가 하나만 존재합니다. 그룹 이동은 선택된 키들이 동시에 비우는 프레임을 사용할 수 있습니다.

| 원본 배치와 선택 | 요청 | 결과 |
|---|---|---|
| 5f·10f·15f 모두 선택 | +5f 이동 | 10f·15f·20f로 이동. 선택된 키끼리 비우는 위치는 허용 |
| 5f·10f만 선택, 15f는 미선택 | +5f 이동 | 15f의 미선택 키와 충돌하여 전체 거절 |
| 5f·10f 선택 | +0f 복제 | 원본 키와 충돌하여 전체 거절 |
| 마지막 키가 클립 끝에 있음 | +1f 명령 | 클립 범위를 벗어나므로 전체 거절 |
| 다른 채널에 같은 프레임 키가 있음 | 시간 이동 | 채널이 다르므로 그 자체로 충돌하지 않음 |

드래그에서는 그룹 전체가 클립 범위 안에 있도록 이동량을 제한합니다. 툴바·MCP에서 직접 요청한 범위 밖 이동은 조용히 보정하지 않고 실패합니다. 드래그 미리보기에서 `FRAME OCCUPIED`가 보이면 릴리스해도 기록이나 원본 데이터가 바뀌지 않습니다.

이동은 기존 키 ID를 유지합니다. 복제와 붙여넣기는 새 ID를 만들며 원본 키를 유지합니다. 이동·복제·붙여넣기는 interpolation과 양쪽 tangent를 보존합니다. 보간 변경은 interpolation만 바꾸고 tangent 값을 지우지 않습니다. Delete는 선택한 키만 제거하며 빈 트랙도 유지할 수 있습니다.

### 허용 범위

| 항목 | 범위 |
|---|---|
| 선택 / 복사 버퍼 | 1–1,024개 키 |
| 클립 길이 | 1–36,000프레임 |
| 키 프레임 | 정수, 0부터 `durationFrames`까지 |
| 프레임 이동량 | 정수, -36,000–36,000 |
| 트랙당 키 | 최대 4,096개 |
| 클립당 트랙 | 최대 1,152개 |
| 문서 전체 키 | 최대 100,000개; 최종 모델 검증 적용 |
| Translation 값 | -100,000–100,000 meter |
| Rotation 값 | -360,000–360,000 degree |
| Scale 값 | 0.000001–100 |
| Tangent 값 | -1,000,000–1,000,000, 유한한 수 |

값 이동량은 유한한 수여야 하며 이동 후 값도 해당 채널 범위 안에 있어야 합니다. 잘못된 ID, 중복 선택 항목, 존재하지 않는 키, NaN/Infinity, 소수 프레임은 실패합니다. 복사 시에도 소스 키가 원래 클립 범위 안에 있는지 검사합니다.

## 4. 클립 사이 복사·붙여넣기

복사 버퍼는 첫 선택 키의 프레임을 0으로 정규화합니다. 예를 들어 15f·30f의 키는 offset `0·15`가 되고, 5f에 붙이면 `5·20`이 됩니다. 값·보간·접선과 `boneId / property / axis`를 함께 저장합니다.

대상 채널은 **본 ID·속성·축이 모두 같은 트랙**으로 찾습니다. 소스의 `track_id`가 대상에서 다른 채널을 가리켜도 그 ID에 덮어쓰지 않습니다. 같은 채널이 없으면 고유 ID의 새 트랙을 만들고, 대상 Rig에 본이 없는 경우 최종 모델 검증이 전체 작업을 거절합니다. 이 과정은 본 이름 매칭이나 리타게팅을 수행하지 않습니다.

소스와 대상 FPS가 다르면 **프레임 간격을 그대로 보존**합니다. 30 FPS 클립의 15프레임 간격은 60 FPS 클립에서도 15프레임입니다. 실제 초 단위 간격이 달라지므로 시간 보존이 필요한 경우 사용자가 프레임 위치를 조정해야 합니다.

현재 UI의 복사 버퍼는 Studio 인스턴스 안에서 유지됩니다. OS 클립보드나 세션 파일에 자동 저장하지 않습니다. Agent/MCP는 다음 스키마의 객체를 `asset_paste_keys`에 전달할 수 있습니다.

```json
{
  "schema": "playforge.key-clipboard/v1",
  "source_clip_id": "clip:walk",
  "source_fps": 30,
  "span_frames": 15,
  "keys": [
    {
      "track_id": "UpperLeg_L.rotation.x",
      "bone_id": "UpperLeg_L",
      "property": "rotation",
      "axis": "x",
      "offset": 0,
      "value": 0,
      "interpolation": "cubic",
      "in_tangent": 0,
      "out_tangent": 0
    },
    {
      "track_id": "UpperLeg_L.rotation.x",
      "bone_id": "UpperLeg_L",
      "property": "rotation",
      "axis": "x",
      "offset": 15,
      "value": 26,
      "interpolation": "cubic",
      "in_tangent": 0,
      "out_tangent": 0
    }
  ]
}
```

필드 누락·알 수 없는 필드, 잘못된 source FPS·ID, 중복 채널/offset, 비유한 값·접선은 거절합니다. 가장 작은 offset은 0이고 가장 큰 offset은 `span_frames`여야 합니다. 대상에서 뒤쪽 키가 충돌해도 먼저 준비한 앞쪽 키까지 모두 폐기하므로 부분 붙여넣기가 남지 않습니다.

## 5. Agent / MCP 의미 명령

실제 ID는 `animation_read_clip` 또는 현재 문서에서 읽습니다. 아래 예시는 기본 문서의 `UpperLeg_L.rotation.x`에 있는 15f·30f 키를 5프레임 이동합니다.

```json
[
  {
    "op": "asset_transform_keys",
    "clip_id": "clip:walk",
    "selection": [
      {"track_id": "UpperLeg_L.rotation.x", "key_id": "key_15"},
      {"track_id": "UpperLeg_L.rotation.x", "key_id": "key_30"}
    ],
    "mode": "move",
    "frame_offset": 5
  }
]
```

| 필드 | 계약 |
|---|---|
| `clip_id` | 대상 클립 ID |
| `selection` | `track_id`와 `key_id`만 가진 객체의 배열 |
| `mode` | `move`, `duplicate`, `delete`, `interpolation` |
| `frame_offset` | 이동·복제의 정수 프레임 간격. 생략하면 0 |
| `value_offset` | 이동·복제의 값 간격. 생략하면 0. 같은 트랙의 선택에만 허용 |
| `interpolation` | `mode: interpolation`이면 필수. `linear`, `step`, `cubic` |

`delete`와 `interpolation`에는 0이 아닌 이동량을 함께 보낼 수 없습니다. UI와 같은 보간 변경은 위 배열의 `mode`를 `interpolation`으로 바꾸고 `frame_offset`을 제거한 뒤 `"interpolation":"step"`을 넣습니다. 복제는 `mode: duplicate`를 사용하며 목적 프레임은 원본을 포함한 기존 키와 겹치지 않아야 합니다.

붙여넣기 명령은 다음 형태입니다. `clipboard_payload`는 위 스키마의 객체이며 JSON 문자열이 아닙니다.

```gdscript
var command = {
    "op": "asset_paste_keys",
    "clip_id": "clip:walk",
    "clipboard": clipboard_payload,
    "frame": 5
}
```

Agent는 명령 배열을 `motion_preview_commands`로 검사하고, 현재 `base_revision`과 새 `request_id`를 담아 `motion_apply_commands`에 전달합니다. UI의 Agent 패널에서는 **변경안 검사 → 변경 전후 표 확인 → 명령 적용** 순서입니다. 검사 후 revision이나 명령이 바뀌면 다시 검사해야 합니다. 정확한 전송 예제와 15개 도구는 [MCP.md](MCP.md)에 있습니다.

## 6. 작업 기록·Undo·Replay

키 그룹의 드래그 동안에는 로컬 미리보기만 달라집니다. 원본 클립을 바로 수정하지 않으며 사용자 제스처 잠금으로 Agent 쓰기와 겹치지 않게 합니다. 릴리스에서 먼저 제스처를 끝내고 하나의 의미 명령을 검증·기록합니다.

```mermaid
flowchart TD
    A["선택 키 · 로컬 드래그 미리보기"] --> B{"릴리스 · 검증"}
    B -->|"충돌·잘못된 값"| C["취소 · 원본 유지"]
    B -->|"유효"| D["공통 Controller · 명령 1개"]
    D --> E["Commit · diff · snapshot"]
    E --> F["네이티브 Undo / Redo"]
    E --> G["Replay 검토 / Fork 편집"]
```

Esc, 읽기 전용 전환, 네이티브 Undo 취소 요청은 미완료 미리보기를 폐기합니다. 뒤늦은 마우스 릴리스가 별도 편집을 만들지 않습니다. 성공한 묶음 변경은 기존 Journal의 명령·diff·snapshot에 남으므로 이전/다음 단계, Replay와 중간 단계 교체에서 같은 데이터를 검토합니다.

과거 snapshot에서는 선택과 복사가 가능하지만 붙여넣기·복제·삭제·이동은 적용할 수 없습니다. **Live**로 복귀하거나 **Fork**한 뒤 편집합니다. 이미 출력한 FBX·Godot 파일은 Undo/Replay로 삭제하거나 다시 출력하지 않습니다.

## 7. 애드온 내부 API

`core/key_batch.gd`는 Model을 preload하지 않는 순수 helper입니다. 입력 clip을 바꾸지 않고 성공 시 새 clip을 반환합니다. Model은 반환된 clip을 임시 문서에 넣고 Rig·전체 키 예산 등 문서 수준 검증을 마친 뒤 공통 명령을 적용합니다.

```gdscript
const KeyBatch = preload("res://addons/playforge_motion/core/key_batch.gd")

var moved = KeyBatch.transform(clip, {
    "selection": [{"track_id": track_id, "key_id": key_id}],
    "mode": "move",
    "frame_offset": 5,
    "value_offset": 0.0
})
# 성공: {ok:true, clip, selection, affected}
# 실패: {ok:false, error:{code, message}}

var captured = KeyBatch.capture(clip, selected_keys)
# 성공: {ok:true, clipboard}

var pasted = KeyBatch.paste(clip, captured.clipboard, target_frame)
# 성공: {ok:true, clip, selection, affected, source_fps, timing}
```

`selection` 반환값은 이동·보간에서는 기존 ID, 복제·붙여넣기에서는 새 ID, 삭제에서는 빈 배열입니다. UI는 Controller 적용 후 갱신된 클립에서 이 선택을 복원합니다.

| 타임라인 API / 신호 | 용도 |
|---|---|
| `get_selected_keys()` | 선택 ID 배열의 독립 사본 |
| `set_selected_keys(Array)` | 존재하는 키를 선택. 현재 활성 키가 포함되어 있으면 유지하고, 없으면 첫 키 활성화 |
| `select_all_keys()` | 현재 모드 기준 전체 선택. 한도 초과 시 false |
| `selection_changed(selection)` | 선택 개수·툴바 상태 갱신 |
| `keys_transform_requested(selection, frame_offset, value_offset, duplicate)` | 그룹 이동·복제 요청 |
| `keys_delete_requested(selection)` | 그룹 삭제 요청 |
| `copy_requested`, `paste_requested` | UI 복사 버퍼 작업 요청 |
| `gesture_started`, `gesture_ended(cancelled)` | 공통 제스처 잠금 시작·해제 |
| `cancel_gesture()` | 네이티브 Undo 등의 미완료 입력 취소 |

같은 클립·채널의 `set_content()`는 유효한 선택을 유지하고 사라진 키만 제거합니다. 외부에서 클립이나 채널을 바꾸면 선택을 초기화합니다. `set_selected_key(id)`는 ID가 기존 그룹에 포함되면 그룹을 유지하며, 포함되지 않은 ID는 단일 선택으로 전환합니다. 빈 ID는 선택을 지웁니다. 기존 단일 키 `key_moved`, `key_delete_requested` 신호는 유지합니다.

## 8. 검증

```bash
godot --headless --path . --script res://tests/test_keys_v03.gd
```

Godot 4.7.2 / Linux에서 **58/58**을 통과했습니다. 실제 타임라인 draw hit-map에서 좌표를 읽어 입력 이벤트와 연결된 신호를 검사하고, Controller를 통해 한 작업의 Undo/Redo를 검증했습니다. 이는 네이티브 컨트롤의 의미·입력 경로 검사이며 OS 마우스 라우팅이나 픽셀 검수와는 별도입니다.

검증에는 선택된 키끼리 비우는 프레임으로 이동, 미선택 키 충돌, 경계·비유한 값·잘못된 ID 거절, ID·보간·접선 보존, 다른 트랙 ID의 같은 채널 붙여넣기, 뒤쪽 충돌의 전체 롤백, 실제 Ctrl·Shift 선택, 그룹 릴리스 한 번, Esc·native 취소, 읽기 전용, 채널 간 시간 이동, 기존 단일 키 신호 호환을 포함합니다.

기존 v0.2 Visual Components **35/35**, 전체 UI **82/82**, Workflow **41/41**도 v0.3에서 다시 통과했습니다. 전체 검증 상태와 GUI 캡처는 [VALIDATION.md](VALIDATION.md)에 정리합니다.
