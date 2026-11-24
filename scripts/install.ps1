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
        pwsh -File .\scripts\install.ps1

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
    (format: '<bucket>/<app>'). Additional entries: opencode-cli and
    opencode-desktop.

.EXAMPLE
    .\scripts\install.ps1

.EXAMPLE
    .\scripts\install.ps1 -SkipApps -SkipScoop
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

# ------------------------------------------------------------- version guard

# Runtime PS7 check instead of #Requires so 5.1 double-clicks stay readable.
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Host ''
    Write-Host 'install.ps1 requires PowerShell 7 (pwsh).' -ForegroundColor Red
    Write-Host "This window is running Windows PowerShell $($PSVersionTable.PSVersion)." -ForegroundColor Red
    Write-Host ''
    Write-Host 'Open PowerShell 7 yourself and run:' -ForegroundColor Yellow
    Write-Host '    pwsh -File .\scripts\install.ps1' -ForegroundColor Yellow
    Write-Host ''
    Start-Sleep -Seconds 20
    exit 1
}

# ---------------------------------------------------------------- settings

$ScriptRoot  = $PSScriptRoot
$RepoRoot    = Split-Path -Path $ScriptRoot -Parent
$ConfigRoot  = Join-Path $RepoRoot 'config'
$ScoopRoot   = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
$ScoopShims  = Join-Path $ScoopRoot 'shims'
$ScoopScript = Join-Path $ScoopShims 'scoop.ps1'

$AppsManifestPath = Join-Path $ConfigRoot 'apps.json'
if (-not (Test-Path -LiteralPath $AppsManifestPath)) {
    throw "App catalog manifest not found at '$AppsManifestPath'."
}
$AppsManifest = Get-Content -LiteralPath $AppsManifestPath -Raw | ConvertFrom-Json

$Buckets = @($AppsManifest.buckets | ForEach-Object { [string]$_ })

$PowerShellProfileGuid  = '{574e775e-4f2a-5b96-ac1e-a2962a402336}'
$WindowsTerminalConsole = '{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}'
$WindowsTerminalHost    = '{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}'

$DefaultApps = @($AppsManifest.apps | Where-Object { $_.default } | ForEach-Object { [string]$_.spec })

