#requires -Version 7.7
<#
.SYNOPSIS
Runs the offline companion suite (mutation testing is separate) and saves every terminal outcome.
.PARAMETER RunDirectory
Owned report directory.
#>
param([string]$RunDirectory)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'RunState.ps1')
$root = Split-Path $PSScriptRoot -Parent
$state = @{ Project = 'FrenchExDev2.GitHub.PoSh + FrenchExDev2.GitHub.Tests.PoSh'; Task = 'Offline qualification'; Workspace = $root; ProjectDirectory = (Join-Path $root 'FrenchExDev2.GitHub.PoSh') + ' | ' + (Join-Path $root 'FrenchExDev2.GitHub.Tests.PoSh'); Platform = [Runtime.InteropServices.RuntimeInformation]::RuntimeIdentifier; ProcessId = $PID; StartedUtc = [DateTimeOffset]::UtcNow; FinishedUtc = $null; Passed = 0; Failed = 0; State = 'Running'; Case = 'Import'; Error = $null }
$result = $null
$coreIdentity = $null
$sourceIdentity = @()
try {
    $sourceIdentity = @(Get-ChildItem $root -Recurse -File | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } | Sort-Object FullName | ForEach-Object { @{ Path = [IO.Path]::GetRelativePath($root, $_.FullName).Replace('\', '/'); SHA256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
    Write-GitHubRunJson (Join-Path $RunDirectory 'status.json') $state
    . (Join-Path $PSScriptRoot 'Import-Workspace.ps1')
    $core = Get-Module Quietly -ErrorAction Stop
    $coreManifest = Join-Path $core.ModuleBase 'Quietly.psd1'
    $coreIdentity = @{ Version = $core.Version.ToString(); Path = $core.Path; Manifest = $coreManifest; ManifestSHA256 = (Get-FileHash $coreManifest -Algorithm SHA256).Hash }
    $result = Invoke-GitHubFixtureTests -RunDirectory $RunDirectory -OnProgress {
        param($case)
        $state.Case = $case.Name
        if ($case.Passed) { $state.Passed++ } else { $state.Failed++ }
        [void][IO.File]::AppendAllTextAsync((Join-Path $RunDirectory 'cases.jsonl'), ((ConvertTo-Json $case -Compress -Depth 8) -replace "`r`n", "`n") + "`n", [Text.UTF8Encoding]::new($false)).GetAwaiter().GetResult()
        Write-GitHubRunJson (Join-Path $RunDirectory 'status.json') $state
    }
    $state.State = if ($state.Failed) { 'Failed' } else { 'Success' }
} catch { $state.State = 'Crash'; $state.Error = $_.ToString() + "`n" + $_.ScriptStackTrace }
finally {
    $state.FinishedUtc = [DateTimeOffset]::UtcNow
    if ($state.State -eq 'Success') {
        foreach ($entry in $sourceIdentity) {
            $path = Join-Path $root $entry.Path
            if (!(Test-Path $path) -or (Get-FileHash $path -Algorithm SHA256).Hash -cne $entry.SHA256) {
                $state.State = 'Failed'; $state.Failed++; $state.Error = 'SourcesChangedDuringRun: ' + $entry.Path; break
            }
        }
    }
    Write-GitHubRunJson (Join-Path $RunDirectory 'summary.json') @{ State = $state; Results = $result; Source = $sourceIdentity; Runtime = @{ PowerShell = $PSVersionTable.PSVersion.ToString(); Clr = [Environment]::Version.ToString(); Core = $coreIdentity; PSModulePath = $env:PSModulePath } }
    Write-GitHubRunSummary $RunDirectory $state
    Write-GitHubRunJson (Join-Path $RunDirectory 'status.json') $state
}
if ($state.State -ne 'Success') { exit 1 }
