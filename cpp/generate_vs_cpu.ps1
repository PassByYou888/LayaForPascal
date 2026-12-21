#Requires -Version 7.0
<#
.SYNOPSIS
    Generate a Visual Studio 2022 solution for the CPU lane (no build).

.DESCRIPTION
    IDE workflow counterpart of build_cpu.ps1: configures build-vs-cpu with the
    "Visual Studio 17 2022" generator and says where the .sln is. Open it, or
    build from the command line with:
        cmake --build build-vs-cpu --config Release --target laya-lf-service
#>
[CmdletBinding()]
param(
    [string]$BuildDir = 'build-vs-cpu',
    [string]$VcpkgRoot,
    [string]$Triplet = 'x64-windows',
    [switch]$BootstrapVcpkg
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

function Find-Vcpkg([string[]]$Candidates) {
    foreach ($c in $Candidates) {
        if (-not $c) { continue }
        if (Test-Path (Join-Path $c 'scripts\buildsystems\vcpkg.cmake')) { return (Resolve-Path $c).Path }
    }
    return $null
}

function Resolve-Git {
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in @('C:\Program Files\Git\cmd\git.exe', (Join-Path $env:LOCALAPPDATA 'Programs\Git\cmd\git.exe'))) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

$vcpkg = Find-Vcpkg @($VcpkgRoot, $env:VCPKG_ROOT, 'C:\vcpkg', 'C:\dev\vcpkg', (Join-Path $env:USERPROFILE 'vcpkg'))
if (-not $vcpkg -and $BootstrapVcpkg) {
    $vcpkg = 'C:\vcpkg'
    if (-not (Test-Path (Join-Path $vcpkg 'vcpkg.exe'))) {
        $git = Resolve-Git
        if (-not $git) { Write-Host '[FAIL] git.exe not found' -ForegroundColor Red; exit 1 }
        & $git clone --depth 1 https://github.com/microsoft/vcpkg.git $vcpkg
        & (Join-Path $vcpkg 'bootstrap-vcpkg.bat') -disableMetrics
    }
    & (Join-Path $vcpkg 'vcpkg.exe') install "nlohmann-json:$Triplet" "icu:$Triplet" --triplet $Triplet
}
if (-not $vcpkg) { Write-Host '[FAIL] vcpkg not found; use -BootstrapVcpkg or -VcpkgRoot' -ForegroundColor Red; exit 1 }

$buildPath = Join-Path $root $BuildDir
& cmake -S $root -B $buildPath -G 'Visual Studio 17 2022' -A x64 `
    "-DCMAKE_TOOLCHAIN_FILE=$(Join-Path $vcpkg 'scripts\buildsystems\vcpkg.cmake')" `
    "-DVCPKG_TARGET_TRIPLET=$Triplet" `
    '-DLAYA_CUDA=OFF' '-DLAYA_VULKAN=OFF'
if ($LASTEXITCODE -ne 0) { exit 1 }

$sln = Join-Path $buildPath 'laya.sln'
Write-Host ''
Write-Host "[ OK ] solution: $sln" -ForegroundColor Green
Write-Host '       open it, or: cmake --build build-vs-cpu --config Release --target laya-lf-service'