# -Apps on the command line replaces the default list. Accepts both
# -Apps main/git,extras/firefox and the single-string form used by -File.
if (-not $Apps -or $Apps.Count -eq 0) {
    $Apps = $DefaultApps
}
else {
    $Apps = $Apps | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

# ---------------------------------------------------------------- helpers

# Write-Step/Write-Info/Write-Ok/Write-Warn/Write-Fail, Test-IsAdministrator,
# Test-PathExists, Test-FileEqual, Get-DocumentsFolder and Copy-Tree are shared
# with backup.ps1 and debloat-app.ps1.
. (Join-Path $ScriptRoot 'common.ps1')

function Clear-MarkOfTheWeb {
    param([Parameter(Mandatory)][string[]] $Path)

    # 'Mark of the Web' (the Zone.Identifier stream) makes RemoteSigned refuse
    # unsigned files. A profile that came from a downloaded zip keeps that mark
    # and then fails to load, so every terminal opens with a red error.
    foreach ($item in $Path) {
        if (-not (Test-PathExists $item)) { continue }
        try {
            Unblock-File -LiteralPath $item -ErrorAction Stop
        }
        catch {
            Write-Warn "could not unblock ${item}: $($_.Exception.Message)"
        }
    }
}

function Repair-UserPath {
    # A PATH copied from an old machine (or old Windows profile) keeps entries
    # such as C:\Users\<old-user>\scoop\shims. Windows reports "The system
    # cannot find the path specified." when something walks those directories,
    # so drop entries that no longer exist and collapse duplicates.
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ([string]::IsNullOrWhiteSpace($userPath)) { return }

    $kept = [System.Collections.Generic.List[string]]::new()
    $removed = [System.Collections.Generic.List[string]]::new()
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
            $removed.Add($trimmed)
            continue
        }

        $seen[$key] = $true
        $kept.Add($trimmed)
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

function Set-UserExecutionPolicy {
    try {
        Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop
        Write-Ok 'execution policy: RemoteSigned (CurrentUser)'
    }
    catch {
        Write-Warn "could not set the execution policy: $($_.Exception.Message)"
    }
}

function Install-Scoop {
    if (Test-ScoopInstalled) {
        Write-Ok "Scoop already installed ($ScoopRoot)"
        return
    }

    if (Test-IsAdministrator) {
        throw 'Scoop must be installed from a NORMAL PowerShell window (not elevated). Open a new terminal without "Run as administrator" and try again.'
    }

    Write-Info 'downloading and running https://get.scoop.sh ...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    # Run the installer as its own script instead of Invoke-Expression: a throw
    # or exit inside it then cannot clobber this script's variables or abort the
    # bootstrap half-way.
    $installer = Join-Path $env:TEMP ('windots-scoop-{0}.ps1' -f [guid]::NewGuid().ToString('N'))
    try {
        Invoke-WebRequest -Uri 'https://get.scoop.sh' -OutFile $installer -UseBasicParsing
        # Unsigned download + RemoteSigned = blocked, so drop the mark first.
        Clear-MarkOfTheWeb @($installer)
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

function Install-OpenCodeCli {
    $npmCommand = Get-Command npm.cmd -ErrorAction SilentlyContinue
    $npmPath = if ($npmCommand) { $npmCommand.Source } else { $null }
    if (-not $npmPath) {
        if (-not (Test-ScoopInstalled)) {
            throw 'OpenCode CLI requires Node.js/npm. Install Node.js first or enable Scoop installation.'
        }
        Install-ScoopApp 'main/nodejs'
        $nodeDirectory = Join-Path $ScoopRoot 'apps\nodejs\current'
        $env:PATH = "$nodeDirectory;$ScoopShims;$env:PATH"
        $npmPath = Join-Path $nodeDirectory 'npm.cmd'
    }
    if (-not (Test-PathExists $npmPath)) {
        throw 'Node.js is installed, but npm.cmd was not found. Reopen PowerShell and try again.'
    }

    Write-Info 'installing OpenCode CLI from @opencode/cli ...'
    & $npmPath install --global '@opencode/cli'
    if ($LASTEXITCODE -ne 0) { throw "OpenCode CLI installation failed (npm exit $LASTEXITCODE)." }
    Write-Ok 'OpenCode CLI installed'
}

function Install-OpenCodeDesktop {
    $architecture = switch ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()) {
        'X64' { 'x64'; break }
        'Arm64' { 'arm64'; break }
        default { throw "OpenCode Desktop does not provide a Windows installer for '$($_)'." }
    }
    $uri = if ($architecture -eq 'arm64') {
        'https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-win-arm64.exe'
    } else {
        'https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-win-x64.exe'
    }
    $installer = Join-Path $env:TEMP ('opencode-desktop-{0}.exe' -f [guid]::NewGuid().ToString('N'))
    try {
        Write-Info "downloading OpenCode Desktop for Windows ($architecture) ..."
        Invoke-WebRequest -Uri $uri -OutFile $installer -ErrorAction Stop
        $signature = Get-AuthenticodeSignature -LiteralPath $installer
        if ($signature.Status -ne 'Valid') {
            throw "OpenCode Desktop installer signature is not valid: $($signature.Status)."
        }
        Unblock-File -LiteralPath $installer -ErrorAction Stop
        $process = Start-Process -FilePath $installer -Wait -PassThru
        if ($process.ExitCode -ne 0) { throw "OpenCode Desktop setup failed (exit $($process.ExitCode))." }
        Write-Ok 'OpenCode Desktop setup completed'
    }
    finally {
        if (Test-PathExists $installer) { Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue }
    }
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

function Install-WingetApp {
    param([Parameter(Mandatory)][string] $Spec)

    $id = $Spec.Substring(7).Trim()
    if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*\.[A-Za-z0-9._-]+$') {
        throw "Invalid winget package id '$id'."
    }

    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) {
        throw "Winget is not available; cannot install '$id'."
    }

    Write-Info "installing $id via winget ..."
    & $winget.Source install --exact --id $id --accept-package-agreements --accept-source-agreements
    # 0 = installed; -1978335189 (0x8A15002B) = already installed with no newer version.
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
        throw "winget install '$id' failed (exit $LASTEXITCODE)."
    }
    Write-Ok "$id installed (winget)"
}

