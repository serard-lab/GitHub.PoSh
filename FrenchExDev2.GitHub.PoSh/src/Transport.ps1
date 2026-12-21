function Invoke-GitHubCli {
    <#
    .SYNOPSIS
    Executes one bounded CLI request through Quietly, without retaining raw output history.
    .PARAMETER Arguments
    Exact GitHub CLI arguments, excluding the executable.
    .PARAMETER Json
    Requires a single complete JSON response.
    #>
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$Json)
    $state = @{ Out = [Text.StringBuilder]::new(); Err = [Text.StringBuilder]::new(); Limit = 4194304 }
    $result = quiet -AsObject -FilePath $script:GitHubTransport.FilePath -ArgumentList @($script:GitHubTransport.Prefix + $Arguments) -Environment $script:GitHubTransport.Environment -TimeoutSeconds $script:GitHubTransport.TimeoutSeconds -Data $state -Output {
        param($event, $runtime)
        $buffer = if ($event.Stream -eq 'stdout') { $runtime.Data.Out } else { $runtime.Data.Err }
        if ($buffer.Length + $event.Text.Length -gt $runtime.Data.Limit) { throw 'GitHubResponseTooLarge' }
        [void]$buffer.Append($event.Text)
    }
    $complete = $result.Completeness.Source -and $result.Completeness.Analysis
    $success = $result.Outcome -eq 'Success' -and $result.Execution.Native.ExitCode -eq 0 -and $complete
    $value = $null
    if ($success -and $Json) {
        try { $value = ConvertFrom-Json -InputObject $state.Out.ToString() -AsHashtable -Depth 80 -ErrorAction Stop }
        catch { $success = $false }
    } elseif ($success) { $value = $state.Out.ToString() }
    [pscustomobject]@{ Success = $success; Value = $value; Outcome = $result.Outcome; Complete = $complete; ExitCode = $result.Execution.Native.ExitCode; Diagnostic = $state.Err.ToString().Substring(0, [Math]::Min(2000, $state.Err.Length)) }
}

function Invoke-GitCli {
    <#
    .SYNOPSIS
    Executes one bounded local Git request through Quietly in an explicit repository directory.
    .PARAMETER Arguments
    Exact Git arguments, excluding the executable.
    .PARAMETER WorkingDirectory
    Directory the command runs in.
    #>
    param([Parameter(Mandatory)][string[]]$Arguments, [Parameter(Mandatory)][string]$WorkingDirectory)
    $state = @{ Out = [Text.StringBuilder]::new(); Err = [Text.StringBuilder]::new(); Limit = 4194304 }
    $result = quiet -AsObject -FilePath $script:GitTransport.FilePath -ArgumentList @($script:GitTransport.Prefix + $Arguments) -WorkingDirectory $WorkingDirectory -Environment $script:GitTransport.Environment -TimeoutSeconds $script:GitTransport.TimeoutSeconds -Data $state -Output {
        param($streamEvent, $runtime)
        $buffer = if ($streamEvent.Stream -eq 'stdout') { $runtime.Data.Out } else { $runtime.Data.Err }
        if ($buffer.Length + $streamEvent.Text.Length -gt $runtime.Data.Limit) { throw 'GitResponseTooLarge' }
        [void]$buffer.Append($streamEvent.Text)
    }
    $complete = $result.Completeness.Source -and $result.Completeness.Analysis
    [pscustomobject]@{
        Success = $complete -and $result.Execution.Native.ExitCode -eq 0; Complete = $complete; ExitCode = $result.Execution.Native.ExitCode
        Outcome = $result.Outcome; Value = $state.Out.ToString().TrimEnd("`r", "`n")
        Diagnostic = $state.Err.ToString().Substring(0, [Math]::Min(2000, $state.Err.Length))
    }
}

function Get-GitValue {
    <#
    .SYNOPSIS
    Reads one Git value and rejects unsuccessful or incomplete executions.
    .PARAMETER Arguments
    Exact Git arguments, excluding the executable.
    .PARAMETER WorkingDirectory
    Directory the command runs in.
    #>
    param([Parameter(Mandatory)][string[]]$Arguments, [Parameter(Mandatory)][string]$WorkingDirectory)
    $response = Invoke-GitCli $Arguments $WorkingDirectory
    if (!$response.Success) { throw "GitReadFailed: git $($Arguments -join ' ') ($($response.Outcome)) $($response.Diagnostic)" }
    return $response.Value
}

function Test-GitCondition {
    <#
    .SYNOPSIS
    Reads a Git predicate whose exit code 0 means true and 1 means false; anything else fails.
    .PARAMETER Arguments
    Exact Git arguments, excluding the executable.
    .PARAMETER WorkingDirectory
    Directory the command runs in.
    #>
    param([Parameter(Mandatory)][string[]]$Arguments, [Parameter(Mandatory)][string]$WorkingDirectory)
    $response = Invoke-GitCli $Arguments $WorkingDirectory
    if (!$response.Complete -or $response.ExitCode -notin @(0, 1)) { throw "GitReadFailed: git $($Arguments -join ' ') ($($response.Outcome)) $($response.Diagnostic)" }
    return $response.ExitCode -eq 0
}

function Get-GitHubApiValue {
    <#
    .SYNOPSIS
    Reads a REST endpoint and rejects unsuccessful or malformed responses.
    .PARAMETER Endpoint
    Relative GitHub REST endpoint.
    #>
    param([Parameter(Mandatory)][string]$Endpoint)
    $response = Invoke-GitHubCli -Arguments @('api', '--hostname', 'github.com', '--method', 'GET', $Endpoint) -Json
    if (!$response.Success -or $null -eq $response.Value) { throw "GitHubReadFailed: $Endpoint ($($response.Outcome)) $($response.Diagnostic)" }
    return ,$response.Value
}

function Get-GitHubSession {
    <# .SYNOPSIS
    Checks CLI capability and resolves the authenticated account without interactive authentication.
    #>
    $version = Invoke-GitHubCli -Arguments @('--version')
    $help = Invoke-GitHubCli -Arguments @('pr', 'update-branch', '--help')
    if (!$version.Success -or !$help.Success -or $help.Value -notmatch '--rebase') { throw 'GitHubCliRebaseUnavailable' }
    $user = Get-GitHubApiValue 'user'
    if (!$user.login -or $user.login -notmatch '^[A-Za-z0-9-]+$') { throw 'GitHubAuthenticatedUserUnavailable' }
    [pscustomobject]@{ Login = [string]$user.login; CliVersion = ($version.Value -split "`n")[0].Trim() }
}
