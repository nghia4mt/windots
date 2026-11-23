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

$missing = @()
foreach ($required in @($script:LogicPath, $script:RunnerPath, $script:CommonPath, $script:DebloatCatalogPath, $script:InventoryPath)) {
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

function Get-GuiInstalledAppxNames {
    $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        $packages = if ($script:IsAdmin) {
            @(Get-AppxPackage -AllUsers -ErrorAction Stop)
        }
        else {
            @(Get-AppxPackage -ErrorAction Stop)
        }
        foreach ($pkg in $packages) {
            if (-not [string]::IsNullOrWhiteSpace($pkg.Name)) { [void]$names.Add($pkg.Name) }
        }
    }
    catch { }
    return $names
}

function Update-GuiDebloatAppList {
    if (-not $script:Ui.ContainsKey('DebloatAppsList') -or -not $script:Ui.ContainsKey('DebloatCatalog')) { return }
    $filter = ''
    if ($script:Ui.ContainsKey('DebloatSearchBox') -and $script:Ui.DebloatSearchBox) {
        $filter = $script:Ui.DebloatSearchBox.Text.Trim()
    }
    $installedOnly = $script:Ui.ContainsKey('DebloatInstalledOnlyBox') -and $script:Ui.DebloatInstalledOnlyBox.Checked

    $list = $script:Ui.DebloatAppsList
    $wasUpdating = $script:Updating
    $script:Updating = $true
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach ($entry in $script:Ui.DebloatCatalog) {
            if ($installedOnly -and -not $entry.Installed) { continue }
            if ($filter) {
                $matched = ($entry.Label -like "*$filter*") -or ($entry.Key -like "*$filter*")
                if (-not $matched) { continue }
            }
            $checked = $script:Ui.DebloatSelectedApps.Contains($entry.Key)
            [void]$list.Items.Add($entry, $checked)
        }
    }
    finally {
        $list.EndUpdate()
        $script:Updating = $wasUpdating
    }
}

function Update-GuiDebloatInstalledStatus {
    if (-not $script:Ui.ContainsKey('DebloatCatalog')) { return }
    $installedSet = Get-GuiInstalledAppxNames
    $count = 0
    foreach ($entry in $script:Ui.DebloatCatalog) {
        $found = $installedSet.Contains($entry.Key)
        $entry.Installed = $found
        $entry.DisplayText = if ($found) { "$($entry.Label)  [Installed]" } else { $entry.Label }
        if ($found) { $count++ }
    }
    if ($script:Ui.ContainsKey('DebloatInstalledOnlyBox')) {
        $script:Ui.DebloatInstalledOnlyBox.Enabled = -not $script:Running
    }
    if ($script:Ui.ContainsKey('DebloatScanButton')) {
        $script:Ui.DebloatScanButton.Text = "Scanned ($count)"
    }
    Update-GuiDebloatAppList
}

function New-GuiBackupPanel {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = [System.Windows.Forms.Panel]::new()
    $panel.Name = 'BackupGroup'
    $panel.Dock = 'Fill'
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Padding = [System.Windows.Forms.Padding]::new(12)

    $grid = [System.Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.RowCount = 1
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $panel.Controls.Add($grid)

    $documents = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($documents)) { $documents = Join-Path $env:USERPROFILE 'Documents' }
    $psSource = Join-Path $documents 'PowerShell'
    $nvimSource = Join-Path $env:LOCALAPPDATA 'nvim'
    $wtSource = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
    $vscodeSource = Join-Path $env:APPDATA 'Code\User'
    $gitSource = Join-Path $env:USERPROFILE '.gitconfig'

    $psFound = Test-Path -LiteralPath $psSource
    $nvimFound = Test-Path -LiteralPath $nvimSource
    $wtFound = Test-Path -LiteralPath $wtSource
    $vscodeFound = Test-Path -LiteralPath $vscodeSource
    $gitFound = Test-Path -LiteralPath $gitSource

    # Left column: configuration sources
    $left = [System.Windows.Forms.TableLayoutPanel]::new()
    $left.Dock = 'Fill'
    $left.ColumnCount = 1
    $left.RowCount = 7
    $left.Margin = [System.Windows.Forms.Padding]::new(0, 0, 12, 0)
    [void]$left.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($left, 0, 0)

    $srcTitle = [System.Windows.Forms.Label]::new()
    $srcTitle.Name = 'BackupSourcesTitle'
    $srcTitle.Text = 'Configuration sources'
    $srcTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $srcTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $srcTitle.AutoSize = $true
    $srcTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $left.Controls.Add($srcTitle, 0, 0)

    $psBox = [System.Windows.Forms.CheckBox]::new()
    $psBox.Name = 'BackupPowerShellBox'
    $psBox.Text = if ($psFound) { 'PowerShell 7 profile (always included)  [Found]' } else { 'PowerShell 7 profile (always included)  [Not found]' }
    $psBox.Checked = $true
    $psBox.Enabled = $false
    $psBox.AutoSize = $true
    $psBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $left.Controls.Add($psBox, 0, 1)

    $nvimBox = [System.Windows.Forms.CheckBox]::new()
    $nvimBox.Name = 'BackupNeovimBox'
    $nvimBox.Text = if ($nvimFound) { 'Include Neovim config (%LOCALAPPDATA%\nvim)  [Found]' } else { 'Include Neovim config (%LOCALAPPDATA%\nvim)  [Not found]' }
    $nvimBox.Checked = $false
    $nvimBox.AutoSize = $true
    $nvimBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $nvimBox.Add_CheckedChanged({ Update-GuiPreview })
    $left.Controls.Add($nvimBox, 0, 2)
    $script:Ui.BackupNeovimBox = $nvimBox

    $wtBox = [System.Windows.Forms.CheckBox]::new()
    $wtBox.Name = 'BackupTerminalBox'
    $wtBox.Text = if ($wtFound) { 'Include Windows Terminal settings.json  [Found]' } else { 'Include Windows Terminal settings.json  [Not found]' }
    $wtBox.Checked = $false
    $wtBox.AutoSize = $true
    $wtBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $wtBox.Add_CheckedChanged({ Update-GuiPreview })
    $left.Controls.Add($wtBox, 0, 3)
    $script:Ui.BackupTerminalBox = $wtBox

    $vscodeBox = [System.Windows.Forms.CheckBox]::new()
    $vscodeBox.Name = 'BackupVSCodeBox'
    $vscodeBox.UseMnemonic = $false
    $vscodeBox.Text = if ($vscodeFound) { 'Include VS Code settings & extensions.txt  [Found]' } else { 'Include VS Code settings & extensions.txt  [Not found]' }
    $vscodeBox.Checked = $false
    $vscodeBox.AutoSize = $true
    $vscodeBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $vscodeBox.Add_CheckedChanged({ Update-GuiPreview })
    $left.Controls.Add($vscodeBox, 0, 4)
    $script:Ui.BackupVSCodeBox = $vscodeBox

    $gitBox = [System.Windows.Forms.CheckBox]::new()
    $gitBox.Name = 'BackupGitBox'
    $gitBox.Text = if ($gitFound) { 'Include Git config (.gitconfig)  [Found]' } else { 'Include Git config (.gitconfig)  [Not found]' }
    $gitBox.Checked = $false
    $gitBox.AutoSize = $true
    $gitBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $gitBox.Add_CheckedChanged({ Update-GuiPreview })
    $left.Controls.Add($gitBox, 0, 5)
    $script:Ui.BackupGitBox = $gitBox

    $pathsCard = [System.Windows.Forms.Panel]::new()
    $pathsCard.Name = 'BackupPathsCard'
    $pathsCard.Dock = 'Fill'
    $pathsCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $pathsCard.BorderStyle = 'FixedSingle'
    $pathsCard.Padding = [System.Windows.Forms.Padding]::new(10, 6, 10, 6)
    $pathsCard.Margin = [System.Windows.Forms.Padding]::new(0, 6, 0, 0)
    $left.Controls.Add($pathsCard, 0, 6)

    $pathsLabel = [System.Windows.Forms.Label]::new()
    $pathsLabel.Name = 'BackupPathsHint'
    $pathsLabel.Dock = 'Fill'
    $pathsLabel.Font = [System.Drawing.Font]::new('Consolas', 8)
    $pathsLabel.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $pathsLabel.Text = "PowerShell: $psSource`r`nNeovim:     $nvimSource`r`nVS Code:    $vscodeSource`r`nGit:        $gitSource"
    $pathsCard.Controls.Add($pathsLabel)

    # Right column: destination & options
    $right = [System.Windows.Forms.TableLayoutPanel]::new()
    $right.Dock = 'Fill'
    $right.ColumnCount = 1
    $right.RowCount = 4
    $right.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$right.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 36))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 34))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($right, 1, 0)

    $destTitle = [System.Windows.Forms.Label]::new()
    $destTitle.Name = 'BackupDestinationTitle'
    $destTitle.Text = 'Destination folder'
    $destTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $destTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $destTitle.AutoSize = $true
    $destTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $right.Controls.Add($destTitle, 0, 0)

    $destRow = [System.Windows.Forms.TableLayoutPanel]::new()
    $destRow.Dock = 'Fill'
    $destRow.ColumnCount = 2
    $destRow.RowCount = 1
    [void]$destRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$destRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Absolute, 96))
    [void]$destRow.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $right.Controls.Add($destRow, 0, 1)

    $destBox = [System.Windows.Forms.TextBox]::new()
    $destBox.Name = 'BackupDestinationBox'
    $destBox.Dock = 'Top'
    $destBox.BorderStyle = 'FixedSingle'
    $destBox.Font = [System.Drawing.Font]::new('Consolas', 9.25)
    $destBox.PlaceholderText = 'Default: .\config'
    $destBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 8, 0)
    $destBox.Add_TextChanged({ Update-GuiPreview })
    $destRow.Controls.Add($destBox, 0, 0)
    $script:Ui.BackupDestinationBox = $destBox

    $browseButton = [System.Windows.Forms.Button]::new()
    $browseButton.Name = 'BackupBrowseButton'
    $browseButton.Text = 'Browse...'
    $browseButton.Size = [System.Drawing.Size]::new(88, 26)
    $browseButton.Anchor = [System.Windows.Forms.AnchorStyles]'Top, Right'
    $browseButton.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    Set-GuiButtonStyle -Button $browseButton -Variant 'Secondary'
    $browseButton.Add_Click({
        $dialog = [System.Windows.Forms.FolderBrowserDialog]::new()
        try {
            $dialog.Description = 'Select backup destination folder'
            $dialog.InitialDirectory = $script:RepoRoot
            if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $script:Ui.BackupDestinationBox.Text = $dialog.SelectedPath
            }
        }
        finally {
            $dialog.Dispose()
        }
    })
    $destRow.Controls.Add($browseButton, 1, 0)
    $script:Ui.BackupBrowseButton = $browseButton

    $mirrorBox = [System.Windows.Forms.CheckBox]::new()
    $mirrorBox.Name = 'BackupMirrorBox'
    $mirrorBox.Text = 'Mirror mode (delete repo files that no longer exist locally)'
    $mirrorBox.AutoSize = $true
    $mirrorBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $mirrorBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($mirrorBox, 0, 2)
    $script:Ui.BackupMirrorBox = $mirrorBox

    $infoCard = [System.Windows.Forms.Panel]::new()
    $infoCard.Name = 'BackupInfoCard'
    $infoCard.Dock = 'Fill'
    $infoCard.BackColor = [System.Drawing.Color]::FromArgb(239, 246, 255)
    $infoCard.BorderStyle = 'FixedSingle'
    $infoCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $infoCard.Margin = [System.Windows.Forms.Padding]::new(0, 8, 0, 0)
    $right.Controls.Add($infoCard, 0, 3)

    $infoText = [System.Windows.Forms.Label]::new()
    $infoText.Name = 'BackupInfoHint'
    $infoText.Dock = 'Fill'
    $infoText.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $infoText.ForeColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
    $infoText.Text = "Snapshots copy only changed files (SHA-256 verified) and automatically skip *.bak*, *.log, *.tmp, and .git folders.`r`n`r`nUse Preview diff to inspect changes before copying. Mirror mode is restricted to folders inside this repository. Restoring via scripts\install.ps1 automatically restores PowerShell, Neovim, Windows Terminal, VS Code, and Git snapshots when present."
    $infoCard.Controls.Add($infoText)

    return $panel
}

