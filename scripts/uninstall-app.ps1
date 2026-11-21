#Requires -Version 7.0
<#
.SYNOPSIS
    Scan installed Windows applications (Win32, Scoop, Store) and cleanly uninstall selected apps.
.PARAMETER Apps
    App IDs returned by -List / Get-InstalledAppInventory (e.g. scoop:neovim, appx:SpotifyAB.SpotifyMusic, win32:HKCU:AppKey).
.PARAMETER List
    Scan and display installed removable applications without modifying anything.
.PARAMETER Search
    Optional filter text used with -List.
.PARAMETER Source
    Limit scanning to All, Win32, Scoop, or Store.
.PARAMETER CleanLeftovers
    Also purge Scoop persist data and remove safe leftover app data folders after uninstalling.
.PARAMETER CreateRestorePoint
    Attempt to create a Windows System Restore point before uninstalling (requires administrator; skipped in -DryRun).
.PARAMETER DryRun
    Preview uninstall commands and leftover paths without making any changes.
#>

[CmdletBinding()]
param(
    [string[]] $Apps,
    [switch] $List,
    [string] $Search = '',
    [ValidateSet('All', 'Win32', 'Scoop', 'Store')]
    [string] $Source = 'All',
    [switch] $CleanLeftovers,
    [switch] $CreateRestorePoint,
    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'app-inventory.ps1')

$script:UninstallFailures = 0

function Split-UninstallCommand {
    param([Parameter(Mandatory)][string] $CommandLine)

    $trimmed = $CommandLine.Trim()
    if ($trimmed -match '^(?i)msiexec(?:\.exe)?\s+(.*)$') {
        $argsText = $Matches[1]
        # Convert /I to /X for uninstall and ensure quiet flags are present when appropriate.
        $argsText = $argsText -replace '(?i)(^|\s)/I(\s|\{)', '$1/X$2'
        if ($argsText -notmatch '(?i)(^|\s)/q[nrb]?\b') {
            $argsText = "$argsText /qn /norestart"
        }
        return [pscustomobject]@{
            FilePath     = 'msiexec.exe'
            ArgumentList = $argsText.Trim()
        }
    }

    if ($trimmed.StartsWith('"')) {
        $endQuote = $trimmed.IndexOf('"', 1)
        if ($endQuote -gt 1) {
            return [pscustomobject]@{
                FilePath     = $trimmed.Substring(1, $endQuote - 1)
                ArgumentList = $trimmed.Substring($endQuote + 1).Trim()
            }
        }
    }

    # Unquoted path: prefer splitting right after .exe/.cmd/.bat/.msi when spaces exist in path.
    if ($trimmed -match '^(?i)(.+?\.(?:exe|cmd|bat|msi))(?:\s+(.*))?$') {
        return [pscustomobject]@{
            FilePath     = $Matches[1].Trim()
            ArgumentList = if ($Matches[2]) { $Matches[2].Trim() } else { '' }
        }
    }

    $parts = $trimmed -split '\s+', 2
    return [pscustomobject]@{
        FilePath     = $parts[0]
        ArgumentList = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
    }
}

function Invoke-SafeRestorePoint {
    if ($DryRun) {
        Write-Info '[dry-run] would attempt to create a System Restore point'
        return
    }
    if (-not (Test-IsAdministrator)) {
        Write-Warn 'Restore point requires administrator rights; skipping.'
        return
    }
    Write-Step 'Creating System Restore point (best-effort)'
    try {
        Checkpoint-Computer -Description 'Windots App Uninstall' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Ok 'Restore point created'
    }
    catch {
        Write-Warn "Could not create restore point: $($_.Exception.Message)"
    }
}

function Remove-AppLeftovers {
    param([Parameter(Mandatory)][pscustomobject] $App)

    $leftovers = @(Find-AppLeftoverPath -App $App)
    if ($leftovers.Count -eq 0) {
        Write-Info "no safe leftover directories found for $($App.Name)"
        return
    }

    foreach ($dir in $leftovers) {
        if (-not (Test-SafeLeftoverPath -Path $dir)) {
            Write-Warn "refusing unsafe leftover path: $dir"
            continue
        }
        if ($DryRun) {
            Write-Info "[dry-run] would remove leftover: $dir"
            continue
        }
        try {
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop
            Write-Ok "removed leftover: $dir"
        }
        catch {
            Write-Warn "could not fully remove leftover '$dir': $($_.Exception.Message)"
        }
    }
}

