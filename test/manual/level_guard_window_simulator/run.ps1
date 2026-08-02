$ErrorActionPreference = 'Stop'

$toolRoot = $PSScriptRoot
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $toolRoot '..\..\..')).Path
$repoParent = Split-Path -Parent $repoRoot
$repoGrandParent = Split-Path -Parent $repoParent
$searchRoots = @($repoRoot, $repoParent, $repoGrandParent) | Select-Object -Unique

$compilerCandidates = foreach ($root in $searchRoots) {
    Join-Path $root '.tooling\Ahk2Exe\Ahk2Exe.exe'
    Join-Path $root '_build-tools\AutoHotkey_2.0.26\ahk2exe\Ahk2Exe.exe'
}
$baseCandidates = foreach ($root in $searchRoots) {
    Join-Path $root '.tooling\AutoHotkey-v2\AutoHotkey64.exe'
    Join-Path $root '_build-tools\AutoHotkey_2.0.26\portable\AutoHotkey64.exe'
}

$compiler = $compilerCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
$base = $baseCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if ([string]::IsNullOrWhiteSpace($compiler)) {
    throw 'Ahk2Exe not found. Install AutoHotkey v2 or place the workspace tools in .tooling/_build-tools.'
}
if ([string]::IsNullOrWhiteSpace($base)) {
    throw 'AutoHotkey64.exe not found. Install AutoHotkey v2 or place the workspace tools in .tooling/_build-tools.'
}

$source = Join-Path $toolRoot 'level_guard_window_simulator.ahk'
$output = Join-Path $toolRoot 'Arknights.exe'
$temporaryOutput = Join-Path $toolRoot 'Arknights.build.exe'

$existing = @(Get-Process -Name 'Arknights' -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0) {
    throw 'Arknights.exe is already running. Close the real game or previous simulator first.'
}

if (Test-Path -LiteralPath $temporaryOutput) {
    Remove-Item -LiteralPath $temporaryOutput -Force -ErrorAction Stop
}

& $compiler /in $source /out $temporaryOutput /base $base /silent verbose
if (!(Test-Path -LiteralPath $temporaryOutput)) {
    throw 'Simulator build failed: Arknights.build.exe was not created.'
}

Move-Item -LiteralPath $temporaryOutput -Destination $output -Force -ErrorAction Stop
Start-Process -FilePath $output
