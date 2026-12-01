<#
.SYNOPSIS
    Pin Youdao Dict to 8.10.8.0 and block auto-upgrade.

.DESCRIPTION
    Applies, idempotently:
      1. config.ini -> AUTOUPDATE=0
      2. %LOCALAPPDATA%\Yodao\DeskDict\updaters -> a directory carrying a
         DENY ACE (create/delete) for the current user. This is the decisive
         lock: the updater cannot create its download folder and the folder
         cannot be removed to bypass the lock.
      3. HKCU\Software\Youdao\Dict\Install -> this folder
      4. Removes upgrade artifacts already downloaded (*.new, 11.x folders,
         updater staging) so a pending update cannot be applied on restart.

    Everything runs inside the current user profile; no admin rights.

    ASCII only: Windows PowerShell 5.1 reads script files with the ANSI code
    page and would mangle Chinese text.

.PARAMETER RepoRoot
    Repo root. Defaults to the parent folder of this script.

.PARAMETER Quiet
    Suppress progress output; only errors are shown.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\protect-youdao.ps1
#>
[CmdletBinding()]
param(
    [string]$RepoRoot,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'youdao-common.ps1')

function Say([string]$msg) {
    if (-not $Quiet) { Write-Host "  $msg" }
}

if (-not $RepoRoot) {
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path

if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot 'YoudaoDict.exe'))) {
    throw "YoudaoDict.exe not found under $RepoRoot"
}

if (-not $Quiet) { Write-Host "Pin Youdao Dict (repo: $RepoRoot)" }

# ---- Lock 1: config.ini AUTOUPDATE=0 ---------------------------------
$DeskDict = Get-YoudaoDeskDictPath
if (-not (Test-Path -LiteralPath $DeskDict)) {
    New-Item -ItemType Directory -Path $DeskDict -Force | Out-Null
}
if (Set-YoudaoAutoUpdateOff) { Say 'config.ini: AUTOUPDATE -> 0' } else { Say 'config.ini: AUTOUPDATE already 0' }

# ---- Lock 2: updaters directory with a DENY create/delete ACE --------
$Updaters = Get-YoudaoUpdatersPath
if (Reset-YoudaoUpdaterDirectory -Path $Updaters) { Say 'updaters: migrated legacy placeholder file' }
Set-YoudaoUpdaterLock -Path $Updaters | Out-Null
Say 'updaters: DENY create/delete lock enforced'

# ---- Lock 4: drop upgrade artifacts already on disk ------------------
$removed = Clear-YoudaoUpgradeArtifacts -Root $RepoRoot
if ($removed -gt 0) { Say "removed $removed stale upgrade artifact(s)" }

# ---- Lock 3: registry install path -----------------------------------
$regKey = 'HKCU:\Software\Youdao\Dict'
if (-not (Test-Path $regKey)) { New-Item -Path $regKey -Force | Out-Null }
$cur = (Get-ItemProperty -Path $regKey -ErrorAction SilentlyContinue).Install
if ($cur -ne $RepoRoot) {
    Set-ItemProperty -Path $regKey -Name 'Install' -Value $RepoRoot -Force
    Say "registry Install: '$cur' -> '$RepoRoot'"
}
else {
    Say 'registry Install: already points to this repo'
}

# ---- Housekeeping: keep shortcuts / startup / uninstall pointing here --
$uninstKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\' +
             [string]::new([char[]]@(0x7F51,0x6613,0x6709,0x9053,0x8BCD,0x5178))
if (Test-Path $uninstKey) {
    $uninstExe = Join-Path $RepoRoot 'uninst.exe'
    $p = Get-ItemProperty -LiteralPath $uninstKey
    if ($p.UninstallString -notlike "*$RepoRoot*") {
        Set-ItemProperty -LiteralPath $uninstKey -Name 'UninstallString' -Value ('"' + $uninstExe + '"') -Force
        Set-ItemProperty -LiteralPath $uninstKey -Name 'DisplayIcon' -Value ($RepoRoot + '\YoudaoDict.exe,0') -Force
        Say 'uninstall entry: repointed to this repo'
    }
}

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$runVal = (Get-ItemProperty -Path $runKey -ErrorAction SilentlyContinue).YoudaoDict
if ($runVal -and $runVal -notlike "*$RepoRoot*") {
    Set-ItemProperty -Path $runKey -Name 'YoudaoDict' -Value ('"' + (Join-Path $RepoRoot 'YoudaoDict.exe') + '" -hide -autostart') -Force
    Say 'startup entry: repointed to this repo'
}

if (-not $Quiet) {
    Write-Host 'Done. Version is pinned to 8.10.8.0.' -ForegroundColor Green
}
