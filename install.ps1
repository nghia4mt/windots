#Requires -Version 7.0

<#
.SYNOPSIS
    One-shot bootstrap for a fresh Windows install.

.DESCRIPTION
    Idempotent: it can be run again at any time without breaking anything.

    Steps
      1. Repair the user environment (drop PATH entries and dev variables
         that point at a folder from an old machine/user).
      2. Install Scoop (per-user, no admin rights needed).
      3. Add the buckets required by the app list.
      4. Install the Scoop apps listed in $Apps (Sublime Text 4, Node.js,
         VS Code, Python, ...).
      5. Restore the PowerShell 7 profile/config stored in .\config.

    Requires PowerShell 7 (tested with 7.6.9); Windows PowerShell 5.1 is no
    longer used.

    Run it from a NORMAL (non elevated) PowerShell 7 window:
        pwsh -File .\install.ps1

.PARAMETER SkipScoop
    Do not install/verify Scoop.

.PARAMETER SkipApps
    Do not install the apps from $Apps.

.PARAMETER SkipConfig
    Do not restore the PowerShell configuration from .\config.

.PARAMETER SymlinkConfig
    Create symbolic links instead of copying the profiles. Requires Developer
    Mode or an elevated shell; falls back to copying if linking fails.

.PARAMETER Apps
    Replace the default app list, e.g. -Apps main/git,extras/firefox
    (format: '<bucket>/<app>').

.EXAMPLE
    .\install.ps1

.EXAMPLE
    .\install.ps1 -SkipApps -SkipScoop
    # only restore the PowerShell configuration
#>