function New-GuiDoctorPanel {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = [System.Windows.Forms.Panel]::new()
    $panel.Name = 'DoctorGroup'
    $panel.Dock = 'Fill'
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Padding = [System.Windows.Forms.Padding]::new(12)

    $grid = [System.Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.RowCount = 1
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $panel.Controls.Add($grid)

    # Left column: Health check summary
    $left = [System.Windows.Forms.TableLayoutPanel]::new()
    $left.Dock = 'Fill'
    $left.ColumnCount = 1
    $left.RowCount = 2
    $left.Margin = [System.Windows.Forms.Padding]::new(0, 0, 12, 0)
    [void]$left.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($left, 0, 0)

    $checkTitle = [System.Windows.Forms.Label]::new()
    $checkTitle.Name = 'DoctorCheckTitle'
    $checkTitle.Text = 'Environment health checks'
    $checkTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $checkTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $checkTitle.AutoSize = $true
    $checkTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 8)
    $left.Controls.Add($checkTitle, 0, 0)

    $checkCard = [System.Windows.Forms.Panel]::new()
    $checkCard.Name = 'DoctorCheckCard'
    $checkCard.Dock = 'Fill'
    $checkCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $checkCard.BorderStyle = 'FixedSingle'
    $checkCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $left.Controls.Add($checkCard, 0, 1)

    $checkList = [System.Windows.Forms.Label]::new()
    $checkList.Name = 'DoctorCheckDetails'
    $checkList.UseMnemonic = $false
    $checkList.Dock = 'Fill'
    $checkList.Font = [System.Drawing.Font]::new('Segoe UI', 9)
    $checkList.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $checkList.Text = "Running Doctor inspects your Windows dev environment without making changes:`r`n`r`n  - PowerShell 7 version & CurrentUser execution policy`r`n  - Stale or missing user PATH directories`r`n  - Stale developer environment variables (JAVA_HOME, NVM_HOME, ...)`r`n  - Core tools: scoop, winget, git, node, npm, python`r`n  - Editors & IDEs: VS Code, Sublime Text, Neovim, Antigravity IDE"
    $checkCard.Controls.Add($checkList)

    # Right column: Scoop maintenance actions
    $right = [System.Windows.Forms.TableLayoutPanel]::new()
    $right.Dock = 'Fill'
    $right.ColumnCount = 1
    $right.RowCount = 4
    $right.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$right.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 32))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 32))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($right, 1, 0)

    $maintTitle = [System.Windows.Forms.Label]::new()
    $maintTitle.Name = 'DoctorMaintTitle'
    $maintTitle.Text = 'Optional Scoop maintenance'
    $maintTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $maintTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $maintTitle.AutoSize = $true
    $maintTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 8)
    $right.Controls.Add($maintTitle, 0, 0)

    $updateScoopBox = [System.Windows.Forms.CheckBox]::new()
    $updateScoopBox.Name = 'DoctorUpdateScoopBox'
    $updateScoopBox.UseMnemonic = $false
    $updateScoopBox.Text = 'Update Scoop & all installed Scoop apps (scoop update *)'
    $updateScoopBox.AutoSize = $true
    $updateScoopBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $updateScoopBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($updateScoopBox, 0, 1)
    $script:Ui.DoctorUpdateScoopBox = $updateScoopBox

    $cleanupScoopBox = [System.Windows.Forms.CheckBox]::new()
    $cleanupScoopBox.Name = 'DoctorCleanupScoopBox'
    $cleanupScoopBox.UseMnemonic = $false
    $cleanupScoopBox.Text = 'Cleanup old Scoop versions & download cache (scoop cleanup *)'
    $cleanupScoopBox.AutoSize = $true
    $cleanupScoopBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $cleanupScoopBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($cleanupScoopBox, 0, 2)
    $script:Ui.DoctorCleanupScoopBox = $cleanupScoopBox

    $maintCard = [System.Windows.Forms.Panel]::new()
    $maintCard.Name = 'DoctorMaintCard'
    $maintCard.Dock = 'Fill'
    $maintCard.BackColor = [System.Drawing.Color]::FromArgb(240, 253, 244)
    $maintCard.BorderStyle = 'FixedSingle'
    $maintCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $maintCard.Margin = [System.Windows.Forms.Padding]::new(0, 8, 0, 0)
    $right.Controls.Add($maintCard, 0, 3)

    $maintHint = [System.Windows.Forms.Label]::new()
    $maintHint.Name = 'DoctorMaintHint'
    $maintHint.Dock = 'Fill'
    $maintHint.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $maintHint.ForeColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
    $maintHint.Text = "By default, Doctor is read-only and safe to run at any time.`r`n`r`nEnable Scoop update or cleanup above when you want to upgrade all Scoop packages and reclaim disk space from old versions and cached installers."
    $maintCard.Controls.Add($maintHint)

    return $panel
}

