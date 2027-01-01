# Builds the dual GitHub Pages deployment bundle into build/pages/:
#   - /flutter_slug/         -> apps/maltese_reader (253-page GPU book reader)
#   - /flutter_slug/studio/  -> apps/gallery_bench  (4-tab GPU typography studio)
param(
  [string]$OutDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build\pages')
)

$ErrorActionPreference = 'Stop'
$RootDir = Split-Path -Parent $PSScriptRoot

if (Test-Path $OutDir) {
  Remove-Item -Recurse -Force $OutDir
}
New-Item -ItemType Directory -Force -Path (Join-Path $OutDir 'studio') | Out-Null

Write-Host 'Building apps/maltese_reader for /flutter_slug/ ...'
Push-Location (Join-Path $RootDir 'apps\maltese_reader')
flutter build web --wasm --release --base-href '/flutter_slug/'
$readerExit = $LASTEXITCODE
Pop-Location
if ($readerExit -ne 0) { exit $readerExit }
Copy-Item -Recurse -Force (Join-Path $RootDir 'apps\maltese_reader\build\web\*') $OutDir

Write-Host 'Building apps/gallery_bench for /flutter_slug/studio/ ...'
Push-Location (Join-Path $RootDir 'apps\gallery_bench')
flutter build web --wasm --release --base-href '/flutter_slug/studio/'
$studioExit = $LASTEXITCODE
Pop-Location
if ($studioExit -ne 0) { exit $studioExit }
Copy-Item -Recurse -Force (Join-Path $RootDir 'apps\gallery_bench\build\web\*') (Join-Path $OutDir 'studio')

New-Item -ItemType File -Force -Path (Join-Path $OutDir '.nojekyll') | Out-Null
Write-Host "Dual GitHub Pages bundle ready at $OutDir"
