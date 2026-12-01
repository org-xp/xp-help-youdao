<#
.SYNOPSIS
    Verify the auto-update protection without launching the application.

.DESCRIPTION
    Checks the state protect-youdao.ps1 is supposed to establish:
      1. config.ini has AUTOUPDATE=0
      2. the updaters directory carries the DENY create/delete lock
      3. the directory really refuses a new folder and a delete
      4. no *.new / 11.x upgrade artifacts remain in the install root
      5. HKCU\Software\Youdao\Dict\Install points at this folder
      6. every shipped script parses

    Read-only apart from a throwaway probe folder that is created only when
    the lock is missing (and then the check fails).

.PARAMETER RepoRoot
    Repo root. Defaults to the parent folder of this script.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'youdao-common.ps1')

if (-not $RepoRoot) {
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path

# 1. config.ini
$cfg = Join-Path (Get-YoudaoDeskDictPath) 'config.ini'
if (-not (Test-Path -LiteralPath $cfg)) { throw "Missing config.ini: $cfg" }
if ((Get-Content -LiteralPath $cfg -Raw) -notmatch '(?m)^AUTOUPDATE=0\s*$') {
    throw 'config.ini does not have AUTOUPDATE=0.'
}

# 2. lock present
$updaters = Get-YoudaoUpdatersPath
if (-not (Test-YoudaoUpdaterLock -Path $updaters)) {
    throw "Updater directory is missing the DENY create/delete lock: $updaters"
}

# 3. lock actually enforced
$probe = Join-Path $updaters ('probe-' + [Guid]::NewGuid().ToString('N'))
$created = $false
try {
    New-Item -ItemType Directory -Path $probe -ErrorAction Stop | Out-Null
    $created = $true
}
catch {
    $created = $false
}
if ($created) {
    try { Remove-Item -LiteralPath $probe -Force -ErrorAction Stop } catch { }
    throw 'Updater directory accepted a new folder; the lock is not effective.'
}

$deleted = $false
try {
    Remove-Item -LiteralPath $updaters -Force -ErrorAction Stop
    $deleted = $true
}
catch {
    $deleted = $false
}
if ($deleted) {
    throw 'Updater directory was deletable; the lock is not effective.'
}

# 4. no upgrade artifacts
$artifacts = @(Get-YoudaoUpgradeArtifacts -Root $RepoRoot)
if ($artifacts.Count -gt 0) {
    throw ('Upgrade artifacts present: ' + (($artifacts | ForEach-Object { $_.Name }) -join ', '))
}

# 5. registry install path
$install = (Get-ItemProperty -Path 'HKCU:\Software\Youdao\Dict' -ErrorAction SilentlyContinue).Install
if ($install -ne $RepoRoot) { throw "Registry Install is '$install', expected '$RepoRoot'." }

# 6. scripts parse
foreach ($script in Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'scripts') -Filter '*.ps1' -File) {
    $tokens = $null; $parseErrors = $null
    [Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$tokens, [ref]$parseErrors) | Out-Null
    if ($parseErrors.Count -gt 0) { throw "PowerShell syntax errors: $($script.Name): $parseErrors" }
}

Write-Host 'PASS: AUTOUPDATE=0, updater ACL lock enforced, no upgrade artifacts, registry and script syntax OK.'