function Update-GuiUninstallAppList {
    if (-not $script:Ui.ContainsKey('UninstallAppsList') -or -not $script:Ui.ContainsKey('UninstallCatalog')) { return }
    $filter = ''
    if ($script:Ui.ContainsKey('UninstallSearchBox') -and $script:Ui.UninstallSearchBox) {
        $filter = $script:Ui.UninstallSearchBox.Text.Trim()
    }
    $sourceFilter = 'All'
    if ($script:Ui.ContainsKey('UninstallSourceBox') -and $script:Ui.UninstallSourceBox -and $script:Ui.UninstallSourceBox.SelectedItem) {
        $sourceFilter = [string]$script:Ui.UninstallSourceBox.SelectedItem
    }

    $list = $script:Ui.UninstallAppsList
    $wasUpdating = $script:Updating
    $script:Updating = $true
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach ($entry in $script:Ui.UninstallCatalog) {
            if ($sourceFilter -ne 'All' -and $entry.Source -ne $sourceFilter) { continue }
            if ($filter) {
                $matched = ($entry.Name -like "*$filter*") -or ($entry.Publisher -like "*$filter*") -or ($entry.Id -like "*$filter*")
                if (-not $matched) { continue }
            }
            $checked = $script:Ui.UninstallSelectedApps.Contains($entry.Id)
            [void]$list.Items.Add($entry, $checked)
        }
    }
    finally {
        $list.EndUpdate()
        $script:Updating = $wasUpdating
    }
}

function Update-GuiUninstallDetails {
    if (-not $script:Ui.ContainsKey('UninstallDetailsLabel')) { return }
    $selected = $null
    if ($script:Ui.ContainsKey('UninstallAppsList') -and $script:Ui.UninstallAppsList.SelectedItem) {
        $selected = $script:Ui.UninstallAppsList.SelectedItem
    }
    if (-not $selected) {
        $script:Ui.UninstallDetailsLabel.Text = "Click 'Scan PC' to discover Win32, Scoop, and Microsoft Store apps installed on this machine.`r`n`r`nSelect any app to inspect its publisher, install location, and permission scope. Preview uninstall before applying removal."
        return
    }
    $ver = if ($selected.Version) { $selected.Version } else { 'n/a' }
    $pub = if ($selected.Publisher) { $selected.Publisher } else { 'Unknown' }
    $loc = if ($selected.InstallLocation) { $selected.InstallLocation } else { '(managed by installer / store)' }
    $scopeNote = if ($selected.Scope -eq 'Machine') { 'Machine (requires administrator)' } else { 'Current user' }
    $script:Ui.UninstallDetailsLabel.Text = "Name:      $($selected.Name)`r`nSource:    $($selected.Source)  |  Version: $ver`r`nPublisher: $pub`r`nScope:     $scopeNote`r`nLocation:  $loc"
}

function Invoke-GuiUninstallScan {
    if (-not $script:Ui.ContainsKey('UninstallAppsList')) { return }
    if ($script:Ui.ContainsKey('UninstallScanButton')) {
        $script:Ui.UninstallScanButton.Text = 'Scanning...'
        $script:Ui.UninstallScanButton.Enabled = $false
    }
    try {
        $items = @(Get-InstalledAppInventory)
        $catalog = [System.Collections.Generic.List[pscustomobject]]::new()
        $validIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $items) {
            $verPart = if ($item.Version) { " $($item.Version)" } else { '' }
            $adminTag = if ($item.Scope -eq 'Machine') { ' [Admin]' } else { '' }
            $entry = [pscustomobject]@{
                Id              = $item.Id
                Name            = $item.Name
                Version         = $item.Version
                Publisher       = $item.Publisher
                Source          = $item.Source
                Scope           = $item.Scope
                InstallLocation = $item.InstallLocation
                DisplayText     = "$($item.Name)$verPart  [$($item.Source)]$adminTag"
            }
            $catalog.Add($entry)
            [void]$validIds.Add($item.Id)
        }
        $script:Ui.UninstallCatalog = $catalog.ToArray()
        for ($i = $script:Ui.UninstallSelectedApps.Count - 1; $i -ge 0; $i--) {
            if (-not $validIds.Contains($script:Ui.UninstallSelectedApps[$i])) {
                $script:Ui.UninstallSelectedApps.RemoveAt($i)
            }
        }
        if ($script:Ui.ContainsKey('UninstallScanButton')) {
            $script:Ui.UninstallScanButton.Text = "Rescan ($($catalog.Count))"
        }
        Update-GuiUninstallAppList
        Update-GuiUninstallDetails
        Update-GuiPreview
    }
    finally {
        if ($script:Ui.ContainsKey('UninstallScanButton')) {
            $script:Ui.UninstallScanButton.Enabled = -not $script:Running
        }
    }
}

