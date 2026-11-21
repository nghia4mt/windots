#Requires -Version 5.1
<#
    Safety invariants for debloat-app.ps1 (a destructive script).

    The non-dry-run paths are NEVER executed. The only execution is
    `debloat-app.ps1 -DryRun`, which is read-only by contract and is verified
    to produce a plan without reporting any removal.
#>

BeforeAll {
    . (Join-Path $PSScriptRoot 'Common.ps1')

    $script:ScriptPath = Join-Path $script:RepoRoot 'scripts\debloat-app.ps1'
    $script:Ast = Get-ParsedScript $script:ScriptPath

    function Test-MentionsDryRun {
        param([string] $Text)
        return [bool]($Text -match '\$DryRun\b')
    }

    function Test-NegatedDryRun {
        param([string] $Text)
        return [bool]($Text -match '-not\s*\(?\s*\$DryRun\b')
    }

    function Test-PositiveDryRun {
        param([string] $Text)
        return ((Test-MentionsDryRun $Text) -and -not (Test-NegatedDryRun $Text))
    }

    function Test-BlockTerminates {
        param($Block)

        $terminators = @(
            [System.Management.Automation.Language.ReturnStatementAst]
            [System.Management.Automation.Language.ExitStatementAst]
            [System.Management.Automation.Language.ThrowStatementAst]
            [System.Management.Automation.Language.ContinueStatementAst]
            [System.Management.Automation.Language.BreakStatementAst]
        )

        foreach ($statement in $Block.Statements) {
            foreach ($type in $terminators) {
                if ($statement -is $type) { return $true }
            }
        }
        return $false
    }

    function Test-DryRunGuarded {
        param($Command)

        # 1) The command sits in a branch that can only run when DryRun is off:
        #    - body of "if (-not $DryRun) { ... }"
        #    - else branch of "if (...) { } elseif ($DryRun) { } else { ... }"
        $child = $Command
        while ($child.Parent) {
            $parent = $child.Parent

            if ($parent -is [System.Management.Automation.Language.IfStatementAst]) {
                foreach ($clause in $parent.Clauses) {
                    $inBody =
                        $Command.Extent.StartOffset -ge $clause.Item2.Extent.StartOffset -and
                        $Command.Extent.EndOffset   -le $clause.Item2.Extent.EndOffset

                    if ($inBody -and (Test-NegatedDryRun $clause.Item1.Extent.Text)) {
                        return $true
                    }
                }

                if ($parent.ElseClause -and $child -eq $parent.ElseClause) {
                    $conditions = ($parent.Clauses | ForEach-Object { $_.Item1.Extent.Text }) -join ' '
                    if (Test-PositiveDryRun $conditions) { return $true }
                }
            }

            $child = $parent
        }

        # 2) An earlier guard in the same block exits/returns when DryRun is on,
        #    so any following statement is protected (this covers a guard at the
        #    top of a function such as Disable-OneDrive).
        $node = $Command
        while ($node.Parent) {
            $parent = $node.Parent

            if ($parent -is [System.Management.Automation.Language.StatementBlockAst] -or
                $parent -is [System.Management.Automation.Language.NamedBlockAst]) {
                $containing = $parent.Statements | Where-Object {
                    $_.Extent.StartOffset -le $Command.Extent.StartOffset -and
                    $_.Extent.EndOffset   -ge $Command.Extent.EndOffset
                } | Select-Object -First 1

                if ($containing) {
                    foreach ($statement in $parent.Statements) {
                        if ($statement.Extent.StartOffset -ge $containing.Extent.StartOffset) { break }

                        if ($statement -is [System.Management.Automation.Language.IfStatementAst]) {
                            foreach ($clause in $statement.Clauses) {
                                if ((Test-PositiveDryRun $clause.Item1.Extent.Text) -and
                                    (Test-BlockTerminates $clause.Item2)) {
                                    return $true
                                }
                            }
                        }
                    }
                }
            }

            $node = $parent
        }

        return $false
    }

    function Get-ProtectedPatterns {
        $assignment = $script:Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $node.Left.Extent.Text -eq '$Protected'
        }, $true) | Select-Object -First 1

        if (-not $assignment) { return @() }

        return @($assignment.Right.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.StringConstantExpressionAst]
        }, $true) | ForEach-Object { $_.Value })
    }
}

