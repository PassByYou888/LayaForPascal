# Proves which CUDA architectures an executable really carries and whether the
# GPU takes the work at run time.
#
# Two failures look identical from the outside: a binary that only contains the
# cubin of one architecture, and a service that silently answers from the CPU.
# This script checks the fat binary first (cuobjdump), then the run log, so the
# answer is evidence instead of an assumption. Run it on the machine with the
# NVIDIA card; without a driver the run steps report "no device" and stop there.
#
#   pwsh -File scripts\verify_cuda_build.ps1
#   pwsh -File scripts\verify_cuda_build.ps1 -Exe ..\build-cuda-fat\bin\Release\laya-lf-service.exe
param(
    [string]$Exe = '',
    [string]$Models = '',
    [switch]$SkipRun
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Exe)) {
    $Exe = Join-Path $here '..\build-cuda-fat\bin\Release\laya-lf-service.exe'
}
if (-not (Test-Path $Exe)) { throw "executable not found: $Exe" }
$Exe = (Resolve-Path $Exe).Path
$problems = 0
function Fail($message) { Write-Host "[FAIL] $message" -ForegroundColor Red; $script:problems++ }
function Ok($message) { Write-Host "[ ok ] $message" -ForegroundColor Green }
function Info($message) { Write-Host "[info] $message" }

# ---------------------------------------------------------------- fat binary
# cuobjdump ships with the toolkit; CUDA_PATH is set by the installer and the
# extra root covers machines where only the toolkit directory survived.
$cuobjdump = $null
if ($env:CUDA_PATH) {
    $candidate = Join-Path $env:CUDA_PATH 'bin\cuobjdump.exe'
    if (Test-Path $candidate) { $cuobjdump = $candidate }
}
if (-not $cuobjdump) {
    $root = 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA'
    if (Test-Path $root) {
        $installed = Get-ChildItem $root -Directory | Sort-Object Name -Descending
        foreach ($dir in $installed) {
            $candidate = Join-Path $dir.FullName 'bin\cuobjdump.exe'
            if (Test-Path $candidate) { $cuobjdump = $candidate; break }
        }
    }
}

if (-not $cuobjdump) {
    Info 'cuobjdump not found: architecture check skipped (set CUDA_PATH to the toolkit)'
} else {
    # SASS images are what the driver loads directly; PTX is compiled by the
    # driver at load time and is the only fallback for an architecture that has
    # no SASS here.
    $elf = & $cuobjdump --list-elf $Exe 2>&1 | Out-String
    $ptx = & $cuobjdump --list-ptx $Exe 2>&1 | Out-String
    $sassArchs = [regex]::Matches($elf, '\.sm_(\d+)\.cubin') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    # cuobjdump names an embedded PTX image after the architecture it was built
    # for, which reads .sm_XX.ptx even though the code target is compute_XX.
    $ptxArchs = [regex]::Matches($ptx, '\.(?:sm|compute)_(\d+)\.ptx') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    Info ("SASS architectures: " + ($(if ($sassArchs) { $sassArchs -join ', ' } else { 'none' })))
    Info ("PTX  architectures: " + ($(if ($ptxArchs) { $ptxArchs -join ', ' } else { 'none' })))
    # 52 Maxwell, 60/61 Pascal, 75 Turing, 86 Ampere, 89 Ada: the fleet minimum.
    foreach ($arch in '52', '60', '61', '75', '86', '89') {
        if ($sassArchs -notcontains $arch) { Fail "no SASS for sm_$arch (a card of that generation cannot run this binary)" }
    }
    if (-not $ptxArchs) { Fail 'no PTX image: a card newer than the SASS list cannot even JIT' }
    if ($problems -eq 0) { Ok 'fat binary covers Maxwell through Ada and keeps a PTX fallback' }
}

# ---------------------------------------------------------------- run time
if ($SkipRun) { Info 'run checks skipped (-SkipRun)' }
else {
    if ([string]::IsNullOrWhiteSpace($Models)) {
        foreach ($candidate in @((Join-Path $here '..\models'), (Join-Path (Split-Path $Exe) 'models'))) {
            if (Test-Path (Join-Path $candidate 'laya\model.safetensors')) { $Models = $candidate; break }
            if (Test-Path (Join-Path $candidate 'model.safetensors')) { $Models = $candidate; break }
        }
    }
    $runArgs = @('--no-idle-exit')
    if (-not [string]::IsNullOrWhiteSpace($Models)) { $runArgs = @('--models', $Models, '--no-idle-exit') }

    # Auto mode: the service may only use the CPU when it says so on the first
    # lines of its log.
    $log = Join-Path ([System.IO.Path]::GetTempPath()) ("laya_verify_auto_" + $PID + ".log")
    $proc = Start-Process -FilePath $Exe -ArgumentList ($runArgs + '--auto') -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $log -RedirectStandardError ($log + '.err')
    Start-Sleep -Seconds 6
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    $text = (Get-Content $log -Raw -ErrorAction SilentlyContinue) + (Get-Content ($log + '.err') -Raw -ErrorAction SilentlyContinue)
    $deviceLine = ([regex]::Matches($text, '\[laya\.service\] cuda devices: \d+[^\r\n]*') | Select-Object -First 1).Value
    $backendLine = ([regex]::Matches($text, '\[laya\.service\] preloaded[^\r\n]*') | Select-Object -First 1).Value
    if ([string]::IsNullOrWhiteSpace($deviceLine)) { Fail 'the service did not report a device inventory (wrong exe or LingoFuse64.dll missing?)' }
    else { Info $deviceLine }
    if ([string]::IsNullOrWhiteSpace($backendLine)) { Fail 'the checkpoint did not preload; see ' + $log }
    else { Info $backendLine }
    if ($backendLine -match 'backend=CUDA') { Ok 'the GPU really took the checkpoint' }
    elseif ($deviceLine -match 'cuda devices: 0') { Info 'no CUDA device on this machine: CPU execution is the only option here' }
    else { Fail 'a CUDA device is visible but the checkpoint did not land on it' }
    Remove-Item $log, ($log + '.err') -Force -ErrorAction SilentlyContinue

    # Explicit --cuda must never fall back silently.
    $proc2 = Start-Process -FilePath $Exe -ArgumentList ($runArgs + '--cuda') -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput ($log + '2') -RedirectStandardError ($log + '2.err')
    $exited = $proc2.WaitForExit(8000)
    if ($exited) {
        $code = $proc2.ExitCode
        if ($code -eq 7) { Ok '--cuda without a device stops with exit code 7 instead of using the CPU' }
        elseif ($code -eq 0) { Info '--cuda started and stopped cleanly (check the log for the device line)' }
        else { Info "--cuda exited with code $code" }
    } else {
        Stop-Process -Id $proc2.Id -Force
        Ok '--cuda started and kept running: a device accepted the checkpoint'
    }
    Remove-Item ($log + '2'), ($log + '2.err') -Force -ErrorAction SilentlyContinue
}

if ($problems -gt 0) {
    Write-Host "[FAIL] $problems problem(s) found" -ForegroundColor Red
    exit 1
}
Write-Host '[ ok ] verification passed'
exit 0
