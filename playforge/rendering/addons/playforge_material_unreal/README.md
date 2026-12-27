# Unreal Material

Godot 4.7용 캐릭터 재질 애드온입니다. Paragon 형식의 섹션 매니페스트와 Eve·Tachy GLB의 재질 이름을 읽어 인스턴스별로 셰이더를 적용합니다. 표준 Godot API만 사용하며 Motion Studio, NM, EzCloth, Unreal Editor를 실행할 필요가 없습니다.

## 설치와 적용

1. 프로젝트 루트에 배포 ZIP을 풀거나 이 디렉터리를 `res://addons/playforge_material_unreal/`로 복사합니다.
2. **프로젝트 설정 → 플러그인 → Unreal Material**을 활성화합니다.
3. 캐릭터 루트 아래 **UnrealMaterialBinder** 노드를 추가합니다. 기본 Target은 부모입니다. 임포트한 씬의 자식 편집이 제한되면 바인더를 형제 노드로 만들고 Target에 해당 캐릭터를 지정합니다.
4. Profile을 **Manifest**, **Eve**, **Tachy** 중에서 선택합니다. Manifest는 Manifest Path에 JSON을 지정합니다. 씬을 실행하면 바인더가 적용됩니다. 편집기 미리보기 중에는 씬을 변경하지 않습니다.

기존 프로젝트 설정과 오토로드는 그대로 유지합니다. 코드에서만 쓸 경우 플러그인 활성화 없이 아래처럼 로드할 수 있습니다.

```gdscript
const Binder = preload("res://addons/playforge_material_unreal/runtime/material_binder.gd")

func configure(character: Node3D) -> void:
    var binder := Binder.new()
    binder.apply_on_ready = false
    binder.profile = Binder.Profile.EVE
    binder.hair_options = {"bangs_opacity": 0.92}
    character.add_child(binder)
    if binder.apply() == 0:
        push_warning(binder.last_error)
        return
    binder.view = Binder.View.ALBEDO
    # binder.restore()로 적용 직전의 표면별 오버라이드를 복원합니다.
```

View 변경은 두 헤어 패스에 즉시 반영됩니다. 프로필, 경로, Studio, Translucent, Hair Options 변경 후에는 `apply()`를 다시 호출합니다. 캐릭터가 나중에 생성되면 Apply On Ready를 끄고 메시 생성 후 호출합니다. 바인더가 담당하는 표면은 하나의 바인더에서 관리하세요. 매칭에 원본 메시의 재질 이름을 쓰며 전체 `material_override`가 지정된 인스턴스는 건너뜁니다. 현재 적용된 표면이 다른 시스템에 의해 교체되면 복원 시 건드리지 않습니다.

## Paragon 매니페스트

섹션 이름은 원본 재질 이름, ArrayMesh 표면 이름, 단일 표면 메시 노드 이름 순으로 대조합니다. 아래 예시는 텍스처 없이도 동작합니다.

```json
{
  "linearColors": true,
  "materials": {
    "M00_Head": {"shader": "skin", "params": {"sss_strength": 0.3}},
    "M01_Coat": {
      "shader": "layered_pbr",
      "layers": {
        "l0_bg": {"color": [0.13, 0.11, 0.07], "pbr": [0, 0.82, 0.2, 2]},
        "l1_m1r": {"src": "M1.R", "color": [0.25, 0.12, 0.05]}
      }
    }
  }
}
```

- 셰이더 키는 `layered_pbr`, `layered_pbr_tear`, `skin`, `eye`, `eyelash`, `hair`입니다. `textures`는 셰이더의 sampler 이름과 JSON 기준 상대 경로를 연결합니다. 예를 들어 `{"tex_alpha": "opacity.png"}`를 hair에 지정하면 R 채널의 컷오프 미만 영역을 두 번째 패스에서 처리합니다.
- 레이어 마스크는 M1·M2의 RGBA와 RGB의 RGB 채널을 지원합니다. `tex_pbr_mrsa`는 금속성, 거칠기, 반사 강도, AO 순이며 `tex_pbr_custom`은 Clear Coat 또는 Cloth용입니다. 원본 DirectX 노멀은 `ue_normal_flip_y`를 확인하세요. 공유 디테일 맵은 선택 사항이며 캐릭터 폴더와 나란히 있는 `_shared/`에서 찾습니다.
- `params`의 숫자 3개 배열은 색상, 4개 배열은 Vector4입니다. 기본값은 선형 입력 색상입니다. sRGB 입력이면 `linearColors`를 false로 설정합니다.
- `UnrealMaterialLibrary.new().load_from_manifest(path)`는 전체 로드가 성공해야 기존 세트를 교체합니다. 원본 렌더러가 직접 섹션을 구성하면 `get_material(section_name)`과 `set_debug_view_mode(mode)`를 사용합니다. 매니페스트에 명시한 이미지가 누락되면 `last_error`를 확인하세요.
- 내보낼 때 JSON을 비리소스 포함 필터에 추가하고 동적으로 불러오는 이미지도 포함하세요. 외부 파일은 절대 경로나 `user://`에 둘 수 있습니다. `res://` 매니페스트와 비임포트 PNG/JPG/WebP 텍스처는 Web `.pck` 호환을 위해 `FileAccess` 버퍼 디코딩을 우선 사용하며 필요 시 `globalize_path`로 폴백합니다.

