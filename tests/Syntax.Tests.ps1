#Requires -Version 5.1
<#
    Syntax checks for every production script in the repository.
    Read-only: parses the files, never executes them.
#>

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:ScriptFiles = @(
        Get-ChildItem -LiteralPath $script:RepoRoot -Filter '*.ps1' -File -ErrorAction Stop
    )
}

Describe 'PowerShell syntax' {
    It 'finds the three production scripts' {
        $script:ScriptFiles.Count | Should -Be 3 -Because 'windots ships install.ps1, backup.ps1 and debloat-app.ps1'
    }

    It 'parses every production .ps1 with zero errors' {
        foreach ($file in $script:ScriptFiles) {
            $tokens = $null
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseFile(
                $file.FullName,
                [ref]$tokens,
                [ref]$errors
            ) | Out-Null

            $errors | Should -BeNullOrEmpty -Because "$($file.Name) must parse cleanly"
        }
    }
}
