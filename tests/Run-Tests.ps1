#Requires -Version 5.1
<#
    Run the windots Pester suite.

    Usage (from anywhere):
        pwsh -NoProfile -File .\tests\Run-Tests.ps1

    Exit code is 0 when no test failed, 1 otherwise.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$result = Invoke-Pester -Path $PSScriptRoot -Output Detailed -CI -PassThru

if ($result.FailedCount -gt 0) { exit 1 }
exit 0
