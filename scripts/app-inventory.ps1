# Installed application inventory, protected-app checks, and safe leftover discovery.

function Get-ProtectedInstalledAppPattern {
    return @(
        '^scoop$'
        '^Microsoft\.WindowsStore$'
        '^Microsoft\.DesktopAppInstaller$'
        '^Microsoft\.WindowsTerminal$'
        '^Microsoft\.WindowsCalculator$'
        '^Microsoft\.WindowsNotepad$'
        '^Microsoft\.Paint$'
        '^Microsoft\.Windows\.Photos$'
        '^Microsoft\.WindowsCamera$'
        '^Microsoft\.ScreenSketch$'
        '^Microsoft\.WindowsAlarms$'
        '^Microsoft\.MicrosoftStickyNotes$'
        '^Microsoft\.SecHealthUI$'
        '^Microsoft\.VCLibs\.'
        '^Microsoft\.UI\.Xaml\.'
        '^Microsoft\.NET\.'
        '^Microsoft\.Services\.Store\.'
        '^Microsoft\.StorePurchaseApp$'
        '^Microsoft\.WebMediaExtensions$'
        '^Microsoft\.WebpImageExtension$'
        '^Microsoft\.HEIFImageExtension$'
        '^Microsoft\.VP9VideoExtensions$'
        '^Microsoft\.RawImageExtension$'
        '^Microsoft\.EdgeWebView'
        '^Microsoft\.MicrosoftEdge\.Stable$'
        '^Microsoft\.AAD\.'
        '^Microsoft\.AccountsControl$'
        '^Microsoft\.BioEnrollment$'
        '^Microsoft\.CredDialogHost$'
        '^Microsoft\.ECApp$'
        '^Microsoft\.LockApp$'
        '^Microsoft\.Windows\.'
        '^Windows\.'
        '^MicrosoftWindows\.'
        '^NcsiUwpApp$'
        '^1527c705-839a-4832-9118-54d4Bd6a0c89$'
        '^c5e2524a-ea46-4f67-841f-6a9465d9d515$'
        '^E2A4F912-2574-4A75-9BB0-0D023378592B$'
        '^F46D4000-FD22-4DB4-AC8E-4E1DDDE828FE$'
    )
}

function Test-ProtectedInstalledApp {
    param(
        [Parameter(Mandatory)][string] $Name,
        [string] $Source = ''
    )

    if ([string]::IsNullOrWhiteSpace($Name)) { return $true }
    $trimmed = $Name.Trim()
    if ($Source -eq 'Scoop' -and $trimmed -ieq 'scoop') { return $true }

    foreach ($pattern in (Get-ProtectedInstalledAppPattern)) {
        if ($trimmed -match $pattern) { return $true }
    }
    return $false
}

