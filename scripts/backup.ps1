#Requires -Version 7.0
<#
.SYNOPSIS
    Snapshot PowerShell 7 and optional Neovim, Windows Terminal, VS Code, and Git configs into .\config.
#>

[CmdletBinding()]
param(
    [string] $Destination,
    [switch] $Mirror,
    [switch] $DryRun,
    [switch] $IncludeNeovim,
    [switch] $IncludeWindowsTerminal,
    [switch] $IncludeVSCode,
    [switch] $IncludeGit,
    [switch] $All
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($All) {
    $IncludeNeovim = $true
    $IncludeWindowsTerminal = $true
    $IncludeVSCode = $true
    $IncludeGit = $true
}

$RepoRoot = Split-Path -Path $PSScriptRoot -Parent

if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $RepoRoot 'config'
}
else {
    $Destination = if ([IO.Path]::IsPathRooted($Destination)) {
        [IO.Path]::GetFullPath($Destination)
    }
    else {
        [IO.Path]::GetFullPath((Join-Path $RepoRoot $Destination))
    }
}

# Guard against deleting live files outside the repo when -Mirror is set.
if ($Mirror -and -not $Destination.StartsWith([IO.Path]::GetFullPath($RepoRoot), [StringComparison]::OrdinalIgnoreCase)) {
    throw "-Mirror only works with a destination inside the repository; got '$Destination'."
}

. (Join-Path $PSScriptRoot 'common.ps1')

$documents   = Get-DocumentsFolder
$skipPattern = '\.(bak|log|tmp)$|\.bak\.|^\.gitkeep$'
$stats       = @{ Total = 0; Changed = 0; Failed = 0 }

function Write-BackupPlan {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [dry-run] $Message" -ForegroundColor Magenta
}