function New-GuiUninstallPanel {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = [System.Windows.Forms.Panel]::new()
    $panel.Name = 'UninstallGroup'
    $panel.Dock = 'Fill'
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Padding = [System.Windows.Forms.Padding]::new(12)

    $grid = [System.Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.RowCount = 1
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 56))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 44))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $panel.Controls.Add($grid)

    # Left column: scan/search bar + installed apps checklist + selection buttons
    $left = [System.Windows.Forms.TableLayoutPanel]::new()
    $left.Dock = 'Fill'
    $left.ColumnCount = 1
    $left.RowCount = 4
    $left.Margin = [System.Windows.Forms.Padding]::new(0, 0, 12, 0)
    [void]$left.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 32))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 40))
    $grid.Controls.Add($left, 0, 0)

    $header = [System.Windows.Forms.TableLayoutPanel]::new()
    $header.Dock = 'Fill'
    $header.AutoSize = $true
    $header.ColumnCount = 2
    $header.RowCount = 1
    $header.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    [void]$header.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 58))
    [void]$header.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 42))
    [void]$header.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    $left.Controls.Add($header, 0, 0)

    $title = [System.Windows.Forms.Label]::new()
    $title.Name = 'UninstallAppsTitle'
    $title.Text = 'Installed apps on this PC'
    $title.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $title.AutoSize = $true
    $title.Dock = 'Left'
    $header.Controls.Add($title, 0, 0)

    $selLabel = [System.Windows.Forms.Label]::new()
    $selLabel.Name = 'UninstallSelectionLabel'
    $selLabel.TextAlign = 'MiddleRight'
    $selLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $selLabel.ForeColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $selLabel.Dock = 'Fill'
    $selLabel.Text = '0 / 0 apps selected'
    $script:Ui.UninstallSelectionLabel = $selLabel
    $header.Controls.Add($selLabel, 1, 0)

    $filterRow = [System.Windows.Forms.TableLayoutPanel]::new()
    $filterRow.Dock = 'Fill'
    $filterRow.ColumnCount = 3
    $filterRow.RowCount = 1
    $filterRow.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    [void]$filterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$filterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Absolute, 80))
    [void]$filterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$filterRow.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $left.Controls.Add($filterRow, 0, 1)

    $searchBox = [System.Windows.Forms.TextBox]::new()
    $searchBox.Name = 'UninstallSearchBox'
    $searchBox.Dock = 'Fill'
    $searchBox.BorderStyle = 'FixedSingle'
    $searchBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $searchBox.PlaceholderText = 'Search installed apps by name, publisher...'
    $searchBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 6, 0)
    $searchBox.Add_TextChanged({ Update-GuiUninstallAppList })
    $script:Ui.UninstallSearchBox = $searchBox
    $filterRow.Controls.Add($searchBox, 0, 0)

    $sourceBox = [System.Windows.Forms.ComboBox]::new()
    $sourceBox.Name = 'UninstallSourceBox'
    $sourceBox.DropDownStyle = 'DropDownList'
    $sourceBox.Dock = 'Fill'
    $sourceBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $sourceBox.Margin = [System.Windows.Forms.Padding]::new(0, 1, 6, 0)
    foreach ($src in @('All', 'Win32', 'Scoop', 'Store')) { [void]$sourceBox.Items.Add($src) }
    $sourceBox.SelectedIndex = 0
    $sourceBox.Add_SelectedIndexChanged({ Update-GuiUninstallAppList })
    $script:Ui.UninstallSourceBox = $sourceBox
    $filterRow.Controls.Add($sourceBox, 1, 0)

    $scanBtn = [System.Windows.Forms.Button]::new()
    $scanBtn.Name = 'UninstallScanButton'
    $scanBtn.Text = 'Scan PC'
    $scanBtn.Size = [System.Drawing.Size]::new(104, 24)
    $scanBtn.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $scanBtn.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    Set-GuiButtonStyle -Button $scanBtn -Variant 'Secondary'
    $scanBtn.Font = [System.Drawing.Font]::new('Segoe UI', 8.25)
    $scanBtn.Add_Click({ Invoke-GuiUninstallScan })
    $script:Ui.UninstallScanButton = $scanBtn
    $filterRow.Controls.Add($scanBtn, 2, 0)

    $script:Ui.UninstallSelectedApps = [System.Collections.Generic.List[string]]::new()
    $script:Ui.UninstallCatalog = @()

    $appsList = [System.Windows.Forms.CheckedListBox]::new()
    $appsList.Name = 'UninstallAppsList'
    $appsList.Dock = 'Fill'
    $appsList.IntegralHeight = $false
    $appsList.BorderStyle = 'FixedSingle'
    $appsList.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $appsList.CheckOnClick = $true
    $appsList.DisplayMember = 'DisplayText'
    $script:Ui.UninstallAppsList = $appsList
    $appsList.Add_ItemCheck({
        param($sender, $eventArgs)
        if ($script:Updating) { return }
        $id = [string]$sender.Items[$eventArgs.Index].Id
        if ($eventArgs.NewValue -eq [System.Windows.Forms.CheckState]::Checked) {
            if (-not $script:Ui.UninstallSelectedApps.Contains($id)) { $script:Ui.UninstallSelectedApps.Add($id) }
        } else { [void]$script:Ui.UninstallSelectedApps.Remove($id) }
        Update-GuiPreview
    })
    $appsList.Add_SelectedIndexChanged({ Update-GuiUninstallDetails })
    $left.Controls.Add($appsList, 0, 2)

    $leftBtns = [System.Windows.Forms.FlowLayoutPanel]::new()
    $leftBtns.Dock = 'Fill'
    $leftBtns.FlowDirection = 'LeftToRight'
    $leftBtns.WrapContents = $false
    $leftBtns.Padding = [System.Windows.Forms.Padding]::new(0, 6, 0, 0)
    $left.Controls.Add($leftBtns, 0, 3)

    $selAllBtn = [System.Windows.Forms.Button]::new()
    $selAllBtn.Name = 'UninstallSelectVisibleButton'
    $selAllBtn.Text = 'Select visible'
    $selAllBtn.Size = [System.Drawing.Size]::new(114, 28)
    $selAllBtn.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    Set-GuiButtonStyle -Button $selAllBtn -Variant 'Secondary'
    $selAllBtn.Add_Click({
        for ($i = 0; $i -lt $script:Ui.UninstallAppsList.Items.Count; $i++) { $script:Ui.UninstallAppsList.SetItemChecked($i, $true) }
    })

    $clearBtn = [System.Windows.Forms.Button]::new()
    $clearBtn.Name = 'UninstallClearButton'
    $clearBtn.Text = 'Clear selection'
    $clearBtn.Size = [System.Drawing.Size]::new(124, 28)
    $clearBtn.Margin = [System.Windows.Forms.Padding]::new(0)
    Set-GuiButtonStyle -Button $clearBtn -Variant 'Secondary'
    $clearBtn.Add_Click({
        $script:Ui.UninstallSelectedApps.Clear()
        Update-GuiUninstallAppList
        Update-GuiPreview
    })

    $script:Ui.UninstallSelectVisibleButton = $selAllBtn
    $script:Ui.UninstallClearButton = $clearBtn
    $leftBtns.Controls.Add($selAllBtn)
    $leftBtns.Controls.Add($clearBtn)

    # Right column: clean removal options + selected app details / safety card
    $right = [System.Windows.Forms.TableLayoutPanel]::new()
    $right.Dock = 'Fill'
    $right.ColumnCount = 1
    $right.RowCount = 4
    $right.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$right.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($right, 1, 0)

    $optTitle = [System.Windows.Forms.Label]::new()
    $optTitle.Name = 'UninstallOptionsTitle'
    $optTitle.Text = 'Clean removal options'
    $optTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $optTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optTitle.AutoSize = $true
    $optTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $right.Controls.Add($optTitle, 0, 0)

    $cleanBox = [System.Windows.Forms.CheckBox]::new()
    $cleanBox.Name = 'UninstallCleanLeftoversBox'
    $cleanBox.UseMnemonic = $false
    $cleanBox.Text = 'Delete leftover files & app data (purge)'
    $cleanBox.Checked = $true
    $cleanBox.AutoSize = $true
    $cleanBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $cleanBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($cleanBox, 0, 1)
    $script:Ui.UninstallCleanLeftoversBox = $cleanBox

    $restoreBox = [System.Windows.Forms.CheckBox]::new()
    $restoreBox.Name = 'UninstallRestorePointBox'
    $restoreBox.Text = 'Try to create a restore point (admin)'
    $restoreBox.Checked = $false
    $restoreBox.AutoSize = $true
    $restoreBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $restoreBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($restoreBox, 0, 2)
    $script:Ui.UninstallRestorePointBox = $restoreBox

    $detailsCard = [System.Windows.Forms.Panel]::new()
    $detailsCard.Name = 'UninstallDetailsCard'
    $detailsCard.Dock = 'Fill'
    $detailsCard.BackColor = [System.Drawing.Color]::FromArgb(255, 251, 235)
    $detailsCard.BorderStyle = 'FixedSingle'
    $detailsCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $detailsCard.Margin = [System.Windows.Forms.Padding]::new(0, 8, 0, 0)
    $right.Controls.Add($detailsCard, 0, 3)

    $detailsLabel = [System.Windows.Forms.Label]::new()
    $detailsLabel.Name = 'UninstallDetailsLabel'
    $detailsLabel.UseMnemonic = $false
    $detailsLabel.Dock = 'Fill'
    $detailsLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $detailsLabel.ForeColor = [System.Drawing.Color]::FromArgb(120, 53, 15)
    $script:Ui.UninstallDetailsLabel = $detailsLabel
    $detailsCard.Controls.Add($detailsLabel)
    Update-GuiUninstallDetails

    return $panel
}

function Update-GuiTweakStatus {
    if (-not $script:Ui.ContainsKey('TweakStatusLabel')) { return }
    $readReg = {
        param([string] $Path, [string] $Name)
        try {
            $item = Get-Item -LiteralPath $Path -ErrorAction Stop
            return $item.GetValue($Name, $null)
        }
        catch { return $null }
    }
    $minAnim  = & $readReg 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate'
    $taskbar  = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations'
    $transp   = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'
    $recent   = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowRecent'
    $track    = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_TrackDocs'
    $adInfo   = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled'
    $tailored = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled'

    $animDisabled = ($minAnim -eq '0') -and ($taskbar -eq 0)
    $animState    = if ($animDisabled) { 'Off' } else { 'On' }
    $transpState  = if ($transp -eq 0) { 'Off' } else { 'On' }
    $recentState  = if ($recent -eq 0 -and $track -eq 0) { 'Off' } else { 'On' }
    $adsState     = if ($adInfo -eq 0 -and $tailored -eq 0) { 'Off' } else { 'On' }

    $script:Ui.TweakStatusLabel.Text = "Anim: $animState  |  Transp: $transpState  |  Recent: $recentState  |  Ads/Track: $adsState"
    $script:Ui.TweakStatusLabel.ForeColor = if ($animDisabled) {
        [System.Drawing.Color]::FromArgb(21, 128, 61)
    } else {
        [System.Drawing.Color]::FromArgb(51, 65, 85)
    }
}

