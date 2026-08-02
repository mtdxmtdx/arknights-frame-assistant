$ErrorActionPreference = 'Stop'

$prototypeRoot = $PSScriptRoot
$workspaceRoot = (Resolve-Path -LiteralPath (Join-Path $prototypeRoot '..\..\..\..\..')).Path
$compiler = Join-Path $workspaceRoot '.tooling\Ahk2Exe\Ahk2Exe.exe'
$base = Join-Path $workspaceRoot '.tooling\AutoHotkey-v2\AutoHotkey64.exe'
$source = Join-Path $prototypeRoot 'level_guard_window_simulator.ahk'
$output = Join-Path $prototypeRoot 'Arknights.exe'

if (!(Test-Path -LiteralPath $compiler)) {
    throw "Ahk2Exe not found: $compiler"
}
if (!(Test-Path -LiteralPath $base)) {
    throw "AutoHotkey v2 base not found: $base"
}

$existing = Get-Process -Name 'Arknights' -ErrorAction SilentlyContinue
if ($null -ne $existing) {
    throw 'Arknights.exe is already running. Close the real game or previous simulator first.'
}

& $compiler /in $source /out $output /base $base /silent verbose
if (!(Test-Path -LiteralPath $output)) {
    throw 'Simulator build failed: Arknights.exe was not created.'
}

Start-Process -FilePath $output