## Eve와 Tachy

GLB의 Head, Skin, Eye, Suit, Metal, Lace와 헤어 아틀라스 이름에 맞춰 매핑합니다. 이름 규칙은 [blade_materials.gd](runtime/blade_materials.gd)에 있습니다. 미등록 재질은 원본을 유지합니다. Studio는 피부의 채널별 확산, 섬유 산란, 눈과 의상 반사를 제어합니다. Translucent는 헤어와 속눈썹에 적용됩니다. 케이프는 별도 Cape Opacity로 제어하며 기본값은 0.16입니다.

기본 앞머리·잔머리 불투명도와 잔머리 감마는 1.0, 끝단 감쇠는 0.0입니다. 이미 보정한 텍스처 알파를 유지합니다. `COLOR.a`는 강성 시각화와 사용자가 설정한 끝단 감쇠에 쓰입니다. Hair Options에는 `HAIR_DEFAULTS` 키만 넣습니다. 애니메이션과 천 시뮬레이션은 호스트에서 계속 처리합니다.

## 조명과 검증

`UnrealMaterialStudio.setup(root, camera)`로 조명과 환경을 만들고(5개 프리셋: UE4 Studio, Dramatic Rim, Neutral Lab, UE Hero Select, Arena), `create_sky_material(preset, visible_cubemap, gain, gamma)`로 큐브맵 배경을 표시할 수 있습니다. `set_light_toggles(rig, key_on, sky_on)` 후 `apply_view_mode(rig, null, binder.view, preset, postprocess_enabled)`를 호출합니다. Lit·Albedo·Lighting·Detail은 순서대로 0~3입니다. 공용 스테이지 전환은 `UnrealStageBackground.setup(host, camera, for_standard_pbr, default_bg)` / `apply(rig, bg_id)`를 사용하고, 인터랙티브 턴테이블은 `UnrealStageTurntable`을 사용하세요.

## Cutting Lab 찢김/변형 셰이더

`shaders/cutting/layered_pbr_tear.gdshader`(10-샘플러 WebGL2 안전 8레이어 PBR) 및 `shaders/cutting/suit_tear.gdshader`(glTF 메탈릭-러프니스 수트)는 `CUSTOM0`에 바인드 포즈 정점 좌표를 기록해 찢김·원형 구멍·눌림·당김·물기를 포즈와 무관하게 고정합니다. `UnrealTearMaterials`의 `convert_layered_pbr()`, `create_suit_tear()`, `bake_rest_positions_to_custom0()`, `reset_interactions()` 정적 메서드로 변환 및 초기화를 수행합니다.

저장소의 `playforge/rendering`에서 다음 검사를 실행할 수 있습니다. 마지막 두 검사는 사용 권한이 있는 로컬 입력이 필요합니다.

```sh
godot --headless --script res://tests/unreal/studio_test.gd
godot --headless --script res://tests/unreal/manifest_test.gd
godot --headless --script res://tests/unreal/binder_test.gd
godot --headless --script res://tests/unreal/tear_test.gd
godot --headless --script res://tests/unreal/manifest_test.gd -- <paragon_textures>
godot --headless --script res://tests/unreal/glb_test.gd -- <eve.glb와_tachy.glb가_있는_폴더>
```

이관 기준은 Motion Studio의 paragon_materials 런타임과 NM의 헤어 알파 수정본, BladeLook 실시간 셰이더 기록입니다. 파라곤 헤어는 최종 기록의 2패스와 Lit 보정값을 공통 셰이더로 재구성했습니다. 모델, 베이크 텍스처, 비교 캡처, 추출 도구와 웹 뷰어는 배포본에 포함하지 않습니다. 셰이더는 Godot에서의 근사 구현이며 헤드리스 검사는 UE 렌더와의 픽셀 일치를 보장하지 않습니다.
