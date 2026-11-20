#Requires -Version 7.0
# Runtime tests load function ASTs only. Never run the installer entry point.
BeforeAll {
    $installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\install.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $installPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw "install.ps1 has parse errors: $parseErrors" }

    foreach ($name in @('Install-AppList', 'Install-OpenCodeCli', 'Install-OpenCodeDesktop', 'Install-WingetApp')) {
        $definition = @($ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                $node.Name -eq $name
        }, $false))
        if ($definition.Count -ne 1) { throw "Expected exactly one definition for $name." }
        . ([scriptblock]::Create($definition[0].Extent.Text))
    }

    # Dependency stubs let Pester mock helpers without loading production setup.
    function Install-ScoopApp { param($App) throw 'Unmocked Scoop install.' }
    function Test-ScoopInstalled { throw 'Unmocked Scoop availability lookup.' }
    function Test-ScoopAppInstalled { param($App) throw 'Unmocked Scoop lookup.' }
    function Get-RequiredBuckets { throw 'Unmocked bucket lookup.' }
    function Add-ScoopBucket { param($Bucket) throw 'Unmocked bucket install.' }
    function Test-PathExists { param($Path) throw 'Unmocked path lookup.' }
    function Write-Info { param($Message) throw 'Unmocked logging.' }
    function Write-Ok { param($Message) throw 'Unmocked logging.' }
    function Write-Fail { param($Message) throw 'Unmocked logging.' }
    function Write-Warn { param($Message) throw 'Unmocked logging.' }
    function Invoke-OpenCodeTestNpm { throw 'Unmocked npm stand-in.' }
    function Invoke-WingetTestExe { throw 'Unmocked winget stand-in.' }
}

