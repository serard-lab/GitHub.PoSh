function Write-GitHubRunJson {
    <#
    .SYNOPSIS
    Atomically saves UTF-8/LF state so the read-only monitor never sees a partial document.
    .PARAMETER Path
    Owned destination file.
    .PARAMETER Value
    Explicit report data.
    #>
    param([string]$Path, $Value)
    $temporary = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    $text = ((ConvertTo-Json -InputObject $Value -Depth 30) -replace "`r`n", "`n") + "`n"
    [void][IO.File]::WriteAllTextAsync($temporary, $text, [Text.UTF8Encoding]::new($false)).GetAwaiter().GetResult()
    [IO.File]::Move($temporary, $Path, $true)
}

function Write-GitHubRunSummary {
    <#
    .SYNOPSIS
    Saves a static framed terminal summary with project identity and compact duration.
    .PARAMETER Directory
    Owned report directory.
    .PARAMETER State
    Final worker state.
    #>
    param([string]$Directory, [hashtable]$State)
    . (Join-Path $PSScriptRoot 'Monitor.Time.ps1')
    $duration = Get-QuietMonitorDuration -StartedUtc $State.StartedUtc -FinishedUtc $State.FinishedUtc
    $widths = @(12, 12, 10, 10, 8, 8)
    $lines = @("Projet : $($State.Project) | Tâche : $($State.Task)", $State.Workspace, $State.ProjectDirectory)
    $lines += '┌' + (($widths | ForEach-Object { '─' * $_ }) -join '┬') + '┐'
    foreach ($row in @(@('Platform', 'State', 'Duration', 'Process', 'Passed', 'Failed'), @($State.Platform, $State.State, $duration, $State.ProcessId, $State.Passed, $State.Failed))) {
        $cells = for ($i = 0; $i -lt $widths.Count; $i++) {
            $value = [string]$row[$i]
            if ($value.Length -gt $widths[$i]) { $value = $value.Substring(0, $widths[$i] - 1) + '…' }
            if ($i -ge 2) { $value.PadLeft($widths[$i]) } else { $value.PadRight($widths[$i]) }
        }
        $lines += '|' + ($cells -join '|') + '|'
    }
    $lines += '└' + (($widths | ForEach-Object { '─' * $_ }) -join '┴') + '┘'
    if ($State.Error) { $lines += $State.Error }
    [void][IO.File]::WriteAllTextAsync((Join-Path $Directory 'summary.txt'), (($lines -join "`n") -replace "`r`n", "`n") + "`n", [Text.UTF8Encoding]::new($false)).GetAwaiter().GetResult()
}

