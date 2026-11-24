#Requires -Version 7.0
<#
.SYNOPSIS
    Environment health check (doctor), startup audit, and Scoop/Winget maintenance utility.
#>

[CmdletBinding()]
param(
    [switch] $UpdateScoop,
    [switch] $CleanupScoop,
    [switch] $UpdateWinget,
    [switch] $ReinstallEdge
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')

$ScoopRoot   = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
$ScoopShims  = Join-Path $ScoopRoot 'shims'
$ScoopScript = Join-Path $ScoopShims 'scoop.ps1'

$script:Warnings = 0
$script:Failures = 0

function Find-MicrosoftEdgePath {
    foreach ($candidate in @(
            (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
            (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
        )) {
        if (-not [string]::IsNullOrWhiteSpace($candidate) -and (Test-PathExists $candidate)) {
            return $candidate
        }
    }
    return $null
}

function Invoke-DoctorChecks {
    Write-Step 'Checking PowerShell & execution policy'
    Write-Ok "PowerShell $($PSVersionTable.PSVersion)"
    $policy = Get-ExecutionPolicy -Scope CurrentUser
    if ($policy -in @('RemoteSigned', 'Unrestricted', 'Bypass')) {
        Write-Ok "CurrentUser execution policy: $policy"
    }
    else {
        Write-Warn "CurrentUser execution policy is '$policy' (recommended: RemoteSigned)"
        $script:Warnings++
    }

    Write-Step 'Checking user PATH & dev variables'
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $stalePaths = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($userPath)) {
        foreach ($entry in ($userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
            $trimmed = $entry.Trim()
            if ($trimmed -notmatch '%' -and $trimmed -notmatch '\*') {
                if (-not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($trimmed)))) {
                    $stalePaths.Add($trimmed)
                }
            }
        }
    }
    if ($stalePaths.Count -eq 0) {
        Write-Ok 'user PATH has no missing directories'
    }
    else {
        foreach ($p in $stalePaths) { Write-Warn "stale PATH entry: $p" }
        $script:Warnings += $stalePaths.Count
    }

    foreach ($varName in @('JAVA_HOME', 'MAVEN_HOME', 'GRADLE_HOME', 'ANDROID_HOME', 'NVM_HOME')) {
        $val = [Environment]::GetEnvironmentVariable($varName, 'User')
        if ([string]::IsNullOrWhiteSpace($val)) { continue }
        if (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($val))) {
            Write-Ok "$varName -> $val"
        }
        else {
            Write-Warn "stale $varName -> $val"
            $script:Warnings++
        }
    }

    Write-Step 'Checking core tools & editors'
    $tools = [ordered]@{
        scoop             = @((Join-Path $ScoopShims 'scoop.cmd'))
        winget            = @('winget.exe')
        git               = @('git.exe', (Join-Path $ScoopShims 'git.exe'))
        node              = @('node.exe', (Join-Path $ScoopShims 'node.exe'))
        npm               = @('npm.cmd', (Join-Path $ScoopShims 'npm.cmd'))
        python            = @('python.exe', (Join-Path $ScoopShims 'python.exe'))
        code              = @('code.cmd', (Join-Path $ScoopRoot 'apps\vscode\current\bin\code.cmd'))
        subl              = @('subl.exe', (Join-Path $ScoopShims 'subl.exe'))
        nvim              = @('nvim.exe', (Join-Path $ScoopShims 'nvim.exe'))
        'antigravity-ide' = @('antigravity-ide.cmd', (Join-Path $ScoopShims 'antigravity-ide.cmd'), (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity\Antigravity.exe'))
        msedge            = @((Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'), (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'))
    }

    foreach ($name in $tools.Keys) {
        $resolved = $null
        foreach ($candidate in $tools[$name]) {
            if ([IO.Path]::IsPathRooted($candidate)) {
                if (Test-PathExists $candidate) { $resolved = $candidate; break }
            }
            else {
                $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
                if ($cmd) { $resolved = $cmd.Source; break }
            }
        }
        if ($resolved) {
            Write-Ok "$name ($resolved)"
        }
        else {
            Write-Warn "$name not found"
            $script:Warnings++
        }
    }

    Write-Step 'Checking Windows startup apps (Run keys)'
    $startupItems = [System.Collections.Generic.List[string]]::new()
    foreach ($runSpec in @(
            @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Scope = 'User' }
            @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Scope = 'Machine' }
        )) {
        try {
            $key = Get-Item -LiteralPath $runSpec.Path -ErrorAction Stop
            foreach ($valName in $key.GetValueNames()) {
                if ([string]::IsNullOrWhiteSpace($valName)) { continue }
                $startupItems.Add("[$($runSpec.Scope)] $valName")
            }
        }
        catch { }
    }
    if ($startupItems.Count -eq 0) {
        Write-Ok 'No registry startup entries detected'
    }
    else {
        Write-Info "Found $($startupItems.Count) startup entry(ies): $($startupItems -join ', ')"
        if ($startupItems.Count -ge 10) {
            Write-Warn 'High number of startup apps may slow Windows sign-in.'
            $script:Warnings++
        }
        else {
            Write-Ok 'Startup app count looks healthy'
        }
    }
}

