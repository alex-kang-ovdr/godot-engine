param([string]$Engine='D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe',
    [string]$OutputDir=$env:CUT_ROOT, [string]$ShogunPack, [switch]$Experiment, [switch]$Publish, [string]$Profile=$env:CUT_PROFILE)
$ErrorActionPreference='Stop'
node "$PSScriptRoot/check_demo_physics.mjs"
if ($LASTEXITCODE -ne 0) { throw 'Demo physics review required' }
if ($Publish) { $Experiment = $true }
$sample = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$msRoot = (Resolve-Path (Join-Path $sample '..\..')).Path
$out = if ($OutputDir) { $OutputDir } else { Join-Path $sample 'local\cutting-web' }
$stage = Join-Path $sample 'local\cutting-stage'
$releaseDir = "$out-experiment"
if ($Experiment) {
    $stage += '-experiment'
    $editorRoot = $out
    $out += '-release-stage'
}
$logs = Join-Path $sample '..\..\test-results\tearing\mobile'
foreach($dir in @($stage,$logs,"$out\engine","$out\assets")) {New-Item -ItemType Directory -Force -Path $dir | Out-Null}

# Cutting Lab + 개선 쇼군(LayeredSpring + 가죽 로인클로스 + 솔리드 충돌체 뷰) 통합 스테이징 목록
$files = @('scripts/model_lod.gd','scripts/model_lod.res','scripts/cloth_view.gd','scripts/sim_graphs.gd','scripts/cutting_idle.gd','scripts/walk_landing.gd','scripts/chest_dynamics.gd','scripts/chest_profiler.gd','demo/web_debug/nm/sb_motion.gd','local/cutting_idle.json','addons/paragon_materials/runtime/stage_turntable.gd','scripts/suit_tear.gd','scripts/suit_tear.gdshader','scripts/hair_cut.gd','scripts/waist_cut_patch.gd','demo/cutting_lab.gd','demo/cutting_overlay.gd','demo/cutting_mobile/live_input.gd','demo/cutting_mobile/main.gd','demo/cutting_mobile/main.tscn')
$files += @('scripts/repair_fold.gd','scripts/repair_fold.gdshaderinc','scripts/repair_growth.gdshaderinc')
$files += @('scripts/abdomen.gd','scripts/tie_cut.gd','scripts/tie_ten.gd','scripts/hair_ten.gd','scripts/fabric_pull.gd','scripts/fabric_press.gd','scripts/hair_pull.gd','scripts/water_jet.gd','scripts/wet_hair.gd','scripts/wet_load.gd','addons/paragon_materials/shaders/hair_wetness.gdshaderinc')
$files += @('core/oda_motion.gd','scripts/sparrow_rogue.gd','scripts/paragon_motion.gd','scripts/paragon_ten.gd','scripts/shogun_cutting_actor.gd','scripts/shogun_chest_panels.gd','scripts/shogun_chest_skin.gd','scripts/shogun_tear.gdshader')
$files += @('demo/web_debug/patch_binding.gd','demo/web_debug/shogun_panels.gd','demo/web_debug/shogun_waist.gd','demo/web_debug/shogun_debug.gd')
$files += @('addons/paragon_materials/runtime/paragon_material_library.gd','addons/paragon_materials/presets/countess_shogun_ue.json','addons/paragon_materials/shaders/paragon_hair_common.gdshaderinc','addons/paragon_materials/shaders/paragon_hair_fringe.gdshader')
foreach($sh in @('layered_pbr','skin','eye','eyelash','hair')) { $files += "addons/paragon_materials/shaders/paragon_${sh}.gdshader" }
foreach($item in @('avatar.gd','full_body.gd','hair.gd','ezcloth_hair.gd','nutty.gd','hair_bangs.gdshader','hair_core.gdshader','hair_wisp.gdshader','eyelash.gdshader')) { $files += "demo/web_debug/nm/$item" }
$files += @('scripts/chest_debug.gd','scripts/part_contacts.gd','scripts/hand_shapes.gd')
if (-not $Experiment) {
    python "$sample/tools/build_chest38.py"
    if ($LASTEXITCODE) { throw 'Eve panel binding failed' }
    $files += @('local/chest38.json','demo/chest38_lab.tscn','demo/chest38_lab.gd','demo/chest38_rig.gd','demo/chest38_solver.gd','demo/chest38_surface.gdshader')
}
node "$sample/tools/extract_cutting_idle.mjs"
if ($LASTEXITCODE -ne 0) {throw 'Idle extraction failed'}

