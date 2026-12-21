# build_static.ps1 - build laya-lf-service as a single self-contained executable.
#
# The result links ggml, laya and ICU statically (/MT) and carries the ICU data
# blob inside its resource section, so the deployment directory needs nothing
# but the LingoFuse runtime DLLs. See BUILD_LF.md section 13.
#
# Portability contract
#   Every path below is resolved against this script's own folder, so the whole
#   laya.cpp tree can be copied to another drive or machine and rebuilt with the
#   same command line. Nothing is written outside the tree unless -DeployDir is
#   given explicitly.
#
# Prerequisites
#   * Visual Studio 2022 (x64, C++ workload) - located through vswhere, not a
#     hardcoded install path
#   * CMake >= 3.24 on PATH
#   * a *static* ICU root: include\unicode\*.h and lib64\{icuuc,icuin,icudt}.lib
#   * the ICU common data file (icudt77l.dat)
#
# ICU discovery order (first hit wins)
#   1. -IcuRoot
#   2. $env:ICU_ROOT
#   3. <script>\icu\static , <script>\icu , <script>\..\icu\static , <script>\..\icu
#   4. the two folders the previous builds on this fleet used
# Use fetch_icu.ps1 to download the unicode-org archive when nothing is found.
#
# Usage
#   pwsh -File build_static.ps1
#   pwsh -File build_static.ps1 -IcuRoot ..\icu\static -DeployDir ..\deploy
#   pwsh -File build_static.ps1 -Clean -CpuIsa avx512 -WithCli
#   pwsh -File build_static.ps1 -Cuda -CudaArch 86       # same contract, CUDA backend
#
# Two backends, one contract: -Cuda only switches the ggml backend on; the
# output is still a single laya-lf-service.exe that talks the same nine
# laya.* APIs on the same endpoint, so demos never know which one they got.

[CmdletBinding()]
param(
    [string]$IcuRoot   = '',
    [string]$IcuData   = '',
    [string]$BuildDir  = '',
    [string]$DeployDir = '',
    [ValidateSet('avx2','avx512')][string]$CpuIsa = 'avx2',
    [string]$OpenBlas  = '',
    [string]$Generator = '',
    [switch]$Lto,
    [switch]$WithCli,
    [switch]$Cuda,
    # Semicolon-separated CMake architecture list. The default is a fat binary
    # (Maxwell through Ada plus compute_52 PTX) so one executable runs on any
    # card in the fleet; pass e.g. 86 to build for a single fixed GPU.
    [string]$CudaArch  = '52;60;61;75;86;89;52-virtual',
    [string]$CudaPath  = '',
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$source = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($source)) { $source = Split-Path -Parent $MyInvocation.MyCommand.Path }

# Resolve a possibly relative path against this script's folder. Absolute input
# is honoured as-is, which keeps explicit -IcuRoot C:\... invocations working.
function Resolve-Against-Script([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return [System.IO.Path]::GetFullPath((Join-Path $source $Path))
}

function Find-Icu-Root([string]$Explicit) {
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) { return (Resolve-Against-Script $Explicit) }
    $candidates = @()
    if ($env:ICU_ROOT) { $candidates += $env:ICU_ROOT }
    $candidates += @(
        (Join-Path $source 'icu\static'),
        (Join-Path $source 'icu'),
        (Join-Path $source '..\icu\static'),
        (Join-Path $source '..\icu'),
        'C:\build\icu\static',
        'C:\icu'
    )
    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c 'include\unicode\utypes.h')) { return (Resolve-Path $c).Path }
    }
    return ''
}

function Find-Icu-Data([string]$Explicit, [string]$Root) {
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) { return (Resolve-Against-Script $Explicit) }
    if ($Root) {
        foreach ($name in @('icudt77l.dat','icudt76l.dat','icudt75l.dat')) {
            $p = Join-Path $Root $name
            if (Test-Path $p) { return $p }
        }
        $any = Get-ChildItem -Path $Root -Filter 'icudt*l.dat' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($any) { return $any.FullName }
    }
    return ''
}

$cmakeCmd = Get-Command cmake -ErrorAction SilentlyContinue
if (-not $cmakeCmd) { throw 'cmake not found on PATH (CMake >= 3.24 required)' }
$cmake = $cmakeCmd.Source

# Visual Studio: locate it instead of hardcoding an install folder. CMake's
# "Visual Studio 17 2022" generator uses the same installation, and MSBuild is
# never called directly - CMake drives it - so no MSBuild lookup is needed.
$vsRoot = ''
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (Test-Path $vswhere) {
    $vsRoot = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath) 2>$null
}
if ([string]::IsNullOrWhiteSpace($Generator)) {
    if (-not [string]::IsNullOrWhiteSpace($vsRoot)) { $Generator = 'Visual Studio 17 2022' }
    elseif (Get-Command ninja.exe -ErrorAction SilentlyContinue) { $Generator = 'Ninja' }
    else { $Generator = 'Visual Studio 17 2022' }
}
$vsGenerator = $Generator -like 'Visual Studio*'

