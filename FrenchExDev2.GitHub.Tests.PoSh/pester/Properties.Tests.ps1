#requires -Version 7.7
# PSMutant covering suite 'Properties': each It runs one case of the companion catalogue against the
# sources next to this file (the checkout, or a PSMutant sandbox copy holding one mutant).
BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'PesterSession.ps1')
    Import-GitHubPesterWorkspace
    $caseNames = @(Get-GitHubFixtureCaseName -Suite Properties)
}
Describe 'Generated policy properties and identity fuzzing' {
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