#Requires -Version 7.0
<#
.SYNOPSIS
    Apply or restore Windows 11 animation, visual, Explorer, and privacy tweaks (per-user HKCU + optional Admin policies).
.PARAMETER Action
    Apply: apply only the selected switches (-DisableAnimations, -DisableTransparency, -DisableRecentFiles, -DisableTelemetryAds, -ClassicContextMenu, -DevExplorer).
    Restore: restore Windows defaults for only the selected switches.
    DisableAnimations (default, legacy alias): equivalent to -Action Apply -DisableAnimations.
    RestoreAnimations (legacy alias): equivalent to -Action Restore -DisableAnimations.
    Status: read-only report of current animation, Explorer, and privacy settings.
.PARAMETER DisableAnimations
    With -Action Apply: turn off all Windows UI animations for maximum responsiveness.
    With -Action Restore: restore standard Windows default animations.
.PARAMETER DisableTransparency
    With -Action Apply: disable Acrylic/Mica transparency.
    With -Action Restore: re-enable transparency.
.PARAMETER DisableRecentFiles
    With -Action Apply: disable all Windows Recent files, Quick Access history,
    Start/Jump Lists tracking, and clear existing Recent shortcut/Jump List entries.
    With -Action Restore: re-enable Recent files and Jump Lists tracking.
.PARAMETER DisableTelemetryAds
    With -Action Apply: disable Windows Advertising ID, Start/Settings/Explorer/Lock Screen
    ads and suggestions, tailored diagnostic experiences, feedback prompts, and (when elevated) machine-wide
    telemetry policies plus DiagTrack/dmwappushservice services.
    With -Action Restore: restore those settings.
.PARAMETER ClassicContextMenu
    With -Action Apply: restore the classic Windows 10 right-click context menu on Windows 11.
    With -Action Restore: revert to the default Windows 11 context menu.
.PARAMETER DevExplorer
    With -Action Apply: configure File Explorer for developers (show file extensions,
    show hidden files, and open Explorer directly to This PC instead of Home).
    With -Action Restore: restore default Explorer visibility settings.
.PARAMETER RestartExplorer
    Restart explorer.exe after applying changes so taskbar and shell visuals refresh immediately.
.PARAMETER DryRun
    Preview every registry, service, history cleanup, and Windows API change without modifying anything.
#>

