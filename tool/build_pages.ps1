# Builds the GitHub Pages deployment bundle into build/pages/:
#   - /flutter_slug/                     -> apps/maltese_reader (253-page GPU book reader)
#   - /flutter_slug/studio/              -> apps/gallery_bench  (4-tab GPU typography studio)
#   - /flutter_slug/visor/               -> examples/visor_hud  (curved visor HUD + core_bus)
#   - /flutter_slug/cards/               -> examples/card_hand  (255-layer stenciled card hand)
#   - /flutter_slug/codelab/             -> examples/codelab_steps (4-step interactive codelab)
#   - /flutter_slug/codelab_steps.tar.gz -> clean DartPad ?url= archive (pubspec + lib only)
param(
  [string]$OutDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build\pages')
)

$ErrorActionPreference = 'Stop'
$RootDir = Split-Path -Parent $PSScriptRoot

if (Test-Path $OutDir) {
  Remove-Item -Recurse -Force $OutDir
}
foreach ($sub in @('studio', 'visor', 'cards', 'codelab')) {
  New-Item -ItemType Directory -Force -Path (Join-Path $OutDir $sub) | Out-Null
}

function Build-WebTarget {
  param(
    [string]$RelativeDir,
    [string]$BaseHref,
    [string]$DestDir
  )
  Write-Host "Building $RelativeDir for $BaseHref ..."
  Push-Location (Join-Path $RootDir $RelativeDir)
  try {
    flutter build web --wasm --release --base-href $BaseHref
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } finally {
    Pop-Location
  }
  Copy-Item -Recurse -Force (Join-Path $RootDir "$RelativeDir\build\web\*") $DestDir
}

Build-WebTarget -RelativeDir 'apps\maltese_reader' -BaseHref '/flutter_slug/' -DestDir $OutDir
Build-WebTarget -RelativeDir 'apps\gallery_bench' -BaseHref '/flutter_slug/studio/' -DestDir (Join-Path $OutDir 'studio')
Build-WebTarget -RelativeDir 'examples\visor_hud' -BaseHref '/flutter_slug/visor/' -DestDir (Join-Path $OutDir 'visor')
Build-WebTarget -RelativeDir 'examples\card_hand' -BaseHref '/flutter_slug/cards/' -DestDir (Join-Path $OutDir 'cards')

$CodelabDir = Join-Path $RootDir 'examples\codelab_steps'
$OverridePath = Join-Path $CodelabDir 'pubspec_overrides.yaml'
$LockPath = Join-Path $CodelabDir 'pubspec.lock'
$OverrideContent = @"
dependency_overrides:
  flutter_slug:
    path: ../../packages/flutter_slug
  slug_font:
    path: ../../packages/slug_font
"@
try {
  [System.IO.File]::WriteAllText($OverridePath, ($OverrideContent -replace "`r`n", "`n"))
  Push-Location $CodelabDir
  try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } finally {
    Pop-Location
  }
  Build-WebTarget -RelativeDir 'examples\codelab_steps' -BaseHref '/flutter_slug/codelab/' -DestDir (Join-Path $OutDir 'codelab')
} finally {
  Remove-Item -Force -ErrorAction SilentlyContinue $OverridePath, $LockPath
}

Write-Host 'Packing codelab_steps.tar.gz for DartPad (?url=) ...'
$TarPath = Join-Path $OutDir 'codelab_steps.tar.gz'
tar -czf $TarPath -C $CodelabDir pubspec.yaml analysis_options.yaml README.md lib
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

New-Item -ItemType File -Force -Path (Join-Path $OutDir '.nojekyll') | Out-Null
Write-Host "GitHub Pages bundle ready at $OutDir"
