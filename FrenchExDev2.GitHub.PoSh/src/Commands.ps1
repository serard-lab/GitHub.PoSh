function Get-GitHubPullRequestRebase {
    <#
    .SYNOPSIS
    Inspects the authenticated user's open pull requests without mutation.
    .PARAMETER All
    Searches every repository containing an open pull request by the authenticated user; also the default.
    .PARAMETER Org
    Restricts discovery to the named organizations.
    .PARAMETER Repository
    Restricts discovery to owner/name repositories.
    .PARAMETER PullRequest
    Inspects explicit github.com pull request URLs, still enforcing author and lifecycle policy.
    #>
    [CmdletBinding(DefaultParameterSetName = 'All')]
    param(
        [Parameter(ParameterSetName = 'All')][switch]$All,
        [Parameter(Mandatory, ParameterSetName = 'Org')][ValidateNotNullOrEmpty()][string[]]$Org,
        [Parameter(Mandatory, ParameterSetName = 'Repository')][ValidateNotNullOrEmpty()][string[]]$Repository,
        [Parameter(Mandatory, ParameterSetName = 'PullRequest')][ValidateNotNullOrEmpty()][string[]]$PullRequest
    )
    $session = Get-GitHubSession
    $identities = @(Find-GitHubPullRequests $session.Login $PSBoundParameters)
    foreach ($identity in $identities) { Read-GitHubRebaseReport $identity $session }
}

function Get-GitHubDefaultBranchUpdate {
    <#
    .SYNOPSIS
    Inspects local working trees after pull requests were merged, without changing them.
    .DESCRIPTION
    Compares the local default branch with the remote one (read with git ls-remote) and classifies every
    other local branch. A branch whose remote branch is gone is Merged when a merged pull request had
    exactly its commit as head, as after a squash merge with automatic head branch deletion.
    .PARAMETER Path
    Directories inside the working trees; the current directory by default.
    .PARAMETER Remote
    Remote pointing to the github.com repository; origin by default.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)][Alias('FullName')][ValidateNotNullOrEmpty()][string[]]$Path = '.',
        [ValidateNotNullOrEmpty()][string]$Remote = 'origin'
    )
    process { foreach ($item in $Path) { Read-GitHubDefaultBranchReport $item $Remote } }
}

