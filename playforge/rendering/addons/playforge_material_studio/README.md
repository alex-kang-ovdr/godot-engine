# PlayForge Material · Studio Bridge

여러 `playforge_material_*` 애드온을 함께 사용하는 프로젝트용 **선택형 소프트 연동 브리지**입니다.
다른 4개 애드온(`yebis`, `npr`, `fortlab`, `unreal`)에 대한 하드 의존성이 없으며, 0개·일부·전체 어떤 조합에서도 오류 없이 동작합니다.

## 설치 및 사용

1. 배포 ZIP을 프로젝트 루트에 풀거나 이 디렉터리를 `res://addons/playforge_material_studio/`로 복사합니다.
2. **프로젝트 설정 → 플러그인 → PlayForge Material · Studio Bridge**를 활성화하면 `PlayForgeMaterialStudioBridge` 노드가 등록됩니다.
3. 캐릭터 또는 씬 루트 아래에 배치해 `scan_and_bind_target()`, `sync_environment(seconds)`, `view_mode` 변경을 호출합니다.

- `PlayForgeMaterialRegistry`: `has_addon(key)`, `available_addons()`, `installed_keys()`, `load_script(key, rel_path)`
- `PlayForgeMaterialBus`: 각 `Shader`가 실제로 선언한 uniform만 선별 갱신 (`next_pass` 체인 포함)
- `PlayForgeMaterialStudioBridge`: `create_yebis_profile(preset)`, `setup_unreal_studio(root, camera)`, `setup_unreal_stage(host, camera, for_standard_pbr, default_bg)`, `apply_unreal_stage(rig, bg_id)`, `create_unreal_turntable(camera)` 등 설치된 애드온만 동적 호출

## 검증

```sh
godot --headless --script res://tests/studio/test_studio_bridge.gd
```
