#Requires -Version 7.0
<#
.SYNOPSIS
    Remove unnecessary bloat, AI popups, ads, shopping prompts, telemetry, and background overhead
    from Microsoft Edge and Google Chrome using official Windows HKCU browser policies.

.DESCRIPTION
    Writes per-user policies under:
      - HKCU:\SOFTWARE\Policies\Microsoft\Edge
      - HKCU:\SOFTWARE\Policies\Google\Chrome

    No administrator rights are required. Every change is 100% reversible with -Action Restore,
    which removes only the policy values managed by the selected switches.

.PARAMETER Action
    Apply (default): apply the selected Edge/Chrome debloat policies.
    Restore: remove the selected Edge/Chrome debloat policies to restore browser defaults.
    Status: read-only summary of currently active Windots browser debloat policies.

.PARAMETER DryRun
    Preview every registry policy addition or removal without modifying the registry.
#>

[CmdletBinding()]
param(
    [ValidateSet('Apply', 'Restore', 'Status')]
    [string] $Action = 'Apply',
    [switch] $AllEdge,
    [switch] $AllChrome,
    [switch] $EdgeAIAndSidebar,
    [switch] $EdgeShoppingAndRewards,
    [switch] $EdgeNewTabAndNews,
    [switch] $EdgeTelemetryAndTracking,
    [switch] $EdgeBackgroundAndBloat,
    [switch] $ChromeAI,
    [switch] $ChromeAdsAndPrivacySandbox,
    [switch] $ChromeTelemetryAndReporting,
    [switch] $ChromeBackgroundAndBloat,
    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')

$script:EdgePolicyPath   = 'HKCU:\SOFTWARE\Policies\Microsoft\Edge'
$script:ChromePolicyPath = 'HKCU:\SOFTWARE\Policies\Google\Chrome'

function Get-BrowserDebloatPolicyPlan {
    param(
        [switch] $EdgeAI,
        [switch] $EdgeShopping,
        [switch] $EdgeNewTab,
        [switch] $EdgeTelemetry,
        [switch] $EdgeBackground,
        [switch] $ChromeAIFlag,
        [switch] $ChromeAdsFlag,
        [switch] $ChromeTelemetryFlag,
        [switch] $ChromeBackgroundFlag
    )

    $entries = [System.Collections.Generic.List[pscustomobject]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $add = {
        param([string] $Browser, [string] $Group, [string] $Path, [string] $Name, [int] $Value, [string] $Label)
        $key = "$Path|$Name"
        if (-not $seen.Add($key)) { return }
        $entries.Add([pscustomobject]@{
            Browser = $Browser
            Group   = $Group
            Path    = $Path
            Name    = $Name
            Value   = $Value
            Label   = $Label
        })
    }

    if ($EdgeAI) {
        & $add 'Edge' 'AI & Sidebar' $script:EdgePolicyPath 'HubsSidebarEnabled' 0 'Disable Edge Sidebar & Copilot icon'
        & $add 'Edge' 'AI & Sidebar' $script:EdgePolicyPath 'CopilotCDPPageContext' 0 'Disable Copilot page context reading'
        & $add 'Edge' 'AI & Sidebar' $script:EdgePolicyPath 'EdgeEntraCopilotPageContext' 0 'Disable Entra Copilot page context'
        & $add 'Edge' 'AI & Sidebar' $script:EdgePolicyPath 'ComposeInlineEnabled' 0 'Disable Rewrite with Copilot inline popup'
        & $add 'Edge' 'AI & Sidebar' $script:EdgePolicyPath 'GenAILocalFoundationalModelSettings' 1 'Disable local GenAI model download'
        & $add 'Edge' 'AI & Sidebar' $script:EdgePolicyPath 'ShowRecommendationsEnabled' 0 'Disable Edge feature recommendations'
    }

    if ($EdgeShopping) {
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'EdgeShoppingAssistantEnabled' 0 'Disable Edge Shopping assistant & coupons'
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'ShowMicrosoftRewards' 0 'Disable Microsoft Rewards badge'
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'EdgeWalletCheckoutEnabled' 0 'Disable Edge Wallet checkout promos'
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'EdgeWalletEtreeEnabled' 0 'Disable Edge E-tree promotion'
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'CryptoWalletEnabled' 0 'Disable Edge Crypto Wallet'
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'EdgeCollectionsEnabled' 0 'Disable Edge Collections'
        & $add 'Edge' 'Shopping & Rewards' $script:EdgePolicyPath 'EdgeFollowEnabled' 0 'Disable Follow Creators'
    }

    if ($EdgeNewTab) {
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'NewTabPageContentEnabled' 0 'Hide MSN news feed on New Tab'
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'NewTabPageHideDefaultTopSites' 1 'Hide sponsored default top sites'
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'NewTabPageQuickLinksEnabled' 0 'Hide New Tab quick link clutter'
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'SpotlightExperiencesAndRecommendationsEnabled' 0 'Disable Spotlight recommendations'
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'HideFirstRunExperience' 1 'Skip first-run welcome wizard'
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'PromotionalTabsEnabled' 0 'Disable What''s New promotional tabs'
        & $add 'Edge' 'New Tab & Promos' $script:EdgePolicyPath 'ShowRecommendationsEnabled' 0 'Disable Edge feature recommendations'
    }

    if ($EdgeTelemetry) {
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'DiagnosticData' 0 'Disable Edge optional diagnostic data'
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'PersonalizationReportingEnabled' 0 'Disable personalized ad & search profiling'
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'MetricsReportingEnabled' 0 'Disable usage metrics reporting'
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'UserFeedbackAllowed' 0 'Disable feedback prompts'
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'AlternateErrorPagesEnabled' 0 'Disable Microsoft error-page web service'
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'UrlKeyedAnonymizedDataCollectionEnabled' 0 'Disable URL-keyed telemetry collection'
        & $add 'Edge' 'Telemetry & Tracking' $script:EdgePolicyPath 'ExperimentationAndConfigurationServiceControl' 0 'Disable remote A/B feature experiments'
    }

    if ($EdgeBackground) {
        & $add 'Edge' 'Background & Nags' $script:EdgePolicyPath 'StartupBoostEnabled' 0 'Disable Edge Startup Boost at login'
        & $add 'Edge' 'Background & Nags' $script:EdgePolicyPath 'BackgroundModeEnabled' 0 'Stop Edge running in background after close'
        & $add 'Edge' 'Background & Nags' $script:EdgePolicyPath 'EdgeAssetDeliveryServiceEnabled' 0 'Disable background theme/asset downloads'
        & $add 'Edge' 'Background & Nags' $script:EdgePolicyPath 'TabServicesEnabled' 0 'Disable background tab services'
        & $add 'Edge' 'Background & Nags' $script:EdgePolicyPath 'DefaultBrowserSettingEnabled' 0 'Disable default browser nag prompts'
        & $add 'Edge' 'Background & Nags' $script:EdgePolicyPath 'ShowAcrobatSubscriptionButton' 0 'Hide Adobe Acrobat upsell in PDF viewer'
    }

    if ($ChromeAIFlag) {
        & $add 'Chrome' 'AI & Gemini' $script:ChromePolicyPath 'GenAILocalFoundationalModelSettings' 1 'Disable local GenAI model download'
        & $add 'Chrome' 'AI & Gemini' $script:ChromePolicyPath 'TabOrganizerSettings' 2 'Disable AI Tab Organizer'
        & $add 'Chrome' 'AI & Gemini' $script:ChromePolicyPath 'CreateThemesSettings' 2 'Disable AI Theme Generator'
        & $add 'Chrome' 'AI & Gemini' $script:ChromePolicyPath 'HelpMeWriteSettings' 2 'Disable AI Help Me Write'
        & $add 'Chrome' 'AI & Gemini' $script:ChromePolicyPath 'HistorySearchSettings' 2 'Disable AI History Search'
        & $add 'Chrome' 'AI & Gemini' $script:ChromePolicyPath 'TabCompareSettings' 2 'Disable AI Product Compare'
    }

    if ($ChromeAdsFlag) {
        & $add 'Chrome' 'Ads & Privacy Sandbox' $script:ChromePolicyPath 'PrivacySandboxPromptEnabled' 0 'Disable Privacy Sandbox consent popup'
        & $add 'Chrome' 'Ads & Privacy Sandbox' $script:ChromePolicyPath 'PrivacySandboxAdTopicsEnabled' 0 'Disable Ad Topics tracking'
        & $add 'Chrome' 'Ads & Privacy Sandbox' $script:ChromePolicyPath 'PrivacySandboxSiteEnabledAdsEnabled' 0 'Disable site-suggested ads (Protected Audience)'
        & $add 'Chrome' 'Ads & Privacy Sandbox' $script:ChromePolicyPath 'PrivacySandboxAdMeasurementEnabled' 0 'Disable Ad Measurement API'
        & $add 'Chrome' 'Ads & Privacy Sandbox' $script:ChromePolicyPath 'ShoppingListEnabled' 0 'Disable Chrome shopping & price tracking'
    }

    if ($ChromeTelemetryFlag) {
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'MetricsReportingEnabled' 0 'Disable usage & crash metrics reporting'
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'UrlKeyedAnonymizedDataCollectionEnabled' 0 'Disable URL-keyed telemetry collection'
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'FeedbackSurveysEnabled' 0 'Disable Chrome feedback surveys'
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'UserFeedbackAllowed' 0 'Disable user feedback reporting'
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'PromotionalTabsEnabled' 0 'Disable What''s New promotional tabs'
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'PromotionsEnabled' 0 'Disable in-browser promotional banners'
        & $add 'Chrome' 'Telemetry & Promos' $script:ChromePolicyPath 'MediaRecommendationsEnabled' 0 'Disable media recommendations'
    }

    if ($ChromeBackgroundFlag) {
        & $add 'Chrome' 'Background & Nags' $script:ChromePolicyPath 'BackgroundModeEnabled' 0 'Stop Chrome running in background after close'
        & $add 'Chrome' 'Background & Nags' $script:ChromePolicyPath 'DefaultBrowserSettingEnabled' 0 'Disable default browser nag prompts'
        & $add 'Chrome' 'Background & Nags' $script:ChromePolicyPath 'ChromeCleanupEnabled' 0 'Disable legacy background cleanup scanner'
        & $add 'Chrome' 'Background & Nags' $script:ChromePolicyPath 'ChromeCleanupReportingEnabled' 0 'Disable cleanup telemetry reporting'
        & $add 'Chrome' 'Background & Nags' $script:ChromePolicyPath 'NetworkPredictionOptions' 2 'Disable aggressive page preloading/prefetching'
        & $add 'Chrome' 'Background & Nags' $script:ChromePolicyPath 'LensOverlaySettings' 1 'Disable Google Lens overlay bloat'
    }

    return $entries.ToArray()
}

function Show-BrowserDebloatStatus {
    Write-Step 'Inspecting Microsoft Edge & Google Chrome debloat policies (HKCU)'
    $all = @(Get-BrowserDebloatPolicyPlan -EdgeAI -EdgeShopping -EdgeNewTab -EdgeTelemetry -EdgeBackground `
            -ChromeAIFlag -ChromeAdsFlag -ChromeTelemetryFlag -ChromeBackgroundFlag)

    foreach ($browser in @('Edge', 'Chrome')) {
        $path = if ($browser -eq 'Edge') { $script:EdgePolicyPath } else { $script:ChromePolicyPath }
        $browserEntries = @($all | Where-Object { $_.Browser -eq $browser })
        $active = 0
        $key = if (Test-Path -LiteralPath $path) { Get-Item -LiteralPath $path -ErrorAction SilentlyContinue } else { $null }
        foreach ($entry in $browserEntries) {
            if ($key -and $null -ne $key.GetValue($entry.Name, $null)) {
                $active++
            }
        }
        Write-Info ("{0,-8}: {1} / {2} debloat policy(ies) active ({3})" -f $browser, $active, $browserEntries.Count, $path)
    }
    Write-Ok 'Browser policy status check complete'
}

function Set-BrowserPolicyEntry {
    param([Parameter(Mandatory)][pscustomobject] $Entry)

    if ($DryRun) {
        Write-Info "[dry-run] would set [$($Entry.Browser)] $($Entry.Path)\$($Entry.Name) = $($Entry.Value) ($($Entry.Label))"
        return
    }

    if (-not (Test-Path -LiteralPath $Entry.Path)) {
        New-Item -Path $Entry.Path -Force | Out-Null
    }
    Set-ItemProperty -LiteralPath $Entry.Path -Name $Entry.Name -Value $Entry.Value -Type DWord -ErrorAction Stop
    Write-Ok "[$($Entry.Browser)] $($Entry.Name) = $($Entry.Value) ($($Entry.Label))"
}

function Remove-BrowserPolicyEntry {
    param([Parameter(Mandatory)][pscustomobject] $Entry)

    if ($DryRun) {
        Write-Info "[dry-run] would remove [$($Entry.Browser)] $($Entry.Path)\$($Entry.Name) ($($Entry.Label))"
        return
    }

    if (-not (Test-Path -LiteralPath $Entry.Path)) { return }
    $key = Get-Item -LiteralPath $Entry.Path -ErrorAction SilentlyContinue
    if (-not $key -or $null -eq $key.GetValue($Entry.Name, $null)) { return }

    Remove-ItemProperty -LiteralPath $Entry.Path -Name $Entry.Name -Force -ErrorAction Stop
    Write-Ok "[$($Entry.Browser)] removed $($Entry.Name)"
}

function Remove-EmptyBrowserPolicyKey {
    param([Parameter(Mandatory)][string] $Path)

    if ($DryRun) { return }
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0) {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        }
    }
    catch { }
}

# --- main ------------------------------------------------------------------

if ($Action -eq 'Status') {
    Show-BrowserDebloatStatus
    exit 0
}

$useEdgeAI         = [bool]$EdgeAIAndSidebar -or [bool]$AllEdge
$useEdgeShopping   = [bool]$EdgeShoppingAndRewards -or [bool]$AllEdge
$useEdgeNewTab     = [bool]$EdgeNewTabAndNews -or [bool]$AllEdge
$useEdgeTelemetry  = [bool]$EdgeTelemetryAndTracking -or [bool]$AllEdge
$useEdgeBackground = [bool]$EdgeBackgroundAndBloat -or [bool]$AllEdge

$useChromeAI         = [bool]$ChromeAI -or [bool]$AllChrome
$useChromeAds        = [bool]$ChromeAdsAndPrivacySandbox -or [bool]$AllChrome
$useChromeTelemetry  = [bool]$ChromeTelemetryAndReporting -or [bool]$AllChrome
$useChromeBackground = [bool]$ChromeBackgroundAndBloat -or [bool]$AllChrome

$plan = @(Get-BrowserDebloatPolicyPlan `
        -EdgeAI:$useEdgeAI `
        -EdgeShopping:$useEdgeShopping `
        -EdgeNewTab:$useEdgeNewTab `
        -EdgeTelemetry:$useEdgeTelemetry `
        -EdgeBackground:$useEdgeBackground `
        -ChromeAIFlag:$useChromeAI `
        -ChromeAdsFlag:$useChromeAds `
        -ChromeTelemetryFlag:$useChromeTelemetry `
        -ChromeBackgroundFlag:$useChromeBackground)

if ($plan.Count -eq 0) {
    Write-Warn 'No Edge or Chrome debloat categories selected; nothing to apply.'
    exit 0
}

$modeLabel = if ($Action -eq 'Restore') { 'Restoring Microsoft Edge & Google Chrome default policies' } else { 'Applying Microsoft Edge & Google Chrome debloat policies' }
if ($DryRun) { Write-Step "[dry-run] $modeLabel" } else { Write-Step $modeLabel }

foreach ($entry in $plan) {
    if ($Action -eq 'Restore') {
        Remove-BrowserPolicyEntry -Entry $entry
    }
    else {
        Set-BrowserPolicyEntry -Entry $entry
    }
}

if ($Action -eq 'Restore') {
    Remove-EmptyBrowserPolicyKey -Path $script:EdgePolicyPath
    Remove-EmptyBrowserPolicyKey -Path $script:ChromePolicyPath
}

Write-Step 'Summary'
if ($DryRun) {
    Write-Ok "Dry-run completed ($($plan.Count) policy value(s) planned). Nothing was modified."
}
else {
    Write-Ok "$modeLabel completed ($($plan.Count) policy value(s) processed)."
    Write-Info 'Restart Edge/Chrome (or open edge://policy and chrome://policy -> Reload policies) to apply immediately.'
}
exit 0
