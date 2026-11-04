<#
.SYNOPSIS
    Remove the preinstalled "junk" apps that ship with a fresh Windows 11.

.DESCRIPTION
    Removes (per-user and, when elevated, the provisioned copy so new accounts
    stay clean) a curated list of built-in bloat: Bing apps, news/weather,
    Office hub, Solitaire, Clipchamp, Xbox, promoted third-party stubs, etc.

    Busybox apps that are actually useful (Store, Terminal, Calculator,
    Notepad, Paint, Photos, Camera, Snipping Tool, Clock, Sticky Notes) are
    protected and are never touched.

    When run as administrator, app removal uses -AllUsers: the listed apps are
    removed for every account on the PC, not only the current user.

    Nothing is removed by default that you cannot get back from the Store.

.PARAMETER DryRun
    Show what would be removed, change nothing.

.PARAMETER IncludeXbox
    Also remove the Xbox / Gaming app packages.

.PARAMETER IncludePhoneLink
    Also remove Phone Link (Your Phone / Cross Device).

.PARAMETER RemoveOneDrive
    Uninstall OneDrive (needs admin). Local OneDrive files are left untouched.

.PARAMETER RemoveEdge
    Uninstall Microsoft Edge (needs admin) and block it from being reinstalled
    by Edge Update / Windows Update. The Edge WebView2 runtime is kept, and its
    automatic updates stay enabled, because widgets and Store apps depend on it.
    Edge browsing data in %LOCALAPPDATA%\Microsoft\Edge is kept unless
    -RemoveEdgeProfile is also used.
    The native uninstaller is tried first; on Windows 11 24H2+ (which blocks
    command-line uninstalls) the script removes the Edge files/registrations
    directly instead.

.PARAMETER RemoveEdgeProfile
    Delete Microsoft Edge browsing data, with or without -RemoveEdge (on its
    own, Edge itself is kept). Wipes %LOCALAPPDATA%\Microsoft\Edge (bookmarks,
    passwords, history, cookies, cache), %APPDATA%\Microsoft\Edge, the
    %LOCALAPPDATA%\Microsoft\EdgeUpdate folder (downloaded updates and
    LocalState), and the legacy Edge MSIX package data. Cannot be undone.

.PARAMETER DisableCopilot
    Hide Copilot (policy + taskbar button).

.PARAMETER DisableWidgets
    Hide the Widgets button in the taskbar.

.PARAMETER DisableBingSearch
    Disable web/Bing suggestions in Start menu search and hide the Chat icon.

.PARAMETER CreateRestorePoint
    Create a System Restore point before doing anything.

.PARAMETER All
    Shortcut for -IncludeXbox -IncludePhoneLink -DisableCopilot -DisableWidgets
    -DisableBingSearch (OneDrive and Edge are NOT included on purpose).

.EXAMPLE
    .\debloat-app.ps1 -DryRun

.EXAMPLE
    .\debloat-app.ps1
    # remove the default bloat only

.EXAMPLE
    .\debloat-app.ps1 -All -RemoveOneDrive -RemoveEdge -CreateRestorePoint

.EXAMPLE
    .\debloat-app.ps1 -RemoveEdge -RemoveEdgeProfile
    # remove Edge including bookmarks/passwords/history
#>

[CmdletBinding()]
param(
    [switch] $DryRun,
    [switch] $IncludeXbox,
    [switch] $IncludePhoneLink,
    [switch] $RemoveOneDrive,
    [switch] $RemoveEdge,
    [switch] $RemoveEdgeProfile,
    [switch] $DisableCopilot,
    [switch] $DisableWidgets,
    [switch] $DisableBingSearch,
    [switch] $CreateRestorePoint,
    [switch] $All
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($All) {
    $IncludeXbox = $true
    $IncludePhoneLink = $true
    $DisableCopilot = $true
    $DisableWidgets = $true
    $DisableBingSearch = $true
}

# ------------------------------------------------------------- version guard

# Windows still launches .ps1 files with Windows PowerShell 5.1 ("Run with
# PowerShell") and closes the window instantly, which looks like nothing
# happened. Detect that early and keep a readable message on screen.
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Host ''
    Write-Host 'debloat-app.ps1 requires PowerShell 7 (pwsh).' -ForegroundColor Red
    Write-Host "This window is running Windows PowerShell $($PSVersionTable.PSVersion)." -ForegroundColor Red
    Write-Host ''
    Write-Host 'Use debloat.cmd instead: it starts PowerShell 7 and asks for admin.' -ForegroundColor Yellow
    Write-Host 'Or open PowerShell 7 yourself and run:' -ForegroundColor Yellow
    Write-Host '    pwsh -File .\debloat-app.ps1' -ForegroundColor Yellow
    Write-Host ''
    Start-Sleep -Seconds 20
    exit 1
}

