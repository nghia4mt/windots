#Requires -Version 7.0
# Integration tests load function definitions only. The production debloat script
# is never dot-sourced or launched, including in dry-run mode.
BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path $script:RepoRoot 'scripts\install.ps1'
    $script:DebloatTestTarget = Join-Path $script:RepoRoot 'scripts\debloat-app.ps1'
    . (Join-Path $script:RepoRoot 'scripts/debloat-catalog.ps1')
    . (Join-Path $script:RepoRoot 'scripts/gui-logic.ps1')
    . (Join-Path $script:RepoRoot 'scripts/gui-runner.ps1')
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $script:RepoRoot 'windots-gui.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Cannot load GUI with parse errors.' }
    foreach ($node in $ast.EndBlock.Statements) {
        if ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
            . ([scriptblock]::Create($node.Extent.Text))
        }
    }
    $script:PresetKeys = @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')
    $script:PresetLabels = @('Full install', 'Config only', 'Apps only', 'Nothing', 'Custom')
    $script:DebloatOptionKeys = @(
        'All', 'IncludeXbox', 'IncludePhoneLink', 'RemoveOneDrive',
        'DisableCopilot', 'DisableWidgets', 'DisableBingSearch', 'CreateRestorePoint'
    )
}

Describe 'Debloat plan builder' {
    It 'defaults to a dry run against the supplied script' {
        $plan = New-GuiDebloatPlan -ScriptPath $script:DebloatTestTarget -Options @{}
        $plan.Kind | Should -Be 'Debloat'
        $plan.ScriptPath | Should -Be $script:DebloatTestTarget
        $plan.DryRun | Should -BeTrue
        $plan.SkipScoop | Should -BeTrue
        $plan.Arguments | Should -Be '-DryRun'
    }

    It 'maps all supported options in stable order and omits false values' {
        $options = @{}
        foreach ($key in $script:DebloatOptionKeys) { $options[$key] = $true }
        $plan = New-GuiDebloatPlan -ScriptPath $script:DebloatTestTarget -Options $options
        $plan.Arguments | Should -Be ('-DryRun ' + (($script:DebloatOptionKeys | ForEach-Object { "-$_" }) -join ' '))
        $options.IncludeXbox = $false
        (New-GuiDebloatPlan -ScriptPath $script:DebloatTestTarget -Options $options).Arguments |
            Should -Not -Match '(?<!\S)-IncludeXbox(?!\S)'
    }

    It 'does not silently include OneDrive or restore points with All' {
        $plan = New-GuiDebloatPlan -ScriptPath $script:DebloatTestTarget -Options @{ All = $true }
        $plan.Arguments | Should -Be '-DryRun -All'
    }

    It 'omits DryRun only when explicitly building an apply plan' {
        $plan = New-GuiDebloatPlan -ScriptPath $script:DebloatTestTarget -Options @{ IncludeXbox = $true } -DryRun $false
        $plan.DryRun | Should -BeFalse
        $plan.Arguments | Should -Be '-IncludeXbox'
    }

    It 'rejects unsupported options' {
        { New-GuiDebloatPlan -ScriptPath $script:DebloatTestTarget -Options @{ RemoveEdge = $true } } |
            Should -Throw '*Unknown debloat option*'
    }

    It 'quotes a script path containing spaces' {
        $plan = New-GuiDebloatPlan -ScriptPath 'C:\folder with spaces\debloat-app.ps1' -Options @{}
        $plan.CommandLine | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\folder with spaces\debloat-app.ps1" -DryRun'
    }
}

