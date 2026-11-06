#Requires -Version 5.1
<#
    Static safety / contract checks for install.ps1 and backup.ps1.

    install.ps1 is NEVER executed here: it changes the user's PATH, environment
    variables, Scoop installation and profile files. These tests only inspect
    its AST and source text.
#>

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot

    function Get-ParsedScript {
        param([Parameter(Mandatory)][string] $Path)
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        if ($errors) { throw "Cannot parse $Path : $($errors[0].Message)" }
        return $ast
    }

    function Get-ParameterNames {
        param([Parameter(Mandatory)] $Ast)
        return @($Ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    }

    $script:InstallPath = Join-Path $script:RepoRoot 'install.ps1'
    $script:BackupPath  = Join-Path $script:RepoRoot 'backup.ps1'
    $script:DebloatPath = Join-Path $script:RepoRoot 'debloat-app.ps1'

    $script:InstallAst = Get-ParsedScript $script:InstallPath
    $script:BackupAst  = Get-ParsedScript $script:BackupPath
    $script:DebloatAst = Get-ParsedScript $script:DebloatPath

    $script:InstallText = Get-Content -LiteralPath $script:InstallPath -Raw
    $script:BackupText  = Get-Content -LiteralPath $script:BackupPath -Raw
    $script:DebloatText = Get-Content -LiteralPath $script:DebloatPath -Raw

    # Comment-free source text: install.ps1 keeps a legacy cleanup that names the
    # old DSH shims in comments and string literals, so the textual assertions
    # below must only look at executable tokens.
    $installTokens = $null
    $installErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($script:InstallPath, [ref]$installTokens, [ref]$installErrors)
    $script:InstallCode = (@($installTokens | Where-Object {
        $_.Kind -ne [System.Management.Automation.Language.TokenKind]::Comment -and
        $_.Kind -ne [System.Management.Automation.Language.TokenKind]::CommentLine
    } | ForEach-Object { $_.Text }) -join ' ')
}

Describe 'PowerShell 7 requirement' {
    It 'install.ps1 declares #Requires -Version 7.0' {
        $script:InstallAst.ScriptRequirements | Should -Not -BeNullOrEmpty
        $script:InstallAst.ScriptRequirements.RequiredPSVersion | Should -Be ([version]'7.0')
    }

    It 'backup.ps1 declares #Requires -Version 7.0' {
        $script:BackupAst.ScriptRequirements | Should -Not -BeNullOrEmpty
        $script:BackupAst.ScriptRequirements.RequiredPSVersion | Should -Be ([version]'7.0')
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
        $function = $script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $node.Name -eq 'Install-Scoop'
        }, $true) | Select-Object -First 1

        $function | Should -Not -BeNullOrEmpty
        $function.Extent.Text | Should -Match 'Test-IsAdministrator'
        $function.Extent.Text | Should -Match '\bthrow\b'
        $function.Extent.Text | Should -Match 'not elevated|NORMAL'
    }

    It 'does not elevate itself' {
        # debloat.cmd asks for UAC; the bootstrap must stay per-user.
        $script:InstallText | Should -Not -Match '-Verb\s+RunAs'
    }

    It 'keeps a non-empty, bucket-qualified default app list' {
        $assignment = $script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $node.Left.Extent.Text -eq '$DefaultApps'
        }, $true) | Select-Object -First 1

        $assignment | Should -Not -BeNullOrEmpty
        $apps = @($assignment.Right.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.StringConstantExpressionAst]
        }, $true) | ForEach-Object { $_.Value })

        $apps.Count | Should -BeGreaterThan 0
        foreach ($app in $apps) {
            $app | Should -Match '^[^/]+/[^/]+$' -Because "'$app' must use the <bucket>/<app> form"
        }
    }
}