function Install-AppList {
    $failures = [System.Collections.Generic.List[string]]::new()

    $scoopApps = @($Apps | Where-Object { $_ -notin @('opencode-cli', 'opencode-desktop') -and -not $_.StartsWith('winget:', [StringComparison]::OrdinalIgnoreCase) })
    if ($scoopApps.Count -gt 0) {
        # Scoop itself needs git (buckets) and 7zip (manifest extraction).
        foreach ($prerequisite in @('main/git', 'main/7zip')) {
            if (Test-ScoopAppInstalled $prerequisite) { continue }
            try { Install-ScoopApp $prerequisite }
            catch { $script:BootstrapFailed = $true; Write-Fail "prerequisite $prerequisite`: $($_.Exception.Message)" }
        }

        foreach ($bucket in (Get-RequiredBuckets)) {
            try { Add-ScoopBucket $bucket }
            catch { $failures.Add($bucket); Write-Fail $_.Exception.Message }
        }
    }

    foreach ($app in $Apps) {
        try {
            if ($app.StartsWith('winget:', [StringComparison]::OrdinalIgnoreCase)) {
                Install-WingetApp $app
                continue
            }
            switch ($app) {
                'opencode-cli' { Install-OpenCodeCli; continue }
                'opencode-desktop' { Install-OpenCodeDesktop; continue }
                default { Install-ScoopApp $app }
            }
        }
        catch { $failures.Add($app); Write-Fail $_.Exception.Message }
    }

    if ($failures.Count -gt 0) {
        $script:BootstrapFailed = $true
        Write-Warn ('some items failed: ' + ($failures -join ', '))
        Write-Warn 're-run this script to retry them.'
    }
}

# ---------------------------------------------------------------- dotfiles

function Restore-PowerShellConfig {
    if (-not (Test-PathExists $ConfigRoot)) {
        Write-Warn "no config folder at $ConfigRoot, skipping"
        return
    }

    $documents = Get-DocumentsFolder

    $targets = [ordered]@{
        'PowerShell' = Join-Path $documents 'PowerShell'
        'Neovim'     = Join-Path $env:LOCALAPPDATA 'nvim'
        'VSCode'     = Join-Path $env:APPDATA 'Code\User'
        'Git'        = $env:USERPROFILE
    }
    $wtLocalState = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
    if (Test-PathExists $wtLocalState) {
        $targets['WindowsTerminal'] = $wtLocalState
    }

    # A script block runs in its own scope, so the counters travel as a
    # hashtable (mutated by reference) instead of as plain variables.
    $stats = @{ Restored = 0; Failed = 0 }

    foreach ($name in $targets.Keys) {
        $source = Join-Path $ConfigRoot $name
        if (-not (Test-PathExists $source)) { continue }

        $excludePattern = if ($name -eq 'VSCode') { '^(extensions\.txt|\.gitkeep)$' } else { '^\.gitkeep$' }
        $pendingFiles = @(Get-ChildItem -LiteralPath $source -File -Recurse | Where-Object { $_.Name -notmatch $excludePattern })
        if ($pendingFiles.Count -eq 0) { continue }

        $target = $targets[$name]
        Write-Info "$name -> $target"

        Copy-Tree -Source $source -Target $target -Exclude $excludePattern -Action {
            param($file, $relative, $destination)

            # A profile restored from a downloaded zip keeps its 'Mark of the
            # Web'; RemoteSigned would then refuse to load it.
            Clear-MarkOfTheWeb @($destination)

            try {
                $exists = Test-PathExists $destination

                if ($exists -and (Test-FileEqual $destination $file.FullName)) {
                    Write-Ok "$relative up to date"
                    return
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
                        $stats.Restored++
                        return
                    }
                    catch {
                        Write-Warn "cannot link $relative ($($_.Exception.Message)); copying instead"
                    }
                }

                Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
                Write-Ok "$relative restored"
                $stats.Restored++
            }
            catch {
                $stats.Failed++
                Write-Fail "${relative}: $($_.Exception.Message)"
            }
        }
    }

    if ($stats.Failed -gt 0) {
        Write-Warn "$($stats.Failed) file(s) could not be restored; re-run this script to retry them."
    }
    Write-Info "$($stats.Restored) file(s) restored"
}

