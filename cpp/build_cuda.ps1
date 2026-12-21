#Requires -Version 7.0
<#
.SYNOPSIS
    Build laya.cpp for the NVIDIA CUDA backend (Windows x64).

.DESCRIPTION
    Same flow as build_cpu.ps1 with LAYA_CUDA=ON. Needs a CUDA toolkit with
    nvcc (12.x or 13.x) and a driver new enough for the selected architecture.
    The toolkit is located by scanning the install root, newest version first.
    -CudaArch defaults to a fat binary that covers the fleet: Maxwell (sm_52),
    Pascal (sm_60/sm_61), Turing (sm_75), Ampere (sm_86), Ada (sm_89), plus
    compute_52 PTX so a newer card can still JIT. A single-architecture build
    is only correct when the target machine is fixed: a cubin built for one
    card is invisible to every other generation and the kernel launch fails
    with "no kernel image is available for execution on the device", which is
    easy to misread as "the GPU is not used".

    ggml's CUDA target is patched by the top-level CMakeLists (accumulation
    policy + custom operators), so a build directory is not interchangeable
    between CPU and CUDA: this script uses build-cuda.

.EXAMPLE
    pwsh -File build_cuda.ps1 -CudaArch 89
    pwsh -File build_cuda.ps1 -CudaArch 120 -Clean -BootstrapVcpkg -SmokeTest
