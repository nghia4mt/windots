#Requires -Version 7.0
# Only pure helpers and a harmless argument-binding stub execute here.
BeforeAll {
    $script:SelectionRoot = Split-Path $PSScriptRoot -Parent
    . (Join-Path $script:SelectionRoot 'scripts/debloat-catalog.ps1')
    . (Join-Path $script:SelectionRoot 'scripts/gui-logic.ps1')
    $script:LegacyPatterns = @(
        'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.BingFinance', 'Microsoft.BingSports',
        'Microsoft.BingTravel', 'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.MicrosoftOfficeHub',
        'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.Microsoft3DViewer', 'Microsoft.MixedReality.Portal',
        'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo', 'Microsoft.WindowsFeedbackHub', 'Microsoft.WindowsMaps',
        'Microsoft.People', 'Microsoft.SkypeApp', 'Microsoft.Teams', 'MSTeams', 'Clipchamp.Clipchamp',
        'Microsoft.PowerAutomateDesktop', 'Microsoft.Todos', 'Microsoft.Copilot', 'Microsoft.OutlookForWindows',
        'Microsoft.WindowsCommunicationsApps', 'Microsoft.549981C3F5F10', 'Microsoft.Windows.DevHome',
        'Microsoft.MicrosoftJournal', 'Microsoft.Print3D', 'Microsoft.OneConnect', 'Microsoft.NetworkSpeedTest',
        'SpotifyAB.SpotifyMusic', 'Disney.37853FC22B2CE', 'BytedancePte.Ltd.TikTok'
    )
}

Describe 'Default app catalog compatibility' {
    It 'preserves the original order and includes the merged package catalog' {
        $catalog = @(Get-DebloatAppCatalog)
        $catalog.Count | Should -Be 42
        @($catalog.Pattern)[0..33] | Should -Be $script:LegacyPatterns
        @($catalog.Key | Select-Object -Unique).Count | Should -Be $catalog.Count
        foreach ($entry in $catalog) {
            $entry.Key | Should -Not -BeNullOrEmpty
            $entry.Label | Should -Not -BeNullOrEmpty
            $entry.Pattern | Should -Not -BeNullOrEmpty
        }
    }
    It 'returns fresh entries so callers cannot alter future catalog results' {
        $first = @(Get-DebloatAppCatalog)
        $first[0].Pattern = 'Microsoft.WindowsStore'
        @(Get-DebloatAppCatalog)[0].Pattern | Should -Be 'Microsoft.BingNews'
    }
}

