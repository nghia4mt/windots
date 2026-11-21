# Shared default-app catalog and selection validation. No runtime actions on load.

function Get-DebloatAppCatalog {
    # Package identities are stable keys shared by the CLI and GUI.
    # Keep the original order, then append the explicitly requested packages.
    $entries = @(
        ,@('Microsoft.BingNews', 'Bing News')
        ,@('Microsoft.BingWeather', 'Bing Weather')
        ,@('Microsoft.BingFinance', 'Bing Finance')
        ,@('Microsoft.BingSports', 'Bing Sports')
        ,@('Microsoft.BingTravel', 'Bing Travel')
        ,@('Microsoft.GetHelp', 'Get Help')
        ,@('Microsoft.Getstarted', 'Tips')
        ,@('Microsoft.MicrosoftOfficeHub', 'Office Hub')
        ,@('Microsoft.MicrosoftSolitaireCollection', 'Solitaire Collection')
        ,@('Microsoft.Microsoft3DViewer', '3D Viewer')
        ,@('Microsoft.MixedReality.Portal', 'Mixed Reality Portal')
        ,@('Microsoft.ZuneMusic', 'Media Player (legacy)')
        ,@('Microsoft.ZuneVideo', 'Movies & TV')
        ,@('Microsoft.WindowsFeedbackHub', 'Feedback Hub')
        ,@('Microsoft.WindowsMaps', 'Maps')
        ,@('Microsoft.People', 'People')
        ,@('Microsoft.SkypeApp', 'Skype')
        ,@('Microsoft.Teams', 'Teams (legacy package)')
        ,@('MSTeams', 'Teams (consumer)')
        ,@('Clipchamp.Clipchamp', 'Clipchamp')
        ,@('Microsoft.PowerAutomateDesktop', 'Power Automate Desktop')
        ,@('Microsoft.Todos', 'Microsoft To Do')
        ,@('Microsoft.Copilot', 'Copilot app')
        ,@('Microsoft.OutlookForWindows', 'Outlook for Windows')
        ,@('Microsoft.WindowsCommunicationsApps', 'Mail & Calendar')
        ,@('Microsoft.549981C3F5F10', 'Cortana')
        ,@('Microsoft.Windows.DevHome', 'Dev Home')
        ,@('Microsoft.MicrosoftJournal', 'Microsoft Journal')
        ,@('Microsoft.Print3D', 'Print 3D')
        ,@('Microsoft.OneConnect', 'Mobile Plans (OneConnect)')
        ,@('Microsoft.NetworkSpeedTest', 'Network Speed Test')
        ,@('SpotifyAB.SpotifyMusic', 'Spotify')
        ,@('Disney.37853FC22B2CE', 'Disney+')
        ,@('BytedancePte.Ltd.TikTok', 'TikTok')
        ,@('5319275A.WhatsAppDesktop', 'WhatsApp')
        ,@('AdobeSystemsIncorporated.AdobeCreativeCloudExpress', 'Adobe Express')
        ,@('7EE7776C.LinkedInforWindows', 'LinkedIn')
        ,@('Microsoft.GamingApp', 'Xbox / Gaming')
        ,@('Microsoft.XboxApp', 'Xbox App')
        ,@('Microsoft.XboxGamingOverlay', 'Xbox Game Bar')
        ,@('Microsoft.XboxGameOverlay', 'Xbox Game Overlay')
        ,@('Microsoft.XboxSpeechToTextOverlay', 'Xbox Speech to Text')
    )
    foreach ($entry in $entries) {
        [pscustomobject]@{ Key = $entry[0]; Label = $entry[1]; Pattern = $entry[0] }
    }
}

function Resolve-DebloatAppSelection {
    param(
        [AllowNull()][AllowEmptyCollection()][AllowEmptyString()][string[]] $SelectedApps,
        [switch] $SkipDefaultApps
    )

    $hasSelection = $PSBoundParameters.ContainsKey('SelectedApps')
    if ($hasSelection -and $SkipDefaultApps) {
        throw 'SelectedApps and SkipDefaultApps cannot be combined. Select apps or skip the default app list.'
    }
    if ($SkipDefaultApps) { return }

    $catalog = @(Get-DebloatAppCatalog)
    if (-not $hasSelection) {
        foreach ($entry in $catalog) { $entry.Pattern }
        return
    }
    if ($null -eq $SelectedApps -or $SelectedApps.Count -eq 0) {
        throw 'SelectedApps cannot be empty. Use SkipDefaultApps to select no default apps.'
    }

    $byKey = @{}
    foreach ($entry in $catalog) { $byKey[$entry.Key] = $entry.Pattern }
    $patterns = [System.Collections.Generic.List[string]]::new()
    foreach ($value in $SelectedApps) {
        # -File receives a comma-delimited CLI value as one string. Also support
        # normal PowerShell string[] callers without changing their semantics.
        foreach ($part in ($value -split ',')) {
            $key = $part.Trim()
            if ([string]::IsNullOrWhiteSpace($key)) {
                throw 'SelectedApps contains an empty key. Use SkipDefaultApps to select no default apps.'
            }
            if (-not $byKey.ContainsKey($key)) {
                throw "Unknown SelectedApps key '$key'. Use keys from Get-DebloatAppCatalog."
            }
            $pattern = [string]$byKey[$key]
            if (-not $patterns.Contains($pattern)) { $patterns.Add($pattern) }
        }
    }
    # Emit only after validating every key: invalid input never yields a partial plan.
    return $patterns.ToArray()
}