# 네이티브 EzCloth(WASM/DLL) 애드온을 단일 소스로 스테이징한다.
$addonSrc = Join-Path $msRoot 'addons\motion_studio_ezcloth'
$addonDst = Join-Path $stage 'addons\motion_studio_ezcloth'
foreach($sub in @('runtime','bin')) { New-Item -ItemType Directory -Force -Path (Join-Path $addonDst $sub) | Out-Null }
foreach($rt in @('binding.gd','chain.gd','cloth_lod.gd','cloth.gd','profile.gd')) {
    Copy-Item -LiteralPath (Join-Path $addonSrc "runtime\$rt") -Destination (Join-Path $addonDst "runtime\$rt") -Force
}
foreach($bf in @('ezcloth.wasm','ezcloth_sheet.wasm','ezcloth.dll','ezcloth_sheet.dll','ezcloth.gdextension','ezcloth_sheet.gdextension')) {
    $srcBin = Join-Path $addonSrc "bin\$bf"
    if (-not (Test-Path -LiteralPath $srcBin)) { throw "Missing EzCloth binary/ext: $srcBin" }
    Copy-Item -LiteralPath $srcBin -Destination (Join-Path $addonDst "bin\$bf") -Force
}

$files += @(Get-ChildItem -LiteralPath (Join-Path $sample 'scripts/ezcloth_profiles') -File -Filter '*.gd' | ForEach-Object { "scripts/ezcloth_profiles/$($_.Name)" })
foreach($item in $files){
    $dest=Join-Path $stage $item
    New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $sample $item) -Destination $dest -Force
}
# Stage every shared deformation shader include as a regular project file so the
# Web export and its PCK contain the current editor addon sources.
$deformShaders = Join-Path $msRoot '..\rendering\addons\playforge_material_deform\shaders'
if (-not (Test-Path -LiteralPath $deformShaders -PathType Container)) { throw "Missing deformation shader directory: $deformShaders" }
$deformIncludes = @(Get-ChildItem -LiteralPath $deformShaders -Filter '*.gdshaderinc' -File)
if ($deformIncludes.Count -eq 0) { throw "No deformation shader includes found in $deformShaders" }
$deformStage = Join-Path $stage 'addons\playforge_material_deform\shaders'
New-Item -ItemType Directory -Force -Path $deformStage | Out-Null
foreach($include in $deformIncludes) {
    Copy-Item -LiteralPath $include.FullName -Destination (Join-Path $deformStage $include.Name) -Force
}
$deformRuntime = Join-Path (Split-Path $deformShaders) 'runtime'
$runtimeStage = Join-Path (Split-Path $deformStage) 'runtime'
New-Item -ItemType Directory -Force -Path $runtimeStage | Out-Null
Copy-Item -Path "$deformRuntime/*.gd" -Destination $runtimeStage -Force
if ($Experiment) {
    node "$sample/tools/strip_dev_only.mjs" "$sample/demo/cutting_mobile/main.gd" "$stage/demo/cutting_mobile/main.gd"
    if ($LASTEXITCODE -ne 0) { throw 'Failed to strip developer commands' }
    node "$sample/tools/strip_dev_only.mjs" "$sample/scripts/suit_tear.gdshader" "$stage/scripts/suit_tear.gdshader"
    if ($LASTEXITCODE -ne 0) { throw 'Failed to strip heatmap shader' }
}
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText("$stage\project.godot", @"
config_version=5
[application]
config/name="EzCloth Mobile"
run/main_scene="res://demo/cutting_mobile/main.tscn"
config/features=PackedStringArray("4.7","GL Compatibility")
[display]
window/size/viewport_width=450
window/size/viewport_height=720
window/handheld/orientation=6
[input_devices]
pointing/emulate_mouse_from_touch=false
[rendering]
renderer/rendering_method="gl_compatibility"
environment/defaults/default_clear_color=Color(0.04, 0.06, 0.10, 1)
"@, $utf8NoBom)
[System.IO.File]::WriteAllText("$stage\export_presets.cfg", @"
[preset.0]
name="Web"
platform="Web"
runnable=true
export_filter="all_resources"
include_filter="*.gdshader,*.gdshaderinc,*.json"
exclude_filter=""
export_path=""
script_export_mode=0
[preset.0.options]
variant/extensions_support=true
variant/thread_support=false
vram_texture_compression/for_desktop=true
vram_texture_compression/for_mobile=false
html/export_icon=false
html/canvas_resize_policy=2
html/focus_canvas_on_start=false
progressive_web_app/enabled=false
"@, $utf8NoBom)

# GDExtension 인식 및 리소스 임포트를 위해 Export 전 1회 import 실행.
$imp=Start-Process -FilePath $Engine -WorkingDirectory $stage -ArgumentList "--headless --path . --editor --import --quit" -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput "$logs/import.log" -RedirectStandardError "$logs/import.err"
if ($imp.ExitCode -ne 0) { Get-Content "$logs/import.err" -Head 25; throw 'Godot import failed' }

$proc=Start-Process -FilePath $Engine -WorkingDirectory $stage -ArgumentList "--headless --path . --export-release Web `"$out\engine\index.html`"" -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput "$logs/export.log" -RedirectStandardError "$logs/export.err"
if ($proc.ExitCode -ne 0 -or (Select-String -Path "$logs/export.err" -Pattern 'ERROR:')) { Get-Content "$logs/export.err" -Head 25; throw 'Godot export failed' }

foreach($req in @('index.html','index.js','index.pck','index.wasm','index.side.wasm','ezcloth.wasm','ezcloth_sheet.wasm')) {
    $rp = Join-Path "$out\engine" $req
    if (-not (Test-Path -LiteralPath $rp) -or (Get-Item -LiteralPath $rp).Length -le 0) {
        throw "Missing Web export artifact: $rp"
    }
}

# 쇼군 단일 PCK 패킹(Cloud Run .bin 미지원 회피).
if ($ShogunPack) {
    if ((Get-Item -LiteralPath $ShogunPack).Length -le 0) { throw 'Empty Shogun pack' }
    Copy-Item -LiteralPath $ShogunPack -Destination "$out/assets/shogun.pck" -Force
} else {
    $pckProc=Start-Process -FilePath $Engine -WorkingDirectory $sample -ArgumentList "--headless --path . -s res://tools/pack_shogun_pck.gd -- `"$out\assets\shogun.pck`"" -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput "$logs/pack_shogun.log" -RedirectStandardError "$logs/pack_shogun.err"
    if ($pckProc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath "$out\assets\shogun.pck") -or (Get-Item -LiteralPath "$out\assets\shogun.pck").Length -le 0) {
        Get-Content "$logs/pack_shogun.err" -Head 25
        throw 'Shogun PCK packing failed'
    }
    Get-Content "$logs/pack_shogun.log" -Tail 5
}

