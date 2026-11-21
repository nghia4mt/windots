#Requires -Version 5.1
<#
    Static safety / contract checks for install.ps1 and backup.ps1.

    install.ps1 is NEVER executed here: it changes the user's PATH, environment
    variables, Scoop installation and profile files. These tests only inspect
    its AST and source text.
#>

BeforeAll {
    . (Join-Path $PSScriptRoot 'Common.ps1')

    $script:InstallPath   = Join-Path $script:RepoRoot 'scripts\install.ps1'
    $script:BackupPath    = Join-Path $script:RepoRoot 'scripts\backup.ps1'
    $script:DebloatPath   = Join-Path $script:RepoRoot 'scripts\debloat-app.ps1'
    $script:DoctorPath    = Join-Path $script:RepoRoot 'scripts\doctor.ps1'
    $script:UninstallPath = Join-Path $script:RepoRoot 'scripts\uninstall-app.ps1'
    $script:LibPath       = Join-Path $script:RepoRoot 'scripts\common.ps1'

    $script:InstallAst   = Get-ParsedScript $script:InstallPath
    $script:BackupAst    = Get-ParsedScript $script:BackupPath
    $script:DebloatAst   = Get-ParsedScript $script:DebloatPath
    $script:DoctorAst    = Get-ParsedScript $script:DoctorPath
    $script:UninstallAst = Get-ParsedScript $script:UninstallPath
    $script:LibAst       = Get-ParsedScript $script:LibPath

    $script:InstallText = Get-ScriptText $script:InstallPath

    # Resolved once: several Describes look at the same two helpers.
    $script:TerminalDefaults = Get-FunctionAst $script:InstallAst 'Set-TerminalDefaults'
    $script:ScriptRunner     = Get-FunctionAst $script:InstallAst 'Set-ScriptRunner'
}

Describe 'PowerShell 7 requirement' {
    It 'install.ps1 has a runtime PS7 guard (a 5.1 double-click must not flash and close)' {
        # A #Requires statement is enforced before any line runs, so Windows
        # PowerShell 5.1 would close the window with a one-line error nobody
        # can read. The guard prints a readable message and waits instead.
        $guard = $script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.IfStatementAst] -and
            $node.Clauses[0].Item1.Extent.Text -match 'PSVersionTable\.PSVersion\.Major\s+-lt\s+7'
        }, $true) | Select-Object -First 1

        $guard | Should -Not -BeNullOrEmpty -Because 'the script must detect Windows PowerShell 5.1'
        $guard.Extent.Text | Should -Match '\bexit\s+1\b'
        $guard.Extent.Text | Should -Match 'Start-Sleep'
    }

    It 'backup.ps1, doctor.ps1 and uninstall-app.ps1 declare #Requires -Version 7.0' {
        $script:BackupAst.ScriptRequirements | Should -Not -BeNullOrEmpty
        $script:BackupAst.ScriptRequirements.RequiredPSVersion | Should -Be ([version]'7.0')
        $script:DoctorAst.ScriptRequirements | Should -Not -BeNullOrEmpty
        $script:DoctorAst.ScriptRequirements.RequiredPSVersion | Should -Be ([version]'7.0')
        $script:UninstallAst.ScriptRequirements | Should -Not -BeNullOrEmpty
        $script:UninstallAst.ScriptRequirements.RequiredPSVersion | Should -Be ([version]'7.0')
    }

    It 'debloat-app.ps1 has a runtime PS7 guard (README says it self-checks)' {
        # debloat-app.ps1 deliberately uses a friendly runtime guard instead of
        # #Requires, so that "Run with PowerShell" (5.1) shows a readable
        # message before the window closes.
        $guard = $script:DebloatAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.IfStatementAst] -and
            $node.Clauses[0].Item1.Extent.Text -match 'PSVersionTable\.PSVersion\.Major\s+-lt\s+7'
        }, $true) | Select-Object -First 1

        $guard | Should -Not -BeNullOrEmpty -Because 'the script must detect Windows PowerShell 5.1'
        $guard.Extent.Text | Should -Match '\bexit\s+1\b'
        $guard.Extent.Text | Should -Match 'Start-Sleep'
    }
}