function Test-SafeLeftoverPath {
    param([Parameter(Mandatory)][string] $Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }

    try {
        $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    }
    catch {
        return $false
    }

    # Must be a rooted local drive path with at least two segments below the drive root (e.g. C:\Dir\App).
    if ($full -notmatch '^[A-Za-z]:\\') { return $false }
    $segments = @($full.Substring(3).Split('\', [System.StringSplitOptions]::RemoveEmptyEntries))
    if ($segments.Count -lt 2) { return $false }

    $forbiddenExact = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in @(
            $env:SystemRoot
            (Join-Path $env:SystemRoot 'System32')
            $env:ProgramFiles
            ${env:ProgramFiles(x86)}
            $env:ProgramData
            $env:USERPROFILE
            $env:APPDATA
            $env:LOCALAPPDATA
            (Join-Path $env:LOCALAPPDATA 'Programs')
            (Join-Path $env:LOCALAPPDATA 'Packages')
            (Join-Path $env:LOCALAPPDATA 'Temp')
            (Join-Path $env:USERPROFILE 'Desktop')
            (Join-Path $env:USERPROFILE 'Documents')
            (Join-Path $env:USERPROFILE 'Downloads')
            (Join-Path $env:USERPROFILE 'scoop')
            (Join-Path $env:USERPROFILE 'scoop\apps')
            (Join-Path $env:USERPROFILE 'scoop\persist')
            (Join-Path $env:USERPROFILE 'scoop\shims')
            $env:SCOOP
        )) {
        if (-not [string]::IsNullOrWhiteSpace($candidate)) {
            try { [void]$forbiddenExact.Add([System.IO.Path]::GetFullPath($candidate).TrimEnd('\')) } catch { }
        }
    }
    if ($forbiddenExact.Contains($full)) { return $false }

    # Never allow deleting anything inside Windows system directories.
    if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
        $winRoot = [System.IO.Path]::GetFullPath($env:SystemRoot).TrimEnd('\') + '\'
        if ($full.StartsWith($winRoot, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }

    # Never delete broad vendor or shared container directories by leaf name.
    $leaf = $segments[-1]
    $protectedLeaves = @(
        'Microsoft', 'Windows', 'WindowsApps', 'Common Files', 'Package Cache',
        'Temp', 'Temporary Internet Files', 'Packages', 'Programs', 'Roaming',
        'Local', 'LocalLow', 'scoop', 'apps', 'persist', 'shims', 'System32', 'SysWOW64'
    )
    if ($protectedLeaves -contains $leaf) { return $false }

    return $true
}

function Find-AppLeftoverPath {
    param(
        [Parameter(Mandatory)][pscustomobject] $App,
        [string[]] $SearchRoots
    )

    $found = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $addCandidate = {
        param([string] $Candidate)
        if ([string]::IsNullOrWhiteSpace($Candidate)) { return }
        if (-not (Test-SafeLeftoverPath -Path $Candidate)) { return }
        if (-not (Test-Path -LiteralPath $Candidate)) { return }
        $normalized = [System.IO.Path]::GetFullPath($Candidate).TrimEnd('\')
        if ($seen.Add($normalized)) { $found.Add($normalized) }
    }

    if ($App.PSObject.Properties['InstallLocation'] -and -not [string]::IsNullOrWhiteSpace([string]$App.InstallLocation)) {
        & $addCandidate ([string]$App.InstallLocation)
    }

    if ($App.Source -eq 'Store' -and $App.PSObject.Properties['PackageFamilyName'] -and -not [string]::IsNullOrWhiteSpace([string]$App.PackageFamilyName)) {
        $pkgRoot = if ($SearchRoots -and $SearchRoots.Count -gt 0) {
            Join-Path $SearchRoots[0] 'Packages'
        } else {
            Join-Path $env:LOCALAPPDATA 'Packages'
        }
        & $addCandidate (Join-Path $pkgRoot ([string]$App.PackageFamilyName))
    }

    if ($App.Source -eq 'Scoop') {
        $scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
        $scoopName = ($App.Id -replace '^scoop:', '')
        if (-not [string]::IsNullOrWhiteSpace($scoopName)) {
            & $addCandidate (Join-Path $scoopRoot "persist\$scoopName")
            & $addCandidate (Join-Path $scoopRoot "apps\$scoopName")
        }
    }

    $roots = @(if ($SearchRoots -and $SearchRoots.Count -gt 0) {
        $SearchRoots
    } else {
        @($env:APPDATA, $env:LOCALAPPDATA, $env:ProgramData) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    })

    # Build strict app-name folder candidates (ignore overly short names < 3 chars).
    $nameTokens = [System.Collections.Generic.List[string]]::new()
    $rawName = [string]$App.Name
    if ($rawName.Length -ge 3) { $nameTokens.Add($rawName) }
    $stripped = ($rawName -replace '\s+\([^)]*\)\s*$', '' -replace '\s+v?\d+(\.\d+)*\s*$', '').Trim()
    if ($stripped.Length -ge 3 -and $stripped -ne $rawName) { $nameTokens.Add($stripped) }

    $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($token in $nameTokens) {
            $safeToken = $token
            foreach ($ch in $invalidChars) { $safeToken = $safeToken.Replace([string]$ch, '') }
            $safeToken = $safeToken.Trim()
            if ($safeToken.Length -lt 3) { continue }
            & $addCandidate (Join-Path $root $safeToken)
        }
    }

    return $found.ToArray()
}

function Get-InstalledWin32App {
    $results = [System.Collections.Generic.List[pscustomobject]]::new()
    $hives = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'; Scope = 'User'; Tag = 'HKCU' }
        @{ Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'; Scope = 'Machine'; Tag = 'HKLM' }
        @{ Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'; Scope = 'Machine'; Tag = 'HKLM32' }
    )

    foreach ($hive in $hives) {
        $entries = @(Get-ItemProperty -Path $hive.Path -ErrorAction SilentlyContinue)
        foreach ($entry in $entries) {
            $name = if ($entry.PSObject.Properties['DisplayName']) { [string]$entry.DisplayName } else { '' }
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            if ($entry.PSObject.Properties['SystemComponent'] -and $entry.SystemComponent -eq 1) { continue }
            if ($entry.PSObject.Properties['ParentKeyName'] -and -not [string]::IsNullOrWhiteSpace([string]$entry.ParentKeyName)) { continue }
            if ($entry.PSObject.Properties['ReleaseType'] -and [string]$entry.ReleaseType -match 'Update|Hotfix') { continue }

            $uninstall = if ($entry.PSObject.Properties['UninstallString']) { [string]$entry.UninstallString } else { '' }
            $quiet = if ($entry.PSObject.Properties['QuietUninstallString']) { [string]$entry.QuietUninstallString } else { '' }
            if ([string]::IsNullOrWhiteSpace($uninstall) -and [string]::IsNullOrWhiteSpace($quiet)) { continue }

            if (Test-ProtectedInstalledApp -Name $name -Source 'Win32') { continue }

            $subKey = [string]$entry.PSChildName
            $results.Add([pscustomobject]@{
                Id                   = "win32:$($hive.Tag):$subKey"
                Name                 = $name.Trim()
                Version              = if ($entry.PSObject.Properties['DisplayVersion']) { [string]$entry.DisplayVersion } else { '' }
                Publisher            = if ($entry.PSObject.Properties['Publisher']) { [string]$entry.Publisher } else { '' }
                Source               = 'Win32'
                Scope                = $hive.Scope
                InstallLocation      = if ($entry.PSObject.Properties['InstallLocation']) { ([string]$entry.InstallLocation).Trim('"') } else { '' }
                UninstallString      = $uninstall
                QuietUninstallString = $quiet
                PackageFullName      = ''
                PackageFamilyName    = ''
            })
        }
    }

    return $results.ToArray()
}

function Get-InstalledScoopApp {
    $results = [System.Collections.Generic.List[pscustomobject]]::new()
    $scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
    $appsDir = Join-Path $scoopRoot 'apps'
    if (-not (Test-Path -LiteralPath $appsDir)) { return @() }

    foreach ($dir in @(Get-ChildItem -LiteralPath $appsDir -Directory -ErrorAction SilentlyContinue)) {
        $name = $dir.Name
        if (Test-ProtectedInstalledApp -Name $name -Source 'Scoop') { continue }

        $currentDir = Join-Path $dir.FullName 'current'
        $version = ''
        $manifestPath = Join-Path $currentDir 'manifest.json'
        if (Test-Path -LiteralPath $manifestPath) {
            try {
                $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
                if ($manifest.PSObject.Properties['version']) { $version = [string]$manifest.version }
            }
            catch { }
        }

        $results.Add([pscustomobject]@{
            Id                   = "scoop:$name"
            Name                 = $name
            Version              = $version
            Publisher            = 'Scoop'
            Source               = 'Scoop'
            Scope                = 'User'
            InstallLocation      = $dir.FullName
            UninstallString      = "scoop uninstall $name"
            QuietUninstallString = "scoop uninstall $name --purge"
            PackageFullName      = ''
            PackageFamilyName    = ''
        })
    }

    return $results.ToArray()
}

function Get-InstalledStoreApp {
    $results = [System.Collections.Generic.List[pscustomobject]]::new()
    try {
        $packages = @(Get-AppxPackage -ErrorAction Stop)
    }
    catch {
        return @()
    }

    foreach ($pkg in $packages) {
        if ($pkg.IsFramework -or $pkg.NonRemovable) { continue }
        $name = [string]$pkg.Name
        if (Test-ProtectedInstalledApp -Name $name -Source 'Store') { continue }

        $results.Add([pscustomobject]@{
            Id                   = "appx:$name"
            Name                 = $name
            Version              = [string]$pkg.Version
            Publisher            = [string]$pkg.Publisher
            Source               = 'Store'
            Scope                = 'User'
            InstallLocation      = [string]$pkg.InstallLocation
            UninstallString      = "Remove-AppxPackage $($pkg.PackageFullName)"
            QuietUninstallString = ''
            PackageFullName      = [string]$pkg.PackageFullName
            PackageFamilyName    = [string]$pkg.PackageFamilyName
        })
    }

    return $results.ToArray()
}

function Get-InstalledAppInventory {
    param(
        [ValidateSet('Win32', 'Scoop', 'Store')]
        [string[]] $Sources = @('Win32', 'Scoop', 'Store'),
        [string] $Query = ''
    )

    $all = [System.Collections.Generic.List[pscustomobject]]::new()
    if ($Sources -contains 'Win32') {
        foreach ($item in @(Get-InstalledWin32App)) { $all.Add($item) }
    }
    if ($Sources -contains 'Scoop') {
        foreach ($item in @(Get-InstalledScoopApp)) { $all.Add($item) }
    }
    if ($Sources -contains 'Store') {
        foreach ($item in @(Get-InstalledStoreApp)) { $all.Add($item) }
    }

    $trimmed = $Query.Trim()
    $filtered = if ($trimmed) {
        $all | Where-Object {
            ($_.Name -like "*$trimmed*") -or
            ($_.Publisher -like "*$trimmed*") -or
            ($_.Id -like "*$trimmed*") -or
            ($_.Source -like "*$trimmed*")
        }
    } else {
        $all
    }

    return @($filtered | Sort-Object -Property Name, Source, Id)
}
