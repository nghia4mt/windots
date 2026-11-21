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
    # Load functions only: never execute the GUI entrypoint or installer.
    foreach ($node in $ast.EndBlock.Statements) {
        if ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
            . ([scriptblock]::Create($node.Extent.Text))
        }
    }
    $script:PresetKeys = @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')
    $script:PresetLabels = @('Full install', 'Config only', 'Apps only', 'Nothing', 'Custom')
    $script:IsAdmin = $false
    $script:Running = $false
    $script:Updating = $false
    $script:Ui = @{}
    $script:Timer = $null
    $script:Preview = $null
}

Describe 'GUI plan guidance' {
    BeforeEach {
        $script:TestForm = New-WindotsForm
        $script:TestForm.Show()
    }
    AfterEach {
        $script:Timer.Dispose()
        $script:TestForm.Dispose()
        $script:Ui = @{}
    }

    It 'explains the default plan and provides a copy action' {
        $defaultCount = @(Get-GuiInstallAppCatalog | Where-Object IsDefault).Count
        $script:Ui.PlanSummaryLabel.Text | Should -Match "Install $defaultCount selected app"
        $script:Ui.PlanSummaryLabel.Text | Should -Match 'Copy PowerShell config'
        $script:Ui.CopyCommandButton.Enabled | Should -BeTrue
    }

    It 'updates app guidance and summary when selecting individual apps' {
        $script:Ui.RestoreConfigBox.Checked = $false
        0..($script:Ui.InstallAppsList.Items.Count - 1) | ForEach-Object {
            $script:Ui.InstallAppsList.SetItemChecked($_, $false)
        }
        $script:Ui.AppsBox.Text = 'main/git, extras/firefox'
        $script:Ui.PlanSummaryLabel.Text | Should -Match 'Install 2 selected app'
        $script:Ui.PlanSummaryLabel.Text | Should -Not -Match 'Copy PowerShell config'
        $script:Ui.AppsHint.Text | Should -Match 'Separate apps with commas'
        $script:Preview.CommandLine | Should -Match 'main/git,extras/firefox'
    }

    It 'makes clear that skipping all optional steps still performs environment setup' {
        $script:Ui.InstallScoopBox.Checked = $false
        $script:Ui.RestoreConfigBox.Checked = $false
        $script:Ui.ClearInstallAppsButton.PerformClick()
        $script:Ui.PlanSummaryLabel.Text | Should -Match 'Scoop, apps and config are skipped'
        $script:Ui.PlanSummaryLabel.Text | Should -Match 'Windows environment setup'
    }
}