# ---------------------------------------------------------------- terminal

function Set-TerminalDefaults {
    $settingsPath = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'

    if (-not (Test-PathExists $settingsPath)) {
        Write-Info 'Windows Terminal is not installed, skipping its settings'
    }
    else {
        try {
            $text = Get-Content -LiteralPath $settingsPath -Raw
            $pattern = '("defaultProfile"\s*:\s*")[^"]*(")'
            if ($text -notmatch $pattern) {
                Write-Warn "no defaultProfile key in ${settingsPath}: leaving it alone"
            }
            else {
                $updated = [regex]::Replace($text, $pattern, "`${1}$PowerShellProfileGuid`${2}")
                if ($updated -eq $text) {
                    Write-Ok 'Windows Terminal already opens PowerShell 7 by default'
                }
                else {
                    Set-Content -LiteralPath $settingsPath -Value $updated -NoNewline -Encoding utf8
                    Write-Ok 'Windows Terminal now opens PowerShell 7 by default'
                }
            }
        }
        catch {
            Write-Warn "could not update the Windows Terminal settings: $($_.Exception.Message)"
        }
    }

    $startupKey = 'HKCU:\Console\%%Startup'
    try {
        if (-not (Test-PathExists $startupKey)) {
            [void](New-Item -Path $startupKey -Force)
        }

        $startup = Get-Item -LiteralPath $startupKey -ErrorAction SilentlyContinue
        $currentConsole = if ($startup) { $startup.GetValue('DelegationConsole') } else { $null }
        $currentHost = if ($startup) { $startup.GetValue('DelegationTerminal') } else { $null }
        if ($currentConsole -eq $WindowsTerminalConsole -and
            $currentHost -eq $WindowsTerminalHost) {
            Write-Ok 'Windows Terminal is already the default terminal application'
        }
        else {
            Set-ItemProperty -LiteralPath $startupKey -Name 'DelegationConsole' -Value $WindowsTerminalConsole
            Set-ItemProperty -LiteralPath $startupKey -Name 'DelegationTerminal' -Value $WindowsTerminalHost
            Write-Ok 'Windows Terminal is now the default terminal application'
        }
    }
    catch {
        Write-Warn "could not set the default terminal application: $($_.Exception.Message)"
    }
}

