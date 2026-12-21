#requires -Version 7.7
<#
.SYNOPSIS
Runs the PSMutant mutation campaign; GitHub Actions only (the mutation job of qualification.yml).
.DESCRIPTION
Mutation testing is delegated to CI and never runs on a workstation: the campaign takes hours and its
evidence belongs to the Windows and Linux runners. Requires PSMutant 0.9.2 and Pester 6.3.0, prepared by
the CI test-tool cache (nothing is installed here), and Quietly resolved by name from PSModulePath.
Reports (JSON, SARIF survivors, mutation-testing-elements) are saved outside the checkout.
.PARAMETER RunDirectory
New report directory, outside the checkout.
.PARAMETER TimeoutSeconds
Hard whole-run limit; PSMutant gets five minutes less so it can save its partial report.
#>
[CmdletBinding()]
param([string]$RunDirectory, [ValidateRange(600, 21600)][int]$TimeoutSeconds = 14400)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:CI -ne 'true') { throw 'MutationCampaignIsCIOnly: mutation testing runs in the mutation job of .github/workflows/qualification.yml.' }
. (Join-Path $PSScriptRoot 'RunState.ps1')
Invoke-GitHubMonitoredRun -WorkerScript (Join-Path $PSScriptRoot 'Invoke-MutationWorker.ps1') -WorkerArguments @('-RunTimeoutSeconds', [string]($TimeoutSeconds - 300)) -Kind mutation -Task 'PSMutant mutation campaign' -RunDirectory $RunDirectory -Headless -TimeoutSeconds $TimeoutSeconds
