#Requires -Version 7.0
<#
    Contract, safety, and GUI integration tests for installed-app scanning
    and clean uninstall (scripts\app-inventory.ps1 & scripts\uninstall-app.ps1).
    Never uninstalls any real app on the host machine.
#>

BeforeAll {
    . (Join-Path $PSScriptRoot 'Common.ps1')

    $script:InventoryPath = Join-Path $script:RepoRoot 'scripts\app-inventory.ps1'
    $script:UninstallPath = Join-Path $script:RepoRoot 'scripts\uninstall-app.ps1'
    $script:InstallScript = Join-Path $script:RepoRoot 'scripts\install.ps1'
    $script:UninstallAst  = Get-ParsedScript $script:UninstallPath

    . $script:InventoryPath
    . (Join-Path $script:RepoRoot 'scripts\gui-logic.ps1')
    . (Join-Path $script:RepoRoot 'scripts\gui-runner.ps1')
    . (Join-Path $script:RepoRoot 'scripts\debloat-catalog.ps1')

    # Extract Split-UninstallCommand from uninstall-app.ps1 without running main flow.
    $splitAst = Get-FunctionAst -Ast $script:UninstallAst -Name 'Split-UninstallCommand'
    if (-not $splitAst) { throw 'Split-UninstallCommand not found in uninstall-app.ps1.' }
    . ([scriptblock]::Create($splitAst.Extent.Text))

    # Extract GUI functions for tab integration tests.
    $guiAst = Get-ParsedScript (Join-Path $script:RepoRoot 'windots-gui.ps1')
    foreach ($node in $guiAst.EndBlock.Statements) {
        if ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
            . ([scriptblock]::Create($node.Extent.Text))
        }
    }
    $script:PresetKeys = @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')
    $script:PresetLabels = @('Full install', 'Config only', 'Apps only', 'Nothing', 'Custom')
}

