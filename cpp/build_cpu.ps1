#Requires -Version 7.0
<#
.SYNOPSIS
    Build laya.cpp for the CPU backend (Windows x64).

.DESCRIPTION
    Configures a Release build with LAYA_CUDA=OFF, builds laya-cli and the
    LingoFuse service (laya-lf-service), and optionally smoke-tests the service
    with its own --help.

    Host dependencies: nlohmann-json is bundled in LF/nlohmann, ICU comes either
    from vcpkg (-VcpkgRoot / -BootstrapVcpkg) or from a prebuilt unicode-org
    release archive (-IcuRoot, no build needed). Use -IcuRoot when the machine
    has no vcpkg and GitHub is slow: fetch_icu.ps1 downloads the archive.

.EXAMPLE
    pwsh -File build_cpu.ps1 -IcuRoot C:\icu\icu4c
    pwsh -File build_cpu.ps1 -Clean -BootstrapVcpkg
    pwsh -File build_cpu.ps1 -Target laya-lf-service -Jobs 16
#>
[CmdletBinding()]
param(
    [string]$BuildDir = 'build-cpu',
    [ValidateSet('Release', 'RelWithDebInfo', 'Debug', 'MinSizeRel')]
    [string]$Configuration = 'Release',
    [string]$IcuRoot,
    [string]$VcpkgRoot,
    [string]$VcpkgHome = 'C:\vcpkg',
    [string]$Triplet = 'x64-windows',
    [string]$Target,
    [int]$Jobs = 0,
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

# Visual Studio discovery shared with build_cuda.ps1: the MSVC environment is
# needed whenever a non-MSBuild generator is selected explicitly.
function Find-VsRoot {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) { return '' }
    $p = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath) 2>$null
    if ($p) { return $p.Trim() }
    return ''
}
function Enter-MsvcEnvironment([string]$VsRoot) {
    if (-not $VsRoot) {
        Fail 'Visual Studio with the C++ toolset not found; install it or use the default generator'
        exit 1
    }
    $vcvars = Join-Path $VsRoot 'VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path $vcvars)) { Fail "vcvars64.bat not found under $VsRoot"; exit 1 }
    foreach ($line in (& cmd.exe /c "`"$vcvars`" >nul 2>&1 && set")) {
        if ($line -match '^([^=]+)=(.*)$') { Set-Item -Path ("env:" + $matches[1]) -Value $matches[2] }
    }
}

$root = $PSScriptRoot
if (-not (Test-Path (Join-Path $root 'CMakeLists.txt'))) {
    Fail "CMakeLists.txt not found under $root"; exit 1
}
# -BuildDir may be absolute (put the intermediate tree on a local disk while the
# sources live on a slow share); Join-Path would otherwise glue it under $root
# ("U:\laya.cpp\D:\...").
$buildPath = if ([System.IO.Path]::IsPathRooted($BuildDir)) {
    [System.IO.Path]::GetFullPath($BuildDir)
} else {
    Join-Path $root $BuildDir
}

# A build directory stores absolute paths inside CMakeCache.txt. Copying the
# tree together with build-cpu\ therefore poisons the copy: CMake refuses to
# reuse a cache generated for another source directory ("The current
# CMakeCache.txt directory ... is different than the directory ... where it was
# created"). Detect that case and drop the foreign cache instead of failing, so
# "copy the folder, run build_cpu.ps1" holds even when old build output travels
# along. The directory is pure intermediate output - never source.
# Dropping a build directory only ever removes intermediate output, but on an
# SMB share (U:\laya.cpp is \\hpc888\...) Remove-Item can fail with "The handle
# is invalid" or leave "directory is not empty" behind for a directory whose
# files are already gone. A copy of the tree regularly arrives with such a
# directory, so fall back to renaming it aside: configure then starts clean and
# the build never depends on the share actually honouring a recursive delete.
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

# Relative -IcuRoot / -VcpkgRoot resolve against this script's folder, not the
# caller's current directory, so a copied tree builds from anywhere. Absolute
# values are kept untouched.
foreach ($name in 'IcuRoot', 'VcpkgRoot') {
    $value = Get-Variable -Name $name -ValueOnly -ErrorAction SilentlyContinue
    if ($value -and -not [System.IO.Path]::IsPathRooted($value)) {
        Set-Variable -Name $name -Value ([System.IO.Path]::GetFullPath((Join-Path $root $value)))
    }
}

# git is not always on PATH (Git for Windows installs it under Program Files).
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

# --- 1. vcpkg ---------------------------------------------------------------
function Find-Vcpkg([string[]]$Candidates) {
    foreach ($c in $Candidates) {
        if (-not $c) { continue }
        if (Test-Path (Join-Path $c 'scripts\buildsystems\vcpkg.cmake')) { return (Resolve-Path $c).Path }
    }
    return $null
}

Section 'host dependencies'
$vcpkg = $null
$icuArgs = @()
$portableMode = $false
$icuData = ''

# In-tree ICU first: <root>\icu\static or <root>\icu. A laya.cpp tree that
# carries its own ICU compiles after a plain copy - no vcpkg, no network, no
# -IcuRoot argument. An explicit -IcuRoot still wins over the in-tree copy.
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
    # Prebuilt ICU (unicode-org release zip): no vcpkg, no ICU build.
    if (-not (Test-Path (Join-Path $IcuRoot 'include\unicode\utypes.h'))) {
        Fail "ICU_ROOT $IcuRoot has no include\unicode\utypes.h"; exit 1
    }
    # The release archive keeps the x64 import libraries in lib64, which FindICU
    # does not search by default, so name them explicitly.
    $icuArgs = @("-DICU_ROOT=$IcuRoot", "-DICU_INCLUDE_DIR=$(Join-Path $IcuRoot 'include')")
    $lib = Join-Path $IcuRoot 'lib64'
    if (Test-Path (Join-Path $lib 'icuuc.lib')) {
        # An import library is tens of KB, a static ICU archive is tens of MB.
        # Only the import library links into a DLL build; linking the archive
        # needs U_STATIC_IMPLEMENTATION and /MT, i.e. LAYA_PORTABLE=ON plus the
        # common data blob embedded as a resource.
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
        $dat = Get-ChildItem -Path $IcuRoot -Filter 'icudt*l.dat' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if (-not $dat) {
            Fail "static ICU needs its common data: icudt<version>l.dat under $IcuRoot"; exit 1
        }
        $icuData = $dat.FullName
        Info "static ICU detected -> single-file build (LAYA_PORTABLE=ON, data $($dat.Name))"
    }
    Ok "ICU (prebuilt): $IcuRoot"
} else {
    $vcpkg = Find-Vcpkg @($VcpkgRoot, $env:VCPKG_ROOT, 'C:\vcpkg', 'C:\dev\vcpkg', 'C:\src\vcpkg', (Join-Path $env:USERPROFILE 'vcpkg'))
    if (-not $vcpkg -and $BootstrapVcpkg) {
        # vcpkg is a git checkout that compiles most ports, so keep it on a local
        # disk: a network drive makes the ICU build several times slower.
        $vcpkg = $VcpkgHome
        if (-not (Test-Path (Join-Path $vcpkg 'vcpkg.exe'))) {
            $git = Resolve-Git
            if (-not $git) { Fail 'git.exe not found; install Git for Windows or use -IcuRoot <prebuilt ICU>'; exit 1 }
            Info "cloning vcpkg into $vcpkg"
            & $git clone --depth 1 https://github.com/microsoft/vcpkg.git $vcpkg
            if ($LASTEXITCODE -ne 0) { Fail 'git clone failed; use -IcuRoot <prebuilt ICU> instead'; exit 1 }
            & (Join-Path $vcpkg 'bootstrap-vcpkg.bat') -disableMetrics
            if ($LASTEXITCODE -ne 0) { Fail 'vcpkg bootstrap failed'; exit 1 }
        }
        Info 'installing nlohmann-json and icu (first run only, this takes a while)'
        & (Join-Path $vcpkg 'vcpkg.exe') install "nlohmann-json:$Triplet" "icu:$Triplet" --triplet $Triplet
        if ($LASTEXITCODE -ne 0) { Fail 'vcpkg install failed'; exit 1 }
    }
    if (-not $vcpkg) {
        Fail 'no ICU source: put a prebuilt ICU in <this folder>\icu, pass -IcuRoot <dir>, or -BootstrapVcpkg.'
        exit 1
    }
    Ok "vcpkg: $vcpkg"
}

# --- 2. clean ---------------------------------------------------------------
if ($Clean -and (Test-Path $buildPath)) {
    Section 'clean'
    Remove-DirSafely $buildPath
    Ok "cleared $buildPath"
}

# --- 3. configure -----------------------------------------------------------
Section 'configure (CPU)'
$vsRoot = Find-VsRoot
$generator = $Generator
if (-not $generator) { $generator = 'Visual Studio 17 2022' }
$archArgs = @()
if ($generator -like 'Visual Studio*') {
    $archArgs = @('-A', 'x64')
} else {
    # Ninja / NMake need cl.exe on PATH: import the MSVC environment that the
    # Visual Studio installation already provides.
    Enter-MsvcEnvironment $vsRoot
}
Ok "generator: $generator"

# A cache built with another generator cannot be reused ("Generators do not
# match"); drop it, it is intermediate output only.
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

$cmakeArgs = @('-S', $root, '-B', $buildPath, '-G', $generator) + $archArgs
if ($vcpkg) {
    $cmakeArgs += @(
        "-DCMAKE_TOOLCHAIN_FILE=$(Join-Path $vcpkg 'scripts\buildsystems\vcpkg.cmake')",
        "-DVCPKG_TARGET_TRIPLET=$Triplet"
    )
}
$portableFlag = if ($portableMode) { 'ON' } else { 'OFF' }
$cmakeArgs += $icuArgs + @(
    '-DLAYA_CUDA=OFF',
    '-DLAYA_VULKAN=OFF',
    "-DLAYA_PORTABLE=$portableFlag",
    "-DCMAKE_BUILD_TYPE=$Configuration"
)
if ($portableMode) { $cmakeArgs += "-DLAYA_ICU_DATA_FILE=$icuData" }
if ($SkipTests) { $cmakeArgs += '-DLAYA_BUILD_TESTS=OFF' }

& cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { Fail 'cmake configure failed'; exit 1 }
Ok 'configured'

# --- 4. build ---------------------------------------------------------------
Section 'build'
$buildArgs = @('--build', $buildPath, '--config', $Configuration)
if ($Target) {
    $buildArgs += @('--target', $Target)
} else {
    $buildArgs += @('--target', 'laya-cli', 'laya-lf-service')
}
if ($Jobs -gt 0) { $buildArgs += @('--parallel', "$Jobs") }
& cmake @buildArgs
if ($LASTEXITCODE -ne 0) { Fail 'build failed'; exit 1 }
Ok 'built'

# --- 5. results -------------------------------------------------------------
# A Visual Studio generator writes to bin\<Config>; Ninja writes to bin.
$bin = Join-Path $buildPath 'bin'
if (Test-Path (Join-Path $bin $Configuration)) { $bin = Join-Path $bin $Configuration }
Get-ChildItem $bin -Filter '*.exe' -ErrorAction SilentlyContinue |
    Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize

if ($SmokeTest) {
    Section 'smoke test'
    # ICU DLLs live beside the exe in a prebuilt package, not in System32.
    if ($IcuRoot -and (Test-Path (Join-Path $IcuRoot 'bin64'))) {
        $env:PATH = (Join-Path $IcuRoot 'bin64') + ';' + $env:PATH
    }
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
Ok "CPU build complete: $bin"
if ($portableMode) {
    Info 'single-file build: laya-lf-service.exe needs no ICU/ggml/laya DLLs'
} elseif ($IcuRoot -and (Test-Path (Join-Path $IcuRoot 'bin64'))) {
    Info "runtime needs ICU DLLs: add $(Join-Path $IcuRoot 'bin64') to PATH before starting the service"
}
Info 'Run: laya-lf-service.exe --variant multilingual --endpoint ipc:laya_service'
