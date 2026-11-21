#Requires -Version 5.1
<#
    Contract and behavioural checks for scripts\gui-logic.ps1.

    The logic file is dot-sourced once per run here, so the whole suite stays
    headless: no form is created, no child process is started and install.ps1
    is never invoked. Everything asserted below is the frozen contract in
    CONTRIBUTING.md and the public helper contract.
#>

BeforeAll {
    . (Join-Path $PSScriptRoot 'Common.ps1')

    $script:GuiLogicPath  = Join-Path $script:RepoRoot 'scripts\gui-logic.ps1'
    $script:SyntaxTestPath = Join-Path $PSScriptRoot 'Syntax.Tests.ps1'
    $script:GuiText       = Get-ScriptText $script:GuiLogicPath
    $script:GuiAst        = Get-ParsedScript $script:GuiLogicPath

    . $script:GuiLogicPath

    # Parses a printed command line back into the tokens Windows would hand to
    # the child process: whitespace separates, double quotes group, and a run of
    # backslashes before a quote becomes half as many backslashes plus (when the
    # run is odd) a literal quote. Used to prove the preview and the real argv
    # agree instead of comparing two hand-written strings.
    function ConvertFrom-GuiCommandLine {
        param([Parameter(Mandatory)][string] $CommandLine)

        $tokens = [System.Collections.Generic.List[string]]::new()
        $builder = [System.Text.StringBuilder]::new()
        $inQuotes = $false
        $hasToken = $false
        $index = 0

        while ($index -lt $CommandLine.Length) {
            $character = $CommandLine[$index]

            if ($character -eq '\') {
                $count = 0
                while ($index -lt $CommandLine.Length -and $CommandLine[$index] -eq '\') {
                    $count++
                    $index++
                }

                if ($index -lt $CommandLine.Length -and $CommandLine[$index] -eq '"') {
                    [void] $builder.Append('\' * [math]::Floor($count / 2))
                    if ($count % 2 -eq 1) {
                        [void] $builder.Append('"')
                        $index++
                    }
                }
                else {
                    [void] $builder.Append('\' * $count)
                }

                $hasToken = $true
                continue
            }

            if ($character -eq '"') {
                $inQuotes = -not $inQuotes
                $hasToken = $true
                $index++
                continue
            }

            if (-not $inQuotes -and [char]::IsWhiteSpace($character)) {
                if ($hasToken) {
                    $tokens.Add($builder.ToString())
                    [void] $builder.Clear()
                    $hasToken = $false
                }
                $index++
                continue
            }

            [void] $builder.Append($character)
            $hasToken = $true
            $index++
        }

        if ($hasToken) { $tokens.Add($builder.ToString()) }
        return $tokens.ToArray()
    }
}

Describe 'gui-logic.ps1 contract' {
    It 'defines exactly the fifteen GUI logic functions' {
        $names = @($script:GuiAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
        }, $true) | ForEach-Object { $_.Name })

        $names | Should -Be @(
            'Get-GuiPreset'
            'New-GuiArgumentList'
            'Format-GuiArgument'
            'Join-GuiArgumentLine'
            'New-GuiCommandLine'
            'Get-GuiLogLevel'
            'Get-GuiResultText'
            'Get-GuiInstallAppCatalog'
            'Get-GuiAppProfile'
            'Export-GuiAppProfile'
            'Import-GuiAppProfile'
            'New-GuiBackupPlan'
            'New-GuiDoctorPlan'
            'New-GuiDebloatPlan'
            'New-GuiUninstallPlan'
        )
    }

    It 'keeps the frozen parameter names and order' {
        (Get-ParameterNames (Get-FunctionAst $script:GuiAst 'New-GuiArgumentList').Body) |
            Should -Be @('Preset', 'SkipScoop', 'SkipApps', 'SkipConfig', 'SymlinkConfig', 'Apps')
        (Get-ParameterNames (Get-FunctionAst $script:GuiAst 'New-GuiCommandLine').Body) |
            Should -Be @('Preset', 'Apps', 'ScriptPath')
        (Get-ParameterNames (Get-FunctionAst $script:GuiAst 'Format-GuiArgument').Body) |
            Should -Be @('Value')
        (Get-ParameterNames (Get-FunctionAst $script:GuiAst 'Join-GuiArgumentLine').Body) |
            Should -Be @('Arguments')
        (Get-ParameterNames (Get-FunctionAst $script:GuiAst 'Get-GuiLogLevel').Body) |
            Should -Be @('Line')
        (Get-ParameterNames (Get-FunctionAst $script:GuiAst 'Get-GuiResultText').Body) |
            Should -Be @('ExitCode', 'Aborted')
    }

    It 'never references a UI framework' {
        $script:GuiText | Should -Not -Match 'System\.Windows\.Forms'
        $script:GuiText | Should -Not -Match 'PresentationFramework'
    }

    It 'stays silent: no console writes, no #Requires, no output on dot-source' {
        $script:GuiText | Should -Not -Match 'Write-Host'
        $script:GuiText | Should -Not -Match '#Requires'

        $output = . $script:GuiLogicPath
        @($output).Count | Should -Be 0
    }
}

Describe 'Get-GuiPreset' {
    It 'returns the four presets in display order' {
        $presets = Get-GuiPreset

        @($presets.Keys) | Should -Be @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing')
        $presets.Count | Should -Be 4
    }

    It 'describes each preset with flags and a description' {
        $presets = Get-GuiPreset

        foreach ($name in @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing')) {
            $preset = $presets[$name]
            $preset.Description | Should -Not -BeNullOrEmpty -Because "$name needs a description"
            $preset.Contains('SkipScoop') | Should -BeTrue
            $preset.Contains('SkipApps') | Should -BeTrue
            $preset.Contains('SkipConfig') | Should -BeTrue
            $preset.Contains('SymlinkConfig') | Should -BeTrue
        }

        $presets['Full'].SkipScoop | Should -BeFalse
        $presets['Full'].SkipApps | Should -BeFalse
        $presets['Full'].SkipConfig | Should -BeFalse
        $presets['Full'].SymlinkConfig | Should -BeFalse

        $presets['ConfigOnly'].SkipScoop | Should -BeTrue
        $presets['ConfigOnly'].SkipApps | Should -BeTrue
        $presets['ConfigOnly'].SkipConfig | Should -BeFalse

        $presets['AppsOnly'].SkipConfig | Should -BeTrue
        $presets['AppsOnly'].SymlinkConfig | Should -BeTrue
        $presets['AppsOnly'].SkipScoop | Should -BeFalse

        $presets['Nothing'].SkipScoop | Should -BeTrue
        $presets['Nothing'].SkipApps | Should -BeTrue
        $presets['Nothing'].SkipConfig | Should -BeTrue
        $presets['Nothing'].SymlinkConfig | Should -BeTrue
    }
}

Describe 'New-GuiArgumentList presets' {
    It 'builds no arguments for Full' {
        $arguments = New-GuiArgumentList -Preset Full

        @($arguments).Count | Should -Be 0
        @(New-GuiArgumentList -Preset Full).Count | Should -Be 0
    }

    It 'builds -SkipScoop -SkipApps for ConfigOnly' {
        New-GuiArgumentList -Preset ConfigOnly | Should -Be @('-SkipScoop', '-SkipApps')
    }

    It 'builds -SkipConfig -SymlinkConfig for AppsOnly' {
        New-GuiArgumentList -Preset AppsOnly | Should -Be @('-SkipConfig', '-SymlinkConfig')
    }

    It 'builds all four skip flags for Nothing' {
        New-GuiArgumentList -Preset Nothing |
            Should -Be @('-SkipScoop', '-SkipApps', '-SkipConfig', '-SymlinkConfig')
    }

    It 'throws on a preset that does not exist' {
        { New-GuiArgumentList -Preset Bogus } | Should -Throw '*Unknown preset*'
    }

    It 'names every valid preset when the preset is unknown' {
        { New-GuiArgumentList -Preset Bogus } |
            Should -Throw '*Unknown preset*Full*ConfigOnly*AppsOnly*Nothing*Custom*'
        { New-GuiArgumentList -Preset Bogus } | Should -Throw '*Bogus*'
    }
}

Describe 'New-GuiArgumentList Custom' {
    It 'honours the switches' {
        $arguments = New-GuiArgumentList -Preset Custom -SkipScoop -SkipConfig

        $arguments | Should -Be @('-SkipScoop', '-SkipConfig')
    }

    It 'appends -Apps as one comma-joined value' {
        $arguments = New-GuiArgumentList -Preset Custom -SkipConfig -SymlinkConfig -Apps @('Scoop/app1', 'bucket/app2')

        $arguments | Should -Be @('-SkipConfig', '-SymlinkConfig', '-Apps', 'Scoop/app1,bucket/app2')
    }

    It 'ignores blank app entries and accepts -Apps on a non-Custom preset' {
        @(New-GuiArgumentList -Preset Full -Apps @('', ' ')).Count | Should -Be 0
        New-GuiArgumentList -Preset Full -Apps @('a,b') | Should -Be @('-Apps', 'a,b')
    }
}

