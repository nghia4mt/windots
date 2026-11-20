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

.PARAMETER SelectedApps
    Remove only these catalog keys. Accepts an array or one comma-separated
    string. Keys come from Get-DebloatAppCatalog
    (WhatsApp, Adobe Express, LinkedIn and the removable Xbox packages).
    Explicit empty or unknown keys are rejected; omitted means the default list.

.PARAMETER SkipDefaultApps
    Skip all default-app entries; optional Xbox, Phone Link and policy flags
    still apply. Cannot be combined with SelectedApps.

.PARAMETER IncludeXbox
    Also remove the Xbox / Gaming app packages.

.PARAMETER IncludePhoneLink
    Also remove Phone Link (Your Phone / Cross Device).

.PARAMETER RemoveOneDrive
    Uninstall OneDrive (needs admin). Local OneDrive files are left untouched.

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
    -DisableBingSearch (OneDrive is NOT included on purpose).

.EXAMPLE
    .\debloat-app.ps1
    # remove the default bloat only

.EXAMPLE
    .\debloat-app.ps1 -All -RemoveOneDrive -CreateRestorePoint
#>

[CmdletBinding()]
param(
    [switch] $DryRun,
    [AllowNull()][AllowEmptyCollection()][AllowEmptyString()][string[]] $SelectedApps,
    [switch] $SkipDefaultApps,
    [switch] $IncludeXbox,
    [switch] $IncludePhoneLink,
    [switch] $RemoveOneDrive,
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

# Runtime PS7 check so 5.1 launches show a readable message before exiting.
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Host ''
    Write-Host 'debloat-app.ps1 requires PowerShell 7 (pwsh).' -ForegroundColor Red
    Write-Host "This window is running Windows PowerShell $($PSVersionTable.PSVersion)." -ForegroundColor Red
    Write-Host ''
    Write-Host 'Use scripts\debloat.cmd instead: it starts PowerShell 7 and asks for admin.' -ForegroundColor Yellow
    Write-Host 'Or open PowerShell 7 yourself and run:' -ForegroundColor Yellow
    Write-Host '    pwsh -File .\scripts\debloat-app.ps1' -ForegroundColor Yellow
    Write-Host ''
    Start-Sleep -Seconds 20
    exit 1
}

# ---------------------------------------------------------------- helpers

. (Join-Path $PSScriptRoot 'common.ps1')

. (Join-Path $PSScriptRoot 'debloat-catalog.ps1')
$selectionParameters = @{ SkipDefaultApps = $SkipDefaultApps }
if ($PSBoundParameters.ContainsKey('SelectedApps')) { $selectionParameters.SelectedApps = $SelectedApps }
$JunkApps = @(Resolve-DebloatAppSelection @selectionParameters)

foreach ($module in @('Appx', 'Dism')) {
    if (-not (Get-Module -ListAvailable -Name $module)) {
        throw "PowerShell module '$module' is missing; cannot manage Appx packages."
    }
}
Import-Module Appx, Dism -ErrorAction Stop

# ---------------------------------------------------------------- app lists

# Safe-to-remove bloat that a normal user never asks for.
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

# This script reports removals instead of successes, so it keeps its own [ok]
# line; the rest of the messaging comes from scripts\common.ps1.
function Write-Removed {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [removed] $Message" -ForegroundColor Green
}

function Write-Skip {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [skip]    $Message" -ForegroundColor DarkGray
}

function Write-Plan {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [dry-run] $Message" -ForegroundColor Magenta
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
                Write-Removed "$($package.Name)"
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
                    Write-Removed "$($package.DisplayName) (provisioned)"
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

    $exitCode = $null
    try {
        $exitCode = (Start-Process -FilePath $setup -ArgumentList '/uninstall' -Wait -PassThru -ErrorAction Stop).ExitCode
    }
    catch {
        Write-Warn "cannot run $setup /uninstall : $($_.Exception.Message)"
        $script:failed++
        return
    }

    if ($exitCode -ne 0) {
        Write-Warn "OneDrive uninstall returned exit code $exitCode; nothing else was changed"
        $script:failed++
        return
    }

    # The uninstaller can report success while the client is still on disk (it
    # goes away at the next sign-out), so only claim the removal once it is
    # really gone.
    if (Test-PathExists (Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\OneDrive.exe')) {
        Write-Warn 'OneDrive was uninstalled but its client is still on disk; sign out and run it again to finish'
        return
    }

    Write-Removed 'OneDrive uninstalled (your OneDrive folder is untouched)'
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
                $script:Provisioned[$identity] = [System.Collections.Generic.List[object]]::new()
            }
            $script:Provisioned[$identity].Add($provisionedPackage)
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
