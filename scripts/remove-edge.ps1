#Requires -Version 7.0
<#
.SYNOPSIS
    Completely remove Microsoft Edge from Windows, including processes, installer,
    Appx packages, EdgeUpdate services/tasks, leftover files, and uninstall keys.

.DESCRIPTION
    Performs a thorough removal of Microsoft Edge:
      1. Stops running Microsoft Edge processes (and WebView2 only when -IncludeWebView2 is set).
      2. Runs Edge's setup.exe uninstaller (--uninstall --system-level --verbose-logging --force-uninstall).
      3. Removes Edge Appx and provisioned packages (preserving WebView2 unless -IncludeWebView2 is set).
      4. Removes EdgeUpdate services and scheduled tasks, and writes EdgeUpdate registry policies
         to block automatic reinstall/updates (unless -SkipBlockReinstall is set).
      5. Removes leftover Edge folders (Program Files, LocalAppData unless -KeepUserData is set),
         Desktop/Start Menu shortcuts, and Uninstall registry keys.

    Supports -WhatIf and -Confirm via SupportsShouldProcess. Administrator privileges are required
    for actual removal; -WhatIf previews the full removal plan without modifying the system.

.PARAMETER IncludeWebView2
    Also stop and remove Microsoft Edge WebView2 Runtime (processes, installer, Appx, folders,
    and uninstall keys). WebView2 is preserved by default because many Windows apps depend on it.

.PARAMETER KeepUserData
    Preserve the user's Edge profile directory under %LOCALAPPDATA%\Microsoft\Edge.

.PARAMETER SkipBlockReinstall
    Skip writing HKLM EdgeUpdate registry values that prevent Windows Update from reinstalling Edge.

.EXAMPLE
    .\scripts\remove-edge.ps1 -WhatIf
    # Preview every removal step without making changes.

.EXAMPLE
    .\scripts\remove-edge.ps1 -KeepUserData
    # Remove Microsoft Edge completely while keeping local user profile data.
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch] $IncludeWebView2,
    [switch] $KeepUserData,
    [switch] $SkipBlockReinstall
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (Get-Variable -Name PSStyle -ErrorAction SilentlyContinue) {
    $PSStyle.OutputRendering = 'PlainText'
}

. (Join-Path $PSScriptRoot 'common.ps1')

function Get-EdgeProcessNames {
    param([switch] $IncludeWebView2)

    $names = [System.Collections.Generic.List[string]]::new()
    $names.Add('msedge')
    $names.Add('MicrosoftEdgeUpdate')
    if ($IncludeWebView2) {
        $names.Add('msedgewebview2')
    }
    return $names.ToArray()
}

function Stop-EdgeProcesses {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([switch] $IncludeWebView2)

    $names = Get-EdgeProcessNames -IncludeWebView2:$IncludeWebView2
    $running = @(try {
        Get-Process -Name $names -ErrorAction SilentlyContinue
    }
    catch {
        Write-Warn "Could not query Edge processes: $($_.Exception.Message)"
    })
    if ($running.Count -eq 0) {
        Write-Info 'No running Edge processes found.'
        return 0
    }

    $stopped = 0
    foreach ($proc in $running) {
        if ($PSCmdlet.ShouldProcess("$($proc.ProcessName) (PID $($proc.Id))", 'Stop process')) {
            try {
                Stop-Process -Id $proc.Id -Force -ErrorAction Stop
                Write-Ok "Stopped process $($proc.ProcessName) (PID $($proc.Id))"
                $stopped++
            }
            catch {
                Write-Warn "Could not stop process $($proc.ProcessName) (PID $($proc.Id)): $($_.Exception.Message)"
            }
        }
    }
    return $stopped
}

function Find-EdgeSetupExecutables {
    param(
        [switch] $IncludeWebView2,
        [string[]] $SearchRoots
    )

    if (-not $SearchRoots -or $SearchRoots.Count -eq 0) {
        $SearchRoots = @(${env:ProgramFiles(x86)}, $env:ProgramFiles) |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            Select-Object -Unique
    }

    $results = [System.Collections.Generic.List[pscustomobject]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $targets = [System.Collections.Generic.List[hashtable]]::new()
    $targets.Add(@{ Kind = 'Edge'; SubPath = 'Microsoft\Edge\Application\*\Installer\setup.exe' })
    if ($IncludeWebView2) {
        $targets.Add(@{ Kind = 'WebView2'; SubPath = 'Microsoft\EdgeWebView\Application\*\Installer\setup.exe' })
    }

    foreach ($root in $SearchRoots) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        foreach ($target in $targets) {
            $pattern = Join-Path $root $target.SubPath
            $matches = @(Get-Item -Path $pattern -ErrorAction SilentlyContinue)
            foreach ($match in $matches) {
                if ($seen.Add($match.FullName)) {
                    $results.Add([pscustomobject]@{
                        Kind = $target.Kind
                        Path = $match.FullName
                    })
                }
            }
        }
    }

    return $results.ToArray()
}

