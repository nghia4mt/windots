#Requires -Version 7.0
<#
.SYNOPSIS
    WinForms GUI for Windots (install and debloat).

.EXAMPLE
    pwsh -NoProfile -File .\windots-gui.ps1

.EXAMPLE
    pwsh -NoProfile -File .\windots-gui.ps1 -PlanOnly -Preset ConfigOnly
#>
[CmdletBinding()]
param(
    [switch] $PlanOnly,

    [ValidateSet('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')]
    [string] $Preset = 'Full',

    [string[]] $Apps,
    [switch] $SkipScoop,
    [switch] $SkipApps,
    [switch] $SkipConfig,
    [switch] $SymlinkConfig,
    [ValidateRange(0, 6)]
    [int] $InitialTab = 0,
    [switch] $SelfTest,
    [switch] $Simulate
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:RepoRoot = $PSScriptRoot
$script:ScriptsRoot = Join-Path -Path $script:RepoRoot -ChildPath 'scripts'
$script:InstallScript = Join-Path -Path $script:ScriptsRoot -ChildPath 'install.ps1'
$script:LogicPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'gui-logic.ps1'
$script:RunnerPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'gui-runner.ps1'
$script:CommonPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'common.ps1'
$script:DebloatCatalogPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'debloat-catalog.ps1'
$script:InventoryPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'app-inventory.ps1'
$script:PanelsPath = Join-Path -Path $script:ScriptsRoot -ChildPath 'gui-panels.ps1'

$missing = @()
foreach ($required in @($script:LogicPath, $script:RunnerPath, $script:CommonPath, $script:DebloatCatalogPath, $script:InventoryPath, $script:PanelsPath)) {
    if (-not (Test-Path -LiteralPath $required)) { $missing += $required }
}
if ($missing.Count -gt 0) {
    $message = "windots-gui: missing required file(s): $($missing -join '; '). Supporting scripts must live under scripts\."
    [Console]::Error.WriteLine($message)
    Write-Output $message
    exit 1
}
. $script:LogicPath
. $script:RunnerPath
. $script:DebloatCatalogPath
. $script:InventoryPath
. $script:PanelsPath
. $script:CommonPath

$script:PresetKeys = @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')
$script:PresetLabels = @('Full install', 'Config only', 'Apps only', 'Nothing', 'Custom')
$script:Ui = @{}
$script:Run = $null
$script:Timer = $null
$script:Running = $false
$script:Aborted = $false
$script:Cancelling = $false
$script:ClosePending = $false
$script:Updating = $false
$script:LogDir = $null
$script:Preview = $null
$script:IsAdmin = [bool](Test-IsAdministrator)
$script:PromptHook = $null

function ConvertTo-GuiAppList {
    param([string[]] $Values)

    $result = [System.Collections.Generic.List[string]]::new()
    foreach ($value in @($Values)) {
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        foreach ($item in ($value -split ',')) {
            $trimmed = $item.Trim()
            if ($trimmed) { $result.Add($trimmed) }
        }
    }
    return , $result.ToArray()
}

function Test-GuiScoopInstalled {
    $scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
    return [bool](Test-Path -LiteralPath (Join-Path $scoopRoot 'shims\scoop.ps1'))
}

function Update-GuiScoopStatus {
    if (-not $script:Ui.ContainsKey('ScoopStatusLabel')) { return }
    $installed = Test-GuiScoopInstalled
    if ($installed) {
        $script:Ui.ScoopStatusLabel.Text = 'Scoop: Installed'
        $script:Ui.ScoopStatusLabel.ForeColor = [System.Drawing.Color]::FromArgb(21, 128, 61)
    }
    else {
        $script:Ui.ScoopStatusLabel.Text = 'Scoop: Not installed'
        $script:Ui.ScoopStatusLabel.ForeColor = [System.Drawing.Color]::FromArgb(180, 83, 9)
    }
    if ($script:Ui.ContainsKey('InstallScoopNowButton')) {
        $installExists = Test-Path -LiteralPath $script:InstallScript
        $canInstallScoop = (-not $script:Running) -and (-not $installed) -and $installExists
        $script:Ui.InstallScoopNowButton.Enabled = $canInstallScoop
        $script:Ui.InstallScoopNowButton.Visible = -not $installed
        $script:Ui.InstallScoopNowButton.Text = 'Install Scoop'
    }
}

function Set-GuiButtonStyle {
    param(
        [Parameter(Mandatory)][System.Windows.Forms.Button] $Button,
        [ValidateSet('Primary', 'Danger', 'Secondary', 'Banner')] [string] $Variant = 'Secondary'
    )

    $Button.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
    $Button.UseVisualStyleBackColor = $false

    switch ($Variant) {
        'Primary' {
            $Button.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
            $Button.ForeColor = [System.Drawing.Color]::White
            $Button.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
            $Button.FlatAppearance.BorderSize = 0
            $Button.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(29, 78, 216)
            $Button.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(30, 64, 175)
        }
        'Danger' {
            $Button.BackColor = [System.Drawing.Color]::FromArgb(220, 38, 38)
            $Button.ForeColor = [System.Drawing.Color]::White
            $Button.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
            $Button.FlatAppearance.BorderSize = 0
            $Button.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(185, 28, 28)
            $Button.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
        }
        'Banner' {
            $Button.BackColor = [System.Drawing.Color]::White
            $Button.ForeColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
            $Button.Font = [System.Drawing.Font]::new('Segoe UI', 8.75, [System.Drawing.FontStyle]::Bold)
            $Button.FlatAppearance.BorderSize = 0
            $Button.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(254, 226, 226)
        }
        default {
            $Button.BackColor = [System.Drawing.Color]::White
            $Button.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
            $Button.Font = [System.Drawing.Font]::new('Segoe UI', 9)
            $Button.FlatAppearance.BorderSize = 1
            $Button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
            $Button.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
            $Button.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
        }
    }
}

function Test-GuiAppInstalled {
    param([Parameter(Mandatory)][string] $Spec)

    if ($Spec -eq 'winget:Microsoft.Edge') {
        foreach ($candidate in @(
                (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
                (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'))) {
            if (-not [string]::IsNullOrWhiteSpace($candidate) -and (Test-Path -LiteralPath $candidate)) { return $true }
        }
        return $false
    }
    if ($Spec.StartsWith('winget:', [StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }
    if ($Spec -eq 'opencode-cli') {
        return [bool](Get-Command opencode -ErrorAction SilentlyContinue)
    }
    if ($Spec -eq 'opencode-desktop') {
        foreach ($candidate in @(
                (Join-Path $env:LOCALAPPDATA 'Programs\OpenCode\OpenCode.exe'),
                (Join-Path $env:LOCALAPPDATA 'OpenCode\OpenCode.exe'))) {
            if (Test-Path -LiteralPath $candidate) { return $true }
        }
        return $false
    }
    $scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
    $name = ($Spec -split '/')[-1]
    return [bool](Test-Path -LiteralPath (Join-Path $scoopRoot "apps\$name\current"))
}

function Apply-GuiAppProfileSelection {
    param(
        [AllowEmptyCollection()][string[]] $Apps,
        [string] $AdditionalApps = ''
    )

    if (-not $script:Ui.ContainsKey('InstallSelectedApps') -or -not $script:Ui.ContainsKey('InstallCatalog')) { return }
    $knownSpecs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $script:Ui.InstallCatalog) { [void]$knownSpecs.Add($entry.Spec) }

    $script:Ui.InstallSelectedApps.Clear()
    $extras = [System.Collections.Generic.List[string]]::new()
    foreach ($spec in @($Apps)) {
        $trimmed = [string]$spec
        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
        if ($knownSpecs.Contains($trimmed)) {
            $canonical = ($script:Ui.InstallCatalog | Where-Object { $_.Spec -eq $trimmed } | Select-Object -First 1).Spec
            if (-not $script:Ui.InstallSelectedApps.Contains($canonical)) {
                $script:Ui.InstallSelectedApps.Add($canonical)
            }
        }
        else {
            if (-not $extras.Contains($trimmed)) { $extras.Add($trimmed) }
        }
    }
    foreach ($item in (ConvertTo-GuiAppList -Values @($AdditionalApps))) {
        if (-not $extras.Contains($item)) { $extras.Add($item) }
    }

    $wasUpdating = $script:Updating
    $script:Updating = $true
    try {
        if ($script:Ui.ContainsKey('AppsBox') -and $script:Ui.AppsBox) {
            $script:Ui.AppsBox.Text = ($extras -join ', ')
        }
        Update-GuiInstallAppList
    }
    finally {
        $script:Updating = $wasUpdating
    }
    Update-GuiPreview
}

function Update-GuiInstallAppList {
    if (-not $script:Ui.ContainsKey('InstallAppsList') -or -not $script:Ui.ContainsKey('InstallCatalog')) { return }
    $filter = ''
    if ($script:Ui.ContainsKey('InstallSearchBox') -and $script:Ui.InstallSearchBox) {
        $filter = $script:Ui.InstallSearchBox.Text.Trim()
    }

    $list = $script:Ui.InstallAppsList
    $wasUpdating = $script:Updating
    $script:Updating = $true
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach ($entry in $script:Ui.InstallCatalog) {
            if ($filter) {
                $matched = ($entry.Label -like "*$filter*") -or ($entry.Spec -like "*$filter*") -or ($entry.Category -like "*$filter*")
                if (-not $matched) { continue }
            }
            $checked = $script:Ui.InstallSelectedApps.Contains($entry.Spec)
            [void]$list.Items.Add($entry, $checked)
        }
    }
    finally {
        $list.EndUpdate()
        $script:Updating = $wasUpdating
    }
}

function Update-GuiInstallInstalledStatus {
    if (-not $script:Ui.ContainsKey('InstallCatalog')) { return }
    foreach ($entry in $script:Ui.InstallCatalog) {
        $installed = Test-GuiAppInstalled -Spec $entry.Spec
        $entry.Installed = $installed
        $entry.DisplayText = if ($installed) { "$($entry.Label)  [Installed]" } else { $entry.Label }
    }
    Update-GuiInstallAppList
}

# Secondary tab panels and async scan helpers live in scripts\gui-panels.ps1.

function Show-GuiPrompt {
    param(
        [string] $Text,
        [string] $Title,
        [ValidateSet('YesNo', 'OK')] [string] $Buttons = 'YesNo',
        [ValidateSet('Question', 'Warning', 'Error', 'Information')] [string] $Icon = 'Question'
    )

    if ($script:PromptHook) {
        return (& $script:PromptHook @{ Text = $Text; Title = $Title; Buttons = $Buttons; Icon = $Icon })
    }

    $owner = $null
    if ($script:Ui.ContainsKey('Form')) { $owner = $script:Ui['Form'] }
    if ($owner) { return [System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title, $Buttons, $Icon) }
    return [System.Windows.Forms.MessageBox]::Show($Text, $Title, $Buttons, $Icon)
}

function Get-GuiPresetFlags {
    param([string] $Preset)

    $presets = Get-GuiPreset
    if (-not $presets.Contains($Preset)) { $Preset = 'Full' }
    $definition = $presets[$Preset]
    return @{
        SkipScoop     = [bool] $definition.SkipScoop
        SkipApps      = [bool] $definition.SkipApps
        SkipConfig    = [bool] $definition.SkipConfig
        SymlinkConfig = [bool] $definition.SymlinkConfig
    }
}

function New-GuiPlan {
    param(
        [string] $Preset = 'Full',
        [string[]] $Apps,
        [bool] $SkipScoop,
        [bool] $SkipApps,
        [bool] $SkipConfig,
        [bool] $SymlinkConfig
    )

    $appList = @($Apps | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    $hasExplicitFlags = @('SkipScoop', 'SkipApps', 'SkipConfig', 'SymlinkConfig') |
    Where-Object { $PSBoundParameters.ContainsKey($_) }
    if (-not $hasExplicitFlags -and $Preset -ne 'Custom') {
        $flags = Get-GuiPresetFlags -Preset $Preset
        $SkipScoop = $flags.SkipScoop
        $SkipApps = $flags.SkipApps
        $SkipConfig = $flags.SkipConfig
        $SymlinkConfig = $flags.SymlinkConfig
    }

    $argumentList = @(New-GuiArgumentList -Preset 'Custom' `
            -SkipScoop:$SkipScoop `
            -SkipApps:$SkipApps `
            -SkipConfig:$SkipConfig `
            -SymlinkConfig:$SymlinkConfig `
            -Apps $appList)
    $prefix = New-GuiCommandLine -Preset 'Full'
    $argumentText = Join-GuiArgumentLine -Arguments $argumentList
    $commandLine = if ($argumentText) { "$prefix $argumentText" } else { $prefix }

    return @{
        Preset        = $Preset
        Apps          = $appList
        SkipScoop     = $SkipScoop
        SkipApps      = $SkipApps
        SkipConfig    = $SkipConfig
        SymlinkConfig = $SymlinkConfig
        Arguments     = $argumentText
        CommandLine   = $commandLine
    }
}

function Start-GuiElevatedRelaunch {
    param(
        [int] $TabIndex = 0
    )

    if ($TabIndex -lt 0 -or $TabIndex -gt 6) { $TabIndex = 0 }

    # Never spawn a real UAC prompt while a headless test prompt hook is active.
    if ($script:PromptHook) {
        return $false
    }

    $exe = (Get-Process -Id $PID).Path
    if ([string]::IsNullOrWhiteSpace($exe)) {
        Add-GuiLogLine -Line '[fail] Cannot resolve the current pwsh executable path for elevation.'
        return $false
    }

    $guiScript = Join-Path -Path $script:RepoRoot -ChildPath 'windots-gui.ps1'
    if (-not (Test-Path -LiteralPath $guiScript)) {
        Add-GuiLogLine -Line "[fail] windots-gui.ps1 not found at $guiScript."
        return $false
    }

    $argString = '-NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $guiScript) + " -InitialTab $TabIndex"
    try {
        [void](Start-Process -FilePath $exe -ArgumentList $argString -Verb RunAs -WorkingDirectory $script:RepoRoot -ErrorAction Stop)
        return $true
    }
    catch {
        $base = $_.Exception.GetBaseException()
        $cancelled = ($base -is [System.ComponentModel.Win32Exception] -and $base.NativeErrorCode -eq 1223) -or
            ($_.Exception.Message -match 'canceled by the user|cancelled by the user')
        if ($cancelled) {
            Add-GuiLogLine -Line '[warn] Elevation was cancelled at the UAC prompt.'
            Set-GuiStatus -Text 'Elevation cancelled' -Color ([System.Drawing.Color]::DarkOrange)
        }
        else {
            Add-GuiLogLine -Line "[fail] Could not relaunch as Administrator: $($_.Exception.Message)"
            Set-GuiStatus -Text 'Elevation failed' -Color ([System.Drawing.Color]::Red)
            [void](Show-GuiPrompt -Text "Could not restart Windots as Administrator:`r`n$($_.Exception.Message)" -Title 'Administrator required' -Buttons 'OK' -Icon 'Error')
        }
        return $false
    }
}

function Request-GuiElevation {
    param(
        [Parameter(Mandatory)][string] $Reason,
        [int] $TabIndex = -1
    )

    if ($TabIndex -lt 0) {
        $TabIndex = if ($script:Ui.ContainsKey('TaskTabs') -and $script:Ui.TaskTabs) { [int]$script:Ui.TaskTabs.SelectedIndex } else { 0 }
    }

    $text = "$Reason`r`n`r`nRestart Windots as Administrator now? (Windows UAC will prompt for permission and reopen this tab.)"
    $answer = Show-GuiPrompt -Text $text -Title 'Administrator required' -Buttons 'YesNo' -Icon 'Warning'
    if ($answer -ne 'Yes') { return $false }

    $launched = Start-GuiElevatedRelaunch -TabIndex $TabIndex
    if ($launched -and $script:Ui.ContainsKey('Form') -and $script:Ui.Form -and (-not $script:Ui.Form.IsDisposed)) {
        $script:Ui.Form.Close()
    }
    return [bool]$launched
}

function Start-GuiRelaunch {
    $launch = 'pwsh -NoProfile -File "{0}"' -f $PSCommandPath
    $text = @(
        'A window that is already elevated cannot drop its own token, so this window cannot reopen itself without admin.'
        ''
        'Do this yourself:'
        '  1. Open a normal (non-elevated) PowerShell 7 window. The Start menu entry is normal unless you pick "Run as administrator".'
        "  2. Run: $launch"
        '  3. Check the "admin:" field on the first line of the new window says "no" before running a plan that includes Scoop.'
    ) -join "`r`n"

    try {
        [void](Show-GuiPrompt -Text $text -Title 'Open a normal terminal' -Buttons 'OK' -Icon 'Information')
    }
    catch {
        Add-GuiLogLine -Line "[warn] could not show the relaunch help: $($_.Exception.Message)"
        Add-GuiLogLine -Line "[step] run this from a normal PowerShell window: $launch"
    }
}

function Initialize-GuiLogDir {
    param()

    foreach ($candidate in @(
            (Join-Path -Path $env:TEMP -ChildPath 'windots-gui'),
            (Join-Path -Path $env:LOCALAPPDATA -ChildPath 'windots-gui'))) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        try {
            if (-not (Test-Path -LiteralPath $candidate)) {
                New-Item -ItemType Directory -Path $candidate -Force | Out-Null
            }
            $probe = Join-Path -Path $candidate -ChildPath ('.probe-{0}' -f (Get-Date -Format 'HHmmssfff'))
            [System.IO.File]::WriteAllText($probe, 'ok')
            Remove-Item -LiteralPath $probe -Force
            return $candidate
        }
        catch {
            continue
        }
    }
    return $null
}

function Assert-GuiLogDir {
    param()

    if ($script:LogDir) { return $true }
    $dir = Initialize-GuiLogDir
    if (-not $dir) {
        $message = "windots-gui: cannot write a log folder under `$env:TEMP or `$env:LOCALAPPDATA."
        [Console]::Error.WriteLine($message)
        # Headless has no Form key at all: fall back to the console, never throw.
        if ($script:Ui.ContainsKey('Form') -and $script:Ui['Form']) {
            [void](Show-GuiPrompt -Text $message -Title 'windots' -Buttons 'OK' -Icon 'Error')
        }
        return $false
    }
    $script:LogDir = $dir
    return $true
}

# --- view model ------------------------------------------------------------

function Get-GuiSelectedPreset {
    if (-not $script:Ui.ContainsKey('PresetBox') -or -not $script:Ui.PresetBox) { return 'Full' }
    $index = $script:Ui.PresetBox.SelectedIndex
    if ($index -lt 0 -or $index -ge $script:PresetKeys.Count) { return 'Full' }
    return $script:PresetKeys[$index]
}

function Test-GuiAppsRelevant {
    if (-not $script:Ui.ContainsKey('SkipAppsBox') -or -not $script:Ui.SkipAppsBox) { return $true }
    return (-not $script:Ui.SkipAppsBox.Checked)
}

function Set-GuiPresetControls {
    if (-not $script:Ui.ContainsKey('PresetBox') -or -not $script:Ui.SkipScoopBox) { return }
    $key = Get-GuiSelectedPreset
    if ($key -eq 'Custom') { return }

    $presets = Get-GuiPreset
    if (-not $presets.Contains($key)) { return }
    $definition = $presets[$key]

    $script:Ui.SkipScoopBox.Checked = [bool]$definition.SkipScoop
    if ($script:Ui.ContainsKey('InstallScoopBox')) {
        $script:Ui.InstallScoopBox.Checked = -not [bool]$definition.SkipScoop
    }
    $script:Ui.SkipAppsBox.Checked = [bool]$definition.SkipApps
    $script:Ui.SkipConfigBox.Checked = [bool]$definition.SkipConfig
    $script:Ui.SymlinkConfigBox.Checked = [bool]$definition.SymlinkConfig
}

function Set-GuiBusyState {
    param([bool] $Busy)

    $script:Running = $Busy
    if ($script:Ui.ContainsKey('TaskTabs')) {
        $script:Ui.TaskTabs.Enabled = -not $Busy
        foreach ($name in @('DebloatAppsList', 'DebloatSelectAllButton', 'DebloatClearAppsButton', 'DebloatSearchBox', 'DebloatScanButton', 'BackupNeovimBox', 'BackupTerminalBox', 'BackupVSCodeBox', 'BackupGitBox', 'BackupDestinationBox', 'BackupBrowseButton', 'BackupMirrorBox', 'PreviewBackupButton', 'DoctorUpdateScoopBox', 'DoctorCleanupScoopBox', 'DoctorUpdateWingetBox', 'DoctorReinstallEdgeBox', 'UninstallAppsList', 'UninstallSearchBox', 'UninstallSourceBox', 'UninstallScanButton', 'UninstallSelectVisibleButton', 'UninstallClearButton', 'UninstallCleanLeftoversBox', 'UninstallRestorePointBox', 'ApplyUninstallButton', 'TweakDisableRadio', 'TweakRestoreRadio', 'TweakAnimationsBox', 'TweakRecentFilesBox', 'TweakTelemetryAdsBox', 'TweakClassicMenuBox', 'TweakDevExplorerBox', 'TweakTransparencyBox', 'TweakRestartExplorerBox', 'TweakRefreshButton', 'PreviewTweakButton', 'BrowserApplyRadio', 'BrowserRestoreRadio', 'BrowserRemoveEdgeRadio', 'BrowserRemoveEdgeKeepUserDataBox', 'BrowserRemoveEdgeIncludeWebView2Box', 'BrowserRemoveEdgeSkipBlockBox', 'BrowserEdgeAllButton', 'BrowserEdgeNoneButton', 'BrowserEdgeAIBox', 'BrowserEdgeShoppingBox', 'BrowserEdgeNewTabBox', 'BrowserEdgeTelemetryBox', 'BrowserEdgeBackgroundBox', 'BrowserChromeAllButton', 'BrowserChromeNoneButton', 'BrowserChromeAIBox', 'BrowserChromeAdsBox', 'BrowserChromeTelemetryBox', 'BrowserChromeBackgroundBox', 'BrowserDnsEdgeBox', 'BrowserDnsChromeBox', 'BrowserDnsProviderBox', 'BrowserDnsCustomUrlBox', 'PreviewBrowserButton')) {
            if ($script:Ui.ContainsKey($name)) { $script:Ui[$name].Enabled = -not $Busy }
        }
        if ((Get-Command Update-GuiBrowserDnsControls -ErrorAction SilentlyContinue) -and (-not $Busy)) {
            Update-GuiBrowserDnsControls
        }
        $script:Ui.ApplyDebloatButton.Enabled = -not $Busy
        foreach ($box in $script:Ui.DebloatOptions.Values) { $box.Enabled = -not $Busy }
    }
    $script:Ui.RunButton.Enabled = -not $Busy
    $script:Ui.CancelButton.Enabled = $Busy
    if ($script:Ui.ContainsKey('ElevateButton') -and $script:Ui.ElevateButton) {
        $script:Ui.ElevateButton.Enabled = (-not $Busy) -and (-not $script:IsAdmin)
    }
    foreach ($name in @('PresetBox', 'SkipScoopBox', 'SkipAppsBox', 'SkipConfigBox', 'InstallScoopBox', 'RestoreConfigBox')) {
        if ($script:Ui.ContainsKey($name) -and $script:Ui[$name]) { $script:Ui[$name].Enabled = -not $Busy }
    }
    if ($script:Ui.ContainsKey('SymlinkConfigBox') -and $script:Ui.SymlinkConfigBox) {
        $canSymlink = if ($script:Ui.ContainsKey('RestoreConfigBox') -and $script:Ui.RestoreConfigBox) {
            (-not $Busy) -and $script:Ui.RestoreConfigBox.Checked
        }
        else {
            -not $Busy
        }
        $script:Ui.SymlinkConfigBox.Enabled = $canSymlink
    }
    $script:Ui.AppsBox.Enabled = (-not $Busy) -and (Test-GuiAppsRelevant)
    if ($script:Ui.ContainsKey('InstallAppsList')) {
        $canChooseApps = (-not $Busy) -and (Test-GuiAppsRelevant)
        foreach ($name in @('InstallAppsList', 'SelectInstallAppsButton', 'ClearInstallAppsButton', 'InstallSearchBox', 'ProfileBox')) {
            if ($script:Ui.ContainsKey($name)) { $script:Ui[$name].Enabled = $canChooseApps }
        }
    }
    if ($script:Ui.ContainsKey('InstallScoopNowButton')) {
        if ($Busy) {
            $script:Ui.InstallScoopNowButton.Enabled = $false
        }
        elseif (Get-Command Update-GuiScoopStatus -ErrorAction SilentlyContinue) {
            Update-GuiScoopStatus
        }
    }
}

function Update-GuiPreview {
    $tabIndex = if ($script:Ui.ContainsKey('TaskTabs')) { $script:Ui.TaskTabs.SelectedIndex } else { 0 }
    $isDebloat = ($tabIndex -eq 1)
    $isBackup = ($tabIndex -eq 2)
    $isDoctor = ($tabIndex -eq 3)
    $isUninstall = ($tabIndex -eq 4)
    $isTweaks = ($tabIndex -eq 5)
    $isBrowser = ($tabIndex -eq 6)
    if ($script:Ui.ContainsKey('ApplyDebloatButton')) {
        $script:Ui.ApplyDebloatButton.Visible = $isDebloat
        if ($script:Ui.ContainsKey('PreviewBackupButton')) {
            $script:Ui.PreviewBackupButton.Visible = $isBackup
        }
        if ($script:Ui.ContainsKey('ApplyUninstallButton')) {
            $script:Ui.ApplyUninstallButton.Visible = $isUninstall
        }
        if ($script:Ui.ContainsKey('PreviewTweakButton')) {
            $script:Ui.PreviewTweakButton.Visible = $isTweaks
        }
        if ($script:Ui.ContainsKey('PreviewBrowserButton')) {
            $script:Ui.PreviewBrowserButton.Visible = $isBrowser
        }
        $tweakRestore = $script:Ui.ContainsKey('TweakRestoreRadio') -and $script:Ui.TweakRestoreRadio.Checked
        $tweakAnimOnly = ($script:Ui.ContainsKey('TweakAnimationsBox') -and $script:Ui.TweakAnimationsBox.Checked) -and
        (-not ($script:Ui.ContainsKey('TweakTransparencyBox') -and $script:Ui.TweakTransparencyBox.Checked)) -and
        (-not ($script:Ui.ContainsKey('TweakRecentFilesBox') -and $script:Ui.TweakRecentFilesBox.Checked)) -and
        (-not ($script:Ui.ContainsKey('TweakTelemetryAdsBox') -and $script:Ui.TweakTelemetryAdsBox.Checked)) -and
        (-not ($script:Ui.ContainsKey('TweakClassicMenuBox') -and $script:Ui.TweakClassicMenuBox.Checked)) -and
        (-not ($script:Ui.ContainsKey('TweakDevExplorerBox') -and $script:Ui.TweakDevExplorerBox.Checked))
        $tweakButtonText = if ($tweakRestore) { '&Restore defaults' } elseif ($tweakAnimOnly) { '&Disable animations' } else { '&Apply tweaks' }
        $browserRestore = $script:Ui.ContainsKey('BrowserRestoreRadio') -and $script:Ui.BrowserRestoreRadio.Checked
        $browserRemoveEdge = $script:Ui.ContainsKey('BrowserRemoveEdgeRadio') -and $script:Ui.BrowserRemoveEdgeRadio.Checked
        $browserButtonText = if ($browserRemoveEdge) { '&Uninstall Edge...' } elseif ($browserRestore) { '&Restore browser' } else { '&Debloat browser' }
        if ($script:Ui.ContainsKey('PreviewBrowserButton')) {
            $script:Ui.PreviewBrowserButton.Text = if ($browserRemoveEdge) { '&Preview removal' } else { '&Preview policies' }
        }
        Set-GuiButtonStyle -Button $script:Ui.RunButton -Variant $(if ($isBrowser -and $browserRemoveEdge) { 'Danger' } else { 'Primary' })
        $script:Ui.RunButton.Text = if ($isDebloat) { '&Preview cleanup' } elseif ($isBackup) { '&Start backup' } elseif ($isDoctor) { '&Run doctor' } elseif ($isUninstall) { '&Preview uninstall' } elseif ($isTweaks) { $tweakButtonText } elseif ($isBrowser) { $browserButtonText } else { '&Start install' }
        $script:Ui.AdminBanner.Visible = $script:IsAdmin -and ($tabIndex -eq 0)
        $script:Ui.RelaunchButton.Visible = $script:IsAdmin -and ($tabIndex -eq 0)
        if ($script:Ui.ContainsKey('AdminStrip')) {
            $script:Ui.AdminStrip.Visible = $script:Ui.AdminBanner.Visible
        }
    }
    if ($isBrowser) {
        if (Get-Command Update-GuiBrowserDnsControls -ErrorAction SilentlyContinue) {
            Update-GuiBrowserDnsControls
        }
        $isRemoveEdge = $script:Ui.ContainsKey('BrowserRemoveEdgeRadio') -and $script:Ui.BrowserRemoveEdgeRadio.Checked
        if ($isRemoveEdge) {
            $target = Join-Path (Split-Path $script:InstallScript -Parent) 'remove-edge.ps1'
            $keepUserData = $script:Ui.ContainsKey('BrowserRemoveEdgeKeepUserDataBox') -and $script:Ui.BrowserRemoveEdgeKeepUserDataBox.Checked
            $includeWebView2 = $script:Ui.ContainsKey('BrowserRemoveEdgeIncludeWebView2Box') -and $script:Ui.BrowserRemoveEdgeIncludeWebView2Box.Checked
            $skipBlock = $script:Ui.ContainsKey('BrowserRemoveEdgeSkipBlockBox') -and $script:Ui.BrowserRemoveEdgeSkipBlockBox.Checked
            $plan = New-GuiRemoveEdgePlan -ScriptPath $target `
                -IncludeWebView2:$includeWebView2 `
                -KeepUserData:$keepUserData `
                -SkipBlockReinstall:$skipBlock
            $exists = Test-Path -LiteralPath $target
            $script:Ui.PreviewBox.Text = if (-not $exists) { "(missing) $target" } else { $plan.CommandLine }
            $script:Ui.PreviewBox.ForeColor = if (-not $exists) { [System.Drawing.Color]::Red } else { [System.Drawing.Color]::Black }
            $canRun = $exists -and (-not $script:Running)
            $script:Ui.RunButton.Enabled = $canRun
            if ($script:Ui.ContainsKey('PreviewBrowserButton')) {
                $script:Ui.PreviewBrowserButton.Enabled = $canRun
            }
            $script:Preview = if ($exists) { $plan } else { $null }
            return
        }
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'debloat-browser.ps1'
        $action = if ($script:Ui.ContainsKey('BrowserRestoreRadio') -and $script:Ui.BrowserRestoreRadio.Checked) { 'Restore' } else { 'Apply' }
        $edgeAI = $script:Ui.ContainsKey('BrowserEdgeAIBox') -and $script:Ui.BrowserEdgeAIBox.Checked
        $edgeShopping = $script:Ui.ContainsKey('BrowserEdgeShoppingBox') -and $script:Ui.BrowserEdgeShoppingBox.Checked
        $edgeNewTab = $script:Ui.ContainsKey('BrowserEdgeNewTabBox') -and $script:Ui.BrowserEdgeNewTabBox.Checked
        $edgeTelemetry = $script:Ui.ContainsKey('BrowserEdgeTelemetryBox') -and $script:Ui.BrowserEdgeTelemetryBox.Checked
        $edgeBackground = $script:Ui.ContainsKey('BrowserEdgeBackgroundBox') -and $script:Ui.BrowserEdgeBackgroundBox.Checked
        $chromeAI = $script:Ui.ContainsKey('BrowserChromeAIBox') -and $script:Ui.BrowserChromeAIBox.Checked
        $chromeAds = $script:Ui.ContainsKey('BrowserChromeAdsBox') -and $script:Ui.BrowserChromeAdsBox.Checked
        $chromeTelemetry = $script:Ui.ContainsKey('BrowserChromeTelemetryBox') -and $script:Ui.BrowserChromeTelemetryBox.Checked
        $chromeBackground = $script:Ui.ContainsKey('BrowserChromeBackgroundBox') -and $script:Ui.BrowserChromeBackgroundBox.Checked
        $edgeDns = $script:Ui.ContainsKey('BrowserDnsEdgeBox') -and $script:Ui.BrowserDnsEdgeBox.Checked
        $chromeDns = $script:Ui.ContainsKey('BrowserDnsChromeBox') -and $script:Ui.BrowserDnsChromeBox.Checked
        $dnsSelected = $edgeDns -or $chromeDns
        $dnsProvider = 'Cloudflare'
        if ($script:Ui.ContainsKey('BrowserDnsProviderBox') -and $script:Ui.BrowserDnsProviderBox.SelectedItem) {
            $selDns = $script:Ui.BrowserDnsProviderBox.SelectedItem
            if ($selDns.PSObject.Properties['Key']) { $dnsProvider = [string]$selDns.Key }
        }
        $dnsCustomUrl = if ($dnsProvider -eq 'Custom' -and $script:Ui.ContainsKey('BrowserDnsCustomUrlBox')) {
            $script:Ui.BrowserDnsCustomUrlBox.Text.Trim()
        }
        else { '' }
        $dnsInvalidCustom = ($action -eq 'Apply') -and $dnsSelected -and ($dnsProvider -eq 'Custom') -and (-not (Test-GuiDnsTemplateUrl -Url $dnsCustomUrl))
        $hasSelection = $edgeAI -or $edgeShopping -or $edgeNewTab -or $edgeTelemetry -or $edgeBackground -or $chromeAI -or $chromeAds -or $chromeTelemetry -or $chromeBackground -or $dnsSelected
        $plan = New-GuiBrowserDebloatPlan -ScriptPath $target `
            -Action $action `
            -EdgeAIAndSidebar:$edgeAI `
            -EdgeShoppingAndRewards:$edgeShopping `
            -EdgeNewTabAndNews:$edgeNewTab `
            -EdgeTelemetryAndTracking:$edgeTelemetry `
            -EdgeBackgroundAndBloat:$edgeBackground `
            -ChromeAI:$chromeAI `
            -ChromeAdsAndPrivacySandbox:$chromeAds `
            -ChromeTelemetryAndReporting:$chromeTelemetry `
            -ChromeBackgroundAndBloat:$chromeBackground `
            -EdgeDns:$edgeDns `
            -ChromeDns:$chromeDns `
            -DnsProvider $dnsProvider `
            -DnsCustomUrl $dnsCustomUrl
        $exists = Test-Path -LiteralPath $target
        $script:Ui.PreviewBox.Text = if (-not $exists) { "(missing) $target" } elseif (-not $hasSelection) { 'Select one or more Microsoft Edge / Google Chrome categories or Secure DNS targets to preview browser policies.' } elseif ($dnsInvalidCustom) { 'Enter a valid https:// DNS-over-HTTPS URL (e.g. https://dns.nextdns.io/your-id) for Custom DNS.' } else { $plan.CommandLine }
        $script:Ui.PreviewBox.ForeColor = if ((-not $exists) -or $dnsInvalidCustom) { [System.Drawing.Color]::Red } else { [System.Drawing.Color]::Black }
        $canRun = $exists -and $hasSelection -and (-not $dnsInvalidCustom) -and (-not $script:Running)
        $script:Ui.RunButton.Enabled = $canRun
        if ($script:Ui.ContainsKey('PreviewBrowserButton')) {
            $script:Ui.PreviewBrowserButton.Enabled = $canRun
        }
        $script:Preview = if ($exists -and $hasSelection -and (-not $dnsInvalidCustom)) { $plan } else { $null }
        return
    }
    if ($isTweaks) {
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'tweaks.ps1'
        $action = if ($script:Ui.ContainsKey('TweakRestoreRadio') -and $script:Ui.TweakRestoreRadio.Checked) { 'Restore' } else { 'Apply' }
        $animations = $script:Ui.ContainsKey('TweakAnimationsBox') -and $script:Ui.TweakAnimationsBox.Checked
        $transparency = $script:Ui.ContainsKey('TweakTransparencyBox') -and $script:Ui.TweakTransparencyBox.Checked
        $recentFiles = $script:Ui.ContainsKey('TweakRecentFilesBox') -and $script:Ui.TweakRecentFilesBox.Checked
        $telemetryAds = $script:Ui.ContainsKey('TweakTelemetryAdsBox') -and $script:Ui.TweakTelemetryAdsBox.Checked
        $classicMenu = $script:Ui.ContainsKey('TweakClassicMenuBox') -and $script:Ui.TweakClassicMenuBox.Checked
        $devExplorer = $script:Ui.ContainsKey('TweakDevExplorerBox') -and $script:Ui.TweakDevExplorerBox.Checked
        $restartExplorer = $script:Ui.ContainsKey('TweakRestartExplorerBox') -and $script:Ui.TweakRestartExplorerBox.Checked
        $hasSelection = $animations -or $transparency -or $recentFiles -or $telemetryAds -or $classicMenu -or $devExplorer -or $restartExplorer
        $plan = New-GuiTweakPlan -ScriptPath $target `
            -Action $action `
            -DisableAnimations:$animations `
            -DisableTransparency:$transparency `
            -DisableRecentFiles:$recentFiles `
            -DisableTelemetryAds:$telemetryAds `
            -ClassicContextMenu:$classicMenu `
            -DevExplorer:$devExplorer `
            -RestartExplorer:$restartExplorer
        $exists = Test-Path -LiteralPath $target
        $script:Ui.PreviewBox.Text = if (-not $exists) { "(missing) $target" } elseif (-not $hasSelection) { 'Select Animations (1) and/or one or more Privacy & Explorer items (2) to preview changes.' } else { $plan.CommandLine }
        $script:Ui.PreviewBox.ForeColor = if ($exists) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::Red }
        $canRun = $exists -and $hasSelection -and (-not $script:Running)
        $script:Ui.RunButton.Enabled = $canRun
        if ($script:Ui.ContainsKey('PreviewTweakButton')) {
            $script:Ui.PreviewTweakButton.Enabled = $canRun
        }
        $script:Preview = if ($exists -and $hasSelection) { $plan } else { $null }
        return
    }
    if ($isUninstall) {
        $selectedIds = @(if ($script:Ui.ContainsKey('UninstallSelectedApps')) { $script:Ui.UninstallSelectedApps.ToArray() })
        $totalUninstall = if ($script:Ui.ContainsKey('UninstallCatalog')) { @($script:Ui.UninstallCatalog).Count } else { 0 }
        if ($script:Ui.ContainsKey('UninstallSelectionLabel')) {
            $script:Ui.UninstallSelectionLabel.Text = "$($selectedIds.Count) / $totalUninstall apps selected"
        }
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'uninstall-app.ps1'
        $cleanLeftovers = $script:Ui.ContainsKey('UninstallCleanLeftoversBox') -and $script:Ui.UninstallCleanLeftoversBox.Checked
        $createRestore = $script:Ui.ContainsKey('UninstallRestorePointBox') -and $script:Ui.UninstallRestorePointBox.Checked
        $plan = New-GuiUninstallPlan -ScriptPath $target `
            -Apps $selectedIds `
            -CleanLeftovers:$cleanLeftovers `
            -CreateRestorePoint:$createRestore `
            -DryRun $true
        $exists = Test-Path -LiteralPath $target
        $hasSelection = ($selectedIds.Count -gt 0)
        $script:Ui.PreviewBox.Text = if (-not $exists) { "(missing) $target" } elseif (-not $hasSelection) { 'Click "Scan PC" and select one or more installed apps to preview removal.' } else { $plan.CommandLine }
        $script:Ui.PreviewBox.ForeColor = if ($exists) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::Red }
        $canRun = $exists -and $hasSelection -and (-not $script:Running)
        $script:Ui.RunButton.Enabled = $canRun
        if ($script:Ui.ContainsKey('ApplyUninstallButton')) {
            $script:Ui.ApplyUninstallButton.Enabled = $canRun
        }
        $script:Preview = if ($exists -and $hasSelection) { $plan } else { $null }
        return
    }
    if ($isDoctor) {
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'doctor.ps1'
        $updateScoop = $script:Ui.ContainsKey('DoctorUpdateScoopBox') -and $script:Ui.DoctorUpdateScoopBox.Checked
        $cleanupScoop = $script:Ui.ContainsKey('DoctorCleanupScoopBox') -and $script:Ui.DoctorCleanupScoopBox.Checked
        $updateWinget = $script:Ui.ContainsKey('DoctorUpdateWingetBox') -and $script:Ui.DoctorUpdateWingetBox.Checked
        $reinstallEdge = $script:Ui.ContainsKey('DoctorReinstallEdgeBox') -and $script:Ui.DoctorReinstallEdgeBox.Checked
        $plan = New-GuiDoctorPlan -ScriptPath $target `
            -UpdateScoop:$updateScoop `
            -CleanupScoop:$cleanupScoop `
            -UpdateWinget:$updateWinget `
            -ReinstallEdge:$reinstallEdge
        $exists = Test-Path -LiteralPath $target
        $script:Ui.PreviewBox.Text = if ($exists) { $plan.CommandLine } else { "(missing) $target" }
        $script:Ui.PreviewBox.ForeColor = if ($exists) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::Red }
        $script:Ui.RunButton.Enabled = $exists -and (-not $script:Running)
        $script:Preview = if ($exists) { $plan } else { $null }
        return
    }
    if ($isBackup) {
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'backup.ps1'
        $includeVSCode = $script:Ui.ContainsKey('BackupVSCodeBox') -and $script:Ui.BackupVSCodeBox.Checked
        $includeGit = $script:Ui.ContainsKey('BackupGitBox') -and $script:Ui.BackupGitBox.Checked
        $plan = New-GuiBackupPlan -ScriptPath $target `
            -Destination $script:Ui.BackupDestinationBox.Text `
            -Mirror:$script:Ui.BackupMirrorBox.Checked `
            -IncludeNeovim:$script:Ui.BackupNeovimBox.Checked `
            -IncludeWindowsTerminal:$script:Ui.BackupTerminalBox.Checked `
            -IncludeVSCode:$includeVSCode `
            -IncludeGit:$includeGit
        $exists = Test-Path -LiteralPath $target
        $script:Ui.PreviewBox.Text = if ($exists) { $plan.CommandLine } else { "(missing) $target" }
        $script:Ui.PreviewBox.ForeColor = if ($exists) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::Red }
        $script:Ui.RunButton.Enabled = $exists -and (-not $script:Running)
        if ($script:Ui.ContainsKey('PreviewBackupButton')) {
            $script:Ui.PreviewBackupButton.Enabled = $exists -and (-not $script:Running)
        }
        $script:Preview = if ($exists) { $plan } else { $null }
        return
    }
    if ($isDebloat) {
        $options = @{}
        foreach ($key in $script:Ui.DebloatOptions.Keys) { $options[$key] = $script:Ui.DebloatOptions[$key].Checked }
        $totalDebloat = if ($script:Ui.ContainsKey('DebloatCatalog')) { $script:Ui.DebloatCatalog.Count } else { $script:Ui.DebloatAppsList.Items.Count }
        $script:Ui.DebloatSelectionLabel.Text = "$($script:Ui.DebloatSelectedApps.Count) / $totalDebloat apps selected"
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'debloat-app.ps1'
        $plan = New-GuiDebloatPlan -ScriptPath $target -Options $options -DryRun $true -SelectedApps $script:Ui.DebloatSelectedApps.ToArray()
        $exists = Test-Path -LiteralPath $target
        $script:Ui.PreviewBox.Text = if ($exists) { $plan.CommandLine } else { "(missing) $target" }
        $script:Ui.PreviewBox.ForeColor = if ($exists) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::Red }
        $script:Ui.RunButton.Enabled = $exists -and (-not $script:Running)
        $script:Ui.ApplyDebloatButton.Enabled = $exists -and (-not $script:Running)
        $script:Preview = if ($exists) { $plan } else { $null }
        return
    }
    $key = Get-GuiSelectedPreset
    $apps = @()
    if (Test-GuiAppsRelevant) {
        $selectedApps = @()
        if ($script:Ui.ContainsKey('InstallSelectedApps')) {
            $selectedApps = @($script:Ui.InstallSelectedApps.ToArray())
        }
        $manualApps = ConvertTo-GuiAppList -Values @($script:Ui.AppsBox.Text)
        $apps = @($selectedApps + $manualApps | Select-Object -Unique)
        if ($script:Ui.ContainsKey('InstallSelectionLabel')) {
            $totalInstall = if ($script:Ui.ContainsKey('InstallCatalog')) { $script:Ui.InstallCatalog.Count } else { $script:Ui.InstallAppsList.Items.Count }
            $script:Ui.InstallSelectionLabel.Text = "$($selectedApps.Count) / $totalInstall apps selected"
        }
    }

    if (-not (Test-Path -LiteralPath $script:InstallScript)) {
        $script:Ui.PreviewBox.Text = "(missing) $($script:InstallScript) - install.ps1 was not found, Run is disabled."
        $script:Ui.PreviewBox.ForeColor = [System.Drawing.Color]::Red
        $script:Ui.RunButton.Enabled = $false
        $script:Ui.AdminBanner.Visible = $true
        $script:Ui.AdminBanner.Text = "install.ps1 is missing at $($script:InstallScript)."
        if ($script:Ui.ContainsKey('AdminStrip')) {
            $script:Ui.AdminStrip.Visible = $true
        }
        $script:Preview = $null
        return
    }

    if ($script:Ui.ContainsKey('RestoreConfigBox') -and $script:Ui.RestoreConfigBox) {
        $restoreConfig = [bool]$script:Ui.RestoreConfigBox.Checked
        $symlinkConfig = $restoreConfig -and [bool]$script:Ui.SymlinkConfigBox.Checked
        $script:Ui.SymlinkConfigBox.Enabled = (-not $script:Running) -and $restoreConfig
        $flags = @{
            SkipScoop     = -not [bool]$script:Ui.InstallScoopBox.Checked
            SkipApps      = ($apps.Count -eq 0)
            SkipConfig    = -not $restoreConfig
            SymlinkConfig = $symlinkConfig
        }
        $key = 'Custom'
    }
    elseif ($key -eq 'Custom') {
        $flags = @{
            SkipScoop     = [bool]$script:Ui.SkipScoopBox.Checked
            SkipApps      = [bool]$script:Ui.SkipAppsBox.Checked
            SkipConfig    = [bool]$script:Ui.SkipConfigBox.Checked
            SymlinkConfig = [bool]$script:Ui.SymlinkConfigBox.Checked
        }
    }
    else {
        $flags = Get-GuiPresetFlags -Preset $key
    }

    if (-not $flags.SkipApps -and $apps.Count -eq 0) { $flags.SkipApps = $true }

    $plan = New-GuiPlan -Preset $key -Apps $apps `
        -SkipScoop $flags.SkipScoop `
        -SkipApps $flags.SkipApps `
        -SkipConfig $flags.SkipConfig `
        -SymlinkConfig $flags.SymlinkConfig

    if ($script:Ui.ContainsKey('PlanSummaryLabel')) {
        $steps = [System.Collections.Generic.List[string]]::new()
        if (-not $flags.SkipScoop) {
            $scoopInstalled = (Get-Command Test-GuiScoopInstalled -ErrorAction SilentlyContinue) -and (Test-GuiScoopInstalled)
            $scoopStep = if ($scoopInstalled) { 'Verify Scoop' } else { 'Install Scoop (if missing)' }
            $steps.Add($scoopStep)
        }
        if (-not $flags.SkipApps) {
            $appText = if ($apps.Count) { "Install $($apps.Count) selected app(s)" } else { 'Install default apps' }
            $steps.Add($appText)
        }
        if (-not $flags.SkipConfig) {
            $configText = if ($flags.SymlinkConfig) { 'Link PowerShell config' } else { 'Copy PowerShell config' }
            $steps.Add($configText)
        }
        $summary = if ($steps.Count) { $steps -join '  |  ' } else { 'Scoop, apps and config are skipped.' }
        $script:Ui.PlanSummaryLabel.Text = "$summary`r`n`r`nWindows environment setup runs automatically. Review the command below before starting."
    }
    $script:Ui.PreviewBox.Text = $plan.CommandLine
    $script:Ui.PreviewBox.ForeColor = [System.Drawing.Color]::Black
    $script:Ui.RunButton.Enabled = -not $script:Running
    $script:Ui.AppsBox.Enabled = (-not $script:Running) -and (Test-GuiAppsRelevant)
    if ($script:Ui.ContainsKey('InstallAppsList')) {
        $canChooseApps = (-not $script:Running) -and (Test-GuiAppsRelevant)
        foreach ($name in @('InstallAppsList', 'SelectInstallAppsButton', 'ClearInstallAppsButton', 'InstallSearchBox', 'ProfileBox')) {
            if ($script:Ui.ContainsKey($name)) { $script:Ui[$name].Enabled = $canChooseApps }
        }
    }
    if (Get-Command Update-GuiScoopStatus -ErrorAction SilentlyContinue) {
        Update-GuiScoopStatus
    }
    $script:Preview = $plan
}