function Backup-DirectoryTarget {
    param(
        [Parameter(Mandatory)][string] $Label,
        [Parameter(Mandatory)][string] $Source,
        [Parameter(Mandatory)][string] $Target
    )

    if (-not (Test-PathExists $Source)) {
        Write-Warn "$Label not found ($Source), skipped"
        return
    }

    Write-Info "$Label -> $Target"
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $files = @(
        Get-ChildItem -LiteralPath $Source -File -Recurse |
            Where-Object { $_.Name -notmatch $skipPattern }
    )

    foreach ($file in $files) {
        $relative = $file.FullName.Substring($Source.Length).TrimStart('\')
        if ($relative -match '(^|\\)\.git(\\|$)') { continue }

        $destination = Join-Path $Target $relative
        [void]$seen.Add($relative)
        $stats.Total++

        try {
            if ((Test-PathExists $destination) -and (Test-FileEqual $destination $file.FullName)) {
                Write-Ok "$Label\$relative unchanged"
                continue
            }

            if ($DryRun) {
                $verb = if (Test-PathExists $destination) { 'update' } else { 'add' }
                Write-BackupPlan "would $verb $Label\$relative"
                $stats.Changed++
                continue
            }

            $parent = Split-Path -Parent $destination
            if ($parent) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
            Write-Ok "$Label\$relative updated"
            $stats.Changed++
        }
        catch {
            $stats.Failed++
            Write-Warn "$Label\$relative not copied: $($_.Exception.Message)"
        }
    }

    if ($Mirror -and (Test-PathExists $Target)) {
        $stale = @(
            Get-ChildItem -LiteralPath $Target -File -Recurse |
                Where-Object { $_.Name -notmatch $skipPattern } |
                ForEach-Object { $_.FullName.Substring($Target.Length).TrimStart('\') } |
                Where-Object { -not $seen.Contains($_) }
        )

        foreach ($relative in $stale) {
            if ($DryRun) {
                Write-BackupPlan "would remove $Label\$relative (not on this machine)"
                $stats.Changed++
                continue
            }
            try {
                Remove-Item -LiteralPath (Join-Path $Target $relative) -Force
                Write-Warn "$Label\$relative removed (not on this machine)"
                $stats.Changed++
            }
            catch {
                $stats.Failed++
                Write-Warn "$Label\$relative could not be removed: $($_.Exception.Message)"
            }
        }
    }
}

function Backup-SingleFileTarget {
    param(
        [Parameter(Mandatory)][string] $Label,
        [Parameter(Mandatory)][string] $SourceFile,
        [Parameter(Mandatory)][string] $TargetFile
    )

    if (-not (Test-PathExists $SourceFile)) {
        Write-Warn "$Label not found ($SourceFile), skipped"
        return
    }

    Write-Info "$Label -> $TargetFile"
    $stats.Total++
    try {
        if ((Test-PathExists $TargetFile) -and (Test-FileEqual $TargetFile $SourceFile)) {
            Write-Ok "$Label unchanged"
            return
        }

        if ($DryRun) {
            $verb = if (Test-PathExists $TargetFile) { 'update' } else { 'add' }
            Write-BackupPlan "would $verb $Label"
            $stats.Changed++
            return
        }

        $parent = Split-Path -Parent $TargetFile
        if ($parent) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        Copy-Item -LiteralPath $SourceFile -Destination $TargetFile -Force
        Write-Ok "$Label updated"
        $stats.Changed++
    }
    catch {
        $stats.Failed++
        Write-Warn "$Label not copied: $($_.Exception.Message)"
    }
}

function Backup-VSCodeTarget {
    param([Parameter(Mandatory)][string] $TargetDir)

    $vscodeUserDir = Join-Path $env:APPDATA 'Code\User'
    $foundAny = $false
    foreach ($fileName in @('settings.json', 'keybindings.json')) {
        $src = Join-Path $vscodeUserDir $fileName
        if (Test-PathExists $src) {
            $foundAny = $true
            Backup-SingleFileTarget -Label "VSCode\$fileName" -SourceFile $src -TargetFile (Join-Path $TargetDir $fileName)
        }
    }

    $codeCmd = Get-Command code.cmd -ErrorAction SilentlyContinue
    if (-not $codeCmd) { $codeCmd = Get-Command code -ErrorAction SilentlyContinue }
    if ($codeCmd) {
        $foundAny = $true
        $extFile = Join-Path $TargetDir 'extensions.txt'
        $stats.Total++
        try {
            $extensions = @(& $codeCmd.Source --list-extensions 2>$null | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object)
            $content = ($extensions -join "`n") + "`n"
            $existing = if (Test-PathExists $extFile) { Get-Content -LiteralPath $extFile -Raw } else { $null }
            if ($existing -eq $content) {
                Write-Ok 'VSCode\extensions.txt unchanged'
            }
            elseif ($DryRun) {
                Write-BackupPlan "would update VSCode\extensions.txt ($($extensions.Count) extension(s))"
                $stats.Changed++
            }
            else {
                New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
                [System.IO.File]::WriteAllText($extFile, $content, [System.Text.UTF8Encoding]::new($false))
                Write-Ok "VSCode\extensions.txt updated ($($extensions.Count) extension(s))"
                $stats.Changed++
            }
        }
        catch {
            $stats.Failed++
            Write-Warn "VSCode\extensions.txt could not be exported: $($_.Exception.Message)"
        }
    }

    if (-not $foundAny) {
        Write-Warn "VS Code config not found ($vscodeUserDir), skipped"
    }
}

Write-Step $(if ($DryRun) { 'Previewing configuration backup (dry-run)' } else { 'Backing up configuration' })
Write-Host "target: $Destination"

Backup-DirectoryTarget -Label 'PowerShell' `
    -Source (Join-Path $documents 'PowerShell') `
    -Target (Join-Path $Destination 'PowerShell')

if ($IncludeNeovim) {
    Backup-DirectoryTarget -Label 'Neovim' `
        -Source (Join-Path $env:LOCALAPPDATA 'nvim') `
        -Target (Join-Path $Destination 'Neovim')
}

if ($IncludeWindowsTerminal) {
    Backup-SingleFileTarget -Label 'WindowsTerminal\settings.json' `
        -SourceFile (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json') `
        -TargetFile (Join-Path $Destination 'WindowsTerminal\settings.json')
}

if ($IncludeVSCode) {
    Backup-VSCodeTarget -TargetDir (Join-Path $Destination 'VSCode')
}

if ($IncludeGit) {
    Backup-SingleFileTarget -Label 'Git\.gitconfig' `
        -SourceFile (Join-Path $env:USERPROFILE '.gitconfig') `
        -TargetFile (Join-Path $Destination 'Git\.gitconfig')
}

Write-Host ''
if ($DryRun) {
    Write-Host "$($stats.Total) file(s) checked, $($stats.Changed) change(s) planned (dry-run, nothing modified)." -ForegroundColor Cyan
}
else {
    Write-Host "$($stats.Total) file(s) checked, $($stats.Changed) change(s)." -ForegroundColor Cyan
}
if ($stats.Failed -gt 0) {
    Write-Fail "$($stats.Failed) item(s) failed; see the warnings above."
    exit 1
}
if (-not $DryRun -and $stats.Changed -gt 0) {
    Write-Host 'Commit/push the config folder so the snapshot follows you to the next machine.' -ForegroundColor Cyan
}