function Invoke-EdgeSetupProcess {
    param(
        [Parameter(Mandatory)][string] $FilePath,
        [Parameter(Mandatory)][string] $ArgumentList
    )

    return Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Wait -PassThru -WindowStyle Hidden
}

function Enable-EdgeSetupUninstall {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    $edgeUpdateDevKey = 'HKLM:\SOFTWARE\Microsoft\EdgeUpdateDev'
    if ($PSCmdlet.ShouldProcess("$edgeUpdateDevKey\AllowUninstall = 1", 'Allow Edge setup.exe uninstall')) {
        try {
            if (-not (Test-Path -LiteralPath $edgeUpdateDevKey)) {
                New-Item -Path $edgeUpdateDevKey -Force | Out-Null
            }
            Set-ItemProperty -LiteralPath $edgeUpdateDevKey -Name 'AllowUninstall' -Value 1 -Type DWord -Force -ErrorAction Stop
            Write-Ok "Set $edgeUpdateDevKey\AllowUninstall = 1"
        }
        catch {
            Write-Warn "Could not set $edgeUpdateDevKey\AllowUninstall: $($_.Exception.Message)"
        }
    }

    foreach ($uninstallKey in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge'
    )) {
        if (-not (Test-Path -LiteralPath $uninstallKey)) { continue }
        $item = Get-Item -LiteralPath $uninstallKey -ErrorAction SilentlyContinue
        if ($item -and $null -ne $item.GetValue('NoRemove', $null)) {
            if ($PSCmdlet.ShouldProcess("$uninstallKey\NoRemove", 'Clear NoRemove uninstall blocker')) {
                try {
                    Remove-ItemProperty -LiteralPath $uninstallKey -Name 'NoRemove' -Force -ErrorAction Stop
                    Write-Ok "Cleared NoRemove on $uninstallKey"
                }
                catch {
                    Write-Warn "Could not clear NoRemove on ${uninstallKey}: $($_.Exception.Message)"
                }
            }
        }
    }
}

function Invoke-EdgeSetupUninstall {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch] $IncludeWebView2,
        [string[]] $SearchRoots
    )

    $installers = @(Find-EdgeSetupExecutables -IncludeWebView2:$IncludeWebView2 -SearchRoots $SearchRoots)
    if ($installers.Count -eq 0) {
        Write-Info 'No Edge setup.exe installer found.'
        return 0
    }

    Enable-EdgeSetupUninstall -WhatIf:$WhatIfPreference

    $argsText = '--uninstall --system-level --verbose-logging --force-uninstall'
    $ran = 0
    foreach ($installer in $installers) {
        if ($PSCmdlet.ShouldProcess($installer.Path, "Run $($installer.Kind) uninstaller ($argsText)")) {
            try {
                $proc = Invoke-EdgeSetupProcess -FilePath $installer.Path -ArgumentList $argsText
                if ($proc -and $null -ne $proc.ExitCode -and $proc.ExitCode -ne 0) {
                    Write-Warn "$($installer.Kind) setup.exe exited with code $($proc.ExitCode): $($installer.Path)"
                }
                else {
                    Write-Ok "Executed $($installer.Kind) uninstaller: $($installer.Path)"
                }
                $ran++
            }
            catch {
                Write-Warn "Failed to execute $($installer.Kind) uninstaller ($($installer.Path)): $($_.Exception.Message)"
            }
        }
    }
    return $ran
}

function Test-EdgeAppxPackageName {
    param(
        [Parameter(Mandatory)][string] $Name,
        [switch] $IncludeWebView2
    )

    if ($Name -like 'Microsoft.MicrosoftEdge*') {
        return $true
    }
    if ($IncludeWebView2 -and ($Name -like 'Microsoft.EdgeWebView2*' -or $Name -like 'Microsoft.WebView2*')) {
        return $true
    }
    return $false
}