Describe 'Format-GuiArgument' {
    It 'leaves a plain value unquoted' {
        Format-GuiArgument -Value 'install.ps1' | Should -Be 'install.ps1'
    }

    It 'quotes a path containing spaces' {
        Format-GuiArgument -Value 'C:\Program Files\windots\install.ps1' |
            Should -Be '"C:\Program Files\windots\install.ps1"'
    }

    It 'escapes quotes inside a quoted value' {
        Format-GuiArgument -Value 'say "hi"' | Should -Be '"say \"hi\""'
    }

    It 'quotes an empty value and a comma list' {
        Format-GuiArgument -Value '' | Should -Be '""'
        Format-GuiArgument -Value 'a,b' | Should -Be '"a,b"'
    }

    It 'doubles a trailing backslash so it cannot escape the closing quote' {
        # A naive '"' + value + '"' yields "a b\" - the final quote would be
        # read as escaped and the argument would swallow whatever follows.
        Format-GuiArgument -Value 'a b\' | Should -Be '"a b\\"'
        Format-GuiArgument -Value 'C:\dir with space\' | Should -Be '"C:\dir with space\\"'
    }

    It 'escapes a quote that already follows a backslash' {
        # Windows expects 2n+1 backslashes before an embedded quote: one literal
        # quote plus n escaped backslashes. A naive \" would lose a backslash.
        Format-GuiArgument -Value 'a b\"c' | Should -Be '"a b\\\"c"'
    }

    It 'quotes a value that only looks quoted already' {
        Format-GuiArgument -Value '"quoted"' | Should -Be '"\"quoted\""'
    }

    It 'quotes a whitespace-only value instead of dropping it' {
        Format-GuiArgument -Value ' ' | Should -Be '" "'
    }

    It 'quotes a value starting with a dash so it cannot bind as a parameter' {
        Format-GuiArgument -Value '-foo' | Should -Be '"-foo"'
        Format-GuiArgument -Value '-' | Should -Be '"-"'
        (ConvertFrom-GuiCommandLine -CommandLine (Format-GuiArgument -Value '-Apps')).Count |
            Should -Be 1
    }
}

Describe 'New-GuiCommandLine' {
    It 'quotes the script path and adds the preset arguments' {
        $command = New-GuiCommandLine -Preset ConfigOnly -ScriptPath 'C:\Program Files\windots\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\windots\install.ps1" -SkipScoop -SkipApps'
    }

    It 'defaults the script path to scripts\install.ps1' {
        $command = New-GuiCommandLine -Preset Full
        $expected = Join-Path $script:RepoRoot 'scripts\install.ps1'

        $command | Should -Be ('pwsh -NoProfile -ExecutionPolicy Bypass -File "' + $expected + '"')
    }

    It 'renders the app list as one quoted argument' {
        $command = New-GuiCommandLine -Preset AppsOnly -Apps @('Scoop/app1', 'bucket/app2') -ScriptPath 'C:\repo\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" -SkipConfig -SymlinkConfig -Apps "Scoop/app1,bucket/app2"'
    }

    It 'leaves the generated switches unquoted' {
        # They are parameters, not values: quoting them would pass a string and
        # install.ps1 would ignore the flag.
        $command = New-GuiCommandLine -Preset Nothing -ScriptPath 'C:\repo\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" -SkipScoop -SkipApps -SkipConfig -SymlinkConfig'
        $command | Should -Not -Match '"-Skip'
    }

    It 'quotes an app value that starts with a dash' {
        $command = New-GuiCommandLine -Preset Full -Apps @('-foo') -ScriptPath 'C:\repo\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" -Apps "-foo"'
        (ConvertFrom-GuiCommandLine -CommandLine $command)[-1] | Should -Be '-foo'
    }

    It 'attaches an app value that is spelled like the -Apps switch' {
        # Preview path parity with Join-GuiArgumentLine: a value equal to a
        # parameter name is still a value, so it is attached with the colon form;
        # quoting alone would let pwsh's -File binder bind it as a switch again.
        $command = New-GuiCommandLine -Preset Full -Apps @('-Apps') -ScriptPath 'C:\repo\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" -Apps:"-Apps"'
        (ConvertFrom-GuiCommandLine -CommandLine $command)[-1] | Should -Be '-Apps:-Apps'
    }

    It 'attaches an app named -Apps on the default script path too' {
        # Fix round 4: the exact shape the wrappers print for
        # -PlanOnly -Preset Full -Apps '-Apps', with no -ScriptPath override.
        $command = New-GuiCommandLine -Preset Full -Apps '-Apps'
        $expected = Join-Path $script:RepoRoot 'scripts\install.ps1'

        $command | Should -Be ('pwsh -NoProfile -ExecutionPolicy Bypass -File "' + $expected + '" -Apps:"-Apps"')
        (ConvertFrom-GuiCommandLine -CommandLine $command)[-1] | Should -Be '-Apps:-Apps'
    }

    It 'leaves a plain app value unquoted' {
        $command = New-GuiCommandLine -Preset Full -Apps @('firefox') -ScriptPath 'C:\repo\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" -Apps firefox'
        (ConvertFrom-GuiCommandLine -CommandLine $command)[-1] | Should -Be 'firefox'
    }

    It 'keeps quoting a comma-separated app list as one argument' {
        $command = New-GuiCommandLine -Preset Full -Apps @('a', 'b') -ScriptPath 'C:\repo\install.ps1'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" -Apps "a,b"'
        (ConvertFrom-GuiCommandLine -CommandLine $command)[-1] | Should -Be 'a,b'
    }

    It 'renders plain values byte-identically after the helper rename' {
        # Fix round 4 regression guard: renaming the join helper must not change
        # a single byte for ordinary values. firefox stays bare, a comma list
        # stays one quoted argument, an empty list adds nothing, and a value
        # with spaces keeps its quotes.
        $prefix = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1"'

        (New-GuiCommandLine -Preset Full -Apps 'firefox' -ScriptPath 'C:\repo\install.ps1') |
            Should -Be "$prefix -Apps firefox"
        (New-GuiCommandLine -Preset Full -Apps 'a,b' -ScriptPath 'C:\repo\install.ps1') |
            Should -Be "$prefix -Apps `"a,b`""
        (New-GuiCommandLine -Preset Full -ScriptPath 'C:\repo\install.ps1') |
            Should -Be $prefix
        (New-GuiCommandLine -Preset Full -Apps 'my app' -ScriptPath 'C:\repo\install.ps1') |
            Should -Be "$prefix -Apps `"my app`""
    }

    It 'doubles a trailing backslash in the script path' {
        $command = New-GuiCommandLine -Preset Full -ScriptPath 'C:\repo\'

        $command | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\\"'
        (ConvertFrom-GuiCommandLine -CommandLine $command)[-1] | Should -Be 'C:\repo\'
    }

    It 'rejects an unknown preset instead of falling back to Full' {
        { New-GuiCommandLine -Preset Bogus -ScriptPath 'C:\repo\install.ps1' } |
            Should -Throw '*Unknown preset*Bogus*'
    }
}