# ---------------------------------------------------------------- modules

# Appx/Dism manage the built-in packages. Windows ships both modules and
# PowerShell 7 loads them directly, so no Windows PowerShell 5.1 relaunch is
# needed (or wanted) anymore.
foreach ($module in @('Appx', 'Dism')) {
    if (-not (Get-Module -ListAvailable -Name $module)) {
        throw "PowerShell module '$module' is missing; cannot manage Appx packages."
    }
}
Import-Module Appx, Dism -ErrorAction Stop

# ---------------------------------------------------------------- app lists

# Safe-to-remove bloat that a normal user never asks for.
$JunkApps = @(
    'Microsoft.BingNews'
    'Microsoft.BingWeather'
    'Microsoft.BingFinance'
    'Microsoft.BingSports'
    'Microsoft.BingTravel'
    'Microsoft.GetHelp'
    'Microsoft.Getstarted'                 # Tips
    'Microsoft.MicrosoftOfficeHub'
    'Microsoft.MicrosoftSolitaireCollection'
    'Microsoft.Microsoft3DViewer'
    'Microsoft.MixedReality.Portal'
    'Microsoft.ZuneMusic'                  # legacy Media Player
    'Microsoft.ZuneVideo'                  # Movies & TV
    'Microsoft.WindowsFeedbackHub'
    'Microsoft.WindowsMaps'
    'Microsoft.People'
    'Microsoft.SkypeApp'
    'Microsoft.Teams'
    'MSTeams'                              # Teams consumer
    'Clipchamp.Clipchamp'
    'Microsoft.PowerAutomateDesktop'
    'Microsoft.Todos'
    'Microsoft.Copilot'
    'Microsoft.OutlookForWindows'          # new Outlook
    'Microsoft.WindowsCommunicationsApps'  # Mail & Calendar
    'Microsoft.549981C3F5F10'              # Cortana
    'Microsoft.Windows.DevHome'
    'Microsoft.MicrosoftJournal'
    'Microsoft.Print3D'
    'Microsoft.OneConnect'
    'Microsoft.NetworkSpeedTest'
    'SpotifyAB.SpotifyMusic'
    'Disney.37853FC22B2CE'
    'BytedancePte.Ltd.TikTok'
)

$XboxApps = @(
    'Microsoft.GamingApp'
    'Microsoft.XboxApp'
    'Microsoft.XboxGamingOverlay'
    'Microsoft.XboxGameOverlay'
    'Microsoft.XboxSpeechToTextOverlay'
)

$PhoneLinkApps = @(
    'Microsoft.YourPhone'
    'MicrosoftWindows.CrossDevice'
)

# Microsoft Edge ships both as a classic desktop app (removed via its own
# setup.exe) and, on some builds, as an Appx. Edge HTML (Win10) is Appx-only.
$EdgeApps = @(
    'Microsoft.MicrosoftEdge'
    'Microsoft.MicrosoftEdge.Stable'
)

# Edge Update product GUIDs: block the browser, explicitly allow WebView2.
$EdgeStableProduct = '{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}'
$EdgeWebViewProduct = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'

# Never removed, even if a list above is edited by mistake.
$Protected = @(
    'Microsoft.WindowsStore'
    'Microsoft.StorePurchaseApp'
    'Microsoft.DesktopAppInstaller'
    'Microsoft.WindowsTerminal'
    'Microsoft.WindowsCalculator'
    'Microsoft.Paint'
    'Microsoft.ScreenSketch'
    'Microsoft.Windows.Photos'
    'Microsoft.WindowsCamera'
    'Microsoft.WindowsNotepad'
    'Microsoft.WindowsAlarms'
    'Microsoft.MicrosoftStickyNotes'
    # Store sign-in/purchases and many games depend on these, so -IncludeXbox
    # and -All must never remove them.
    'Microsoft.XboxIdentityProvider'
    'Microsoft.Xbox.TCUI'
    'Microsoft.WindowsSoundRecorder'
    'Microsoft.SecHealthUI'
    'Microsoft.Windows.Search'
    'Microsoft.UI.Xaml*'
    'Microsoft.VCLibs*'
    'Microsoft.NET.Native*'
    'Microsoft.WindowsAppRuntime*'
    'Microsoft.Windows.ShellExperienceHost'
    'Microsoft.Windows.StartMenuExperienceHost'
    'Microsoft.AAD.BrokerPlugin'
    'Microsoft.AccountsControl'
    'Microsoft.LockApp'
    'MicrosoftWindows.Client*'
    'MicrosoftWindows.UndockedDevKit'
    'Microsoft.Win32WebViewHost'
    'Microsoft.EdgeWebView2Runtime*'
    'Microsoft.MicrosoftEdgeWebView2Runtime*'
)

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
    Write-Host "    [removed] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [warn]    $Message" -ForegroundColor Yellow
}