function Remove-EdgeAppxPackages {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch] $IncludeWebView2,
        [bool] $IsAdmin = (Test-IsAdministrator)
    )

    $removed = 0
    $packages = @(try {
        if ($IsAdmin) {
            Get-AppxPackage -AllUsers -ErrorAction Stop
        }
        else {
            Get-AppxPackage -ErrorAction Stop
        }
    }
    catch {
        Write-Warn "Could not query Appx packages: $($_.Exception.Message)"
    })

    $matchingPackages = @($packages | Where-Object { Test-EdgeAppxPackageName -Name $_.Name -IncludeWebView2:$IncludeWebView2 })
    foreach ($pkg in $matchingPackages) {
        if ($PSCmdlet.ShouldProcess($pkg.PackageFullName, 'Remove Appx package')) {
            $pkgRemoved = $false
            if ($IsAdmin) {
                try {
                    Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
                    $pkgRemoved = $true
                }
                catch {
                    # Some inbox or per-user Edge packages reject -AllUsers; retry current-user removal before warning.
                    try {
                        Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                        $pkgRemoved = $true
                    }
                    catch {
                        Write-Warn "Could not remove Appx package $($pkg.PackageFullName): $($_.Exception.Message)"
                    }
                }
            }
            else {
                try {
                    Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                    $pkgRemoved = $true
                }
                catch {
                    Write-Warn "Could not remove Appx package $($pkg.PackageFullName): $($_.Exception.Message)"
                }
            }

            if ($pkgRemoved) {
                Write-Ok "Removed Appx package $($pkg.PackageFullName)"
                $removed++
            }
        }
    }

    if ($IsAdmin) {
        $provisioned = @(try {
            Get-AppxProvisionedPackage -Online -ErrorAction Stop
        }
        catch {
            Write-Warn "Could not query provisioned Appx packages: $($_.Exception.Message)"
        })
        $matchingProv = @($provisioned | Where-Object { Test-EdgeAppxPackageName -Name $_.DisplayName -IncludeWebView2:$IncludeWebView2 })
        foreach ($prov in $matchingProv) {
            if ($PSCmdlet.ShouldProcess($prov.PackageName, 'Remove provisioned Appx package')) {
                try {
                    Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction Stop | Out-Null
                    Write-Ok "Removed provisioned package $($prov.PackageName)"
                    $removed++
                }
                catch {
                    Write-Warn "Could not remove provisioned package $($prov.PackageName): $($_.Exception.Message)"
                }
            }
        }
    }

    if ($removed -eq 0 -and $matchingPackages.Count -eq 0) {
        Write-Info 'No matching Edge Appx packages found.'
    }
    return $removed
}

function Invoke-ServiceDelete {
    param([Parameter(Mandatory)][string] $Name)
    & sc.exe delete $Name | Out-Null
}

function Remove-EdgeServices {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    $serviceNames = @('edgeupdate', 'edgeupdatem', 'MicrosoftEdgeElevationService')
    $removed = 0
    foreach ($name in $serviceNames) {
        $svc = try {
            Get-Service -Name $name -ErrorAction SilentlyContinue
        }
        catch {
            $null
        }
        if (-not $svc) { continue }

        if ($PSCmdlet.ShouldProcess($name, 'Stop and delete service')) {
            try {
                if ($svc.Status -ne 'Stopped') {
                    Stop-Service -Name $name -Force -ErrorAction SilentlyContinue
                }
                Invoke-ServiceDelete -Name $name
                Write-Ok "Removed service $name"
                $removed++
            }
            catch {
                Write-Warn "Could not remove service ${name}: $($_.Exception.Message)"
            }
        }
    }

    if ($removed -eq 0) {
        Write-Info 'No EdgeUpdate services found.'
    }
    return $removed
}

function Remove-EdgeScheduledTasks {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    $tasks = @(try {
        Get-ScheduledTask -TaskName 'MicrosoftEdgeUpdate*' -ErrorAction SilentlyContinue
    }
    catch {
        Write-Warn "Could not query EdgeUpdate scheduled tasks: $($_.Exception.Message)"
    })
    if ($tasks.Count -eq 0) {
        Write-Info 'No EdgeUpdate scheduled tasks found.'
        return 0
    }

    $removed = 0
    foreach ($task in $tasks) {
        if ($PSCmdlet.ShouldProcess($task.TaskName, 'Unregister scheduled task')) {
            try {
                Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false -ErrorAction Stop
                Write-Ok "Unregistered scheduled task $($task.TaskName)"
                $removed++
            }
            catch {
                Write-Warn "Could not unregister scheduled task $($task.TaskName): $($_.Exception.Message)"
            }
        }
    }
    return $removed
}