Describe 'preview matches the executed arguments' {
    It 'tokenises into one flat list of strings' {
        # Guards the helper itself: a nested array here would make every
        # comparison below pass or fail for the wrong reason.
        $tokens = @(ConvertFrom-GuiCommandLine -CommandLine 'pwsh -File "C:\a b\install.ps1" -Apps "x,y"')

        $tokens.Count | Should -Be 5
        $tokens[1] | Should -Be '-File'
        $tokens[2] | Should -Be 'C:\a b\install.ps1'
        $tokens[3] | Should -Be '-Apps'
        $tokens[4] | Should -Be 'x,y'
        @($tokens | Where-Object { $_ -isnot [string] }).Count | Should -Be 0
    }

    It 'tokenises the preview back into the argument list for every preset' {
        foreach ($preset in @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing')) {
            $command = New-GuiCommandLine -Preset $preset -ScriptPath 'C:\repo\install.ps1'
            $expected = @('pwsh', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\repo\install.ps1') +
                @(New-GuiArgumentList -Preset $preset)

            @(ConvertFrom-GuiCommandLine -CommandLine $command) |
                Should -Be $expected -Because "$preset must preview what it runs"
        }
    }

    It 'keeps the preview and the argument list in sync with an app list' {
        $command = New-GuiCommandLine -Preset AppsOnly -Apps @('Scoop/app1', '-leading', 'a b') -ScriptPath 'C:\Program Files\windots\install.ps1'
        $expected = @('pwsh', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\Program Files\windots\install.ps1') +
            @(New-GuiArgumentList -Preset AppsOnly -Apps @('Scoop/app1', '-leading', 'a b'))

        @(ConvertFrom-GuiCommandLine -CommandLine $command) | Should -Be $expected
    }

    It 'keeps the Custom preview in sync with the switches it runs' {
        # windots-gui.ps1 reads Custom's switches through New-GuiArgumentList (the
        # command line builder only knows presets) and prints them through the
        # same value formatter, so the two must round-trip.
        $switches = @{ SkipScoop = $true; SkipApps = $false; SkipConfig = $true; SymlinkConfig = $false }
        $arguments = @(New-GuiArgumentList -Preset Custom `
                -SkipScoop:$switches.SkipScoop -SkipApps:$switches.SkipApps `
                -SkipConfig:$switches.SkipConfig -SymlinkConfig:$switches.SymlinkConfig `
                -Apps @('bucket/app1', 'a b'))

        $printed = @($arguments | ForEach-Object { Format-GuiArgument -Value $_ }) -join ' '
        $expected = @('pwsh', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\repo\install.ps1') + $arguments

        @(ConvertFrom-GuiCommandLine -CommandLine ('pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\repo\install.ps1" ' + $printed)) |
            Should -Be $expected
    }

    It 'round-trips every risky value through the display formatter' {
        $values = @('-foo', 'a b', 'a,b', 'say "hi"', '', ' ', ('a b' + [string] [char] 92), ('C:\dir with space' + [string] [char] 92))
        foreach ($value in $values) {
            @(ConvertFrom-GuiCommandLine -CommandLine (Format-GuiArgument -Value $value)) |
                Should -Be @($value) -Because "'$value' must survive the preview"
        }
    }
}

Describe 'Get-GuiLogLevel' {
    It 'classifies the real Write-Step prefix' {
        Get-GuiLogLevel -Line '==> installing apps' | Should -Be 'step'
        Get-GuiLogLevel -Line '  ==> indented' | Should -Be 'step'
    }

    It 'classifies [step]' {
        Get-GuiLogLevel -Line '[step] Restoring profile' | Should -Be 'step'
    }

    It 'classifies every line scripts\common.ps1 actually prints' {
        # The exact shapes from Write-Step/Write-Ok/Write-Warn/Write-Fail: the
        # bracketed markers arrive indented by four spaces.
        Get-GuiLogLevel -Line '==> link profile' | Should -Be 'step'
        Get-GuiLogLevel -Line '    [ok]   copied 12 file(s)' | Should -Be 'ok'
        Get-GuiLogLevel -Line '    [warn] scoop is missing' | Should -Be 'warn'
        Get-GuiLogLevel -Line '    [fail] could not link profile' | Should -Be 'fail'
        Get-GuiLogLevel -Line '    installed 3 app(s) from the bucket' | Should -Be 'info'
    }

    It 'tolerates spaces inside the brackets' {
        Get-GuiLogLevel -Line '    [ OK ]   spaced' | Should -Be 'ok'
        Get-GuiLogLevel -Line '    [ step ] spaced' | Should -Be 'step'
        Get-GuiLogLevel -Line '    [ ! ] spaced' | Should -Be 'fail'
    }

    It 'classifies [ok], indented and in any case' {
        Get-GuiLogLevel -Line '    [ok]   copied 12 file(s)' | Should -Be 'ok'
        Get-GuiLogLevel -Line '    [OK]   upper case' | Should -Be 'ok'
    }

    It 'classifies [warn]' {
        Get-GuiLogLevel -Line '    [warn] scoop missing' | Should -Be 'warn'
    }

    It 'classifies [fail]' {
        Get-GuiLogLevel -Line '    [fail] could not link profile' | Should -Be 'fail'
    }

    It 'classifies [!] as a failure' {
        Get-GuiLogLevel -Line '    [!] aborted' | Should -Be 'fail'
    }

    It 'falls back to info for anything else' {
        Get-GuiLogLevel -Line 'plain output' | Should -Be 'info'
        Get-GuiLogLevel -Line '' | Should -Be 'info'
        Get-GuiLogLevel -Line 'x [step] not at the start' | Should -Be 'info'
        Get-GuiLogLevel -Line 'x ==> not at the start' | Should -Be 'info'
        Get-GuiLogLevel -Line '=[ok] not a marker' | Should -Be 'info'
    }
}

Describe 'Get-GuiResultText' {
    It 'reports success for exit 0' {
        Get-GuiResultText -ExitCode 0 | Should -Be 'Completed (exit 0)'
    }

    It 'reports the exit code for a failure' {
        Get-GuiResultText -ExitCode 3 | Should -Be 'Failed (exit 3)'
    }

    It 'reports a cancellation' {
        Get-GuiResultText -ExitCode 1 -Aborted | Should -Be 'Cancelled'
        Get-GuiResultText -Aborted | Should -Be 'Cancelled'
    }
}

Describe 'Join-GuiArgumentLine' {
    It 'returns an empty string for an empty list' {
        Join-GuiArgumentLine -Arguments @() | Should -Be ''
    }

    It 'drops blank tokens instead of printing empty arguments' {
        Join-GuiArgumentLine -Arguments @('-SkipScoop', '', '   ', $null) | Should -Be '-SkipScoop'
    }

    It 'keeps the five known switches verbatim and quotes the values' {
        Join-GuiArgumentLine -Arguments @('-SkipScoop', '-Apps', 'main/git,main/node') |
            Should -Be '-SkipScoop -Apps "main/git,main/node"'
    }

    It 'quotes a value that starts with a dash instead of treating it as a switch' {
        Join-GuiArgumentLine -Arguments @('-Apps', '-foo') | Should -Be '-Apps "-foo"'
    }

    It 'attaches an app value that is spelled like the -Apps switch' {
        # Switch-or-value is decided by position, not by the token text alone:
        # the token right after -Apps is its value, even when it reads '-Apps'.
        Join-GuiArgumentLine -Arguments @('-SkipApps', '-Apps', '-Apps') |
            Should -Be '-SkipApps -Apps:"-Apps"'
    }

    It 'attaches an app value that is spelled like a skip switch' {
        Join-GuiArgumentLine -Arguments @('-SkipScoop', '-Apps', '-SkipScoop') |
            Should -Be '-SkipScoop -Apps:"-SkipScoop"'
    }

    It 'keeps a plain app value unquoted right after -Apps' {
        Join-GuiArgumentLine -Arguments @('-Apps', 'firefox') | Should -Be '-Apps firefox'
    }

    It 'quotes a dash token that is not in the switch whitelist' {
        Join-GuiArgumentLine -Arguments @('-NotASwitch', '-SkipApps') | Should -Be '"-NotASwitch" -SkipApps'
    }

    It 'still quotes values that need it through Format-GuiArgument' {
        $expected = Join-GuiArgumentLine -Arguments @('-Apps', 'C:\a b\app')
        $expected | Should -Be ('-Apps ' + (Format-GuiArgument -Value 'C:\a b\app'))
        $expected | Should -Be '-Apps "C:\a b\app"'
    }

    It 'renders every preset list exactly as the preview does' {
        $expected = @{
            Full          = ''
            ConfigOnly    = '-SkipScoop -SkipApps'
            AppsOnly      = '-SkipConfig -SymlinkConfig'
            Nothing       = '-SkipScoop -SkipApps -SkipConfig -SymlinkConfig'
            'Custom(one)' = '-SkipApps'
        }

        foreach ($preset in @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing')) {
            Join-GuiArgumentLine -Arguments (New-GuiArgumentList -Preset $preset) |
                Should -Be $expected[$preset] -Because "$preset must not drift from New-GuiCommandLine"
        }

        Join-GuiArgumentLine -Arguments (New-GuiArgumentList -Preset 'Custom' -SkipApps) |
            Should -Be $expected['Custom(one)']
    }
}

Describe 'windots-gui.ps1 headless preview parity' {
    It 'renders the same named-preset plan as New-GuiCommandLine' {
        # The window ships its own frozen Join-GuiArgumentText (windots-gui.ps1:135).
        # The gui-logic helper is named Join-GuiArgumentLine so that local copy
        # cannot shadow it (fix round 4); -PlanOnly is the headless proof that
        # the preview the user sees still matches this file.
        $pwsh = (Get-Process -Id $PID).Path
        $guiScript = Join-Path $script:RepoRoot 'windots-gui.ps1'
        $printed = @(& $pwsh -NoProfile -File $guiScript -PlanOnly -Preset ConfigOnly)

        $LASTEXITCODE | Should -Be 0
        $printed.Count | Should -Be 1
        $printed[0] | Should -Be (New-GuiCommandLine -Preset 'ConfigOnly')
    }

    It 'quotes an app named -Apps through the real wrapper (-PlanOnly)' {
        # Fix round 4 RED case: the window defines its own Join-GuiArgumentText
        # (windots-gui.ps1:135) with the old dash rule. While the gui-logic
        # helper shared that name, New-GuiCommandLine's bare call bound to the
        # shadow and printed '-Apps -Apps'. The renamed helper cannot collide,
        # so the real wrapper must print the colon-attached value.
        #
        # -Apps:-Apps attaches the value with the colon form: pwsh's -File
        # parser reads a detached '-Apps' as a second switch and refuses to
        # bind (same reason Menu.Tests.ps1 uses -EncodedCommand for this value).
        $pwsh = (Get-Process -Id $PID).Path
        $guiScript = Join-Path $script:RepoRoot 'windots-gui.ps1'
        $printed = @(& $pwsh -NoProfile -File $guiScript -PlanOnly -Preset Full -Apps:-Apps)

        $LASTEXITCODE | Should -Be 0
        $printed.Count | Should -Be 1
        $printed[0] | Should -Match '-Apps:"-Apps"'
        $printed[0] | Should -Be (New-GuiCommandLine -Preset 'Full' -Apps '-Apps')
    }
}

Describe 'New-GuiBackupPlan' {
    It 'builds a plain backup command when no optional switches are set' {
        $plan = New-GuiBackupPlan -ScriptPath 'C:\repo\scripts\backup.ps1'

        $plan.Kind | Should -Be 'Backup'
        $plan.SkipScoop | Should -BeTrue
        $plan.DryRun | Should -BeFalse
        $plan.Arguments | Should -Be ''
        $plan.CommandLine | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File C:\repo\scripts\backup.ps1'
    }

    It 'formats Destination, Mirror, IncludeNeovim, IncludeWindowsTerminal, IncludeVSCode, IncludeGit and DryRun cleanly' {
        $plan = New-GuiBackupPlan -ScriptPath 'C:\my repo\scripts\backup.ps1' `
            -Destination 'D:\my backups\windots' -Mirror -IncludeNeovim -IncludeWindowsTerminal -IncludeVSCode -IncludeGit -DryRun

        $plan.DryRun | Should -BeTrue
        $plan.IncludeVSCode | Should -BeTrue
        $plan.IncludeGit | Should -BeTrue
        $plan.Arguments | Should -Be '-DryRun -Destination "D:\my backups\windots" -Mirror -IncludeNeovim -IncludeWindowsTerminal -IncludeVSCode -IncludeGit'
        $plan.CommandLine | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\my repo\scripts\backup.ps1" -DryRun -Destination "D:\my backups\windots" -Mirror -IncludeNeovim -IncludeWindowsTerminal -IncludeVSCode -IncludeGit'
    }
}

Describe 'App profiles and Export/Import' {
    It 'loads built-in profiles from config\apps.json' {
        $profiles = Get-GuiAppProfile
        @($profiles.Keys) | Should -Contain 'Default'
        @($profiles.Keys) | Should -Contain 'Minimal'
        @($profiles.Keys) | Should -Contain 'Full Dev + AI'
        $profiles['Minimal'].Apps | Should -Contain 'main/git'
        $profiles['Full Dev + AI'].Apps | Should -Contain 'opencode-cli'
    }

    It 'round-trips a JSON profile file through Export-GuiAppProfile and Import-GuiAppProfile' {
        $file = Join-Path $TestDrive 'custom-profile.json'
        Export-GuiAppProfile -Path $file -Apps @('main/git', 'main/neovim', 'main/git') -AdditionalApps 'winget:Git.Git' -Preset 'AppsOnly' | Out-Null

        Test-Path -LiteralPath $file | Should -BeTrue
        $loaded = Import-GuiAppProfile -Path $file
        $loaded.Preset | Should -Be 'AppsOnly'
        $loaded.Apps | Should -Be @('main/git', 'main/neovim')
        $loaded.AdditionalApps | Should -Be 'winget:Git.Git'
    }

    It 'throws on missing or invalid profile JSON files' {
        { Import-GuiAppProfile -Path (Join-Path $TestDrive 'does-not-exist.json') } | Should -Throw '*not found*'
        $bad = Join-Path $TestDrive 'bad.json'
        Set-Content -LiteralPath $bad -Value '{"foo":"bar"}' -Encoding utf8
        { Import-GuiAppProfile -Path $bad } | Should -Throw "*missing 'apps'*"
    }
}

Describe 'New-GuiDoctorPlan' {
    It 'builds a read-only doctor command by default and appends optional maintenance flags' {
        $plain = New-GuiDoctorPlan -ScriptPath 'C:\repo\scripts\doctor.ps1'
        $plain.Kind | Should -Be 'Doctor'
        $plain.SkipScoop | Should -BeTrue
        $plain.Arguments | Should -Be ''
        $plain.CommandLine | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File C:\repo\scripts\doctor.ps1'

        $full = New-GuiDoctorPlan -ScriptPath 'C:\my repo\scripts\doctor.ps1' -UpdateScoop -CleanupScoop
        $full.UpdateScoop | Should -BeTrue
        $full.CleanupScoop | Should -BeTrue
        $full.Arguments | Should -Be '-UpdateScoop -CleanupScoop'
        $full.CommandLine | Should -Be 'pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\my repo\scripts\doctor.ps1" -UpdateScoop -CleanupScoop'
    }
}

Describe 'syntax coverage' {
    It 'parses gui-logic.ps1 cleanly and lists scripts\*.ps1 in Syntax.Tests.ps1' {
        Get-ParseErrors $script:GuiLogicPath | Should -BeNullOrEmpty
        Get-ScriptText $script:SyntaxTestPath | Should -Match 'scripts'
    }
}

# --- windots-gui.ps1 runtime harness (Sprint10 AC10.2-4) --------------------
#
# The window script is never dot-sourced: its entrypoint builds a form and holds
# the real install.ps1 path. These tests lift only the functions under test out
# of the AST, run them against deterministic state, and spawn throwaway pwsh
# stubs in a temp folder. No test can reach the real installer: every path the
# window is told to start is a stub this file wrote.
BeforeAll {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $script:WrapperPath = Join-Path $script:RepoRoot 'windots-gui.ps1'
    $script:RunnerPath = Join-Path $script:RepoRoot 'scripts\gui-runner.ps1'
    $script:WrapperAst = Get-ParsedScript -Path $script:WrapperPath
    $script:RunnerAst = Get-ParsedScript -Path $script:RunnerPath
    $script:PresetKeys = @('Full', 'ConfigOnly', 'AppsOnly', 'Nothing', 'Custom')

    $script:GuiFunctionNames = @(
        'ConvertTo-GuiAppList'
        'Show-GuiPrompt'
        'Get-GuiPresetFlags'
        'New-GuiPlan'
        'Start-GuiRelaunch'
        'Initialize-GuiLogDir'
        'Assert-GuiLogDir'
        'Get-GuiSelectedPreset'
        'Test-GuiAppsRelevant'
        'Set-GuiPresetControls'
        'Set-GuiBusyState'
        'Update-GuiPreview'
        'Set-GuiStatus'
        'Add-GuiLogLine'
        'Test-GuiInstallerScriptPath'
        'Start-GuiChild'
        'Stop-GuiProcessTree'
        'Stop-GuiChild'
        'Read-GuiStreamDelta'
        'Get-GuiChildPendingLines'
        'Test-GuiChildDrained'
        'Get-GuiChildCopyFaults'
        'Stop-GuiLogDrain'
        'Request-GuiLogDrainAbort'
        'Close-GuiChild'
        'Move-GuiChildLines'
        'Finish-GuiRun'
        'Update-GuiRunTick'
        'Invoke-GuiRunClick'
        'Invoke-GuiCancelRequest'
        'Invoke-GuiFormClosing'
    )
    $script:GuiBodies = @{}
    foreach ($name in $script:GuiFunctionNames) {
        $definition = Get-FunctionAst -Ast $script:WrapperAst -Name $name
        if (-not $definition) {
            $definition = Get-FunctionAst -Ast $script:RunnerAst -Name $name
        }
        if (-not $definition) {
            throw "Neither windots-gui.ps1 nor scripts\gui-runner.ps1 defines $name; the runtime harness cannot load."
        }
        # Body extent keeps the param block (inside the braces) but drops the
        # outer "function Name { ... }" wrapper, which would only declare a
        # nested function and return nothing.
        $bodyText = $definition.Body.Extent.Text
        $innerText = $bodyText.Substring(1, $bodyText.Length - 2)
        $script:GuiBodies[$name] = [scriptblock]::Create($innerText)
        Set-Item -Path "function:script:$name" -Value $script:GuiBodies[$name]
    }

    $script:TestTemp = Join-Path ([System.IO.Path]::GetTempPath()) ('windots-gui-tests-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $script:TestTemp -Force
    $script:TestLogDir = Join-Path $script:TestTemp 'logs'
    $null = New-Item -ItemType Directory -Path $script:TestLogDir -Force

    # quiet exits immediately; sleeper holds its redirected pipes open until the
    # test kills only the tree it started.
    $script:QuietStub = Join-Path $script:TestTemp 'quiet-stub.ps1'
    Set-Content -LiteralPath $script:QuietStub -Value 'exit 0' -Encoding utf8
    $script:OtherStub = Join-Path $script:TestTemp 'other-stub.ps1'
    Set-Content -LiteralPath $script:OtherStub -Value 'exit 0' -Encoding utf8
    # The configured installer path for click tests: it must exist so the preview
    # is not empty, and it must differ from every path a test starts directly.
    $script:InstallStub = Join-Path $script:TestTemp 'install-sentinel.ps1'
    Set-Content -LiteralPath $script:InstallStub -Value 'exit 0' -Encoding utf8
    $script:SleepStub = Join-Path $script:TestTemp 'sleep-stub.ps1'
    Set-Content -LiteralPath $script:SleepStub -Value "Start-Sleep -Seconds 60`nexit 0" -Encoding utf8
    $script:Utf8Stub = Join-Path $script:TestTemp 'utf8-stub.ps1'
    @'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::Out.WriteLine('[step] Khôi phục cấu hình xong')
[Console]::Error.WriteLine('[warn] dòng lỗi trên stderr')
[Console]::Out.Write('[done] tail không xuống dòng')
exit 0
'@ | Set-Content -LiteralPath $script:Utf8Stub -Encoding utf8

    $script:Children = [System.Collections.Generic.List[object]]::new()
    $script:ArgvCase = 0
    $script:Ui = @{}
    $script:Timer = $null
    $script:Run = $null

    function New-GuiFormProbe {
        $form = [pscustomobject]@{ CloseCount = 0 }
        $form | Add-Member -MemberType ScriptMethod -Name Close -Value { $this.CloseCount++ }
        return $form
    }

    function New-GuiRun {
        param(
            $Child,
            [bool] $Exited = $false,
            [int] $ExitCode = 0,
            [int] $DrainTicks = 0
        )
        return @{
            Child = $Child
            StartTime = Get-Date
            Exited = $Exited
            ExitCode = $ExitCode
            DrainTicks = $DrainTicks
            DrainWarned = $false
        }
    }

    function Reset-GuiRuntime {
        param(
            [string] $Preset = 'Full',
            [string] $AppsText = '',
            [bool] $IsAdmin = $false
        )

        if ($script:Ui -is [hashtable] -and $script:Ui.ContainsKey('LogBox') -and $script:Ui['LogBox']) {
            try { $script:Ui['LogBox'].Dispose() } catch { }
        }
        if ($script:Timer) {
            try { $script:Timer.Stop(); $script:Timer.Dispose() } catch { }
        }

        $logBox = New-Object System.Windows.Forms.RichTextBox
        $index = [array]::IndexOf($script:PresetKeys, $Preset)
        if ($index -lt 0) { $index = 0 }

        $script:Ui = @{
            PresetBox = [pscustomobject]@{ SelectedIndex = $index; Enabled = $true }
            SkipScoopBox = [pscustomobject]@{ Checked = $false; Enabled = $true }
            SkipAppsBox = [pscustomobject]@{ Checked = $false; Enabled = $true }
            SkipConfigBox = [pscustomobject]@{ Checked = $false; Enabled = $true }
            SymlinkConfigBox = [pscustomobject]@{ Checked = $false; Enabled = $true }
            AppsBox = [pscustomobject]@{ Text = $AppsText; Enabled = $true }
            PreviewBox = [pscustomobject]@{ Text = ''; ForeColor = $null }
            RunButton = [pscustomobject]@{ Enabled = $true }
            CancelButton = [pscustomobject]@{ Enabled = $false }
            StatusLabel = [pscustomobject]@{ Text = ''; ForeColor = $null }
            AdminBanner = [pscustomobject]@{ Visible = $false; Text = '' }
            LogBox = $logBox
            Form = $null
        }

        # A real WinForms timer without a message loop never fires, but it still
        # exposes Enabled, so tests can see Start/Stop without pumping windows.
        $script:Timer = New-Object System.Windows.Forms.Timer
        $script:Timer.Interval = 600000

        $script:Run = $null
        $script:Running = $false
        $script:Aborted = $false
        $script:Cancelling = $false
        $script:ClosePending = $false
        $script:Updating = $false
        $script:LogDir = $script:TestLogDir
        $script:IsAdmin = $IsAdmin
        $script:InstallScript = $script:InstallStub
        $script:Preview = $null
        $script:PromptAnswers = [System.Collections.Generic.Queue[string]]::new()
        $script:PromptTexts = [System.Collections.Generic.List[string]]::new()
        $script:PromptDuring = $null
        $script:StartChildFailWith = ''
        $script:PromptHook = {
            param($Request)
            $script:PromptTexts.Add([string]$Request.Text)
            if ($script:PromptDuring) { & $script:PromptDuring $Request }
            if ($script:PromptAnswers.Count -gt 0) { return [string]$script:PromptAnswers.Dequeue() }
            return 'No'
        }
    }

    function Set-GuiPromptAnswers {
        param([string[]] $Answers)
        foreach ($answer in $Answers) { $script:PromptAnswers.Enqueue($answer) }
    }

    function Add-GuiTestChild {
        param($Child)
        $script:Children.Add($Child)
        return $Child
    }

    function Clear-GuiTestChildren {
        foreach ($child in @($script:Children)) {
            $process = $child.Process
            try {
                if ($process -and -not $process.HasExited) { $null = Stop-GuiProcessTree -Process $process }
            }
            catch { }
            try { if ($process) { $null = $process.WaitForExit(5000) } } catch { }
            try { Close-GuiChild -Child $child -Wait } catch { }
            try { if ($process) { $process.Dispose() } } catch { }
        }
        $script:Children.Clear()
    }

    function Enable-GuiStartChildStub {
        param([string] $FailWith = '')

        if (-not $script:GuiBodies['Start-GuiChild']) {
            throw 'The extracted Start-GuiChild body is missing; refusing to run a click path.'
        }
        $script:StartChildFailWith = $FailWith
        $script:StartChildCalls = [System.Collections.Generic.List[object]]::new()

        Set-Item -Path function:script:Start-GuiChild -Value {
            param(
                [string] $ScriptPath,
                [string] $ArgumentText,
                [Parameter(ValueFromRemainingArguments = $true)] $Rest
            )
            # GUI-TEST-STUB-START-CHILD
            if ($script:StartChildFailWith) { throw $script:StartChildFailWith }
            $script:StartChildCalls.Add([pscustomobject]@{ ScriptPath = $ScriptPath; ArgumentText = $ArgumentText })
            $fakeProcess = [pscustomobject]@{ Id = 4242; HasExited = $false }
            $fakeProcess | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }
            return @{
                Process = $fakeProcess
                OutFile = $null
                ErrFile = $null
                OutWriter = $null
                ErrWriter = $null
                OutTask = $null
                ErrTask = $null
                DrainCancel = [System.Threading.CancellationTokenSource]::new()
                DrainAborted = $false
                OutOffset = 0
                ErrOffset = 0
                OutPending = ''
                ErrPending = ''
                OutDecoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
                ErrDecoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
            }
        }

        if ((Get-Command -Name Start-GuiChild).ScriptBlock.ToString() -notmatch 'GUI-TEST-STUB-START-CHILD') {
            throw 'The Start-GuiChild stub did not install; refusing to run a click path.'
        }
    }

    function Disable-GuiStartChildStub {
        # Always put the extracted real body back; a Get-Item / function:script:
        # capture inside a test scope does not reliably resolve.
        if ($script:GuiBodies['Start-GuiChild']) {
            Set-Item -Path function:script:Start-GuiChild -Value $script:GuiBodies['Start-GuiChild']
        }
    }

    function New-GuiUnfinishedTask {
        $source = [System.Threading.Tasks.TaskCompletionSource[bool]]::new()
        return $source.Task
    }

    function New-GuiFaultedTask {
        param([string] $Message)
        $source = [System.Threading.Tasks.TaskCompletionSource[bool]]::new()
        $source.SetException([System.IO.IOException]::new($Message))
        return $source.Task
    }

    function New-GuiFakeChild {
        param(
            [bool] $HasExited = $true,
            [int] $ExitCode = 0,
            $OutTask = $null,
            $ErrTask = $null,
            $DrainCancel = $null,
            [string] $OutText = '',
            [string] $ErrText = ''
        )

        $id = [guid]::NewGuid().ToString('N')
        $outFile = Join-Path $script:TestTemp "fake-$id.out.log"
        $errFile = Join-Path $script:TestTemp "fake-$id.err.log"
        [System.IO.File]::WriteAllText($outFile, $OutText, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText($errFile, $ErrText, [System.Text.UTF8Encoding]::new($false))

        $process = [pscustomobject]@{ Id = 9000; HasExited = $HasExited; ExitCode = $ExitCode }
        $process | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }

        $outWriter = [pscustomobject]@{ Disposed = $false }
        $outWriter | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true }
        $errWriter = [pscustomobject]@{ Disposed = $false }
        $errWriter | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true }

        if (-not $OutTask) { $OutTask = [System.Threading.Tasks.Task]::CompletedTask }
        if (-not $ErrTask) { $ErrTask = [System.Threading.Tasks.Task]::CompletedTask }
        if (-not $DrainCancel) { $DrainCancel = [System.Threading.CancellationTokenSource]::new() }

        return @{
            Process = $process
            OutFile = $outFile
            ErrFile = $errFile
            OutWriter = $outWriter
            ErrWriter = $errWriter
            OutTask = $OutTask
            ErrTask = $ErrTask
            DrainCancel = $DrainCancel
            DrainAborted = $false
            OutOffset = 0
            ErrOffset = 0
            OutPending = ''
            ErrPending = ''
            OutDecoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
            ErrDecoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
        }
    }

    function Invoke-GuiArgvProbe {
        param(
            [hashtable] $PlanParameters,
            [string] $Label
        )

        $script:ArgvCase++
        $stubPath = Join-Path $script:TestTemp ("argv-stub-{0}.ps1" -f $script:ArgvCase)
        $resultPath = Join-Path $script:TestTemp ("argv-result-{0}.json" -f $script:ArgvCase)
        $resultLiteral = $resultPath.Replace("'", "''")

        $stub = @'
param(
    [switch] $SkipScoop,
    [switch] $SkipApps,
    [switch] $SkipConfig,
    [switch] $SymlinkConfig,
    [string[]] $Apps
)

$appList = @()
if ($Apps) {
    $appList = @($Apps | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

$commandLine = @([Environment]::GetCommandLineArgs())
$tail = ''
if ($commandLine.Count -gt 6) {
    $tail = ($commandLine[6..($commandLine.Count - 1)] -join [char] 31)
}

$payload = [ordered]@{
    SkipScoop = [bool] $SkipScoop
    SkipApps = [bool] $SkipApps
    SkipConfig = [bool] $SkipConfig
    SymlinkConfig = [bool] $SymlinkConfig
    Apps = ($appList -join '|')
    ArgvTail = $tail
}
$payload | ConvertTo-Json -Compress | Set-Content -LiteralPath '__RESULT__' -Encoding utf8
exit 0
'@
        $stub = $stub.Replace('__RESULT__', $resultLiteral)
        Set-Content -LiteralPath $stubPath -Value $stub -Encoding utf8

        $plan = New-GuiPlan @PlanParameters
        $child = Start-GuiChild -ScriptPath $stubPath -ArgumentText $plan.Arguments
        $null = Add-GuiTestChild $child
        $payload = $null
        try {
            if (-not $child.Process.WaitForExit(20000)) {
                throw "the stub child for $Label did not exit in time"
            }
            if (-not (Test-Path -LiteralPath $resultPath)) {
                throw "the stub child for $Label wrote no result (exit $($child.Process.ExitCode))"
            }
            $payload = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
        }
        finally {
            $null = $script:Children.Remove($child)
            try { if (-not $child.Process.HasExited) { $null = Stop-GuiChild -Child $child } } catch { }
            try { $null = $child.Process.WaitForExit(5000) } catch { }
            try { Close-GuiChild -Child $child -Wait } catch { }
            try { $child.Process.Dispose() } catch { }
        }

        $tokens = @(ConvertFrom-GuiCommandLine -CommandLine $plan.CommandLine)
        $previewTail = ''
        if ($tokens.Count -gt 6) {
            $previewTail = ($tokens[6..($tokens.Count - 1)] -join [char] 31)
        }

        $apps = @()
        if ($payload.Apps) { $apps = @($payload.Apps -split '\|') }

        return [pscustomobject]@{
            Arguments = $plan.Arguments
            PreviewTail = $previewTail
            ArgvTail = [string]$payload.ArgvTail
            SkipScoop = [bool]$payload.SkipScoop
            SkipApps = [bool]$payload.SkipApps
            SkipConfig = [bool]$payload.SkipConfig
            SymlinkConfig = [bool]$payload.SymlinkConfig
            Apps = $apps
        }
    }
}

AfterAll {
    Clear-GuiTestChildren
    if ($script:Timer) {
        try { $script:Timer.Stop(); $script:Timer.Dispose() } catch { }
        $script:Timer = $null
    }
    if ($script:Ui -is [hashtable] -and $script:Ui.ContainsKey('LogBox') -and $script:Ui['LogBox']) {
        try { $script:Ui['LogBox'].Dispose() } catch { }
    }
    $script:Ui = @{}
    if ($script:TestTemp -and (Test-Path -LiteralPath $script:TestTemp)) {
        try { Remove-Item -LiteralPath $script:TestTemp -Recurse -Force } catch { }
    }
}

Describe 'windots-gui.ps1 runtime: the child really receives the previewed argv' {
    BeforeEach { Reset-GuiRuntime }
    AfterEach { Clear-GuiTestChildren }

    It 'starts the Full preset child with no arguments' {
        $probe = Invoke-GuiArgvProbe -Label 'Full' -PlanParameters @{ Preset = 'Full' }

        $probe.Arguments | Should -BeExactly ''
        $probe.SkipScoop | Should -BeFalse
        $probe.SkipApps | Should -BeFalse
        $probe.SkipConfig | Should -BeFalse
        $probe.SymlinkConfig | Should -BeFalse
        @($probe.Apps).Count | Should -Be 0
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'starts the ConfigOnly child with -SkipScoop -SkipApps' {
        $probe = Invoke-GuiArgvProbe -Label 'ConfigOnly' -PlanParameters @{ Preset = 'ConfigOnly' }

        $probe.Arguments | Should -BeExactly '-SkipScoop -SkipApps'
        $probe.SkipScoop | Should -BeTrue
        $probe.SkipApps | Should -BeTrue
        $probe.SkipConfig | Should -BeFalse
        $probe.SymlinkConfig | Should -BeFalse
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'starts the AppsOnly child with -SkipConfig -SymlinkConfig' {
        $probe = Invoke-GuiArgvProbe -Label 'AppsOnly' -PlanParameters @{ Preset = 'AppsOnly' }

        $probe.Arguments | Should -BeExactly '-SkipConfig -SymlinkConfig'
        $probe.SkipScoop | Should -BeFalse
        $probe.SkipApps | Should -BeFalse
        $probe.SkipConfig | Should -BeTrue
        $probe.SymlinkConfig | Should -BeTrue
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'starts the Nothing child with all four skip switches' {
        $probe = Invoke-GuiArgvProbe -Label 'Nothing' -PlanParameters @{ Preset = 'Nothing' }

        $probe.Arguments | Should -BeExactly '-SkipScoop -SkipApps -SkipConfig -SymlinkConfig'
        $probe.SkipScoop | Should -BeTrue
        $probe.SkipApps | Should -BeTrue
        $probe.SkipConfig | Should -BeTrue
        $probe.SymlinkConfig | Should -BeTrue
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'starts a Custom child with its switches in order and the app list attached' {
        $probe = Invoke-GuiArgvProbe -Label 'Custom' -PlanParameters @{
            Preset = 'Custom'
            Apps = @('Git', 'Neovim')
            SkipScoop = $true
            SkipApps = $true
            SkipConfig = $true
            SymlinkConfig = $true
        }

        $probe.Arguments | Should -BeExactly '-SkipScoop -SkipApps -SkipConfig -SymlinkConfig -Apps "Git,Neovim"'
        $probe.SkipScoop | Should -BeTrue
        $probe.SkipApps | Should -BeTrue
        $probe.SkipConfig | Should -BeTrue
        $probe.SymlinkConfig | Should -BeTrue
        ($probe.Apps -join '|') | Should -BeExactly 'Git|Neovim'
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'passes an app named -APPS through a named preset without binding it as a switch' {
        $probe = Invoke-GuiArgvProbe -Label 'ConfigOnly -APPS' -PlanParameters @{
            Preset = 'ConfigOnly'
            Apps = @('-APPS')
        }

        $probe.Arguments | Should -BeExactly '-SkipScoop -SkipApps -Apps:"-APPS"'
        $probe.SkipScoop | Should -BeTrue
        $probe.SkipApps | Should -BeTrue
        ($probe.Apps -join '|') | Should -BeExactly '-APPS'
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'passes an app named -Apps through the colon form' {
        $probe = Invoke-GuiArgvProbe -Label 'Custom -Apps' -PlanParameters @{
            Preset = 'Custom'
            Apps = @('-Apps')
        }

        $probe.Arguments | Should -BeExactly '-Apps:"-Apps"'
        ($probe.Apps -join '|') | Should -BeExactly '-Apps'
        $probe.SkipScoop | Should -BeFalse
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'keeps an app named -SkipScoop as an app value, not a switch' {
        $probe = Invoke-GuiArgvProbe -Label 'Custom -SkipScoop' -PlanParameters @{
            Preset = 'Custom'
            Apps = @('-SkipScoop')
        }

        $probe.Arguments | Should -BeExactly '-Apps:"-SkipScoop"'
        $probe.SkipScoop | Should -BeFalse
        ($probe.Apps -join '|') | Should -BeExactly '-SkipScoop'
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'keeps a spaced app name inside one argument' {
        $probe = Invoke-GuiArgvProbe -Label 'Custom spaced' -PlanParameters @{
            Preset = 'Custom'
            Apps = @('Sublime Text 4')
        }

        $probe.Arguments | Should -BeExactly '-Apps "Sublime Text 4"'
        ($probe.Apps -join '|') | Should -BeExactly 'Sublime Text 4'
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }

    It 'keeps inner quotes in an app name' {
        $probe = Invoke-GuiArgvProbe -Label 'Custom quoted' -PlanParameters @{
            Preset = 'Custom'
            Apps = @('He said "hi"')
        }

        $probe.Arguments | Should -BeExactly '-Apps "He said \"hi\""'
        ($probe.Apps -join '|') | Should -BeExactly 'He said "hi"'
        $probe.PreviewTail | Should -BeExactly $probe.ArgvTail
    }
}

Describe 'windots-gui.ps1 runtime: run lifecycle, close and cancel' {
    BeforeEach { Reset-GuiRuntime -Preset 'Full' }
    AfterEach { Clear-GuiTestChildren }

    It 'a cancel confirmed after the run finished leaves the finished run alone' {
        $child = New-GuiFakeChild -HasExited $false
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child
        $script:PromptDuring = { $script:Run = $null; $script:Running = $false }
        Set-GuiPromptAnswers 'Yes'

        Invoke-GuiCancelRequest

        $script:Aborted | Should -BeFalse
        $script:Cancelling | Should -BeFalse
        $script:Run | Should -BeNullOrEmpty
        @($script:PromptTexts).Count | Should -Be 1
    }

    It 'a cancel confirmed after another run replaced the current one kills nothing' {
        $first = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:SleepStub -ArgumentText '')
        $second = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:SleepStub -ArgumentText '')
        $script:Running = $true
        $script:Run = New-GuiRun -Child $first
        $replacement = New-GuiRun -Child $second
        $script:PromptDuring = { $script:Run = $replacement }
        Set-GuiPromptAnswers 'Yes'

        Invoke-GuiCancelRequest

        $script:Run | Should -Be $replacement
        $first.Process.HasExited | Should -BeFalse
        $second.Process.HasExited | Should -BeFalse
        $script:Aborted | Should -BeFalse
    }

    It 'closing with a pending run kills that tree and keeps the window until the tail drains' {
        $child = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:SleepStub -ArgumentText '')
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child
        $form = New-GuiFormProbe
        $script:Ui['Form'] = $form
        Set-GuiPromptAnswers 'Yes'
        $eventArgs = [pscustomobject]@{ Cancel = $false }

        Invoke-GuiFormClosing -EventArgs $eventArgs

        $eventArgs.Cancel | Should -BeTrue
        $script:ClosePending | Should -BeTrue
        $script:Aborted | Should -BeTrue
        $form.CloseCount | Should -Be 0
        $child.Process.WaitForExit(5000) | Should -BeTrue

        $deadline = (Get-Date).AddSeconds(20)
        while ($script:Run -and (Get-Date) -lt $deadline) {
            Update-GuiRunTick
            Start-Sleep -Milliseconds 25
        }

        $script:Run | Should -BeNullOrEmpty
        $script:ClosePending | Should -BeFalse
        $form.CloseCount | Should -Be 1
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Cancelled'
    }

    It 'lets the window close when the run finished during the close prompt' {
        # P1: the close path must capture the run before the modal. When the run
        # finishes in the meantime the window has nothing to drain, so it must
        # close now instead of leaving ClosePending set for the NEXT run.
        $child = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:QuietStub -ArgumentText '')
        $child.Process.WaitForExit(20000) | Should -BeTrue
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child -Exited $true
        $script:Ui['Form'] = New-GuiFormProbe
        $script:PromptDuring = { $script:Run = $null; $script:Running = $false }
        Set-GuiPromptAnswers 'Yes'
        $eventArgs = [pscustomobject]@{ Cancel = $false }

        Invoke-GuiFormClosing -EventArgs $eventArgs

        $eventArgs.Cancel | Should -BeFalse
        $script:ClosePending | Should -BeFalse
        $script:Running | Should -BeFalse
        $script:Aborted | Should -BeFalse
    }

    It 'never kills a run that replaced the one being closed' {
        # P1: capturing the run after the modal makes the window kill a run the
        # user never asked to stop.
        $first = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:SleepStub -ArgumentText '')
        $second = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:SleepStub -ArgumentText '')
        $script:Running = $true
        $script:Run = New-GuiRun -Child $first
        $replacement = New-GuiRun -Child $second
        $script:PromptDuring = { $script:Run = $replacement }
        Set-GuiPromptAnswers 'Yes'
        $eventArgs = [pscustomobject]@{ Cancel = $false }

        Invoke-GuiFormClosing -EventArgs $eventArgs

        $script:Run | Should -Be $replacement
        $second.Process.HasExited | Should -BeFalse
        $script:Aborted | Should -BeFalse
        $eventArgs.Cancel | Should -BeTrue
        $script:ClosePending | Should -BeFalse
    }

    It 'starts a run with no pending close left over from an earlier window close' {
        # P1: a stale ClosePending makes the next completed run close the window.
        $script:ClosePending = $true
        Set-GuiPromptAnswers 'Yes'
        Enable-GuiStartChildStub
        try {
            Invoke-GuiRunClick
        }
        finally {
            Disable-GuiStartChildStub
        }

        $script:Run | Should -Not -BeNullOrEmpty
        $script:Running | Should -BeTrue
        $script:ClosePending | Should -BeFalse
    }

    It 'reports a start failure without leaving a run or a timer behind' {
        Enable-GuiStartChildStub -FailWith 'the stub could not start'
        try {
            Set-GuiPromptAnswers 'Yes', 'OK'
            Invoke-GuiRunClick
        }
        finally {
            Disable-GuiStartChildStub
        }

        $script:Run | Should -BeNullOrEmpty
        $script:Running | Should -BeFalse
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Failed to start'
        $targetName = [regex]::Escape((Split-Path $script:InstallScript -Leaf))
        $script:Ui['LogBox'].Text | Should -Match "Could not start ${targetName}: the stub could not start"
        $script:Timer.Enabled | Should -BeFalse
        @($script:PromptTexts).Count | Should -Be 2
        $script:PromptTexts[1] | Should -Match $targetName
    }

    It 'reports a UTF-8 child, its stderr line, and a tail without a newline' {
        $child = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:Utf8Stub -ArgumentText '')
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child

        $deadline = (Get-Date).AddSeconds(20)
        while ($script:Run -and (Get-Date) -lt $deadline) {
            Update-GuiRunTick
            Start-Sleep -Milliseconds 25
        }

        $script:Run | Should -BeNullOrEmpty
        $text = $script:Ui['LogBox'].Text
        $text | Should -Match 'Khôi phục cấu hình xong'
        $text | Should -Match 'dòng lỗi trên stderr'
        $text | Should -Match 'tail không xuống dòng'
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Completed (exit 0)'
        $script:Running | Should -BeFalse
    }

    It 'keeps the writers open and warns once when the tail stalls past the drain budget' {
        $child = New-GuiFakeChild -HasExited $true -OutTask (New-GuiUnfinishedTask)
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child -DrainTicks 40

        $elapsed = Measure-Command { Update-GuiRunTick }

        $script:Run | Should -Not -BeNullOrEmpty
        $child.OutWriter.Disposed | Should -BeFalse
        $child.ErrWriter.Disposed | Should -BeFalse
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Finishing... waiting for the log tail'
        $elapsed.TotalMilliseconds | Should -BeLessThan 2000

        Update-GuiRunTick
        [regex]::Matches($script:Ui['LogBox'].Text, 'drain budget').Count | Should -Be 1
    }

    It 'lets cancel stop only the stalled log capture and finish with an incomplete log' {
        # A grandchild can hold the child's pipe open after it exits. Cancel offers
        # to cancel only the owned pipe reads; the writers stay until their tasks
        # are terminal, and the result is reported as an incomplete log.
        $source = [System.Threading.Tasks.TaskCompletionSource[bool]]::new()
        $cts = [System.Threading.CancellationTokenSource]::new()
        $child = New-GuiFakeChild -HasExited $true -OutTask $source.Task -DrainCancel $cts
        $outWriter = $child.OutWriter
        $errWriter = $child.ErrWriter
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child -DrainTicks 40
        Update-GuiRunTick
        Set-GuiPromptAnswers 'Yes'

        Invoke-GuiCancelRequest

        @($script:PromptTexts).Count | Should -Be 1
        $script:PromptTexts[0] | Should -Match 'still holds its output pipe open'
        $script:PromptTexts[0] | Should -Match 'Stop the log capture now'
        $cts.IsCancellationRequested | Should -BeTrue
        $child['DrainAborted'] | Should -BeTrue
        $outWriter.Disposed | Should -BeFalse
        $errWriter.Disposed | Should -BeFalse
        $script:Run | Should -Not -BeNullOrEmpty
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Stopping log capture...'
        $script:Ui['LogBox'].Text | Should -Match 'log capture stopped on request'

        $null = $source.TrySetCanceled()
        Update-GuiRunTick

        $script:Run | Should -BeNullOrEmpty
        $script:Running | Should -BeFalse
        $script:Aborted | Should -BeFalse
        $script:Ui['StatusLabel'].Text | Should -Match 'log incomplete'
        $script:Ui['LogBox'].Text | Should -Match 'log capture stopped on request, the tail is incomplete'
        $outWriter.Disposed | Should -BeTrue
        $errWriter.Disposed | Should -BeTrue
    }

    It 'finishes once and reports a faulted tail copy' {
        $child = New-GuiFakeChild -HasExited $true -ExitCode 0 -OutTask (New-GuiFaultedTask -Message 'pipe broke')
        $outWriter = $child.OutWriter
        $errWriter = $child.ErrWriter
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child

        Update-GuiRunTick

        $script:Run | Should -BeNullOrEmpty
        $script:Running | Should -BeFalse
        $script:Ui['LogBox'].Text | Should -Match 'log copy stopped before the tail was complete: .*pipe broke'
        $script:Ui['StatusLabel'].Text | Should -Match 'log incomplete'
        $outWriter.Disposed | Should -BeTrue
        $errWriter.Disposed | Should -BeTrue

        { Update-GuiRunTick } | Should -Not -Throw
        [regex]::Matches($script:Ui['LogBox'].Text, 'log copy stopped before the tail was complete').Count | Should -Be 1
    }

    It 'reports no copy fault when both tails completed and keeps the status a success' {
        # Regression: the producer returns an explicit array, so the consumer must
        # assign it directly. @() around it nested the empty array into one item,
        # which finished a clean run as "Completed (exit 0) (log incomplete)" and
        # wrote a fail line with no fault text.
        $child = New-GuiFakeChild -HasExited $true -ExitCode 0
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child

        Update-GuiRunTick

        $script:Run | Should -BeNullOrEmpty
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Completed (exit 0)'
        $script:Ui['LogBox'].Text | Should -Not -Match 'log incomplete'
        $script:Ui['LogBox'].Text | Should -Not -Match 'log copy stopped before the tail was complete'
    }

    It 'reports one fault for one faulted stream and two separate faults when both faulted' {
        $one = New-GuiFakeChild -HasExited $true -ExitCode 0 -OutTask (New-GuiFaultedTask -Message 'out pipe broke')
        $script:Running = $true
        $script:Run = New-GuiRun -Child $one
        Update-GuiRunTick

        $oneText = $script:Ui['LogBox'].Text
        [regex]::Matches($oneText, 'log copy stopped before the tail was complete').Count | Should -Be 1
        $oneText | Should -Match 'Out: out pipe broke'
        $script:Ui['StatusLabel'].Text | Should -Match 'log incomplete'

        Reset-GuiRuntime -Preset 'Full'
        $both = New-GuiFakeChild -HasExited $true -ExitCode 0 `
            -OutTask (New-GuiFaultedTask -Message 'out pipe broke') `
            -ErrTask (New-GuiFaultedTask -Message 'err pipe broke')
        $script:Running = $true
        $script:Run = New-GuiRun -Child $both
        Update-GuiRunTick

        $bothText = $script:Ui['LogBox'].Text
        [regex]::Matches($bothText, 'log copy stopped before the tail was complete').Count | Should -Be 2
        $bothText | Should -Match 'Out: out pipe broke'
        $bothText | Should -Match 'Err: err pipe broke'
        $script:Ui['StatusLabel'].Text | Should -Match 'log incomplete'
    }

    It 'reports a canceled copy task as an incomplete log without a second status suffix' {
        $source = [System.Threading.Tasks.TaskCompletionSource[bool]]::new()
        $null = $source.TrySetCanceled()
        $child = New-GuiFakeChild -HasExited $true -ExitCode 0 -OutTask $source.Task
        $script:Running = $true
        $script:Run = New-GuiRun -Child $child

        Update-GuiRunTick

        $text = $script:Ui['LogBox'].Text
        [regex]::Matches($text, 'log copy stopped before the tail was complete').Count | Should -Be 1
        $text | Should -Match 'Out: log capture stopped on request, the tail is incomplete'
        $script:Ui['StatusLabel'].Text | Should -BeExactly 'Completed (exit 0) (log incomplete)'
    }

    It 'returns an explicit string array of zero, one or two faults, never a nested array' {
        $zero = Get-GuiChildCopyFaults -Child (New-GuiFakeChild -HasExited $true)
        $zero.GetType().FullName | Should -Be 'System.String[]'
        $zero.Count | Should -Be 0

        $one = Get-GuiChildCopyFaults -Child (New-GuiFakeChild -HasExited $true -OutTask (New-GuiFaultedTask -Message 'one'))
        $one.GetType().FullName | Should -Be 'System.String[]'
        $one.Count | Should -Be 1
        $one[0] | Should -BeExactly 'Out: one'

        $two = Get-GuiChildCopyFaults -Child (New-GuiFakeChild -HasExited $true `
                -OutTask (New-GuiFaultedTask -Message 'one') `
                -ErrTask (New-GuiFaultedTask -Message 'two'))
        $two.GetType().FullName | Should -Be 'System.String[]'
        $two.Count | Should -Be 2
        $two[0] | Should -BeExactly 'Out: one'
        $two[1] | Should -BeExactly 'Err: two'
    }

    It 'a start failure that already opened the log writers leaves them closed' {
        $before = @(Get-ChildItem -LiteralPath $script:TestLogDir -Filter '*.log' | ForEach-Object { $_.FullName })
        $missing = Join-Path $script:TestTemp 'missing-parent\install.ps1'

        { Start-GuiChild -ScriptPath $missing -ArgumentText '' } | Should -Throw

        $after = @(Get-ChildItem -LiteralPath $script:TestLogDir -Filter '*.log' | ForEach-Object { $_.FullName })
        $new = @($after | Where-Object { $before -notcontains $_ })
        $new.Count | Should -Be 2
        foreach ($file in $new) {
            $stream = [System.IO.File]::Open($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
            $stream.Dispose()
            $stream | Should -Not -BeNullOrEmpty
        }
    }

    It 'keeps the window open and starts nothing when an elevated run needs the relaunch help' {
        Reset-GuiRuntime -Preset 'Full' -IsAdmin $true
        $form = New-GuiFormProbe
        $script:Ui['Form'] = $form
        Enable-GuiStartChildStub
        try {
            Set-GuiPromptAnswers 'Yes', 'Yes', 'OK'
            Invoke-GuiRunClick
        }
        finally {
            Disable-GuiStartChildStub
        }

        $script:StartChildCalls.Count | Should -Be 0
        @($script:PromptTexts).Count | Should -Be 3
        $script:PromptTexts[1] | Should -Match 'Scoop'
        $help = $script:PromptTexts[2]
        $help | Should -Match 'pwsh -NoProfile -File'
        $help | Should -Match 'cannot drop its own token'
        $help | Should -Not -Match '(?i)restored|de-?elevat'
        $script:Running | Should -BeFalse
        $script:Run | Should -BeNullOrEmpty
        $form.CloseCount | Should -Be 0
        $script:Timer.Enabled | Should -BeFalse
    }

    It 'builds the relaunch help without spawning a process' {
        $definition = Get-FunctionAst -Ast $script:WrapperAst -Name 'Start-GuiRelaunch'

        $definition | Should -Not -BeNullOrEmpty
        $commands = @($definition.FindAll({
                    $args[0] -is [System.Management.Automation.Language.CommandAst]
                }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        $commands | Should -Contain 'Show-GuiPrompt'
        $commands | Should -Not -Contain 'Start-Process'
        $commands | Should -Not -Contain 'explorer.exe'
        $commands | Should -Not -Contain 'schtasks'
        $definition.Extent.Text | Should -Not -Match 'Process\]::Start'
    }

    It 'refuses to start the configured installer script while a test hook is installed' {
        # The guard keys off the configured InstallScript, so pointing that at a
        # stub exercises the real refusal without ever launching install.ps1.
        $script:InstallScript = $script:QuietStub
        $before = @(Get-ChildItem -LiteralPath $script:TestLogDir -Filter '*.log').Count

        { Start-GuiChild -ScriptPath $script:QuietStub -ArgumentText '' } | Should -Throw

        @(Get-ChildItem -LiteralPath $script:TestLogDir -Filter '*.log').Count | Should -Be $before
    }

    It 'still starts a stub path while the test hook is installed' {
        $script:InstallScript = $script:QuietStub
        $child = Add-GuiTestChild (Start-GuiChild -ScriptPath $script:OtherStub -ArgumentText '')

        $child.Process.WaitForExit(20000) | Should -BeTrue
        $child.Process.ExitCode | Should -Be 0
    }

    It 'Add-GuiLogLine survives the production empty Ui hashtable' {
        # P1: the production state starts as Ui=@{} under StrictMode Latest, so
        # reading $script:Ui.LogBox throws before any window exists.
        $script:Ui = @{}

        $outcome = & {
            Set-StrictMode -Version Latest
            try { Add-GuiLogLine -Line 'smoke'; 'ok' } catch { "threw: $($_.Exception.Message)" }
        }

        $outcome | Should -BeExactly 'ok'
    }

    It 'Assert-GuiLogDir reports a missing log folder as exactly one false, not an array' {
        # Regression: the old else-branch emitted its message with Write-Output and
        # then returned $false, so callers saw an object[] whose truthiness is True
        # and the "no writable log folder" guard passed incorrectly.
        $script:Ui = @{}
        $script:LogDir = $null
        $original = (Get-Item function:script:Initialize-GuiLogDir).ScriptBlock
        Set-Item -Path function:script:Initialize-GuiLogDir -Value { return $null }
        try {
            $result = & {
                Set-StrictMode -Version Latest
                Assert-GuiLogDir
            }
        }
        finally {
            Set-Item -Path function:script:Initialize-GuiLogDir -Value $original
        }

        $items = @($result)
        $items.Count | Should -Be 1
        $items[0].GetType().FullName | Should -Be 'System.Boolean'
        $items[0] | Should -BeFalse
        (-not $result) | Should -BeTrue
        @($script:PromptTexts).Count | Should -Be 0
    }
}