function Invoke-WingetMaintenance {
    Write-Step 'Updating all Winget packages (winget upgrade --all)'
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Warn 'winget.exe was not found; skipping Winget upgrade.'
        $script:Warnings++
        return
    }
    try {
        & $winget.Source upgrade --all --accept-source-agreements --accept-package-agreements
        # 0 = upgraded; -1978335189 (0x8A15002B) = no applicable update found.
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
            Write-Fail "winget upgrade exited with code $LASTEXITCODE."
            $script:Failures++
            return
        }
        Write-Ok 'Winget packages are up to date'
    }
    catch {
        Write-Fail "Winget upgrade failed: $($_.Exception.Message)"
        $script:Failures++
    }
}

function Invoke-ScoopMaintenance {
    if (-not (Test-PathExists $ScoopScript)) {
        Write-Warn 'Scoop is not installed; skipping Scoop maintenance.'
        $script:Warnings++
        return
    }

    if ($UpdateScoop) {
        Write-Step 'Updating Scoop & all installed apps'
        try {
            & $ScoopScript update
            & $ScoopScript update '*'
            Write-Ok 'Scoop apps updated'
        }
        catch {
            Write-Fail "Scoop update failed: $($_.Exception.Message)"
            $script:Failures++
        }
    }

    if ($CleanupScoop) {
        Write-Step 'Cleaning up old Scoop versions and download cache'
        try {
            & $ScoopScript cleanup '*'
            & $ScoopScript cache rm '*'
            Write-Ok 'Scoop cleanup completed'
        }
        catch {
            Write-Fail "Scoop cleanup failed: $($_.Exception.Message)"
            $script:Failures++
        }
    }
}

