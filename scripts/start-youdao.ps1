<#
.SYNOPSIS
    Launch Youdao Dict 8.10.8.0 with version pinning applied.

.DESCRIPTION
    Steps:
      1. verify the runtime is the complete 8.10.8.0 build
      2. run test-recovery.ps1 before touching shared user settings
      3. refuse to start if another copy is already running
      4. run protect-youdao.ps1 (config, updater ACL lock, registry, cleanup)
      5. launch YoudaoDict.exe
      6. start a hidden watchdog that keeps the pin in place while it runs

.PARAMETER RepoRoot
    Repo root. Defaults to the parent folder of this script.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot
)

$ErrorActionPreference = 'Stop'

if (-not $RepoRoot) {
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path

$exe = Join-Path $RepoRoot 'YoudaoDict.exe'
if (-not (Test-Path -LiteralPath $exe)) {
    throw "YoudaoDict.exe not found at $exe"
}
if ((Get-Item -LiteralPath $exe).VersionInfo.FileVersion -ne '8.10.8.0') {
    throw 'Expected YoudaoDict.exe version 8.10.8.0.'
}
$cef = Join-Path $RepoRoot '8.10.8.0\libcef.dll'
if (-not (Test-Path -LiteralPath $cef) -or (Get-Item -LiteralPath $cef).Length -ne 143979576) {
    throw 'Runtime missing or incomplete. Extract the full Release ZIP, or run git lfs pull.'
}

& (Join-Path $PSScriptRoot 'test-recovery.ps1') -RepoRoot $RepoRoot

$otherCopy = Get-Process YoudaoDict -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -ne $exe }
if ($otherCopy) {
    throw 'Another copy of Youdao Dict is running. Exit it before starting this folder.'
}

Write-Host 'Starting Youdao Dict 8.10.8.0 ...' -ForegroundColor Cyan

& (Join-Path $PSScriptRoot 'protect-youdao.ps1') -RepoRoot $RepoRoot

Start-Process -FilePath $exe -WorkingDirectory $RepoRoot

$watchScript = Join-Path $PSScriptRoot 'watch-youdao.ps1'
$watchArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -RepoRoot "{1}"' -f $watchScript, $RepoRoot
Start-Process -FilePath 'powershell.exe' -ArgumentList $watchArgs -WindowStyle Hidden | Out-Null

Write-Host 'Launched.' -ForegroundColor Green
