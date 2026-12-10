# Secondary WinForms tab panel builders and async background scan helpers for windots-gui.ps1.

function Start-GuiBackgroundScan {
    param(
        [Parameter(Mandatory)][scriptblock] $Work,
        [Parameter(Mandatory)][scriptblock] $OnComplete,
        [object[]] $Arguments = @()
    )

    $ps = [powershell]::Create()
    [void]$ps.AddScript($Work)
    foreach ($arg in $Arguments) { [void]$ps.AddArgument($arg) }
    $handle = $ps.BeginInvoke()

    $poll = [System.Windows.Forms.Timer]::new()
    $poll.Interval = 120
    $poll.Tag = @{ Ps = $ps; Handle = $handle; OnComplete = $OnComplete }
    $poll.Add_Tick({
            param($sender, $eventArgs)
            $state = $sender.Tag
            if (-not $state.Handle.IsCompleted) { return }
            $sender.Stop()
            $result = @()
            try {
                $result = @($state.Ps.EndInvoke($state.Handle))
            }
            catch {
                $result = @()
            }
            finally {
                try { $state.Ps.Dispose() } catch { }
                try { $sender.Dispose() } catch { }
            }
            if ($script:Ui.ContainsKey('Form') -and $script:Ui.Form -and $script:Ui.Form.IsDisposed) { return }
            & $state.OnComplete $result
        })
    $poll.Start()
}

function Get-GuiInstalledAppxNames {
    $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        $packages = @(if ($script:IsAdmin) {
                Get-AppxPackage -AllUsers -ErrorAction Stop
            }
            else {
                Get-AppxPackage -ErrorAction Stop
            })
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

function Apply-GuiDebloatScanResult {
    param([AllowEmptyCollection()][string[]] $InstalledNames)

    if (-not $script:Ui.ContainsKey('DebloatCatalog')) { return }
    $installedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @($InstalledNames)) {
        if (-not [string]::IsNullOrWhiteSpace($name)) { [void]$installedSet.Add($name) }
    }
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
        $script:Ui.DebloatScanButton.Enabled = -not $script:Running
    }
    Update-GuiDebloatAppList
}

function Update-GuiDebloatInstalledStatus {
    param([switch] $Async)

    if (-not $script:Ui.ContainsKey('DebloatCatalog')) { return }
    if ($Async) {
        if ($script:Ui.ContainsKey('DebloatScanButton')) {
            $script:Ui.DebloatScanButton.Text = 'Scanning...'
            $script:Ui.DebloatScanButton.Enabled = $false
        }
        $work = {
            param([bool] $AsAdmin)
            try {
                $pkgs = if ($AsAdmin) { @(Get-AppxPackage -AllUsers -ErrorAction Stop) } else { @(Get-AppxPackage -ErrorAction Stop) }
                return @($pkgs | ForEach-Object { [string]$_.Name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            }
            catch { return @() }
        }
        Start-GuiBackgroundScan -Work $work -Arguments @([bool]$script:IsAdmin) -OnComplete {
            param($names)
            Apply-GuiDebloatScanResult -InstalledNames $names
        }
        return
    }

    $installedSet = Get-GuiInstalledAppxNames
    Apply-GuiDebloatScanResult -InstalledNames @($installedSet)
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
    for ($r = 0; $r -lt 5; $r++) {
        [void]$left.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    }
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
    $checkList.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $checkList.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $checkList.Text = "Running Doctor inspects your Windows dev environment without making changes:`r`n`r`n  - PowerShell 7 version & CurrentUser execution policy`r`n  - Stale or missing user PATH directories & dev env variables`r`n  - Core tools: scoop, winget, git, node, npm, python`r`n  - Editors, IDEs & Browser: VS Code, Sublime, Neovim, Antigravity, Edge`r`n  - Windows Startup apps audit (HKCU & HKLM Run keys)"
    $checkCard.Controls.Add($checkList)

    # Right column: Scoop, Winget & Edge maintenance actions
    $right = [System.Windows.Forms.TableLayoutPanel]::new()
    $right.Dock = 'Fill'
    $right.ColumnCount = 1
    $right.RowCount = 6
    $right.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$right.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 27))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 27))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 27))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 27))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($right, 1, 0)

    $maintTitle = [System.Windows.Forms.Label]::new()
    $maintTitle.Name = 'DoctorMaintTitle'
    $maintTitle.UseMnemonic = $false
    $maintTitle.Text = 'Optional maintenance & repair actions'
    $maintTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $maintTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $maintTitle.AutoSize = $true
    $maintTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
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

    $updateWingetBox = [System.Windows.Forms.CheckBox]::new()
    $updateWingetBox.Name = 'DoctorUpdateWingetBox'
    $updateWingetBox.UseMnemonic = $false
    $updateWingetBox.Text = 'Upgrade all Winget packages (winget upgrade --all)'
    $updateWingetBox.AutoSize = $true
    $updateWingetBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $updateWingetBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($updateWingetBox, 0, 3)
    $script:Ui.DoctorUpdateWingetBox = $updateWingetBox

    $reinstallEdgeBox = [System.Windows.Forms.CheckBox]::new()
    $reinstallEdgeBox.Name = 'DoctorReinstallEdgeBox'
    $reinstallEdgeBox.UseMnemonic = $false
    $reinstallEdgeBox.Text = 'Reinstall / repair Microsoft Edge (admin, clears locks)'
    $reinstallEdgeBox.AutoSize = $true
    $reinstallEdgeBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $reinstallEdgeBox.Add_CheckedChanged({ Update-GuiPreview })
    $right.Controls.Add($reinstallEdgeBox, 0, 4)
    $script:Ui.DoctorReinstallEdgeBox = $reinstallEdgeBox

    $maintCard = [System.Windows.Forms.Panel]::new()
    $maintCard.Name = 'DoctorMaintCard'
    $maintCard.Dock = 'Fill'
    $maintCard.BackColor = [System.Drawing.Color]::FromArgb(240, 253, 244)
    $maintCard.BorderStyle = 'FixedSingle'
    $maintCard.Padding = [System.Windows.Forms.Padding]::new(12, 10, 12, 10)
    $maintCard.Margin = [System.Windows.Forms.Padding]::new(0, 8, 0, 0)
    $right.Controls.Add($maintCard, 0, 5)

    $maintHint = [System.Windows.Forms.Label]::new()
    $maintHint.Name = 'DoctorMaintHint'
    $maintHint.Dock = 'Fill'
    $maintHint.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $maintHint.ForeColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
    $maintHint.Text = "By default, Doctor is read-only and safe to run at any time.`r`n`r`nUse the options above to update Scoop/Winget packages, reclaim disk space, or reinstall/repair Microsoft Edge (automatically verifies signature on fallback setup)."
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

