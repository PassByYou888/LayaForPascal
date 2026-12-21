#Requires -Version 7.0
<#
.SYNOPSIS
    Generate a Visual Studio 2022 solution for the CUDA lane (no build).

.DESCRIPTION
    IDE workflow counterpart of build_cuda.ps1. Needs nvcc, like the build.
    The architecture must be explicit; see build_cuda.ps1 for the common values.

.EXAMPLE
    pwsh -File generate_vs_cuda.ps1 -CudaArch 89
#>
[CmdletBinding()]
param(
    [string]$BuildDir = 'build-vs-cuda',
    [string]$VcpkgRoot,
    [string]$Triplet = 'x64-windows',
    [Parameter(Mandatory = $true)][string]$CudaArch,
    [string]$CudaPath = 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA',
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

$cudaDir = if (Test-Path $CudaPath) { Get-ChildItem $CudaPath -Directory | Sort-Object Name -Descending | Select-Object -First 1 } else { $null }
if (-not $cudaDir -or -not (Test-Path (Join-Path $cudaDir.FullName 'bin\nvcc.exe'))) {
    Write-Host "[FAIL] nvcc not found under $CudaPath" -ForegroundColor Red; exit 1
}
$env:CUDAToolkit_ROOT = $cudaDir.FullName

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
    '-DLAYA_CUDA=ON' '-DLAYA_VULKAN=OFF' `
    "-DCMAKE_CUDA_ARCHITECTURES=$CudaArch"
if ($LASTEXITCODE -ne 0) { exit 1 }

Write-Host ''
Write-Host "[ OK ] solution: $(Join-Path $buildPath 'laya.sln')" -ForegroundColor Green
Write-Host "       CUDA architecture $CudaArch; build laya-lf-service in Release"
