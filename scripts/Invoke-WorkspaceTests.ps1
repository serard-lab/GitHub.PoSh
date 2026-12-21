#requires -Version 7.7
<#
.SYNOPSIS
Starts offline tests in a background worker with a visible, automatically closing local monitor.
.DESCRIPTION
Quietly is imported by module name; the worker inherits PSModulePath from this process.
Mutation testing is a separate campaign: scripts/Invoke-WorkspaceMutation.ps1.
.PARAMETER RunDirectory
New report directory, outside the checkout.
.PARAMETER Headless
CI-only mode; local Windows runs always display the monitor.
.PARAMETER TimeoutSeconds
Hard whole-run limit, at most fifteen minutes.
#>
[CmdletBinding()]
param([string]$RunDirectory, [switch]$Headless, [ValidateRange(1, 900)][int]$TimeoutSeconds = 900)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'RunState.ps1')
Invoke-GitHubMonitoredRun -WorkerScript (Join-Path $PSScriptRoot 'Invoke-TestWorker.ps1') -Kind tests -Task 'Offline qualification' -RunDirectory $RunDirectory -Headless:$Headless -TimeoutSeconds $TimeoutSeconds
