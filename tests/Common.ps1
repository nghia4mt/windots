#Requires -Version 5.1
<#
    Shared setup for the windots Pester suite.

    Dot-source it once per test file, from BeforeAll:
        . (Join-Path $PSScriptRoot 'Common.ps1')

    The repo ships no module, so this file plays that role: the repo root and
    the AST helpers every test file needs live here instead of being copied
    into each file.
#>

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $script:RepoRoot) {
    throw "Cannot resolve the repository root from '$PSScriptRoot'."
}

function Get-ScriptText {
    param([Parameter(Mandatory)][string] $Path)
    return (Get-Content -LiteralPath $Path -Raw)
}

function Get-ParseErrors {
    param([Parameter(Mandatory)][string] $Path)
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    return @($errors)
}

function Get-ParsedScript {
    param([Parameter(Mandatory)][string] $Path)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if ($errors) { throw "Cannot parse $Path : $($errors[0].Message)" }
    return $ast
}

function Get-ParameterNames {
    param([Parameter(Mandatory)] $Ast)
    return @($Ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
}

function Get-FunctionAst {
    param(
        [Parameter(Mandatory)] $Ast,
        [Parameter(Mandatory)][string] $Name
    )

    $found = @($Ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq $Name
    }, $true))

    if ($found.Count -eq 0) { return $null }
    return $found[0]
}

function Get-TopLevelCalls {
    param(
        [Parameter(Mandatory)] $Ast,
        [Parameter(Mandatory)][string] $Name
    )

    # Calls to $Name that sit outside every function definition, i.e. in the
    # main flow instead of inside a helper.
    $calls = @($Ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and
        $node.GetCommandName() -eq $Name
    }, $true))

    $functions = @($Ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
    }, $true))

    return @($calls | Where-Object {
        $call = $_
        @($functions | Where-Object {
            $_.Extent.StartOffset -lt $call.Extent.StartOffset -and
            $_.Extent.EndOffset -gt $call.Extent.EndOffset
        }).Count -eq 0
    })
}
