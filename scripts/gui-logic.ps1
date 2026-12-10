# Pure logic helpers for windots-gui.ps1 (no UI framework, no side effects on load).

function Get-GuiPreset {
    return [ordered]@{
        Full       = [ordered]@{
            SkipScoop     = $false
            SkipApps      = $false
            SkipConfig    = $false
            SymlinkConfig = $false
            Description   = 'Full install: Scoop, apps and configuration.'
        }
        ConfigOnly = [ordered]@{
            SkipScoop     = $true
            SkipApps      = $true
            SkipConfig    = $false
            SymlinkConfig = $false
            Description   = 'Restore the PowerShell configuration only.'
        }
        AppsOnly   = [ordered]@{
            SkipScoop     = $false
            SkipApps      = $false
            SkipConfig    = $true
            SymlinkConfig = $true
            Description   = 'Install apps only, leave the configuration alone.'
        }
        Nothing    = [ordered]@{
            SkipScoop     = $true
            SkipApps      = $true
            SkipConfig    = $true
            SymlinkConfig = $true
            Description   = 'Skip everything; handy to preview or verify the script.'
        }
    }
}

function New-GuiArgumentList {
    param(
        [string] $Preset = 'Full',
        [switch] $SkipScoop,
        [switch] $SkipApps,
        [switch] $SkipConfig,
        [switch] $SymlinkConfig,
        [string[]] $Apps
    )

    $arguments = [System.Collections.Generic.List[string]]::new()

    if ($Preset -eq 'Custom') {
        $flags = @{
            SkipScoop     = [bool] $SkipScoop
            SkipApps      = [bool] $SkipApps
            SkipConfig    = [bool] $SkipConfig
            SymlinkConfig = [bool] $SymlinkConfig
        }
    }
    else {
        $presets = Get-GuiPreset
        if (-not $presets.Contains($Preset)) {
            throw "Unknown preset '$Preset'. Use Full, ConfigOnly, AppsOnly, Nothing or Custom."
        }
        $flags = $presets[$Preset]
    }

    foreach ($name in @('SkipScoop', 'SkipApps', 'SkipConfig', 'SymlinkConfig')) {
        if ($flags[$name]) { $arguments.Add("-$name") }
    }

    $appsValue = @($Apps | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($appsValue.Count -gt 0) {
        $arguments.Add('-Apps')
        $arguments.Add(($appsValue -join ','))
    }

    return $arguments.ToArray()
}

function Format-GuiArgument {
    param([string] $Value)

    if ([string]::IsNullOrEmpty($Value)) { return '""' }
    if ($Value -notmatch '[\s",]' -and -not $Value.StartsWith('-')) { return $Value }

    $builder = [System.Text.StringBuilder]::new()
    [void] $builder.Append('"')

    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') {
            $backslashes++
            continue
        }

        if ($character -eq '"') {
            [void] $builder.Append('\' * ($backslashes * 2 + 1))
            [void] $builder.Append('"')
            $backslashes = 0
            continue
        }

        if ($backslashes -gt 0) {
            [void] $builder.Append('\' * $backslashes)
            $backslashes = 0
        }
        [void] $builder.Append($character)
    }

    if ($backslashes -gt 0) {
        [void] $builder.Append('\' * ($backslashes * 2))
    }

    [void] $builder.Append('"')
    return $builder.ToString()
}

function Join-GuiArgumentLine {
    param([string[]] $Arguments)

    $switchNames = @('-SkipScoop', '-SkipApps', '-SkipConfig', '-SymlinkConfig', '-Apps')
    $valueSwitch = '-Apps'

    $parts = [System.Collections.Generic.List[string]]::new()
    $pendingValueSwitch = $null
    foreach ($argument in @($Arguments)) {
        if ([string]::IsNullOrWhiteSpace($argument)) { continue }

        if ($null -ne $pendingValueSwitch) {
            $formatted = Format-GuiArgument -Value $argument
            if ($switchNames -contains $argument) {
                # Colon form prevents pwsh -File from re-parsing a switch-shaped value as a switch.
                $parts.Add($pendingValueSwitch + ':' + $formatted)
            }
            else {
                $parts.Add($pendingValueSwitch)
                $parts.Add($formatted)
            }
            $pendingValueSwitch = $null
            continue
        }

        if ($switchNames -contains $argument) {
            if ($argument -eq $valueSwitch) { $pendingValueSwitch = $argument }
            else { $parts.Add($argument) }
            continue
        }

        $parts.Add((Format-GuiArgument -Value $argument))
    }
    if ($null -ne $pendingValueSwitch) { $parts.Add($pendingValueSwitch) }
    return ($parts -join ' ')
}

function New-GuiCommandLine {
    param(
        [string] $Preset = 'Full',
        [string[]] $Apps,
        [string] $ScriptPath
    )

    if ([string]::IsNullOrWhiteSpace($ScriptPath)) {
        $ScriptPath = Join-Path $PSScriptRoot 'install.ps1'
    }

    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($fixed in @('pwsh', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File')) {
        $parts.Add($fixed)
    }

    $quotedPath = ($ScriptPath -replace '\\+$', '$0$0').Replace('"', '\"')
    $parts.Add('"' + $quotedPath + '"')

    $argumentText = Join-GuiArgumentLine -Arguments (New-GuiArgumentList -Preset $Preset -Apps $Apps)
    if ($argumentText) {
        $parts.Add($argumentText)
    }

    return ($parts -join ' ')
}

function Get-GuiLogLevel {
    param([string] $Line)

    if ([string]::IsNullOrWhiteSpace($Line)) { return 'info' }

    $trimmed = $Line.Trim()
    if ($trimmed -match '^==>') { return 'step' }
    if ($trimmed -match '^\[\s*step\s*\]') { return 'step' }
    if ($trimmed -match '^\[\s*ok\s*\]') { return 'ok' }
    if ($trimmed -match '^\[\s*warn\s*\]') { return 'warn' }
    if ($trimmed -match '^\[\s*fail\s*\]' -or $trimmed -match '^\[\s*!\s*\]') { return 'fail' }
    return 'info'
}

function Get-GuiResultText {
    param(
        [int] $ExitCode,
        [switch] $Aborted
    )

    if ($Aborted) { return 'Cancelled' }
    if ($ExitCode -eq 0) { return 'Completed (exit 0)' }
    return "Failed (exit $ExitCode)"
}

# Loaded from config\apps.json so GUI and scripts\install.ps1 share one catalog.
function Get-GuiInstallAppCatalog {
    $manifestPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'config\apps.json'
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        throw "App catalog manifest not found at '$manifestPath'."
    }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $entries = [System.Collections.Generic.List[pscustomobject]]::new()
    foreach ($app in @($manifest.apps)) {
        $entries.Add([pscustomobject]@{
            Spec      = [string]$app.spec
            Label     = [string]$app.label
            Category  = if ($app.PSObject.Properties['category']) { [string]$app.category } else { 'Other' }
            IsDefault = [bool]$app.default
        })
    }
    return $entries.ToArray()
}

function Get-GuiAppProfile {
    $manifestPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'config\apps.json'
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        throw "App catalog manifest not found at '$manifestPath'."
    }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $profiles = [ordered]@{}
    if ($manifest.PSObject.Properties['profiles'] -and $null -ne $manifest.profiles) {
        foreach ($prop in $manifest.profiles.PSObject.Properties) {
            $profiles[$prop.Name] = [ordered]@{
                Description = [string]$prop.Value.description
                Apps        = @($prop.Value.apps | ForEach-Object { [string]$_ })
            }
        }
    }
    return $profiles
}

function Export-GuiAppProfile {
    param(
        [Parameter(Mandatory)][string] $Path,
        [AllowEmptyCollection()][string[]] $Apps,
        [string] $AdditionalApps = '',
        [string] $Preset = 'Custom'
    )

    $payload = [ordered]@{
        schemaVersion  = 1
        preset         = $Preset
        apps           = @($Apps | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        additionalApps = $AdditionalApps.Trim()
    }
    $json = $payload | ConvertTo-Json -Depth 4
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $json + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
    return $Path
}

function Import-GuiAppProfile {
    param([Parameter(Mandatory)][string] $Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Profile file not found at '$Path'."
    }
    $raw = Get-Content -LiteralPath $Path -Raw
    $data = $raw | ConvertFrom-Json
    if ($null -eq $data -or -not $data.PSObject.Properties['apps']) {
        throw "Invalid profile file '$Path': missing 'apps' array."
    }
    return [pscustomobject]@{
        Preset         = if ($data.PSObject.Properties['preset'] -and -not [string]::IsNullOrWhiteSpace([string]$data.preset)) { [string]$data.preset } else { 'Custom' }
        Apps           = @($data.apps | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        AdditionalApps = if ($data.PSObject.Properties['additionalApps']) { [string]$data.additionalApps } else { '' }
    }
}

function New-GuiBackupPlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [string] $Destination,
        [switch] $Mirror,
        [switch] $IncludeNeovim,
        [switch] $IncludeWindowsTerminal,
        [switch] $IncludeVSCode,
        [switch] $IncludeGit,
        [switch] $DryRun
    )

    $arguments = [System.Collections.Generic.List[string]]::new()
    if ($DryRun) { $arguments.Add('-DryRun') }
    if (-not [string]::IsNullOrWhiteSpace($Destination)) {
        $arguments.Add('-Destination')
        $arguments.Add((Format-GuiArgument -Value $Destination.Trim()))
    }
    if ($Mirror) { $arguments.Add('-Mirror') }
    if ($IncludeNeovim) { $arguments.Add('-IncludeNeovim') }
    if ($IncludeWindowsTerminal) { $arguments.Add('-IncludeWindowsTerminal') }
    if ($IncludeVSCode) { $arguments.Add('-IncludeVSCode') }
    if ($IncludeGit) { $arguments.Add('-IncludeGit') }

    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind                   = 'Backup'
        ScriptPath             = $ScriptPath
        Destination            = $Destination
        DryRun                 = [bool]$DryRun
        Mirror                 = [bool]$Mirror
        IncludeNeovim          = [bool]$IncludeNeovim
        IncludeWindowsTerminal = [bool]$IncludeWindowsTerminal
        IncludeVSCode          = [bool]$IncludeVSCode
        IncludeGit             = [bool]$IncludeGit
        Arguments              = $argumentText
        CommandLine            = $commandLine
        SkipScoop              = $true
    }
}