Describe 'OpenCode installation helpers (isolated runtime)' {
    BeforeEach {
        $script:OriginalPath = $env:PATH
        $script:OriginalExitCode = $global:LASTEXITCODE
        $script:ScoopRoot = Join-Path $TestDrive 'scoop'
        $script:ScoopShims = Join-Path $script:ScoopRoot 'shims'
        $script:BootstrapFailed = $false
        $script:Apps = @()
        $script:NpmExitCode = 0
        $script:NpmArguments = @()
        $script:DesktopCalls = [System.Collections.Generic.List[string]]::new()
        $script:DownloadedInstaller = $null

        Mock Write-Info {}
        Mock Write-Ok {}
        Mock Write-Fail {}
        Mock Write-Warn {}
        Mock Install-ScoopApp { throw 'Unexpected Scoop install.' }
        Mock Test-ScoopInstalled { $false }
        Mock Test-ScoopAppInstalled { $true }
        Mock Get-RequiredBuckets { @() }
        Mock Add-ScoopBucket { throw 'Unexpected bucket install.' }
        Mock Test-PathExists { $true }
        Mock Get-Command {
            [pscustomobject]@{ Source = 'Invoke-OpenCodeTestNpm' }
        } -ParameterFilter { $Name -eq 'npm.cmd' }
        Mock Invoke-OpenCodeTestNpm {
            $script:NpmArguments = @($args)
            $global:LASTEXITCODE = $script:NpmExitCode
        }
        Mock Invoke-WebRequest {
            $script:DownloadedInstaller = $OutFile
            $script:DesktopCalls.Add('download')
        }
        Mock Get-AuthenticodeSignature {
            $script:DesktopCalls.Add('signature')
            [pscustomobject]@{ Status = 'Valid' }
        }
        Mock Unblock-File { $script:DesktopCalls.Add('unblock') }
        Mock Start-Process {
            $script:DesktopCalls.Add('start')
            [pscustomobject]@{ ExitCode = 0 }
        }
        Mock Remove-Item { $script:DesktopCalls.Add('cleanup') }
    }

    AfterEach {
        $env:PATH = $script:OriginalPath
        $global:LASTEXITCODE = $script:OriginalExitCode
    }

    Context 'App routing' {
        It 'routes OpenCode entries to dedicated helpers and ordinary apps to Scoop' {
            $script:Apps = @('opencode-cli', 'opencode-desktop', 'extras/vlc')
            Mock Install-OpenCodeCli {}
            Mock Install-OpenCodeDesktop {}
            Mock Install-ScoopApp {}

            Install-AppList

            Should -Invoke Install-OpenCodeCli -Exactly -Times 1
            Should -Invoke Install-OpenCodeDesktop -Exactly -Times 1
            Should -Invoke Install-ScoopApp -Exactly -Times 1 -ParameterFilter { $App -eq 'extras/vlc' }
            Should -Invoke Install-ScoopApp -Exactly -Times 0 -ParameterFilter { $App -like 'opencode*' }
            $script:BootstrapFailed | Should -BeFalse
        }

        It 'marks a helper failure and continues to the next selected app' {
            $script:Apps = @('opencode-cli', 'opencode-desktop')
            Mock Install-OpenCodeCli { throw 'simulated CLI failure' }
            Mock Install-OpenCodeDesktop {}

            Install-AppList

            $script:BootstrapFailed | Should -BeTrue
            Should -Invoke Install-OpenCodeDesktop -Exactly -Times 1
            Should -Invoke Write-Fail -Exactly -Times 1 -ParameterFilter { $Message -eq 'simulated CLI failure' }
            Should -Invoke Install-ScoopApp -Exactly -Times 0
        }

        It 'skips all Scoop bootstrap lookups for standalone-only selections' {
            $script:Apps = @('opencode-cli', 'opencode-desktop')
            Mock Install-OpenCodeCli {}
            Mock Install-OpenCodeDesktop {}

            Install-AppList

            Should -Invoke Install-OpenCodeCli -Exactly -Times 1
            Should -Invoke Install-OpenCodeDesktop -Exactly -Times 1
            Should -Invoke Test-ScoopAppInstalled -Exactly -Times 0
            Should -Invoke Get-RequiredBuckets -Exactly -Times 0
            Should -Invoke Add-ScoopBucket -Exactly -Times 0
            Should -Invoke Install-ScoopApp -Exactly -Times 0
        }
    }

    Context 'CLI npm installation' {
        It 'uses existing npm to install the exact official package globally without Scoop' {
            Install-OpenCodeCli

            $script:NpmArguments | Should -Be @('install', '--global', '@opencode/cli')
            Should -Invoke Get-Command -Exactly -Times 1 -ParameterFilter { $Name -eq 'npm.cmd' }
            Should -Invoke Invoke-OpenCodeTestNpm -Exactly -Times 1
            Should -Invoke Install-ScoopApp -Exactly -Times 0
            $env:PATH | Should -Be $script:OriginalPath
            Should -Invoke Write-Ok -Exactly -Times 1
        }

        It 'throws for a nonzero npm exit code and never reports success' {
            $script:NpmExitCode = 23

            { Install-OpenCodeCli } | Should -Throw '*npm exit 23*'

            $script:NpmArguments | Should -Be @('install', '--global', '@opencode/cli')
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'refuses a resolved npm command whose path is missing' {
            Mock Test-PathExists { $false }

            { Install-OpenCodeCli } | Should -Throw '*npm.cmd was not found*'

            Should -Invoke Invoke-OpenCodeTestNpm -Exactly -Times 0
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'fails clearly without Scoop when npm is missing, before attempting any Scoop install' {
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'npm.cmd' }

            { Install-OpenCodeCli } | Should -Throw '*requires Node.js/npm*'

            Should -Invoke Test-ScoopInstalled -Exactly -Times 1
            Should -Invoke Install-ScoopApp -Exactly -Times 0
            Should -Invoke Invoke-OpenCodeTestNpm -Exactly -Times 0
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'prepends the Scoop node directory to PATH before checking fallback npm without running it' {
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'npm.cmd' }
            Mock Test-ScoopInstalled { $true }
            Mock Install-ScoopApp {}
            Mock Test-PathExists { $false }

            { Install-OpenCodeCli } | Should -Throw '*npm.cmd was not found*'

            $env:PATH | Should -BeLike "$script:ScoopRoot\apps\nodejs\current;*"
            $env:PATH | Should -Match ([regex]::Escape($script:ScoopShims))
            Should -Invoke Install-ScoopApp -Exactly -Times 1 -ParameterFilter { $App -eq 'main/nodejs' }
            Should -Invoke Invoke-OpenCodeTestNpm -Exactly -Times 0
        }
    }

    Context 'Desktop download, verification, execution and cleanup' {
        It 'downloads the architecture-specific official installer, verifies it, waits and cleans up' {
            Install-OpenCodeDesktop

            $architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
            Should -Invoke Invoke-WebRequest -Exactly -Times 1 -ParameterFilter {
                $Uri -eq "https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-win-$architecture.exe" -and
                $OutFile -like (Join-Path $env:TEMP 'opencode-desktop-*.exe') -and $ErrorAction -eq 'Stop'
            }
            Should -Invoke Get-AuthenticodeSignature -Exactly -Times 1 -ParameterFilter { $LiteralPath -eq $script:DownloadedInstaller }
            Should -Invoke Unblock-File -Exactly -Times 1 -ParameterFilter { $LiteralPath -eq $script:DownloadedInstaller }
            Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
                $FilePath -eq $script:DownloadedInstaller -and $Wait -and $PassThru
            }
            Should -Invoke Remove-Item -Exactly -Times 1 -ParameterFilter {
                $LiteralPath -eq $script:DownloadedInstaller -and $Force
            }
            @($script:DesktopCalls) | Should -Be @('download', 'signature', 'unblock', 'start', 'cleanup')
            Should -Invoke Write-Ok -Exactly -Times 1
        }

        It 'throws on a nonzero installer exit code and still removes the installer' {
            Mock Start-Process { [pscustomobject]@{ ExitCode = 42 } }

            { Install-OpenCodeDesktop } | Should -Throw '*exit 42*'

            Should -Invoke Remove-Item -Exactly -Times 1 -ParameterFilter { $LiteralPath -eq $script:DownloadedInstaller }
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'cleans a partial download when downloading throws and does not execute it' {
            Mock Invoke-WebRequest {
                $script:DownloadedInstaller = $OutFile
                throw 'simulated download failure'
            }

            { Install-OpenCodeDesktop } | Should -Throw '*simulated download failure*'

            Should -Invoke Get-AuthenticodeSignature -Exactly -Times 0
            Should -Invoke Start-Process -Exactly -Times 0
            Should -Invoke Remove-Item -Exactly -Times 1 -ParameterFilter { $LiteralPath -eq $script:DownloadedInstaller }
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'cleans up when launching setup throws' {
            Mock Start-Process { throw 'simulated launch failure' }

            { Install-OpenCodeDesktop } | Should -Throw '*simulated launch failure*'

            Should -Invoke Remove-Item -Exactly -Times 1 -ParameterFilter { $LiteralPath -eq $script:DownloadedInstaller }
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'refuses a <Status> signature before unblocking or launching and still cleans up' -ForEach @(
            @{ Status = 'NotSigned' }
            @{ Status = 'HashMismatch' }
            @{ Status = 'NotTrusted' }
            @{ Status = 'UnknownError' }
        ) {
            Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = $Status } }

            { Install-OpenCodeDesktop } | Should -Throw '*signature is not valid*'

            Should -Invoke Unblock-File -Exactly -Times 0
            Should -Invoke Start-Process -Exactly -Times 0
            Should -Invoke Remove-Item -Exactly -Times 1 -ParameterFilter { $LiteralPath -eq $script:DownloadedInstaller }
            Should -Invoke Write-Ok -Exactly -Times 0
        }

        It 'does not attempt to remove an installer that does not exist' {
            Mock Test-PathExists { $false }
            Mock Invoke-WebRequest { throw 'no downloaded file' }

            { Install-OpenCodeDesktop } | Should -Throw '*no downloaded file*'

            Should -Invoke Remove-Item -Exactly -Times 0
            Should -Invoke Start-Process -Exactly -Times 0
        }
    }

    Context 'Winget installation' {
        BeforeEach {
            $script:WingetExitCode = 0
            $script:WingetArguments = @()
            Mock Get-Command {
                [pscustomobject]@{ Source = 'Invoke-WingetTestExe' }
            } -ParameterFilter { $Name -eq 'winget.exe' }
            Mock Invoke-WingetTestExe {
                $script:WingetArguments = @($args)
                $global:LASTEXITCODE = $script:WingetExitCode
            }
        }

        It 'routes winget specs to Install-WingetApp without touching Scoop' {
            $script:Apps = @('winget:Git.Git')

            Install-AppList

            $script:WingetArguments | Should -Contain '--id'
            $script:WingetArguments | Should -Contain 'Git.Git'
            Should -Invoke Install-ScoopApp -Exactly -Times 0
            Should -Invoke Test-ScoopAppInstalled -Exactly -Times 0
            $script:BootstrapFailed | Should -BeFalse
        }

        It 'treats exit code -1978335189 as already installed' {
            $script:WingetExitCode = -1978335189

            { Install-WingetApp -Spec 'winget:Git.Git' } | Should -Not -Throw
            Should -Invoke Write-Ok -Exactly -Times 1
        }

        It 'throws on invalid package id, missing winget.exe, or nonzero exit code' {
            { Install-WingetApp -Spec 'winget:bad id with spaces' } | Should -Throw '*Invalid winget package id*'

            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'winget.exe' }
            { Install-WingetApp -Spec 'winget:Git.Git' } | Should -Throw '*Winget is not available*'

            Mock Get-Command { [pscustomobject]@{ Source = 'Invoke-WingetTestExe' } } -ParameterFilter { $Name -eq 'winget.exe' }
            $script:WingetExitCode = 7
            { Install-WingetApp -Spec 'winget:Git.Git' } | Should -Throw '*failed (exit 7)*'
        }
    }
}
