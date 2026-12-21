#requires -Version 7.7
<#
.SYNOPSIS
Builds only the compiled outputs of Quietly and Quietly.Git in an explicitly checked-out CI dependency.
.DESCRIPTION
Each module declares its compiled projects in PrivateData.QuietCli.BuildProjects. Only the net11.0
outputs are built; the module folders then resolve by name from src/Core/src and src/Git/src.
.PARAMETER QuietlyRoot
Immutable dependency checkout selected by the CI workflow.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$QuietlyRoot)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { throw 'DependencyBootstrapIsCIOnly' }
$QuietlyRoot = [IO.Path]::GetFullPath($QuietlyRoot)
# CI bootstrap is intentionally independent of the product being bootstrapped.
Import-Module (Join-Path $QuietlyRoot 'scripts/lib/Common.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $QuietlyRoot 'scripts/lib/SourceIdentity.psm1') -DisableNameChecking -ErrorAction Stop
foreach ($module in @(@{ Name = 'Quietly'; Root = 'src/Core/src/Quietly' }, @{ Name = 'Quietly.Git'; Root = 'src/Git/src/Quietly.Git' })) {
    $manifest = Import-PowerShellDataFile (Join-Path $QuietlyRoot "$($module.Root)/$($module.Name).psd1")
    if ([version]$manifest.ModuleVersion -lt [version]'0.2.0') { throw "DependencyMustBeAtLeast020: $($module.Name)" }
    foreach ($build in @($manifest.PrivateData.QuietCli.BuildProjects)) {
        if (!$build.Outputs.ContainsKey('net11.0')) { throw "DependencyMissingNet11Output: $($module.Name)" }
        $project = "$($module.Root)/$($build.Project)"
        $output = "$($module.Root)/$($build.Outputs['net11.0'])"
        $inputs = @(Get-QuietBinaryInputs $QuietlyRoot $project)
        $null = Invoke-WorkspaceNative dotnet @('build', (Join-Path $QuietlyRoot $project), '-f', 'net11.0', '-c', 'Release', '-o', (Join-Path $QuietlyRoot $output), '--nologo') $QuietlyRoot
        Write-QuietBuildManifest -WorkspaceRoot $QuietlyRoot -Project $project -Output $output -Inputs $inputs -Configuration Release
    }
}