function New-GuiDoctorPlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [switch] $UpdateScoop,
        [switch] $CleanupScoop,
        [switch] $UpdateWinget,
        [switch] $ReinstallEdge
    )

    $arguments = [System.Collections.Generic.List[string]]::new()
    if ($UpdateScoop) { $arguments.Add('-UpdateScoop') }
    if ($CleanupScoop) { $arguments.Add('-CleanupScoop') }
    if ($UpdateWinget) { $arguments.Add('-UpdateWinget') }
    if ($ReinstallEdge) { $arguments.Add('-ReinstallEdge') }

    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind          = 'Doctor'
        ScriptPath    = $ScriptPath
        UpdateScoop   = [bool]$UpdateScoop
        CleanupScoop  = [bool]$CleanupScoop
        UpdateWinget  = [bool]$UpdateWinget
        ReinstallEdge = [bool]$ReinstallEdge
        Arguments     = $argumentText
        CommandLine   = $commandLine
        SkipScoop     = $true
    }
}

function New-GuiDebloatPlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [Parameter(Mandatory)][hashtable] $Options,
        [bool] $DryRun = $true,
        [AllowEmptyCollection()][string[]] $SelectedApps
    )

    $optionKeys = @(
        'All', 'IncludeXbox', 'IncludePhoneLink', 'RemoveOneDrive',
        'DisableCopilot', 'DisableWidgets', 'DisableBingSearch', 'CreateRestorePoint'
    )
    foreach ($key in $Options.Keys) {
        if ($key -notin $optionKeys) {
            throw "Unknown debloat option '$key'."
        }
    }

    $arguments = [System.Collections.Generic.List[string]]::new()
    if ($DryRun) { $arguments.Add('-DryRun') }
    foreach ($key in $optionKeys) {
        if ($Options.ContainsKey($key) -and [bool]$Options[$key]) {
            $arguments.Add("-$key")
        }
    }
    if ($PSBoundParameters.ContainsKey('SelectedApps')) {
        if ($SelectedApps.Count -eq 0) {
            $arguments.Add('-SkipDefaultApps')
        } else {
            $knownKeys = @(Get-DebloatAppCatalog | ForEach-Object { $_.Key })
            foreach ($key in $SelectedApps) {
                if ($key -notin $knownKeys) { throw "Unknown debloat app '$key'." }
            }
            $arguments.Add('-SelectedApps')
            $arguments.Add((Format-GuiArgument -Value (($SelectedApps | Select-Object -Unique) -join ',')))
        }
    }
    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind        = 'Debloat'
        ScriptPath  = $ScriptPath
        DryRun      = $DryRun
        Arguments   = $argumentText
        CommandLine = $commandLine
        SkipScoop   = $true
    }
}

