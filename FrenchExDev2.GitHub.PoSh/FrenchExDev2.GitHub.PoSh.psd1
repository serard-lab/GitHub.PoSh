@{
    RootModule = 'FrenchExDev2.GitHub.PoSh.psm1'
    ModuleVersion = '0.1.0'
    GUID = '94081f49-deb2-4caf-bb64-24cc22cfe3ae'
    Author = 'Stéphane Erard'
    Description = 'Inspect and rebase the authenticated user pull requests, and update local clones after merges, through GitHub CLI, Git and Quietly.'
    PowerShellVersion = '7.7'
    CompatiblePSEditions = @('Core')
    RequiredModules = @(@{ ModuleName = 'Quietly'; ModuleVersion = '0.2.0' })
    FunctionsToExport = @('Get-GitHubPullRequestRebase', 'Invoke-GitHubPullRequestRebase', 'Get-GitHubDefaultBranchUpdate', 'Invoke-GitHubDefaultBranchUpdate')
    CmdletsToExport = @()
    AliasesToExport = @()
    VariablesToExport = @()
    PrivateData = @{ PSData = @{ Prerelease = 'preview'; Tags = @('GitHub', 'Quietly', 'Rebase', 'Git') } }
}