Describe 'install.ps1 contract' {
    It 'exposes the documented switches' {
        $names = Get-ParameterNames $script:InstallAst
        foreach ($expected in @('SkipScoop', 'SkipApps', 'SkipConfig', 'SymlinkConfig', 'Apps')) {
            $names | Should -Contain $expected
        }
    }

    It 'refuses to install Scoop from an elevated shell' {
        $function = Get-FunctionAst $script:InstallAst 'Install-Scoop'

        $function | Should -Not -BeNullOrEmpty
        $function.Extent.Text | Should -Match 'Test-IsAdministrator'
        $function.Extent.Text | Should -Match '\bthrow\b'
        $function.Extent.Text | Should -Match 'not elevated|NORMAL'
    }

    It 'does not elevate itself' {
        # debloat.cmd asks for UAC; the bootstrap must stay per-user.
        $script:InstallText | Should -Not -Match '-Verb\s+RunAs'
    }

    It 'keeps a non-empty, bucket-qualified default app list in config\apps.json' {
        $manifestPath = Join-Path $script:RepoRoot 'config\apps.json'
        Test-Path -LiteralPath $manifestPath | Should -BeTrue
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        $apps = @($manifest.apps | Where-Object { $_.default } | ForEach-Object { [string]$_.spec })

        $apps.Count | Should -BeGreaterThan 0
        foreach ($app in $apps) {
            $app | Should -Match '^[^/]+/[^/]+$' -Because "'$app' must use the <bucket>/<app> form"
        }
        $apps | Should -Contain 'main/neovim'
        $apps | Should -Contain 'extras/antigravity-ide'
        $script:InstallText | Should -Match 'apps\.json'
    }

    It 'sets the execution policy on every run, not only when Scoop is missing' {
        # The policy used to be set inside Install-Scoop, after its "Scoop
        # already installed" early return: on a machine that already had Scoop
        # the policy stayed Restricted and PowerShell refused to load the
        # profile, so every terminal opened with a red error.
        $policy = Get-FunctionAst $script:InstallAst 'Set-UserExecutionPolicy'

        $policy | Should -Not -BeNullOrEmpty
        $policy.Extent.Text | Should -Match 'Set-ExecutionPolicy'
        $policy.Extent.Text | Should -Match '-Scope\s+CurrentUser'
        $policy.Extent.Text | Should -Match 'RemoteSigned'

        @(Get-TopLevelCalls $script:InstallAst 'Set-UserExecutionPolicy').Count |
            Should -Be 1 -Because 'the policy has to be set outside any helper, on every run'
    }

    It 'clears the Mark of the Web from the files it manages' {
        # A profile restored from a downloaded zip keeps its Zone.Identifier and
        # RemoteSigned then refuses to load it.
        $unblock = Get-FunctionAst $script:InstallAst 'Clear-MarkOfTheWeb'

        $unblock | Should -Not -BeNullOrEmpty
        $unblock.Extent.Text | Should -Match 'Unblock-File'

        foreach ($name in @('Restore-PowerShellConfig', 'Install-Scoop')) {
            $function = Get-FunctionAst $script:InstallAst $name

            $function | Should -Not -BeNullOrEmpty
            $function.Extent.Text | Should -Match 'Clear-MarkOfTheWeb' -Because "$name must drop the mark of the web"
        }
    }

    It 'exits non-zero when any app install fails' {
        $script:InstallText | Should -Match '\$script:BootstrapFailed'
        $script:InstallText | Should -Match 'exit 1'
    }
}

Describe 'Windows Terminal defaults' {
    It 'points the Windows Terminal default profile at PowerShell 7' {
        $script:TerminalDefaults | Should -Not -BeNullOrEmpty
        $script:TerminalDefaults.Extent.Text | Should -Match 'defaultProfile'
        $script:TerminalDefaults.Extent.Text | Should -Match '\$PowerShellProfileGuid'
        $script:InstallText | Should -Match '\{574e775e-4f2a-5b96-ac1e-a2962a402336\}'
    }

    It 'makes Windows Terminal the default terminal host' {
        $script:TerminalDefaults.Extent.Text | Should -Match 'HKCU:\\Console\\%%Startup'
        $script:TerminalDefaults.Extent.Text | Should -Match 'DelegationConsole'
        $script:TerminalDefaults.Extent.Text | Should -Match 'DelegationTerminal'
        $script:TerminalDefaults.Extent.Text | Should -Match '\$WindowsTerminalConsole'
        $script:TerminalDefaults.Extent.Text | Should -Match '\$WindowsTerminalHost'
        $script:InstallText | Should -Match '\{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69\}'
        $script:InstallText | Should -Match '\{E12CFF52-A866-4C77-9A90-F570A7AA2C6B\}'
    }

    It 'reads delegation values without assuming they exist' {
        # A fresh machine has an empty %%Startup key; StrictMode turns a missing
        # property into an exception, so read via GetValue() instead.
        $script:TerminalDefaults.Extent.Text | Should -Match "GetValue\('DelegationConsole'\)"
        $script:TerminalDefaults.Extent.Text | Should -Not -Match 'Get-ItemProperty'
    }

    It 'leaves a machine without Windows Terminal alone' {
        $script:TerminalDefaults.Extent.Text | Should -Match 'Test-PathExists \$settingsPath'
        $script:TerminalDefaults.Extent.Text | Should -Match 'skipping'
    }

    It 'runs once from the main flow, outside any helper' {
        @(Get-TopLevelCalls $script:InstallAst 'Set-TerminalDefaults').Count |
            Should -Be 1 -Because 'the terminal defaults are set on every run'
    }

    It 'reports PowerShell 7, Neovim and Antigravity IDE in the summary' {
        $summary = Get-FunctionAst $script:InstallAst 'Write-Summary'

        $summary | Should -Not -BeNullOrEmpty
        $summary.Extent.Text | Should -Match 'pwsh'
        $summary.Extent.Text | Should -Match 'nvim'
        $summary.Extent.Text | Should -Match 'antigravity-ide'
    }
}