function New-GuiUninstallPlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [AllowEmptyCollection()][string[]] $Apps,
        [switch] $CleanLeftovers,
        [switch] $CreateRestorePoint,
        [bool] $DryRun = $true
    )

    $appIds = @($Apps | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    $arguments = [System.Collections.Generic.List[string]]::new()
    if ($DryRun) { $arguments.Add('-DryRun') }
    if ($appIds.Count -gt 0) {
        $arguments.Add('-Apps')
        $arguments.Add((Format-GuiArgument -Value ($appIds -join ',')))
    }
    if ($CleanLeftovers) { $arguments.Add('-CleanLeftovers') }
    if ($CreateRestorePoint) { $arguments.Add('-CreateRestorePoint') }

    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind               = 'Uninstall'
        ScriptPath         = $ScriptPath
        Apps               = $appIds
        CleanLeftovers     = [bool]$CleanLeftovers
        CreateRestorePoint = [bool]$CreateRestorePoint
        DryRun             = [bool]$DryRun
        Arguments          = $argumentText
        CommandLine        = $commandLine
        SkipScoop          = $true
    }
}

function New-GuiTweakPlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [ValidateSet('Apply', 'Restore', 'DisableAnimations', 'RestoreAnimations', 'Status')]
        [string] $Action = 'Apply',
        [switch] $DisableAnimations,
        [switch] $DisableTransparency,
        [switch] $DisableRecentFiles,
        [switch] $DisableTelemetryAds,
        [switch] $ClassicContextMenu,
        [switch] $DevExplorer,
        [switch] $RestartExplorer,
        [switch] $DryRun
    )

    $arguments = [System.Collections.Generic.List[string]]::new()
    $arguments.Add('-Action')
    $arguments.Add($Action)
    if ($DisableAnimations) { $arguments.Add('-DisableAnimations') }
    if ($DisableTransparency) { $arguments.Add('-DisableTransparency') }
    if ($DisableRecentFiles) { $arguments.Add('-DisableRecentFiles') }
    if ($DisableTelemetryAds) { $arguments.Add('-DisableTelemetryAds') }
    if ($ClassicContextMenu) { $arguments.Add('-ClassicContextMenu') }
    if ($DevExplorer) { $arguments.Add('-DevExplorer') }
    if ($RestartExplorer) { $arguments.Add('-RestartExplorer') }
    if ($DryRun) { $arguments.Add('-DryRun') }

    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind                = 'Tweaks'
        ScriptPath          = $ScriptPath
        Action              = $Action
        DisableAnimations   = [bool]$DisableAnimations
        DisableTransparency = [bool]$DisableTransparency
        DisableRecentFiles  = [bool]$DisableRecentFiles
        DisableTelemetryAds = [bool]$DisableTelemetryAds
        ClassicContextMenu  = [bool]$ClassicContextMenu
        DevExplorer         = [bool]$DevExplorer
        RestartExplorer     = [bool]$RestartExplorer
        DryRun              = [bool]$DryRun
        Arguments           = $argumentText
        CommandLine         = $commandLine
        SkipScoop           = $true
    }
}