# CUDA toolkit: located the same way Visual Studio is, never by a hardcoded
# version. CUDAToolkit_ROOT is what find_package(CUDAToolkit) reads, and nvcc
# has to be on PATH for the CUDA language rules to be generated.
if ($Cuda) {
    if ([string]::IsNullOrWhiteSpace($CudaArch)) {
        throw 'build_static.ps1 -Cuda needs -CudaArch <sm list>: 52 Maxwell, 61 Pascal, 75 Turing, 86 Ampere, 89 Ada'
    }
    $cudaRoots = @()
    if (-not [string]::IsNullOrWhiteSpace($CudaPath)) { $cudaRoots += $CudaPath }
    elseif ($env:CUDA_PATH) { $cudaRoots += $env:CUDA_PATH }
    $cudaRoots += 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA'
    $cudaBin = ''
    foreach ($r in $cudaRoots) {
        $installed = Get-ChildItem $r -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path (Join-Path $_.FullName 'bin\nvcc.exe') } |
            Sort-Object Name -Descending
        if ($installed) {
            $env:CUDAToolkit_ROOT = $installed[0].FullName
            $cudaBin = Join-Path $installed[0].FullName 'bin'
            break
        }
    }
    if (-not $cudaBin) { throw 'no CUDA toolkit found (bin\nvcc.exe); install one or pass -CudaPath <root>' }
    $env:PATH = "$cudaBin;$env:PATH"
    # CUDA 13 dropped Maxwell/Pascal/Volta: nvcc refuses sm_52/sm_60/sm_61, so a
    # fat list would fail the whole configure. Drop what the toolkit cannot
    # emit and name every removal - a silently missing architecture is what
    # turns into "this card cannot use the GPU" months later.
    $nvccRelease = (& (Join-Path $cudaBin 'nvcc.exe') --version) |
        Select-String -Pattern 'release (\d+)\.' | Select-Object -First 1
    $cudaMajor = if ($nvccRelease) { [int]$nvccRelease.Matches[0].Groups[1].Value } else { 0 }
    if ($cudaMajor -ge 13) {
        $kept = @()
        foreach ($entry in ($CudaArch -split '[;,]')) {
            $name = $entry.Trim()
            if (-not $name) { continue }
            $number = $name -replace '-virtual$', ''
            if ($number -match '^\d+$' -and [int]$number -lt 75) {
                Write-Host "[build_static] cuda    : CUDA $cudaMajor cannot emit sm_$number; removing it" -ForegroundColor Yellow
                continue
            }
            $kept += $name
        }
        if (-not $kept) { throw 'the CUDA arch list is empty after trimming against CUDA 13' }
        $CudaArch = $kept -join ';'
    }
    Write-Host "[build_static] cuda     : $env:CUDAToolkit_ROOT  (arch $CudaArch)"
}

$IcuRoot = Find-Icu-Root $IcuRoot
if (-not $IcuRoot) {
    throw @'
static ICU root not found. build_static.ps1 needs include\unicode\*.h plus
lib64\icuuc.lib, icuin.lib and icudt.lib (static, not import libraries).

  pwsh -File fetch_icu.ps1                # download unicode-org ICU 77.1 (Win64)
  pwsh -File build_static.ps1 -IcuRoot .\icu\icu4c

Or point ICU_ROOT at an existing static ICU tree.
'@
}
if (-not (Test-Path (Join-Path $IcuRoot 'include\unicode\utypes.h'))) { throw "ICU headers missing under $IcuRoot" }
foreach ($lib in 'icuuc.lib','icuin.lib','icudt.lib') {
    $p = Join-Path $IcuRoot "lib64\$lib"
    if (-not (Test-Path $p)) { throw "static ICU library $lib missing under $IcuRoot\lib64" }
    # An import library is ~50 KB; a static ICU archive is tens of MB. A tiny
    # icuuc.lib means the /MT executable will still need icuuc77.dll at runtime.
    if ($lib -eq 'icuuc.lib' -and (Get-Item $p).Length -lt 1MB) {
        Write-Host "[build_static] WARNING: $p looks like an import library - the result will need icuuc77.dll/icuin77.dll at run time" -ForegroundColor Yellow
    }
}
$IcuData = Find-Icu-Data $IcuData $IcuRoot
if (-not $IcuData) { throw "ICU common data (.dat) not found under $IcuRoot; pass -IcuData <path to icudt77l.dat>" }

$BuildDir = Resolve-Against-Script $BuildDir
if ([string]::IsNullOrWhiteSpace($BuildDir)) {
    # One directory per backend: the top-level CMakeLists rewrites a ggml CUDA
    # source file, so a CPU cache must never be reused for a CUDA build.
    if ($Cuda) { $BuildDir = Join-Path $source 'build-static-cuda' }
    else { $BuildDir = Join-Path $source 'build-static' }
}
$DeployDir = Resolve-Against-Script $DeployDir
$OpenBlas = Resolve-Against-Script $OpenBlas