function Apply-GuiUninstallScanResult {
    param([AllowEmptyCollection()][object[]] $Items)

    if (-not $script:Ui.ContainsKey('UninstallAppsList')) { return }
    $catalog = [System.Collections.Generic.List[pscustomobject]]::new()
    $validIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in @($Items)) {
        if ($null -eq $item) { continue }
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
        $script:Ui.UninstallScanButton.Enabled = -not $script:Running
    }
    Update-GuiUninstallAppList
    Update-GuiUninstallDetails
    Update-GuiPreview
}

function Invoke-GuiUninstallScan {
    param([switch] $Async)

    if (-not $script:Ui.ContainsKey('UninstallAppsList')) { return }
    if ($script:Ui.ContainsKey('UninstallScanButton')) {
        $script:Ui.UninstallScanButton.Text = 'Scanning...'
        $script:Ui.UninstallScanButton.Enabled = $false
    }

    if ($Async) {
        $invPath = Join-Path (Split-Path $script:InstallScript -Parent) 'app-inventory.ps1'
        $work = {
            param([string] $InventoryScript)
            . $InventoryScript
            return @(Get-InstalledAppInventory)
        }
        Start-GuiBackgroundScan -Work $work -Arguments @($invPath) -OnComplete {
            param($items)
            Apply-GuiUninstallScanResult -Items $items
        }
        return
    }

    try {
        $items = @(Get-InstalledAppInventory)
        Apply-GuiUninstallScanResult -Items $items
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
    $scanBtn.Add_Click({ Invoke-GuiUninstallScan -Async })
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
            }
            else { [void]$script:Ui.UninstallSelectedApps.Remove($id) }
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
    $minAnim = & $readReg 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate'
    $taskbar = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations'
    $transp = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'
    $recent = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowRecent'
    $track = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_TrackDocs'
    $adInfo = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled'
    $tailored = & $readReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled'

    $animDisabled = ($minAnim -eq '0') -and ($taskbar -eq 0)
    $animState = if ($animDisabled) { 'Off' } else { 'On' }
    $transpState = if ($transp -eq 0) { 'Off' } else { 'On' }
    $recentState = if ($recent -eq 0 -and $track -eq 0) { 'Off' } else { 'On' }
    $adsState = if ($adInfo -eq 0 -and $tailored -eq 0) { 'Off' } else { 'On' }

    $script:Ui.TweakStatusLabel.Text = "Anim: $animState  |  Transp: $transpState  |  Recent: $recentState  |  Ads/Track: $adsState"
    $script:Ui.TweakStatusLabel.ForeColor = if ($animDisabled) {
        [System.Drawing.Color]::FromArgb(21, 128, 61)
    }
    else {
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
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 48))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 52))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $panel.Controls.Add($grid)

    # Left column: current status + summary of tweaks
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
    $statusLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.25, [System.Drawing.FontStyle]::Bold)
    $script:Ui.TweakStatusLabel = $statusLbl
    $statusCard.Controls.Add($statusLbl, 0, 0)

    $refreshBtn = [System.Windows.Forms.Button]::new()
    $refreshBtn.Name = 'TweakRefreshButton'
    $refreshBtn.Text = 'Refresh'
    $refreshBtn.Size = [System.Drawing.Size]::new(68, 24)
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
    $detailsLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $detailsLbl.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $detailsLbl.Text = "Optimizes Windows 11 speed, privacy & Explorer usability:`r`n`r`n  - Animations: window minimize/maximize, taskbar, Aero Peek, MenuShowDelay = 0`r`n  - Recent files: Explorer Home/Quick Access, Jump Lists & clears old shortcuts`r`n  - Trackers & ads: Advertising ID, Start/Settings/Explorer ads (+ DiagTrack Admin)`r`n  - Classic Context Menu: restores full Windows 10 right-click menu on Win11`r`n  - Dev Explorer: show file extensions, show hidden files & open to This PC"
    $detailsCard.Controls.Add($detailsLbl)

    # Right column: action mode + 2 separate function cards (Animations vs Selected items) + info card
    $right = [System.Windows.Forms.TableLayoutPanel]::new()
    $right.Dock = 'Fill'
    $right.ColumnCount = 1
    $right.RowCount = 5
    $right.Margin = [System.Windows.Forms.Padding]::new(4, 0, 0, 0)
    [void]$right.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 58))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 112))
    [void]$right.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($right, 1, 0)

    $optTitle = [System.Windows.Forms.Label]::new()
    $optTitle.Name = 'TweakOptionsTitle'
    $optTitle.UseMnemonic = $false
    $optTitle.Text = 'Action & options'
    $optTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $optTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $optTitle.AutoSize = $true
    $optTitle.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    $right.Controls.Add($optTitle, 0, 0)

    $modeRow = [System.Windows.Forms.TableLayoutPanel]::new()
    $modeRow.Name = 'TweakModeRow'
    $modeRow.Dock = 'Fill'
    $modeRow.ColumnCount = 2
    $modeRow.RowCount = 1
    $modeRow.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 4)
    [void]$modeRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$modeRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$modeRow.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $right.Controls.Add($modeRow, 0, 1)

    $disableRadio = [System.Windows.Forms.RadioButton]::new()
    $disableRadio.Name = 'TweakDisableRadio'
    $disableRadio.Text = 'Apply selected tweaks'
    $disableRadio.UseMnemonic = $false
    $disableRadio.Checked = $true
    $disableRadio.AutoSize = $true
    $disableRadio.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $disableRadio.Font = [System.Drawing.Font]::new('Segoe UI', 8.75, [System.Drawing.FontStyle]::Bold)
    $disableRadio.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $disableRadio.Add_CheckedChanged({ Update-GuiPreview })
    $modeRow.Controls.Add($disableRadio, 0, 0)
    $script:Ui.TweakDisableRadio = $disableRadio

    $restoreRadio = [System.Windows.Forms.RadioButton]::new()
    $restoreRadio.Name = 'TweakRestoreRadio'
    $restoreRadio.Text = 'Restore Windows defaults'
    $restoreRadio.UseMnemonic = $false
    $restoreRadio.Checked = $false
    $restoreRadio.AutoSize = $true
    $restoreRadio.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $restoreRadio.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $restoreRadio.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $restoreRadio.Add_CheckedChanged({ Update-GuiPreview })
    $modeRow.Controls.Add($restoreRadio, 1, 0)
    $script:Ui.TweakRestoreRadio = $restoreRadio

    # Card 1: Animations & Visual effects (independent from Privacy/Explorer items)
    $animCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $animCard.Name = 'TweakAnimCard'
    $animCard.Dock = 'Fill'
    $animCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $animCard.BorderStyle = 'FixedSingle'
    $animCard.Padding = [System.Windows.Forms.Padding]::new(10, 4, 10, 4)
    $animCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $animCard.ColumnCount = 2
    $animCard.RowCount = 2
    [void]$animCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$animCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$animCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 18))
    [void]$animCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    $right.Controls.Add($animCard, 0, 2)

    $animHeader = [System.Windows.Forms.Label]::new()
    $animHeader.Name = 'TweakAnimHeader'
    $animHeader.UseMnemonic = $false
    $animHeader.Text = '1. Animations & visual effects'
    $animHeader.Font = [System.Drawing.Font]::new('Segoe UI', 8.25, [System.Drawing.FontStyle]::Bold)
    $animHeader.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $animHeader.AutoSize = $true
    $animHeader.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $animCard.Controls.Add($animHeader, 0, 0)
    $animCard.SetColumnSpan($animHeader, 2)

    $animBox = [System.Windows.Forms.CheckBox]::new()
    $animBox.Name = 'TweakAnimationsBox'
    $animBox.UseMnemonic = $false
    $animBox.Text = 'Windows UI animations'
    $animBox.Checked = $true
    $animBox.AutoSize = $true
    $animBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $animBox.Add_CheckedChanged({ Update-GuiPreview })
    $animCard.Controls.Add($animBox, 0, 1)
    $script:Ui.TweakAnimationsBox = $animBox

    $transpBox = [System.Windows.Forms.CheckBox]::new()
    $transpBox.Name = 'TweakTransparencyBox'
    $transpBox.UseMnemonic = $false
    $transpBox.Text = 'Transparency (Acrylic/Mica)'
    $transpBox.AutoSize = $true
    $transpBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $transpBox.Add_CheckedChanged({ Update-GuiPreview })
    $animCard.Controls.Add($transpBox, 1, 1)
    $script:Ui.TweakTransparencyBox = $transpBox

    # Card 2: Privacy & Explorer selected items (independent from Animations)
    $optCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $optCard.Name = 'TweakOptionsCard'
    $optCard.Dock = 'Fill'
    $optCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $optCard.BorderStyle = 'FixedSingle'
    $optCard.Padding = [System.Windows.Forms.Padding]::new(10, 4, 10, 4)
    $optCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $optCard.ColumnCount = 2
    $optCard.RowCount = 4
    [void]$optCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$optCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$optCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 18))
    [void]$optCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    [void]$optCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    [void]$optCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    $right.Controls.Add($optCard, 0, 3)

    $itemsHeader = [System.Windows.Forms.Label]::new()
    $itemsHeader.Name = 'TweakItemsHeader'
    $itemsHeader.UseMnemonic = $false
    $itemsHeader.Text = '2. Privacy & Explorer items (independent)'
    $itemsHeader.Font = [System.Drawing.Font]::new('Segoe UI', 8.25, [System.Drawing.FontStyle]::Bold)
    $itemsHeader.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $itemsHeader.AutoSize = $true
    $itemsHeader.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $optCard.Controls.Add($itemsHeader, 0, 0)
    $optCard.SetColumnSpan($itemsHeader, 2)

    $recentBox = [System.Windows.Forms.CheckBox]::new()
    $recentBox.Name = 'TweakRecentFilesBox'
    $recentBox.UseMnemonic = $false
    $recentBox.Text = 'Recent files & Jump Lists'
    $recentBox.Checked = $true
    $recentBox.AutoSize = $true
    $recentBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $recentBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($recentBox, 0, 1)
    $script:Ui.TweakRecentFilesBox = $recentBox

    $telemetryBox = [System.Windows.Forms.CheckBox]::new()
    $telemetryBox.Name = 'TweakTelemetryAdsBox'
    $telemetryBox.UseMnemonic = $false
    $telemetryBox.Text = 'Trackers, telemetry & ads'
    $telemetryBox.Checked = $true
    $telemetryBox.AutoSize = $true
    $telemetryBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $telemetryBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($telemetryBox, 1, 1)
    $script:Ui.TweakTelemetryAdsBox = $telemetryBox

    $classicMenuBox = [System.Windows.Forms.CheckBox]::new()
    $classicMenuBox.Name = 'TweakClassicMenuBox'
    $classicMenuBox.UseMnemonic = $false
    $classicMenuBox.Text = 'Classic right-click menu'
    $classicMenuBox.Checked = $false
    $classicMenuBox.AutoSize = $true
    $classicMenuBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $classicMenuBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($classicMenuBox, 0, 2)
    $script:Ui.TweakClassicMenuBox = $classicMenuBox

    $devExplorerBox = [System.Windows.Forms.CheckBox]::new()
    $devExplorerBox.Name = 'TweakDevExplorerBox'
    $devExplorerBox.UseMnemonic = $false
    $devExplorerBox.Text = 'Dev Explorer (ext / This PC)'
    $devExplorerBox.Checked = $false
    $devExplorerBox.AutoSize = $true
    $devExplorerBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $devExplorerBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($devExplorerBox, 1, 2)
    $script:Ui.TweakDevExplorerBox = $devExplorerBox

    $restartBox = [System.Windows.Forms.CheckBox]::new()
    $restartBox.Name = 'TweakRestartExplorerBox'
    $restartBox.UseMnemonic = $false
    $restartBox.Text = 'Restart Explorer after apply (needed for Classic menu)'
    $restartBox.AutoSize = $true
    $restartBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $restartBox.Add_CheckedChanged({ Update-GuiPreview })
    $optCard.Controls.Add($restartBox, 0, 3)
    $optCard.SetColumnSpan($restartBox, 2)
    $script:Ui.TweakRestartExplorerBox = $restartBox

    $infoCard = [System.Windows.Forms.Panel]::new()
    $infoCard.Name = 'TweakInfoCard'
    $infoCard.Dock = 'Fill'
    $infoCard.BackColor = [System.Drawing.Color]::FromArgb(239, 246, 255)
    $infoCard.BorderStyle = 'FixedSingle'
    $infoCard.Padding = [System.Windows.Forms.Padding]::new(10, 6, 10, 6)
    $right.Controls.Add($infoCard, 0, 4)

    $infoLbl = [System.Windows.Forms.Label]::new()
    $infoLbl.Name = 'TweakInfoHint'
    $infoLbl.Dock = 'Fill'
    $infoLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.25)
    $infoLbl.ForeColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
    $infoLbl.Text = "Animations (1) and Privacy/Explorer items (2) are independent — toggle either or both. Per-user (HKCU) tweaks need no Admin; run as Admin to also apply machine telemetry policies & DiagTrack."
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
    $scanButton.Add_Click({ Update-GuiDebloatInstalledStatus -Async })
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
            }
            else { [void]$script:Ui.DebloatSelectedApps.Remove($key) }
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
    $scope = ''
    $scope = if ($script:IsAdmin) {
        'Scope: all accounts + future accounts when supported; may fall back to current user. Policies: current user.'
    }
    else {
        'Scope: current user only; provisioned apps remain. OneDrive removal requires administrator rights.'
    }
    $hint.Text = "$scope`r`n`r`nAll applies to optional groups/policies only; it excludes the app checklist, OneDrive and restore-point creation. Preview changes before applying cleanup.`r`nA restore point is best-effort. Stopping cleanup does not undo changes already made."
    $scopeCard.Controls.Add($hint)
    return $panel
}