function Get-GuiBrowserDnsCatalog {
    return @(
        [pscustomobject]@{ Key = 'Cloudflare'; Label = 'Cloudflare (1.1.1.1)'; Mode = 'secure'; Template = 'https://cloudflare-dns.com/dns-query' }
        [pscustomobject]@{ Key = 'CloudflareSecurity'; Label = 'Cloudflare Security (1.1.1.2 - malware)'; Mode = 'secure'; Template = 'https://security.cloudflare-dns.com/dns-query' }
        [pscustomobject]@{ Key = 'CloudflareFamily'; Label = 'Cloudflare Family (1.1.1.3 - family)'; Mode = 'secure'; Template = 'https://family.cloudflare-dns.com/dns-query' }
        [pscustomobject]@{ Key = 'Google'; Label = 'Google Public DNS (8.8.8.8)'; Mode = 'secure'; Template = 'https://dns.google/dns-query' }
        [pscustomobject]@{ Key = 'Quad9'; Label = 'Quad9 (9.9.9.9 - security)'; Mode = 'secure'; Template = 'https://dns.quad9.net/dns-query' }
        [pscustomobject]@{ Key = 'AdGuard'; Label = 'AdGuard DNS (Ad-blocking)'; Mode = 'secure'; Template = 'https://dns.adguard-dns.com/dns-query' }
        [pscustomobject]@{ Key = 'AdGuardFamily'; Label = 'AdGuard Family (Ads & family)'; Mode = 'secure'; Template = 'https://family.adguard-dns.com/dns-query' }
        [pscustomobject]@{ Key = 'NextDNS'; Label = 'NextDNS (Public)'; Mode = 'secure'; Template = 'https://chromium.dns.nextdns.io' }
        [pscustomobject]@{ Key = 'OpenDNS'; Label = 'OpenDNS (Cisco)'; Mode = 'secure'; Template = 'https://doh.opendns.com/dns-query' }
        [pscustomobject]@{ Key = 'Automatic'; Label = 'Automatic (OS / ISP DoH)'; Mode = 'automatic'; Template = '' }
        [pscustomobject]@{ Key = 'Off'; Label = 'Disable Secure DNS (Off)'; Mode = 'off'; Template = '' }
        [pscustomobject]@{ Key = 'Custom'; Label = 'Custom DoH URL (e.g. NextDNS)...'; Mode = 'secure'; Template = '' }
    )
}