function Set-GuiStatus {
    param([string] $Text, [System.Drawing.Color] $Color)

    $script:Ui.StatusLabel.Text = $Text
    if ($Color) { $script:Ui.StatusLabel.ForeColor = $Color }
}

# --- log rendering ---------------------------------------------------------

function Add-GuiLogLine {
    param([string] $Line)

    if (-not $script:Ui.ContainsKey('LogBox')) { return }
    $box = $script:Ui['LogBox']
    if (-not $box) { return }

    $level = Get-GuiLogLevel -Line $Line
    $color = switch ($level) {
        'ok' { [System.Drawing.Color]::FromArgb(74, 222, 128) }
        'warn' { [System.Drawing.Color]::FromArgb(251, 191, 36) }
        'fail' { [System.Drawing.Color]::FromArgb(248, 113, 113) }
        'step' { [System.Drawing.Color]::FromArgb(56, 189, 248) }
        default { $box.ForeColor }
    }

    $box.SelectionStart = $box.TextLength
    $box.SelectionLength = 0
    $box.SelectionColor = $color
    $box.AppendText($Line + [Environment]::NewLine)
    $box.SelectionColor = $box.ForeColor
    if ($box.IsHandleCreated) { $box.ScrollToCaret() }
}

# Child-process execution and log-draining helpers live in scripts\gui-runner.ps1.

