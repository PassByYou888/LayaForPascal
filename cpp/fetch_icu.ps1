#Requires -Version 7.0
<#
.SYNOPSIS
    Resumable downloader for the prebuilt ICU binaries, plus optional unpack.

.DESCRIPTION
    This network throttles single-connection HTTPS to ~25 KB/s and drops
    connections on larger files, and curl.exe is blocked outright, so the
    download is split into ranged requests that resume from the current partial
    length. Each chunk is retried; nothing is downloaded twice.

    The archive lands next to this script (.\icu\<archive name>) by default, so
    the whole laya.cpp tree stays self-contained after a copy. -Extract expands
    it to .\icu\icu4c, which is the folder to pass to build_cpu.ps1 -IcuRoot.

.EXAMPLE
    pwsh -File fetch_icu.ps1 -Extract
    pwsh -File fetch_icu.ps1 -OutFile D:\cache\icu.zip
#>
[CmdletBinding()]
param(
    [string]$Url = 'https://github.com/unicode-org/icu/releases/download/release-77-1/icu4c-77_1-Win64-MSVC2022.zip',
    [string]$OutFile = '',
    [double]$ChunkMB = 2,
    [int]$Retries = 8,
    [switch]$Extract
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

if ([string]::IsNullOrWhiteSpace($OutFile)) {
    # Keep the upstream file name so -Extract can rebuild a predictable folder.
    $leaf = Split-Path -Leaf $Url
    if ([string]::IsNullOrWhiteSpace($leaf)) { $leaf = 'icu4c.zip' }
    $OutFile = Join-Path $scriptDir (Join-Path 'icu' $leaf)
} elseif (-not [System.IO.Path]::IsPathRooted($OutFile)) {
    $OutFile = [System.IO.Path]::GetFullPath((Join-Path $scriptDir $OutFile))
}

$dir = Split-Path $OutFile -Parent
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

# Some networks answer api.github.com but cannot reach the release CDN
# (objects.githubusercontent.com). Probe the direct URL first and fall back to
# well-known GitHub mirrors, keeping the same asset path behind the prefix.
function Get-Head([string]$Probe) {
    try { return (Invoke-WebRequest -Uri $Probe -Method Head -TimeoutSec 25 -UseBasicParsing) } catch { return $null }
}
$head = Get-Head $Url
if (-not $head) {
    foreach ($mirror in @('https://ghfast.top/', 'https://gh-proxy.com/')) {
        $candidate = "$mirror$Url"
        $head = Get-Head $candidate
        if ($head) {
            Write-Host "[INFO] direct download unreachable, using mirror $mirror" -ForegroundColor Yellow
            $Url = $candidate
            break
        }
    }
}
if (-not $head) { throw "cannot reach $Url (direct or mirrored); download the archive by hand and pass -OutFile" }
$total = [int64]($head.Headers['Content-Length'] | Select-Object -First 1)
if (-not $total) { throw "Content-Length missing for $Url" }
Write-Host "[INFO] $Url -> $OutFile ($([math]::Round($total/1MB,1)) MB)" -ForegroundColor Gray

$part = "$OutFile.part"
$seg = "$OutFile.seg"
$chunk = [int64]($ChunkMB * 1048576)
if ($chunk -lt 65536) { $chunk = 65536 }
$stall = 0

while ($true) {
    $have = if (Test-Path $part) { [int64](Get-Item $part).Length } else { [int64]0 }
    if ($have -ge $total) { break }
    $end = [int64][math]::Min([double]($have + $chunk - 1), [double]($total - 1))
    $ok = $false
    for ($try = 1; $try -le $Retries; $try++) {
        try {
            $resp = Invoke-WebRequest -Uri $Url -Headers @{ Range = "bytes=$have-$end" } `
                -OutFile $seg -PassThru -TimeoutSec 300
            if ($resp.StatusCode -ne 206) { throw "expected 206, got $($resp.StatusCode)" }
            $bytes = [System.IO.File]::ReadAllBytes($seg)
            $fs = [System.IO.File]::Open($part, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write)
            try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
            $ok = $true
            break
        } catch {
            Write-Host "[WARN] chunk at $have failed (try $try/$Retries): $($_.Exception.Message)" -ForegroundColor Yellow
            Start-Sleep -Seconds ([math]::Min(30, 3 * $try))
        } finally {
            Remove-Item $seg -Force -ErrorAction SilentlyContinue
        }
    }
    if (-not $ok) {
        $stall++
        if ($stall -ge 3) { throw "download stalled at $([math]::Round($have/1MB,2)) MB; re-run to resume" }
    } else { $stall = 0 }
    $now = (Get-Item $part).Length
    if ($now -gt $have) {
        Write-Host ("[INFO] {0,6:N2} / {1:N2} MB  ({2:N0}%)" -f ($now/1MB), ($total/1MB), (100*$now/$total)) -ForegroundColor DarkGray
    }
}

Move-Item $part $OutFile -Force
Write-Host "[ OK ] $OutFile $([math]::Round((Get-Item $OutFile).Length/1MB,1)) MB" -ForegroundColor Green

if ($Extract) {
    # The release zip ships include\ , bin64\ and lib64\ at its root (no top
    # folder), older zips wrap everything in one icu4c folder. Unpack into a
    # dedicated icu4c directory and then locate utypes.h either way, so the
    # printed path is always a valid -IcuRoot for build_cpu.ps1.
    $target = Join-Path $dir 'icu4c'
    if (Test-Path $target) { Remove-Item $target -Recurse -Force }
    Expand-Archive -LiteralPath $OutFile -DestinationPath $target -Force
    $root = $target
    if (-not (Test-Path (Join-Path $root 'include\unicode\utypes.h'))) {
        $inner = Join-Path $target 'icu4c'
        if (Test-Path (Join-Path $inner 'include\unicode\utypes.h')) { $root = $inner }
    }
    if (-not (Test-Path (Join-Path $root 'include\unicode\utypes.h'))) { throw "unpacked ICU has no include\unicode\utypes.h under $target" }
    Write-Host "[ OK ] extracted -> $root" -ForegroundColor Green
    Write-Host "[INFO] next: pwsh -File build_cpu.ps1 -IcuRoot `"$root`"" -ForegroundColor Gray
}