function Invoke-GitHubDefaultBranchUpdate {
    <#
    .SYNOPSIS
    Updates local working trees after pull requests were merged: fetch, fast-forward the default branch, delete merged branches.
    .DESCRIPTION
    Fetches the remote with pruning, then fast-forwards the local default branch (or creates it). A local
    default branch with commits the remote does not have is never reset. Deletes only the Merged branches
    (see Get-GitHubDefaultBranchUpdate), after checking that they did not move since inspection; when the
    current branch is one of them, switches to the default branch first, provided there are no uncommitted
    changes.
    .PARAMETER Path
    Directories inside the working trees; the current directory by default.
    .PARAMETER Remote
    Remote pointing to the github.com repository; origin by default.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)][Alias('FullName')][ValidateNotNullOrEmpty()][string[]]$Path = '.',
        [ValidateNotNullOrEmpty()][string]$Remote = 'origin'
    )
    process {
        foreach ($item in $Path) {
            $report = Read-GitHubDefaultBranchReport $item $Remote
            if ($report.Decision -eq 'Error') { $report; continue }
            if ($PSCmdlet.ShouldProcess($report.Path, "Fetch $Remote, pruning deleted branches")) {
                $fetch = Invoke-GitCli @('fetch', '--prune', $Remote) $report.Path
                if (!$fetch.Success) {
                    $report.Result = 'Failed'; $report.Reason = "Fetch did not succeed ($($fetch.Outcome)); nothing changed. $($fetch.Diagnostic)"; $report; continue
                }
                # Follows a default branch renamed on GitHub; refs/remotes/<remote>/HEAD only
                $null = Invoke-GitCli @('remote', 'set-head', $Remote, '--auto') $report.Path
                $report = Read-GitHubDefaultBranchReport $item $Remote
                $report.Fetched = $true
                if ($report.Decision -eq 'Error') { $report; continue }
            }
            $directory = $report.Path; $default = $report.DefaultBranch
            $report.PreviousLocalSha = $report.LocalSha
            $update = $null; $success = 'NotAttempted'
            if ($report.Decision -eq 'UpToDate') { $report.Result = 'UpToDate' }
            elseif ($report.Decision -eq 'Missing') {
                if ($PSCmdlet.ShouldProcess($default, "Create the local branch at $($report.RemoteSha), tracking $Remote/$default")) {
                    $update = Invoke-GitCli @('branch', '--track', $default, "$Remote/$default") $directory; $success = 'Created'
                } else { $report.Result = 'NotApplied' }
            } elseif ($report.Decision -eq 'Behind') {
                if ($PSCmdlet.ShouldProcess($default, "Fast-forward from $($report.LocalSha) to $($report.RemoteSha)")) {
                    $update = if ($report.CurrentBranch -ceq $default) { Invoke-GitCli @('merge', '--ff-only', $report.RemoteSha) $directory }
                    else { Invoke-GitCli @('update-ref', '-m', "fast-forward to $Remote/$default", "refs/heads/$default", $report.RemoteSha, $report.LocalSha) $directory }
                    $success = 'FastForwarded'
                } else { $report.Result = 'NotApplied' }
            } elseif ($report.Decision -eq 'NotFetched') { $report.Result = 'NotApplied' }
            else {
                $report.Result = 'Kept'; $report.Reason = "$($report.Decision): the local branch has commits that $Remote/$default does not have; nothing changed."
            }
            if ($update) {
                $observed = Invoke-GitCli @('rev-parse', '--verify', '--quiet', "refs/heads/$default") $directory
                $report.LocalSha = if ($observed.Success) { $observed.Value.Trim() } else { $null }
                if (!$update.Success) { $report.Result = 'Failed'; $report.Reason = "Update did not succeed ($($update.Outcome)); no retry was attempted. $($update.Diagnostic)" }
                elseif ($report.LocalSha -ceq $report.RemoteSha) { $report.Result = $success }
                else { $report.Result = 'EffectUnconfirmed'; $report.Reason = 'Command accepted; the branch does not point to the remote commit.' }
            }
            foreach ($branch in $report.Branches) {
                if ($branch.Decision -ne 'Merged') { $branch.Result = 'Kept'; continue }
                $current = $branch.Name -ceq $report.CurrentBranch
                if ($current -and !$report.Clean) {
                    $branch.Result = 'Kept'; $branch.Reason = 'CurrentBranchHasChanges: commit or stash them, then run again.'; continue
                }
                $action = "Delete the local branch, merged by pull request #$($branch.PullRequest)"
                if ($current) { $action = "Switch to $default, then d$($action.Substring(1))" }
                if (!$PSCmdlet.ShouldProcess($branch.Name, $action)) { $branch.Result = 'NotApplied'; continue }
                if ($current) {
                    $switch = Invoke-GitCli @('switch', $default) $directory
                    if (!$switch.Success) { $branch.Result = 'Failed'; $branch.Reason = "Switch to $default did not succeed ($($switch.Outcome)). $($switch.Diagnostic)"; continue }
                    $report.CurrentBranch = $default
                }
                $before = Invoke-GitCli @('rev-parse', '--verify', '--quiet', "refs/heads/$($branch.Name)") $directory
                if (!$before.Success -or $before.Value.Trim() -cne $branch.Sha) {
                    $branch.Result = 'ChangedBeforeApply'; $branch.Reason = 'The branch moved after inspection; inspect again before deleting.'; continue
                }
                $delete = Invoke-GitCli @('branch', '-D', $branch.Name) $directory
                $gone = !(Invoke-GitCli @('rev-parse', '--verify', '--quiet', "refs/heads/$($branch.Name)") $directory).Success
                $branch.Result = if ($delete.Success -and $gone) { 'Deleted' } elseif ($gone) { 'EffectUnconfirmed' } else { 'Failed' }
                if ($branch.Result -ne 'Deleted') { $branch.Reason = "Deletion: $($delete.Outcome). $($delete.Diagnostic)" }
            }
            $report.ObservedAt = [DateTimeOffset]::UtcNow
            $report
        }
    }
}

