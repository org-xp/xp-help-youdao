<#
.SYNOPSIS
    Watchdog: keep Youdao Dict 8.10.8.0 pinned while it runs.

.DESCRIPTION
    Second layer behind the ACL lock in protect-youdao.ps1, for the case
    where the program writes an upgrade artifact through some other path.
    While a YoudaoDict process runs, on each poll it:
      * forces config.ini AUTOUPDATE back to 0 if the program flips it
      * stops youdao's downloaded updater (YoudaoDictUpt.exe) if it starts
      * removes *.new packages and 11.x version folders from the install root
    Exits as soon as no YoudaoDict process is left.

    Started hidden by start-youdao.ps1. Safe to run more than once.

.PARAMETER RepoRoot
    Repo root. Defaults to the parent folder of this script.

.PARAMETER IntervalSeconds
    Poll interval. Defaults to 3 seconds.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot,
    [int]$IntervalSeconds = 3
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'youdao-common.ps1')

if (-not $RepoRoot) {
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path

# Give the launcher a moment to spawn the process.
Start-Sleep -Seconds 2

while (@(Get-Process -Name 'YoudaoDict' -ErrorAction SilentlyContinue).Count -gt 0) {
    Set-YoudaoAutoUpdateOff | Out-Null
    Stop-YoudaoUpdaterProcess
    Clear-YoudaoUpgradeArtifacts -Root $RepoRoot | Out-Null
    Start-Sleep -Seconds $IntervalSeconds
}
