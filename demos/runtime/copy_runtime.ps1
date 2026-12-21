# Copy the LingoFuse runtime DLLs next to compiled Laya demos.
# Usage (from the repository root):
#   pwsh -File demos/runtime/copy_runtime.ps1
#   pwsh -File demos/runtime/copy_runtime.ps1 -Target D:\some\Binary
param(
    [string]$Target = ""
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent (Split-Path -Parent $here)
$dlls = @("LingoFuse64.dll", "z_ipc_64.dll", "mimalloc64.dll", "mimalloc-redirect.dll")
if ($Target) {
    $targets = @($Target)
} else {
    $targets = @((Join-Path $repo "demos\lazarus\Binary"), (Join-Path $repo "demos\delphi\Binary"))
}
foreach ($t in $targets) {
    if (-not (Test-Path $t)) { New-Item -ItemType Directory -Path $t -Force | Out-Null }
    foreach ($d in $dlls) {
        Copy-Item (Join-Path $here $d) (Join-Path $t $d) -Force
    }
    Write-Host "[runtime] copied LingoFuse DLLs to $t"
}