function Invoke-GitHubPullRequestRebase {
    <#
    .SYNOPSIS
    Revalidates and rebases selected pull requests once each, continuing after individual failures.
    .PARAMETER All
    Selects all repositories containing the authenticated user's open pull requests; also the default.
    .PARAMETER Org
    Organization filters.
    .PARAMETER Repository
    Owner/name repository filters.
    .PARAMETER PullRequest
    Explicit public GitHub pull request URLs.
    .PARAMETER Ask
    Requires a y or n answer before each eligible rebase. Invalid answers are requested again.
    .PARAMETER Auto
    Executes eligible rebases without the additional y/n prompt; also the default.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium', DefaultParameterSetName = 'All')]
    param(
        [Parameter(ParameterSetName = 'All')][switch]$All,
        [Parameter(Mandatory, ParameterSetName = 'Org')][ValidateNotNullOrEmpty()][string[]]$Org,
        [Parameter(Mandatory, ParameterSetName = 'Repository')][ValidateNotNullOrEmpty()][string[]]$Repository,
        [Parameter(Mandatory, ParameterSetName = 'PullRequest')][ValidateNotNullOrEmpty()][string[]]$PullRequest,
        [switch]$Ask,
        [switch]$Auto
    )
    if ($Ask -and $Auto) { throw 'AskAndAutoAreMutuallyExclusive' }
    $session = Get-GitHubSession
    $identities = @(Find-GitHubPullRequests $session.Login $PSBoundParameters)
    foreach ($identity in $identities) {
        $report = Read-GitHubRebaseReport $identity $session
        if ($report.Decision -ne 'Eligible') { $report; continue }
        if (!$PSCmdlet.ShouldProcess($identity.Url, 'Rebase pull request onto its current base branch')) {
            $report.Result = 'NotApplied'; $report; continue
        }
        if ($Ask) {
            do {
                $answer = & $script:GitHubReadAnswer $identity.Url
                if ($null -eq $answer) { throw 'GitHubConfirmationInputUnavailable' }
                $answer = ([string]$answer).Trim().ToLowerInvariant()
            } while ($answer -notin @('y', 'n'))
            if ($answer -eq 'n') { $report.Result = 'Declined'; $report.Reason = 'Rebase declined by user.'; $report; continue }
        }
        $before = Read-GitHubRebaseReport $identity $session
        if ($before.Decision -ne 'Eligible') { $before; continue }
        if ($before.BaseBranch -cne $report.BaseBranch -or $before.HeadBranch -cne $report.HeadBranch -or $before.HeadRepository -cne $report.HeadRepository -or $before.HeadSha -cne $report.HeadSha -or $before.BaseSha -cne $report.BaseSha) {
            $before.Result = 'ChangedBeforeApply'; $before.Reason = 'References changed; inspect again before rebasing.'; $before; continue
        }
        $command = Invoke-GitHubCli -Arguments @('pr', 'update-branch', $identity.Url, '--rebase')
        $after = Read-GitHubRebaseReport $identity $session
        $after.PreviousHeadSha = $before.HeadSha; $after.CommandAccepted = $command.Success
        $after.EffectConfirmed = $after.Decision -ne 'Error' -and $after.HeadSha -ne $before.HeadSha
        if (!$command.Success) {
            $after.Result = if (!$command.Complete -or $command.Outcome -notin @('Success', 'Failed')) { 'EffectUnconfirmed' } else { 'Failed' }
            $after.Reason = "Rebase command did not succeed ($($command.Outcome)); no retry was attempted."
        } elseif (!$after.EffectConfirmed) {
            $after.Result = 'AcceptedUnconfirmed'; $after.Reason = 'Command accepted; branch update could not be confirmed.'
        } elseif ($after.BehindBy -eq 0) { $after.Result = 'Rebased' }
        else { $after.Result = 'UpdatedStillBehind'; $after.Reason = 'Head changed, but the current base is still ahead.' }
        $after
    }
}