function Write-Skip {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [skip]    $Message" -ForegroundColor DarkGray
}

function Write-Plan {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [dry-run] $Message" -ForegroundColor Magenta
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-Protected {
    param([Parameter(Mandatory)][string] $Name)
    foreach ($pattern in $Protected) {
        if ($Name -like $pattern) { return $true }
    }
    return $false
}

function Set-RegistryValue {
    param(
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)] $Value,
        [ValidateSet('DWord', 'String')][string] $Type = 'DWord'
    )

    if ($DryRun) {
        Write-Plan "set $Path\$Name = $Value"
        return
    }

    try {
        if (-not (Test-Path -LiteralPath $Path)) {
            New-Item -Path $Path -Force -ErrorAction Stop | Out-Null
        }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
        Write-Info "set $Name = $Value"
    }
    catch {
        Write-Warn "cannot set $Path\$Name = $Value : $($_.Exception.Message)"
        $script:failed++
    }
}

# ---------------------------------------------------------------- state

$script:IsAdmin = Test-IsAdministrator
$script:UseAllUsers = $script:IsAdmin
$script:removed = 0
$script:provisionedRemoved = 0
$script:failed = 0
$script:Provisioned = @{}

# ---------------------------------------------------------------- actions

function Invoke-AppRemoval {
    param([string[]] $Names)

    foreach ($name in $Names) {
        if (Test-Protected $name) {
            Write-Skip "$name (protected)"
            continue
        }

        $found = $false
        $queryFailed = $false

        # 1. package installed for the current user / all users
        $packages = @()
        try {
            if ($script:UseAllUsers) {
                $packages = @(Get-AppxPackage -Name $name -AllUsers -ErrorAction Stop)
            }
            else {
                $packages = @(Get-AppxPackage -Name $name -ErrorAction Stop)
            }
        }
        catch {
            $queryFailed = $true
            Write-Warn "cannot query ${name}: $($_.Exception.Message)"
            $script:failed++
        }

        foreach ($package in $packages) {
            $found = $true
            if (Test-Protected $package.Name) {
                Write-Skip "$($package.Name) (protected)"
                continue
            }
            if ($DryRun) {
                Write-Plan "would remove $($package.PackageFullName)"
                continue
            }
            try {
                if ($script:UseAllUsers) {
                    Remove-AppxPackage -Package $package.PackageFullName -AllUsers -ErrorAction Stop
                }
                else {
                    Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
                }
                Write-Ok "$($package.Name)"
                $script:removed++
            }
            catch {
                Write-Warn "cannot remove $($package.Name): $($_.Exception.Message)"
                $script:failed++
            }
        }

        # 2. provisioned copy -> new accounts stay clean (admin only)
        if ($script:UseAllUsers) {
            $provisioned = @()
            if ($script:Provisioned.ContainsKey($name)) {
                $provisioned = @($script:Provisioned[$name])
            }

            foreach ($package in $provisioned) {
                $found = $true
                if ($DryRun) {
                    Write-Plan "would remove provisioned $($package.DisplayName)"
                    continue
                }
                try {
                    Remove-AppxProvisionedPackage -Online -PackageName $package.PackageName -ErrorAction Stop | Out-Null
                    Write-Ok "$($package.DisplayName) (provisioned)"
                    $script:provisionedRemoved++
                }
                catch {
                    Write-Warn "cannot remove provisioned $($package.DisplayName): $($_.Exception.Message)"
                    $script:failed++
                }
            }
        }

        if (-not $found -and -not $queryFailed) { Write-Skip "$name (not installed)" }
    }
}

