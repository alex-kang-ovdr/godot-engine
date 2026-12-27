param([Parameter(Mandatory)][string]$Stage,
      [string]$Profile = "$PSScriptRoot/../local/cutting-profile.json",
      [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$bucket = 'gs://playhub-dev-deploy-2611/experiments/ezcloth-cutting'
# Always freeze into an empty directory. Never upload the editable web root.
$release = Join-Path ([IO.Path]::GetTempPath()) ("cutting-" + [guid]::NewGuid())
node "$PSScriptRoot/freeze_cutting.mjs" $Stage $Profile $release
if ($LASTEXITCODE) { throw 'Release gate failed' }
node "$PSScriptRoot/build_cutting_cache.mjs" $release
if ($LASTEXITCODE) { throw 'Cache manifest failed' }
if ($CheckOnly) { return }
foreach ($dir in 'engine','assets','docs') {
    gcloud storage rsync "$release/$dir" "$bucket/$dir" --recursive --checksums-only --cache-control=no-cache
    if ($LASTEXITCODE) { throw "Upload failed for $dir" }
}
gcloud storage cp "$release/index.html" "$bucket/index.html" --cache-control=no-cache
if ($LASTEXITCODE) { throw 'Entry page upload failed' }