Describe 'app-inventory.ps1 safety guards' {
    It 'protects essential Windows apps and Scoop itself' {
        Test-ProtectedInstalledApp -Name 'Microsoft.WindowsStore' -Source 'Store' | Should -BeTrue
        Test-ProtectedInstalledApp -Name 'Microsoft.WindowsTerminal' -Source 'Store' | Should -BeTrue
        Test-ProtectedInstalledApp -Name 'Microsoft.EdgeWebView2Runtime' -Source 'Store' | Should -BeTrue
        Test-ProtectedInstalledApp -Name 'scoop' -Source 'Scoop' | Should -BeTrue

        Test-ProtectedInstalledApp -Name 'SampleUserApp' -Source 'Win32' | Should -BeFalse
        Test-ProtectedInstalledApp -Name 'neovim' -Source 'Scoop' | Should -BeFalse
        Test-ProtectedInstalledApp -Name 'SpotifyAB.SpotifyMusic' -Source 'Store' | Should -BeFalse
    }

    It 'rejects dangerous root, system, profile and vendor directories in Test-SafeLeftoverPath' {
        foreach ($unsafe in @(
                'C:\'
                'C:\Windows'
                'C:\Windows\System32\drivers'
                $env:ProgramFiles
                $env:USERPROFILE
                $env:APPDATA
                $env:LOCALAPPDATA
                $env:ProgramData
                (Join-Path $env:APPDATA 'Microsoft')
                (Join-Path $env:LOCALAPPDATA 'Temp')
                (Join-Path $env:USERPROFILE 'scoop')
            )) {
            Test-SafeLeftoverPath -Path $unsafe | Should -BeFalse -Because "'$unsafe' must never be deleted"
        }

        $safeDir = Join-Path $TestDrive 'AppData\DemoToolApp'
        Test-SafeLeftoverPath -Path $safeDir | Should -BeTrue
    }

    It 'discovers safe app leftover directories inside search roots without touching outside paths' {
        $fakeRoot = Join-Path $TestDrive 'FakeAppData'
        $appDataDir = Join-Path $fakeRoot 'MySampleTool'
        $installDir = Join-Path $TestDrive 'InstallRoot\MySampleTool'
        New-Item -ItemType Directory -Path $appDataDir, $installDir -Force | Out-Null

        $app = [pscustomobject]@{
            Id                = 'win32:HKCU:MySampleTool'
            Name              = 'MySampleTool'
            Source            = 'Win32'
            InstallLocation   = $installDir
            PackageFamilyName = ''
        }

        $found = @(Find-AppLeftoverPath -App $app -SearchRoots @($fakeRoot))
        $found | Should -Contain ([System.IO.Path]::GetFullPath($installDir).TrimEnd('\'))
        $found | Should -Contain ([System.IO.Path]::GetFullPath($appDataDir).TrimEnd('\'))
    }
}

Describe 'uninstall-app.ps1 parser and destructive-command guards' {
    It 'parses MSI, quoted, and unquoted uninstall commands cleanly' {
        $msi = Split-UninstallCommand -CommandLine 'MsiExec.exe /I{12345678-1234-1234-1234-1234567890AB}'
        $msi.FilePath | Should -Be 'msiexec.exe'
        $msi.ArgumentList | Should -Match '/X\{12345678-1234-1234-1234-1234567890AB\}'
        $msi.ArgumentList | Should -Match '/qn'

        $quoted = Split-UninstallCommand -CommandLine '"C:\Program Files\Demo App\unins000.exe" /SILENT'
        $quoted.FilePath | Should -Be 'C:\Program Files\Demo App\unins000.exe'
        $quoted.ArgumentList | Should -Be '/SILENT'

        $unquoted = Split-UninstallCommand -CommandLine 'C:\Apps\My Tool\uninstall.exe --quiet'
        $unquoted.FilePath | Should -Be 'C:\Apps\My Tool\uninstall.exe'
        $unquoted.ArgumentList | Should -Be '--quiet'
    }

    It 'guards every destructive cmdlet behind a $DryRun check' {
        $destructive = @('Remove-Item', 'Remove-AppxPackage', 'Remove-AppxProvisionedPackage', 'Start-Process', 'Checkpoint-Computer')
        $commands = @($script:UninstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -in $destructive
        }, $true))

        $commands.Count | Should -BeGreaterThan 0
        foreach ($command in $commands) {
            $owner = $command.Parent
            while ($owner -and $owner -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) {
                $owner = $owner.Parent
            }
            $owner | Should -Not -BeNullOrEmpty
            $owner.Extent.Text | Should -Match '\$DryRun' -Because "$($command.GetCommandName()) in $($owner.Name) must be guarded by `$DryRun"
        }
    }

    It 'runs -List and -DryRun safely without modifying the system' {
        $listOutput = & $script:UninstallPath -List -Source Scoop *>&1 | Out-String
        $? | Should -BeTrue
        $listOutput | Should -Match 'Scanning installed applications'

        $dryOutput = & $script:UninstallPath -Apps 'scoop:nonexistent-test-app-9999' -CleanLeftovers -DryRun *>&1 | Out-String
        $? | Should -BeTrue
        $dryOutput | Should -Match 'Dry-run completed'
    }
}

Describe 'New-GuiUninstallPlan' {
    It 'builds DryRun preview and apply commands with CleanLeftovers and CreateRestorePoint' {
        $preview = New-GuiUninstallPlan -ScriptPath 'C:\repo\scripts\uninstall-app.ps1' `
            -Apps @('scoop:neovim', 'win32:HKCU:Demo', 'scoop:neovim') -CleanLeftovers
        $preview.Kind | Should -Be 'Uninstall'
        $preview.DryRun | Should -BeTrue
        $preview.SkipScoop | Should -BeTrue
        $preview.Arguments | Should -Be '-DryRun -Apps "scoop:neovim,win32:HKCU:Demo" -CleanLeftovers'

        $apply = New-GuiUninstallPlan -ScriptPath 'C:\my repo\scripts\uninstall-app.ps1' `
            -Apps @('appx:Demo.App') -CleanLeftovers -CreateRestorePoint -DryRun $false
        $apply.DryRun | Should -BeFalse
        $apply.Arguments | Should -Be '-Apps appx:Demo.App -CleanLeftovers -CreateRestorePoint'
        $apply.CommandLine | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\my repo\scripts\uninstall-app.ps1" -Apps appx:Demo.App -CleanLeftovers -CreateRestorePoint'
    }
}

Describe 'GUI Uninstall Apps tab integration' {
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
        $script:PromptHook = { param($Request) return 'No' }
        $script:UninstallForm = New-WindotsForm
        $script:UninstallForm.Show()
    }
    AfterEach {
        if ($script:Timer) { $script:Timer.Stop(); $script:Timer.Dispose() }
        if ($script:UninstallForm) { $script:UninstallForm.Dispose() }
        $script:Ui = @{}
        $script:PromptHook = $null
        $script:Running = $false
    }

    It 'scans, filters by search and source, previews DryRun, and launches clean uninstall safely' {
        Set-StrictMode -Version Latest
        Mock Get-InstalledAppInventory {
            return @(
                [pscustomobject]@{ Id = 'scoop:demo-cli'; Name = 'demo-cli'; Version = '1.2.0'; Publisher = 'Scoop'; Source = 'Scoop'; Scope = 'User'; InstallLocation = 'C:\Users\demo\scoop\apps\demo-cli' }
                [pscustomobject]@{ Id = 'win32:HKLM:BigSuite'; Name = 'Big Suite'; Version = '4.0'; Publisher = 'Acme'; Source = 'Win32'; Scope = 'Machine'; InstallLocation = 'C:\Program Files\BigSuite' }
                [pscustomobject]@{ Id = 'appx:Demo.StoreApp'; Name = 'Demo Store App'; Version = '2.1'; Publisher = 'Demo'; Source = 'Store'; Scope = 'User'; InstallLocation = '' }
            )
        }
        Mock Start-GuiChild {
            return @{ Process = [pscustomobject]@{ Id = 8484 }; OutFile = 'test-uninstall.log' }
        }

        $script:Ui.TaskTabs.SelectedIndex = 4
        Update-GuiPreview
        $script:Ui.RunButton.Text | Should -Be '&Preview uninstall'
        $script:Ui.ApplyUninstallButton.Visible | Should -BeTrue
        $script:Ui.RunButton.Enabled | Should -BeFalse
        $script:Ui.ApplyUninstallButton.Enabled | Should -BeFalse

        Invoke-GuiUninstallScan
        $script:Ui.UninstallAppsList.Items.Count | Should -Be 3
        $script:Ui.UninstallScanButton.Text | Should -Be 'Rescan (3)'

        # Filter by source = Scoop
        $script:Ui.UninstallSourceBox.SelectedItem = 'Scoop'
        $script:Ui.UninstallAppsList.Items.Count | Should -Be 1
        $script:Ui.UninstallAppsList.SetItemChecked(0, $true)
        $script:Ui.UninstallSelectedApps | Should -Contain 'scoop:demo-cli'
        $script:Preview.Arguments | Should -Be '-DryRun -Apps scoop:demo-cli -CleanLeftovers'
        $script:Ui.RunButton.Enabled | Should -BeTrue
        $script:Ui.ApplyUninstallButton.Enabled | Should -BeTrue

        # Launch confirmed clean uninstall (per-user Scoop app works non-admin)
        $script:PromptHook = { param($Request) return 'Yes' }
        Invoke-GuiRunClick -ApplyUninstall
        Should -Invoke Start-GuiChild -Times 1 -Exactly -ParameterFilter {
            $ScriptPath -like '*uninstall-app.ps1' -and
            $ArgumentText -eq '-Apps scoop:demo-cli -CleanLeftovers'
        }
    }

    It 'blocks non-admin machine-wide Win32 uninstall before starting a child' {
        Mock Get-InstalledAppInventory {
            return @(
                [pscustomobject]@{ Id = 'win32:HKLM:BigSuite'; Name = 'Big Suite'; Version = '4.0'; Publisher = 'Acme'; Source = 'Win32'; Scope = 'Machine'; InstallLocation = 'C:\Program Files\BigSuite' }
            )
        }
        Mock Start-GuiChild { throw 'TEST BARRIER: unexpected child launch' }
        $script:PromptHook = { param($Request) return 'Yes' }

        $script:Ui.TaskTabs.SelectedIndex = 4
        Invoke-GuiUninstallScan
        $script:Ui.UninstallAppsList.SetItemChecked(0, $true)

        Invoke-GuiRunClick -ApplyUninstall
        Should -Invoke Start-GuiChild -Times 0 -Exactly
        $script:Running | Should -BeFalse
    }

    It 'blocks production uninstall-app.ps1 at the runner while a prompt hook is installed' {
        Mock Assert-GuiLogDir { throw 'TEST BARRIER: production guard was bypassed' }
        { Start-GuiChild -ScriptPath $script:UninstallPath -ArgumentText '-Apps scoop:demo' } |
            Should -Throw '*Refusing to start*'
        Should -Invoke Assert-GuiLogDir -Times 0 -Exactly
    }
}