function Update-GuiBrowserDnsControls {
    $isRemoveEdge = $script:Ui.ContainsKey('BrowserRemoveEdgeRadio') -and $script:Ui.BrowserRemoveEdgeRadio.Checked
    if ($script:Ui.ContainsKey('BrowserPolicyLayout') -and $script:Ui.BrowserPolicyLayout) {
        $script:Ui.BrowserPolicyLayout.Visible = -not $isRemoveEdge
    }
    if ($script:Ui.ContainsKey('BrowserRemoveEdgeCard') -and $script:Ui.BrowserRemoveEdgeCard) {
        $script:Ui.BrowserRemoveEdgeCard.Visible = $isRemoveEdge
    }
    if ($script:Ui.ContainsKey('BrowserInfoCard') -and $script:Ui.BrowserInfoCard -and $script:Ui.ContainsKey('BrowserInfoHint') -and $script:Ui.BrowserInfoHint) {
        if ($isRemoveEdge) {
            $script:Ui.BrowserInfoCard.BackColor = [System.Drawing.Color]::FromArgb(254, 242, 242)
            $script:Ui.BrowserInfoHint.ForeColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
            $script:Ui.BrowserInfoHint.Text = 'Stops Edge processes, runs setup.exe --force-uninstall, removes Edge Appx/provisioned packages, services, scheduled tasks, leftovers, and blocks EdgeUpdate reinstall. Administrator rights required to uninstall (Preview removal -WhatIf runs safely without Admin).'
        }
        else {
            $script:Ui.BrowserInfoCard.BackColor = [System.Drawing.Color]::FromArgb(239, 246, 255)
            $script:Ui.BrowserInfoHint.ForeColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
            $script:Ui.BrowserInfoHint.Text = 'Uses official per-user HKCU policies (no Admin required; never touches bookmarks, passwords, or extensions). Supports optional Secure DNS (DoH) via Cloudflare, Google, Quad9, AdGuard, NextDNS, OpenDNS, or custom URL. Restart Edge/Chrome or reload edge://policy & chrome://policy.'
        }
    }

    if (-not $script:Ui.ContainsKey('BrowserDnsProviderBox') -or -not $script:Ui.ContainsKey('BrowserDnsCustomUrlBox')) { return }

    $edgeDns = $script:Ui.ContainsKey('BrowserDnsEdgeBox') -and $script:Ui.BrowserDnsEdgeBox.Checked
    $chromeDns = $script:Ui.ContainsKey('BrowserDnsChromeBox') -and $script:Ui.BrowserDnsChromeBox.Checked
    $dnsSelected = $edgeDns -or $chromeDns
    $isRestore = $script:Ui.ContainsKey('BrowserRestoreRadio') -and $script:Ui.BrowserRestoreRadio.Checked

    $selected = $script:Ui.BrowserDnsProviderBox.SelectedItem
    $providerKey = if ($selected -and $selected.PSObject.Properties['Key']) { [string]$selected.Key } else { 'Cloudflare' }
    $providerTemplate = if ($selected -and $selected.PSObject.Properties['Template']) { [string]$selected.Template } else { '' }
    $isCustom = ($providerKey -eq 'Custom')

    $canEditDns = (-not $script:Running) -and $dnsSelected -and (-not $isRestore)
    $script:Ui.BrowserDnsProviderBox.Enabled = $canEditDns
    $script:Ui.BrowserDnsCustomUrlBox.Enabled = $canEditDns
    $script:Ui.BrowserDnsCustomUrlBox.ReadOnly = (-not $isCustom)

    $displayUrl = if ($isRestore) {
        '(Restore mode removes DnsOverHttpsMode & DnsOverHttpsTemplates policies)'
    }
    elseif ($isCustom) {
        if ($script:Ui.ContainsKey('BrowserDnsCustomUrlDraft')) { [string]$script:Ui.BrowserDnsCustomUrlDraft } else { '' }
    }
    elseif (-not [string]::IsNullOrWhiteSpace($providerTemplate)) {
        $providerTemplate
    }
    elseif ($providerKey -eq 'Automatic') {
        '(automatic OS / ISP DoH upgrade; clears custom template)'
    }
    else {
        '(disables browser Secure DNS; clears custom template)'
    }

    $wasUpdating = $script:Updating
    $script:Updating = $true
    try {
        if ($script:Ui.BrowserDnsCustomUrlBox.Text -ne $displayUrl) {
            $script:Ui.BrowserDnsCustomUrlBox.Text = $displayUrl
        }
        $script:Ui.BrowserDnsCustomUrlBox.BackColor = if ($canEditDns -and $isCustom) {
            [System.Drawing.Color]::White
        }
        else {
            [System.Drawing.Color]::FromArgb(241, 245, 249)
        }
    }
    finally {
        $script:Updating = $wasUpdating
    }
}

