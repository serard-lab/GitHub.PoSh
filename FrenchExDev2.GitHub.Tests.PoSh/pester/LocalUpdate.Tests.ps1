#requires -Version 7.7
# PSMutant covering suite 'LocalUpdate': each It runs one case of the companion catalogue against the
# sources next to this file (the checkout, or a PSMutant sandbox copy holding one mutant).
BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'PesterSession.ps1')
    Import-GitHubPesterWorkspace
    $caseNames = @(Get-GitHubFixtureCaseName -Suite LocalUpdate)
}
Describe 'Local default branch update on real Git clones' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'PesterSession.ps1')
        Import-GitHubPesterWorkspace
        $runDirectory = New-GitHubPesterRunDirectory
        Initialize-GitHubFixtureSession -RunDirectory $runDirectory
    }
    AfterAll {
        Restore-GitHubFixtureSession
        Remove-GitHubPesterRunDirectory $runDirectory
    }
    It '<_>' -ForEach $caseNames { Invoke-GitHubFixtureCase -Name $_ }
}