function Disable-OneDrive {
    $setupCandidates = @(
        (Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe'),
        (Join-Path $env:SystemRoot 'System32\OneDriveSetup.exe')
    )
    $setup = $setupCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

    if (-not $setup) {
        Write-Skip 'OneDrive is not installed'
        return
    }

    if ($DryRun) {
        Write-Plan "would uninstall OneDrive via $setup /uninstall"
        return
    }

    if (-not $script:IsAdmin) {
        Write-Warn 'uninstalling OneDrive needs admin, skipped'
        return
    }

    Stop-Process -Name OneDrive -Force -ErrorAction SilentlyContinue
    Start-Process -FilePath $setup -ArgumentList '/uninstall' -Wait
    Write-Ok 'OneDrive uninstalled (your OneDrive folder is untouched)'
}

function Get-EdgeSetupPath {
    $roots = @()
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $roots += Join-Path $base 'Microsoft\Edge\Application'
    }

    $candidates = foreach ($root in ($roots | Where-Object { Test-Path -LiteralPath $_ })) {
        foreach ($dir in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            # Only version folders, e.g. 156.0.4314.50
            if ($dir.Name -notmatch '^\d+(\.\d+){3}$') { continue }
            $setup = Join-Path $dir.FullName 'Installer\setup.exe'
            if (-not (Test-Path -LiteralPath $setup)) { continue }
            [pscustomobject]@{ Path = $setup; Version = [version]$dir.Name }
        }
    }

    $newest = $candidates | Sort-Object -Property Version -Descending | Select-Object -First 1
    if ($newest) { return $newest.Path }
    return $null
}

function Remove-EdgeShortcuts {
    $shortcuts = @(
        (Join-Path $env:PUBLIC 'Desktop\Microsoft Edge.lnk'),
        (Join-Path $env:USERPROFILE 'Desktop\Microsoft Edge.lnk'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Microsoft Edge.lnk')
    )

    foreach ($shortcut in $shortcuts) {
        if (-not (Test-Path -LiteralPath $shortcut)) { continue }
        if ($DryRun) {
            Write-Plan "would delete shortcut $shortcut"
            continue
        }
        Remove-Item -LiteralPath $shortcut -Force -ErrorAction SilentlyContinue
    }
}

function Remove-EdgeProfileData {
    $paths = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\EdgeUpdate'),
        (Join-Path $env:APPDATA 'Microsoft\Edge'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.MicrosoftEdge_8wekyb3d8bbwe'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.MicrosoftEdge.Stable_8wekyb3d8bbwe')
    )

    $found = $false
    foreach ($path in $paths) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $found = $true

        if ($DryRun) {
            Write-Plan "would delete Edge data $path"
            continue
        }

        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $path) {
            Write-Warn "could not fully delete $path (close Edge/WebView2 apps and re-run)"
        }
        else {
            Write-Ok "deleted Edge data $path"
        }
    }

    if (-not $found) { Write-Skip 'no Edge profile data found' }
}

function Disable-EdgeReinstall {
    if (-not $script:IsAdmin -and -not $DryRun) {
        Write-Warn 'blocking Edge reinstall needs admin, skipped'
        return
    }

    # Classic Edge Update registration (both registry views).
    foreach ($key in @('HKLM:\SOFTWARE\Microsoft\EdgeUpdate', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate')) {
        Set-RegistryValue $key 'DoNotUpdateToEdgeWithChromium' 1
        Set-RegistryValue $key 'InstallDefault' 0
        Set-RegistryValue $key "Install$EdgeStableProduct" 0
        Set-RegistryValue $key "Install$EdgeWebViewProduct" 1
    }

    # Official Edge Update policies. InstallDefault = 2 means "installs
    # disabled", the per-product entries below override it: Edge stays blocked,
    # WebView2 stays installable and keeps receiving updates.
    $policyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'
    Set-RegistryValue $policyKey 'InstallDefault' 2
    Set-RegistryValue $policyKey "Install$EdgeStableProduct" 0
    Set-RegistryValue $policyKey "Install$EdgeWebViewProduct" 1
    Set-RegistryValue $policyKey "Update$EdgeWebViewProduct" 1
}

function Test-EdgeInstalled {
    $roots = @()
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $roots += Join-Path $base 'Microsoft\Edge'
        $roots += Join-Path $base 'Microsoft\EdgeCore'
    }
    foreach ($root in $roots) {
        if (Test-Path -LiteralPath $root) { return $true }
    }
    return [bool](Get-EdgeSetupPath)
}