function Get-EdgeBlockReinstallRegistryPlan {
    param([switch] $IncludeWebView2)

    $entries = [System.Collections.Generic.List[pscustomobject]]::new()
    $edgeUpdateKey = 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate'
    $edgeUpdatePolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'

    $entries.Add([pscustomobject]@{
        Path  = $edgeUpdateKey
        Name  = 'DoNotUpdateToEdgeWithChromium'
        Value = 1
        Type  = 'DWord'
        Label = 'Prevent Windows Update from installing Chromium Edge'
    })
    $entries.Add([pscustomobject]@{
        Path  = $edgeUpdatePolicyKey
        Name  = 'InstallDefault'
        Value = 0
        Type  = 'DWord'
        Label = 'Disable default EdgeUpdate installation'
    })
    $entries.Add([pscustomobject]@{
        Path  = $edgeUpdatePolicyKey
        Name  = 'Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}'
        Value = 0
        Type  = 'DWord'
        Label = 'Block Microsoft Edge Stable installation'
    })
    $entries.Add([pscustomobject]@{
        Path  = $edgeUpdatePolicyKey
        Name  = 'UpdateDefault'
        Value = 0
        Type  = 'DWord'
        Label = 'Disable EdgeUpdate automatic updates'
    })
    $entries.Add([pscustomobject]@{
        Path  = $edgeUpdatePolicyKey
        Name  = 'AutoUpdateCheckPeriodMinutes'
        Value = 0
        Type  = 'DWord'
        Label = 'Disable EdgeUpdate periodic update checks'
    })

    if ($IncludeWebView2) {
        $entries.Add([pscustomobject]@{
            Path  = $edgeUpdatePolicyKey
            Name  = 'Install{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
            Value = 0
            Type  = 'DWord'
            Label = 'Block Microsoft Edge WebView2 installation'
        })
    }

    return $entries.ToArray()
}

function Set-EdgeReinstallBlock {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch] $IncludeWebView2,
        [switch] $SkipBlockReinstall
    )

    if ($SkipBlockReinstall) {
        Write-Info 'Skipping Edge reinstall/update registry block (-SkipBlockReinstall).'
        return 0
    }

    $plan = @(Get-EdgeBlockReinstallRegistryPlan -IncludeWebView2:$IncludeWebView2)
    $applied = 0
    foreach ($entry in $plan) {
        if ($PSCmdlet.ShouldProcess("$($entry.Path)\$($entry.Name) = $($entry.Value)", $entry.Label)) {
            try {
                if (-not (Test-Path -LiteralPath $entry.Path)) {
                    New-Item -Path $entry.Path -Force | Out-Null
                }
                Set-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -Value $entry.Value -Type $entry.Type -Force -ErrorAction Stop
                Write-Ok "Set $($entry.Path)\$($entry.Name) = $($entry.Value)"
                $applied++
            }
            catch {
                Write-Warn "Could not set $($entry.Path)\$($entry.Name): $($_.Exception.Message)"
            }
        }
    }
    return $applied
}