Describe '.ps1 runner verb' {
    It 'overrides the per-user Run with PowerShell verb' {
        $script:ScriptRunner | Should -Not -BeNullOrEmpty
        $script:ScriptRunner.Extent.Text | Should -Match 'HKCU:\\Software\\Classes\\SystemFileAssociations\\\.ps1\\Shell\\Windows\.PowerShell\.Run\\Command'
    }

    It 'points that verb at pwsh 7 while keeping the %1 placeholder' {
        $script:ScriptRunner.Extent.Text | Should -Match 'pwsh\.exe'
        $script:ScriptRunner.Extent.Text | Should -Match '-File'
        $script:ScriptRunner.Extent.Text | Should -Match '%1'
    }

    It 'skips the write when the verb already matches' {
        $script:ScriptRunner.Extent.Text | Should -Match 'already run with PowerShell 7'
        $script:ScriptRunner.Extent.Text | Should -Match '\$current -eq \$expected'
    }

    It 'registers a per-user ProgId so double-click also uses PowerShell 7' {
        $script:ScriptRunner.Extent.Text | Should -Match 'Microsoft\.PowerShellScript\.1'
        $script:ScriptRunner.Extent.Text | Should -Match 'shell\\open\\command'
        $script:ScriptRunner.Extent.Text | Should -Match "Classes\\\.ps1'"
        $script:ScriptRunner.Extent.Text | Should -Match '\$existing -eq \$value'
    }

    It 'runs once from the main flow, outside any helper' {
        @(Get-TopLevelCalls $script:InstallAst 'Set-ScriptRunner').Count |
            Should -Be 1 -Because 'the .ps1 verb is fixed on every run'
    }
}

Describe 'install.ps1 ships no agent harness' {
    It 'mentions no DSH anywhere, comments included' {
        # (?<!...) instead of \b: \b never matches inside Set-DshCli, $DshExe or
        # Get-DshRelease because a word character follows "sh". Case-insensitive
        # on purpose (PowerShell -match is), so DSH_CLI and Set-Dsh are caught
        # too. The legacy shim cleanup that used to name 'dsh' / 'dsh.cmd' is
        # gone, so even a comment must not bring the name back.
        $script:InstallText | Should -Not -Match '(?i)(?<![A-Za-z0-9])dsh' -Because 'the bootstrap must not ship DeepSeek Harness'
        $script:InstallText | Should -Not -Match '(?i)DeepSeek|Harness' -Because 'no DeepSeek Harness install code may come back'
        $script:InstallText | Should -Not -Match '(?i)LegacyShims|LegacyBinDir' -Because 'the legacy shim cleanup was removed on purpose'
    }

    It 'only downloads Scoop or the explicitly selected official OpenCode Desktop setup' {
        $silent = @($script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Start-Process' -and
            $node.Extent.Text -match '(?i)/S\b|/SILENT|/VERYSILENT'
        }, $true))

        $silent.Count | Should -Be 0 -Because 'a Start-Process ... /S section is exactly how the DSH installer was deployed'
        $script:InstallText | Should -Not -Match '(?i)deepseek\.com'
        $script:InstallText | Should -Not -Match "(?i)-ArgumentList\s+\W*/S\b"

        $downloads = @($script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -in @('Invoke-WebRequest', 'Invoke-RestMethod', 'Start-BitsTransfer')
        }, $true))

        foreach ($download in $downloads) {
            $owner = $download.Parent
            while ($owner -and $owner -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) {
                $owner = $owner.Parent
            }
            $owner | Should -Not -BeNullOrEmpty
            $owner.Name | Should -BeIn @('Install-Scoop', 'Install-OpenCodeDesktop')
            if ($owner.Name -eq 'Install-Scoop') {
                $download.Extent.Text | Should -Match 'get\.scoop\.sh'
            } else {
                $owner.Extent.Text | Should -Match 'https://opencode\.ai/update/api/latest/desktop/opencode/'
                $owner.Extent.Text | Should -Match 'Get-AuthenticodeSignature'
            }
        }
    }

    It 'does not verify a downloaded hash with SHA-512' {
        $script:InstallText | Should -Not -Match '(?i)Sha512|FromHexString|Convert-HexToBase64|Test-FileSha512' -Because 'the DSH release check used a SHA-512 sidecar; every app now comes from Scoop'
    }

    It 'does not write shims into the user profile' {
        $script:InstallText | Should -Not -Match 'ELECTRON_RUN_AS_NODE'
        $script:InstallText | Should -Not -Match '(?i)Add-UserPath' -Because 'shim writing and PATH edits belong to Scoop, not to this script'
    }

    It 'keeps OpenCode opt-in rather than adding it to the defaults' {
        $manifest = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'config\apps.json') -Raw | ConvertFrom-Json
        $apps = @($manifest.apps | Where-Object { $_.default } | ForEach-Object { [string]$_.spec })

        $apps | Should -Not -Contain 'opencode-cli'
        $apps | Should -Not -Contain 'opencode-desktop'
    }

    It 'does not require a Scoop bucket for opt-in OpenCode installers' {
        $manifest = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'config\apps.json') -Raw | ConvertFrom-Json
        $buckets = @($manifest.buckets | ForEach-Object { [string]$_ })

        $buckets | Should -Not -Contain 'versions'
        $buckets | Should -Contain 'extras'
        $buckets | Should -Contain 'nerd-fonts'
    }

    It 'routes the two opt-in OpenCode choices through dedicated installers' {
        $script:InstallText | Should -Match "'opencode-cli'"
        $script:InstallText | Should -Match "'opencode-desktop'"
        $script:InstallText | Should -Match '@opencode/cli'
        $script:InstallText | Should -Match 'opencode-desktop-win-x64\.exe'
        $script:InstallText | Should -Match 'opencode-desktop-win-arm64\.exe'
    }
}