function New-GuiBrowserDebloatPanel {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = [System.Windows.Forms.Panel]::new()
    $panel.Name = 'BrowserDebloatGroup'
    $panel.Dock = 'Fill'
    $panel.BackColor = [System.Drawing.Color]::White
    $panel.Padding = [System.Windows.Forms.Padding]::new(14, 8, 14, 8)

    $edgeInstalled = $false
    foreach ($p in @(
            (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
            (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'))) {
        if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p)) { $edgeInstalled = $true; break }
    }
    $chromeInstalled = $false
    foreach ($p in @(
            (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
            (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe'))) {
        if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p)) { $chromeInstalled = $true; break }
    }

    $outer = [System.Windows.Forms.TableLayoutPanel]::new()
    $outer.Dock = 'Fill'
    $outer.ColumnCount = 1
    $outer.RowCount = 3
    [void]$outer.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$outer.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    [void]$outer.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$outer.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 38))
    $panel.Controls.Add($outer)

    # Top mode bar: Apply vs Restore vs Uninstall Edge
    $modeRow = [System.Windows.Forms.FlowLayoutPanel]::new()
    $modeRow.Name = 'BrowserModeRow'
    $modeRow.Dock = 'Fill'
    $modeRow.FlowDirection = 'LeftToRight'
    $modeRow.WrapContents = $false
    $modeRow.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 2)
    $outer.Controls.Add($modeRow, 0, 0)

    $applyRadio = [System.Windows.Forms.RadioButton]::new()
    $applyRadio.Name = 'BrowserApplyRadio'
    $applyRadio.UseMnemonic = $false
    $applyRadio.Text = 'Apply browser debloat policies'
    $applyRadio.Checked = $true
    $applyRadio.AutoSize = $true
    $applyRadio.Font = [System.Drawing.Font]::new('Segoe UI', 8.75, [System.Drawing.FontStyle]::Bold)
    $applyRadio.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $applyRadio.Margin = [System.Windows.Forms.Padding]::new(0, 1, 18, 0)
    $applyRadio.Add_CheckedChanged({ Update-GuiPreview })
    $modeRow.Controls.Add($applyRadio)
    $script:Ui.BrowserApplyRadio = $applyRadio

    $restoreRadio = [System.Windows.Forms.RadioButton]::new()
    $restoreRadio.Name = 'BrowserRestoreRadio'
    $restoreRadio.UseMnemonic = $false
    $restoreRadio.Text = 'Restore browser defaults'
    $restoreRadio.Checked = $false
    $restoreRadio.AutoSize = $true
    $restoreRadio.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $restoreRadio.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $restoreRadio.Margin = [System.Windows.Forms.Padding]::new(0, 1, 18, 0)
    $restoreRadio.Add_CheckedChanged({ Update-GuiPreview })
    $modeRow.Controls.Add($restoreRadio)
    $script:Ui.BrowserRestoreRadio = $restoreRadio

    $removeEdgeRadio = [System.Windows.Forms.RadioButton]::new()
    $removeEdgeRadio.Name = 'BrowserRemoveEdgeRadio'
    $removeEdgeRadio.UseMnemonic = $false
    $removeEdgeRadio.Text = 'Uninstall Microsoft Edge completely'
    $removeEdgeRadio.Checked = $false
    $removeEdgeRadio.AutoSize = $true
    $removeEdgeRadio.Font = [System.Drawing.Font]::new('Segoe UI', 8.75, [System.Drawing.FontStyle]::Bold)
    $removeEdgeRadio.ForeColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
    $removeEdgeRadio.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    $removeEdgeRadio.Add_CheckedChanged({ Update-GuiPreview })
    $modeRow.Controls.Add($removeEdgeRadio)
    $script:Ui.BrowserRemoveEdgeRadio = $removeEdgeRadio

    $contentHost = [System.Windows.Forms.Panel]::new()
    $contentHost.Name = 'BrowserContentHost'
    $contentHost.Dock = 'Fill'
    $contentHost.Margin = [System.Windows.Forms.Padding]::new(0)
    $outer.Controls.Add($contentHost, 0, 1)

    $policyLayout = [System.Windows.Forms.TableLayoutPanel]::new()
    $policyLayout.Name = 'BrowserPolicyLayout'
    $policyLayout.Dock = 'Fill'
    $policyLayout.ColumnCount = 1
    $policyLayout.RowCount = 2
    $policyLayout.Margin = [System.Windows.Forms.Padding]::new(0)
    [void]$policyLayout.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$policyLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$policyLayout.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 76))
    $contentHost.Controls.Add($policyLayout)
    $script:Ui.BrowserPolicyLayout = $policyLayout

    # Middle 2-column grid: Microsoft Edge (left) | Google Chrome (right)
    $grid = [System.Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.RowCount = 1
    $grid.Margin = [System.Windows.Forms.Padding]::new(0, 2, 0, 6)
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 50))
    [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $policyLayout.Controls.Add($grid, 0, 0)

    # --- Left card: Microsoft Edge ---
    $edgeCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $edgeCard.Name = 'BrowserEdgeCard'
    $edgeCard.Dock = 'Fill'
    $edgeCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $edgeCard.BorderStyle = 'FixedSingle'
    $edgeCard.Padding = [System.Windows.Forms.Padding]::new(12, 6, 12, 6)
    $edgeCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 8, 0)
    $edgeCard.ColumnCount = 1
    $edgeCard.RowCount = 6
    [void]$edgeCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$edgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    for ($r = 0; $r -lt 5; $r++) {
        [void]$edgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 25))
    }
    $grid.Controls.Add($edgeCard, 0, 0)

    $edgeHeader = [System.Windows.Forms.TableLayoutPanel]::new()
    $edgeHeader.Dock = 'Fill'
    $edgeHeader.ColumnCount = 3
    $edgeHeader.RowCount = 1
    $edgeHeader.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 2)
    [void]$edgeHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$edgeHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$edgeHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$edgeHeader.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $edgeCard.Controls.Add($edgeHeader, 0, 0)

    $edgeTitle = [System.Windows.Forms.Label]::new()
    $edgeTitle.Name = 'BrowserEdgeTitle'
    $edgeTitle.UseMnemonic = $false
    $edgeTitle.Text = if ($edgeInstalled) { 'Microsoft Edge  [Installed]' } else { 'Microsoft Edge  [Not found]' }
    $edgeTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $edgeTitle.ForeColor = if ($edgeInstalled) { [System.Drawing.Color]::FromArgb(21, 128, 61) } else { [System.Drawing.Color]::FromArgb(71, 85, 105) }
    $edgeTitle.Dock = 'Fill'
    $edgeTitle.TextAlign = 'MiddleLeft'
    $edgeHeader.Controls.Add($edgeTitle, 0, 0)

    $edgeAllBtn = [System.Windows.Forms.Button]::new()
    $edgeAllBtn.Name = 'BrowserEdgeAllButton'
    $edgeAllBtn.Text = 'All'
    $edgeAllBtn.Size = [System.Drawing.Size]::new(44, 22)
    $edgeAllBtn.Margin = [System.Windows.Forms.Padding]::new(4, 1, 4, 0)
    Set-GuiButtonStyle -Button $edgeAllBtn -Variant 'Secondary'
    $edgeAllBtn.Font = [System.Drawing.Font]::new('Segoe UI', 8)
    $edgeAllBtn.Add_Click({
            foreach ($k in @('BrowserEdgeAIBox', 'BrowserEdgeShoppingBox', 'BrowserEdgeNewTabBox', 'BrowserEdgeTelemetryBox', 'BrowserEdgeBackgroundBox')) {
                $script:Ui[$k].Checked = $true
            }
        })
    $edgeHeader.Controls.Add($edgeAllBtn, 1, 0)
    $script:Ui.BrowserEdgeAllButton = $edgeAllBtn

    $edgeNoneBtn = [System.Windows.Forms.Button]::new()
    $edgeNoneBtn.Name = 'BrowserEdgeNoneButton'
    $edgeNoneBtn.Text = 'None'
    $edgeNoneBtn.Size = [System.Drawing.Size]::new(52, 22)
    $edgeNoneBtn.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    Set-GuiButtonStyle -Button $edgeNoneBtn -Variant 'Secondary'
    $edgeNoneBtn.Font = [System.Drawing.Font]::new('Segoe UI', 8)
    $edgeNoneBtn.Add_Click({
            foreach ($k in @('BrowserEdgeAIBox', 'BrowserEdgeShoppingBox', 'BrowserEdgeNewTabBox', 'BrowserEdgeTelemetryBox', 'BrowserEdgeBackgroundBox')) {
                $script:Ui[$k].Checked = $false
            }
        })
    $edgeHeader.Controls.Add($edgeNoneBtn, 2, 0)
    $script:Ui.BrowserEdgeNoneButton = $edgeNoneBtn

    $edgeSpecs = @(
        @{ Key = 'BrowserEdgeAIBox'; Text = 'Copilot, Sidebar, Rewrite & local GenAI models' }
        @{ Key = 'BrowserEdgeShoppingBox'; Text = 'Shopping coupons, Rewards, Wallet & Collections' }
        @{ Key = 'BrowserEdgeNewTabBox'; Text = 'MSN News feed, sponsored sites & promo tabs' }
        @{ Key = 'BrowserEdgeTelemetryBox'; Text = 'Diagnostics, ad personalization & telemetry' }
        @{ Key = 'BrowserEdgeBackgroundBox'; Text = 'Startup Boost, background run, PDF upsell & nags' }
    )
    for ($i = 0; $i -lt $edgeSpecs.Count; $i++) {
        $spec = $edgeSpecs[$i]
        $cb = [System.Windows.Forms.CheckBox]::new()
        $cb.Name = $spec.Key
        $cb.UseMnemonic = $false
        $cb.Text = $spec.Text
        $cb.Checked = $false
        $cb.AutoSize = $true
        $cb.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
        $cb.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
        $cb.Add_CheckedChanged({ Update-GuiPreview })
        $edgeCard.Controls.Add($cb, 0, ($i + 1))
        $script:Ui[$spec.Key] = $cb
    }

    # --- Right card: Google Chrome ---
    $chromeCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $chromeCard.Name = 'BrowserChromeCard'
    $chromeCard.Dock = 'Fill'
    $chromeCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $chromeCard.BorderStyle = 'FixedSingle'
    $chromeCard.Padding = [System.Windows.Forms.Padding]::new(12, 6, 12, 6)
    $chromeCard.Margin = [System.Windows.Forms.Padding]::new(8, 0, 0, 0)
    $chromeCard.ColumnCount = 1
    $chromeCard.RowCount = 6
    [void]$chromeCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$chromeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    for ($r = 0; $r -lt 4; $r++) {
        [void]$chromeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 25))
    }
    [void]$chromeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $grid.Controls.Add($chromeCard, 1, 0)

    $chromeHeader = [System.Windows.Forms.TableLayoutPanel]::new()
    $chromeHeader.Dock = 'Fill'
    $chromeHeader.ColumnCount = 3
    $chromeHeader.RowCount = 1
    $chromeHeader.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 2)
    [void]$chromeHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$chromeHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$chromeHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$chromeHeader.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $chromeCard.Controls.Add($chromeHeader, 0, 0)

    $chromeTitle = [System.Windows.Forms.Label]::new()
    $chromeTitle.Name = 'BrowserChromeTitle'
    $chromeTitle.UseMnemonic = $false
    $chromeTitle.Text = if ($chromeInstalled) { 'Google Chrome  [Installed]' } else { 'Google Chrome  [Not found]' }
    $chromeTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.25, [System.Drawing.FontStyle]::Bold)
    $chromeTitle.ForeColor = if ($chromeInstalled) { [System.Drawing.Color]::FromArgb(21, 128, 61) } else { [System.Drawing.Color]::FromArgb(71, 85, 105) }
    $chromeTitle.Dock = 'Fill'
    $chromeTitle.TextAlign = 'MiddleLeft'
    $chromeHeader.Controls.Add($chromeTitle, 0, 0)

    $chromeAllBtn = [System.Windows.Forms.Button]::new()
    $chromeAllBtn.Name = 'BrowserChromeAllButton'
    $chromeAllBtn.Text = 'All'
    $chromeAllBtn.Size = [System.Drawing.Size]::new(44, 22)
    $chromeAllBtn.Margin = [System.Windows.Forms.Padding]::new(4, 1, 4, 0)
    Set-GuiButtonStyle -Button $chromeAllBtn -Variant 'Secondary'
    $chromeAllBtn.Font = [System.Drawing.Font]::new('Segoe UI', 8)
    $chromeAllBtn.Add_Click({
            foreach ($k in @('BrowserChromeAIBox', 'BrowserChromeAdsBox', 'BrowserChromeTelemetryBox', 'BrowserChromeBackgroundBox')) {
                $script:Ui[$k].Checked = $true
            }
        })
    $chromeHeader.Controls.Add($chromeAllBtn, 1, 0)
    $script:Ui.BrowserChromeAllButton = $chromeAllBtn

    $chromeNoneBtn = [System.Windows.Forms.Button]::new()
    $chromeNoneBtn.Name = 'BrowserChromeNoneButton'
    $chromeNoneBtn.Text = 'None'
    $chromeNoneBtn.Size = [System.Drawing.Size]::new(52, 22)
    $chromeNoneBtn.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    Set-GuiButtonStyle -Button $chromeNoneBtn -Variant 'Secondary'
    $chromeNoneBtn.Font = [System.Drawing.Font]::new('Segoe UI', 8)
    $chromeNoneBtn.Add_Click({
            foreach ($k in @('BrowserChromeAIBox', 'BrowserChromeAdsBox', 'BrowserChromeTelemetryBox', 'BrowserChromeBackgroundBox')) {
                $script:Ui[$k].Checked = $false
            }
        })
    $chromeHeader.Controls.Add($chromeNoneBtn, 2, 0)
    $script:Ui.BrowserChromeNoneButton = $chromeNoneBtn

    $chromeSpecs = @(
        @{ Key = 'BrowserChromeAIBox'; Text = 'Gemini / GenAI (Help Me Write, Tab AI, Compare)' }
        @{ Key = 'BrowserChromeAdsBox'; Text = 'Privacy Sandbox ad tracking & Shopping list' }
        @{ Key = 'BrowserChromeTelemetryBox'; Text = 'Telemetry, feedback surveys & promo tabs' }
        @{ Key = 'BrowserChromeBackgroundBox'; Text = 'Background run, Lens overlay, prefetch & nags' }
    )
    for ($i = 0; $i -lt $chromeSpecs.Count; $i++) {
        $spec = $chromeSpecs[$i]
        $cb = [System.Windows.Forms.CheckBox]::new()
        $cb.Name = $spec.Key
        $cb.UseMnemonic = $false
        $cb.Text = $spec.Text
        $cb.Checked = $false
        $cb.AutoSize = $true
        $cb.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
        $cb.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
        $cb.Add_CheckedChanged({ Update-GuiPreview })
        $chromeCard.Controls.Add($cb, 0, ($i + 1))
        $script:Ui[$spec.Key] = $cb
    }

    # --- Secure DNS (DNS-over-HTTPS) card ---
    $dnsCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $dnsCard.Name = 'BrowserDnsCard'
    $dnsCard.Dock = 'Fill'
    $dnsCard.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    $dnsCard.BorderStyle = 'FixedSingle'
    $dnsCard.Padding = [System.Windows.Forms.Padding]::new(12, 6, 12, 6)
    $dnsCard.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 6)
    $dnsCard.ColumnCount = 1
    $dnsCard.RowCount = 2
    [void]$dnsCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$dnsCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 24))
    [void]$dnsCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
    $policyLayout.Controls.Add($dnsCard, 0, 1)

    $dnsHeader = [System.Windows.Forms.TableLayoutPanel]::new()
    $dnsHeader.Dock = 'Fill'
    $dnsHeader.ColumnCount = 3
    $dnsHeader.RowCount = 1
    $dnsHeader.Margin = [System.Windows.Forms.Padding]::new(0)
    [void]$dnsHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$dnsHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$dnsHeader.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$dnsHeader.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $dnsCard.Controls.Add($dnsHeader, 0, 0)

    $dnsTitle = [System.Windows.Forms.Label]::new()
    $dnsTitle.Name = 'BrowserDnsTitle'
    $dnsTitle.UseMnemonic = $false
    $dnsTitle.Text = 'Secure DNS (DNS-over-HTTPS)  -  optional per-browser policy'
    $dnsTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $dnsTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $dnsTitle.Dock = 'Fill'
    $dnsTitle.TextAlign = 'MiddleLeft'
    $dnsHeader.Controls.Add($dnsTitle, 0, 0)

    $dnsEdgeBox = [System.Windows.Forms.CheckBox]::new()
    $dnsEdgeBox.Name = 'BrowserDnsEdgeBox'
    $dnsEdgeBox.UseMnemonic = $false
    $dnsEdgeBox.Text = 'Microsoft Edge'
    $dnsEdgeBox.Checked = $false
    $dnsEdgeBox.AutoSize = $true
    $dnsEdgeBox.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $dnsEdgeBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $dnsEdgeBox.Margin = [System.Windows.Forms.Padding]::new(8, 1, 14, 0)
    $dnsEdgeBox.Add_CheckedChanged({ Update-GuiPreview })
    $dnsHeader.Controls.Add($dnsEdgeBox, 1, 0)
    $script:Ui.BrowserDnsEdgeBox = $dnsEdgeBox

    $dnsChromeBox = [System.Windows.Forms.CheckBox]::new()
    $dnsChromeBox.Name = 'BrowserDnsChromeBox'
    $dnsChromeBox.UseMnemonic = $false
    $dnsChromeBox.Text = 'Google Chrome'
    $dnsChromeBox.Checked = $false
    $dnsChromeBox.AutoSize = $true
    $dnsChromeBox.Anchor = [System.Windows.Forms.AnchorStyles]'Right'
    $dnsChromeBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $dnsChromeBox.Margin = [System.Windows.Forms.Padding]::new(0, 1, 0, 0)
    $dnsChromeBox.Add_CheckedChanged({ Update-GuiPreview })
    $dnsHeader.Controls.Add($dnsChromeBox, 2, 0)
    $script:Ui.BrowserDnsChromeBox = $dnsChromeBox

    $dnsRow = [System.Windows.Forms.TableLayoutPanel]::new()
    $dnsRow.Dock = 'Fill'
    $dnsRow.ColumnCount = 4
    $dnsRow.RowCount = 1
    $dnsRow.Margin = [System.Windows.Forms.Padding]::new(0, 2, 0, 0)
    [void]$dnsRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$dnsRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Absolute, 260))
    [void]$dnsRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::AutoSize))
    [void]$dnsRow.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$dnsRow.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $dnsCard.Controls.Add($dnsRow, 0, 1)

    $dnsProviderLbl = [System.Windows.Forms.Label]::new()
    $dnsProviderLbl.Name = 'BrowserDnsProviderLabel'
    $dnsProviderLbl.Text = 'Provider:'
    $dnsProviderLbl.AutoSize = $true
    $dnsProviderLbl.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $dnsProviderLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $dnsProviderLbl.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $dnsProviderLbl.Margin = [System.Windows.Forms.Padding]::new(0, 0, 6, 0)
    $dnsRow.Controls.Add($dnsProviderLbl, 0, 0)

    $dnsProviderBox = [System.Windows.Forms.ComboBox]::new()
    $dnsProviderBox.Name = 'BrowserDnsProviderBox'
    $dnsProviderBox.DropDownStyle = 'DropDownList'
    $dnsProviderBox.DisplayMember = 'Label'
    $dnsProviderBox.Dock = 'Fill'
    $dnsProviderBox.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $dnsProviderBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 10, 0)
    foreach ($entry in (Get-GuiBrowserDnsCatalog)) {
        [void]$dnsProviderBox.Items.Add($entry)
    }
    if ($dnsProviderBox.Items.Count -gt 0) { $dnsProviderBox.SelectedIndex = 0 }
    $dnsProviderBox.Add_SelectedIndexChanged({
            if ($script:Updating) { return }
            Update-GuiPreview
        })
    $dnsRow.Controls.Add($dnsProviderBox, 1, 0)
    $script:Ui.BrowserDnsProviderBox = $dnsProviderBox

    $dnsUrlLbl = [System.Windows.Forms.Label]::new()
    $dnsUrlLbl.Name = 'BrowserDnsUrlLabel'
    $dnsUrlLbl.Text = 'DoH URL:'
    $dnsUrlLbl.AutoSize = $true
    $dnsUrlLbl.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $dnsUrlLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.75)
    $dnsUrlLbl.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $dnsUrlLbl.Margin = [System.Windows.Forms.Padding]::new(0, 0, 6, 0)
    $dnsRow.Controls.Add($dnsUrlLbl, 2, 0)

    $script:Ui.BrowserDnsCustomUrlDraft = ''
    $dnsUrlBox = [System.Windows.Forms.TextBox]::new()
    $dnsUrlBox.Name = 'BrowserDnsCustomUrlBox'
    $dnsUrlBox.Dock = 'Fill'
    $dnsUrlBox.BorderStyle = 'FixedSingle'
    $dnsUrlBox.Font = [System.Drawing.Font]::new('Consolas', 8.75)
    $dnsUrlBox.PlaceholderText = 'https://dns.nextdns.io/your-id'
    $dnsUrlBox.Margin = [System.Windows.Forms.Padding]::new(0, 2, 0, 0)
    $dnsUrlBox.Add_TextChanged({
            if ($script:Updating) { return }
            $sel = $script:Ui.BrowserDnsProviderBox.SelectedItem
            if ($sel -and $sel.Key -eq 'Custom') {
                $script:Ui.BrowserDnsCustomUrlDraft = $script:Ui.BrowserDnsCustomUrlBox.Text
                Update-GuiPreview
            }
        })
    $dnsRow.Controls.Add($dnsUrlBox, 3, 0)
    $script:Ui.BrowserDnsCustomUrlBox = $dnsUrlBox

    # --- Dedicated card: Complete Microsoft Edge Removal (shown when BrowserRemoveEdgeRadio is checked) ---
    $removeEdgeCard = [System.Windows.Forms.TableLayoutPanel]::new()
    $removeEdgeCard.Name = 'BrowserRemoveEdgeCard'
    $removeEdgeCard.Dock = 'Fill'
    $removeEdgeCard.Visible = $false
    $removeEdgeCard.BackColor = [System.Drawing.Color]::FromArgb(254, 242, 242)
    $removeEdgeCard.BorderStyle = 'FixedSingle'
    $removeEdgeCard.Padding = [System.Windows.Forms.Padding]::new(14, 10, 14, 10)
    $removeEdgeCard.Margin = [System.Windows.Forms.Padding]::new(0, 2, 0, 6)
    $removeEdgeCard.ColumnCount = 1
    $removeEdgeCard.RowCount = 5
    [void]$removeEdgeCard.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    [void]$removeEdgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 26))
    [void]$removeEdgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$removeEdgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$removeEdgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 28))
    [void]$removeEdgeCard.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
    $contentHost.Controls.Add($removeEdgeCard)
    $script:Ui.BrowserRemoveEdgeCard = $removeEdgeCard

    $removeEdgeTitle = [System.Windows.Forms.Label]::new()
    $removeEdgeTitle.Name = 'BrowserRemoveEdgeTitle'
    $removeEdgeTitle.UseMnemonic = $false
    $removeEdgeTitle.Text = if ($edgeInstalled) { 'Complete Microsoft Edge Removal  [Edge Detected]' } else { 'Complete Microsoft Edge Removal  [Edge Not Found]' }
    $removeEdgeTitle.Font = [System.Drawing.Font]::new('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $removeEdgeTitle.ForeColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
    $removeEdgeTitle.Dock = 'Fill'
    $removeEdgeTitle.TextAlign = 'MiddleLeft'
    $removeEdgeCard.Controls.Add($removeEdgeTitle, 0, 0)

    $keepUserDataBox = [System.Windows.Forms.CheckBox]::new()
    $keepUserDataBox.Name = 'BrowserRemoveEdgeKeepUserDataBox'
    $keepUserDataBox.UseMnemonic = $false
    $keepUserDataBox.Text = 'Keep Edge user data (%LOCALAPPDATA%\Microsoft\Edge - bookmarks, profiles, history)'
    $keepUserDataBox.Checked = $false
    $keepUserDataBox.AutoSize = $true
    $keepUserDataBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $keepUserDataBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $keepUserDataBox.Add_CheckedChanged({ Update-GuiPreview })
    $removeEdgeCard.Controls.Add($keepUserDataBox, 0, 1)
    $script:Ui.BrowserRemoveEdgeKeepUserDataBox = $keepUserDataBox

    $includeWebView2Box = [System.Windows.Forms.CheckBox]::new()
    $includeWebView2Box.Name = 'BrowserRemoveEdgeIncludeWebView2Box'
    $includeWebView2Box.UseMnemonic = $false
    $includeWebView2Box.Text = 'Also remove WebView2 Runtime (NOT recommended - may break Teams, Office, Winget/GUI apps)'
    $includeWebView2Box.Checked = $false
    $includeWebView2Box.AutoSize = $true
    $includeWebView2Box.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $includeWebView2Box.Font = [System.Drawing.Font]::new('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $includeWebView2Box.ForeColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
    $includeWebView2Box.Add_CheckedChanged({ Update-GuiPreview })
    $removeEdgeCard.Controls.Add($includeWebView2Box, 0, 2)
    $script:Ui.BrowserRemoveEdgeIncludeWebView2Box = $includeWebView2Box

    $skipBlockBox = [System.Windows.Forms.CheckBox]::new()
    $skipBlockBox.Name = 'BrowserRemoveEdgeSkipBlockBox'
    $skipBlockBox.UseMnemonic = $false
    $skipBlockBox.Text = 'Do not block Edge reinstall via Windows Update / EdgeUpdate registry policies'
    $skipBlockBox.Checked = $false
    $skipBlockBox.AutoSize = $true
    $skipBlockBox.Anchor = [System.Windows.Forms.AnchorStyles]'Left'
    $skipBlockBox.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $skipBlockBox.Add_CheckedChanged({ Update-GuiPreview })
    $removeEdgeCard.Controls.Add($skipBlockBox, 0, 3)
    $script:Ui.BrowserRemoveEdgeSkipBlockBox = $skipBlockBox

    $removeEdgeDetails = [System.Windows.Forms.Label]::new()
    $removeEdgeDetails.Name = 'BrowserRemoveEdgeDetails'
    $removeEdgeDetails.UseMnemonic = $false
    $removeEdgeDetails.Dock = 'Fill'
    $removeEdgeDetails.Font = [System.Drawing.Font]::new('Segoe UI', 8.5)
    $removeEdgeDetails.ForeColor = [System.Drawing.Color]::FromArgb(127, 29, 29)
    $removeEdgeDetails.Padding = [System.Windows.Forms.Padding]::new(0, 6, 0, 0)
    $removeEdgeDetails.Text = "Steps performed: (1) Stop msedge & MicrosoftEdgeUpdate  (2) Run Edge setup.exe --force-uninstall  (3) Remove Edge Appx & provisioned packages  (4) Remove EdgeUpdate services, scheduled tasks & block reinstall  (5) Clean leftover folders, shortcuts & uninstall keys. WebView2 is preserved by default unless checked above."
    $removeEdgeCard.Controls.Add($removeEdgeDetails, 0, 4)

    # Bottom tip banner spanning full width
    $infoCard = [System.Windows.Forms.Panel]::new()
    $infoCard.Name = 'BrowserInfoCard'
    $infoCard.Dock = 'Fill'
    $infoCard.BackColor = [System.Drawing.Color]::FromArgb(239, 246, 255)
    $infoCard.BorderStyle = 'FixedSingle'
    $infoCard.Padding = [System.Windows.Forms.Padding]::new(10, 5, 10, 5)
    $outer.Controls.Add($infoCard, 0, 2)
    $script:Ui.BrowserInfoCard = $infoCard

    $infoLbl = [System.Windows.Forms.Label]::new()
    $infoLbl.Name = 'BrowserInfoHint'
    $infoLbl.UseMnemonic = $false
    $infoLbl.Dock = 'Fill'
    $infoLbl.Font = [System.Drawing.Font]::new('Segoe UI', 8.25)
    $infoLbl.ForeColor = [System.Drawing.Color]::FromArgb(30, 58, 138)
    $infoLbl.Text = "Uses official per-user HKCU policies (no Admin required; never touches bookmarks, passwords, or extensions). Supports optional Secure DNS (DoH) via Cloudflare, Google, Quad9, AdGuard, NextDNS, OpenDNS, or custom URL. Restart Edge/Chrome or reload edge://policy & chrome://policy."
    $infoCard.Controls.Add($infoLbl)
    $script:Ui.BrowserInfoHint = $infoLbl

    Update-GuiBrowserDnsControls

    return $panel
}