#>
[CmdletBinding()]
param(
    [string]$BuildDir = 'build-cuda',
    [ValidateSet('Release', 'RelWithDebInfo', 'Debug', 'MinSizeRel')]
    [string]$Configuration = 'Release',
    [string]$IcuRoot,
    [string]$IcuData,
    [string]$VcpkgRoot,
    [string]$VcpkgHome = 'C:\vcpkg',
    [string]$Triplet = 'x64-windows',
    [string]$Target,
    [int]$Jobs = 0,
    # The default is the fleet-wide fat binary, never the card that happens to
    # sit in this build machine: a sm_86-only executable silently produces
    # "no kernel image" on every other generation. Narrow it on purpose with
    # -CudaArch 86, or let -TuneForThisGpu pick the local card.
    [string]$CudaArch = '52;60;61;75;86;89;52-virtual',
    [switch]$TuneForThisGpu,
    [string]$CudaPath = 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA',
    [string]$Generator = '',
    [switch]$Clean,
    [switch]$BootstrapVcpkg,
    [switch]$SmokeTest,
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$env:VSLANG = '1033'
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

function Section([string]$t) { Write-Host ''; Write-Host "== $t ==" -ForegroundColor Cyan }
function Info([string]$m) { Write-Host "[INFO] $m" -ForegroundColor Gray }
function Ok([string]$m) { Write-Host "[ OK ] $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "[WARN] $m" -ForegroundColor Yellow }
function Fail([string]$m) { Write-Host "[FAIL] $m" -ForegroundColor Red }

# --- Visual Studio and generator selection -----------------------------------
# The Visual Studio generator only compiles .cu files when the NVIDIA
# "CUDA <version>" build customization is registered with MSBuild. A toolkit
# installed without that component (or installed after VS) makes configure fail
# with "No CUDA toolset found" - a property of the machine, not of this project.
# Ninja and NMake drive nvcc directly and need nothing but the MSVC environment
# that ships with VS, so they are used whenever the MSBuild path is unavailable.
function Find-VsRoot {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) { return '' }
    $p = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath) 2>$null
    if ($p) { return $p.Trim() }
    return ''
}
function Test-VsCudaToolset([string]$VsRoot) {
    if (-not $VsRoot) { return $false }
    $bc = Join-Path $VsRoot 'MSBuild\Microsoft\VC\v170\BuildCustomizations'
    if (-not (Test-Path $bc)) { return $false }
    return [bool](Get-ChildItem $bc -Filter 'CUDA*.props' -ErrorAction SilentlyContinue)
}
function Enter-MsvcEnvironment([string]$VsRoot) {
    $vcvars = Join-Path $VsRoot 'VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path $vcvars)) { Fail "vcvars64.bat not found under $VsRoot"; exit 1 }
    # cmd.exe is used only to source vcvars64.bat; the resulting environment is
    # copied back so cl.exe, INCLUDE and LIB are visible to cmake.
    foreach ($line in (& cmd.exe /c "`"$vcvars`" >nul 2>&1 && set")) {
        if ($line -match '^([^=]+)=(.*)$') { Set-Item -Path ("env:" + $matches[1]) -Value $matches[2] }
    }
}
function Find-Ninja {
    $cmd = Get-Command ninja.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    # The pip package ships ninja.exe; ask that interpreter where it put it.
    foreach ($py in @('python', 'python3')) {
        $exe = Get-Command $py -ErrorAction SilentlyContinue
        if (-not $exe) { continue }
        $bin = (& $exe.Source -c "import ninja;print(ninja.BIN_DIR)" 2>$null)
        if ($bin) {
            $candidate = Join-Path $bin 'ninja.exe'
            if (Test-Path $candidate) { return $candidate }
        }
    }
    return ''
}

$root = $PSScriptRoot
if (-not (Test-Path (Join-Path $root 'CMakeLists.txt'))) {
    Fail "CMakeLists.txt not found under $root"; exit 1
}
# -BuildDir may be absolute; see build_cpu.ps1 (Join-Path would glue a drive
# letter under $root and configure would fail on "U:\laya.cpp\D:\...").
$buildPath = if ([System.IO.Path]::IsPathRooted($BuildDir)) {
    [System.IO.Path]::GetFullPath($BuildDir)
} else {
    Join-Path $root $BuildDir
}

# See build_cpu.ps1: a copied tree may carry build-cuda\ whose CMakeCache.txt
# still points at the old source directory. Drop it rather than fail. The tree
# lives on an SMB share, where a recursive delete can fail even though every
# file is already gone, so fall back to renaming the directory aside.
function Remove-DirSafely([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        return
    } catch {
        # Remove-Item and "rd /s /q" both give up on this share ("The handle is
        # invalid", "directory is not empty") while the .NET recursive delete
        # still succeeds, so try that before falling back to a rename.
        Warn "Remove-Item could not delete $Path ($($_.Exception.Message)) -> retrying with .NET"
    }
    try {
        [System.IO.Directory]::Delete($Path, $true)
        return
    } catch {
        Warn "cannot delete $Path ($($_.Exception.Message)) -> renaming it aside instead"
    }
    $leaf = Split-Path -Leaf $Path
    $aside = $leaf + '.stale-' + (Get-Date -Format 'MMddHHmmss')
    Rename-Item -LiteralPath $Path -NewName $aside -ErrorAction Stop
    Info "kept the stale directory as $(Join-Path (Split-Path -Parent $Path) $aside)"
}

function Reset-Foreign-Cache([string]$Path) {
    $cache = Join-Path $Path 'CMakeCache.txt'
    if (-not (Test-Path $cache)) { return }
    $hit = Select-String -LiteralPath $cache -Pattern '^CMAKE_HOME_DIRECTORY:INTERNAL=(.+)$' |
        Select-Object -First 1
    if (-not $hit) { return }
    # CMake writes forward slashes into the cache; compare in one normal form
    # or a legitimate rebuild of the same tree would look foreign.
    $cached = $hit.Matches[0].Groups[1].Value.Trim().Replace('/', '\').TrimEnd('\')
    $current = $root.TrimEnd('\', '/').Replace('/', '\')
    if ($cached -ieq $current) { return }
    Warn "stale CMake cache from '$cached' -> clearing $Path and reconfiguring"
    Remove-DirSafely $Path
}
Reset-Foreign-Cache $buildPath

# --- 1. CUDA toolkit --------------------------------------------------------
Section 'CUDA toolkit'
$cudaDir = $null
if (Test-Path $CudaPath) {
    $cudaDir = Get-ChildItem $CudaPath -Directory | Sort-Object Name -Descending | Select-Object -First 1
}
$nvcc = if ($cudaDir) { Join-Path $cudaDir.FullName 'bin\nvcc.exe' } else { $null }
if (-not $nvcc -or -not (Test-Path $nvcc)) {
    Fail "nvcc not found under $CudaPath. Install CUDA Toolkit 12.x/13.x or pass -CudaPath."
    exit 1
}
$env:CUDAToolkit_ROOT = $cudaDir.FullName
$env:PATH = (Join-Path $cudaDir.FullName 'bin') + ';' + $env:PATH
Ok "nvcc: $nvcc"
& $nvcc --version | Select-Object -Last 2 | ForEach-Object { Info $_ }

# CUDA 13 removed Maxwell/Pascal/Volta code generation, so nvcc rejects sm_52,
# sm_60 and sm_61 outright and the whole configure dies on a fat list. Trim the
# entries the toolkit cannot emit and report every removal: an architecture
# that disappears without a line in the log is the classic reason a later run
# "cannot see the GPU" on an older card.
$nvccRelease = (& $nvcc --version) | Select-String -Pattern 'release (\d+)\.' | Select-Object -First 1
$cudaMajor = if ($nvccRelease) { [int]$nvccRelease.Matches[0].Groups[1].Value } else { 0 }
if ($cudaMajor -ge 13) {
    $keptArch = @()
    foreach ($entry in ($CudaArch -split '[;,]')) {
        $name = $entry.Trim()
        if (-not $name) { continue }
        $number = $name -replace '-virtual$', ''
        if ($number -match '^\d+$' -and [int]$number -lt 75) {
            Warn "CUDA $cudaMajor cannot emit sm_$number (Maxwell/Pascal/Volta dropped); removing it"
            continue
        }
        $keptArch += $name
    }
    if (-not $keptArch) { Fail 'the arch list is empty after trimming; nothing can be built'; exit 1 }
    $CudaArch = $keptArch -join ';'
}

# Architecture: the default is the fat fleet binary. Only narrow when the
# caller explicitly asks for it (-TuneForThisGpu), and even then keep a PTX
# fallback so a rebuilt card still works. Auto-narrowing to the local card is
# what makes a shipped executable unusable everywhere else.
$script:detectedCap = ''
if (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue) {
    $capText = (& nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>$null | Select-Object -First 1)
    if ($capText) { $script:detectedCap = $capText.Trim().Replace('.', '') }
}
if ($TuneForThisGpu -and -not $PSBoundParameters.ContainsKey('CudaArch')) {
    if ($script:detectedCap -match '^\d+$') {
        $CudaArch = "$($script:detectedCap);$($script:detectedCap)-virtual"
        Info "TuneForThisGpu: detected compute capability -> sm_$($script:detectedCap) + PTX fallback"
    } else {
        Warn 'TuneForThisGpu was set but no GPU is visible; keeping the fat default'
    }
}
if ($script:detectedCap -match '^\d+$' -and $CudaArch -notmatch "(^|[;,\s])$($script:detectedCap)(-virtual)?([;,\s]|$)") {
    Warn "this machine has sm_$($script:detectedCap) but the arch list is '$CudaArch': the result will not use the local GPU"
}
Ok "CUDA arch list: $CudaArch"

if (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue) {
    $gpu = & nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>$null | Select-Object -First 1
    Info "GPU: $gpu"
} else {
    Warn 'nvidia-smi not found: the build can still succeed, but the binary will not run here'
}

# --- 2. vcpkg ---------------------------------------------------------------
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
    foreach ($p in @(
        'C:\Program Files\Git\cmd\git.exe',
        'C:\Program Files (x86)\Git\cmd\git.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\Git\cmd\git.exe')
    )) { if (Test-Path $p) { return $p } }
    return $null
}

Section 'host dependencies'
$vcpkg = $null
$icuArgs = @()
$portableMode = $false
$icuData = ''

# Same ICU policy as build_cpu.ps1: in-tree copy first, then -IcuRoot, then
# vcpkg. A static ICU archive means a single-file build (LAYA_PORTABLE=ON).
if (-not $IcuRoot) {
    foreach ($candidate in @(
            (Join-Path $root 'icu\static'),
            (Join-Path $root 'icu'),
            (Join-Path $root '..\icu\static'),
            (Join-Path $root '..\icu'))) {
        if (Test-Path (Join-Path $candidate 'include\unicode\utypes.h')) {
            $IcuRoot = (Resolve-Path $candidate).Path
            break
        }
    }
}

if ($IcuRoot) {
    if (-not (Test-Path (Join-Path $IcuRoot 'include\unicode\utypes.h'))) {
        Fail "ICU_ROOT $IcuRoot has no include\unicode\utypes.h"; exit 1
    }
    $icuArgs = @("-DICU_ROOT=$IcuRoot", "-DICU_INCLUDE_DIR=$(Join-Path $IcuRoot 'include')")
    $lib = Join-Path $IcuRoot 'lib64'
    if (Test-Path (Join-Path $lib 'icuuc.lib')) {
        # Import library (tens of KB) vs static archive (tens of MB): only the
        # archive needs LAYA_PORTABLE=ON and an embedded ICU data blob.
        if ((Get-Item (Join-Path $lib 'icuuc.lib')).Length -gt 1MB) {
            $portableMode = $true
        }
        $icuArgs += @(
            "-DICU_UC_LIBRARY_RELEASE=$(Join-Path $lib 'icuuc.lib')",
            "-DICU_I18N_LIBRARY_RELEASE=$(Join-Path $lib 'icuin.lib')",
            "-DICU_DATA_LIBRARY_RELEASE=$(Join-Path $lib 'icudt.lib')"
        )
    }
    if ($portableMode) {
        if (-not $IcuData) {
            $dat = Get-ChildItem -Path $IcuRoot -Filter 'icudt*l.dat' -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($dat) { $IcuData = $dat.FullName }
        }
        if (-not $IcuData) {
            Fail "static ICU needs its common data: icudt<version>l.dat under $IcuRoot"; exit 1
        }
        Info "static ICU detected -> single-file build (LAYA_PORTABLE=ON, data $(Split-Path $IcuData -Leaf))"
    }
    Ok "ICU (prebuilt): $IcuRoot"
} else {
    $vcpkg = Find-Vcpkg @($VcpkgRoot, $env:VCPKG_ROOT, 'C:\vcpkg', 'C:\dev\vcpkg', 'C:\src\vcpkg', (Join-Path $env:USERPROFILE 'vcpkg'))
    if (-not $vcpkg -and $BootstrapVcpkg) {
        $vcpkg = $VcpkgHome
        if (-not (Test-Path (Join-Path $vcpkg 'vcpkg.exe'))) {
            $git = Resolve-Git
            if (-not $git) { Fail 'git.exe not found; install Git for Windows or clone vcpkg manually'; exit 1 }
            Info "cloning vcpkg into $vcpkg"
            & $git clone --depth 1 https://github.com/microsoft/vcpkg.git $vcpkg
            if ($LASTEXITCODE -ne 0) { Fail 'git clone failed'; exit 1 }
            & (Join-Path $vcpkg 'bootstrap-vcpkg.bat') -disableMetrics
            if ($LASTEXITCODE -ne 0) { Fail 'vcpkg bootstrap failed'; exit 1 }
        }
        Info 'installing nlohmann-json and icu (first run only)'
        & (Join-Path $vcpkg 'vcpkg.exe') install "nlohmann-json:$Triplet" "icu:$Triplet" --triplet $Triplet
        if ($LASTEXITCODE -ne 0) { Fail 'vcpkg install failed'; exit 1 }
    }
    if (-not $vcpkg) {
        Fail 'no ICU source: put a prebuilt ICU in <this folder>\icu, pass -IcuRoot <dir>, or -BootstrapVcpkg.'
        exit 1
    }
    Ok "vcpkg: $vcpkg"
}

# --- 3. clean + configure ---------------------------------------------------
if ($Clean -and (Test-Path $buildPath)) {
    Section 'clean'
    Remove-DirSafely $buildPath
    Ok "cleared $buildPath"
}

Section "configure (CUDA arch $CudaArch)"
$vsRoot = Find-VsRoot
$generator = $Generator
$genArgs = @()
if (-not $generator) {
    if (Test-VsCudaToolset $vsRoot) {
        $generator = 'Visual Studio 17 2022'
    } elseif (Find-Ninja) {
        $generator = 'Ninja'
        Warn 'VS has no CUDA build customization -> using Ninja (nvcc driven by cmake)'
    } else {
        $generator = 'NMake Makefiles'
        Warn 'VS has no CUDA build customization and no ninja found -> using NMake (slow)'
    }
}
if ($generator -like 'Visual Studio*') {
    $genArgs = @('-A', 'x64')
} else {
    # Single-config generators need the MSVC environment on PATH: nvcc calls
    # cl.exe as its host compiler.
    Enter-MsvcEnvironment $vsRoot
    if ($generator -eq 'Ninja') {
        $ninjaExe = Find-Ninja
        if ($ninjaExe) { $env:PATH = (Split-Path $ninjaExe -Parent) + ';' + $env:PATH }
    }
}
Ok "generator: $generator"

# A cache built with another generator cannot be reused either ("Generators do
# not match"). Same reasoning as the stale-path guard above: the directory is
# intermediate output only.
$cacheFile = Join-Path $buildPath 'CMakeCache.txt'
if (Test-Path $cacheFile) {
    $g = Select-String -LiteralPath $cacheFile -Pattern '^CMAKE_GENERATOR:INTERNAL=(.+)$' | Select-Object -First 1
    if ($g) {
        $cachedGen = $g.Matches[0].Groups[1].Value.Trim()
        if ($cachedGen -ine $generator) {
            Warn "build dir was configured with '$cachedGen' -> clearing $buildPath"
            Remove-DirSafely $buildPath
        }
    }
}

$cmakeArgs = @('-S', $root, '-B', $buildPath, '-G', $generator) + $genArgs
if ($vcpkg) {
    $cmakeArgs += @(
        "-DCMAKE_TOOLCHAIN_FILE=$(Join-Path $vcpkg 'scripts\buildsystems\vcpkg.cmake')",
        "-DVCPKG_TARGET_TRIPLET=$Triplet"
    )
}
$portableFlag = if ($portableMode) { 'ON' } else { 'OFF' }
$cmakeArgs += $icuArgs + @(
    '-DLAYA_CUDA=ON',
    '-DLAYA_VULKAN=OFF',
    "-DLAYA_PORTABLE=$portableFlag",
    "-DCMAKE_CUDA_ARCHITECTURES=$CudaArch",
    "-DCMAKE_BUILD_TYPE=$Configuration"
)
if ($portableMode) { $cmakeArgs += "-DLAYA_ICU_DATA_FILE=$IcuData" }
if ($SkipTests) { $cmakeArgs += '-DLAYA_BUILD_TESTS=OFF' }
& cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { Fail 'cmake configure failed'; exit 1 }
Ok 'configured'

# --- 4. build ---------------------------------------------------------------
Section 'build'
$buildArgs = @('--build', $buildPath, '--config', $Configuration)
if ($Target) { $buildArgs += @('--target', $Target) } else { $buildArgs += @('--target', 'laya-cli', 'laya-lf-service') }
if ($Jobs -gt 0) { $buildArgs += @('--parallel', "$Jobs") }
& cmake @buildArgs
if ($LASTEXITCODE -ne 0) { Fail 'build failed'; exit 1 }
Ok 'built'

$bin = Join-Path $buildPath 'bin'
if (-not (Test-Path $bin)) { $bin = $buildPath }
Get-ChildItem $bin -Filter '*.exe' -ErrorAction SilentlyContinue |
    Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize

if ($SmokeTest) {
    Section 'smoke test'
    $svc = Join-Path $bin 'laya-lf-service.exe'
    if (Test-Path $svc) {
        & $svc --help
        if ($LASTEXITCODE -ne 0) { Fail 'laya-lf-service --help failed'; exit 1 }
        Ok 'service starts and prints usage'
    } else {
        Warn 'laya-lf-service.exe not found, skipping smoke test'
    }
}

Write-Host ''
Ok "CUDA build complete (arch $CudaArch): $bin"
Info 'Run: laya-lf-service.exe --cuda --variant multilingual --endpoint ipc:laya_service'