[CmdletBinding()]
param(
    [ValidateSet('Apply', 'Restore', 'DisableAnimations', 'RestoreAnimations', 'Status')]
    [string] $Action = 'DisableAnimations',
    [switch] $DisableAnimations,
    [switch] $DisableTransparency,
    [switch] $DisableRecentFiles,
    [switch] $DisableTelemetryAds,
    [switch] $ClassicContextMenu,
    [switch] $DevExplorer,
    [switch] $RestartExplorer,
    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')

function Get-AnimationSettingPlan {
    param(
        [ValidateSet('Apply', 'Restore', 'DisableAnimations', 'RestoreAnimations')]
        [string] $Mode,
        [switch] $IncludeAnimations,
        [switch] $IncludeTransparency,
        [switch] $IncludeRecentFiles,
        [switch] $IncludeTelemetryAds,
        [switch] $IncludeDevExplorer
    )

    $disable = ($Mode -in @('Apply', 'DisableAnimations'))
    $addAnimations = [bool]$IncludeAnimations -or ($Mode -in @('DisableAnimations', 'RestoreAnimations'))

    $entries = [System.Collections.Generic.List[pscustomobject]]::new()
    if ($addAnimations) {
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
    }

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

    if ($IncludeDevExplorer) {
        $advPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer: show known file extensions'
            Path  = $advPath
            Name  = 'HideFileExt'
            Type  = 'DWord'
            Value = if ($disable) { 0 } else { 1 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer: show hidden files and folders'
            Path  = $advPath
            Name  = 'Hidden'
            Type  = 'DWord'
            Value = if ($disable) { 1 } else { 2 }
        })
        $entries.Add([pscustomobject]@{
            Label = 'File Explorer: open directly to This PC'
            Path  = $advPath
            Name  = 'LaunchTo'
            Type  = 'DWord'
            Value = if ($disable) { 1 } else { 2 }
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
    $classicMenu = Test-Path -LiteralPath 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
    $hideExt = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'HideFileExt'
    $launchTo = Get-RegistryValueSafe 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'LaunchTo'

    Write-Info ("Window minimize/maximize animations (MinAnimate): {0}" -f ($(if ($minAnim -eq '0') { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Taskbar animations (TaskbarAnimations):           {0}" -f ($(if ($taskbar -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Menu show delay (MenuShowDelay):                  {0} ms" -f ($(if ($null -ne $menuDelay) { $menuDelay } else { 'default' })))
    Write-Info ("Transparency effects (EnableTransparency):        {0}" -f ($(if ($transparency -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Recent files & Jump Lists (ShowRecent/TrackDocs): {0}" -f ($(if ($showRecent -eq 0 -and $trackDocs -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Windows trackers & ads (AdvertisingInfo/Privacy): {0}" -f ($(if ($adInfo -eq 0 -and $tailored -eq 0) { 'Disabled' } else { 'Enabled' })))
    Write-Info ("Classic right-click menu (Win11 CLSID override):  {0}" -f ($(if ($classicMenu) { 'Enabled' } else { 'Windows 11 default' })))
    Write-Info ("Dev Explorer (show extensions / open This PC):    {0}" -f ($(if ($hideExt -eq 0 -and $launchTo -eq 1) { 'Enabled' } else { 'Default' })))
    Write-Ok 'Status check complete'
}

function Set-ClassicContextMenu {
    param([bool] $EnableClassic)

    $clsidRoot = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
    $inproc = Join-Path $clsidRoot 'InprocServer32'

    Write-Step 'Windows 11 Classic Context Menu'
    if ($EnableClassic) {
        if ($DryRun) {
            Write-Info "[dry-run] would create $inproc with empty default value (enable classic right-click menu)"
            return
        }
        if (-not (Test-Path -LiteralPath $inproc)) {
            New-Item -Path $inproc -Force | Out-Null
        }
        Set-ItemProperty -LiteralPath $inproc -Name '(default)' -Value '' -ErrorAction Stop
        Write-Ok 'Classic right-click context menu enabled (restart Explorer to apply)'
    }
    else {
        if ($DryRun) {
            Write-Info "[dry-run] would remove $clsidRoot (restore Windows 11 default context menu)"
            return
        }
        if (Test-Path -LiteralPath $clsidRoot) {
            Remove-Item -LiteralPath $clsidRoot -Recurse -Force -ErrorAction Stop
            Write-Ok 'Restored default Windows 11 context menu (restart Explorer to apply)'
        }
        else {
            Write-Info 'Windows 11 default context menu is already active'
        }
    }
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

$isRestore = ($Action -in @('Restore', 'RestoreAnimations'))
$includeAnimations = [bool]$DisableAnimations -or ($Action -in @('DisableAnimations', 'RestoreAnimations'))
$hasAnyTweak = $includeAnimations -or $DisableTransparency -or $DisableRecentFiles -or $DisableTelemetryAds -or $ClassicContextMenu -or $DevExplorer -or $RestartExplorer
if (-not $hasAnyTweak) {
    Write-Warn 'No tweak options selected; nothing to apply.'
    exit 0
}

$modeLabel = if ($isRestore) {
    'Restoring selected Windows default settings'
} elseif ($includeAnimations -and (-not ($DisableTransparency -or $DisableRecentFiles -or $DisableTelemetryAds -or $ClassicContextMenu -or $DevExplorer))) {
    'Disabling all Windows animations'
} else {
    'Applying selected Windows tweaks'
}
if ($DryRun) { Write-Step "[dry-run] $modeLabel" } else { Write-Step $modeLabel }

$plan = @(Get-AnimationSettingPlan -Mode $Action `
        -IncludeAnimations:$includeAnimations `
        -IncludeTransparency:$DisableTransparency `
        -IncludeRecentFiles:$DisableRecentFiles `
        -IncludeTelemetryAds:$DisableTelemetryAds `
        -IncludeDevExplorer:$DevExplorer)
foreach ($entry in $plan) {
    Set-RegistrySetting -Entry $entry
}

if ($includeAnimations) {
    Invoke-LiveAnimationBroadcast -EnableAnimations:$isRestore
}

if ($DisableRecentFiles -and (-not $isRestore)) {
    Clear-RecentFilesHistory
}

if ($DisableTelemetryAds) {
    Set-TelemetryServices -DisableServices:(-not $isRestore)
}

if ($ClassicContextMenu) {
    Set-ClassicContextMenu -EnableClassic:(-not $isRestore)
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
        Write-Info 'Most tweaks update immediately; sign out or restart Explorer if any shell or taskbar visual lingers.'
    }
}
exit 0
