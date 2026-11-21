#Requires -Version 5.1
<#
    Syntax checks for every production script in the repository.
    Read-only: parses the files, never executes them.
#>

BeforeAll {
    . (Join-Path $PSScriptRoot 'Common.ps1')

    # The GUI entry point at the repo root and all supporting scripts under scripts\.
    $script:ScriptFiles = @(
        Get-ChildItem -LiteralPath $script:RepoRoot -Filter '*.ps1' -File -ErrorAction Stop
        Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'scripts') -Filter '*.ps1' -File -ErrorAction Stop
    )
}

Describe 'PowerShell syntax' {
    It 'parses every production .ps1 with zero errors' {
        $script:ScriptFiles.Count | Should -BeGreaterThan 0

        foreach ($file in $script:ScriptFiles) {
            Get-ParseErrors $file.FullName |
                Should -BeNullOrEmpty -Because "$($file.Name) must parse cleanly"
        }
    }

    It 'keeps the GUI at the repo root, supporting scripts under scripts\, and ships no TUI scripts' {
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'windots-gui.ps1') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'start-gui.cmd') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'scripts') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'scripts\gui-runner.ps1') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'scripts\doctor.ps1') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'scripts\app-inventory.ps1') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'scripts\uninstall-app.ps1') -PathType Leaf | Should -BeTrue
        foreach ($legacyDir in @('gui', 'lib')) {
            Test-Path -LiteralPath (Join-Path $script:RepoRoot $legacyDir) | Should -BeFalse
        }
        foreach ($tuiFile in @('windots.ps1', 'windots.cmd', 'scripts\windots.ps1', 'scripts\windots.cmd')) {
            Test-Path -LiteralPath (Join-Path $script:RepoRoot $tuiFile) | Should -BeFalse
        }
    }
}

Describe 'start-gui.cmd launcher' {
    It 'is pure ASCII with CRLF line endings and safely discovers pwsh 7' {
        $launcher = Join-Path $script:RepoRoot 'start-gui.cmd'
        $bytes = [System.IO.File]::ReadAllBytes($launcher)
        $nonAscii = @($bytes | Where-Object { $_ -gt 127 })
        $nonAscii.Count | Should -Be 0

        $text = [System.IO.File]::ReadAllText($launcher)
        $text | Should -Match "`r`n"
        ($text -replace "`r`n", '') | Should -Not -Match "`n"
        $text | Should -Match '(?m)^@echo off\r?$'
        $text | Should -Match 'where pwsh'
        $text | Should -Match 'PowerShell\\7\\pwsh\.exe'
        $text | Should -Match 'WindowsApps\\pwsh\.exe'
        $text | Should -Match '%~dp0windots-gui\.ps1'
        $text | Should -Not -Match '-Verb\s+RunAs|-NoExit|[A-Za-z]:\\Users\\'
    }
}