function New-GuiTweakPanel {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = [System.Windows.Forms.Panel]::new()
    $panel.Name = 'TweaksGroup'
    $panel.Dock = 'Fill'
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Padding = [System.Windows.Forms.Padding]::new(14, 12, 14, 10)

    $grid = [System.Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.RowCount = 1
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 52))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 48))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $panel.Controls.Add($grid)

    # Left column: current status + what gets disabled
    $left = [System.Windows.Forms.TableLayoutPanel]::new()
    $left.Dock = 'Fill'
    $left.ColumnCount = 1
    $left.RowCount = 3
    $left.Margin = [System.Windows.Forms.Padding]::new(0, 0, 14, 0)
    [void]$left.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 44))
    [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($left, 0, 0)

    $leftTitle = [System.Windows.Forms.Label]::new()
    $leftTitle.Name = 'TweakOverviewTitle'
    $leftTitle.UseMnemonic = $false
    $leftTitle.Text = 'Windows performance & privacy status'
    $leftTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $leftTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $leftTitle.AutoSize = $true
    $leftTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $left.Controls.Add($leftTitle, 0, 0)

    $statusCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $statusCard.Name = 'TweakStatusCard'
    $statusCard.Dock = 'Fill'
    $statusCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $statusCard.BorderStyle = 'FixedSingle'
    $statusCard.Padding = [System.Windows.Forms.Padding]::new(10, 4, 8, 4)
    $statusCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 8)
    $statusCard.ColumnCount = 2
    $statusCard.RowCount = 1
    [void]$statusCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$statusCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$statusCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $left.Controls.Add($statusCard, 0, 1)

    $statusLbl = [System.Windows.Forms.Label]::new()
    $statusLbl.Name = 'TweakStatusLabel'
    $statusLbl.UseMnemonic = $false
    $statusLbl.Dock = 'Fill'
    $statusLbl.TextAlign = 'MiddleLeft'
    $statusLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $script:Ui.TweakStatusLabel = $statusLbl
    $statusCard.Controls.Add($statusLbl, 0, 0)

    $refreshBtn = [System.Windows.Forms.Button]::new()
    $refreshBtn.Name = 'TweakRefreshButton'
    $refreshBtn.Text = 'Refresh'
    $refreshBtn.Size = [System.Drawing.Size]::new(74, 24)
    $refreshBtn.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $refreshBtn.Margin = [System.Windows.Forms.Padding]::new(6, 0, 0, 0)
    Set-GuiButtonStyle -Button $refreshBtn -Variant 'Secondary'
    $refreshBtn.Font = [System.Drawing.Font]::new('Segoe UI', 8.25)
    $refreshBtn.Add_Click({ Update-GuiTweakStatus })
    $script:Ui.TweakRefreshButton = $refreshBtn
    $statusCard.Controls.Add($refreshBtn, 1, 0)

    $detailsCard = [System.Windows.Forms.Panel]::new()
    $detailsCard.Name = 'TweakDetailsCard'
    $detailsCard.Dock = 'Fill'
    $detailsCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $detailsCard.BorderStyle = 'FixedSingle'
    $detailsCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $left.Controls.Add($detailsCard, 0, 2)

    $detailsLbl = [System.Windows.Forms.Label]::new()
    $detailsLbl.Name = 'TweakDetailsLabel'
    $detailsLbl.UseMnemonic = $false
    $detailsLbl.Dock = 'Fill'
    $detailsLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $detailsLbl.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $detailsLbl.Text = "Optimizes Windows 11 speed and blocks built-in trackers & ads:`r`n`r`n  - Animations: window minimize/maximize, taskbar, Aero Peek, MenuShowDelay = 0`r`n  - Recent files: Explorer Home/Quick Access, Jump Lists & clears old shortcuts`r`n  - Ads & suggestions: Advertising ID, Start/Lock Screen/Settings/Explorer ads`r`n  - Trackers & telemetry: tailored diagnostics, feedback prompts, typing collection`r`n  - Machine policies & DiagTrack service: applied automatically when run as Admin"
    $detailsCard.Controls.Add($detailsLbl)

    # Right column: action mode + extra options + info card
    $right = [System.Windows.Forms.TableLayoutPanel]::new()
    $right.Dock = 'Fill'
    $right.ColumnCount = 1
    $right.RowCount = 3
    $right.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$right.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 174))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($right, 1, 0)

    $optTitle = [System.Windows.Forms.Label]::new()
    $optTitle.Name = 'TweakOptionsTitle'
    $optTitle.UseMnemonic = $false
    $optTitle.Text = 'Action & options'
    $optTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $optTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optTitle.AutoSize = $true
    $optTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $right.Controls.Add($optTitle, 0, 0)

    $optCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $optCard.Name = 'TweakOptionsCard'
    $optCard.Dock = 'Fill'
    $optCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $optCard.BorderStyle = 'FixedSingle'
    $optCard.Padding = [System.Windows.Forms.Padding]::new(12, 6, 12, 6)
    $optCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 8)
    $optCard.ColumnCount = 1
    $optCard.RowCount = 6
    [void]$optCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    for ($r = 0; $r -lt 6; $r++) {
        [void]$optCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 25))
    }
    $right.Controls.Add($optCard, 0, 1)

    $disableRadio = [System.Windows.Forms.RadioButton]::new()
    $disableRadio.Name = 'TweakDisableRadio'
    $disableRadio.Text = 'Disable Windows animations & selected privacy tweaks'
    $disableRadio.UseMnemonic = $false
    $disableRadio.Checked = $true
    $disableRadio.AutoSize = $true
    $disableRadio.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $disableRadio.Font = [System.Drawing.Font]::new('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $disableRadio.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $disableRadio.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($disableRadio, 0, 0)
    $script:Ui.TweakDisableRadio = $disableRadio

    $restoreRadio = [System.Windows.Forms.RadioButton]::new()
    $restoreRadio.Name = 'TweakRestoreRadio'
    $restoreRadio.Text = 'Restore Windows defaults for selected options'
    $restoreRadio.Checked = $false
    $restoreRadio.AutoSize = $true
    $restoreRadio.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $restoreRadio.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $restoreRadio.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($restoreRadio, 0, 1)
    $script:Ui.TweakRestoreRadio = $restoreRadio

    $recentBox = [System.Windows.Forms.CheckBox]::new()
    $recentBox.Name = 'TweakRecentFilesBox'
    $recentBox.UseMnemonic = $false
    $recentBox.Text = 'Recent files, Quick Access & Jump Lists (clears history)'
    $recentBox.Checked = $true
    $recentBox.AutoSize = $true
    $recentBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $recentBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($recentBox, 0, 2)
    $script:Ui.TweakRecentFilesBox = $recentBox

    $telemetryBox = [System.Windows.Forms.CheckBox]::new()
    $telemetryBox.Name = 'TweakTelemetryAdsBox'
    $telemetryBox.UseMnemonic = $false
    $telemetryBox.Text = 'Windows trackers, telemetry & ads (HKCU + Admin policies)'
    $telemetryBox.Checked = $true
    $telemetryBox.AutoSize = $true
    $telemetryBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $telemetryBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($telemetryBox, 0, 3)
    $script:Ui.TweakTelemetryAdsBox = $telemetryBox

    $transpBox = [System.Windows.Forms.CheckBox]::new()
    $transpBox.Name = 'TweakTransparencyBox'
    $transpBox.Text = 'Transparency effects (Acrylic / Mica)'
    $transpBox.AutoSize = $true
    $transpBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $transpBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($transpBox, 0, 4)
    $script:Ui.TweakTransparencyBox = $transpBox

    $restartBox = [System.Windows.Forms.CheckBox]::new()
    $restartBox.Name = 'TweakRestartExplorerBox'
    $restartBox.Text = 'Restart Windows Explorer after applying'
    $restartBox.AutoSize = $true
    $restartBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $restartBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($restartBox, 0, 5)
    $script:Ui.TweakRestartExplorerBox = $restartBox

    $infoCard = [System.Windows.Forms.Panel]::new()
    $infoCard.Name = 'TweakInfoCard'
    $infoCard.Dock = 'Fill'
    $infoCard.BackColor = [System.Drawing.Color]::FromArgb(239, 246, 255)
    $infoCard.BorderStyle = 'FixedSingle'
    $infoCard.Padding = [System.Windows.Forms.Padding]::new(12, 8, 12, 8)
    $right.Controls.Add($infoCard, 0, 2)

    $infoLbl = [System.Windows.Forms.Label]::new()
    $infoLbl.Name = 'TweakInfoHint'
    $infoLbl.Dock = 'Fill'
    $infoLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $infoLbl.ForeColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
    $infoLbl.Text = "Per-user settings (HKCU) apply without administrator rights. Run as Administrator to also apply machine-wide telemetry policies and disable DiagTrack. All tweaks are reversible."
    $infoCard.Controls.Add($infoLbl)

    Update-GuiTweakStatus
    return $panel
}

