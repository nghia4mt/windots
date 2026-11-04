#Requires -Version 7.0

<#
.SYNOPSIS
    Snapshot the current PowerShell configuration into .\config.

.DESCRIPTION
    Copies every file from
        %USERPROFILE%\Documents\PowerShell    (PowerShell 7)
    into the repository, so install.ps1 can put it back on a new machine.
    Windows PowerShell 5.1 is no longer tracked.

    Files matching *.bak* / *.log / *.tmp are ignored.

.PARAMETER Destination
    Folder inside the repo that receives the snapshot. Default: .\config

.PARAMETER Mirror
    Also delete files in the destination that no longer exist in the source,
    keeping the repo an exact copy of the machine.

.EXAMPLE
    .\backup.ps1

.EXAMPLE
    .\backup.ps1 -Mirror
#>

[CmdletBinding()]
param(
    [string] $Destination,
    [switch] $Mirror
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $PSScriptRoot 'config'
}
else {
    # Relative destinations resolve against the repo, not the current directory.
    $Destination = if ([IO.Path]::IsPathRooted($Destination)) {
        [IO.Path]::GetFullPath($Destination)
    }
    else {
        [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $Destination))
    }
}

# -Mirror deletes files that are not in the source, so it must stay inside the
# repository: pointing it at the live profile folder would delete real files.
if ($Mirror -and -not $Destination.StartsWith([IO.Path]::GetFullPath($PSScriptRoot), [StringComparison]::OrdinalIgnoreCase)) {
    throw "-Mirror only works with a destination inside the repository; got '$Destination'."
}

function Write-Info {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    $Message" -ForegroundColor Gray
}

function Write-Ok {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [ok]   $Message" -ForegroundColor Green
}

function Write-Warn {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [warn] $Message" -ForegroundColor Yellow
}

$documents = [Environment]::GetFolderPath('MyDocuments')
if ([string]::IsNullOrWhiteSpace($documents)) {
    $documents = Join-Path $env:USERPROFILE 'Documents'
}

$sources = [ordered]@{
    'PowerShell' = Join-Path $documents 'PowerShell'
}

$skipPattern = '\.(bak|log|tmp)$|\.bak\.'

Write-Host 'Backing up PowerShell configuration' -ForegroundColor White
Write-Host "source: $documents"
Write-Host "target: $Destination"

$total = 0
$changed = 0
$failed = 0

foreach ($name in $sources.Keys) {
    $source = $sources[$name]

    if (-not (Test-Path -LiteralPath $source)) {
        Write-Warn "$name not found, skipped"
        continue
    }

    $target = Join-Path $Destination $name
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    Write-Info "$name -> $target"

    $files = Get-ChildItem -LiteralPath $source -File -Recurse |
        Where-Object { $_.Name -notmatch $skipPattern }

    $seen = @()

    foreach ($file in $files) {
        $relative = $file.FullName.Substring($source.Length).TrimStart('\')
        $seen += $relative

        $destPath = Join-Path $target $relative
        $destDir = Split-Path -Parent $destPath
        if ($destDir) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }

        $total++

        try {
            if (Test-Path -LiteralPath $destPath) {
                $a = (Get-FileHash -LiteralPath $destPath -Algorithm SHA256).Hash
                $b = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
                if ($a -eq $b) {
                    Write-Ok "$relative unchanged"
                    continue
                }
            }

            Copy-Item -LiteralPath $file.FullName -Destination $destPath -Force
            Write-Ok "$relative updated"
            $changed++
        }
        catch {
            $failed++
            Write-Warn "$relative not copied: $($_.Exception.Message)"
        }
    }

    if ($Mirror) {
        $stale = Get-ChildItem -LiteralPath $target -File -Recurse |
            Where-Object { $_.Name -notmatch $skipPattern } |
            ForEach-Object { $_.FullName.Substring($target.Length).TrimStart('\') } |
            Where-Object { $seen -notcontains $_ }

        foreach ($relative in $stale) {
            try {
                Remove-Item -LiteralPath (Join-Path $target $relative) -Force
                Write-Warn "$relative removed (not on this machine)"
                $changed++
            }
            catch {
                $failed++
                Write-Warn "$relative could not be removed: $($_.Exception.Message)"
            }
        }
    }
}

Write-Host ''
Write-Host "$total file(s) checked, $changed change(s)." -ForegroundColor Cyan
if ($failed -gt 0) {
    Write-Host "$failed item(s) failed; see the warnings above." -ForegroundColor Yellow
}
if ($changed -gt 0) {
    Write-Host 'Commit/push the config folder so the snapshot follows you to the next machine.' -ForegroundColor Cyan
}
