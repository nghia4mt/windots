#Requires -Version 7.0
BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path $script:RepoRoot 'scripts\install.ps1'
    . (Join-Path $script:RepoRoot 'scripts/gui-logic.ps1')
    . (Join-Path $script:RepoRoot 'scripts/gui-runner.ps1')
    . (Join-Path $script:RepoRoot 'scripts/debloat-catalog.ps1')   # Get-DebloatAppCatalog for the debloat panel
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $script:RepoRoot 'windots-gui.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw 'Cannot load GUI with parse errors.' }
    foreach ($node in $ast.EndBlock.Statements) {
        if ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
            . ([scriptblock]::Create($node.Extent.Text))
        }
    }
    $script:PresetKeys = @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')
    $script:PresetLabels = @('Full install', 'Config only', 'Apps only', 'Nothing', 'Custom')
}

Describe 'GUI individual installation' {
    BeforeEach {
        $script:IsAdmin = $false
        $script:Running = $false
        $script:Updating = $false
        $script:Ui = @{}
        $script:Timer = $null
        $script:PromptHook = { param($Request) 'No' }
        $script:TestForm = New-WindotsForm
        # PerformClick requires a visible form; no installer entrypoint runs.
        $script:TestForm.Show()
    }
    AfterEach {
        if ($script:Timer) { $script:Timer.Dispose() }
        if ($script:TestForm) { $script:TestForm.Dispose() }
        $script:Ui = @{}
        $script:PromptHook = $null
    }

    It 'matches config\apps.json without executing the installer' {
        $manifest = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'config\apps.json') -Raw | ConvertFrom-Json
        $defaults = @($manifest.apps | Where-Object { $_.default } | ForEach-Object { [string]$_.spec })
        $catalog = @(Get-GuiInstallAppCatalog)
        (@($catalog | Where-Object IsDefault | ForEach-Object Spec) -join ',') | Should -BeExactly ($defaults -join ',')
        @($catalog.Spec | Select-Object -Unique).Count | Should -Be $catalog.Count
        $script:Ui.InstallAppsList.CheckedItems.Count | Should -Be $defaults.Count
        ($script:Preview.Apps -join ',') | Should -BeExactly ($defaults -join ',')
        @($catalog | Where-Object IsDefault | ForEach-Object Spec) | Should -Contain 'main/neovim'
        @($catalog | Where-Object IsDefault | ForEach-Object Spec) | Should -Contain 'extras/antigravity-ide'
        @($catalog | Where-Object { -not $_.IsDefault } | ForEach-Object Spec) | Should -Contain 'opencode-cli'
        @($catalog | Where-Object { -not $_.IsDefault } | ForEach-Object Spec) | Should -Contain 'opencode-desktop'
    }

    It 'previews Neovim and Antigravity IDE independently when selected' {
        $script:Ui.ClearInstallAppsButton.PerformClick()
        foreach ($spec in @('main/neovim', 'extras/antigravity-ide')) {
            $index = 0
            while ($script:Ui.InstallAppsList.Items[$index].Spec -ne $spec) { $index++ }
            $script:Ui.InstallAppsList.SetItemChecked($index, $true)
            $script:Preview.Apps.Count | Should -Be 1
            $script:Preview.Arguments | Should -Match ([regex]::Escape("-Apps $spec"))
            $script:Preview.SkipApps | Should -BeFalse
            $script:Ui.InstallAppsList.SetItemChecked($index, $false)
        }
    }

    It 'previews either OpenCode choice independently without selecting the other' {
        $script:Ui.ClearInstallAppsButton.PerformClick()
        foreach ($spec in @('opencode-cli', 'opencode-desktop')) {
            $index = 0
            while ($script:Ui.InstallAppsList.Items[$index].Spec -ne $spec) { $index++ }
            $script:Ui.InstallAppsList.SetItemChecked($index, $true)
            $script:Preview.Apps.Count | Should -Be 1
            $script:Preview.Arguments | Should -Match "-Apps $spec"
            $script:Preview.SkipApps | Should -BeFalse
            $script:Ui.InstallAppsList.SetItemChecked($index, $false)
        }
    }

    It 'synchronously previews each check and uncheck without restoring defaults' {
        0..($script:Ui.InstallAppsList.Items.Count - 1) | ForEach-Object {
            $script:Ui.InstallAppsList.SetItemChecked($_, $false)
        }
        $script:Preview.SkipApps | Should -BeTrue
        $script:Preview.Arguments | Should -Be '-SkipApps'
        $script:Ui.InstallAppsList.SetItemChecked(0, $true)
        $script:Preview.SkipApps | Should -BeFalse
        $script:Preview.Arguments | Should -Be '-Apps main/git'
        $totalCount = @(Get-GuiInstallAppCatalog).Count
        $script:Ui.InstallSelectionLabel.Text | Should -Be "1 / $totalCount apps selected"
        0..($script:Ui.InstallAppsList.Items.Count - 1) | ForEach-Object {
            $script:Ui.InstallAppsList.SetItemChecked($_, $false)
        }
        $script:Preview.Arguments | Should -Be '-SkipApps'
    }

    It 'selects all and clears all packages with the buttons' {
        $totalCount = @(Get-GuiInstallAppCatalog).Count
        $script:Ui.ClearInstallAppsButton.PerformClick()
        $script:Ui.InstallAppsList.CheckedItems.Count | Should -Be 0
        $script:Ui.SelectInstallAppsButton.PerformClick()
        $script:Ui.InstallAppsList.CheckedItems.Count | Should -Be $totalCount
        $script:Preview.Apps.Count | Should -Be $totalCount
        $script:Preview.SkipApps | Should -BeFalse
    }

    It 'merges additional packages once and supports additional packages alone' {
        0..($script:Ui.InstallAppsList.Items.Count - 1) | ForEach-Object {
            $script:Ui.InstallAppsList.SetItemChecked($_, $false)
        }
        $script:Ui.InstallAppsList.SetItemChecked(0, $true)
        $script:Ui.AppsBox.Text = 'main/git, extras/firefox,extras/firefox'
        ($script:Preview.Apps -join ',') | Should -Be 'main/git,extras/firefox'
        0..($script:Ui.InstallAppsList.Items.Count - 1) | ForEach-Object {
            $script:Ui.InstallAppsList.SetItemChecked($_, $false)
        }
        ($script:Preview.Apps -join ',') | Should -Be 'main/git,extras/firefox'
        $script:Preview.SkipApps | Should -BeFalse
    }

    It 'preserves checklist across presets and omits packages when apps are skipped' {
        0..($script:Ui.InstallAppsList.Items.Count - 1) | ForEach-Object {
            $script:Ui.InstallAppsList.SetItemChecked($_, $false)
        }
        $script:Ui.InstallAppsList.SetItemChecked(0, $true)
        $script:Ui.PresetBox.SelectedIndex = 1
        $script:Preview.Arguments | Should -Be '-SkipScoop -SkipApps'
        $script:Ui.InstallAppsList.Enabled | Should -BeFalse
        $script:Ui.PresetBox.SelectedIndex = 2
        $script:Preview.Arguments | Should -Be '-SkipConfig -SymlinkConfig -Apps main/git'
        $script:Ui.InstallAppsList.CheckedItems.Count | Should -Be 1
        $script:Ui.InstallAppsList.Enabled | Should -BeTrue
    }

    It 'locks package selection, Scoop option and additional apps during a run' {
        Mock Test-GuiScoopInstalled { $false }
        Update-GuiScoopStatus
        Set-GuiBusyState -Busy $true
        foreach ($name in @('InstallAppsList', 'SelectInstallAppsButton', 'ClearInstallAppsButton', 'AppsBox', 'InstallScoopBox', 'InstallScoopNowButton', 'ProfileBox', 'ExportProfileButton', 'ImportProfileButton')) {
            $script:Ui[$name].Enabled | Should -BeFalse
        }
        Set-GuiBusyState -Busy $false
        $script:Ui.InstallAppsList.Enabled | Should -BeTrue
        $script:Ui.InstallScoopBox.Enabled | Should -BeTrue
        $script:Ui.InstallScoopNowButton.Enabled | Should -BeTrue
    }

    It 'syncs the Install Scoop if not installed checkbox with SkipScoop and presets' {
        $script:Ui.InstallScoopBox.Checked | Should -BeTrue
        $script:Ui.SkipScoopBox.Checked | Should -BeFalse

        $script:Ui.InstallScoopBox.Checked = $false
        $script:Ui.SkipScoopBox.Checked | Should -BeTrue
        $script:Preview.Arguments | Should -Match '-SkipScoop'

        $script:Ui.InstallScoopBox.Checked = $true
        $script:Ui.SkipScoopBox.Checked | Should -BeFalse
        $script:Preview.Arguments | Should -Not -Match '-SkipScoop'

        # ConfigOnly skips Scoop; AppsOnly includes Scoop.
        $script:Ui.PresetBox.SelectedIndex = 1
        $script:Ui.InstallScoopBox.Checked | Should -BeFalse
        $script:Ui.PresetBox.SelectedIndex = 2
        $script:Ui.InstallScoopBox.Checked | Should -BeTrue
    }

    It 'shows Scoop status and enables one-click Scoop installation only when Scoop is missing' {
        Mock Test-GuiScoopInstalled { $false }
        Update-GuiScoopStatus
        $script:Ui.ScoopStatusLabel.Text | Should -Be 'Scoop: Not installed'
        $script:Ui.InstallScoopNowButton.Enabled | Should -BeTrue
        $script:Ui.InstallScoopNowButton.Text | Should -Be 'Install Scoop'

        Mock Test-GuiScoopInstalled { $true }
        Update-GuiScoopStatus
        $script:Ui.ScoopStatusLabel.Text | Should -Be 'Scoop: Installed'
        $script:Ui.InstallScoopNowButton.Enabled | Should -BeFalse
    }

    It 'starts a Scoop-only install when Scoop is missing and user confirms' {
        Mock Test-GuiScoopInstalled { $false }
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 5151 }; OutFile = 'test-scoop.log' }
        }
        $script:PromptHook = { param($Request) return 'Yes' }

        Invoke-GuiRunClick -InstallScoopOnly

        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -eq $script:InstallScript -and
            $ArgumentText -eq '-SkipApps -SkipConfig'
        }
        $script:Running | Should -BeTrue
    }

    It 'does not start a Scoop-only install when Scoop is already installed' {
        Mock Test-GuiScoopInstalled { $true }
        Mock Start-GuiChild { throw 'TEST BARRIER: unexpected child launch' }
        $script:PromptHook = { param($Request) return 'OK' }

        Invoke-GuiRunClick -InstallScoopOnly

        Should -Invoke Start-GuiChild -Times 0 -Exactly
        $script:Running | Should -BeFalse
    }

    It 'filters the install package checklist without losing checked selections' {
        $initialSelected = $script:Ui.InstallSelectedApps.Count
        $script:Ui.InstallSearchBox.Text = 'neovim'
        $script:Ui.InstallAppsList.Items.Count | Should -Be 1
        $script:Ui.InstallAppsList.Items[0].Spec | Should -Be 'main/neovim'
        $script:Ui.InstallAppsList.GetItemChecked(0) | Should -BeTrue

        $script:Ui.InstallSearchBox.Text = ''
        $script:Ui.InstallAppsList.Items.Count | Should -Be @(Get-GuiInstallAppCatalog).Count
        $script:Ui.InstallSelectedApps.Count | Should -Be $initialSelected
    }

    It 'marks installed packages with [Installed] badge in the install checklist' {
        Mock Test-GuiAppInstalled { param($Spec) return ($Spec -eq 'main/neovim') }
        Update-GuiInstallInstalledStatus

        $nvim = $script:Ui.InstallCatalog | Where-Object { $_.Spec -eq 'main/neovim' }
        $git = $script:Ui.InstallCatalog | Where-Object { $_.Spec -eq 'main/git' }
        $nvim.Installed | Should -BeTrue
        $nvim.DisplayText | Should -Match '\[Installed\]'
        $git.Installed | Should -BeFalse
        $git.DisplayText | Should -Not -Match '\[Installed\]'
    }

    It 'previews and launches Backup & Config tab options safely including VS Code, Git and DryRun preview' {
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 6262 }; OutFile = 'test-backup.log' }
        }
        $script:PromptHook = { param($Request) return 'Yes' }

        $script:Ui.TaskTabs.SelectedIndex = 2
        Update-GuiPreview
        $script:Preview.Kind | Should -Be 'Backup'
        $script:Ui.RunButton.Text | Should -Be '&Start backup'
        $script:Ui.ApplyDebloatButton.Visible | Should -BeFalse
        $script:Ui.PreviewBackupButton.Visible | Should -BeTrue

        $script:Ui.BackupNeovimBox.Checked = $true
        $script:Ui.BackupTerminalBox.Checked = $true
        $script:Ui.BackupVSCodeBox.Checked = $true
        $script:Ui.BackupGitBox.Checked = $true
        $script:Ui.BackupMirrorBox.Checked = $true
        $script:Preview.Arguments | Should -Be '-Mirror -IncludeNeovim -IncludeWindowsTerminal -IncludeVSCode -IncludeGit'

        Invoke-GuiRunClick -PreviewBackup
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -like '*backup.ps1' -and
            $ArgumentText -eq '-DryRun -Mirror -IncludeNeovim -IncludeWindowsTerminal -IncludeVSCode -IncludeGit'
        }
    }

    It 'switches app profiles and routes extra apps into Additional apps' {
        $minimalIndex = $script:Ui.ProfileBox.Items.IndexOf('Minimal')
        $minimalIndex | Should -BeGreaterOrEqual 0
        $script:Ui.ProfileBox.SelectedIndex = $minimalIndex

        $profiles = Get-GuiAppProfile
        $script:Ui.InstallSelectedApps.Count | Should -Be $profiles['Minimal'].Apps.Count
        $script:Ui.InstallSelectedApps | Should -Contain 'main/git'

        Apply-GuiAppProfileSelection -Apps @('main/neovim', 'winget:Git.Git') -AdditionalApps 'extras/firefox'
        $script:Ui.InstallSelectedApps | Should -Be @('main/neovim')
        $script:Ui.AppsBox.Text | Should -Be 'winget:Git.Git, extras/firefox'
    }

    It 'previews and launches Doctor & Maintenance tab and guards production doctor.ps1' {
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 7373 }; OutFile = 'test-doctor.log' }
        }
        $script:PromptHook = { param($Request) return 'Yes' }

        $script:Ui.TaskTabs.SelectedIndex = 3
        Update-GuiPreview
        $script:Preview.Kind | Should -Be 'Doctor'
        $script:Ui.RunButton.Text | Should -Be '&Run doctor'
        $script:Ui.PreviewBackupButton.Visible | Should -BeFalse
        $script:Preview.Arguments | Should -Be ''

        $script:Ui.DoctorUpdateScoopBox.Checked = $true
        $script:Ui.DoctorCleanupScoopBox.Checked = $true
        $script:Preview.Arguments | Should -Be '-UpdateScoop -CleanupScoop'

        Invoke-GuiRunClick
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -like '*doctor.ps1' -and
            $ArgumentText -eq '-UpdateScoop -CleanupScoop'
        }
    }

    It 'blocks production doctor.ps1 and backup.ps1 paths at the runner while a prompt hook is installed' {
        Mock Assert-GuiLogDir { throw 'TEST BARRIER: production guard was bypassed' }
        { Start-GuiChild -ScriptPath (Join-Path $script:RepoRoot 'scripts\doctor.ps1') -ArgumentText '' } |
            Should -Throw '*Refusing to start*'
        { Start-GuiChild -ScriptPath (Join-Path $script:RepoRoot 'scripts\backup.ps1') -ArgumentText '' } |
            Should -Throw '*Refusing to start*'
        Should -Invoke Assert-GuiLogDir -Times 0 -Exactly
    }
}