function Test-GuiDnsTemplateUrl {
    param([string] $Url)

    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    $trimmed = $Url.Trim()
    if ($trimmed -match '[\r\n"`<>]') { return $false }

    $tokens = @($trimmed -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($tokens.Count -eq 0) { return $false }

    foreach ($token in $tokens) {
        if (-not $token.StartsWith('https://', [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        $probe = $token -replace '\{\?dns\}$', ''
        if ($probe -match '[\{\}]') { return $false }
        $uri = $null
        if (-not [System.Uri]::TryCreate($probe, [System.UriKind]::Absolute, [ref]$uri)) {
            return $false
        }
        if ($uri.Scheme -ne 'https' -or [string]::IsNullOrWhiteSpace($uri.Host)) {
            return $false
        }
    }
    return $true
}

function New-GuiBrowserDebloatPlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [ValidateSet('Apply', 'Restore', 'Status')]
        [string] $Action = 'Apply',
        [switch] $EdgeAIAndSidebar,
        [switch] $EdgeShoppingAndRewards,
        [switch] $EdgeNewTabAndNews,
        [switch] $EdgeTelemetryAndTracking,
        [switch] $EdgeBackgroundAndBloat,
        [switch] $ChromeAI,
        [switch] $ChromeAdsAndPrivacySandbox,
        [switch] $ChromeTelemetryAndReporting,
        [switch] $ChromeBackgroundAndBloat,
        [switch] $EdgeDns,
        [switch] $ChromeDns,
        [ValidateSet('Cloudflare', 'CloudflareSecurity', 'CloudflareFamily', 'Google', 'Quad9', 'AdGuard', 'AdGuardFamily', 'NextDNS', 'OpenDNS', 'Automatic', 'Off', 'Custom')]
        [string] $DnsProvider = 'Cloudflare',
        [string] $DnsCustomUrl = '',
        [switch] $DryRun
    )

    $arguments = [System.Collections.Generic.List[string]]::new()
    $arguments.Add('-Action')
    $arguments.Add($Action)
    if ($EdgeAIAndSidebar) { $arguments.Add('-EdgeAIAndSidebar') }
    if ($EdgeShoppingAndRewards) { $arguments.Add('-EdgeShoppingAndRewards') }
    if ($EdgeNewTabAndNews) { $arguments.Add('-EdgeNewTabAndNews') }
    if ($EdgeTelemetryAndTracking) { $arguments.Add('-EdgeTelemetryAndTracking') }
    if ($EdgeBackgroundAndBloat) { $arguments.Add('-EdgeBackgroundAndBloat') }
    if ($ChromeAI) { $arguments.Add('-ChromeAI') }
    if ($ChromeAdsAndPrivacySandbox) { $arguments.Add('-ChromeAdsAndPrivacySandbox') }
    if ($ChromeTelemetryAndReporting) { $arguments.Add('-ChromeTelemetryAndReporting') }
    if ($ChromeBackgroundAndBloat) { $arguments.Add('-ChromeBackgroundAndBloat') }
    if ($EdgeDns) { $arguments.Add('-EdgeDns') }
    if ($ChromeDns) { $arguments.Add('-ChromeDns') }

    $trimmedCustomUrl = if ($null -ne $DnsCustomUrl) { ($DnsCustomUrl.Trim() -replace '\s+', ' ') } else { '' }
    if (($EdgeDns -or $ChromeDns) -and $Action -eq 'Apply') {
        $arguments.Add('-DnsProvider')
        $arguments.Add($DnsProvider)
        if ($DnsProvider -eq 'Custom' -and -not [string]::IsNullOrWhiteSpace($trimmedCustomUrl)) {
            $arguments.Add('-DnsCustomUrl')
            $arguments.Add((Format-GuiArgument -Value $trimmedCustomUrl))
        }
    }
    if ($DryRun) { $arguments.Add('-DryRun') }

    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind                        = 'BrowserDebloat'
        ScriptPath                  = $ScriptPath
        Action                      = $Action
        EdgeAIAndSidebar            = [bool]$EdgeAIAndSidebar
        EdgeShoppingAndRewards      = [bool]$EdgeShoppingAndRewards
        EdgeNewTabAndNews           = [bool]$EdgeNewTabAndNews
        EdgeTelemetryAndTracking    = [bool]$EdgeTelemetryAndTracking
        EdgeBackgroundAndBloat      = [bool]$EdgeBackgroundAndBloat
        ChromeAI                    = [bool]$ChromeAI
        ChromeAdsAndPrivacySandbox  = [bool]$ChromeAdsAndPrivacySandbox
        ChromeTelemetryAndReporting = [bool]$ChromeTelemetryAndReporting
        ChromeBackgroundAndBloat    = [bool]$ChromeBackgroundAndBloat
        EdgeDns                     = [bool]$EdgeDns
        ChromeDns                   = [bool]$ChromeDns
        DnsProvider                 = $DnsProvider
        DnsCustomUrl                = $trimmedCustomUrl
        DryRun                      = [bool]$DryRun
        Arguments                   = $argumentText
        CommandLine                 = $commandLine
        SkipScoop                   = $true
    }
}

function New-GuiRemoveEdgePlan {
    param(
        [Parameter(Mandatory)][string] $ScriptPath,
        [switch] $IncludeWebView2,
        [switch] $KeepUserData,
        [switch] $SkipBlockReinstall,
        [switch] $WhatIf
    )

    $arguments = [System.Collections.Generic.List[string]]::new()
    if ($IncludeWebView2) { $arguments.Add('-IncludeWebView2') }
    if ($KeepUserData) { $arguments.Add('-KeepUserData') }
    if ($SkipBlockReinstall) { $arguments.Add('-SkipBlockReinstall') }
    if ($WhatIf) { $arguments.Add('-WhatIf') }

    $argumentText = $arguments -join ' '
    $commandLine = 'pwsh -NoProfile -ExecutionPolicy Bypass -File ' + (Format-GuiArgument -Value $ScriptPath)
    if ($argumentText) { $commandLine += ' ' + $argumentText }

    return @{
        Kind               = 'RemoveEdge'
        ScriptPath         = $ScriptPath
        IncludeWebView2    = [bool]$IncludeWebView2
        KeepUserData       = [bool]$KeepUserData
        SkipBlockReinstall = [bool]$SkipBlockReinstall
        WhatIf             = [bool]$WhatIf
        Arguments          = $argumentText
        CommandLine        = $commandLine
        SkipScoop          = $true
    }
}
