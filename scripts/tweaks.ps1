#Requires -Version 7.0
<#
.SYNOPSIS
    Disable or restore Windows 11 UI animations and optional transparency effects (per-user HKCU).
.PARAMETER Action
    DisableAnimations (default): turn off all Windows UI animations for maximum responsiveness.
    RestoreAnimations: restore standard Windows default animations.
    Status: read-only report of current animation and transparency settings.
.PARAMETER DisableTransparency
    When paired with DisableAnimations, also disables Acrylic/Mica transparency.
    When paired with RestoreAnimations, re-enables transparency.
.PARAMETER DisableRecentFiles
    When paired with DisableAnimations, disables all Windows Recent files, Quick Access history,
    Start/Jump Lists tracking, and clears existing Recent shortcut/Jump List entries.
    When paired with RestoreAnimations, re-enables Recent files and Jump Lists tracking.
.PARAMETER DisableTelemetryAds
    When paired with DisableAnimations, disables Windows Advertising ID, Start/Settings/Explorer/Lock Screen
    ads and suggestions, tailored diagnostic experiences, feedback prompts, and (when elevated) machine-wide
    telemetry policies plus DiagTrack/dmwappushservice services.
    When paired with RestoreAnimations, restores those settings.
.PARAMETER RestartExplorer
    Restart explorer.exe after applying changes so taskbar and shell visuals refresh immediately.
.PARAMETER DryRun
    Preview every registry, service, history cleanup, and Windows API change without modifying anything.
#>