Describe 'Debloat form integration without production execution' {
    BeforeEach {
        $script:IsAdmin = $false
        $script:Running = $false
        $script:Updating = $false
        $script:Aborted = $false
        $script:Cancelling = $false
        $script:ClosePending = $false
        $script:Run = $null
        $script:Ui = @{}
        $script:Timer = $null
        $script:Preview = $null
        # The real runner refuses production paths whenever this hook is set.
        $script:PromptHook = { param($Request) return 'No' }
        $script:DebloatTestForm = New-WindotsForm
    }
    AfterEach {
        if ($script:Timer) { $script:Timer.Stop(); $script:Timer.Dispose() }
        if ($script:DebloatTestForm) { $script:DebloatTestForm.Dispose() }
        $script:Ui = @{}
        $script:PromptHook = $null
        $script:Running = $false
    }

    It 'selects a safe debloat preview when switching tabs' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        Update-GuiPreview
        $script:Preview.Kind | Should -Be 'Debloat'
        $script:Preview.ScriptPath | Should -Be $script:DebloatTestTarget
        $script:Preview.DryRun | Should -BeTrue
        $script:Preview.Arguments | Should -Be '-DryRun -SkipDefaultApps'
        $script:Ui.PreviewBox.Text | Should -Be $script:Preview.CommandLine
    }

    It 'updates the debloat preview when an option is checked' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.IncludeXbox.Checked = $true
        $script:Preview.Arguments | Should -Match '-DryRun'
        $script:Preview.Arguments | Should -Match '-IncludeXbox'
        $script:Preview.Arguments | Should -Match '-SkipDefaultApps'
        $script:Ui.PreviewBox.Text | Should -Be $script:Preview.CommandLine
    }

    It 'keeps debloat options out of the installer plan when switching back' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.All.Checked = $true
        $script:Ui.TaskTabs.SelectedIndex = 0
        Update-GuiPreview
        $script:Ui.PreviewBox.Text | Should -Match 'install\.ps1'
        $script:Ui.PreviewBox.Text | Should -Not -Match 'debloat-app\.ps1|-DryRun|-All\b'
    }

    It 'starts with no app selected and synchronously previews the first check and uncheck' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        $catalog = @(Get-DebloatAppCatalog)
        $script:Ui.DebloatAppsList.Items.Count | Should -Be $catalog.Count
        $script:Ui.DebloatAppsList.CheckedItems.Count | Should -Be 0
        $script:Ui.DebloatAppsList.SetItemChecked(0, $true)
        $script:Ui.DebloatSelectedApps.Count | Should -Be 1
        $script:Preview.Arguments | Should -Match ([regex]::Escape($catalog[0].Key))
        $script:Preview.Arguments | Should -Not -Match '-SkipDefaultApps'
        $script:Ui.DebloatAppsList.SetItemChecked(0, $false)
        $script:Ui.DebloatSelectedApps.Count | Should -Be 0
        $script:Preview.Arguments | Should -Match '-SkipDefaultApps'
    }

    It 'selects all and clears app selection using the form buttons' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:DebloatTestForm.Show()
        [System.Windows.Forms.Application]::DoEvents()
        $script:Ui.DebloatSelectAllButton.PerformClick()
        $script:Ui.DebloatAppsList.CheckedItems.Count | Should -Be @(Get-DebloatAppCatalog).Count
        $script:Ui.DebloatSelectedApps.Count | Should -Be @(Get-DebloatAppCatalog).Count
        $script:Ui.DebloatClearAppsButton.PerformClick()
        $script:Ui.DebloatAppsList.CheckedItems.Count | Should -Be 0
        $script:Preview.Arguments | Should -Match '-SkipDefaultApps'
    }

    It 'keeps the same selected app in preview and apply' {
        Mock Start-GuiChild { return @{ Process = [pscustomobject]@{ Id = 4242 }; OutFile = 'test-selection.log' } }
        $script:PromptHook = { param($Request) return 'Yes' }
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatAppsList.SetItemChecked(0, $true)
        $previewArguments = $script:Preview.Arguments
        Invoke-GuiRunClick -ApplyDebloat
        $script:Preview.Arguments | Should -Be ($previewArguments -replace '^\-DryRun\s*', '')
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -eq $script:DebloatTestTarget -and $ArgumentText -match 'Microsoft.BingNews' -and
            $ArgumentText -notmatch '-DryRun|-SkipDefaultApps'
        }
    }

    It 'locks task selection, apply and cleanup options during a run' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        Set-GuiBusyState -Busy $true
        $script:Ui.TaskTabs.Enabled | Should -BeFalse
        $script:Ui.ApplyDebloatButton.Enabled | Should -BeFalse
        $script:Ui.DebloatAppsList.Enabled | Should -BeFalse
        $script:Ui.DebloatSelectAllButton.Enabled | Should -BeFalse
        $script:Ui.DebloatClearAppsButton.Enabled | Should -BeFalse
        foreach ($checkBox in $script:Ui.DebloatOptions.Values) {
            $checkBox.Enabled | Should -BeFalse
        }
        Set-GuiBusyState -Busy $false
        Update-GuiPreview
        $script:Ui.TaskTabs.Enabled | Should -BeTrue
        $script:Ui.ApplyDebloatButton.Enabled | Should -BeTrue
        foreach ($checkBox in $script:Ui.DebloatOptions.Values) {
            $checkBox.Enabled | Should -BeTrue
        }
    }

    It 'routes the default Run action to debloat with DryRun and selected options' {
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 4242 }; OutFile = 'test-preview.log' }
        }
        $script:PromptHook = { param($Request) return 'Yes' }
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.IncludeXbox.Checked = $true
        Invoke-GuiRunClick
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -eq $script:DebloatTestTarget -and $ArgumentText -match '-DryRun' -and $ArgumentText -match '-IncludeXbox' -and $ArgumentText -match '-SkipDefaultApps'
        }
        $script:Running | Should -BeTrue
        $script:Timer.Enabled | Should -BeTrue
        $script:Preview.DryRun | Should -BeTrue
    }

    It 'routes confirmed Apply to debloat without DryRun and preserves selected options' {
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 4242 }; OutFile = 'test-apply.log' }
        }
        $script:IsAdmin = $true
        $script:PromptHook = { param($Request) return 'Yes' }
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.All.Checked = $true
        $script:Ui.DebloatOptions.RemoveOneDrive.Checked = $true
        Invoke-GuiRunClick -ApplyDebloat
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -eq $script:DebloatTestTarget -and $ArgumentText -match '-All' -and $ArgumentText -match '-RemoveOneDrive' -and $ArgumentText -match '-SkipDefaultApps' -and $ArgumentText -notmatch '-DryRun'
        }
        $script:Running | Should -BeTrue
        $script:Preview.DryRun | Should -BeFalse
        $script:Ui.PreviewBox.Text | Should -Be $script:Preview.CommandLine
        $script:Ui.PreviewBox.Text | Should -Not -Match '-DryRun'
    }

    It 'applies Phone Link under StrictMode and confirms the current-user scope' {
        Set-StrictMode -Version Latest
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 4242 }; OutFile = 'test-phone-link-apply.log' }
        }
        $script:PromptHook = {
            param($Request)
            $script:CapturedCleanupPrompt = $Request.Text
            return 'Yes'
        }
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.IncludePhoneLink.Checked = $true

        Invoke-GuiRunClick -ApplyDebloat

        $script:CapturedCleanupPrompt | Should -Match 'current user'
        $script:CapturedCleanupPrompt | Should -Match 'Microsoft\.YourPhone|IncludePhoneLink'
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -eq $script:DebloatTestTarget -and
            $ArgumentText -match '-IncludePhoneLink' -and
            $ArgumentText -match '-SkipDefaultApps' -and
            $ArgumentText -notmatch '-DryRun'
        }
        $script:Running | Should -BeTrue
    }

    It 'does not launch cleanup when confirmation is declined' {
        Mock Start-GuiChild { throw 'TEST BARRIER: unexpected child launch' }
        $script:Ui.TaskTabs.SelectedIndex = 1
        Invoke-GuiRunClick -ApplyDebloat
        Should -Invoke Start-GuiChild -Times 0 -Exactly
    }

    It 'blocks nonadmin OneDrive cleanup before starting a child' {
        Mock Start-GuiChild { throw 'TEST BARRIER: unexpected child launch' }
        $script:PromptHook = { param($Request) return 'Yes' }
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.RemoveOneDrive.Checked = $true
        Invoke-GuiRunClick -ApplyDebloat
        Should -Invoke Start-GuiChild -Times 0 -Exactly
        $script:Running | Should -BeFalse
    }

    It 'blocks nonadmin restore-point cleanup before starting a child' {
        Mock Start-GuiChild { throw 'TEST BARRIER: unexpected child launch' }
        $script:PromptHook = { param($Request) return 'Yes' }
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatOptions.CreateRestorePoint.Checked = $true
        Invoke-GuiRunClick -ApplyDebloat
        Should -Invoke Start-GuiChild -Times 0 -Exactly
        $script:Running | Should -BeFalse
    }

    It 'filters the debloat checklist by search text and installed status after scan' {
        $script:Ui.TaskTabs.SelectedIndex = 1
        $script:Ui.DebloatSearchBox.Text = 'Clipchamp'
        $script:Ui.DebloatAppsList.Items.Count | Should -Be 1
        $script:Ui.DebloatAppsList.Items[0].Key | Should -Be 'Clipchamp.Clipchamp'
        $script:Ui.DebloatAppsList.SetItemChecked(0, $true)
        $script:Ui.DebloatSelectedApps | Should -Contain 'Clipchamp.Clipchamp'

        $script:Ui.DebloatSearchBox.Text = ''
        $script:Ui.DebloatAppsList.Items.Count | Should -Be @(Get-DebloatAppCatalog).Count
        $script:Ui.DebloatSelectedApps | Should -Contain 'Clipchamp.Clipchamp'

        Mock Get-GuiInstalledAppxNames {
            $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            [void]$set.Add('Clipchamp.Clipchamp')
            [void]$set.Add('Microsoft.BingNews')
            return $set
        }
        Update-GuiDebloatInstalledStatus
        $script:Ui.DebloatInstalledOnlyBox.Enabled | Should -BeTrue
        $script:Ui.DebloatScanButton.Text | Should -Be 'Scanned (2)'

        $script:Ui.DebloatInstalledOnlyBox.Checked = $true
        $script:Ui.DebloatAppsList.Items.Count | Should -Be 2
        ($script:Ui.DebloatAppsList.Items[0].DisplayText) | Should -Match '\[Installed\]'
    }

    It 'blocks the real debloat path at the runner while a prompt hook is installed' {
        # Assert-GuiLogDir is a second barrier: a missing production-path guard
        # must fail before any Process.Start call, even when this test regresses.
        Mock Assert-GuiLogDir { throw 'TEST BARRIER: production guard was bypassed' }
        { Start-GuiChild -ScriptPath $script:DebloatTestTarget -ArgumentText '-All' } |
            Should -Throw '*Refusing to start*'
        Should -Invoke Assert-GuiLogDir -Times 0 -Exactly
    }
}
