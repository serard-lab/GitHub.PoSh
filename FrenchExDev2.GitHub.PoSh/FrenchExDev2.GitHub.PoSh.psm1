#requires -Version 7.7
Set-StrictMode -Version Latest
$script:GitHubTransport = @{ FilePath = 'gh'; Prefix = @(); Environment = @{}; DelayMilliseconds = 1000; TimeoutSeconds = 60 }
$script:GitTransport = @{ FilePath = 'git'; Prefix = @(); Environment = @{ GIT_TERMINAL_PROMPT = '0' }; TimeoutSeconds = 300 }
$script:GitHubReadAnswer = { param($url) Read-Host "Rebase $url ? (y/n)" }
foreach ($source in @('Transport', 'Selection', 'Policy', 'Inspection', 'Commands')) {
    . (Join-Path $PSScriptRoot "src/$source.ps1")
}
Export-ModuleMember -Function Get-GitHubPullRequestRebase, Invoke-GitHubPullRequestRebase, Get-GitHubDefaultBranchUpdate, Invoke-GitHubDefaultBranchUpdate