[CmdletBinding()]
param(
    [ValidateSet('DisableAnimations', 'RestoreAnimations', 'Status')]
    [string] $Action = 'DisableAnimations',
    [switch] $DisableTransparency,
    [switch] $DisableRecentFiles,
    [switch] $DisableTelemetryAds,
    [switch] $RestartExplorer,
    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')

function Get-AnimationSettingPlan {
    param(
        [ValidateSet('DisableAnimations', 'RestoreAnimations')]
        [string] $Mode,
        [switch] $IncludeTransparency,
        [switch] $IncludeRecentFiles,
        [switch] $IncludeTelemetryAds
    )

    $disable = ($Mode -eq 'DisableAnimations')

    $entries = [System.Collections.Generic.List[pscustomobject]]::new()
    $entries.Add([pscustomobject]@{
        Label = 'Window minimize/maximize animations'
        Path  = 'HKCU:\Control Panel\Desktop\WindowMetrics'
        Name  = 'MinAnimate'
        Type  = 'String'
        Value = if ($disable) { '0' } else { '1' }
    })
    $entries.Add([pscustomobject]@{
        Label = 'UI effects bitmask (menus, tooltips, combo boxes, smooth scroll)'
        Path  = 'HKCU:\Control Panel\Desktop'
        Name  = 'UserPreferencesMask'
        Type  = 'Binary'
        Value = if ($disable) {
            [byte[]](0x90, 0x12, 0x03, 0x80, 0x10, 0x00, 0x00, 0x00)
        } else {
            [byte[]](0x9E, 0x3E, 0x07, 0x80, 0x12, 0x00, 0x00, 0x00)
        }
    })
    $entries.Add([pscustomobject]@{
        Label = 'Menu show delay (ms)'
        Path  = 'HKCU:\Control Panel\Desktop'
        Name  = 'MenuShowDelay'
        Type  = 'String'
        Value = if ($disable) { '0' } else { '400' }
    })
    $entries.Add([pscustomobject]@{
        Label = 'Visual effects profile (Custom vs Windows default)'
        Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
        Name  = 'VisualFXSetting'
        Type  = 'DWord'
        Value = if ($disable) { 3 } else { 0 }
    })
    $entries.Add([pscustomobject]@{
        Label = 'Taskbar animations'
        Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        Name  = 'TaskbarAnimations'
        Type  = 'DWord'
        Value = if ($disable) { 0 } else { 1 }
    })
    $entries.Add([pscustomobject]@{
        Label = 'Translucent selection rectangle'
        Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        Name  = 'ListviewAlphaSelect'
        Type  = 'DWord'
        Value = if ($disable) { 0 } else { 1 }
    })
    $entries.Add([pscustomobject]@{
        Label = 'Desktop icon label drop shadows'
        Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        Name  = 'ListviewShadow'
        Type  = 'DWord'
        Value = if ($disable) { 0 } else { 1 }
    })
    $entries.Add([pscustomobject]@{
        Label = 'DWM Aero Peek'
        Path  = 'HKCU:\Software\Microsoft\Windows\DWM'
        Name  = 'EnableAeroPeek'
        Type  = 'DWord'
        Value = if ($disable) { 0 } else { 1 }
    })
    $entries.Add([pscustomobject]@{
        Label = 'DWM taskbar thumbnail cache animations'
        Path  = 'HKCU:\Software\Microsoft\Windows\DWM'
        Name  = 'AlwaysHibernateThumbnails'
        Type  = 'DWord'
        Value = if ($disable) { 0 } else { 1 }
    })

    if ($IncludeTransparency) {
        $entries.Add([pscustomobject]@{
            Label = 'Windows transparency effects (Acrylic / Mica)'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            Name  = 'EnableTransparency'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
    }

    if ($IncludeRecentFiles) {
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer: show recently used files'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
            Name  = 'ShowRecent'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer: show frequently used folders'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
            Name  = 'ShowFrequent'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer: show cloud/Office.com files in Quick Access'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
            Name  = 'ShowCloudFilesInQuickAccess'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Start & Jump Lists: track recently opened items'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            Name  = 'Start_TrackDocs'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Start: track most used apps'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            Name  = 'Start_TrackProgs'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Start: recommended tips & recent suggestions'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            Name  = 'Start_IrisRecommendations'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
    }

    if ($IncludeTelemetryAds) {
        $entries.Add([pscustomobject]@{
            Label = 'Windows Advertising ID (personalized ads)'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'
            Name  = 'Enabled'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Tailored experiences with diagnostic data'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy'
            Name  = 'TailoredExperiencesWithDiagnosticDataEnabled'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer sync provider ads (OneDrive/M365 banners)'
            Path  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            Name  = 'ShowSyncProviderNotifications'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Windows Feedback frequency prompts'
            Path  = 'HKCU:\Software\Microsoft\Siuf\Rules'
            Name  = 'NumberOfSIUFInPeriod'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Inking & typing implicit collection'
            Path  = 'HKCU:\Software\Microsoft\InputPersonalization'
            Name  = 'RestrictImplicitInkCollection'
            Type  = 'DWord'
            Value = if ($disable) { 1 } else { 0 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'Text typing implicit collection'
            Path  = 'HKCU:\Software\Microsoft\InputPersonalization'
            Name  = 'RestrictImplicitTextCollection'
            Type  = 'DWord'
            Value = if ($disable) { 1 } else { 0 }
        })

        $cdmPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        foreach ($cdmName in @(
                'SubscribedContent-338388Enabled'
                'SubscribedContent-338389Enabled'
                'SubscribedContent-338393Enabled'
                'SubscribedContent-353694Enabled'
                'SubscribedContent-353696Enabled'
                'SubscribedContent-310093Enabled'
                'SystemPaneSuggestionsEnabled'
                'SoftLandingEnabled'
                'SilentInstalledAppsEnabled'
                'RotatingLockScreenOverlayEnabled'
            )) {
            $entries.Add([pscustomobject]@{
                Label = "Windows ads/suggestions ($cdmName)"
                Path  = $cdmPath
                Name  = $cdmName
                Type  = 'DWord'
                Value = if ($disable) { 0 } else { 1 }
            })
        }

        # Machine-wide telemetry & consumer-ad policies (applied when elevated).
        $entries.Add([pscustomobject]@{
            Label         = 'Telemetry policy (AllowTelemetry)'
            Path          = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
            Name          = 'AllowTelemetry'
            Type          = 'DWord'
            Value         = if ($disable) { 0 } else { 1 }
            RequiresAdmin = $true
        })
        $entries.Add([pscustomobject]@{
            Label         = 'Advertising ID group policy'
            Path          = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo'
            Name          = 'DisabledByGroupPolicy'
            Type          = 'DWord'
            Value         = if ($disable) { 1 } else { 0 }
            RequiresAdmin = $true
        })
        $entries.Add([pscustomobject]@{
            Label         = 'Disable Microsoft consumer sponsored experiences'
            Path          = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
            Name          = 'DisableWindowsConsumerFeatures'
            Type          = 'DWord'
            Value         = if ($disable) { 1 } else { 0 }
            RequiresAdmin = $true
        })
        $entries.Add([pscustomobject]@{
            Label         = 'Disable Windows tips / soft-landing promotions'
            Path          = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
            Name          = 'DisableSoftLanding'
            Type          = 'DWord'
            Value         = if ($disable) { 1 } else { 0 }
            RequiresAdmin = $true
        })
    }

    return $entries.ToArray()
}

function Get-RegistryValueSafe {
    param([string] $Path, [string] $Name)
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        return $item.GetValue($Name, $null)
    }
    catch {
        return $null
    }
}

function Show-AnimationStatus {
    Write-Step 'Inspecting Windows animation, visual, Recent files & privacy settings'
    $minAnim = Get-RegistryValueSafe 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate'
    $taskbar = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations'
    $menuDelay = Get-RegistryValueSafe 'HKCU:\Control Panel\Desktop' 'MenuShowDelay'
    $transparency = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'
    $showRecent = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowRecent'
    $trackDocs = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_TrackDocs'
    $adInfo = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled'
    $tailored = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled'

    Write-Info ("Window minimize/maximize animations (MinAnimate): {0}" -f ($(if ($minAnim -eq '0') { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Taskbar animations (TaskbarAnimations):           {0}" -f ($(if ($taskbar -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Menu show delay (MenuShowDelay):                  {0} ms" -f ($(if ($null -ne $menuDelay) { $menuDelay } else { 'default' })))
    Write-Info ("Transparency effects (EnableTransparency):        {0}" -f ($(if ($transparency -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Recent files & Jump Lists (ShowRecent/TrackDocs): {0}" -f ($(if ($showRecent -eq 0 -and $trackDocs -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Windows trackers & ads (AdvertisingInfo/Privacy): {0}" -f ($(if ($adInfo -eq 0 -and $tailored -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Ok 'Status check complete'
}

function Set-TelemetryServices {
    param([bool] $DisableServices)

    $services = @(
        @{ Name = 'DiagTrack'; RestoreType = 'Automatic'; Label = 'Connected User Experiences and Telemetry' }
        @{ Name = 'dmwappushservice'; RestoreType = 'Manual'; Label = 'WAP Push Message Routing Service' }
    )

    $isAdmin = Test-IsAdministrator
    Write-Step 'Telemetry background services'
    foreach ($svc in $services) {
        $existing = Get-Service -Name $svc.Name -ErrorAction SilentlyContinue
        if (-not $existing) { continue }

        $targetStartup = if ($DisableServices) { 'Disabled' } else { $svc.RestoreType }
        if ($DryRun) {
            $adminSuffix = if ($isAdmin) { '' } else { ' (requires administrator)' }
            Write-Info "[dry-run] would set service $($svc.Name) ($($svc.Label)) -> $targetStartup$adminSuffix"
            continue
        }
        if (-not $isAdmin) {
            Write-Warn "Skipping service $($svc.Name) (requires administrator rights; HKCU privacy/ad rules still applied)."
            continue
        }
        try {
            if ($DisableServices -and $existing.Status -ne 'Stopped') {
                Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
            }
            Set-Service -Name $svc.Name -StartupType $targetStartup -ErrorAction Stop
            Write-Ok "Service $($svc.Name) -> $targetStartup"
        }
        catch {
            Write-Warn "Could not update service $($svc.Name): $($_.Exception.Message)"
        }
    }
}

function Clear-RecentFilesHistory {
    $recentRoot = Join-Path $env:APPDATA 'Microsoft\Windows\Recent'
    $targets = @(
        @{ Path = $recentRoot; Filter = '*.lnk'; Label = 'Recent file shortcuts' }
        @{ Path = (Join-Path $recentRoot 'AutomaticDestinations'); Filter = '*'; Label = 'Automatic Jump Lists' }
        @{ Path = (Join-Path $recentRoot 'CustomDestinations'); Filter = '*'; Label = 'Custom Jump Lists' }
    )

    Write-Step 'Clearing existing Recent files & Jump Lists history'
    foreach ($t in $targets) {
        if (-not (Test-Path -LiteralPath $t.Path)) { continue }
        $items = @(Get-ChildItem -LiteralPath $t.Path -Filter $t.Filter -File -ErrorAction SilentlyContinue)
        if ($DryRun) {
            Write-Info "[dry-run] would clear $($items.Count) item(s) in $($t.Path) ($($t.Label))"
            continue
        }
        $removed = 0
        foreach ($file in $items) {
            try {
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                $removed++
            }
            catch { }
        }
        Write-Ok "Cleared $removed $($t.Label) item(s)"
    }
}

function Set-RegistrySetting {
    param([Parameter(Mandatory)][pscustomobject] $Entry)

    $requiresAdmin = $Entry.PSObject.Properties['RequiresAdmin'] -and [bool]$Entry.RequiresAdmin
    $displayVal = if ($Entry.Type -eq 'Binary') {
        ($Entry.Value | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
    } else {
        [string]$Entry.Value
    }

    if ($DryRun) {
        $adminTag = if ($requiresAdmin -and -not (Test-IsAdministrator)) { ' [requires admin]' } else { '' }
        Write-Info "[dry-run] would set $($Entry.Path)\$($Entry.Name) = $displayVal ($($Entry.Label))$adminTag"
        return
    }

    if ($requiresAdmin -and -not (Test-IsAdministrator)) {
        Write-Warn "Skipping machine policy $($Entry.Name) (requires administrator; per-user HKCU settings still applied)."
        return
    }

    if (-not (Test-Path -LiteralPath $Entry.Path)) {
        New-Item -Path $Entry.Path -Force | Out-Null
    }
    Set-ItemProperty -LiteralPath $Entry.Path -Name $Entry.Name -Value $Entry.Value -Type $Entry.Type -ErrorAction Stop
    Write-Ok "$($Entry.Label) -> $displayVal"
}

function Invoke-LiveAnimationBroadcast {
    param([bool] $EnableAnimations)

    $stateWord = if ($EnableAnimations) { 'enable' } else { 'disable' }
    if ($DryRun) {
        Write-Info "[dry-run] would broadcast Windows SystemParametersInfo to $stateWord UI/client-area/window animations"
        return
    }

    if (-not ('Windots.NativeVisualEffects' -as [type])) {
        Add-Type -Namespace 'Windots' -Name 'NativeVisualEffects' -MemberDefinition @'
            [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
            public struct ANIMATIONINFO {
                public uint cbSize;
                public int iMinAnimate;
            }

            [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
            public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, System.IntPtr pvParam, uint fWinIni);

            [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
            public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, ref ANIMATIONINFO pvParam, uint fWinIni);
'@
    }

    $SPIF_UPDATEINIFILE = [uint32]0x01
    $SPIF_SENDCHANGE    = [uint32]0x02
    $flags = $SPIF_UPDATEINIFILE -bor $SPIF_SENDCHANGE
    $boolPtr = if ($EnableAnimations) { [System.IntPtr]::new(1) } else { [System.IntPtr]::Zero }

    # 0x1043 = SPI_SETCLIENTAREAANIMATION (Windows 11 Settings -> Accessibility -> Animation effects)
    [void][Windots.NativeVisualEffects]::SystemParametersInfo([uint32]0x1043, [uint32]0, $boolPtr, $flags)
    # 0x103F = SPI_SETUIEFFECTS (menu, tooltip, combo-box animations)
    [void][Windots.NativeVisualEffects]::SystemParametersInfo([uint32]0x103F, [uint32]0, $boolPtr, $flags)
    # 0x0049 = SPI_SETANIMATION (window minimize/maximize animations)
    $animInfo = [Windots.NativeVisualEffects+ANIMATIONINFO]::new()
    $animInfo.cbSize = [uint32]8
    $animInfo.iMinAnimate = if ($EnableAnimations) { 1 } else { 0 }
    [void][Windots.NativeVisualEffects]::SystemParametersInfo([uint32]0x0049, [uint32]8, [ref]$animInfo, $flags)

    Write-Ok "Broadcasted live SystemParametersInfo update ($stateWord animations)"
}

function Restart-WindowsExplorer {
    if ($DryRun) {
        Write-Info '[dry-run] would restart explorer.exe to refresh taskbar and shell visuals'
        return
    }

    Write-Step 'Restarting Windows Explorer'
    try {
        Stop-Process -Name 'explorer' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
        if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath 'explorer.exe'
        }
        Write-Ok 'Explorer restarted'
    }
    catch {
        Write-Warn "Could not restart Explorer automatically: $($_.Exception.Message)"
    }
}

# --- main ------------------------------------------------------------------

if ($Action -eq 'Status') {
    Show-AnimationStatus
    exit 0
}

$modeLabel = if ($Action -eq 'DisableAnimations') { 'Disabling all Windows animations' } else { 'Restoring default Windows animations' }
if ($DryRun) { Write-Step "[dry-run] $modeLabel" } else { Write-Step $modeLabel }

$plan = @(Get-AnimationSettingPlan -Mode $Action -IncludeTransparency:$DisableTransparency -IncludeRecentFiles:$DisableRecentFiles -IncludeTelemetryAds:$DisableTelemetryAds)
foreach ($entry in $plan) {
    Set-RegistrySetting -Entry $entry
}

Invoke-LiveAnimationBroadcast -EnableAnimations:($Action -eq 'RestoreAnimations')

if ($DisableRecentFiles -and $Action -eq 'DisableAnimations') {
    Clear-RecentFilesHistory
}

if ($DisableTelemetryAds) {
    Set-TelemetryServices -DisableServices:($Action -eq 'DisableAnimations')
}

if ($RestartExplorer) {
    Restart-WindowsExplorer
}

Write-Step 'Summary'
if ($DryRun) {
    Write-Ok "Dry-run completed ($($plan.Count) setting(s) planned). Nothing was modified."
}
else {
    Write-Ok "$modeLabel completed ($($plan.Count) setting(s) updated)."
    if (-not $RestartExplorer) {
        Write-Info 'Most animations update immediately; sign out or restart Explorer if any taskbar effect lingers.'
    }
}
exit 0
