#Requires -Version 7.0
<#
.SYNOPSIS
    Environment health check (doctor) and Scoop maintenance utility.
#>

[CmdletBinding()]
param(
    [switch] $UpdateScoop,
    [switch] $CleanupScoop
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')

$ScoopRoot   = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
$ScoopShims  = Join-Path $ScoopRoot 'shims'
$ScoopScript = Join-Path $ScoopShims 'scoop.ps1'

$script:Warnings = 0
$script:Failures = 0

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

Write-Host 'Windots Doctor & Maintenance' -ForegroundColor White
Invoke-DoctorChecks

if ($UpdateScoop -or $CleanupScoop) {
    Invoke-ScoopMaintenance
}

Write-Step 'Summary'
Write-Host "    warnings: $($script:Warnings), failures: $($script:Failures)" -ForegroundColor Cyan
if ($script:Failures -gt 0) { exit 1 }
exit 0