function Set-ScriptRunner {
    $pwshPath = @(
        (Join-Path $ScoopShims 'pwsh.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'),
        'C:\Program Files\PowerShell\7\pwsh.exe'
    ) | Where-Object { Test-PathExists $_ } | Select-Object -First 1

    if (-not $pwshPath) {
        Write-Warn 'PowerShell 7 was not found, leaving the .ps1 association alone'
        return
    }

    $verbKey = 'HKCU:\Software\Classes\SystemFileAssociations\.ps1\Shell\Windows.PowerShell.Run\Command'
    $progId = 'Microsoft.PowerShellScript.1'
    $progIdKey = "HKCU:\Software\Classes\$progId"
    $openKey = "$progIdKey\shell\open\command"
    $extensionKey = 'HKCU:\Software\Classes\.ps1'
    $expected = '"{0}" -NoLogo -File "%1"' -f $pwshPath

    try {
        $changed = 0

        $verbEntry = Get-Item -LiteralPath $verbKey -ErrorAction SilentlyContinue
        $current = if ($verbEntry) { $verbEntry.GetValue('') } else { $null }
        if ($current -eq $expected) {
            Write-Info '.ps1 context menu already runs PowerShell 7'
        }
        else {
            if (-not (Test-PathExists $verbKey)) {
                [void](New-Item -Path $verbKey -Force)
            }

            Set-Item -LiteralPath $verbKey -Value $expected
            $changed++
        }

        # Double-click has no association on a stock Windows install, so register a
        # per-user ProgId for .ps1 and make it the default handler.
        $associations = @(
            @{ Path = $progIdKey; Value = 'PowerShell Script' }
            @{ Path = $openKey; Value = $expected }
            @{ Path = $extensionKey; Value = $progId }
        )

        foreach ($association in $associations) {
            $path = $association.Path
            $value = $association.Value

            if (-not (Test-PathExists $path)) {
                [void](New-Item -Path $path -Force)
            }

            $entry = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
            $existing = if ($entry) { $entry.GetValue('') } else { $null }
            if ($existing -eq $value) {
                continue
            }

            Set-Item -LiteralPath $path -Value $value
            $changed++
        }

        if ($changed -eq 0) {
            Write-Ok '.ps1 files already run with PowerShell 7'
        }
        else {
            Write-Ok '.ps1 files now run with PowerShell 7'
        }
    }
    catch {
        Write-Warn "could not point .ps1 files at PowerShell 7: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------- summary

function Write-Summary {
    Write-Step 'Summary'

    $checks = [ordered]@{
        scoop    = @((Join-Path $ScoopShims 'scoop.cmd'))
        git      = @((Join-Path $ScoopShims 'git.exe'))
        node     = @((Join-Path $ScoopShims 'node.exe'), (Join-Path $ScoopRoot 'apps\nodejs\current\node.exe'))
        npm      = @((Join-Path $ScoopShims 'npm.cmd'), (Join-Path $ScoopRoot 'apps\nodejs\current\npm.cmd'))
        python   = @(
            (Join-Path $ScoopShims 'python.exe'),
            (Join-Path $ScoopRoot 'apps\python\current\python.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python*\python.exe')
        )
        code     = @((Join-Path $ScoopRoot 'apps\vscode\current\bin\code.cmd'))
        subl     = @((Join-Path $ScoopShims 'subl.exe'))
        nvim     = @(
            (Join-Path $ScoopShims 'nvim.exe'),
            (Join-Path $ScoopRoot 'apps\neovim\current\bin\nvim.exe')
        )
        'antigravity-ide' = @(
            (Join-Path $ScoopShims 'antigravity-ide.cmd'),
            (Join-Path $ScoopRoot 'apps\antigravity-ide\current\bin\antigravity-ide.cmd'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity\Antigravity.exe')
        )
        pwsh     = @(
            (Join-Path $ScoopShims 'pwsh.exe'),
            (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'),
            'C:\Program Files\PowerShell\7\pwsh.exe'
        )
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
Write-Host "repo: $RepoRoot"

$script:BootstrapFailed = $false

Write-Step 'Setting the user execution policy'
Set-UserExecutionPolicy

Write-Step 'Repairing the user environment'
Repair-UserPath
Repair-UserEnvironment

if (-not $SkipScoop) {
    Install-Scoop
}

if (-not $SkipApps) {
    $needsScoop = @($Apps | Where-Object { $_ -notin @('opencode-cli', 'opencode-desktop') -and -not $_.StartsWith('winget:', [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    if (-not (Test-ScoopInstalled) -and $needsScoop) {
        Write-Warn 'Scoop is missing (-SkipScoop was used); skipping the app list.'
    }
    else {
        Write-Step 'Installing selected apps'
        Install-AppList
    }
}

if (-not $SkipConfig) {
    Write-Step 'Restoring PowerShell configuration'
    Restore-PowerShellConfig
}

Write-Step 'Pointing Windows Terminal at PowerShell 7'
Set-TerminalDefaults

Write-Step 'Making .ps1 files run with PowerShell 7'
Set-ScriptRunner

Write-Summary

if ($script:BootstrapFailed) { exit 1 }
exit 0