function New-GuiDebloatPanel {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = [System.Windows.Forms.Panel]::new()
    $panel.Name = 'DebloatGroup'
    $panel.Dock = 'Fill'
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Padding = [System.Windows.Forms.Padding]::new(12)

    $grid = [System.Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.RowCount = 1
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 44))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 56))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $panel.Controls.Add($grid)

    # Left column: 42-app checklist + search/scan + selection actions
    $leftColumn = [System.Windows.Forms.TableLayoutPanel]::new()
    $leftColumn.Dock = 'Fill'
    $leftColumn.ColumnCount = 1
    $leftColumn.RowCount = 4
    $leftColumn.Margin = [System.Windows.Forms.Padding]::new(0, 0, 12, 0)
    [void]$leftColumn.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$leftColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$leftColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 32))
    [void]$leftColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$leftColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 40))
    $grid.Controls.Add($leftColumn, 0, 0)

    $leftHeader = [System.Windows.Forms.TableLayoutPanel]::new()
    $leftHeader.Dock = 'Fill'
    $leftHeader.AutoSize = $true
    $leftHeader.ColumnCount = 2
    $leftHeader.RowCount = 1
    $leftHeader.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    [void]$leftHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 58))
    [void]$leftHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 42))
    [void]$leftHeader.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    $leftColumn.Controls.Add($leftHeader, 0, 0)

    $appsTitle = [System.Windows.Forms.Label]::new()
    $appsTitle.Name = 'DebloatAppsTitle'
    $appsTitle.Text = 'Removable Windows apps'
    $appsTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $appsTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $appsTitle.AutoSize = $true
    $appsTitle.Dock = 'Left'
    $leftHeader.Controls.Add($appsTitle, 0, 0)

    $selectionLabel = [System.Windows.Forms.Label]::new()
    $selectionLabel.Name = 'DebloatSelectionLabel'
    $selectionLabel.TextAlign = 'MiddleRight'
    $selectionLabel.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $selectionLabel.ForeColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $selectionLabel.Dock = 'Fill'
    $script:Ui.DebloatSelectionLabel = $selectionLabel
    $leftHeader.Controls.Add($selectionLabel, 1, 0)

    $debloatFilterRow = [System.Windows.Forms.TableLayoutPanel]::new()
    $debloatFilterRow.Dock = 'Fill'
    $debloatFilterRow.ColumnCount = 3
    $debloatFilterRow.RowCount = 1
    $debloatFilterRow.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    [void]$debloatFilterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$debloatFilterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$debloatFilterRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$debloatFilterRow.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $leftColumn.Controls.Add($debloatFilterRow, 0, 1)

    $debloatSearchBox = [System.Windows.Forms.TextBox]::new()
    $debloatSearchBox.Name = 'DebloatSearchBox'
    $debloatSearchBox.Dock = 'Fill'
    $debloatSearchBox.BorderStyle = 'FixedSingle'
    $debloatSearchBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $debloatSearchBox.PlaceholderText = 'Filter apps...'
    $debloatSearchBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 6, 0)
    $debloatSearchBox.Add_TextChanged({ Update-GuiDebloatAppList })
    $script:Ui.DebloatSearchBox = $debloatSearchBox
    $debloatFilterRow.Controls.Add($debloatSearchBox, 0, 0)

    $installedOnlyBox = [System.Windows.Forms.CheckBox]::new()
    $installedOnlyBox.Name = 'DebloatInstalledOnlyBox'
    $installedOnlyBox.Text = 'Installed'
    $installedOnlyBox.AutoSize = $true
    $installedOnlyBox.Enabled = $false
    $installedOnlyBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $installedOnlyBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $installedOnlyBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 6, 0)
    $installedOnlyBox.Add_CheckedChanged({ Update-GuiDebloatAppList })
    $script:Ui.DebloatInstalledOnlyBox = $installedOnlyBox
    $debloatFilterRow.Controls.Add($installedOnlyBox, 1, 0)

    $scanButton = [System.Windows.Forms.Button]::new()
    $scanButton.Name = 'DebloatScanButton'
    $scanButton.Text = 'Scan PC'
    $scanButton.Size = [System.Drawing.Size]::new(86, 24)
    $scanButton.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $scanButton.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    Set-GuiButtonStyle -Button $scanButton -Variant 'Secondary'
    $scanButton.Font = [System.Drawing.Font]::new('Segoe UI', 8.25)
    $scanButton.Add_Click({ Update-GuiDebloatInstalledStatus })
    $script:Ui.DebloatScanButton = $scanButton
    $debloatFilterRow.Controls.Add($scanButton, 2, 0)

    $script:Ui.DebloatSelectedApps = [System.Collections.Generic.List[string]]::new()
    $script:Ui.DebloatCatalog = @(
        foreach ($app in (Get-DebloatAppCatalog)) {
            [pscustomobject]@{
                Key         = $app.Key
                Label       = $app.Label
                Pattern     = $app.Pattern
                Installed   = $false
                DisplayText = $app.Label
            }
        }
    )
    $appsList = [System.Windows.Forms.CheckedListBox]::new()
    $appsList.Name = 'DebloatAppsList'
    $appsList.Dock = 'Fill'
    $appsList.IntegralHeight = $false
    $appsList.BorderStyle = 'FixedSingle'
    $appsList.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $appsList.CheckOnClick = $true
    $appsList.DisplayMember = 'DisplayText'
    foreach ($app in $script:Ui.DebloatCatalog) { [void]$appsList.Items.Add($app, $false) }
    $script:Ui.DebloatAppsList = $appsList
    $appsList.Add_ItemCheck({
        param($sender, $eventArgs)
        if ($script:Updating) { return }
        $key = [string]$sender.Items[$eventArgs.Index].Key
        if ($eventArgs.NewValue -eq [System.Windows.Forms.CheckState]::Checked) {
            if (-not $script:Ui.DebloatSelectedApps.Contains($key)) { $script:Ui.DebloatSelectedApps.Add($key) }
        } else { [void]$script:Ui.DebloatSelectedApps.Remove($key) }
        Update-GuiPreview
    })
    $leftColumn.Controls.Add($appsList, 0, 2)

    $leftButtons = [System.Windows.Forms.FlowLayoutPanel]::new()
    $leftButtons.Dock = 'Fill'
    $leftButtons.FlowDirection = 'LeftToRight'
    $leftButtons.WrapContents = $false
    $leftButtons.Padding = [System.Windows.Forms.Padding]::new(0, 6, 0, 0)
    $leftColumn.Controls.Add($leftButtons, 0, 3)

    $allButton = [System.Windows.Forms.Button]::new()
    $allButton.Name = 'DebloatSelectAllButton'
    $allButton.Text = 'Select all apps'
    $allButton.Size = [System.Drawing.Size]::new(124, 28)
    $allButton.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    Set-GuiButtonStyle -Button $allButton -Variant 'Secondary'
    $allButton.Add_Click({
        for ($i = 0; $i -lt $script:Ui.DebloatAppsList.Items.Count; $i++) { $script:Ui.DebloatAppsList.SetItemChecked($i, $true) }
    })

    $clearButton = [System.Windows.Forms.Button]::new()
    $clearButton.Name = 'DebloatClearAppsButton'
    $clearButton.Text = 'Clear app selection'
    $clearButton.Size = [System.Drawing.Size]::new(140, 28)
    $clearButton.Margin = [System.Windows.Forms.Padding]::new(0)
    Set-GuiButtonStyle -Button $clearButton -Variant 'Secondary'
    $clearButton.Add_Click({
        for ($i = 0; $i -lt $script:Ui.DebloatAppsList.Items.Count; $i++) { $script:Ui.DebloatAppsList.SetItemChecked($i, $false) }
    })

    $script:Ui.DebloatSelectAllButton = $allButton
    $script:Ui.DebloatClearAppsButton = $clearButton
    $leftButtons.Controls.Add($allButton)
    $leftButtons.Controls.Add($clearButton)

    # Right column: optional Windows changes + scope notice card
    $rightColumn = [System.Windows.Forms.TableLayoutPanel]::new()
    $rightColumn.Dock = 'Fill'
    $rightColumn.ColumnCount = 1
    $rightColumn.RowCount = 3
    $rightColumn.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$rightColumn.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$rightColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$rightColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$rightColumn.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($rightColumn, 1, 0)

    $optionsTitle = [System.Windows.Forms.Label]::new()
    $optionsTitle.Name = 'DebloatOptionsTitle'
    $optionsTitle.UseMnemonic = $false
    $optionsTitle.Text = 'Optional Windows changes & policies'
    $optionsTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $optionsTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optionsTitle.AutoSize = $true
    $optionsTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 8)
    $rightColumn.Controls.Add($optionsTitle, 0, 0)

    $optionsGrid = [System.Windows.Forms.TableLayoutPanel]::new()
    $optionsGrid.Dock = 'Top'
    $optionsGrid.AutoSize = $true
    $optionsGrid.ColumnCount = 2
    $optionsGrid.RowCount = 4
    $optionsGrid.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 12)
    [void]$optionsGrid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$optionsGrid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    for ($r = 0; $r -lt 4; $r++) {
        [void]$optionsGrid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    }
    $rightColumn.Controls.Add($optionsGrid, 0, 1)

    $choices = @(
        @{ Key = 'All'; Text = 'All optional app / policy cleanup' }
        @{ Key = 'IncludeXbox'; Text = 'Remove Xbox / gaming apps' }
        @{ Key = 'IncludePhoneLink'; Text = 'Remove Phone Link' }
        @{ Key = 'RemoveOneDrive'; Text = 'Uninstall OneDrive (admin)' }
        @{ Key = 'DisableCopilot'; Text = 'Disable Copilot policy / button' }
        @{ Key = 'DisableWidgets'; Text = 'Hide Widgets button' }
        @{ Key = 'DisableBingSearch'; Text = 'Disable Bing search suggestions' }
        @{ Key = 'CreateRestorePoint'; Text = 'Try to create a restore point' }
    )
    $script:Ui.DebloatOptions = @{}
    for ($index = 0; $index -lt $choices.Count; $index++) {
        $choice = $choices[$index]
        $checkBox = [System.Windows.Forms.CheckBox]::new()
        $checkBox.Name = 'Debloat' + $choice.Key + 'Box'
        $checkBox.Text = $choice.Text
        $checkBox.AutoSize = $true
        $checkBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
        $checkBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
        $checkBox.TabIndex = $index
        $checkBox.Add_CheckedChanged({ Update-GuiPreview })
        $column = $index % 2
        $row = [int][math]::Floor($index / 2)
        $optionsGrid.Controls.Add($checkBox, $column, $row)
        $script:Ui.DebloatOptions[$choice.Key] = $checkBox
    }

    $scopeCard = [System.Windows.Forms.Panel]::new()
    $scopeCard.Name = 'DebloatScopeCard'
    $scopeCard.Dock = 'Fill'
    $scopeCard.BackColor = [System.Drawing.Color]::FromArgb(255, 251, 235)
    $scopeCard.BorderStyle = 'FixedSingle'
    $scopeCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $rightColumn.Controls.Add($scopeCard, 0, 2)

    $hint = [System.Windows.Forms.Label]::new()
    $hint.Name = 'DebloatScopeHint'
    $hint.Dock = 'Fill'
    $hint.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $hint.ForeColor = [System.Drawing.Color]::FromArgb(120, 53, 15)
    # Initialize before the conditional so StrictMode never sees an unbound
    # local when this panel is built from a fresh GUI session.
    $scope = ''
    $scope = if ($script:IsAdmin) {
        'Scope: all accounts + future accounts when supported; may fall back to current user. Policies: current user.'
    } else {
        'Scope: current user only; provisioned apps remain. OneDrive removal requires administrator rights.'
    }
    $hint.Text = "$scope`r`n`r`nAll applies to optional groups/policies only; it excludes the app checklist, OneDrive and restore-point creation. Preview changes before applying cleanup.`r`nA restore point is best-effort. Stopping cleanup does not undo changes already made."
    $scopeCard.Controls.Add($hint)
    return $panel
}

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
        foreach ($name in @('DebloatAppsList', 'DebloatSelectAllButton', 'DebloatClearAppsButton', 'DebloatSearchBox', 'DebloatScanButton', 'BackupNeovimBox', 'BackupTerminalBox', 'BackupVSCodeBox', 'BackupGitBox', 'BackupDestinationBox', 'BackupBrowseButton', 'BackupMirrorBox', 'PreviewBackupButton', 'DoctorUpdateScoopBox', 'DoctorCleanupScoopBox', 'UninstallAppsList', 'UninstallSearchBox', 'UninstallSourceBox', 'UninstallScanButton', 'UninstallSelectVisibleButton', 'UninstallClearButton', 'UninstallCleanLeftoversBox', 'UninstallRestorePointBox', 'ApplyUninstallButton', 'TweakDisableRadio', 'TweakRestoreRadio', 'TweakRecentFilesBox', 'TweakTelemetryAdsBox', 'TweakTransparencyBox', 'TweakRestartExplorerBox', 'TweakRefreshButton', 'PreviewTweakButton')) {
            if ($script:Ui.ContainsKey($name)) { $script:Ui[$name].Enabled = -not $Busy }
        }
        $script:Ui.ApplyDebloatButton.Enabled = -not $Busy
        foreach ($box in $script:Ui.DebloatOptions.Values) { $box.Enabled = -not $Busy }
    }
    $script:Ui.RunButton.Enabled = -not $Busy
    $script:Ui.CancelButton.Enabled = $Busy
    foreach ($name in @('PresetBox', 'SkipScoopBox', 'SkipAppsBox', 'SkipConfigBox', 'InstallScoopBox', 'RestoreConfigBox')) {
        if ($script:Ui.ContainsKey($name) -and $script:Ui[$name]) { $script:Ui[$name].Enabled = -not $Busy }
    }
    if ($script:Ui.ContainsKey('SymlinkConfigBox') -and $script:Ui.SymlinkConfigBox) {
        $canSymlink = if ($script:Ui.ContainsKey('RestoreConfigBox') -and $script:Ui.RestoreConfigBox) {
            (-not $Busy) -and $script:Ui.RestoreConfigBox.Checked
        } else {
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
        $tweakButtonText = if ($script:Ui.ContainsKey('TweakRestoreRadio') -and $script:Ui.TweakRestoreRadio.Checked) { '&Restore animations' } else { '&Disable animations' }
        $script:Ui.RunButton.Text = if ($isDebloat) { '&Preview cleanup' } elseif ($isBackup) { '&Start backup' } elseif ($isDoctor) { '&Run doctor' } elseif ($isUninstall) { '&Preview uninstall' } elseif ($isTweaks) { $tweakButtonText } else { '&Start install' }
        $script:Ui.AdminBanner.Visible = $script:IsAdmin -and ($tabIndex -eq 0)
        $script:Ui.RelaunchButton.Visible = $script:IsAdmin -and ($tabIndex -eq 0)
        if ($script:Ui.ContainsKey('AdminStrip')) {
            $script:Ui.AdminStrip.Visible = $script:Ui.AdminBanner.Visible
        }
    }
    if ($isTweaks) {
        $target = Join-Path (Split-Path $script:InstallScript -Parent) 'tweaks.ps1'
        $action = if ($script:Ui.ContainsKey('TweakRestoreRadio') -and $script:Ui.TweakRestoreRadio.Checked) { 'RestoreAnimations' } else { 'DisableAnimations' }
        $transparency = $script:Ui.ContainsKey('TweakTransparencyBox') -and $script:Ui.TweakTransparencyBox.Checked
        $recentFiles = $script:Ui.ContainsKey('TweakRecentFilesBox') -and $script:Ui.TweakRecentFilesBox.Checked
        $telemetryAds = $script:Ui.ContainsKey('TweakTelemetryAdsBox') -and $script:Ui.TweakTelemetryAdsBox.Checked
        $restartExplorer = $script:Ui.ContainsKey('TweakRestartExplorerBox') -and $script:Ui.TweakRestartExplorerBox.Checked
        $plan = New-GuiTweakPlan -ScriptPath $target `
            -Action $action `
            -DisableTransparency:$transparency `
            -DisableRecentFiles:$recentFiles `
            -DisableTelemetryAds:$telemetryAds `
            -RestartExplorer:$restartExplorer
        $exists = Test-Path -LiteralPath $target
        $script:Ui.PreviewBox.Text = if ($exists) { $plan.CommandLine } else { "(missing) $target" }
        $script:Ui.PreviewBox.ForeColor = if ($exists) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::Red }
        $script:Ui.RunButton.Enabled = $exists -and (-not $script:Running)
        if ($script:Ui.ContainsKey('PreviewTweakButton')) {
            $script:Ui.PreviewTweakButton.Enabled = $exists -and (-not $script:Running)
        }
        $script:Preview = if ($exists) { $plan } else { $null }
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
        $plan = New-GuiDoctorPlan -ScriptPath $target `
            -UpdateScoop:$updateScoop `
            -CleanupScoop:$cleanupScoop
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
        [switch] $PreviewTweak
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
        $targetScript = $script:InstallScript
        $title = 'Confirm install'
        $promptText = "Run this command?`r`n`r`n$($plan.CommandLine)"
        if ($isTweaks) {
            $targetScript = $plan.ScriptPath
            if ($PreviewTweak) {
                $plan = New-GuiTweakPlan -ScriptPath $targetScript `
                    -Action $plan.Action `
                    -DisableTransparency:$plan.DisableTransparency `
                    -DisableRecentFiles:$plan.DisableRecentFiles `
                    -DisableTelemetryAds:$plan.DisableTelemetryAds `
                    -RestartExplorer:$plan.RestartExplorer `
                    -DryRun
                $title = 'Preview performance & privacy tweaks'
                $promptText = "Preview Windows animation, Recent files & privacy changes without modifying any settings?`r`n`r`n$($plan.CommandLine)"
            }
            else {
                $actionDesc = if ($plan.Action -eq 'RestoreAnimations') { 'Restore default Windows animations & selected privacy settings?' } else { 'Disable Windows UI animations & selected trackers/ads?' }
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
            $title = 'Run doctor'
            $promptText = "Run Windots Doctor & Maintenance?`r`n`r`n$($plan.CommandLine)"
        }
        elseif ($isUninstall) {
            $targetScript = $plan.ScriptPath
            if ($ApplyUninstall) {
                if ((-not $script:IsAdmin) -and $plan.CreateRestorePoint) {
                    [void](Show-GuiPrompt -Text 'Creating a System Restore point requires administrator rights. Open PowerShell as administrator and launch the GUI again, or clear the restore point option.' -Title 'Administrator required' -Buttons 'OK' -Icon 'Warning')
                    return
                }
                if (-not $script:IsAdmin -and $script:Ui.ContainsKey('UninstallCatalog')) {
                    $machineSelected = @($script:Ui.UninstallCatalog | Where-Object { $_.Scope -eq 'Machine' -and $plan.Apps -contains $_.Id })
                    if ($machineSelected.Count -gt 0) {
                        $names = ($machineSelected | ForEach-Object { $_.Name }) -join ', '
                        [void](Show-GuiPrompt -Text "The following machine-wide (HKLM) app(s) require administrator rights to uninstall:`r`n$names`r`n`r`nRelaunch the GUI from an elevated PowerShell window, or uncheck them to uninstall per-user apps only." -Title 'Administrator required' -Buttons 'OK' -Icon 'Warning')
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
                    [void](Show-GuiPrompt -Text 'OneDrive removal and restore-point creation require administrator rights. Close this window, open PowerShell as administrator and launch the GUI again, then preview the cleanup. Or clear these options to clean the current user.' -Title 'Administrator required' -Buttons OK -Icon Warning)
                    return
                }
                $plan = New-GuiDebloatPlan -ScriptPath $targetScript -Options $options -DryRun $false -SelectedApps $script:Ui.DebloatSelectedApps.ToArray()
                # Initialize before the StrictMode-sensitive conditional assignment.
                $scope = ''
                $scope = if ($script:IsAdmin) { 'all accounts and future accounts (when supported)' } else { 'the current user' }
                $title = 'Apply cleanup'
                $promptText = "Remove the selected apps for $($scope)? Registry policies affect the current user. $($script:Ui.DebloatSelectedApps.Count) app(s) selected from the checklist; optional groups/policies apply separately.`r`n`r`nPreview cleanup first to inspect the list. Stopping cannot undo changes. A restore point is best-effort; review the log for warnings.`r`n`r`n$($plan.CommandLine)"
            } else {
                $title = 'Preview cleanup'
                $promptText = "Inspect installed apps and show proposed changes. No apps or settings will be changed.`r`n`r`n$($plan.CommandLine)"
            }
        }
    }
    $answer = Show-GuiPrompt -Text $promptText -Title $title -Buttons 'YesNo' -Icon 'Question'
    if ($answer -ne 'Yes') { return }

    if ((-not $isDebloat) -and (-not $isBackup) -and (-not $isDoctor) -and (-not $isUninstall) -and (-not $isTweaks) -and $script:IsAdmin -and (-not $plan.SkipScoop)) {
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
    if ($script:IsAdmin -and (-not $isDebloat) -and (-not $isBackup) -and (-not $isDoctor) -and (-not $isUninstall) -and (-not $isTweaks)) {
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
        Kind        = if ($isDebloat) { 'Debloat' } elseif ($isBackup) { 'Backup' } elseif ($isDoctor) { 'Doctor' } elseif ($isUninstall) { 'Uninstall' } elseif ($isTweaks) { 'Tweaks' } else { 'Install' }
        DryRun      = if ($isDebloat -or $isBackup -or $isUninstall -or $isTweaks) { [bool]$plan.DryRun } else { $false }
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
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $form = [System.Windows.Forms.Form]::new()
    $form.Name = 'WindotsGuiForm'
    $form.Text = 'Windots - Windows Setup & Debloat'
    $form.StartPosition = 'CenterScreen'
    $form.Font = [System.Drawing.Font]::new('Segoe UI', 9.25)
    $form.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $form.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $form.ClientSize = [System.Drawing.Size]::new(1040, 808)
    $form.MinimumSize = [System.Drawing.Size]::new(900, 700)

    # Root vertical layout: header, optional admin strip, tabs, command/actions, log, status bar
    $root = [System.Windows.Forms.TableLayoutPanel]::new()
    $root.Name = 'RootLayout'
    $root.Dock = 'Fill'
    $root.ColumnCount = 1
    $root.RowCount = 6
    $root.Padding = [System.Windows.Forms.Padding]::new(0)
    $root.Margin = [System.Windows.Forms.Padding]::new(0)
    [void]$root.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 56))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 404))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$root.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    $form.Controls.Add($root)

    # --- 1. Header bar -----------------------------------------------------
    $headerBar = [System.Windows.Forms.TableLayoutPanel]::new()
    $headerBar.Name = 'HeaderBar'
    $headerBar.Dock = 'Fill'
    $headerBar.BackColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $headerBar.Padding = [System.Windows.Forms.Padding]::new(16, 8, 16, 8)
    $headerBar.Margin = [System.Windows.Forms.Padding]::new(0)
    $headerBar.ColumnCount = 2
    $headerBar.RowCount = 1
    [void]$headerBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$headerBar.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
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
    $root.Controls.Add($tabsHost, 0, 2)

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
    foreach ($profileName in $script:AppProfiles.Keys) { [void]$profileBox.Items.Add($profileName) }
    if ($profileBox.Items.Count -gt 0) { $profileBox.SelectedIndex = 0 }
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
        [void]$installAppsList.Items.Add($item, [bool]$entry.IsDefault)
        if ($entry.IsDefault) { $script:Ui.InstallSelectedApps.Add($entry.Spec) }
    }
    $script:Ui.InstallCatalog = $installCatalog.ToArray()
    $script:Ui.InstallAppsList = $installAppsList
    $installAppsList.Add_ItemCheck({
        param($sender, $eventArgs)
        if ($script:Updating) { return }
        $spec = [string]$sender.Items[$eventArgs.Index].Spec
        if ($eventArgs.NewValue -eq [System.Windows.Forms.CheckState]::Checked) {
            if (-not $script:Ui.InstallSelectedApps.Contains($spec)) { $script:Ui.InstallSelectedApps.Add($spec) }
        } else { [void]$script:Ui.InstallSelectedApps.Remove($spec) }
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
    $installScoopBox.Checked = $true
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
    $restoreConfigBox.Checked = $true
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
    $root.Controls.Add($commandWrap, 0, 3)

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
    $root.Controls.Add($logHost, 0, 4)

    $logTitle = [System.Windows.Forms.Label]::new()
    $logTitle.Name = 'LogTitleLabel'
    $logTitle.Text = 'Live output'
    $logTitle.Font = [System.Drawing.Font]::new('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $logTitle.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $logTitle.Dock = 'Top'
    $logTitle.Height = 20

    $logCard = [System.Windows.Forms.Panel]::new()
    $logCard.Name = 'LogCard'
    $logCard.Dock = 'Fill'
    $logCard.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    $logCard.Padding = [System.Windows.Forms.Padding]::new(10, 8, 10, 8)

    $logBox = [System.Windows.Forms.RichTextBox]::new()
    $logBox.Name = 'LogBox'
    $logBox.Dock = 'Fill'
    $logBox.BorderStyle = 'None'
    $logBox.Multiline = $true
    $logBox.ReadOnly = $true
    $logBox.WordWrap = $false
    $logBox.ScrollBars = 'Both'
    $logBox.DetectUrls = $false
    $logBox.HideSelection = $false
    $logBox.Font = [System.Drawing.Font]::new('Consolas', 9.5)
    $logBox.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    $logBox.ForeColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $logCard.Controls.Add($logBox)
    $logHost.Controls.Add($logCard)
    $logHost.Controls.Add($logTitle)

    # --- 6. Bottom status bar ----------------------------------------------
    $statusHost = [System.Windows.Forms.Panel]::new()
    $statusHost.Name = 'StatusBarHost'
    $statusHost.Dock = 'Fill'
    $statusHost.BackColor = [System.Drawing.Color]::White
    $statusHost.Margin = [System.Windows.Forms.Padding]::new(0)
    $root.Controls.Add($statusHost, 0, 5)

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
    $taskTabs.TabPages.Add($installTab)
    $taskTabs.TabPages.Add($debloatTab)
    $taskTabs.TabPages.Add($backupTab)
    $taskTabs.TabPages.Add($doctorTab)
    $taskTabs.TabPages.Add($uninstallTab)
    $taskTabs.TabPages.Add($tweaksTab)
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

$mainForm = New-WindotsForm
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
