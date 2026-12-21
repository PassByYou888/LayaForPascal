#Requires -Version 7.0
<#
.SYNOPSIS
    Remove laya.cpp build trees created by the build scripts.

.DESCRIPTION
    Deletes build-cpu, build-cuda, build-vs-* and their CMake caches. The model
    checkpoints, sources and binaries copied elsewhere are never touched.
    Requires -Force: deleting a build tree is otherwise an interactive prompt.

.EXAMPLE
    pwsh -File clean.ps1 -Force
    pwsh -File clean.ps1 -Force -Keep build-cpu
#>
[CmdletBinding()]
param(
    [switch]$Force,
    [string[]]$Keep = @(),
    [string[]]$Extra = @()
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$targets = @('build-cpu', 'build-cuda', 'build-vs-cpu', 'build-vs-cuda', 'build', 'out') + $Extra

if (-not $Force) {
    Write-Host 'clean.ps1 removes build trees; pass -Force to confirm.' -ForegroundColor Yellow
    exit 2
}

foreach ($name in $targets) {
    if ($Keep -contains $name) { Write-Host "[skip] $name (kept)" -ForegroundColor Gray; continue }
    $path = Join-Path $root $name
    if (Test-Path $path) {
        Remove-Item $path -Recurse -Force
        Write-Host "[ ok ] removed $name" -ForegroundColor Green
    } else {
        Write-Host "[ -- ] $name not present" -ForegroundColor Gray
    }
}