Copy-Item -LiteralPath "$sample/demo/cutting_mobile/index.html" -Destination $out -Force
# 기술 설명 버튼과 연결되는 발표자료 HTML/썸네일 자산을 웹 출력 폴더에 함께 복사한다.
$docsDst = Join-Path $out 'docs'
if (Test-Path -LiteralPath $docsDst) { Remove-Item -LiteralPath $docsDst -Recurse -Force }
Copy-Item -LiteralPath "$sample/demo/cutting_mobile/docs" -Destination $docsDst -Recurse -Force
Copy-Item -LiteralPath "$sample/demo/cutting_mobile/bridge.js" -Destination "$out/engine" -Force
$web=Get-Content "$out/engine/index.html" -Raw
if (-not $web.Contains('src="bridge.js"')) {
    $web=$web.Replace('</head>','<script src="bridge.js"></script></head>')
    $web |Set-Content -Encoding utf8 "$out/engine/index.html"
}
Get-ChildItem "$out/engine" |Select-Object Name,Length
Get-Item "$out/assets/shogun.pck" |Select-Object Name,Length

if ($Experiment) {
    foreach ($model in 'eve.glb','tachy.glb') {
        if (Test-Path "$editorRoot/assets/$model") {
            Copy-Item -LiteralPath "$editorRoot/assets/$model" -Destination "$out/assets/$model" -Force
        }
    }
    if (!(Test-Path "$out/assets/eve.glb") -or !(Test-Path "$out/assets/tachy.glb")) {
        node "$sample/tools/cutting_assets.mjs" "$out/assets"
        if ($LASTEXITCODE -ne 0) { throw 'Missing character assets for experiment' }
    }
}

# Cached optimized models may predate the fringe skin bake.
if (Test-Path "$out/assets/eve.glb") {
    python "$sample/tools/bake_eve_fringe.py" "$out/assets/eve.glb" "$out/assets/eve.glb"
    if ($LASTEXITCODE) { throw 'Eve fringe skin bake failed' }
}

node "$sample/tools/build_cutting_cache.mjs" $out
if ($LASTEXITCODE -ne 0) { throw 'Failed to version mobile cache' }

if ($Experiment) {
    if (-not $Profile) { $Profile = Join-Path $sample 'local/cutting-profile.json' }
    node "$sample/tools/freeze_cutting.mjs" $out $Profile $releaseDir
    if ($LASTEXITCODE -ne 0) { throw 'Could not freeze saved cutting settings' }
}

if ($Publish) {
    & "$PSScriptRoot/publish_cutting_web.ps1" -Stage $out -Profile $Profile
}