if ($Clean -and (Test-Path $BuildDir)) { Remove-Item $BuildDir -Recurse -Force }

# A copied tree can bring a build directory whose CMakeCache.txt still names the
# old source path; CMake refuses to reuse it. Same guard as build_cpu.ps1.
if (Test-Path (Join-Path $BuildDir 'CMakeCache.txt')) {
    $hit = Select-String -LiteralPath (Join-Path $BuildDir 'CMakeCache.txt') `
        -Pattern '^CMAKE_HOME_DIRECTORY:INTERNAL=(.+)$' | Select-Object -First 1
    if ($hit) {
        # CMake writes forward slashes into the cache; normalise before compare.
        $cached = $hit.Matches[0].Groups[1].Value.Trim().Replace('/', '\').TrimEnd('\')
        $current = $source.TrimEnd('\', '/').Replace('/', '\')
        if ($cached -ine $current) {
            Write-Host "[build_static] WARNING: stale cache from '$cached' -> removing $BuildDir" -ForegroundColor Yellow
            Remove-Item $BuildDir -Recurse -Force
        }
    }
}

Write-Host "[build_static] source   : $source"
Write-Host "[build_static] build    : $BuildDir"
Write-Host "[build_static] icu      : $IcuRoot"
Write-Host "[build_static] icu data : $IcuData"
Write-Host "[build_static] generator: $Generator"

# ggml's CMake defaults AVX2/SSE4.2/BMI2 on for non-native builds but leaves
# AVX-512 off. Mirror llama.cpp's -march=native on the Xeon fleet by asking for
# it explicitly; MSVC maps GGML_AVX512 to /arch:AVX512 (F/CD/BW/DQ/VL).
$cpuArgs = @('-DGGML_AVX=ON','-DGGML_AVX2=ON','-DGGML_BMI2=ON','-DGGML_SSE42=ON',"-DLAYA_CPU_ISA=$CpuIsa")
if ($CpuIsa -eq 'avx512') { $cpuArgs += '-DGGML_AVX512=ON' }
if ($Lto) { $cpuArgs += '-DGGML_LTO=ON' }

# Optional static OpenBLAS (C-only build) for the CPU linear layers.
if ($OpenBlas) {
    if (-not (Test-Path (Join-Path $OpenBlas 'include\cblas.h'))) { throw "cblas.h missing under $OpenBlas\include" }
    if (-not (Test-Path (Join-Path $OpenBlas 'lib\libopenblas.lib'))) { throw "libopenblas.lib missing under $OpenBlas\lib" }
    $cpuArgs += "-DLAYA_OPENBLAS_ROOT=$OpenBlas"
}

$genArgs = @('-G', $Generator)
if ($vsGenerator) { $genArgs += @('-A', 'x64') }

# Backend switch. A CUDA build stays single-file: cmake/Portable.cmake swaps
# CUDA::cudart for CUDA::cudart_static, so only cuBLAS stays a run-time DLL.
$cudaArgs = @('-DLAYA_CUDA=OFF')
if ($Cuda) { $cudaArgs = @('-DLAYA_CUDA=ON', "-DCMAKE_CUDA_ARCHITECTURES=$CudaArch") }

& $cmake -S $source -B $BuildDir @genArgs `
    -DLAYA_PORTABLE=ON -DBUILD_TESTING=OFF `
    -DICU_ROOT="$IcuRoot" -DLAYA_ICU_DATA_FILE="$IcuData" @cudaArgs @cpuArgs
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed ($LASTEXITCODE)" }

$targets = @('laya-lf-service')
if ($WithCli) { $targets += 'laya-cli' }
& $cmake --build $BuildDir --config Release --target $targets -- /m /nologo
if ($LASTEXITCODE -ne 0) { throw "cmake build failed ($LASTEXITCODE)" }

# A Visual Studio generator writes bin\Release; Ninja writes plain bin.
$exe = Join-Path $BuildDir 'bin\Release\laya-lf-service.exe'
if (-not (Test-Path $exe)) { $exe = Join-Path $BuildDir 'bin\laya-lf-service.exe' }
if (-not (Test-Path $exe)) { throw "expected output missing under $BuildDir\bin" }
$sizeMb = [math]::Round((Get-Item $exe).Length / 1MB, 1)

if ($DeployDir) {
    if (-not (Test-Path $DeployDir)) { New-Item -ItemType Directory -Path $DeployDir -Force | Out-Null }
    $target = Join-Path $DeployDir 'laya-lf-service.exe'
    try {
        Copy-Item $exe $target -Force
        "[build_static] deployed to $target"
    } catch {
        # a running service locks the deployment copy; the build itself is fine
        "[build_static] WARNING: could not overwrite $target (service running?) - stop it and copy manually"
    }
}

"[build_static] ok: $exe ($sizeMb MB, isa=$CpuIsa, openblas=$([bool]$OpenBlas), backend=$(if ($Cuda) { "cuda$CudaArch" } else { 'cpu' }))"