function Get-EdgeLeftoverPaths {
    param(
        [switch] $IncludeWebView2,
        [switch] $KeepUserData
    )

    $paths = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $add = {
        param([string] $Candidate)
        if (-not [string]::IsNullOrWhiteSpace($Candidate) -and $seen.Add($Candidate)) {
            $paths.Add($Candidate)
        }
    }

    foreach ($root in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        & $add (Join-Path $root 'Microsoft\Edge')
        & $add (Join-Path $root 'Microsoft\EdgeCore')
        & $add (Join-Path $root 'Microsoft\EdgeUpdate')
        if ($IncludeWebView2) {
            & $add (Join-Path $root 'Microsoft\EdgeWebView')
        }
    }

    if (-not $KeepUserData -and -not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        & $add (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge')
        if ($IncludeWebView2) {
            & $add (Join-Path $env:LOCALAPPDATA 'Microsoft\EdgeWebView')
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($env:PUBLIC)) {
        & $add (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        & $add (Join-Path $env:USERPROFILE 'Desktop\Microsoft Edge.lnk')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramData)) {
        & $add (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        & $add (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk')
    }

    return $paths.ToArray()
}

function Get-EdgeUninstallRegistryPaths {
    param([switch] $IncludeWebView2)

    $keys = [System.Collections.Generic.List[string]]::new()
    $keys.Add('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge')
    $keys.Add('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge Update')
    $keys.Add('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge')
    $keys.Add('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge Update')
    $keys.Add('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge')
    $keys.Add('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge Update')

    if ($IncludeWebView2) {
        $keys.Add('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft EdgeWebView')
        $keys.Add('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft EdgeWebView')
    }

    return $keys.ToArray()
}

function Remove-EdgeLeftovers {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch] $IncludeWebView2,
        [switch] $KeepUserData
    )

    $removed = 0
    foreach ($path in (Get-EdgeLeftoverPaths -IncludeWebView2:$IncludeWebView2 -KeepUserData:$KeepUserData)) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if ($PSCmdlet.ShouldProcess($path, 'Remove leftover Edge file or folder')) {
            try {
                Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
                Write-Ok "Removed $path"
                $removed++
            }
            catch {
                Write-Warn "Could not remove ${path}: $($_.Exception.Message)"
            }
        }
    }

    foreach ($regPath in (Get-EdgeUninstallRegistryPaths -IncludeWebView2:$IncludeWebView2)) {
        if (-not (Test-Path -LiteralPath $regPath)) { continue }
        if ($PSCmdlet.ShouldProcess($regPath, 'Remove Edge uninstall registry key')) {
            try {
                Remove-Item -LiteralPath $regPath -Recurse -Force -ErrorAction Stop
                Write-Ok "Removed registry key $regPath"
                $removed++
            }
            catch {
                Write-Warn "Could not remove registry key ${regPath}: $($_.Exception.Message)"
            }
        }
    }

    if ($removed -eq 0) {
        Write-Info 'No leftover Edge files or uninstall keys found.'
    }
    return $removed
}

function Invoke-EdgeRemoval {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch] $IncludeWebView2,
        [switch] $KeepUserData,
        [switch] $SkipBlockReinstall
    )

    $isAdmin = Test-IsAdministrator
    if (-not $isAdmin) {
        if ($WhatIfPreference) {
            Write-Warn 'Not running as administrator; previewing Edge removal plan in -WhatIf mode.'
        }
        else {
            Write-Fail 'Complete Microsoft Edge removal requires administrator privileges. Re-run from an elevated PowerShell prompt.'
            return $false
        }
    }

    Write-Step 'Step 1/5: Stopping Microsoft Edge processes'
    [void](Stop-EdgeProcesses -IncludeWebView2:$IncludeWebView2 -WhatIf:$WhatIfPreference)

    Write-Step 'Step 2/5: Running Microsoft Edge setup.exe uninstaller'
    [void](Invoke-EdgeSetupUninstall -IncludeWebView2:$IncludeWebView2 -WhatIf:$WhatIfPreference)

    Write-Step 'Step 3/5: Removing Microsoft Edge Appx and provisioned packages'
    [void](Remove-EdgeAppxPackages -IncludeWebView2:$IncludeWebView2 -IsAdmin:$isAdmin -WhatIf:$WhatIfPreference)

    Write-Step 'Step 4/5: Removing EdgeUpdate services/tasks and blocking reinstall'
    [void](Remove-EdgeServices -WhatIf:$WhatIfPreference)
    [void](Remove-EdgeScheduledTasks -WhatIf:$WhatIfPreference)
    [void](Set-EdgeReinstallBlock -IncludeWebView2:$IncludeWebView2 -SkipBlockReinstall:$SkipBlockReinstall -WhatIf:$WhatIfPreference)

    Write-Step 'Step 5/5: Removing leftover Edge folders, shortcuts, and uninstall keys'
    [void](Remove-EdgeLeftovers -IncludeWebView2:$IncludeWebView2 -KeepUserData:$KeepUserData -WhatIf:$WhatIfPreference)

    Write-Step 'Summary'
    if ($WhatIfPreference) {
        Write-Ok 'WhatIf preview completed. Nothing was modified.'
    }
    else {
        Write-Ok 'Microsoft Edge removal completed.'
    }
    return $true
}

# --- main ------------------------------------------------------------------
if ($MyInvocation.InvocationName -ne '.') {
    $ok = Invoke-EdgeRemoval `
        -IncludeWebView2:$IncludeWebView2 `
        -KeepUserData:$KeepUserData `
        -SkipBlockReinstall:$SkipBlockReinstall `
        -WhatIf:$WhatIfPreference
    if (-not $ok) { exit 1 }
    exit 0
}