function Uninstall-SelectedApp {
    param([Parameter(Mandatory)][pscustomobject] $App)

    if (Test-ProtectedInstalledApp -Name $App.Name -Source $App.Source) {
        Write-Fail "Refusing to uninstall protected application: $($App.Name)"
        $script:UninstallFailures++
        return
    }

    Write-Step "Uninstall [$($App.Source)] $($App.Name) ($($App.Id))"

    switch ($App.Source) {
        'Scoop' {
            $scoopName = ($App.Id -replace '^scoop:', '')
            $scoopCmd = Get-Command scoop.cmd -ErrorAction SilentlyContinue
            if (-not $scoopCmd) { $scoopCmd = Get-Command scoop -ErrorAction SilentlyContinue }
            $scoopArgs = @(if ($CleanLeftovers) { 'uninstall', $scoopName, '--purge' } else { 'uninstall', $scoopName })

            if ($DryRun) {
                Write-Info "[dry-run] would run: scoop $($scoopArgs -join ' ')"
            }
            else {
                if (-not $scoopCmd) {
                    Write-Fail "scoop command not found; cannot uninstall '$scoopName'."
                    $script:UninstallFailures++
                    return
                }
                & $scoopCmd.Source @scoopArgs
                if ($LASTEXITCODE -ne 0) {
                    Write-Fail "scoop uninstall '$scoopName' failed (exit $LASTEXITCODE)."
                    $script:UninstallFailures++
                    return
                }
                Write-Ok "uninstalled Scoop app: $scoopName"
            }
        }

        'Store' {
            if ($DryRun) {
                Write-Info "[dry-run] would remove Appx package: $($App.PackageFullName)"
            }
            else {
                try {
                    if (Test-IsAdministrator) {
                        Remove-AppxPackage -Package $App.PackageFullName -AllUsers -ErrorAction Stop
                        $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                            Where-Object { $_.DisplayName -eq $App.Name }
                        foreach ($p in @($prov)) {
                            Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction SilentlyContinue | Out-Null
                        }
                    }
                    else {
                        Remove-AppxPackage -Package $App.PackageFullName -ErrorAction Stop
                    }
                    Write-Ok "removed Store app: $($App.Name)"
                }
                catch {
                    Write-Fail "failed to remove Store app '$($App.Name)': $($_.Exception.Message)"
                    $script:UninstallFailures++
                    return
                }
            }
        }

        'Win32' {
            if ($App.Scope -eq 'Machine' -and -not (Test-IsAdministrator)) {
                if ($DryRun) {
                    Write-Warn "[dry-run] '$($App.Name)' is machine-wide (HKLM) and requires administrator rights to uninstall."
                }
                else {
                    Write-Fail "'$($App.Name)' is a machine-wide app (HKLM). Run as administrator to uninstall."
                    $script:UninstallFailures++
                    return
                }
            }

            $rawCmd = if (-not [string]::IsNullOrWhiteSpace($App.QuietUninstallString)) {
                $App.QuietUninstallString
            } else {
                $App.UninstallString
            }
            if ([string]::IsNullOrWhiteSpace($rawCmd)) {
                Write-Fail "No uninstall command registered for '$($App.Name)'."
                $script:UninstallFailures++
                return
            }

            $parsed = Split-UninstallCommand -CommandLine $rawCmd
            if ($DryRun) {
                Write-Info "[dry-run] would run: `"$($parsed.FilePath)`" $($parsed.ArgumentList)"
            }
            else {
                try {
                    $params = @{
                        FilePath = $parsed.FilePath
                        Wait     = $true
                        PassThru = $true
                    }
                    if (-not [string]::IsNullOrWhiteSpace($parsed.ArgumentList)) {
                        $params['ArgumentList'] = $parsed.ArgumentList
                    }
                    $proc = Start-Process @params
                    # 0 = success, 3010 = success (reboot required), 1641 = reboot initiated.
                    if ($proc.ExitCode -notin @(0, 3010, 1641)) {
                        Write-Fail "uninstaller for '$($App.Name)' exited with code $($proc.ExitCode)."
                        $script:UninstallFailures++
                        return
                    }
                    Write-Ok "uninstalled Win32 app: $($App.Name) (exit $($proc.ExitCode))"
                }
                catch {
                    Write-Fail "could not run uninstaller for '$($App.Name)': $($_.Exception.Message)"
                    $script:UninstallFailures++
                    return
                }
            }
        }
    }

    if ($CleanLeftovers) {
        Remove-AppLeftovers -App $App
    }
}

# --- main ------------------------------------------------------------------

$selectedSources = @(if ($Source -eq 'All') { 'Win32', 'Scoop', 'Store' } else { $Source })

if ($List) {
    Write-Step 'Scanning installed applications'
    $inventory = @(Get-InstalledAppInventory -Sources $selectedSources -Query $Search)
    Write-Info "found $($inventory.Count) removable app(s)"
    foreach ($item in $inventory) {
        $ver = if ($item.Version) { " v$($item.Version)" } else { '' }
        Write-Output ("  [{0,-5}] [{1,-7}] {2}{3}  ({4})" -f $item.Source, $item.Scope, $item.Name, $ver, $item.Id)
    }
    exit 0
}

$requestedIds = @(
    $Apps |
        ForEach-Object { $_ -split ',' } |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -ne '' } |
        Select-Object -Unique
)

if ($requestedIds.Count -eq 0) {
    Write-Fail 'No apps specified. Pass -Apps <id1,id2> or run with -List to inspect installed apps.'
    exit 1
}

Write-Step 'Loading installed application inventory'
$inventory = @(Get-InstalledAppInventory -Sources $selectedSources)
$byId = @{}
foreach ($item in $inventory) {
    if (-not $byId.ContainsKey($item.Id)) { $byId[$item.Id] = $item }
}

if ($CreateRestorePoint) {
    Invoke-SafeRestorePoint
}

foreach ($id in $requestedIds) {
    if (-not $byId.ContainsKey($id)) {
        Write-Warn "App not found in current inventory (already uninstalled or protected): $id"
        continue
    }
    Uninstall-SelectedApp -App $byId[$id]
}

Write-Step 'Summary'
if ($DryRun) {
    Write-Ok "Dry-run completed for $($requestedIds.Count) selected app(s). Nothing was modified."
}
elseif ($script:UninstallFailures -gt 0) {
    Write-Fail "Completed with $($script:UninstallFailures) failure(s)."
    exit 1
}
else {
    Write-Ok "Clean uninstall completed for $($requestedIds.Count) selected app(s)."
}
exit 0