function Invoke-GitHubMonitoredRun {
    <#
    .SYNOPSIS
    Starts one worker in the background with a visible, automatically closing local monitor and saves every terminal state.
    .PARAMETER WorkerScript
    Worker script; it receives -RunDirectory plus WorkerArguments and owns status.json while it runs.
    .PARAMETER WorkerArguments
    Additional quoted worker arguments.
    .PARAMETER Kind
    Report family under the temporary directory: tests or mutation.
    .PARAMETER Task
    Task name shown by the monitor when the worker saved no status.
    .PARAMETER RunDirectory
    New report directory outside the checkout; generated when empty.
    .PARAMETER Headless
    CI-only mode; local Windows runs always display the monitor.
    .PARAMETER TimeoutSeconds
    Hard whole-run limit.
    #>
    param(
        [Parameter(Mandatory)][string]$WorkerScript, [string[]]$WorkerArguments = @(),
        [Parameter(Mandatory)][ValidateSet('tests', 'mutation')][string]$Kind, [Parameter(Mandatory)][string]$Task,
        [string]$RunDirectory, [switch]$Headless, [Parameter(Mandatory)][int]$TimeoutSeconds
    )
    $root = Split-Path $PSScriptRoot -Parent
    if ($Headless -and $env:CI -ne 'true') { throw 'HeadlessIsReservedForCI' }
    if (!$Headless -and !$IsWindows) { throw 'Local runs require a Windows visible monitor; use the CI workflow for Linux.' }
    if (!$RunDirectory) {
        $identity = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($root))).Substring(0, 12).ToLowerInvariant()
        $RunDirectory = Join-Path ([IO.Path]::GetTempPath()) ('GitHubEcosystem/' + $identity + '/' + $Kind + '/' + [guid]::NewGuid().ToString('N'))
    }
    $RunDirectory = [IO.Path]::GetFullPath($RunDirectory)
    $relative = [IO.Path]::GetRelativePath($root, $RunDirectory)
    if (!$relative.StartsWith('..') -and ![IO.Path]::IsPathRooted($relative)) { throw 'ReportsMustBeOutsideCheckout' }
    if (Test-Path -LiteralPath $RunDirectory) { throw 'RunDirectoryAlreadyExists' }
    [void][IO.Directory]::CreateDirectory($RunDirectory)
    $runner = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
    $monitorScript = Join-Path $PSScriptRoot 'Watch-Tests.ps1'
    $arguments = @('-File', ('"' + $WorkerScript + '"'), '-RunDirectory', ('"' + $RunDirectory + '"')) + $WorkerArguments
    $options = @{ FilePath = $runner; ArgumentList = $arguments; PassThru = $true; RedirectStandardOutput = (Join-Path $RunDirectory 'stdout.log'); RedirectStandardError = (Join-Path $RunDirectory 'stderr.log') }
    if ($IsWindows) { $options.WindowStyle = 'Hidden' }
    $worker = Start-Process @options
    $monitor = $null
    "Reports: $RunDirectory"
    "Monitor: pwsh -File `"$monitorScript`" -RunDirectory `"$RunDirectory`""
    try {
        if (!$Headless) { $monitor = Start-Process $runner -WindowStyle Normal -ArgumentList @('-File', ('"' + $monitorScript + '"'), '-RunDirectory', ('"' + $RunDirectory + '"')) -PassThru }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (!$worker.HasExited -and $clock.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
            if ($monitor -and $monitor.HasExited) { $monitor = Start-Process $runner -WindowStyle Normal -ArgumentList @('-File', ('"' + $monitorScript + '"'), '-RunDirectory', ('"' + $RunDirectory + '"')) -PassThru }
            [void][Threading.Tasks.Task]::Delay(500).GetAwaiter().GetResult()
        }
        if (!$worker.HasExited) { $worker.Kill($true); $worker.WaitForExit() }
        $statusPath = Join-Path $RunDirectory 'status.json'
        $state = if (Test-Path $statusPath) { Get-Content $statusPath -Encoding utf8 -Raw | ConvertFrom-Json -AsHashtable } else { @{ StartedUtc = [DateTimeOffset]::UtcNow; Passed = 0; Failed = 0; Project = 'FrenchExDev2.GitHub.Tests.PoSh'; Task = $Task; Workspace = $root; ProjectDirectory = (Join-Path $root 'FrenchExDev2.GitHub.Tests.PoSh'); ProcessId = $worker.Id; Platform = [Runtime.InteropServices.RuntimeInformation]::RuntimeIdentifier } }
        if ($state.State -notin @('Success', 'Failed', 'Crash')) {
            $state.State = if ($clock.Elapsed.TotalSeconds -ge $TimeoutSeconds) { 'Timeout' } else { 'Crash' }
            $state.FinishedUtc = [DateTimeOffset]::UtcNow
            $state.Error = 'Worker terminated without a normal summary; inspect stdout.log, stderr.log and the saved reports.'
            Write-GitHubRunJson (Join-Path $RunDirectory 'summary.json') @{ State = $state }
            Write-GitHubRunSummary $RunDirectory $state
            Write-GitHubRunJson $statusPath $state
        }
        $state | Select-Object State, Passed, Failed
        if ($state.State -ne 'Success') { throw "$Task failed: $RunDirectory" }
    } catch {
        $failure = $_
        if (!$worker.HasExited) { $worker.Kill($true); $worker.WaitForExit() }
        $statusPath = Join-Path $RunDirectory 'status.json'
        if (Test-Path $statusPath) {
            $saved = Get-Content $statusPath -Encoding utf8 -Raw | ConvertFrom-Json -AsHashtable
            if ($saved.State -notin @('Success', 'Failed', 'Crash', 'Timeout', 'Cancelled')) {
                $saved.State = if ($failure.Exception -is [Management.Automation.PipelineStoppedException]) { 'Cancelled' } else { 'Crash' }
                $saved.FinishedUtc = [DateTimeOffset]::UtcNow; $saved.Error = $failure.ToString()
                Write-GitHubRunJson (Join-Path $RunDirectory 'summary.json') @{ State = $saved }
                Write-GitHubRunSummary $RunDirectory $saved
                Write-GitHubRunJson $statusPath $saved
            }
        }
        throw
    } finally {
        if (!$worker.HasExited) { $worker.Kill($true); $worker.WaitForExit() }
        if ($monitor -and !$monitor.HasExited) { $null = $monitor.WaitForExit(3000); if (!$monitor.HasExited) { $monitor.CloseMainWindow() | Out-Null } }
    }
}
