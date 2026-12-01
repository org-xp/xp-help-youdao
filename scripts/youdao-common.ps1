<#
.SYNOPSIS
    Shared helpers for pinning Youdao Dict to 8.10.8.0.

.DESCRIPTION
    Dot-sourced by protect-youdao.ps1, start-youdao.ps1, watch-youdao.ps1,
    test-recovery.ps1 and test-protection.ps1 so the update-blocking logic
    lives in exactly one place.

    The updater (YoudaoDictUpt.exe) is downloaded into
    %LOCALAPPDATA%\Yodao\DeskDict\updaters\<stamp>\ and then writes
    YoudaoDict.exe.new plus a new version folder into the install directory.
    The decisive lock is an explicit DENY ACE on that updaters directory that
    forbids the current user from creating entries or deleting the directory,
    so neither the download nor a later delete-and-recreate can happen.

    ASCII only: Windows PowerShell 5.1 reads script files with the ANSI code
    page and would mangle Chinese text.
#>

$script:YdUtf8 = New-Object System.Text.UTF8Encoding($false)

# Files inside the install root that an upgrade leaves behind.
$script:YdUpgradeFileFilter = '*.new'
# Version folders such as 11.3.30.0 or stable11.3.30.0 (8.10.8.0 is excluded).
$script:YdVersionFolderPattern = '^(stable)?\d+\.\d+\.\d+\.\d+$'
$script:YdPinnedVersion = '8.10.8.0'

function Get-YoudaoDeskDictPath {
    return (Join-Path $env:LOCALAPPDATA 'Yodao\DeskDict')
}

function Get-YoudaoUpdatersPath {
    return (Join-Path (Get-YoudaoDeskDictPath) 'updaters')
}

function Get-YoudaoCurrentUser {
    return [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
}

# Force config.ini AUTOUPDATE=0. Returns $true when the file was written.
function Set-YoudaoAutoUpdateOff {
    param([string]$ConfigPath)

    if (-not $ConfigPath) { $ConfigPath = Join-Path (Get-YoudaoDeskDictPath) 'config.ini' }

    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        $dir = Split-Path -Parent $ConfigPath
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($ConfigPath, "[DESKDICT]`r`nAUTOUPDATE=0`r`n", $script:YdUtf8)
        return $true
    }

    $raw = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8
    if ($raw -match '(?m)^AUTOUPDATE=0\s*$') { return $false }

    if ($raw -match '(?m)^AUTOUPDATE=') {
        # No "$" anchor: on CRLF files it does not match before "\r".
        $new = $raw -replace '(?m)^AUTOUPDATE=[^\r\n]*', 'AUTOUPDATE=0'
    }
    elseif ($raw -match '(?m)^\[DESKDICT\]\r?\n') {
        $new = $raw -replace '(?m)^(\[DESKDICT\]\r?\n)', "`$1AUTOUPDATE=0`r`n"
    }
    else {
        $new = "AUTOUPDATE=0`r`n" + $raw
    }

    if ($new -eq $raw) { return $false }
    [IO.File]::WriteAllText($ConfigPath, $new, $script:YdUtf8)
    return $true
}

# Upgrade artifacts left in the install root: *.new files and 11.x folders.
function Get-YoudaoUpgradeArtifacts {
    param([Parameter(Mandatory)][string]$Root)

    $items = New-Object System.Collections.Generic.List[object]
    Get-ChildItem -LiteralPath $Root -Filter $script:YdUpgradeFileFilter -File -Force -ErrorAction SilentlyContinue |
        ForEach-Object { $items.Add($_) }
    Get-ChildItem -LiteralPath $Root -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $script:YdVersionFolderPattern -and $_.Name -ne $script:YdPinnedVersion } |
        ForEach-Object { $items.Add($_) }
    return $items
}

# Remove upgrade artifacts. Returns how many were removed.
function Clear-YoudaoUpgradeArtifacts {
    param([Parameter(Mandatory)][string]$Root)

    $removed = 0
    foreach ($item in (Get-YoudaoUpgradeArtifacts -Root $Root)) {
        try {
            Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
            $removed++
        }
        catch { }
    }
    return $removed
}

function Stop-YoudaoUpdaterProcess {
    Get-Process -Name 'YoudaoDictUpt' -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
}

# True when the current user has a DENY ACE on the folder that blocks
# creating entries (WriteData) and deleting it (Delete).
function Test-YoudaoUpdaterLock {
    param([string]$Path)

    if (-not $Path) { $Path = Get-YoudaoUpdatersPath }
    if (-not (Test-Path -LiteralPath $Path)) { return $false }

    $me = Get-YoudaoCurrentUser
    $rights = [System.Security.AccessControl.FileSystemRights]
    foreach ($rule in (Get-Acl -LiteralPath $Path).Access) {
        if ($rule.AccessControlType -ne 'Deny' -or $rule.IdentityReference.Value -ne $me) { continue }
        $r = $rule.FileSystemRights
        if ((($r -band $rights::WriteData) -ne 0) -and (($r -band $rights::Delete) -ne 0)) { return $true }
    }
    return $false
}

# Remove our own DENY ACE so the directory can be cleaned or relocked.
function Clear-YoudaoUpdaterLock {
    param([string]$Path)

    if (-not $Path) { $Path = Get-YoudaoUpdatersPath }
    if (-not (Test-Path -LiteralPath $Path)) { return $false }

    $me = Get-YoudaoCurrentUser
    $rights = [System.Security.AccessControl.FileSystemRights]
    $acl = Get-Acl -LiteralPath $Path
    $changed = $false
    foreach ($rule in @($acl.Access)) {
        if ($rule.AccessControlType -ne 'Deny' -or $rule.IdentityReference.Value -ne $me) { continue }
        $r = $rule.FileSystemRights
        if ((($r -band $rights::WriteData) -ne 0) -or (($r -band $rights::AppendData) -ne 0)) {
            $null = $acl.RemoveAccessRule($rule)
            $changed = $true
        }
    }
    if ($changed) { Set-Acl -LiteralPath $Path -AclObject $acl }
    return $changed
}

# Apply the DENY ACE. Returns $true when it was newly applied.
function Set-YoudaoUpdaterLock {
    param([string]$Path)

    if (-not $Path) { $Path = Get-YoudaoUpdatersPath }
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
    if (Test-YoudaoUpdaterLock -Path $Path) { return $false }

    $me = Get-YoudaoCurrentUser
    & icacls $Path /deny "${me}:(OI)(CI)(WD,AD,D)" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls failed to lock $Path" }
    if (-not (Test-YoudaoUpdaterLock -Path $Path)) { throw "Updater lock verification failed for $Path" }
    return $true
}

# Make the updaters path a clean, locked directory. Handles the previous
# release's read-only placeholder file. Returns $true if it was migrated.
function Reset-YoudaoUpdaterDirectory {
    param([string]$Path)

    if (-not $Path) { $Path = Get-YoudaoUpdatersPath }
    $migrated = $false

    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (-not $item.PSIsContainer) {
            try { $item.IsReadOnly = $false } catch { }
            Remove-Item -LiteralPath $Path -Force
            $migrated = $true
        }
        else {
            Clear-YoudaoUpdaterLock -Path $Path | Out-Null
            Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue |
                ForEach-Object {
                    try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop } catch { }
                }
        }
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
    return $migrated
}
