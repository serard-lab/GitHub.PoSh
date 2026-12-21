#requires -Version 7.7
<#
.SYNOPSIS
Runs the PSMutant campaign over FrenchExDev2.GitHub.PoSh/src and saves every terminal outcome.
.DESCRIPTION
PSMutant copies both projects into its own temporary sandbox, splices one mutant at a time into the
copy and runs the covering Pester wrappers there; the checkout is never modified. The effective
configuration, the JSON, SARIF and mutation-testing-elements reports are written in the run directory.
.PARAMETER RunDirectory
Owned report directory, outside the checkout.
.PARAMETER RunTimeoutSeconds
PSMutant's own run deadline, kept below the launcher's hard limit so a partial report is saved.
#>
param([string]$RunDirectory, [int]$RunTimeoutSeconds)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'RunState.ps1')
$root = Split-Path $PSScriptRoot -Parent
$psmutantVersion = '0.9.2'; $pesterVersion = '6.3.0'
$state = @{ Project = 'FrenchExDev2.GitHub.PoSh + FrenchExDev2.GitHub.Tests.PoSh'; Task = 'PSMutant mutation campaign'; Workspace = $root; ProjectDirectory = (Join-Path $root 'FrenchExDev2.GitHub.PoSh/src') + ' | ' + (Join-Path $root 'FrenchExDev2.GitHub.Tests.PoSh/pester'); Platform = [Runtime.InteropServices.RuntimeInformation]::RuntimeIdentifier; ProcessId = $PID; StartedUtc = [DateTimeOffset]::UtcNow; FinishedUtc = $null; Passed = $null; Failed = $null; State = 'Running'; Case = 'Baseline'; ProgressLog = 'stdout.log'; Error = $null }
$result = $null; $report = $null; $tools = $null
$sourceIdentity = @()
try {
    $sourceIdentity = @(Get-ChildItem $root -Recurse -File | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } | Sort-Object FullName | ForEach-Object { @{ Path = [IO.Path]::GetRelativePath($root, $_.FullName).Replace('\', '/'); SHA256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
    Write-GitHubRunJson (Join-Path $RunDirectory 'status.json') $state
    # Nothing is installed here: a missing tool fails the campaign with the command that provides it.
    if (!(Get-Module -ListAvailable PSMutant | Where-Object { $_.Version -eq [version]$psmutantVersion })) { throw "PSMutantMissing: Install-PSResource PSMutant -Version $psmutantVersion -Scope CurrentUser" }
    if (!(Get-Module -ListAvailable Pester | Where-Object { $_.Version -eq [version]$pesterVersion })) { throw "PesterMissing: Install-PSResource Pester -Version $pesterVersion -Scope CurrentUser" }
    Import-Module Pester -RequiredVersion $pesterVersion -ErrorAction Stop
    Import-Module PSMutant -RequiredVersion $psmutantVersion -ErrorAction Stop
    $quietly = Import-Module Quietly -MinimumVersion 0.2.0 -PassThru -ErrorAction Stop
    $tools = @{ PSMutant = (Get-Module PSMutant).Version.ToString(); Pester = (Get-Module Pester).Version.ToString(); Quietly = $quietly.Version.ToString(); QuietlyPath = $quietly.Path }
    $config = Get-Content (Join-Path $root 'FrenchExDev2.GitHub.Tests.PoSh/mutation/psmutant.config.json') -Encoding utf8 -Raw | ConvertFrom-Json -AsHashtable
    $config.reportPath = Join-Path $RunDirectory 'psmutant-report.json'
    $config.sarifPath = Join-Path $RunDirectory 'psmutant-survivors.sarif'
    $config.mutationTestingReportPath = Join-Path $RunDirectory 'mutation-testing-elements.json'
    $config.runTimeoutSeconds = $RunTimeoutSeconds
    $configPath = Join-Path $RunDirectory 'psmutant.config.json'
    Write-GitHubRunJson $configPath $config
    $state.Case = 'PSMutant running; progress in stdout.log'
    Write-GitHubRunJson (Join-Path $RunDirectory 'status.json') $state
    $result = Invoke-PSMutation -ConfigFile $configPath -SourceRoot $root
    if (Test-Path -LiteralPath $config.reportPath) { $report = Get-Content $config.reportPath -Encoding utf8 -Raw | ConvertFrom-Json -AsHashtable -DateKind String }
    $state.Passed = $result.Killed; $state.Failed = $result.Survived
    $state.Case = "Score $($result.Score)% ($($result.Killed)/$($result.Total) killed, $($result.Survived) survived)"
    $vacuous = @(if ($report) { @($report.filesWithNoCandidate) + @($report.filesWithNoMutants) | Where-Object { $_ } })
    if ($result.Mode -ne 'Full' -or $result.Total -lt 1) { $state.State = 'Failed'; $state.Error = 'NoMutantEvaluated: a campaign that measured nothing is not a pass.' }
    elseif ($vacuous.Count) { $state.State = 'Failed'; $state.Error = 'VacuousFiles: ' + ($vacuous -join ', ') }
    elseif ($result.ExitCode -ne 0) { $state.State = 'Failed'; $state.Error = "PSMutant: $($result.FailureReason)" }
    else { $state.State = 'Success' }
} catch { $state.State = 'Crash'; $state.Error = $_.ToString() + "`n" + $_.ScriptStackTrace }
finally {
    $state.FinishedUtc = [DateTimeOffset]::UtcNow
    if ($state.State -eq 'Success') {
        foreach ($entry in $sourceIdentity) {
            $path = Join-Path $root $entry.Path
            if (!(Test-Path $path) -or (Get-FileHash $path -Algorithm SHA256).Hash -cne $entry.SHA256) {
                $state.State = 'Failed'; $state.Error = 'SourcesChangedDuringRun: ' + $entry.Path; break
            }
        }
    }
    $summary = @{
        State = $state; Result = $result; Source = $sourceIdentity
        Report = $(if ($report) { @{ Path = (Join-Path $RunDirectory 'psmutant-report.json'); MutationScore = $report.mutationScore; TotalMutationScore = $report.totalMutationScore; TimedOut = $report.timedOut; CompileErrors = $report.compileErrors; RuntimeErrors = $report.runtimeErrors; SkippedAsUncovered = $report.skippedAsUncovered; FilesWithNoCandidate = $report.filesWithNoCandidate; FilesWithNoMutants = $report.filesWithNoMutants; Operators = $report.operators } } else { $null })
        Runtime = @{ PowerShell = $PSVersionTable.PSVersion.ToString(); Clr = [Environment]::Version.ToString(); Tools = $tools; PSModulePath = $env:PSModulePath }
    }
    Write-GitHubRunJson (Join-Path $RunDirectory 'summary.json') $summary
    Write-GitHubRunSummary $RunDirectory $state
    Write-GitHubRunJson (Join-Path $RunDirectory 'status.json') $state
}
if ($state.State -ne 'Success') { exit 1 }
