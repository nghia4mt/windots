#Requires -Version 5.1
<#
    Contract and behavioural checks for backup.ps1.

    Only -Destination in Pester's $TestDrive is used. Source inspection shows
    that without -Mirror the script only creates directories and copies files;
    Remove-Item is reachable only under "if ($Mirror)", and -Mirror refuses a
    destination outside the repository. The -Mirror rejection is tested here
    and never touches the filesystem.
#>

BeforeAll {
    . (Join-Path $PSScriptRoot 'Common.ps1')

    $script:BackupPath = Join-Path $script:RepoRoot 'scripts\backup.ps1'
    $script:BackupAst  = Get-ParsedScript $script:BackupPath
    $script:BackupText = Get-ScriptText $script:BackupPath

    $script:Source = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell'
    $script:SkipPattern = '\.(bak|log|tmp)$|\.bak\.'
}

Describe 'backup.ps1 contract' {
    It 'documents the -Destination, -Mirror, -IncludeNeovim, -IncludeWindowsTerminal, -IncludeVSCode, -IncludeGit, -All and -DryRun parameters' {
        $names = Get-ParameterNames $script:BackupAst
        $names | Should -Contain 'Destination'
        $names | Should -Contain 'Mirror'
        $names | Should -Contain 'IncludeNeovim'
        $names | Should -Contain 'IncludeWindowsTerminal'
        $names | Should -Contain 'IncludeVSCode'
        $names | Should -Contain 'IncludeGit'
        $names | Should -Contain 'All'
        $names | Should -Contain 'DryRun'
    }

    It 'exits non-zero when a backup fails' {
        $script:BackupText | Should -Match 'exit 1'
    }
}

Describe 'backup.ps1 -Destination behaviour' {
    It 'copies the live profile into an explicit destination without deleting files' {
        if (-not (Test-Path -LiteralPath $script:Source)) {
            Set-ItResult -Skipped -Because "no live profile folder at $($script:Source)"
            return
        }

        $expected = @(
            Get-ChildItem -LiteralPath $script:Source -File -Recurse |
                Where-Object { $_.Name -notmatch $script:SkipPattern }
        )
        if ($expected.Count -eq 0) {
            Set-ItResult -Skipped -Because 'the live profile folder has no files to back up'
            return
        }

        $destination = Join-Path $TestDrive 'snapshot'
        $output = & $script:BackupPath -Destination $destination *>&1 | Out-String

        $output | Should -Match 'file\(s\) checked'
        $output | Should -Not -Match 'not copied'

        foreach ($file in $expected) {
            $relative = $file.FullName.Substring($script:Source.Length).TrimStart('\')
            $copy = Join-Path $destination (Join-Path 'PowerShell' $relative)

            Test-Path -LiteralPath $copy | Should -BeTrue -Because "$relative must be copied"
            (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash |
                Should -Be (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        }

        $copiedButIgnored = @(
            Get-ChildItem -LiteralPath $destination -File -Recurse |
                Where-Object { $_.Name -match $script:SkipPattern }
        )
        $copiedButIgnored.Count | Should -Be 0 -Because '*.bak* / *.log / *.tmp must be skipped'
    }

    It 'previews changes without creating files when -DryRun is specified' {
        $dryDest = Join-Path $TestDrive 'dry-run-dest'
        $output = & $script:BackupPath -Destination $dryDest -DryRun *>&1 | Out-String

        $? | Should -BeTrue
        $output | Should -Match 'dry-run, nothing modified'
        Test-Path -LiteralPath $dryDest | Should -BeFalse
    }

    It 'refuses -Mirror when the destination is outside the repository' {
        $outside = Join-Path $TestDrive 'mirror-out'
        { & $script:BackupPath -Destination $outside -Mirror } |
            Should -Throw '*inside the repository*'
    }
}
