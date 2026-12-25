# PlayForge Material MMD (`playforge/material_mmd`)

`GoDotProjects`의 `Godot-Material-MMD` 작업 계보(25커밋, `29a32285..79ad2bf5`)와 최신 MMD·EzCloth·외부 MMD 5종 작업분을 커밋 이력을 보존해 `alex-kang-ovdr/godot-engine` 전용 브랜치(`Godot-Refactoring-MaterialMMD`)로 이관한 디렉터리입니다.

## 디렉터리 구조

- `addons/playforge_material_mmd/` — 툰/페이셜/Nocturne 셰이더, `mmd_ezcloth_sim.gd`, `playforge_material_mmd.gdextension`
- `scripts/`, `scenes/`, `project.godot`, `export_presets.cfg` — Godot 4.7.2 패리티 스튜디오 및 Web 내보내기 설정
- `tools/` — Blender/Godot 캡처·계측, `plant_cartoon_ezcloth.py`, `check_ezcloth*.gd`, `sync_ezcloth_extension.py`, `package_mmd_web.py`, `compare_viewer/serve.mjs`
- `web/` — 정적 비교 UI, 리포트 데이터(`web/data/*.json`), WebP 샷, 커스텀 WebGL2 셸(`web/godot-web/viewer.html`)
- `tests/` — 헤드리스 GDScript 단위 테스트(`mmd_material/`) 및 Node 계약 테스트(`contract.experiments-mmd-material.test.mjs`)

> 저작권 3D 바이너리(`.glb/.gltf/.pmx/.pmd/.fbx/.blend`) 및 빌드 산출물(`.dll/.wasm/.pck`)은 저장소에 커밋하지 않고 `MMD_ASSETS_ROOT`(기본 `D:\Github\output\godot-material-mmd`) 등 로컬 외부 경로에서 참조합니다.

## 공용 EzCloth DLL / WASM 연동

`playforge/motion_studio/addons/motion_studio_ezcloth/bin/`에서 빌드한 공용 `ezcloth.dll` / `ezcloth.wasm`을 상대 경로로 동기화합니다.

```powershell
python playforge/material_mmd/tools/sync_ezcloth_extension.py
```

별도 위치에서 가져오려면 `--bin-dir` 또는 `MOTIONSTUDIO_EZCLOTH_BIN_DIR`을 지정합니다.

## 검증 명령

```powershell
$g = "D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe"
$p = "playforge/material_mmd"
foreach ($s in "tests/mmd_material/test_mmd_binder.gd","tests/mmd_material/test_mmd_studio.gd","tools/check_ezcloth.gd","tools/check_ezcloth_skin.gd","tools/check_ezcloth_wind.gd","tools/check_ezcloth_params.gd") {
    & $g --headless --path $p --script "res://$s"
    if ($LASTEXITCODE -ne 0) { throw "Failed: $s" }
}
node --test playforge/material_mmd/tests/contract.experiments-mmd-material.test.mjs
```

Web 패키지 검증:

```powershell
& $g --headless --path $p --export-release "Web" "<out>/export/mmd_web.html"
python "$p/tools/package_mmd_web.py" --export-dir "<out>/export" --page-dir "<out>/page"
```
