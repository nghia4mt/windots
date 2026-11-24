# Shared runtime helpers for scripts\install.ps1, scripts\backup.ps1, and scripts\debloat-app.ps1.

function Write-Step {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host ''
    Write-Host "==> $Message" -ForegroundColor Cyan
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

function Write-Fail {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "    [fail] $Message" -ForegroundColor Red
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-PathExists {
    param([Parameter(Mandatory)][string] $Path)
    return [bool](Test-Path -LiteralPath $Path)
}

function Test-FileEqual {
    param(
        [Parameter(Mandatory)][string] $First,
        [Parameter(Mandatory)][string] $Second
    )
    if ((Get-Item -LiteralPath $First).Length -ne (Get-Item -LiteralPath $Second).Length) {
        return $false
    }
    $a = Get-FileHash -LiteralPath $First -Algorithm SHA256
    $b = Get-FileHash -LiteralPath $Second -Algorithm SHA256
    return ($a.Hash -eq $b.Hash)
}

function Get-DocumentsFolder {
    # Respect OneDrive-redirected Documents folders.
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($documents)) {
        $documents = Join-Path $env:USERPROFILE 'Documents'
    }
    return $documents
}

function Copy-Tree {
    param(
        [Parameter(Mandatory)][string] $Source,
        [Parameter(Mandatory)][string] $Target,
        [string] $Exclude,
        [Parameter(Mandatory)][scriptblock] $Action
    )

    if (-not (Test-PathExists $Source)) { return }

    $files = @(Get-ChildItem -LiteralPath $Source -File -Recurse)
    if ($Exclude) {
        $files = @($files | Where-Object { $_.Name -notmatch $Exclude })
    }
    if ($files.Count -eq 0) { return }

    New-Item -ItemType Directory -Path $Target -Force | Out-Null

    foreach ($file in $files) {
        $relative = $file.FullName.Substring($Source.Length).TrimStart('\')
        $destination = Join-Path $Target $relative
        $destinationFolder = Split-Path -Parent $destination
        if ($destinationFolder) {
            New-Item -ItemType Directory -Path $destinationFolder -Force | Out-Null
        }
        & $Action $file $relative $destination
    }
}