Describe 'Pure default app selection' {
    It 'includes the requested identities in the default catalog' {
        $expected = @(
            '5319275A.WhatsAppDesktop', 'AdobeSystemsIncorporated.AdobeCreativeCloudExpress',
            '7EE7776C.LinkedInforWindows', 'Microsoft.GamingApp', 'Microsoft.XboxApp',
            'Microsoft.XboxGamingOverlay', 'Microsoft.XboxGameOverlay', 'Microsoft.XboxSpeechToTextOverlay'
        )
        $catalog = @(Get-DebloatAppCatalog)
        $catalog.Count | Should -Be 42
        foreach ($key in $expected) {
            $catalog.Key | Should -Contain $key
            @(Resolve-DebloatAppSelection) | Should -Contain $key
        }
    }
    It 'allows selecting the newly merged apps explicitly' {
        @(Resolve-DebloatAppSelection -SelectedApps '5319275A.WhatsAppDesktop') |
            Should -Be @('5319275A.WhatsAppDesktop')
        @(Resolve-DebloatAppSelection -SelectedApps 'AdobeSystemsIncorporated.AdobeCreativeCloudExpress,Microsoft.BingNews,7EE7776C.LinkedInforWindows') |
            Should -Be @('AdobeSystemsIncorporated.AdobeCreativeCloudExpress', 'Microsoft.BingNews', '7EE7776C.LinkedInforWindows')
    }
    It 'rejects protected Xbox dependencies and the unverified Adobe identity' {
        foreach ($key in @('Microsoft.XboxIdentityProvider', 'Microsoft.Xbox.TCUI', 'AdobeSystemsIncorporated.AdobeExpress')) {
            { Resolve-DebloatAppSelection -SelectedApps $key } | Should -Throw '*Unknown*'
        }
    }
    It 'preserves CLI defaults only when selection is omitted' {
        $expectedDefaults = @($script:LegacyPatterns + @((Get-DebloatAppCatalog).Pattern | Select-Object -Last 8))
        @(Resolve-DebloatAppSelection) | Should -Be $expectedDefaults
        @(Resolve-DebloatAppSelection -SkipDefaultApps).Count | Should -Be 0
    }
    It 'resolves only the selected subset and normalizes comma-separated CLI keys' {
        @(Resolve-DebloatAppSelection -SelectedApps ' Microsoft.BingNews,Microsoft.BingWeather ', 'Clipchamp.Clipchamp') |
            Should -Be @('Microsoft.BingNews', 'Microsoft.BingWeather', 'Clipchamp.Clipchamp')
    }
    It 'deduplicates canonical patterns while preserving selection order' {
        @(Resolve-DebloatAppSelection -SelectedApps 'Clipchamp.Clipchamp', 'microsoft.bingnews', 'Microsoft.BingNews') |
            Should -Be @('Clipchamp.Clipchamp', 'Microsoft.BingNews')
    }
    It 'rejects explicit empty or malformed selections instead of reverting to defaults' {
        { Resolve-DebloatAppSelection -SelectedApps @() } | Should -Throw
        { Resolve-DebloatAppSelection -SelectedApps $null } | Should -Throw
        { Resolve-DebloatAppSelection -SelectedApps '' } | Should -Throw
        { Resolve-DebloatAppSelection -SelectedApps 'Microsoft.BingNews,' } | Should -Throw
    }
    It 'rejects selection combined with skip rather than guessing precedence' {
        { Resolve-DebloatAppSelection -SelectedApps 'Microsoft.BingNews' -SkipDefaultApps } | Should -Throw
    }
    It 'rejects unknown and protected package keys without emitting a partial plan' {
        $script:SelectionOutput = [System.Collections.Generic.List[string]]::new()
        { Resolve-DebloatAppSelection -SelectedApps 'Microsoft.BingNews', 'Microsoft.WindowsStore' |
            ForEach-Object { $script:SelectionOutput.Add($_) } } | Should -Throw '*Unknown*'
        $script:SelectionOutput.Count | Should -Be 0
    }
    It 'validates the script selection before importing system modules or reaching its main flow' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $script:SelectionRoot 'scripts/debloat-app.ps1'), [ref]$tokens, [ref]$parseErrors)
        $parseErrors.Count | Should -Be 0
        $names = @($ast.ParamBlock.Parameters.Name.VariablePath.UserPath)
        $names | Should -Contain 'SelectedApps'
        $names | Should -Contain 'SkipDefaultApps'
        $resolve = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Resolve-DebloatAppSelection'
        }, $true))
        $imports = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Import-Module'
        }, $true))
        $resolve.Count | Should -Be 1
        foreach ($command in $imports) { $resolve[0].Extent.StartOffset | Should -BeLessThan $command.Extent.StartOffset }
    }
}

Describe 'GUI selected-app argument contract' {
    It 'preserves old builder behavior when SelectedApps is omitted' {
        (New-GuiDebloatPlan -ScriptPath 'C:\debloat-app.ps1' -Options @{}).Arguments | Should -Be '-DryRun'
    }
    It 'renders explicit empty GUI selection as SkipDefaultApps in both preview and apply' {
        foreach ($dryRun in @($true, $false)) {
            $plan = New-GuiDebloatPlan -ScriptPath 'C:\debloat-app.ps1' -Options @{} -SelectedApps @() -DryRun $dryRun
            $plan.Arguments | Should -Match '-SkipDefaultApps'
            $plan.Arguments | Should -Not -Match '-SelectedApps'
        }
    }
    It 'passes multiple keys through the actual child command line without expanding to all defaults' {
        $stub = Join-Path $TestDrive 'selection argv stub.ps1'
        @'
param([string[]] $SelectedApps, [switch] $SkipDefaultApps, [switch] $DryRun)
[pscustomobject]@{ SelectedApps = @($SelectedApps); SkipDefaultApps = [bool]$SkipDefaultApps; DryRun = [bool]$DryRun } | ConvertTo-Json -Compress
'@ | Set-Content -LiteralPath $stub -Encoding utf8
        $plan = New-GuiDebloatPlan -ScriptPath $stub -Options @{} -SelectedApps @('Microsoft.BingNews', 'Clipchamp.Clipchamp')
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = (Get-Process -Id $PID).Path
        $psi.Arguments = '-NoProfile -File "' + $stub + '" ' + $plan.Arguments
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $child = [System.Diagnostics.Process]::Start($psi)
        try {
            $stdout = $child.StandardOutput.ReadToEndAsync()
            $stderr = $child.StandardError.ReadToEndAsync()
            $child.WaitForExit(10000) | Should -BeTrue
            $child.ExitCode | Should -Be 0 -Because $stderr.GetAwaiter().GetResult()
            $actual = $stdout.GetAwaiter().GetResult() | ConvertFrom-Json
            $actual.DryRun | Should -BeTrue
            $actual.SkipDefaultApps | Should -BeFalse
            @(Resolve-DebloatAppSelection -SelectedApps $actual.SelectedApps) | Should -Be @('Microsoft.BingNews', 'Clipchamp.Clipchamp')
        } finally {
            if (-not $child.HasExited) { $child.Kill($true); $child.WaitForExit() }
            $child.Dispose()
        }
    }
}