Describe 'shared helper library' {
    It 'is dot-sourced by every production script' {
        foreach ($path in @($script:InstallPath, $script:BackupPath, $script:DebloatPath, $script:DoctorPath, $script:UninstallPath)) {
            Get-ScriptText $path | Should -Match 'common\.ps1' -Because "$(Split-Path -Leaf $path) must use the shared helpers"
        }
    }

    It 'is no longer copied into the scripts that use it' {
        # Anything a single script still needs may stay local; these helpers are
        # shared, so a local copy is a bug waiting to drift.
        $shared = @(
            'Write-Step'
            'Write-Info'
            'Write-Ok'
            'Write-Warn'
            'Write-Fail'
            'Test-IsAdministrator'
            'Test-PathExists'
            'Test-FileEqual'
            'Get-DocumentsFolder'
            'Copy-Tree'
        )

        foreach ($path in @($script:InstallPath, $script:BackupPath, $script:DebloatPath, $script:DoctorPath, $script:UninstallPath)) {
            $ast = Get-ParsedScript $path
            foreach ($name in $shared) {
                Get-FunctionAst $ast $name | Should -BeNullOrEmpty -Because "$name belongs to scripts\common.ps1"
            }
        }
    }

    It 'defines the canon console helpers' {
        foreach ($name in @('Write-Step', 'Write-Info', 'Write-Ok', 'Write-Warn', 'Write-Fail', 'Test-IsAdministrator', 'Test-PathExists', 'Test-FileEqual', 'Get-DocumentsFolder', 'Copy-Tree')) {
            Get-FunctionAst $script:LibAst $name | Should -Not -BeNullOrEmpty -Because "scripts\common.ps1 must provide $name"
        }

        (Get-FunctionAst $script:LibAst 'Write-Ok').Extent.Text | Should -Match '\[ok\]'
        (Get-FunctionAst $script:LibAst 'Write-Warn').Extent.Text | Should -Match '\[warn\] '
        (Get-FunctionAst $script:LibAst 'Write-Fail').Extent.Text | Should -Match '\[fail\] '
    }
}

Describe 'shipped PowerShell profile' {
    It 'labels the window with the PowerShell version' {
        # Windows Terminal shows the console title, so a title carrying the
        # version makes it obvious a script did not fall back to Windows
        # PowerShell 5.1 or a bare cmd window.
        $profilePath = Join-Path $script:RepoRoot 'config\PowerShell\Microsoft.PowerShell_profile.ps1'
        $profileText = Get-ScriptText $profilePath
        $profileText | Should -Match 'WindowTitle'
        $profileText | Should -Match 'PSVersionTable\.PSVersion'
    }
}