function Remove-EdgeManually {
    # Windows 11 24H2+ (and non-EEA regions) refuse the native uninstaller:
    # exit code 93 = region policy, exit code 532 = caller not allow-listed.
    # Remove the browser files/registrations directly; EdgeWebView and
    # EdgeUpdate are kept so WebView2 apps and updates keep working.
    if ($DryRun) {
        Write-Plan 'would remove Edge files and registrations directly'
        return
    }

    Write-Info 'removing Edge files and registrations directly'

    $service = Get-Service -Name 'MicrosoftEdgeElevationService' -ErrorAction SilentlyContinue
    if ($service) {
        Stop-Service -Name 'MicrosoftEdgeElevationService' -Force -ErrorAction SilentlyContinue
        & sc.exe delete 'MicrosoftEdgeElevationService' | Out-Null
        Write-Info 'removed orphan MicrosoftEdgeElevationService'
    }

    $roots = @()
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $roots += Join-Path $base 'Microsoft\Edge'
        $roots += Join-Path $base 'Microsoft\EdgeCore'
    }
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }

        & takeown.exe /f $root /r /d y | Out-Null
        & icacls.exe $root /grant 'Administrators:(F)' /t /c | Out-Null
        & attrib.exe -r -s -h /s /d "$root\*" | Out-Null
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue

        if (Test-Path -LiteralPath $root) {
            Write-Warn "could not fully remove $root (reboot and re-run)"
        }
        else {
            Write-Ok "removed $root"
        }
    }

    $keys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge',
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$EdgeStableProduct",
        "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$EdgeStableProduct",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\ClientState\$EdgeStableProduct",
        "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\ClientState\$EdgeStableProduct",
        "HKCU:\SOFTWARE\Microsoft\EdgeUpdate\ClientState\$EdgeStableProduct",
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
        'HKLM:\SOFTWARE\Clients\StartMenuInternet\Microsoft Edge',
        'HKLM:\SOFTWARE\WOW6432Node\Clients\StartMenuInternet\Microsoft Edge',
        'HKCU:\SOFTWARE\Clients\StartMenuInternet\Microsoft Edge'
    )
    foreach ($key in $keys) {
        if (-not (Test-Path -LiteralPath $key)) { continue }
        Remove-Item -LiteralPath $key -Recurse -Force -ErrorAction SilentlyContinue
        Write-Ok "removed registry $key"
    }

    foreach ($key in @('HKLM:\SOFTWARE\RegisteredApplications', 'HKLM:\SOFTWARE\WOW6432Node\RegisteredApplications')) {
        if (Test-Path -LiteralPath $key) {
            Remove-ItemProperty -Path $key -Name 'Microsoft Edge' -ErrorAction SilentlyContinue
        }
    }

    $webViewRoot = $null
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $webViewRoot = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\EdgeWebView\Application'
    }
    if (-not $webViewRoot -or -not (Test-Path -LiteralPath $webViewRoot)) {
        Write-Warn 'Edge WebView2 runtime is missing; reinstall Microsoft.EdgeWebView2Runtime'
    }
    else {
        Write-Info 'Edge WebView2 runtime kept'
    }
}

function Remove-MicrosoftEdge {
    Write-Info 'keeping Microsoft Edge WebView2 (widgets, Store and Office apps depend on it)'

    # The Edge MSIX package and its data go together: only remove it when the
    # profile is being wiped. Desktop Edge is still removed below.
    if ($RemoveEdgeProfile) {
        Invoke-AppRemoval $EdgeApps
    }

    if (-not (Test-EdgeInstalled)) {
        Write-Skip 'Microsoft Edge (desktop) is not installed'
    }
    elseif ($DryRun) {
        Write-Plan 'would uninstall Microsoft Edge via setup.exe'
        Write-Plan 'would fall back to direct file/registry removal if Windows blocks the uninstaller'
    }
    elseif (-not $script:IsAdmin) {
        Write-Warn 'uninstalling Microsoft Edge needs admin, skipped'
    }
    else {
        $setup = Get-EdgeSetupPath
        if ($setup) {
            # Never touch msedgewebview2.exe.
            Get-Process -Name msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            $process = Start-Process -FilePath $setup -ArgumentList '--uninstall', '--system-level', '--verbose-logging', '--force-uninstall' -Wait -PassThru
            Write-Info "Edge uninstaller exit code: $($process.ExitCode)"

            # The uninstaller can exit before its worker process finishes.
            $attempts = 0
            while ($attempts -lt 20 -and (Test-EdgeInstalled)) {
                Start-Sleep -Milliseconds 500
                $attempts++
            }
        }

        if (Test-EdgeInstalled) {
            Write-Warn 'native uninstaller was blocked (exit code 93/532); using direct removal'
            Remove-EdgeManually
        }

        if (Test-EdgeInstalled) {
            Write-Warn 'Microsoft Edge files are still present; reboot and re-run'
        }
        else {
            Write-Ok 'Microsoft Edge'
        }
    }

    Remove-EdgeShortcuts

    if ($RemoveEdgeProfile) {
        Write-Info 'removing Edge browsing data (bookmarks, passwords, history)'
        Remove-EdgeProfileData
    }

    Disable-EdgeReinstall
}