# --- window actions --------------------------------------------------------
# Kept as functions, not inline scriptblocks, so the headless tests can extract
# them from the AST and drive the real logic with a disposable stub instead of
# opening a window.

function Invoke-GuiRunClick {
    param(
        [switch] $ApplyDebloat,
        [switch] $InstallScoopOnly,
        [switch] $PreviewBackup,
        [switch] $ApplyUninstall,
        [switch] $PreviewTweak,
        [switch] $PreviewBrowser
    )
    if ($script:Running) { return }
    Update-GuiPreview

    if ($InstallScoopOnly) {
        if ((Get-Command Test-GuiScoopInstalled -ErrorAction SilentlyContinue) -and (Test-GuiScoopInstalled)) {
            if (Get-Command Update-GuiScoopStatus -ErrorAction SilentlyContinue) { Update-GuiScoopStatus }
            [void](Show-GuiPrompt -Text 'Scoop is already installed on this machine.' -Title 'Install Scoop' -Buttons 'OK' -Icon 'Information')
            return
        }
        if (-not (Test-Path -LiteralPath $script:InstallScript)) {
            [void](Show-GuiPrompt -Text "install.ps1 is missing at $($script:InstallScript)." -Title 'Install Scoop' -Buttons 'OK' -Icon 'Error')
            return
        }
        $plan = New-GuiPlan -Preset 'Custom' -Apps @() `
            -SkipScoop $false `
            -SkipApps $true `
            -SkipConfig $true `
            -SymlinkConfig $false
        $isDebloat = $false
        $isBackup = $false
        $isDoctor = $false
        $isUninstall = $false
        $isTweaks = $false
        $isBrowser = $false
        $isRemoveEdge = $false
        $targetScript = $script:InstallScript
        $title = 'Install Scoop'
        $promptText = "Scoop is not installed yet. Install Scoop now?`r`n`r`n$($plan.CommandLine)"
    }
    else {
        $plan = $script:Preview
        if (-not $plan) { return }

        $isDebloat = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'Debloat'
        $isBackup = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'Backup'
        $isDoctor = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'Doctor'
        $isUninstall = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'Uninstall'
        $isTweaks = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'Tweaks'
        $isBrowser = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'BrowserDebloat'
        $isRemoveEdge = $plan.ContainsKey('Kind') -and $plan.Kind -eq 'RemoveEdge'
        $targetScript = $script:InstallScript
        $title = 'Confirm install'
        $promptText = "Run this command?`r`n`r`n$($plan.CommandLine)"
        if ($isRemoveEdge) {
            $targetScript = $plan.ScriptPath
            if ($PreviewBrowser) {
                $plan = New-GuiRemoveEdgePlan -ScriptPath $targetScript `
                    -IncludeWebView2:$plan.IncludeWebView2 `
                    -KeepUserData:$plan.KeepUserData `
                    -SkipBlockReinstall:$plan.SkipBlockReinstall `
                    -WhatIf
                $title = 'Preview Microsoft Edge removal'
                $promptText = "Preview complete Microsoft Edge removal (-WhatIf) without modifying your system?`r`n`r`n$($plan.CommandLine)"
            }
            else {
                if (-not $script:IsAdmin) {
                    [void](Request-GuiElevation -Reason 'Completely uninstalling Microsoft Edge (stopping system services, running system-level setup.exe, removing provisioned Appx packages, and blocking EdgeUpdate reinstall) requires administrator rights.')
                    return
                }
                $wvNote = if ($plan.IncludeWebView2) { "`r`nWARNING: WebView2 Runtime will ALSO be removed, which may break apps that embed Edge (Teams, Office, Winget/GUI tools)." } else { "`r`nWebView2 Runtime will be preserved." }
                $dataNote = if ($plan.KeepUserData) { 'User data (bookmarks/profiles) will be kept.' } else { 'Local Edge user data will be deleted.' }
                $title = 'Confirm Microsoft Edge removal'
                $promptText = "Permanently uninstall Microsoft Edge from this PC? $dataNote$wvNote`r`n`r`nPreview removal first (-WhatIf) to inspect every step. This action cannot be undone easily.`r`n`r`n$($plan.CommandLine)"
            }
        }
        elseif ($isBrowser) {
            $targetScript = $plan.ScriptPath
            if ($PreviewBrowser) {
                $plan = New-GuiBrowserDebloatPlan -ScriptPath $targetScript `
                    -Action $plan.Action `
                    -EdgeAIAndSidebar:$plan.EdgeAIAndSidebar `
                    -EdgeShoppingAndRewards:$plan.EdgeShoppingAndRewards `
                    -EdgeNewTabAndNews:$plan.EdgeNewTabAndNews `
                    -EdgeTelemetryAndTracking:$plan.EdgeTelemetryAndTracking `
                    -EdgeBackgroundAndBloat:$plan.EdgeBackgroundAndBloat `
                    -ChromeAI:$plan.ChromeAI `
                    -ChromeAdsAndPrivacySandbox:$plan.ChromeAdsAndPrivacySandbox `
                    -ChromeTelemetryAndReporting:$plan.ChromeTelemetryAndReporting `
                    -ChromeBackgroundAndBloat:$plan.ChromeBackgroundAndBloat `
                    -EdgeDns:$plan.EdgeDns `
                    -ChromeDns:$plan.ChromeDns `
                    -DnsProvider $plan.DnsProvider `
                    -DnsCustomUrl $plan.DnsCustomUrl `
                    -DryRun
                $title = 'Preview browser debloat'
                $promptText = "Preview Microsoft Edge & Google Chrome policy changes without modifying the registry?`r`n`r`n$($plan.CommandLine)"
            }
            else {
                $actionDesc = if ($plan.Action -eq 'Restore') { 'Remove the selected Microsoft Edge & Google Chrome debloat policies to restore defaults?' } else { 'Apply the selected Microsoft Edge & Google Chrome debloat policies?' }
                $title = 'Debloat Browser'
                $promptText = "$actionDesc`r`n`r`nUses official per-user HKCU policies and is 100% reversible.`r`n`r`n$($plan.CommandLine)"
            }
        }
        elseif ($isTweaks) {
            $targetScript = $plan.ScriptPath
            if ($PreviewTweak) {
                $plan = New-GuiTweakPlan -ScriptPath $targetScript `
                    -Action $plan.Action `
                    -DisableAnimations:$plan.DisableAnimations `
                    -DisableTransparency:$plan.DisableTransparency `
                    -DisableRecentFiles:$plan.DisableRecentFiles `
                    -DisableTelemetryAds:$plan.DisableTelemetryAds `
                    -ClassicContextMenu:$plan.ClassicContextMenu `
                    -DevExplorer:$plan.DevExplorer `
                    -RestartExplorer:$plan.RestartExplorer `
                    -DryRun
                $title = 'Preview performance & privacy tweaks'
                $promptText = "Preview selected Windows animation, Explorer & privacy changes without modifying any settings?`r`n`r`n$($plan.CommandLine)"
            }
            else {
                $actionDesc = if ($plan.Action -in @('Restore', 'RestoreAnimations')) { 'Restore Windows defaults for the selected items?' } else { 'Apply the selected Windows performance & privacy tweaks?' }
                $title = 'Apply Windows tweaks'
                $promptText = "$actionDesc`r`n`r`nChanges are reversible at any time.`r`n`r`n$($plan.CommandLine)"
            }
        }
        elseif ($isBackup) {
            $targetScript = $plan.ScriptPath
            if ($PreviewBackup) {
                $includeVSCode = $script:Ui.ContainsKey('BackupVSCodeBox') -and $script:Ui.BackupVSCodeBox.Checked
                $includeGit = $script:Ui.ContainsKey('BackupGitBox') -and $script:Ui.BackupGitBox.Checked
                $plan = New-GuiBackupPlan -ScriptPath $targetScript `
                    -Destination $script:Ui.BackupDestinationBox.Text `
                    -Mirror:$script:Ui.BackupMirrorBox.Checked `
                    -IncludeNeovim:$script:Ui.BackupNeovimBox.Checked `
                    -IncludeWindowsTerminal:$script:Ui.BackupTerminalBox.Checked `
                    -IncludeVSCode:$includeVSCode `
                    -IncludeGit:$includeGit `
                    -DryRun
                $title = 'Preview backup'
                $promptText = "Preview configuration changes without modifying any files?`r`n`r`n$($plan.CommandLine)"
            }
            else {
                $title = 'Confirm backup'
                $promptText = "Snapshot selected configuration files?`r`n`r`n$($plan.CommandLine)"
            }
        }
        elseif ($isDoctor) {
            $targetScript = $plan.ScriptPath
            if ((-not $script:IsAdmin) -and $plan.ReinstallEdge) {
                [void](Request-GuiElevation -Reason 'Reinstalling or repairing Microsoft Edge (and clearing any EdgeUpdate block policies or folder locks) requires administrator rights.')
                return
            }
            $title = 'Run doctor'
            $promptText = "Run Windots Doctor & Maintenance?`r`n`r`n$($plan.CommandLine)"
        }
        elseif ($isUninstall) {
            $targetScript = $plan.ScriptPath
            if ($ApplyUninstall) {
                if ((-not $script:IsAdmin) -and $plan.CreateRestorePoint) {
                    [void](Request-GuiElevation -Reason 'Creating a System Restore point requires administrator rights.')
                    return
                }
                if (-not $script:IsAdmin -and $script:Ui.ContainsKey('UninstallCatalog')) {
                    $machineSelected = @($script:Ui.UninstallCatalog | Where-Object { $_.Scope -eq 'Machine' -and $plan.Apps -contains $_.Id })
                    if ($machineSelected.Count -gt 0) {
                        $names = ($machineSelected | ForEach-Object { $_.Name }) -join ', '
                        [void](Request-GuiElevation -Reason "The following machine-wide (HKLM) app(s) require administrator rights to uninstall:`r`n$names")
                        return
                    }
                }
                $plan = New-GuiUninstallPlan -ScriptPath $targetScript `
                    -Apps $plan.Apps `
                    -CleanLeftovers:$plan.CleanLeftovers `
                    -CreateRestorePoint:$plan.CreateRestorePoint `
                    -DryRun $false
                $leftoverNote = if ($plan.CleanLeftovers) { 'Leftover files & app data will also be purged.' } else { 'Leftover files will not be deleted.' }
                $title = 'Confirm clean uninstall'
                $promptText = "Permanently uninstall $($plan.Apps.Count) selected app(s)? $leftoverNote`r`n`r`nPreview uninstall first to inspect commands and leftover folders. This action cannot be undone.`r`n`r`n$($plan.CommandLine)"
            }
            else {
                $title = 'Preview uninstall'
                $promptText = "Preview uninstall commands and leftover directories for $($plan.Apps.Count) selected app(s). Nothing will be changed.`r`n`r`n$($plan.CommandLine)"
            }
        }
        elseif ($isDebloat) {
            $targetScript = $plan.ScriptPath
            if ($ApplyDebloat) {
                $options = @{}
                foreach ($key in $script:Ui.DebloatOptions.Keys) { $options[$key] = $script:Ui.DebloatOptions[$key].Checked }
                if ((-not $script:IsAdmin) -and ($options.RemoveOneDrive -or $options.CreateRestorePoint)) {
                    [void](Request-GuiElevation -Reason 'OneDrive removal and restore-point creation require administrator rights.')
                    return
                }
                $plan = New-GuiDebloatPlan -ScriptPath $targetScript -Options $options -DryRun $false -SelectedApps $script:Ui.DebloatSelectedApps.ToArray()
                # Initialize before the StrictMode-sensitive conditional assignment.
                $scope = ''
                $scope = if ($script:IsAdmin) { 'all accounts and future accounts (when supported)' } else { 'the current user' }
                $title = 'Apply cleanup'
                $promptText = "Remove the selected apps for $($scope)? Registry policies affect the current user. $($script:Ui.DebloatSelectedApps.Count) app(s) selected from the checklist; optional groups/policies apply separately.`r`n`r`nPreview cleanup first to inspect the list. Stopping cannot undo changes. A restore point is best-effort; review the log for warnings.`r`n`r`n$($plan.CommandLine)"
            }
            else {
                $title = 'Preview cleanup'
                $promptText = "Inspect installed apps and show proposed changes. No apps or settings will be changed.`r`n`r`n$($plan.CommandLine)"
            }
        }
    }
    $promptIcon = if ($isRemoveEdge -and (-not $PreviewBrowser)) { 'Warning' } else { 'Question' }
    $answer = Show-GuiPrompt -Text $promptText -Title $title -Buttons 'YesNo' -Icon $promptIcon
    if ($answer -ne 'Yes') { return }

    if ((-not $isDebloat) -and (-not $isBackup) -and (-not $isDoctor) -and (-not $isUninstall) -and (-not $isTweaks) -and (-not $isBrowser) -and (-not $isRemoveEdge) -and $script:IsAdmin -and (-not $plan.SkipScoop)) {
        $elevated = Show-GuiPrompt -Text "This plan still installs Scoop, and install.ps1 refuses to do that from an elevated window.`r`n`r`nShow how to open a normal terminal?`r`n`r`nChoose No to stay here and tick 'Skip Scoop' (the config and app steps run fine elevated)." -Title 'Scoop needs a normal window' -Buttons 'YesNo' -Icon 'Warning'
        if ($elevated -eq 'Yes') {
            Start-GuiRelaunch
            return
        }
        Add-GuiLogLine -Line '[warn] Run blocked: the Scoop step needs a normal window. Tick "Skip Scoop" or use "Open normal terminal: help".'
        Set-GuiStatus -Text 'Blocked: Scoop needs a normal window' -Color ([System.Drawing.Color]::DarkOrange)
        return
    }

    $script:Preview = $plan
    $script:Ui.PreviewBox.Text = $plan.CommandLine
    $script:Ui.LogBox.Clear()
    Add-GuiLogLine -Line "# $($plan.CommandLine)"
    if ($script:IsAdmin -and (-not $isDebloat) -and (-not $isBackup) -and (-not $isDoctor) -and (-not $isUninstall) -and (-not $isTweaks) -and (-not $isBrowser) -and (-not $isRemoveEdge)) {
        Add-GuiLogLine -Line '[warn] elevated window: fine for the config/app steps, install.ps1 only refuses Scoop.'
    }

    $child = $null
    try {
        $child = Start-GuiChild -ScriptPath $targetScript -ArgumentText $plan.Arguments
    }
    catch {
        $message = "Could not start $(Split-Path $targetScript -Leaf): $($_.Exception.Message)"
        Add-GuiLogLine -Line "[fail] $message"
        Set-GuiStatus -Text 'Failed to start' -Color ([System.Drawing.Color]::Red)
        $script:Run = $null
        $script:Aborted = $false
        $script:Cancelling = $false
        $script:ClosePending = $false
        Set-GuiBusyState -Busy $false
        Update-GuiPreview
        [void](Show-GuiPrompt -Text $message -Title 'windots' -Buttons 'OK' -Icon 'Error')
        return
    }

    $script:Aborted = $false
    $script:Cancelling = $false
    # A close that was queued for the previous run must never shut this one down.
    $script:ClosePending = $false
    $script:Run = @{
        Kind        = if ($isDebloat) { 'Debloat' } elseif ($isBackup) { 'Backup' } elseif ($isDoctor) { 'Doctor' } elseif ($isUninstall) { 'Uninstall' } elseif ($isTweaks) { 'Tweaks' } elseif ($isRemoveEdge) { 'RemoveEdge' } elseif ($isBrowser) { 'BrowserDebloat' } else { 'Install' }
        DryRun      = if ($isDebloat -or $isBackup -or $isUninstall -or $isTweaks -or $isBrowser) { [bool]$plan.DryRun } elseif ($isRemoveEdge) { [bool]$plan.WhatIf } else { $false }
        Child       = $child
        StartTime   = Get-Date
        Exited      = $false
        ExitCode    = 0
        DrainTicks  = 0
        DrainWarned = $false
    }
    Set-GuiBusyState -Busy $true
    Set-GuiStatus -Text 'Running... 00:00' -Color ([System.Drawing.Color]::Blue)
    Add-GuiLogLine -Line "[step] child pid $($child.Process.Id), log: $($child.OutFile)"
    $script:Timer.Start()
}

function Invoke-GuiCancelRequest {
    if (-not $script:Running) { return }
    # Capture run identity before the modal prompt in case it finishes while open.
    $run = $script:Run
    if (-not $run) { return }

    $exited = $true
    try { $exited = $run['Child'].Process.HasExited } catch { $exited = $true }
    if ($exited) {
        if (Test-GuiChildDrained -Child $run['Child']) {
            Set-GuiStatus -Text 'Finishing...' -Color ([System.Drawing.Color]::DarkOrange)
            return
        }
        [void](Request-GuiLogDrainAbort -Run $run -Reason 'The task process has already finished; only the log tail is outstanding.')
        return
    }

    $answer = Show-GuiPrompt -Text 'Stop the running task? The child process tree will be killed. Changes already made are not undone.' -Title 'Stop task' -Buttons 'YesNo' -Icon 'Warning'
    if ($answer -ne 'Yes') { return }

    if (-not [object]::ReferenceEquals($script:Run, $run)) { return }

    $exited = $true
    try { $exited = $run['Child'].Process.HasExited } catch { $exited = $true }
    if ($exited) {
        if (-not (Test-GuiChildDrained -Child $run['Child'])) {
            [void](Request-GuiLogDrainAbort -Run $run -Reason 'The task process finished while the question was open; only the log tail is outstanding.')
            return
        }
        Set-GuiStatus -Text 'Finishing...' -Color ([System.Drawing.Color]::DarkOrange)
        return
    }

    $kill = Stop-GuiChild -Child $run['Child']
    if ($kill.Ok) {
        $script:Aborted = $true
        $script:Cancelling = $true
        Add-GuiLogLine -Line '[warn] cancel requested, child process tree killed'
        Set-GuiStatus -Text 'Cancelling...' -Color ([System.Drawing.Color]::DarkOrange)
    }
    else {
        Add-GuiLogLine -Line "[fail] could not kill the child process tree: $($kill.Message)"
        Set-GuiStatus -Text 'Stop failed, the task is still running' -Color ([System.Drawing.Color]::Red)
    }
}

function Invoke-GuiFormClosing {
    param($EventArgs)

    if (-not $script:Running) {
        $script:ClosePending = $false
        return
    }

    $run = $script:Run

    if ($script:ClosePending) {
        $EventArgs.Cancel = $true
        return
    }

    if (-not $run) {
        $script:Running = $false
        $EventArgs.Cancel = $false
        return
    }

    $answer = Show-GuiPrompt -Text 'Stop the running task and close? Changes already made are not undone.' -Title 'windots' -Buttons 'YesNo' -Icon 'Warning'
    if ($answer -ne 'Yes') {
        $EventArgs.Cancel = $true
        return
    }

    $EventArgs.Cancel = $true

    if (-not [object]::ReferenceEquals($script:Run, $run)) {
        if (-not $script:Run) {
            $script:ClosePending = $false
            $script:Running = $false
            $EventArgs.Cancel = $false
            return
        }
        $script:ClosePending = $false
        return
    }

    $child = $run['Child']
    $exited = $true
    try { $exited = $child.Process.HasExited } catch { $exited = $true }

    if ($exited) {
        if (Test-GuiChildDrained -Child $child) {
            $script:ClosePending = $true
            return
        }
        if (Request-GuiLogDrainAbort -Run $run -Reason 'Closing while the log tail is still outstanding.') {
            $script:ClosePending = $true
        }
        return
    }

    $kill = Stop-GuiChild -Child $child
    if ($kill.Ok) {
        $script:Aborted = $true
        $script:Cancelling = $true
        Add-GuiLogLine -Line '[warn] window closing: child process tree killed, draining the log tail'
        $script:ClosePending = $true
        return
    }

    Add-GuiLogLine -Line "[fail] could not kill the child process tree: $($kill.Message)"
    $script:Run = $null
    $script:Running = $false
    $script:ClosePending = $false
    $EventArgs.Cancel = $false
}

# --- form ------------------------------------------------------------------

function New-WindotsForm {
    param(
        [ValidateRange(0, 6)]
        [int] $InitialTab = 0
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $form = [System.Windows.Forms.Form]::new()
    $form.Name = 'WindotsGuiForm'
    $form.Text = 'Windots - Windows Setup & Debloat'
    $form.StartPosition = 'CenterScreen'
    $form.Font = [System.Drawing.Font]::new('Segoe UI', 9.25)
    $form.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $form.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $form.ClientSize = [System.Drawing.Size]::new(1060, 860)
    $form.MinimumSize = [System.Drawing.Size]::new(900, 700)

    # Root vertical layout: pinned header, optional admin strip, scrollable body, pinned status bar
    $root = [System.Windows.Forms.TableLayoutPanel]::new()
    $root.Name = 'RootLayout'
    $root.Dock = 'Fill'
    $root.ColumnCount = 1
    $root.RowCount = 4
    $root.Padding = [System.Windows.Forms.Padding]::new(0)
    $root.Margin = [System.Windows.Forms.Padding]::new(0)
    [void]$root.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 56))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    $form.Controls.Add($root)

    # Scrollable middle container so tabs, command preview, and live output never collapse or clip
    $bodyScroll = [System.Windows.Forms.Panel]::new()
    $bodyScroll.Name = 'BodyScrollPanel'
    $bodyScroll.Dock = 'Fill'
    $bodyScroll.AutoScroll = $true
    $bodyScroll.Padding = [System.Windows.Forms.Padding]::new(0)
    $bodyScroll.Margin = [System.Windows.Forms.Padding]::new(0)
    $root.Controls.Add($bodyScroll, 0, 2)

    $bodyLayout = [System.Windows.Forms.TableLayoutPanel]::new()
    $bodyLayout.Name = 'BodyLayout'
    $bodyLayout.Location = [System.Drawing.Point]::new(0, 0)
    $bodyLayout.Anchor = [System.Windows.Forms.AnchorStyles]'Top, Left, Right'
    $bodyLayout.ColumnCount = 1
    $bodyLayout.RowCount = 3
    $bodyLayout.Padding = [System.Windows.Forms.Padding]::new(0)
    $bodyLayout.Margin = [System.Windows.Forms.Padding]::new(0)
    [void]$bodyLayout.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$bodyLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 54))
    [void]$bodyLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$bodyLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 46))
    $bodyScroll.Controls.Add($bodyLayout)

    # --- 1. Header bar -----------------------------------------------------
    $headerBar = [System.Windows.Forms.TableLayoutPanel]::new()
    $headerBar.Name = 'HeaderBar'
    $headerBar.Dock = 'Fill'
    $headerBar.BackColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $headerBar.Padding = [System.Windows.Forms.Padding]::new(16, 8, 16, 8)
    $headerBar.Margin = [System.Windows.Forms.Padding]::new(0)
    $headerBar.ColumnCount = 3
    $headerBar.RowCount = 1
    [void]$headerBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$headerBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$headerBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$headerBar.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $root.Controls.Add($headerBar, 0, 0)

    $brandFlow = [System.Windows.Forms.FlowLayoutPanel]::new()
    $brandFlow.AutoSize = $true
    $brandFlow.FlowDirection = 'LeftToRight'
    $brandFlow.WrapContents = $false
    $brandFlow.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $brandFlow.BackColor = [System.Drawing.Color]::Transparent
    $headerBar.Controls.Add($brandFlow, 0, 0)

    $titleLabel = [System.Windows.Forms.Label]::new()
    $titleLabel.Name = 'HeaderTitleLabel'
    $titleLabel.Text = 'Windots'
    $titleLabel.Font = [System.Drawing.Font]::new('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    $titleLabel.ForeColor = [System.Drawing.Color]::White
    $titleLabel.AutoSize = $true
    $titleLabel.Margin = [System.Windows.Forms.Padding]::new(0, 2, 10, 0)
    $brandFlow.Controls.Add($titleLabel)

    $subtitleLabel = [System.Windows.Forms.Label]::new()
    $subtitleLabel.Name = 'HeaderSubtitleLabel'
    $subtitleLabel.UseMnemonic = $false
    $subtitleLabel.Text = 'Windows Setup & Cleanup'
    $subtitleLabel.Font = [System.Drawing.Font]::new('Segoe UI', 9.25)
    $subtitleLabel.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
    $subtitleLabel.AutoSize = $true
    $subtitleLabel.Margin = [System.Windows.Forms.Padding]::new(0, 8, 0, 0)
    $brandFlow.Controls.Add($subtitleLabel)

    $infoLabel = [System.Windows.Forms.Label]::new()
    $infoLabel.Name = 'InfoLabel'
    $infoLabel.Dock = 'Fill'
    $infoLabel.TextAlign = 'MiddleRight'
    $infoLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $adminText = 'no'
    if ($script:IsAdmin) { $adminText = 'yes' }
    $infoLabel.Text = "pwsh $($PSVersionTable.PSVersion)  |  repo: $($script:RepoRoot)  |  admin: $adminText"
    $infoLabel.ForeColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
    $headerBar.Controls.Add($infoLabel, 1, 0)

    $elevateButton = [System.Windows.Forms.Button]::new()
    $elevateButton.Name = 'ElevateButton'
    $elevateButton.Text = 'Restart as Admin'
    $elevateButton.Size = [System.Drawing.Size]::new(124, 26)
    $elevateButton.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $elevateButton.Margin = [System.Windows.Forms.Padding]::new(12, 0, 0, 0)
    $elevateButton.Visible = -not $script:IsAdmin
    $elevateButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $elevateButton.Cursor = [System.Windows.Forms.Cursors]::Hand
    $elevateButton.UseVisualStyleBackColor = $false
    $elevateButton.BackColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $elevateButton.ForeColor = [System.Drawing.Color]::White
    $elevateButton.Font = [System.Drawing.Font]::new('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $elevateButton.FlatAppearance.BorderSize = 1
    $elevateButton.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $elevateButton.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $elevateButton.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
    $headerBar.Controls.Add($elevateButton, 2, 0)

    # --- 2. Optional elevated-session strip --------------------------------
    $adminStrip = [System.Windows.Forms.TableLayoutPanel]::new()
    $adminStrip.Name = 'AdminStrip'
    $adminStrip.Dock = 'Top'
    $adminStrip.AutoSize = $true
    $adminStrip.BackColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
    $adminStrip.Padding = [System.Windows.Forms.Padding]::new(16, 6, 16, 6)
    $adminStrip.Margin = [System.Windows.Forms.Padding]::new(0)
    $adminStrip.ColumnCount = 2
    $adminStrip.RowCount = 1
    $adminStrip.Visible = $script:IsAdmin
    [void]$adminStrip.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$adminStrip.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$adminStrip.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    $root.Controls.Add($adminStrip, 0, 1)

    $adminBanner = [System.Windows.Forms.Label]::new()
    $adminBanner.Name = 'AdminBanner'
    $adminBanner.Dock = 'Fill'
    $adminBanner.TextAlign = 'MiddleLeft'
    $adminBanner.ForeColor = [System.Drawing.Color]::White
    $adminBanner.Font = [System.Drawing.Font]::new('Segoe UI', 9)
    $adminBanner.Text = 'Elevated session: Scoop requires a normal terminal; config/app steps still run fine.'
    $adminBanner.Visible = $script:IsAdmin
    $adminStrip.Controls.Add($adminBanner, 0, 0)

    $relaunchButton = [System.Windows.Forms.Button]::new()
    $relaunchButton.Name = 'RelaunchButton'
    $relaunchButton.Size = [System.Drawing.Size]::new(210, 26)
    $relaunchButton.Text = 'Open normal terminal: help'
    $relaunchButton.Visible = $script:IsAdmin
    $relaunchButton.Margin = [System.Windows.Forms.Padding]::new(12, 0, 0, 0)
    Set-GuiButtonStyle -Button $relaunchButton -Variant 'Banner'
    $adminStrip.Controls.Add($relaunchButton, 1, 0)

    # --- 3. Task tabs (Install & Debloat Windows) --------------------------
    $tabsHost = [System.Windows.Forms.Panel]::new()
    $tabsHost.Name = 'TabsHost'
    $tabsHost.Dock = 'Fill'
    $tabsHost.Padding = [System.Windows.Forms.Padding]::new(14, 10, 14, 4)
    $tabsHost.Margin = [System.Windows.Forms.Padding]::new(0)
    $bodyLayout.Controls.Add($tabsHost, 0, 0)

    $installGroup = [System.Windows.Forms.Panel]::new()
    $installGroup.Name = 'InstallGroup'
    $installGroup.Dock = 'Fill'
    $installGroup.BackColor = [System.Drawing.Color]::White
    $installGroup.Padding = [System.Windows.Forms.Padding]::new(14, 12, 14, 10)

    # Clean 2-column Install layout: Packages left (52%) | Options & Summary right (48%)
    $installBody = [System.Windows.Forms.TableLayoutPanel]::new()
    $installBody.Dock = 'Fill'
    $installBody.ColumnCount = 2
    $installBody.RowCount = 1
    [void]$installBody.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 52))
    [void]$installBody.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 48))
    [void]$installBody.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $installGroup.Controls.Add($installBody)

    # Install left column: packages checklist + search/profile + quick select
    $installLeft = [System.Windows.Forms.TableLayoutPanel]::new()
    $installLeft.Dock = 'Fill'
    $installLeft.ColumnCount = 1
    $installLeft.RowCount = 4
    $installLeft.Margin = [System.Windows.Forms.Padding]::new(0, 0, 14, 0)
    [void]$installLeft.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$installLeft.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$installLeft.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 32))
    [void]$installLeft.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$installLeft.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 40))
    $installBody.Controls.Add($installLeft, 0, 0)

    $installListHeader = [System.Windows.Forms.TableLayoutPanel]::new()
    $installListHeader.Dock = 'Fill'
    $installListHeader.AutoSize = $true
    $installListHeader.ColumnCount = 2
    $installListHeader.RowCount = 1
    $installListHeader.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    [void]$installListHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 55))
    [void]$installListHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 45))
    [void]$installListHeader.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    $installLeft.Controls.Add($installListHeader, 0, 0)

    $packagesTitle = [System.Windows.Forms.Label]::new()
    $packagesTitle.Name = 'InstallPackagesTitle'
    $packagesTitle.Text = 'Packages to install'
    $packagesTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $packagesTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $packagesTitle.AutoSize = $true
    $packagesTitle.Dock = 'Left'
    $installListHeader.Controls.Add($packagesTitle, 0, 0)

    $installSelectionLabel = [System.Windows.Forms.Label]::new()
    $installSelectionLabel.Name = 'InstallSelectionLabel'
    $installSelectionLabel.Dock = 'Fill'
    $installSelectionLabel.TextAlign = 'MiddleRight'
    $installSelectionLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $installSelectionLabel.ForeColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $script:Ui.InstallSelectionLabel = $installSelectionLabel
    $installListHeader.Controls.Add($installSelectionLabel, 1, 0)

    $installFilterRow = [System.Windows.Forms.TableLayoutPanel]::new()
    $installFilterRow.Dock = 'Fill'
    $installFilterRow.ColumnCount = 2
    $installFilterRow.RowCount = 1
    $installFilterRow.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    [void]$installFilterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$installFilterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Absolute, 132))
    [void]$installFilterRow.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $installLeft.Controls.Add($installFilterRow, 0, 1)

    $installSearchBox = [System.Windows.Forms.TextBox]::new()
    $installSearchBox.Name = 'InstallSearchBox'
    $installSearchBox.Dock = 'Fill'
    $installSearchBox.BorderStyle = 'FixedSingle'
    $installSearchBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $installSearchBox.PlaceholderText = 'Search packages...'
    $installSearchBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 8, 0)
    $installSearchBox.Add_TextChanged({ Update-GuiInstallAppList })
    $installFilterRow.Controls.Add($installSearchBox, 0, 0)

    $script:AppProfiles = Get-GuiAppProfile
    $profileBox = [System.Windows.Forms.ComboBox]::new()
    $profileBox.Name = 'ProfileBox'
    $profileBox.DropDownStyle = 'DropDownList'
    $profileBox.Dock = 'Fill'
    $profileBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $profileBox.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    [void]$profileBox.Items.Add('Select profile...')
    foreach ($profileName in $script:AppProfiles.Keys) { [void]$profileBox.Items.Add($profileName) }
    $profileBox.SelectedIndex = 0
    $installFilterRow.Controls.Add($profileBox, 1, 0)

    $installAppsList = [System.Windows.Forms.CheckedListBox]::new()
    $installAppsList.Name = 'InstallAppsList'
    $installAppsList.Dock = 'Fill'
    $installAppsList.IntegralHeight = $false
    $installAppsList.BorderStyle = 'FixedSingle'
    $installAppsList.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $installAppsList.CheckOnClick = $true
    $installAppsList.DisplayMember = 'DisplayText'
    $script:Ui.InstallSelectedApps = [System.Collections.Generic.List[string]]::new()
    $installCatalog = [System.Collections.Generic.List[pscustomobject]]::new()
    foreach ($entry in (Get-GuiInstallAppCatalog)) {
        $installed = Test-GuiAppInstalled -Spec $entry.Spec
        $item = [pscustomobject]@{
            Spec        = $entry.Spec
            Label       = $entry.Label
            Category    = $entry.Category
            IsDefault   = [bool]$entry.IsDefault
            Installed   = $installed
            DisplayText = if ($installed) { "$($entry.Label)  [Installed]" } else { $entry.Label }
        }
        $installCatalog.Add($item)
        [void]$installAppsList.Items.Add($item, $false)
    }
    $script:Ui.InstallCatalog = $installCatalog.ToArray()
    $script:Ui.InstallAppsList = $installAppsList
    $installAppsList.Add_ItemCheck({
            param($sender, $eventArgs)
            if ($script:Updating) { return }
            $spec = [string]$sender.Items[$eventArgs.Index].Spec
            if ($eventArgs.NewValue -eq [System.Windows.Forms.CheckState]::Checked) {
                if (-not $script:Ui.InstallSelectedApps.Contains($spec)) { $script:Ui.InstallSelectedApps.Add($spec) }
            }
            else { [void]$script:Ui.InstallSelectedApps.Remove($spec) }
            Update-GuiPreview
        })
    $installLeft.Controls.Add($installAppsList, 0, 2)

    $installButtons = [System.Windows.Forms.FlowLayoutPanel]::new()
    $installButtons.Dock = 'Fill'
    $installButtons.FlowDirection = 'LeftToRight'
    $installButtons.WrapContents = $false
    $installButtons.Padding = [System.Windows.Forms.Padding]::new(0, 6, 0, 0)
    $installLeft.Controls.Add($installButtons, 0, 3)

    $selectInstallAppsButton = [System.Windows.Forms.Button]::new()
    $selectInstallAppsButton.Name = 'SelectInstallAppsButton'
    $selectInstallAppsButton.Text = 'Select all'
    $selectInstallAppsButton.Size = [System.Drawing.Size]::new(104, 28)
    $selectInstallAppsButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    Set-GuiButtonStyle -Button $selectInstallAppsButton -Variant 'Secondary'
    $selectInstallAppsButton.Add_Click({
            for ($i = 0; $i -lt $script:Ui.InstallAppsList.Items.Count; $i++) { $script:Ui.InstallAppsList.SetItemChecked($i, $true) }
        })

    $clearInstallAppsButton = [System.Windows.Forms.Button]::new()
    $clearInstallAppsButton.Name = 'ClearInstallAppsButton'
    $clearInstallAppsButton.Text = 'Clear selection'
    $clearInstallAppsButton.Size = [System.Drawing.Size]::new(124, 28)
    $clearInstallAppsButton.Margin = [System.Windows.Forms.Padding]::new(0)
    Set-GuiButtonStyle -Button $clearInstallAppsButton -Variant 'Secondary'
    $clearInstallAppsButton.Add_Click({
            for ($i = 0; $i -lt $script:Ui.InstallAppsList.Items.Count; $i++) { $script:Ui.InstallAppsList.SetItemChecked($i, $false) }
        })

    $script:Ui.SelectInstallAppsButton = $selectInstallAppsButton
    $script:Ui.ClearInstallAppsButton = $clearInstallAppsButton
    $installButtons.Controls.Add($selectInstallAppsButton)
    $installButtons.Controls.Add($clearInstallAppsButton)

    # Install right column: unified options card + extra apps + summary
    $installRight = [System.Windows.Forms.TableLayoutPanel]::new()
    $installRight.Dock = 'Fill'
    $installRight.ColumnCount = 1
    $installRight.RowCount = 6
    $installRight.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$installRight.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$installRight.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$installRight.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 106))
    [void]$installRight.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$installRight.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    [void]$installRight.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$installRight.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $installBody.Controls.Add($installRight, 1, 0)

    $optionsHeading = [System.Windows.Forms.Label]::new()
    $optionsHeading.Name = 'InstallOptionsTitle'
    $optionsHeading.Text = 'Install options'
    $optionsHeading.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $optionsHeading.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optionsHeading.AutoSize = $true
    $optionsHeading.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $installRight.Controls.Add($optionsHeading, 0, 0)

    # Unified Scoop & PowerShell config options card
    $optionsCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $optionsCard.Name = 'ScoopOptionCard'
    $optionsCard.Dock = 'Fill'
    $optionsCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $optionsCard.BorderStyle = 'FixedSingle'
    $optionsCard.Padding = [System.Windows.Forms.Padding]::new(12, 8, 10, 8)
    $optionsCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 10)
    $optionsCard.ColumnCount = 3
    $optionsCard.RowCount = 3
    [void]$optionsCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$optionsCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$optionsCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$optionsCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    [void]$optionsCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$optionsCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    $installRight.Controls.Add($optionsCard, 0, 1)

    $installScoopBox = [System.Windows.Forms.CheckBox]::new()
    $installScoopBox.Name = 'InstallScoopBox'
    $installScoopBox.Text = 'Install Scoop if not installed'
    $installScoopBox.AutoSize = $true
    $installScoopBox.Checked = $false
    $installScoopBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $installScoopBox.Font = [System.Drawing.Font]::new('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $installScoopBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optionsCard.Controls.Add($installScoopBox, 0, 0)

    $scoopStatusLabel = [System.Windows.Forms.Label]::new()
    $scoopStatusLabel.Name = 'ScoopStatusLabel'
    $scoopStatusLabel.AutoSize = $true
    $scoopStatusLabel.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $scoopStatusLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $scoopStatusLabel.Margin = [System.Windows.Forms.Padding]::new(6, 0, 8, 0)
    $scoopStatusLabel.Text = 'Scoop: Checking...'
    $optionsCard.Controls.Add($scoopStatusLabel, 1, 0)

    $installScoopNowButton = [System.Windows.Forms.Button]::new()
    $installScoopNowButton.Name = 'InstallScoopNowButton'
    $installScoopNowButton.Text = 'Install Scoop'
    $installScoopNowButton.Size = [System.Drawing.Size]::new(98, 25)
    $installScoopNowButton.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $installScoopNowButton.Margin = [System.Windows.Forms.Padding]::new(0)
    Set-GuiButtonStyle -Button $installScoopNowButton -Variant 'Secondary'
    $optionsCard.Controls.Add($installScoopNowButton, 2, 0)

    $restoreConfigBox = [System.Windows.Forms.CheckBox]::new()
    $restoreConfigBox.Name = 'RestoreConfigBox'
    $restoreConfigBox.Text = 'Restore PowerShell & editor config'
    $restoreConfigBox.UseMnemonic = $false
    $restoreConfigBox.AutoSize = $true
    $restoreConfigBox.Checked = $false
    $restoreConfigBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $restoreConfigBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optionsCard.Controls.Add($restoreConfigBox, 0, 1)
    $optionsCard.SetColumnSpan($restoreConfigBox, 3)

    $symlinkConfigBox = [System.Windows.Forms.CheckBox]::new()
    $symlinkConfigBox.Name = 'SymlinkConfigBox'
    $symlinkConfigBox.Text = 'Use symlink instead of copying files'
    $symlinkConfigBox.AutoSize = $true
    $symlinkConfigBox.Checked = $false
    $symlinkConfigBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $symlinkConfigBox.Margin = [System.Windows.Forms.Padding]::new(22, 0, 0, 0)
    $symlinkConfigBox.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $optionsCard.Controls.Add($symlinkConfigBox, 0, 2)
    $optionsCard.SetColumnSpan($symlinkConfigBox, 3)

    $appsLabel = [System.Windows.Forms.Label]::new()
    $appsLabel.Name = 'AppsLabel'
    $appsLabel.AutoSize = $true
    $appsLabel.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $appsLabel.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $appsLabel.Text = 'Additional apps (optional)'
    $appsLabel.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    $installRight.Controls.Add($appsLabel, 0, 2)

    $appsBox = [System.Windows.Forms.TextBox]::new()
    $appsBox.Name = 'AppsBox'
    $appsBox.Dock = 'Top'
    $appsBox.BorderStyle = 'FixedSingle'
    $appsBox.Font = [System.Drawing.Font]::new('Consolas', 9.25)
    $appsBox.PlaceholderText = 'extras/firefox, winget:Git.Git'
    $installRight.Controls.Add($appsBox, 0, 3)

    $appsHint = [System.Windows.Forms.Label]::new()
    $appsHint.Name = 'AppsHint'
    $appsHint.Dock = 'Top'
    $appsHint.AutoSize = $true
    $appsHint.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $appsHint.ForeColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $appsHint.Margin = [System.Windows.Forms.Padding]::new(0, 2, 0, 10)
    $appsHint.Text = 'Separate apps with commas (Scoop bucket/app or winget:id).'
    $installRight.Controls.Add($appsHint, 0, 4)

    $summaryCard = [System.Windows.Forms.Panel]::new()
    $summaryCard.Name = 'PlanSummaryCard'
    $summaryCard.Dock = 'Fill'
    $summaryCard.BackColor = [System.Drawing.Color]::FromArgb(239, 246, 255)
    $summaryCard.BorderStyle = 'FixedSingle'
    $summaryCard.Padding = [System.Windows.Forms.Padding]::new(12, 8, 12, 8)
    $installRight.Controls.Add($summaryCard, 0, 5)

    $summaryTitle = [System.Windows.Forms.Label]::new()
    $summaryTitle.Name = 'PlanSummaryTitle'
    $summaryTitle.Text = 'Execution summary'
    $summaryTitle.Font = [System.Drawing.Font]::new('Segoe UI', 8.75, [System.Drawing.FontStyle]::Bold)
    $summaryTitle.ForeColor = [System.Drawing.Color]::FromArgb(29, 78, 216)
    $summaryTitle.Dock = 'Top'
    $summaryTitle.Height = 20

    $planSummaryLabel = [System.Windows.Forms.Label]::new()
    $planSummaryLabel.Name = 'PlanSummaryLabel'
    $planSummaryLabel.Dock = 'Fill'
    $planSummaryLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $planSummaryLabel.ForeColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
    $summaryCard.Controls.Add($planSummaryLabel)
    $summaryCard.Controls.Add($summaryTitle)

    # --- 4. Command preview & action bar card ------------------------------
    $commandWrap = [System.Windows.Forms.Panel]::new()
    $commandWrap.Name = 'CommandWrap'
    $commandWrap.Dock = 'Top'
    $commandWrap.AutoSize = $true
    $commandWrap.Padding = [System.Windows.Forms.Padding]::new(14, 4, 14, 4)
    $commandWrap.Margin = [System.Windows.Forms.Padding]::new(0)
    $bodyLayout.Controls.Add($commandWrap, 0, 1)

    $commandGroup = [System.Windows.Forms.Panel]::new()
    $commandGroup.Name = 'CommandGroup'
    $commandGroup.Dock = 'Top'
    $commandGroup.Height = 138
    $commandGroup.BackColor = [System.Drawing.Color]::White
    $commandGroup.BorderStyle = 'FixedSingle'
    $commandGroup.Padding = [System.Windows.Forms.Padding]::new(12, 8, 12, 10)
    $commandWrap.Controls.Add($commandGroup)

    $commandLayout = [System.Windows.Forms.TableLayoutPanel]::new()
    $commandLayout.Dock = 'Fill'
    $commandLayout.ColumnCount = 1
    $commandLayout.RowCount = 3
    [void]$commandLayout.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$commandLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$commandLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 52))
    [void]$commandLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 42))
    $commandGroup.Controls.Add($commandLayout)

    $previewTitle = [System.Windows.Forms.Label]::new()
    $previewTitle.Name = 'PreviewTitleLabel'
    $previewTitle.Text = 'Command preview'
    $previewTitle.Font = [System.Drawing.Font]::new('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $previewTitle.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $previewTitle.AutoSize = $true
    $previewTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    $commandLayout.Controls.Add($previewTitle, 0, 0)

    $previewBox = [System.Windows.Forms.TextBox]::new()
    $previewBox.Name = 'PreviewBox'
    $previewBox.Multiline = $true
    $previewBox.ReadOnly = $true
    $previewBox.WordWrap = $true
    $previewBox.ScrollBars = 'Vertical'
    $previewBox.BorderStyle = 'FixedSingle'
    $previewBox.Font = [System.Drawing.Font]::new('Consolas', 9)
    $previewBox.Dock = 'Fill'
    $previewBox.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $previewBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $commandLayout.Controls.Add($previewBox, 0, 1)

    $actionBar = [System.Windows.Forms.TableLayoutPanel]::new()
    $actionBar.Name = 'ActionBar'
    $actionBar.Dock = 'Fill'
    $actionBar.ColumnCount = 2
    $actionBar.RowCount = 1
    $actionBar.Margin = [System.Windows.Forms.Padding]::new(0, 6, 0, 0)
    [void]$actionBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 60))
    [void]$actionBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 40))
    [void]$actionBar.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $commandLayout.Controls.Add($actionBar, 0, 2)

    $primaryActions = [System.Windows.Forms.FlowLayoutPanel]::new()
    $primaryActions.Dock = 'Fill'
    $primaryActions.FlowDirection = 'LeftToRight'
    $primaryActions.WrapContents = $false
    $actionBar.Controls.Add($primaryActions, 0, 0)

    $utilityActions = [System.Windows.Forms.FlowLayoutPanel]::new()
    $utilityActions.Dock = 'Fill'
    $utilityActions.FlowDirection = 'RightToLeft'
    $utilityActions.WrapContents = $false
    $actionBar.Controls.Add($utilityActions, 1, 0)

    $runButton = [System.Windows.Forms.Button]::new()
    $runButton.Name = 'RunButton'
    $runButton.Text = '&Start install'
    $runButton.Size = [System.Drawing.Size]::new(140, 30)
    $runButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    Set-GuiButtonStyle -Button $runButton -Variant 'Primary'
    $primaryActions.Controls.Add($runButton)

    $applyDebloatButton = [System.Windows.Forms.Button]::new()
    $applyDebloatButton.Name = 'ApplyDebloatButton'
    $applyDebloatButton.Text = '&Apply cleanup...'
    $applyDebloatButton.Size = [System.Drawing.Size]::new(144, 30)
    $applyDebloatButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    $applyDebloatButton.Visible = $false
    Set-GuiButtonStyle -Button $applyDebloatButton -Variant 'Danger'
    $applyDebloatButton.Add_Click({ Invoke-GuiRunClick -ApplyDebloat })
    $primaryActions.Controls.Add($applyDebloatButton)

    $previewBackupButton = [System.Windows.Forms.Button]::new()
    $previewBackupButton.Name = 'PreviewBackupButton'
    $previewBackupButton.Text = '&Preview diff'
    $previewBackupButton.Size = [System.Drawing.Size]::new(124, 30)
    $previewBackupButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    $previewBackupButton.Visible = $false
    Set-GuiButtonStyle -Button $previewBackupButton -Variant 'Secondary'
    $previewBackupButton.Add_Click({ Invoke-GuiRunClick -PreviewBackup })
    $primaryActions.Controls.Add($previewBackupButton)

    $applyUninstallButton = [System.Windows.Forms.Button]::new()
    $applyUninstallButton.Name = 'ApplyUninstallButton'
    $applyUninstallButton.Text = '&Uninstall selected...'
    $applyUninstallButton.Size = [System.Drawing.Size]::new(160, 30)
    $applyUninstallButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    $applyUninstallButton.Visible = $false
    Set-GuiButtonStyle -Button $applyUninstallButton -Variant 'Danger'
    $applyUninstallButton.Add_Click({ Invoke-GuiRunClick -ApplyUninstall })
    $primaryActions.Controls.Add($applyUninstallButton)

    $previewTweakButton = [System.Windows.Forms.Button]::new()
    $previewTweakButton.Name = 'PreviewTweakButton'
    $previewTweakButton.Text = '&Preview changes'
    $previewTweakButton.Size = [System.Drawing.Size]::new(138, 30)
    $previewTweakButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    $previewTweakButton.Visible = $false
    Set-GuiButtonStyle -Button $previewTweakButton -Variant 'Secondary'
    $previewTweakButton.Add_Click({ Invoke-GuiRunClick -PreviewTweak })
    $primaryActions.Controls.Add($previewTweakButton)

    $previewBrowserButton = [System.Windows.Forms.Button]::new()
    $previewBrowserButton.Name = 'PreviewBrowserButton'
    $previewBrowserButton.Text = '&Preview policies'
    $previewBrowserButton.Size = [System.Drawing.Size]::new(138, 30)
    $previewBrowserButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    $previewBrowserButton.Visible = $false
    Set-GuiButtonStyle -Button $previewBrowserButton -Variant 'Secondary'
    $previewBrowserButton.Add_Click({ Invoke-GuiRunClick -PreviewBrowser })
    $primaryActions.Controls.Add($previewBrowserButton)

    $cancelButton = [System.Windows.Forms.Button]::new()
    $cancelButton.Name = 'CancelButton'
    $cancelButton.Text = 'S&top'
    $cancelButton.Size = [System.Drawing.Size]::new(88, 30)
    $cancelButton.Margin = [System.Windows.Forms.Padding]::new(0)
    $cancelButton.Enabled = $false
    Set-GuiButtonStyle -Button $cancelButton -Variant 'Secondary'
    $primaryActions.Controls.Add($cancelButton)

    $logButton = [System.Windows.Forms.Button]::new()
    $logButton.Name = 'LogButton'
    $logButton.Text = 'Open log folder'
    $logButton.Size = [System.Drawing.Size]::new(130, 30)
    $logButton.Margin = [System.Windows.Forms.Padding]::new(0)
    Set-GuiButtonStyle -Button $logButton -Variant 'Secondary'
    $utilityActions.Controls.Add($logButton)

    $copyCommandButton = [System.Windows.Forms.Button]::new()
    $copyCommandButton.Name = 'CopyCommandButton'
    $copyCommandButton.Text = '&Copy command'
    $copyCommandButton.Size = [System.Drawing.Size]::new(130, 30)
    $copyCommandButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    Set-GuiButtonStyle -Button $copyCommandButton -Variant 'Secondary'
    $copyCommandButton.Add_Click({
            if (-not $script:Preview) { return }
            try {
                [System.Windows.Forms.Clipboard]::SetText($script:Preview.CommandLine)
            }
            catch {
                [void](Show-GuiPrompt -Text 'The clipboard is busy. Select the command above and press Ctrl+C, or try again.' -Title 'Copy command' -Buttons OK -Icon Information)
            }
        })
    $utilityActions.Controls.Add($copyCommandButton)

    # --- 5. Live output log (dark terminal pane) ---------------------------
    $logHost = [System.Windows.Forms.Panel]::new()
    $logHost.Name = 'LogHost'
    $logHost.Dock = 'Fill'
    $logHost.Padding = [System.Windows.Forms.Padding]::new(14, 4, 14, 10)
    $logHost.Margin = [System.Windows.Forms.Padding]::new(0)
    $bodyLayout.Controls.Add($logHost, 0, 2)

    $logTitle = [System.Windows.Forms.Label]::new()
    $logTitle.Name = 'LogTitleLabel'
    $logTitle.Text = 'Live output'
    $logTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $logTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $logTitle.Dock = 'Top'
    $logTitle.Height = 24

    $logCard = [System.Windows.Forms.Panel]::new()
    $logCard.Name = 'LogCard'
    $logCard.Dock = 'Fill'
    $logCard.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    $logCard.Padding = [System.Windows.Forms.Padding]::new(14, 10, 14, 10)

    $logBox = [System.Windows.Forms.RichTextBox]::new()
    $logBox.Name = 'LogBox'
    $logBox.Dock = 'Fill'
    $logBox.BorderStyle = 'None'
    $logBox.Multiline = $true
    $logBox.ReadOnly = $true
    $logBox.WordWrap = $true
    $logBox.ScrollBars = 'Vertical'
    $logBox.DetectUrls = $false
    $logBox.HideSelection = $false
    $logBox.Font = [System.Drawing.Font]::new('Consolas', 10.5)
    $logBox.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    $logBox.ForeColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $logCard.Controls.Add($logBox)
    $logHost.Controls.Add($logCard)
    $logHost.Controls.Add($logTitle)

    # --- 6. Bottom status bar ----------------------------------------------
    $statusHost = [System.Windows.Forms.Panel]::new()
    $statusHost.Name = 'StatusBarHost'
    $statusHost.Dock = 'Fill'
    $statusHost.BackColor = [System.Drawing.Color]::White
    $statusHost.Margin = [System.Windows.Forms.Padding]::new(0)
    $root.Controls.Add($statusHost, 0, 3)

    $statusDivider = [System.Windows.Forms.Panel]::new()
    $statusDivider.Dock = 'Top'
    $statusDivider.Height = 1
    $statusDivider.BackColor = [System.Drawing.Color]::FromArgb(203, 213, 225)

    $statusLabel = [System.Windows.Forms.Label]::new()
    $statusLabel.Name = 'StatusLabel'
    $statusLabel.Text = 'Idle'
    $statusLabel.AutoSize = $false
    $statusLabel.Dock = 'Fill'
    $statusLabel.TextAlign = 'MiddleLeft'
    $statusLabel.Font = [System.Drawing.Font]::new('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $statusLabel.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $statusLabel.Padding = [System.Windows.Forms.Padding]::new(14, 0, 14, 0)
    $statusHost.Controls.Add($statusLabel)
    $statusHost.Controls.Add($statusDivider)

    $script:Ui = @{
        Form                    = $form
        InfoLabel               = $infoLabel
        ElevateButton           = $elevateButton
        AdminStrip              = $adminStrip
        AdminBanner             = $adminBanner
        RelaunchButton          = $relaunchButton
        ProfileBox              = $profileBox
        InstallScoopBox         = $installScoopBox
        ScoopStatusLabel        = $scoopStatusLabel
        InstallScoopNowButton   = $installScoopNowButton
        RestoreConfigBox        = $restoreConfigBox
        SymlinkConfigBox        = $symlinkConfigBox
        AppsBox                 = $appsBox
        InstallSearchBox        = $installSearchBox
        InstallCatalog          = $script:Ui.InstallCatalog
        InstallAppsList         = $installAppsList
        SelectInstallAppsButton = $selectInstallAppsButton
        ClearInstallAppsButton  = $clearInstallAppsButton
        InstallSelectionLabel   = $installSelectionLabel
        InstallSelectedApps     = $script:Ui.InstallSelectedApps
        AppsHint                = $appsHint
        PlanSummaryLabel        = $planSummaryLabel
        CopyCommandButton       = $copyCommandButton
        PreviewBox              = $previewBox
        RunButton               = $runButton
        ApplyDebloatButton      = $applyDebloatButton
        PreviewBackupButton     = $previewBackupButton
        ApplyUninstallButton    = $applyUninstallButton
        PreviewTweakButton      = $previewTweakButton
        PreviewBrowserButton    = $previewBrowserButton
        CancelButton            = $cancelButton
        LogButton               = $logButton
        LogBox                  = $logBox
        StatusLabel             = $statusLabel
    }

    $taskTabs = [System.Windows.Forms.TabControl]::new()
    $taskTabs.Name = 'TaskTabs'
    $taskTabs.Dock = 'Fill'
    $taskTabs.Padding = [System.Drawing.Point]::new(12, 6)
    $installTab = [System.Windows.Forms.TabPage]::new('Install')
    $installTab.BackColor = [System.Drawing.Color]::White
    $debloatTab = [System.Windows.Forms.TabPage]::new('Debloat Windows')
    $debloatTab.BackColor = [System.Drawing.Color]::White
    $backupTab = [System.Windows.Forms.TabPage]::new('Backup && Config')
    $backupTab.BackColor = [System.Drawing.Color]::White
    $doctorTab = [System.Windows.Forms.TabPage]::new('Doctor && Maintenance')
    $doctorTab.BackColor = [System.Drawing.Color]::White
    $uninstallTab = [System.Windows.Forms.TabPage]::new('Uninstall Apps')
    $uninstallTab.BackColor = [System.Drawing.Color]::White
    $tweaksTab = [System.Windows.Forms.TabPage]::new('Performance && Privacy')
    $tweaksTab.BackColor = [System.Drawing.Color]::White
    $browserTab = [System.Windows.Forms.TabPage]::new('Debloat Browser')
    $browserTab.BackColor = [System.Drawing.Color]::White
    $installTab.Controls.Add($installGroup)
    $debloatPanel = New-GuiDebloatPanel
    $debloatTab.Controls.Add($debloatPanel)
    $backupPanel = New-GuiBackupPanel
    $backupTab.Controls.Add($backupPanel)
    $doctorPanel = New-GuiDoctorPanel
    $doctorTab.Controls.Add($doctorPanel)
    $uninstallPanel = New-GuiUninstallPanel
    $uninstallTab.Controls.Add($uninstallPanel)
    $tweaksPanel = New-GuiTweakPanel
    $tweaksTab.Controls.Add($tweaksPanel)
    $browserPanel = New-GuiBrowserDebloatPanel
    $browserTab.Controls.Add($browserPanel)
    $taskTabs.TabPages.Add($installTab)
    $taskTabs.TabPages.Add($debloatTab)
    $taskTabs.TabPages.Add($backupTab)
    $taskTabs.TabPages.Add($doctorTab)
    $taskTabs.TabPages.Add($uninstallTab)
    $taskTabs.TabPages.Add($tweaksTab)
    $taskTabs.TabPages.Add($browserTab)
    $tabsHost.Controls.Add($taskTabs)
    $script:Ui.TaskTabs = $taskTabs
    $taskTabs.Add_SelectedIndexChanged({ Update-GuiPreview })

    $script:Preview = @{ Preset = 'Full'; Apps = @(); CommandLine = ''; Arguments = '' }

    # --- events ------------------------------------------------------------
    $profileBox.Add_SelectedIndexChanged({
            if ($script:Updating) { return }
            $selectedName = [string]$script:Ui.ProfileBox.SelectedItem
            if (-not [string]::IsNullOrWhiteSpace($selectedName) -and $script:AppProfiles.Contains($selectedName)) {
                Apply-GuiAppProfileSelection -Apps $script:AppProfiles[$selectedName].Apps
            }
        })
    $installScoopBox.Add_CheckedChanged({
            if ($script:Updating) { return }
            Update-GuiPreview
        })
    $installScoopNowButton.Add_Click({ Invoke-GuiRunClick -InstallScoopOnly })
    $restoreConfigBox.Add_CheckedChanged({
            if ($script:Updating) { return }
            if (-not $script:Ui.RestoreConfigBox.Checked) {
                $script:Updating = $true
                try { $script:Ui.SymlinkConfigBox.Checked = $false } finally { $script:Updating = $false }
            }
            Update-GuiPreview
        })
    $symlinkConfigBox.Add_CheckedChanged({
            if ($script:Updating) { return }
            Update-GuiPreview
        })
    $appsBox.Add_TextChanged({ Update-GuiPreview })

    $relaunchButton.Add_Click({ Start-GuiRelaunch })

    $elevateButton.Add_Click({
            if ($script:Running -or $script:IsAdmin) { return }
            [void](Request-GuiElevation -Reason 'Switch this Windots window to Administrator mode (for OneDrive removal, Edge repair, System Restore points, and machine-wide uninstall).')
        })

    $logButton.Add_Click({
            if (-not (Assert-GuiLogDir)) { return }
            try { Start-Process -FilePath $script:LogDir } catch { }
        })

    $runButton.Add_Click({ Invoke-GuiRunClick })

    $cancelButton.Add_Click({ Invoke-GuiCancelRequest })

    $form.Add_FormClosing({
            param($sender, $eventArgs)
            Invoke-GuiFormClosing -EventArgs $eventArgs
            if ($eventArgs.Cancel) { return }

            if ($script:Timer) {
                $script:Timer.Stop()
                $script:Timer.Dispose()
                $script:Timer = $null
            }
        })

    # --- timer (tails both log files) --------------------------------------
    $timer = [System.Windows.Forms.Timer]::new()
    $timer.Interval = 300
    $timer.Add_Tick({ Update-GuiRunTick })
    $script:Timer = $timer

    if ($InitialTab -ge 0 -and $InitialTab -lt $taskTabs.TabPages.Count) {
        $taskTabs.SelectedIndex = $InitialTab
    }

    $bodyScroll.Tag = @{
        Form        = $form
        Layout      = $bodyLayout
        CommandWrap = $commandWrap
    }
    $syncBodyLayout = {
        param($scrollPanel)
        if (-not $scrollPanel -or $scrollPanel.IsDisposed -or -not $scrollPanel.Tag) { return }
        $state = $scrollPanel.Tag
        $targetForm = $state.Form
        $layout = $state.Layout
        $cmdWrap = $state.CommandWrap
        if (-not $layout -or $layout.IsDisposed) { return }

        $dpiScale = if ($targetForm -and $targetForm.DeviceDpi -gt 0) { [Math]::Max(1.0, $targetForm.DeviceDpi / 96.0) } else { 1.0 }
        $minFlexHeight = [int][Math]::Round(600 * $dpiScale)
        $cmdHeight = if ($cmdWrap.Height -gt 0) { $cmdWrap.Height } else { $cmdWrap.PreferredSize.Height }
        $minBodyHeight = $minFlexHeight + $cmdHeight
        $targetWidth = [Math]::Max(1, $scrollPanel.ClientSize.Width)
        $targetHeight = [Math]::Max($minBodyHeight, $scrollPanel.ClientSize.Height)
        if ($layout.Width -ne $targetWidth -or $layout.Height -ne $targetHeight) {
            $layout.Size = [System.Drawing.Size]::new($targetWidth, $targetHeight)
        }
    }
    $bodyScroll.Add_SizeChanged({
            param($sender, $eventArgs)
            & $syncBodyLayout $sender
        }.GetNewClosure())
    $form.Add_Shown({
            param($sender, $eventArgs)
            $scrollPanel = @($sender.Controls.Find('BodyScrollPanel', $true))[0]
            if ($scrollPanel -and $scrollPanel.Tag -and $scrollPanel.Tag.ContainsKey('Sync')) {
                & $scrollPanel.Tag.Sync $scrollPanel
            }
        })
    $bodyScroll.Tag.Sync = $syncBodyLayout
    & $syncBodyLayout $bodyScroll

    Update-GuiPreview

    return $form
}

function Get-GuiControlNameList {
    param([System.Windows.Forms.Control] $Root)

    $names = [System.Collections.Generic.List[string]]::new()
    $stack = [System.Collections.Generic.Stack[System.Windows.Forms.Control]]::new()
    $stack.Push($Root)
    while ($stack.Count -gt 0) {
        $control = $stack.Pop()
        foreach ($child in $control.Controls) {
            if (-not [string]::IsNullOrEmpty($child.Name)) { $names.Add($child.Name) }
            $stack.Push($child)
        }
    }
    return , $names.ToArray()
}

# --- headless entry points --------------------------------------------------

function Invoke-GuiPlanOnly {
    $appList = ConvertTo-GuiAppList -Values $Apps

    if ($Preset -eq 'Custom') {
        $flags = @{
            SkipScoop     = [bool]$SkipScoop
            SkipApps      = [bool]$SkipApps
            SkipConfig    = [bool]$SkipConfig
            SymlinkConfig = [bool]$SymlinkConfig
        }
    }
    else {
        $flags = Get-GuiPresetFlags -Preset $Preset
    }

    $plan = New-GuiPlan -Preset $Preset -Apps $appList `
        -SkipScoop $flags.SkipScoop `
        -SkipApps $flags.SkipApps `
        -SkipConfig $flags.SkipConfig `
        -SymlinkConfig $flags.SymlinkConfig

    $script:ExitCode = 0
    Write-Output $plan.CommandLine
}

function Invoke-GuiSelfTest {
    $required = @(
        'InstallScoopBox', 'RestoreConfigBox', 'SymlinkConfigBox', 'InstallAppsList', 'AppsBox',
        'PreviewBox', 'RunButton', 'CancelButton', 'LogButton', 'LogBox',
        'StatusLabel', 'AdminBanner', 'RelaunchButton', 'InfoLabel'
    )

    $form = New-WindotsForm
    try {
        $names = Get-GuiControlNameList -Root $form
        $missingOrDuplicate = @()
        foreach ($name in $required) {
            if (@($form.Controls.Find($name, $true)).Count -ne 1) { $missingOrDuplicate += $name }
        }
        if ($missingOrDuplicate.Count -gt 0) {
            $script:ExitCode = 1
            Write-Output "selftest failed: missing or duplicate control(s): $($missingOrDuplicate -join ', ')"
            return
        }
        if ($names.Count -lt 12) {
            $script:ExitCode = 1
            Write-Output "selftest failed: only $($names.Count) named controls"
            return
        }
        $script:ExitCode = 0
        Write-Output "selftest ok: controls=$($names.Count)"
    }
    finally {
        if ($script:Timer) {
            $script:Timer.Stop()
            $script:Timer.Dispose()
            $script:Timer = $null
        }
        $form.Dispose()
        $script:Ui = @{}
    }
}

function Invoke-GuiSimulation {
    if (-not (Assert-GuiLogDir)) { $script:ExitCode = 1; return }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $stubPath = Join-Path -Path $script:LogDir -ChildPath "simulate-$stamp.ps1"
    $stub = @'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output '[step] stub: start simulated install'
Write-Output '[ok] stub: scoop check simulated'
Write-Output '[warn] stub: simulated warning line'
Write-Output '[ok] Khôi phục cấu hình xong'
[Console]::Error.WriteLine('[warn] stub: simulated stderr line')
[Console]::Out.Write('[ok] stub: tail line without a trailing newline')
exit 0
'@
    [System.IO.File]::WriteAllText($stubPath, $stub, [System.Text.UTF8Encoding]::new($false))

    $child = $null
    try {
        $child = Start-GuiChild -ScriptPath $stubPath -ArgumentText ''
        $child.Process.WaitForExit()
        # The synchronous drain waits for the copy tasks, so the tail (including the
        # last line with no trailing newline) is on disk before anything is read.
        Close-GuiChild -Child $child -Wait

        $lines = @()
        foreach ($stream in @('Out', 'Err')) {
            $lines += Read-GuiStreamDelta -Child $child -Stream $stream
        }
        $lines += Get-GuiChildPendingLines -Child $child

        foreach ($line in $lines) { Write-Output $line }
        $code = $child.Process.ExitCode
        $script:ExitCode = $code
        Write-Output "exit=$code"
    }
    catch {
        $script:ExitCode = 1
        Write-Output "[fail] simulate error: $($_.Exception.Message)"
    }
    finally {
        if ($child -and $child.Process) {
            try { $child.Process.Dispose() } catch { }
        }
        if (Test-Path -LiteralPath $stubPath) {
            Remove-Item -LiteralPath $stubPath -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- main ------------------------------------------------------------------

$script:ExitCode = 0

if ($PlanOnly) {
    Invoke-GuiPlanOnly
    exit $script:ExitCode
}

if ($Simulate) {
    Invoke-GuiSimulation
    exit $script:ExitCode
}

if ($SelfTest) {
    Invoke-GuiSelfTest
    exit $script:ExitCode
}

# --- interactive mode ------------------------------------------------------

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$mainForm = New-WindotsForm -InitialTab $InitialTab
try {
    [void]$mainForm.ShowDialog()
}
finally {
    if ($script:Timer) {
        $script:Timer.Stop()
        $script:Timer.Dispose()
        $script:Timer = $null
    }
    $mainForm.Dispose()
}
exit 0