function Invoke-EdgeReinstall {
    Write-Step 'Reinstalling / repairing Microsoft Edge'

    $isAdmin = Test-IsAdministrator

    # 1. Detect EdgeUpdate install-block policies (both 64-bit and WOW6432Node)
    $policyBlocks = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate'; Names = @('DoNotUpdateToEdgeWithChromium') }
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate'; Names = @('DoNotUpdateToEdgeWithChromium') }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'; Names = @('Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}', 'EdgePreview{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}', 'Update{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}', 'InstallDefault') }
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Policies\Microsoft\EdgeUpdate'; Names = @('Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}', 'EdgePreview{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}', 'Update{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}', 'InstallDefault') }
    )
    $foundBlockers = [System.Collections.Generic.List[string]]::new()
    foreach ($spec in $policyBlocks) {
        if (-not (Test-Path -LiteralPath $spec.Path)) { continue }
        try {
            $key = Get-Item -LiteralPath $spec.Path -ErrorAction Stop
            foreach ($valName in $spec.Names) {
                $val = $key.GetValue($valName, $null)
                if ($null -eq $val) { continue }
                $isBlocker = if ($valName -eq 'DoNotUpdateToEdgeWithChromium') { [int]$val -ne 0 } else { [int]$val -eq 0 }
                if (-not $isBlocker) { continue }
                if ($isAdmin) {
                    Remove-ItemProperty -LiteralPath $spec.Path -Name $valName -Force -ErrorAction Stop
                    Write-Ok "Cleared Edge block policy: $($spec.Path)\$valName"
                }
                else {
                    $foundBlockers.Add("$($spec.Path)\$valName = $val")
                }
            }
        }
        catch {
            Write-Warn "Could not update $($spec.Path): $($_.Exception.Message)"
            $script:Warnings++
        }
    }

    # 2. Detect and clear any IFEO Debugger hijack left by Edge blockers
    foreach ($exeName in @('msedge.exe', 'MicrosoftEdgeUpdate.exe')) {
        $ifeoPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exeName"
        if (-not (Test-Path -LiteralPath $ifeoPath)) { continue }
        try {
            $ifeoKey = Get-Item -LiteralPath $ifeoPath -ErrorAction Stop
            if ($null -ne $ifeoKey.GetValue('Debugger', $null)) {
                if ($isAdmin) {
                    Remove-ItemProperty -LiteralPath $ifeoPath -Name 'Debugger' -Force -ErrorAction Stop
                    Write-Ok "Removed IFEO Debugger hijack on $exeName"
                }
                else {
                    $foundBlockers.Add("IFEO Debugger on $exeName")
                }
            }
        }
        catch { }
    }

    # 3. Detect and remove DENY NTFS ACL locks on Edge folders (machine & user profile)
    $edgeDirs = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge')
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\EdgeCore')
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Temp')
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge')
        (Join-Path $env:LOCALAPPDATA 'Microsoft\EdgeCore')
    )
    foreach ($dir in $edgeDirs) {
        if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) { continue }
        $isUserDir = $dir.StartsWith($env:LOCALAPPDATA, [StringComparison]::OrdinalIgnoreCase)
        try {
            $acl = Get-Acl -LiteralPath $dir -ErrorAction Stop
            $denyRules = @($acl.Access | Where-Object { $_.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Deny })
            if ($denyRules.Count -gt 0) {
                if ($isAdmin -or $isUserDir) {
                    Write-Info "Removing DENY ACL lock on $dir ..."
                    & icacls.exe $dir /remove:d Everyone /T /C 2>&1 | Out-Null
                    & icacls.exe $dir /reset /T /C 2>&1 | Out-Null
                    Write-Ok "Restored NTFS permissions on $dir"
                }
                else {
                    $foundBlockers.Add("DENY ACL lock on '$dir'")
                }
            }
        }
        catch {
            Write-Warn "Could not inspect ACL on ${dir}: $($_.Exception.Message)"
            $script:Warnings++
        }
    }

    if (-not $isAdmin) {
        if ($foundBlockers.Count -gt 0) {
            Write-Fail 'Microsoft Edge installation is blocked on this PC by:'
            foreach ($b in $foundBlockers) { Write-Warn "  - $b" }
        }
        Write-Fail 'Reinstalling Microsoft Edge requires Administrator rights to clear locks/policies and install into Program Files. Reopen PowerShell / Windots GUI as Administrator and run again.'
        $script:Failures++
        return
    }

    $installed = $false
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Info 'Attempting Microsoft Edge reinstall via Winget (Microsoft.Edge)...'
        try {
            & $winget.Source install --exact --id Microsoft.Edge --source winget --force --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
                $installed = $true
                Write-Ok 'Microsoft Edge reinstalled via Winget'
            }
            else {
                Write-Warn "Winget returned exit code $LASTEXITCODE; falling back to official Microsoft Edge web installer."
            }
        }
        catch {
            Write-Warn "Winget install threw: $($_.Exception.Message); falling back to official Microsoft Edge web installer."
        }
    }
    else {
        Write-Info 'winget.exe was not found; using official Microsoft Edge web installer.'
    }

    if (-not $installed) {
        $uri = 'https://go.microsoft.com/fwlink/?linkid=2108834&Channel=Stable&language=en'
        $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ('windots-edge-' + [guid]::NewGuid().ToString('N'))
        $installer = Join-Path $tempDir 'MicrosoftEdgeSetup.exe'
        try {
            New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
            Write-Info 'Downloading official Microsoft Edge installer...'
            Invoke-WebRequest -Uri $uri -OutFile $installer -ErrorAction Stop
            $signature = Get-AuthenticodeSignature -LiteralPath $installer
            if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Microsoft') {
                throw "Microsoft Edge installer signature verification failed (status: $($signature.Status))."
            }
            Unblock-File -LiteralPath $installer -ErrorAction Stop
            Write-Info 'Running Microsoft Edge installer (silent)...'
            $proc = Start-Process -FilePath $installer -ArgumentList '/silent /install' -Wait -PassThru -ErrorAction Stop
            if ($proc.ExitCode -ne 0) {
                throw "MicrosoftEdgeSetup.exe exited with code $($proc.ExitCode)."
            }
            $installed = $true
            Write-Ok 'Official Microsoft Edge installer finished'
        }
        catch {
            Write-Fail "Microsoft Edge reinstall failed: $($_.Exception.Message)"
            $script:Failures++
            return
        }
        finally {
            if (Test-Path -LiteralPath $tempDir) {
                Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    $edgePath = Find-MicrosoftEdgePath
    if ($edgePath) {
        Write-Ok "Verified Microsoft Edge: $edgePath"
    }
    else {
        Write-Warn 'Microsoft Edge installer completed, but msedge.exe was not found in the standard Program Files location.'
        $script:Warnings++
    }
}

Write-Host 'Windots Doctor & Maintenance' -ForegroundColor White
Invoke-DoctorChecks

if ($UpdateScoop -or $CleanupScoop) {
    Invoke-ScoopMaintenance
}

if ($UpdateWinget) {
    Invoke-WingetMaintenance
}

if ($ReinstallEdge) {
    Invoke-EdgeReinstall
}

Write-Step 'Summary'
Write-Host "    warnings: $($script:Warnings), failures: $($script:Failures)" -ForegroundColor Cyan
if ($script:Failures -gt 0) { exit 1 }
exit 0