[CmdletBinding()]
param(
    [switch] $SkipScoop,
    [switch] $SkipApps,
    [switch] $SkipConfig,
    [switch] $SymlinkConfig,
    [string[]] $Apps
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# ---------------------------------------------------------------- settings

$ScriptRoot  = $PSScriptRoot
$ConfigRoot  = Join-Path $ScriptRoot 'config'
$ScoopRoot   = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
$ScoopShims  = Join-Path $ScoopRoot 'shims'
$ScoopScript = Join-Path $ScoopShims 'scoop.ps1'

# Where the old bootstrap wrote its opencode-v1 shims; cleaned up below.
$LegacyBinDir = Join-Path $env:USERPROFILE '.local\bin'

# Buckets that must exist before installing $Apps.
$Buckets = @('extras', 'nerd-fonts', 'versions')

# Format: '<bucket>/<app>'. Comment an entry out if you do not want it.
$DefaultApps = @(
    # base tooling used by Scoop itself and by this script
    'main/git'
    'main/7zip'
    'main/aria2'
    'main/dark'
    'main/lessmsi'
    'main/innounp'

    # requested apps
    'extras/sublime-text'       # Sublime Text 4
    'main/nodejs-lts'           # Node.js LTS (npm included)
    'extras/vscode'             # Visual Studio Code
    'extras/googlechrome'       # Google Chrome (stable)
    'main/python'               # Python
    'extras/telegram'           # Telegram Desktop (portable, persists tdata)
    'extras/discord'            # Discord (portable wrapper, persists data/log)
    'versions/opencode2'          # opencode CLI (v2)
    'versions/opencode2-desktop'  # opencode desktop app (v2)

    # quality of life
    'main/scoop-search'         # fast `scoop search`
    'extras/scoop-completion'   # tab completion for scoop
    'nerd-fonts/JetBrainsMono-NF'
)

# -Apps on the command line replaces the default list. Accepts both
# -Apps main/git,extras/firefox and the single-string form used by -File.
if (-not $Apps -or $Apps.Count -eq 0) {
    $Apps = $DefaultApps
}
else {
    $Apps = $Apps | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

# ---------------------------------------------------------------- helpers

function Write-Step {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host ''
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Info {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    $Message" -ForegroundColor Gray
}

function Write-Ok {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [ok]   $Message" -ForegroundColor Green
}

function Write-Warn {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [warn] $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [fail] $Message" -ForegroundColor Red
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-PathExists {
    param([Parameter(Mandatory)][string] $Path)
    return [bool](Test-Path -LiteralPath $Path)
}

function Test-FileEqual {
    param(
        [Parameter(Mandatory)][string] $First,
        [Parameter(Mandatory)][string] $Second
    )
    $a = Get-FileHash -LiteralPath $First -Algorithm SHA256
    $b = Get-FileHash -LiteralPath $Second -Algorithm SHA256
    return ($a.Hash -eq $b.Hash)
}

function Repair-UserPath {
    # A PATH copied from an old machine (or old Windows profile) keeps entries
    # such as C:\Users\<old-user>\scoop\shims. Windows reports "The system
    # cannot find the path specified." when something walks those directories,
    # so drop entries that no longer exist and collapse duplicates.
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ([string]::IsNullOrWhiteSpace($userPath)) { return }

    $kept = @()
    $removed = @()
    $seen = @{}

    foreach ($entry in ($userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        $trimmed = $entry.Trim()
        $key = $trimmed.TrimEnd('\').ToLowerInvariant()

        $missing = $false
        if ($trimmed -notmatch '%' -and $trimmed -notmatch '\*') {
            $expanded = [Environment]::ExpandEnvironmentVariables($trimmed)
            $missing = -not (Test-Path -LiteralPath $expanded)
        }

        if ($missing -or $seen.ContainsKey($key)) {
            $removed += $trimmed
            continue
        }

        $seen[$key] = $true
        $kept += $trimmed
    }

    if ($removed.Count -eq 0) {
        Write-Ok 'user PATH has no stale entries'
        return
    }

    [Environment]::SetEnvironmentVariable('Path', ($kept -join ';'), 'User')

    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if ([string]::IsNullOrWhiteSpace($machinePath)) {
        $env:PATH = ($kept -join ';')
    }
    else {
        $env:PATH = "$machinePath;" + ($kept -join ';')
    }

    foreach ($entry in $removed) { Write-Info "removed from PATH: $entry" }
    Write-Ok "user PATH cleaned ($($removed.Count) stale/duplicate entries removed)"
}

function Repair-UserEnvironment {
    # Dev tools often read JAVA_HOME / GHIDRA_INSTALL_DIR / ... and fail with
    # "The system cannot find the path specified." when they point at a folder
    # from an old machine. Only these well-known variables are checked.
    $names = @(
        'JAVA_HOME'
        'GHIDRA_INSTALL_DIR'
        'MAVEN_HOME'
        'M2_HOME'
        'GRADLE_HOME'
        'ANDROID_HOME'
        'ANDROID_SDK_ROOT'
        'NVM_HOME'
        'NVM_SYMLINK'
    )

    $removed = 0
    foreach ($name in $names) {
        $value = [Environment]::GetEnvironmentVariable($name, 'User')
        if ($null -eq $value) { continue }

        if (-not [string]::IsNullOrWhiteSpace($value)) {
            $expanded = [Environment]::ExpandEnvironmentVariables($value)
            if (Test-Path -LiteralPath $expanded) { continue }
        }

        [Environment]::SetEnvironmentVariable($name, $null, 'User')
        Remove-Item -Path "Env:$name" -ErrorAction SilentlyContinue
        Write-Info "removed stale $name=$value"
        $removed++
    }

    if ($removed -eq 0) {
        Write-Ok 'user environment has no stale dev variables'
    }
    else {
        Write-Ok "removed $removed stale user environment variable(s)"
    }
}

# ---------------------------------------------------------------- scoop

function Test-ScoopInstalled {
    return (Test-PathExists $ScoopScript)
}

function Install-Scoop {
    if (Test-ScoopInstalled) {
        Write-Ok "Scoop already installed ($ScoopRoot)"
        return
    }

    if (Test-IsAdministrator) {
        throw 'Scoop must be installed from a NORMAL PowerShell window (not elevated). Open a new terminal without "Run as administrator" and try again.'
    }

    try {
        Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop
        Write-Ok 'execution policy: RemoteSigned (CurrentUser)'
    }
    catch {
        Write-Warn "could not set execution policy: $($_.Exception.Message)"
    }

    Write-Info 'downloading and running https://get.scoop.sh ...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    # Run the installer as its own script instead of Invoke-Expression: a throw
    # or exit inside it then cannot clobber this script's variables or abort the
    # bootstrap half-way.
    $installer = Join-Path $env:TEMP ('windots-scoop-{0}.ps1' -f [guid]::NewGuid().ToString('N'))
    try {
        Invoke-WebRequest -Uri 'https://get.scoop.sh' -OutFile $installer -UseBasicParsing
        & $installer
    }
    finally {
        if (Test-PathExists $installer) { Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue }
    }

    if (-not (Test-ScoopInstalled)) {
        throw "Scoop installation failed: '$ScoopScript' was not created."
    }
    Write-Ok "Scoop installed ($ScoopRoot)"
}

function Add-ScoopBucket {
    param([Parameter(Mandatory)][string] $Bucket)

    $bucketDir = Join-Path $ScoopRoot "buckets\$Bucket"
    if (Test-PathExists $bucketDir) {
        Write-Ok "bucket '$Bucket' already present"
        return
    }

    Write-Info "adding bucket '$Bucket' ..."
    & $ScoopScript bucket add $Bucket
    if (-not (Test-PathExists $bucketDir)) {
        throw "could not add bucket '$Bucket'."
    }
    Write-Ok "bucket '$Bucket' added"
}

function Test-ScoopAppInstalled {
    param([Parameter(Mandatory)][string] $App)

    $name = ($App -split '/')[-1]
    return (Test-PathExists (Join-Path $ScoopRoot "apps\$name\current"))
}

function Install-ScoopApp {
    param([Parameter(Mandatory)][string] $App)

    $name = ($App -split '/')[-1]

    if (Test-ScoopAppInstalled $App) {
        Write-Ok "$name already installed"
        return
    }

    Write-Info "installing $App ..."
    & $ScoopScript install $App

    if (-not (Test-ScoopAppInstalled $App)) {
        throw "$name did not install correctly"
    }
    Write-Ok "$name installed"
}

function Test-SystemChrome {
    # Chrome installed by Google's own installer (Program Files / LocalAppData)
    $candidates = @()
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe') }
    $programFilesX86 = ${env:ProgramFiles(x86)}
    if ($programFilesX86) { $candidates += (Join-Path $programFilesX86 'Google\Chrome\Application\chrome.exe') }
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe') }

    foreach ($candidate in $candidates) {
        if (Test-PathExists $candidate) { return $true }
    }
    return $false
}

function Get-RequiredBuckets {
    # Buckets come from the app list itself, so an `-Apps` entry from another
    # bucket works without editing $Buckets.
    $required = @($Buckets)
    foreach ($app in $Apps) {
        if ($app -match '^([^/]+)/') { $required += $Matches[1] }
    }
    return ($required | Select-Object -Unique)
}

function Install-AppList {
    $failures = @()

    # Scoop itself needs git (buckets) and 7zip (manifest extraction).
    foreach ($prerequisite in @('main/git', 'main/7zip')) {
        if (Test-ScoopAppInstalled $prerequisite) { continue }
        try { Install-ScoopApp $prerequisite }
        catch { Write-Fail "prerequisite $prerequisite`: $($_.Exception.Message)" }
    }

    foreach ($bucket in (Get-RequiredBuckets)) {
        try { Add-ScoopBucket $bucket }
        catch { $failures += $bucket; Write-Fail $_.Exception.Message }
    }

    foreach ($app in $Apps) {
        if ($app -like '*/googlechrome' -and -not (Test-ScoopAppInstalled $app) -and (Test-SystemChrome)) {
            Write-Ok 'Google Chrome already installed (system-wide), skipping the Scoop copy'
            continue
        }
        try { Install-ScoopApp $app }
        catch { $failures += $app; Write-Fail $_.Exception.Message }
    }

    if ($failures.Count -gt 0) {
        Write-Warn ('some items failed: ' + ($failures -join ', '))
        Write-Warn 're-run this script to retry them.'
    }
}

function Remove-LegacyAgentInstall {
    # The old bootstrap installed opencode v1 (and an earlier agent harness)
    # and wrote its own wrappers into $LegacyBinDir. opencode v2 ships the same
    # 'opencode.exe' shim name, so v1 must go first or the later uninstall of
    # v1 removes the v2 shim. Failures are reported, never thrown.

    foreach ($legacyApp in @('opencode', 'opencode-desktop')) {
        if (-not (Test-ScoopAppInstalled $legacyApp)) { continue }

        Write-Warn "legacy opencode v1 package '$legacyApp' found; uninstalling it"
        try {
            & $ScoopScript uninstall $legacyApp
        }
        catch {
            Write-Warn "could not uninstall '${legacyApp}': $($_.Exception.Message)"
            continue
        }

        if (Test-ScoopAppInstalled $legacyApp) {
            Write-Warn "'$legacyApp' is still installed; run 'scoop uninstall $legacyApp' by hand"
        }
        else {
            Write-Ok "removed legacy package '$legacyApp'"
        }
    }

    # Both packages own 'opencode.exe', so uninstalling v1 takes the shared shim
    # with it. Rebuild the v2 shims when the v2 CLI is already installed, since
    # Install-AppList would otherwise skip it and leave no 'opencode' command.
    if (Test-ScoopAppInstalled 'opencode2') {
        try {
            & $ScoopScript reset opencode2 | Out-Null
            Write-Ok 'rebuilt the opencode v2 shims'
        }
        catch {
            Write-Warn "could not rebuild the opencode v2 shims: $($_.Exception.Message)"
        }
    }

    if (-not (Test-PathExists $LegacyBinDir)) {
        Write-Ok 'no legacy shim folder to clean'
        return
    }

    foreach ($shim in @('dsh.cmd', 'dsh', 'opencode.cmd', 'opencode')) {
        $path = Join-Path $LegacyBinDir $shim
        if (-not (Test-PathExists $path)) { continue }
        try {
            Remove-Item -LiteralPath $path -Force
            Write-Ok "removed legacy shim $shim"
        }
        catch {
            Write-Warn "could not remove '${path}': $($_.Exception.Message)"
        }
    }

    # Only drop the folder when it is empty: anything else there is not ours.
    $remaining = @(Get-ChildItem -LiteralPath $LegacyBinDir -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        try {
            Remove-Item -LiteralPath $LegacyBinDir -Force
            Write-Ok "removed empty legacy shim folder $LegacyBinDir"
        }
        catch {
            Write-Warn "could not remove $LegacyBinDir`: $($_.Exception.Message)"
        }
    }
    else {
        Write-Info "kept $LegacyBinDir (it still holds $($remaining.Count) other item(s))"
    }
}

# ---------------------------------------------------------------- dotfiles

function Restore-PowerShellConfig {
    if (-not (Test-PathExists $ConfigRoot)) {
        Write-Warn "no config folder at $ConfigRoot, skipping"
        return
    }

    $documents = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($documents)) {
        $documents = Join-Path $env:USERPROFILE 'Documents'
    }

    $targets = [ordered]@{
        'PowerShell' = Join-Path $documents 'PowerShell'   # PowerShell 7 only
    }

    $restored = 0
    $failed   = 0

    foreach ($name in $targets.Keys) {
        $source = Join-Path $ConfigRoot $name
        if (-not (Test-PathExists $source)) { continue }

        $target = $targets[$name]
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        Write-Info "$name -> $target"

        $files = Get-ChildItem -LiteralPath $source -File -Recurse
        foreach ($file in $files) {
            $relative = $file.FullName.Substring($source.Length).TrimStart('\')
            $destination = Join-Path $target $relative
            $destinationDir = Split-Path -Parent $destination
            if ($destinationDir) { New-Item -ItemType Directory -Path $destinationDir -Force | Out-Null }

            try {
                $exists = Test-PathExists $destination

                if ($exists -and (Test-FileEqual $destination $file.FullName)) {
                    Write-Ok "$relative up to date"
                    continue
                }

                # Save the live file before replacing it in both modes: a failed
                # symlink must never leave the user without the original.
                if ($exists) {
                    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                    $backup = "$destination.bak.$stamp"
                    Copy-Item -LiteralPath $destination -Destination $backup -Force
                    Write-Warn "existing $relative saved as $(Split-Path -Leaf $backup)"
                }

                if ($SymlinkConfig) {
                    if ($exists) { Remove-Item -LiteralPath $destination -Force }
                    try {
                        New-Item -ItemType SymbolicLink -Path $destination -Target $file.FullName -Force | Out-Null
                        Write-Ok "linked $relative"
                        $restored++
                        continue
                    }
                    catch {
                        Write-Warn "cannot link $relative ($($_.Exception.Message)); copying instead"
                    }
                }

                Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
                Write-Ok "$relative restored"
                $restored++
            }
            catch {
                $failed++
                Write-Fail "${relative}: $($_.Exception.Message)"
            }
        }
    }

    if ($failed -gt 0) {
        Write-Warn "$failed file(s) could not be restored; re-run this script to retry them."
    }
    Write-Info "$restored file(s) restored"
}

# ---------------------------------------------------------------- summary

function Write-Summary {
    Write-Step 'Summary'

    $checks = [ordered]@{
        scoop    = @((Join-Path $ScoopShims 'scoop.cmd'))
        git      = @((Join-Path $ScoopShims 'git.exe'))
        node     = @((Join-Path $ScoopShims 'node.exe'), (Join-Path $ScoopRoot 'apps\nodejs-lts\current\node.exe'))
        npm      = @((Join-Path $ScoopShims 'npm.cmd'), (Join-Path $ScoopRoot 'apps\nodejs-lts\current\npm.cmd'))
        python   = @(
            (Join-Path $ScoopShims 'python.exe'),
            (Join-Path $ScoopRoot 'apps\python\current\python.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python*\python.exe')
        )
        code     = @((Join-Path $ScoopRoot 'apps\vscode\current\bin\code.cmd'))
        chrome   = @(
            (Join-Path $ScoopShims 'chrome.exe'),
            (Join-Path $ScoopRoot 'apps\googlechrome\current\chrome.exe'),
            (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe')
        )
        subl     = @((Join-Path $ScoopShims 'subl.exe'))
        opencode = @((Join-Path $ScoopShims 'opencode.exe'))
    }

    foreach ($name in $checks.Keys) {
        $found = $false
        foreach ($path in $checks[$name]) {
            $exists = if ($path -match '\*') { [bool](Test-Path -Path $path) } else { Test-PathExists $path }
            if ($exists) { $found = $true; break }
        }
        if ($found) { Write-Ok $name } else { Write-Warn "$name not available yet" }
    }

    Write-Host ''
    Write-Host 'Done. Open a NEW terminal so the updated PATH is loaded.' -ForegroundColor Cyan
    if (-not $SkipConfig) {
        Write-Host 'PowerShell profiles were restored from the repo; restart the terminal to load them.' -ForegroundColor Cyan
    }
}

# ---------------------------------------------------------------- main

Write-Host 'Windots bootstrap' -ForegroundColor White
Write-Host "repo: $ScriptRoot"

Write-Step 'Repairing the user environment'
Repair-UserPath
Repair-UserEnvironment

if (-not $SkipScoop) {
    Install-Scoop
}

if (-not $SkipApps) {
    if (-not (Test-ScoopInstalled)) {
        Write-Warn 'Scoop is missing (-SkipScoop was used); skipping the app list.'
    }
    else {
        Write-Step 'Removing legacy opencode v1 leftovers'
        Remove-LegacyAgentInstall
        Write-Step 'Installing apps via Scoop'
        Install-AppList
    }
}

if (-not $SkipConfig) {
    Write-Step 'Restoring PowerShell configuration'
    Restore-PowerShellConfig
}

Write-Summary