Describe 'debloat-app.ps1 parameters' {
    It 'declares -DryRun and -CreateRestorePoint' {
        $names = @($script:Ast.ParamBlock.Parameters |
            ForEach-Object { $_.Name.VariablePath.UserPath })

        foreach ($expected in @('DryRun', 'CreateRestorePoint', 'All')) {
            $names | Should -Contain $expected
        }
    }

    It '-All is a shortcut for app/policy cleanup, not for OneDrive' {
        $allBlock = $script:Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.IfStatementAst] -and
            $node.Clauses[0].Item1.Extent.Text -match '^\s*\$All\s*$'
        }, $true) | Select-Object -First 1

        $allBlock | Should -Not -BeNullOrEmpty
        $allBlock.Extent.Text | Should -Match 'IncludeXbox'
        $allBlock.Extent.Text | Should -Not -Match 'RemoveOneDrive'
    }

    It 'ships no Edge uninstall feature' {
        $text = Get-ScriptText $script:ScriptPath
        $text | Should -Not -Match '(?i)RemoveEdge|EdgeApps|Get-EdgeSetupPath|Remove-Edge|Test-EdgeInstalled|Disable-EdgeReinstall|EdgeStableProduct|EdgeWebViewProduct'
    }
}

Describe 'debloat-app.ps1 destructive-command guards' {
    It 'guards every destructive cmdlet behind a $DryRun check' {
        $destructive = @(
            'Remove-Item'
            'Remove-AppxPackage'
            'Remove-AppxProvisionedPackage'
            'Remove-ItemProperty'
            'rd'
            'del'
            'Checkpoint-Computer'
        )

        $commands = @($script:Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $destructive -contains $node.GetCommandName()
        }, $true))

        $commands.Count | Should -BeGreaterThan 0

        foreach ($command in $commands) {
            $name = $command.GetCommandName()
            $line = $command.Extent.StartLineNumber
            Test-DryRunGuarded $command |
                Should -BeTrue -Because "$name at line $line must not run during -DryRun"
        }
    }

    It 'protects essential Store / runtime packages' {
        $patterns = Get-ProtectedPatterns
        $patterns.Count | Should -BeGreaterThan 0

        foreach ($expected in @(
            'Microsoft.WindowsStore'
            'Microsoft.WindowsTerminal'
            'Microsoft.WindowsCalculator'
            'Microsoft.EdgeWebView2Runtime*'
            'Microsoft.UI.Xaml*'
        )) {
            $patterns | Should -Contain $expected
        }
    }

    It 'does not create a restore point during -DryRun' {
        $script:Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Checkpoint-Computer'
        }, $true) | ForEach-Object {
            Test-DryRunGuarded $_ | Should -BeTrue
        }
    }

    It 'verifies the OneDrive uninstall instead of assuming it succeeded' {
        # Start-Process can fail, or return a non-zero exit code while the
        # client is still installed: the script has to read the result back.
        $function = Get-FunctionAst $script:Ast 'Disable-OneDrive'

        $function | Should -Not -BeNullOrEmpty
        $function.Extent.Text | Should -Match '-PassThru'
        $function.Extent.Text | Should -Match 'ExitCode'
        $function.Extent.Text | Should -Match '\$script:failed\+\+'
        $function.Extent.Text | Should -Match 'Write-Removed'
    }
}

Describe 'debloat-app.ps1 -DryRun behaviour' {
    It 'reports a plan, exits 0 and leaves the filesystem untouched' {
        $sentinel = Join-Path $TestDrive 'sentinel.txt'
        Set-Content -LiteralPath $sentinel -Value 'must survive a dry run' -Encoding ASCII

        $pwsh = Join-Path $PSHOME 'pwsh.exe'
        if (-not (Test-Path -LiteralPath $pwsh)) { $pwsh = 'pwsh' }

        $output = & $pwsh -NoProfile -File $script:ScriptPath -DryRun 2>&1 | Out-String

        $LASTEXITCODE | Should -Be 0
        $output | Should -Match 'mode: dry-run'
        $output | Should -Match '\[(dry-run|skip)\]'
        $output | Should -Match 'dry-run finished, nothing was removed\.'
        $output | Should -Not -Match '\[removed\]'
        Test-Path -LiteralPath $sentinel | Should -BeTrue
    }
}