# ---------------------------------------------------------------- main

Write-Host 'Windows 11 debloat' -ForegroundColor White
if ($DryRun) {
    Write-Host 'mode: dry-run (nothing will be changed)' -ForegroundColor Magenta
}
elseif (-not $script:IsAdmin) {
    Write-Warn 'not elevated: per-user apps only, provisioned copies stay. Re-run as admin for a full cleanup.'
}
else {
    Write-Warn 'elevated: apps are removed with -AllUsers, so every account on this PC is affected.'
}

if ($script:IsAdmin) {
    # Read provisioned packages once (one roundtrip instead of one per app).
    try {
        foreach ($provisionedPackage in (Get-AppxProvisionedPackage -Online -ErrorAction Stop)) {
            # Index by package identity, e.g. Microsoft.BingNews, because the
            # removal lists use identities while PackageName also carries the
            # publisher hash and DisplayName is localized.
            $identity = ($provisionedPackage.PackageName -split '_')[0]
            if ([string]::IsNullOrEmpty($identity)) { continue }
            if (-not $script:Provisioned.ContainsKey($identity)) {
                $script:Provisioned[$identity] = @()
            }
            $script:Provisioned[$identity] += $provisionedPackage
        }
    }
    catch {
        Write-Warn "cannot read provisioned packages: $($_.Exception.Message)"
        $script:UseAllUsers = $false
    }
}

if ($CreateRestorePoint -and -not $DryRun) {
    Write-Step 'Creating a restore point'
    try {
        Checkpoint-Computer -Description 'windots debloat' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Info 'restore point created'
    }
    catch {
        Write-Warn "could not create a restore point: $($_.Exception.Message)"
    }
}

Write-Step 'Removing built-in junk apps'
Invoke-AppRemoval $JunkApps

if ($IncludeXbox) {
    Write-Step 'Removing Xbox / gaming packages'
    Invoke-AppRemoval $XboxApps
}

if ($IncludePhoneLink) {
    Write-Step 'Removing Phone Link'
    Invoke-AppRemoval $PhoneLinkApps
}

if ($RemoveOneDrive) {
    Write-Step 'Uninstalling OneDrive'
    Disable-OneDrive
}

if ($RemoveEdge) {
    Write-Step 'Uninstalling Microsoft Edge (WebView2 is kept)'
    Remove-MicrosoftEdge
}
elseif ($RemoveEdgeProfile) {
    # -RemoveEdgeProfile works on its own: wipe the data, keep Edge.
    Write-Step 'Removing Edge profile data (Edge itself is kept)'
    Write-Warn 'Edge is kept; only its browsing data is deleted.'
    Remove-EdgeProfileData
}

if ($DisableCopilot) {
    Write-Step 'Disabling Copilot'
    Set-RegistryValue 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowCopilotButton' 0
}

if ($DisableWidgets) {
    Write-Step 'Hiding Widgets button'
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarDa' 0
}

if ($DisableBingSearch) {
    Write-Step 'Disabling web/Bing search in Start menu'
    Set-RegistryValue 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarMn' 0
}

Write-Step 'Summary'
if ($DryRun) {
    Write-Host '    dry-run finished, nothing was removed.' -ForegroundColor Cyan
}
else {
    Write-Host "    apps removed: $($script:removed), provisioned entries: $($script:provisionedRemoved)" -ForegroundColor Cyan
    if ($script:failed -gt 0) {
        Write-Host "    failures: $($script:failed) (usually apps that are in use; close them and re-run)" -ForegroundColor Yellow
    }
    Write-Host '    sign out / restart to finish applying.' -ForegroundColor Cyan
}

# Failures mean work was left undone (app in use, blocked registry write, ...).
if (-not $DryRun -and $script:failed -gt 0) { exit 1 }
