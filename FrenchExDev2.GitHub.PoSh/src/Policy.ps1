function Get-GitHubRebaseDecision {
    <#
    .SYNOPSIS
    Applies author, lifecycle and independently observed divergence invariants.
    .PARAMETER PullRequest
    REST pull request metadata.
    .PARAMETER Login
    Authenticated user login.
    .PARAMETER Comparison
    Comparison against the freshly resolved target reference.
    #>
    param([hashtable]$PullRequest, [string]$Login, [hashtable]$Comparison)
    if ($PullRequest.user.login -ine $Login) { return 'NotOwned' }
    if ($PullRequest.state -ne 'open') { return 'Closed' }
    if ($Comparison.behind_by -eq 0) { return 'UpToDate' }
    if ($PullRequest.mergeable -eq $false) { return 'Conflicts' }
    if ($PullRequest.rebaseable -isnot [bool] -or $PullRequest.mergeable -isnot [bool]) { return 'Unknown' }
    if (!$PullRequest.rebaseable) { return 'NotRebaseable' }
    return 'Eligible'
}

function Get-GitHubDefaultBranchDecision {
    <#
    .SYNOPSIS
    Classifies the local default branch against the remote one; only Behind and Missing allow an update.
    .PARAMETER LocalSha
    Local default branch commit, or nothing when the branch does not exist.
    .PARAMETER RemoteSha
    Remote default branch commit, read from the remote.
    .PARAMETER RemoteKnown
    Whether the remote commit is present in the local object store.
    .PARAMETER LocalIsAncestor
    Whether the local commit is an ancestor of the remote one.
    .PARAMETER RemoteIsAncestor
    Whether the remote commit is an ancestor of the local one.
    #>
    param([string]$LocalSha, [string]$RemoteSha, [bool]$RemoteKnown, [bool]$LocalIsAncestor, [bool]$RemoteIsAncestor)
    if (!$LocalSha) { return 'Missing' }
    if ($LocalSha -ceq $RemoteSha) { return 'UpToDate' }
    if (!$RemoteKnown) { return 'NotFetched' }
    if ($LocalIsAncestor) { return 'Behind' }
    if ($RemoteIsAncestor) { return 'Ahead' }
    return 'Diverged'
}

function Get-GitHubLocalBranchDecision {
    <#
    .SYNOPSIS
    A branch whose remote branch is gone may be deleted only when a merged pull request had exactly its commit as head.
    .PARAMETER LocalSha
    Local branch commit.
    .PARAMETER PullRequests
    Closed pull requests whose head was this branch, as REST metadata.
    #>
    param([string]$LocalSha, [object[]]$PullRequests)
    $merged = @($PullRequests | Where-Object { $null -ne $_ -and $_.merged_at })
    if ($merged.Count -eq 0) { return 'NotMerged' }
    if (@($merged | Where-Object { $_.head.sha -ceq $LocalSha }).Count -eq 0) { return 'ChangedAfterMerge' }
    return 'Merged'
}

function New-GitHubDefaultBranchReport {
    <#
    .SYNOPSIS
    Creates a stable typed local repository result even when inspection fails.
    .PARAMETER Path
    Requested working tree path.
    .PARAMETER Remote
    Remote name.
    #>
    param([string]$Path, [string]$Remote)
    [pscustomobject]@{
        PSTypeName = 'FrenchExDev2.GitHub.DefaultBranchUpdate'
        Path = $Path; Remote = $Remote; RemoteUrl = $null; Repository = $null
        DefaultBranch = $null; RemoteSha = $null; LocalSha = $null; PreviousLocalSha = $null
        CurrentBranch = $null; Clean = $null; Fetched = $false; Branches = @(); ObservedAt = [DateTimeOffset]::UtcNow
        Decision = 'Error'; Result = 'NotAttempted'; Reason = $null
    }
}

function New-GitHubLocalBranchReport {
    <#
    .SYNOPSIS
    Creates a stable typed result for one local branch other than the default branch.
    .PARAMETER Name
    Local branch name.
    .PARAMETER Sha
    Local branch commit.
    #>
    param([string]$Name, [string]$Sha)
    [pscustomobject]@{
        PSTypeName = 'FrenchExDev2.GitHub.LocalBranchUpdate'
        Name = $Name; Sha = $Sha; UpstreamRemote = $null; UpstreamBranch = $null
        PullRequest = $null; PullRequestUrl = $null; MergedHeadSha = $null
        Decision = 'Error'; Result = 'NotAttempted'; Reason = $null
    }
}

function New-GitHubRebaseReport {
    <#
    .SYNOPSIS
    Creates a stable typed result even when inspection fails.
    .PARAMETER Identity
    Validated target repository and pull request number.
    #>
    param($Identity)
    [pscustomobject]@{
        PSTypeName = 'FrenchExDev2.GitHub.PullRequestRebase'
        Repository = $Identity.Repository; Number = $Identity.Number; Url = $Identity.Url
        Author = $null; Title = $null; IsDraft = $null; BaseBranch = $null; HeadBranch = $null
        BaseSha = $null; MetadataBaseSha = $null; HeadSha = $null; HeadRepository = $null
        AheadBy = $null; BehindBy = $null; Rebaseable = $null; Mergeable = $null
        MergeState = $null; ReviewDecision = $null; Checks = @(); ObservedAt = [DateTimeOffset]::UtcNow
        Decision = 'Error'; Result = 'NotAttempted'; Reason = $null; CliVersion = $null
        PreviousHeadSha = $null; CommandAccepted = $false; EffectConfirmed = $false
    }
}
