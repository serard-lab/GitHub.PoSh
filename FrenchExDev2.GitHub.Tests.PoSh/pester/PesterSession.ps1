#requires -Version 7.7
# Shared by the Pester wrappers that PSMutant runs against each mutant.
# Every path is relative to this file, so a PSMutant sandbox copy loads its own (mutated) sources.

function Import-GitHubPesterWorkspace {
    <#
    .SYNOPSIS
    Loads Quietly by name, then the business and companion modules from this checkout or sandbox copy.
    #>
    $root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    if (!(Get-Module Quietly)) { Import-Module Quietly -MinimumVersion 0.2.0 -ErrorAction Stop }
    Import-Module (Join-Path $root 'FrenchExDev2.GitHub.PoSh/FrenchExDev2.GitHub.PoSh.psd1') -Force -ErrorAction Stop
    Import-Module (Join-Path $root 'FrenchExDev2.GitHub.Tests.PoSh/FrenchExDev2.GitHub.Tests.PoSh.psd1') -Force -ErrorAction Stop
}

function New-GitHubPesterRunDirectory {
    <# .SYNOPSIS
    Creates an owned fixture directory under the system temporary directory, never in the checkout.
    #>
    $directory = Join-Path ([IO.Path]::GetTempPath()) ('GitHubEcosystem/pester/' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($directory)
    return $directory
}

function Remove-GitHubPesterRunDirectory {
    <#
    .SYNOPSIS
    Deletes a directory created by New-GitHubPesterRunDirectory, and nothing else.
    .PARAMETER Directory
    Owned fixture directory.
    #>
    param([string]$Directory)
    if (!$Directory) { return }
    $owner = [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) 'GitHubEcosystem/pester'))
    $full = [IO.Path]::GetFullPath($Directory)
    if (!$full.StartsWith($owner + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw "NotAnOwnedPesterDirectory: $full" }
    if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Recurse -Force }
}
