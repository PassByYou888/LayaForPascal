#Requires -Version 7.0
<#
.SYNOPSIS
    Environment check for the laya.cpp native build (CPU and CUDA lanes).

.DESCRIPTION
    Reports what the build scripts will find, and what is missing, without
    changing anything. Exit code 0 means the CPU lane can be configured; the
    CUDA lane additionally needs a toolkit with nvcc.

.EXAMPLE
    pwsh -File check_env.ps1
    pwsh -File check_env.ps1 -VcpkgRoot C:\vcpkg
#>
[CmdletBinding()]
param(
    [string]$VcpkgRoot,
    [string]$CudaPath = 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA'
)

$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
try { [Console]::OutputEncoding = $utf8 } catch { }

function Line([string]$name, [string]$value, [bool]$ok) {
    $mark = if ($ok) { 'OK  ' } else { 'MISS' }
    Write-Host ("[{0}] {1,-22} {2}" -f $mark, $name, $value)
}

Write-Host '== laya.cpp build environment ==' -ForegroundColor Cyan

# --- compiler / generator --------------------------------------------------
$vs = Get-ChildItem 'C:\Program Files\Microsoft Visual Studio\2022' -Directory -ErrorAction SilentlyContinue |
      Select-Object -First 1
Line 'Visual Studio 2022' ($(if ($vs) { $vs.FullName } else { 'not found' })) ([bool]$vs)

$cmake = Get-Command cmake.exe -ErrorAction SilentlyContinue
Line 'CMake' ($(if ($cmake) { (& cmake --version | Select-Object -First 1) } else { 'not found' })) ([bool]$cmake)

$ninja = Get-Command ninja.exe -ErrorAction SilentlyContinue
Line 'Ninja (optional)' ($(if ($ninja) { $ninja.Source } else { 'not found - VS generator is used' })) $true

# --- host dependencies (ICU + nlohmann-json come from vcpkg) ---------------
$vcpkgCandidates = @(
    $VcpkgRoot, $env:VCPKG_ROOT,
    'C:\vcpkg', 'C:\dev\vcpkg', 'C:\src\vcpkg',
    (Join-Path $env:USERPROFILE 'vcpkg')
) | Where-Object { $_ }
$foundVcpkg = $null
foreach ($c in $vcpkgCandidates) {
    if (Test-Path (Join-Path $c 'scripts\buildsystems\vcpkg.cmake')) { $foundVcpkg = (Resolve-Path $c).Path; break }
}
Line 'vcpkg' ($(if ($foundVcpkg) { $foundVcpkg } else { 'not found - build_cpu.ps1 can bootstrap it' })) ([bool]$foundVcpkg)

if ($foundVcpkg) {
    $installed = Join-Path $foundVcpkg 'installed\x64-windows\share'
    $icu = Test-Path (Join-Path $installed 'icu')
    $json = Test-Path (Join-Path $installed 'nlohmann_json')
    Line 'vcpkg icu' ($(if ($icu) { 'installed' } else { 'vcpkg install icu' })) $icu
    Line 'vcpkg nlohmann-json' ($(if ($json) { 'installed' } else { 'not needed - LF/nlohmann is bundled' })) $true
}

# Prebuilt ICU (unicode-org release archive) is the no-vcpkg route.
$icuRoots = @('C:\icu', (Join-Path $env:USERPROFILE 'icu'), 'U:\icu')
$foundIcu = $icuRoots | Where-Object { Test-Path (Join-Path $_ 'include\unicode\utypes.h') } | Select-Object -First 1
Line 'prebuilt ICU' ($(if ($foundIcu) { $foundIcu } else { 'not found - fetch_icu.ps1 downloads it' })) ([bool]$foundIcu)

# --- CUDA ------------------------------------------------------------------
$cudaDirs = Get-ChildItem $CudaPath -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
$nvcc = $null
if ($cudaDirs) { $nvcc = Join-Path $cudaDirs[0].FullName 'bin\nvcc.exe' }
Line 'CUDA toolkit' ($(if ($nvcc -and (Test-Path $nvcc)) { $nvcc } else { 'not found - CPU lane only' })) ([bool]($nvcc -and (Test-Path $nvcc)))
$gpuName = 'not available'
if (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue) {
    try {
        $gpuName = (& nvidia-smi --query-gpu=name --format=csv,noheader 2>$null | Select-Object -First 1)
    } catch { }
}
Line 'GPU (nvidia-smi)' $gpuName ([bool]($gpuName -ne 'not available'))

# --- model checkpoints -----------------------------------------------------
$models = Join-Path $PSScriptRoot 'models\laya'
foreach ($variant in @('english', 'multilingual', 'typed-decisions')) {
    $dir = if ($variant -eq 'english') { $models } else { Join-Path $models $variant }
    $ok = Test-Path (Join-Path $dir 'model.safetensors')
    Line "checkpoint $variant" ($(if ($ok) { $dir } else { 'missing model.safetensors' })) $ok
}

Write-Host ''
if ($cmake -and $vs -and $foundIcu) {
    Write-Host "CPU lane: ready (pwsh -File build_cpu.ps1 -IcuRoot $foundIcu)" -ForegroundColor Green
} elseif ($cmake -and $vs -and $foundVcpkg) {
    Write-Host "CPU lane: ready (pwsh -File build_cpu.ps1 -VcpkgRoot $foundVcpkg)" -ForegroundColor Green
} else {
    Write-Host 'CPU lane: needs ICU - run fetch_icu.ps1 + build_cpu.ps1 -IcuRoot C:\icu, or -BootstrapVcpkg' -ForegroundColor Yellow
}
if ($nvcc -and (Test-Path $nvcc)) {
    Write-Host 'CUDA lane: ready (pwsh -File build_cuda.ps1 -CudaArch 120)' -ForegroundColor Green
} else {
    Write-Host 'CUDA lane: CUDA toolkit not found - CPU lane only on this machine' -ForegroundColor Yellow
}
