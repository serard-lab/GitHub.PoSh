#requires -Version 7.7
<#
.SYNOPSIS
Imports Quietly by module name and both sibling projects without rebuilding or installing anything.
.DESCRIPTION
Quietly is resolved through PSModulePath. The directory that contains the
Quietly module folder must already be on PSModulePath.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$minimum = [version]'0.2.0'
$loaded = Get-Module Quietly
if ($loaded -and $loaded.Version -lt $minimum) { throw 'OlderCoreAlreadyLoaded: start a fresh PowerShell process.' }
if (!$loaded) { Import-Module Quietly -MinimumVersion $minimum -ErrorAction Stop }
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'FrenchExDev2.GitHub.PoSh/FrenchExDev2.GitHub.PoSh.psd1') -ErrorAction Stop
Import-Module (Join-Path $root 'FrenchExDev2.GitHub.Tests.PoSh/FrenchExDev2.GitHub.Tests.PoSh.psd1') -ErrorAction Stop
