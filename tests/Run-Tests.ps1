#Requires -Version 7.0
<#
    Run the windots Pester suite.

    Usage (from anywhere):
        pwsh -NoProfile -File .\tests\Run-Tests.ps1

    Exit code is 0 when no test failed, 1 otherwise.

    The runner owns the exit decision. Pester runs with -Run.Exit = $false, so a
    failing run cannot end the process with an implicit exit code.
    The bundled Pester version is loaded directly for reproducible fresh clones.
    Failures are counted from the pass-through result: failed tests, failed
    blocks and failed containers all count, and an invocation exception is a
    failure too.
#>

[CmdletBinding()]
param(
    [switch] $EmitTestResult
)

$ErrorActionPreference = 'Stop'

try {
    $pesterManifest = Join-Path (Split-Path $PSScriptRoot -Parent) 'config\PowerShell\Modules\Pester\6.2.0\Pester.psd1'
    Import-Module -Name $pesterManifest -ErrorAction Stop
    $configuration = New-PesterConfiguration
    $configuration.Run.Path = $PSScriptRoot
    $configuration.Run.PassThru = $true
    $configuration.Run.Exit = $false
    $configuration.Output.Verbosity = 'Detailed'
    $configuration.TestResult.Enabled = [bool] $EmitTestResult
    $result = Invoke-Pester -Configuration $configuration
    if ($null -eq $result) {
        throw 'Invoke-Pester returned no result object.'
    }

    $failedCount = [int] $result.FailedCount +
        [int] $result.FailedBlocksCount +
        [int] $result.FailedContainersCount
}
catch {
    Write-Host "Run-Tests: the Pester run could not complete: $($_.Exception.Message)"
    exit 1
}

if ($failedCount -gt 0) {
    Write-Host "Run-Tests: $failedCount failed test(s)/block(s)/container(s), exit 1"
    exit 1
}

Write-Host 'Run-Tests: no failures, exit 0'
exit 0