Describe 'install.ps1 no longer ships DeepSeek Harness' {
    It 'install.ps1 contains no DSH reference' {
        # (?<!...) instead of \b: \b never matches inside Set-DshCli, $DshExe or
        # Get-DshRelease because a word character follows "sh". Case-insensitive
        # on purpose (PowerShell -match is), so DSH_CLI and Set-Dsh are caught
        # too; the only allowed spelling is the exact lowercase shim file name
        # ('dsh' / 'dsh.cmd') that the legacy cleanup deletes.
        $script:InstallCode | Should -Not -Match '(?i)(?<![A-Za-z0-9])dsh(?![''.])' -Because 'the bootstrap installs opencode instead of DeepSeek Harness'
        $script:InstallCode | Should -Not -Match '(?i)DeepSeek|Harness' -Because 'no DeepSeek Harness install code may come back'
    }

    It 'install.ps1 does not download or silently run a remote installer' {
        $silent = @($script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Start-Process' -and
            $node.Extent.Text -match '(?i)/S\b|/SILENT|/VERYSILENT'
        }, $true))

        $silent.Count | Should -Be 0 -Because 'a Start-Process ... /S section is exactly how the DSH installer was deployed'
        $script:InstallCode | Should -Not -Match '(?i)deepseek\.com'
        $script:InstallCode | Should -Not -Match "(?i)-ArgumentList\s+\W*/S\b"

        $downloads = @($script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -in @('Invoke-WebRequest', 'Invoke-RestMethod', 'Start-BitsTransfer')
        }, $true))

        foreach ($download in $downloads) {
            $download.Extent.Text | Should -Match 'get\.scoop\.sh' -Because 'get.scoop.sh is the only remote download this bootstrap needs'
        }
    }

    It 'does not verify a downloaded hash with SHA-512' {
        $script:InstallCode | Should -Not -Match '(?i)Sha512|FromHexString|Convert-HexToBase64|Test-FileSha512' -Because 'the DSH release check used a SHA-512 sidecar; opencode comes from Scoop'
    }

    It 'does not write shims into the user profile' {
        $script:InstallCode | Should -Not -Match 'ELECTRON_RUN_AS_NODE'
        $script:InstallCode | Should -Not -Match '(?i)Add-UserPath' -Because 'shim writing and PATH edits belong to Scoop, not to this script'
    }

    It 'no $Dsh* variable survives' {
        $dshVariables = @($script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $node.VariablePath.UserPath -match '(?i)^(?:[A-Za-z]+:)?dsh'
        }, $true))

        $dshVariables.Count | Should -Be 0
    }

    It 'default app list pins the opencode Scoop packages' {
        $assignment = $script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $node.Left.Extent.Text -eq '$DefaultApps'
        }, $true) | Select-Object -First 1

        $assignment | Should -Not -BeNullOrEmpty
        $apps = @($assignment.Right.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.StringConstantExpressionAst]
        }, $true) | ForEach-Object { $_.Value })

        $apps | Should -Contain 'versions/opencode2'
        $apps | Should -Contain 'versions/opencode2-desktop'
    }

    It 'buckets include versions for the opencode packages' {
        $assignment = $script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $node.Left.Extent.Text -eq '$Buckets'
        }, $true) | Select-Object -First 1

        $assignment | Should -Not -BeNullOrEmpty
        $buckets = @($assignment.Right.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.StringConstantExpressionAst]
        }, $true) | ForEach-Object { $_.Value })

        $buckets | Should -Contain 'versions'
    }

    It 'summary still reports opencode' {
        # Positive control: the absence checks above must not be satisfied by a
        # summary that silently dropped the opencode entry as well.
        $summary = $script:InstallAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $node.Name -eq 'Write-Summary'
        }, $true) | Select-Object -First 1

        $summary | Should -Not -BeNullOrEmpty
        $summary.Extent.Text | Should -Match 'opencode'
    }

    It 'summary no longer reports dsh' {
        $script:InstallText | Should -Not -Match "dsh\s*=" -Because 'the install summary must not advertise a dsh CLI'
    }
}

Describe 'backup.ps1 contract' {
    It 'only deletes when -Mirror is explicitly requested' {
        # The destructive Remove-Item is inside "if ($Mirror)" and -Mirror is
        # rejected unless the destination is inside the repository.
        $removeCommands = @($script:BackupAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Remove-Item'
        }, $true))

        $removeCommands.Count | Should -BeGreaterThan 0
        $script:BackupText | Should -Match 'if\s*\(\s*\$Mirror\s*\)'
        $script:BackupText | Should -Match 'only works with a destination inside the repository'
    }

    It 'documents the -Destination and -Mirror parameters' {
        $names = Get-ParameterNames $script:BackupAst
        $names | Should -Contain 'Destination'
        $names | Should -Contain 'Mirror'
    }
}
