function Read-GitHubDefaultBranchReport {
    <#
    .SYNOPSIS
    Inspects a local working tree without changing it: the remote is read with ls-remote, merged pull requests through the REST API.
    .PARAMETER Path
    Any directory inside the working tree.
    .PARAMETER Remote
    Remote name.
    #>
    param([string]$Path, [string]$Remote)
    $report = New-GitHubDefaultBranchReport $Path $Remote
    try {
        $target = Resolve-GitHubLocalRepository $Path $Remote
        $report.Path = $target.Path; $report.RemoteUrl = $target.RemoteUrl; $report.Repository = $target.Repository
        $directory = $target.Path
        $sha = '[0-9a-f]{40}(?:[0-9a-f]{24})?'
        $symbolic = Get-GitValue @('ls-remote', '--symref', $Remote, 'HEAD') $directory
        if ($symbolic -notmatch '(?m)^ref: refs/heads/(\S+)\tHEAD\r?$') { throw 'RemoteDefaultBranchUnavailable' }
        $report.DefaultBranch = $Matches[1]
        $remoteHeads = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        foreach ($line in (Get-GitValue @('ls-remote', '--heads', $Remote) $directory) -split "`n") {
            if ($line -match "^($sha)\trefs/heads/(.+?)\r?$") { $remoteHeads[$Matches[2]] = $Matches[1] }
            elseif ($line.Trim()) { throw 'InvalidRemoteHeads' }
        }
        if (!$remoteHeads.ContainsKey($report.DefaultBranch)) { throw 'RemoteDefaultBranchMissing' }
        $report.RemoteSha = $remoteHeads[$report.DefaultBranch]
        $current = Invoke-GitCli @('symbolic-ref', '--quiet', '--short', 'HEAD') $directory
        $report.CurrentBranch = if ($current.Success) { $current.Value.Trim() } else { $null }
        $report.Clean = !(Get-GitValue @('status', '--porcelain=v1', '--untracked-files=no') $directory).Trim()
        $branches = [Collections.Generic.List[object]]::new()
        $format = '%(refname)%09%(objectname)%09%(upstream:remotename)%09%(upstream:remoteref)'
        foreach ($line in (Get-GitValue @('for-each-ref', "--format=$format", 'refs/heads') $directory) -split "`n") {
            if (!$line.Trim()) { continue }
            $fields = $line.TrimEnd("`r") -split "`t"
            if ($fields.Count -ne 4 -or !$fields[0].StartsWith('refs/heads/') -or $fields[1] -notmatch "^$sha$") { throw 'InvalidLocalBranches' }
            $name = $fields[0].Substring('refs/heads/'.Length)
            if ($name -ceq $report.DefaultBranch) { $report.LocalSha = $fields[1]; continue }
            $branch = New-GitHubLocalBranchReport $name $fields[1]
            $branch.UpstreamRemote = if ($fields[2]) { $fields[2] } else { $null }
            $branch.UpstreamBranch = if ($fields[3] -match '^refs/heads/(.+)$') { $Matches[1] } else { $null }
            if ($branch.UpstreamRemote -cne $Remote -or !$branch.UpstreamBranch) { $branch.Decision = 'NotTracked' }
            elseif ($remoteHeads.ContainsKey($branch.UpstreamBranch)) { $branch.Decision = 'Tracked' }
            else {
                $head = [Uri]::EscapeDataString("$($target.Owner):$($branch.UpstreamBranch)")
                $response = Invoke-GitHubCli -Arguments @('api', '--hostname', 'github.com', '--method', 'GET', "repos/$($target.Repository)/pulls?state=closed&head=$head&per_page=100") -Json
                if (!$response.Success) { throw "GitHubReadFailed: pull requests of $($branch.UpstreamBranch) ($($response.Outcome)) $($response.Diagnostic)" }
                $pulls = @($response.Value | Where-Object { $null -ne $_ })
                $branch.Decision = Get-GitHubLocalBranchDecision $branch.Sha $pulls
                $merged = @($pulls | Where-Object { $_.merged_at } | Sort-Object { $_.head.sha -cne $branch.Sha }, { -[long]$_.number })
                if ($merged.Count) {
                    $branch.PullRequest = [long]$merged[0].number; $branch.PullRequestUrl = $merged[0].html_url; $branch.MergedHeadSha = $merged[0].head.sha
                }
            }
            $branch.Reason = $branch.Decision
            $branches.Add($branch)
        }
        $report.Branches = $branches.ToArray()
        $known = Test-GitCondition @('rev-parse', '--verify', '--quiet', "$($report.RemoteSha)^{commit}") $directory
        $localIsAncestor = $false; $remoteIsAncestor = $false
        if ($report.LocalSha -and $known -and $report.LocalSha -cne $report.RemoteSha) {
            $localIsAncestor = Test-GitCondition @('merge-base', '--is-ancestor', $report.LocalSha, $report.RemoteSha) $directory
            $remoteIsAncestor = Test-GitCondition @('merge-base', '--is-ancestor', $report.RemoteSha, $report.LocalSha) $directory
        }
        $report.Decision = Get-GitHubDefaultBranchDecision $report.LocalSha $report.RemoteSha $known $localIsAncestor $remoteIsAncestor
        $report.Reason = $report.Decision
    } catch { $report.Decision = 'Error'; $report.Reason = $_.Exception.Message }
    $report.ObservedAt = [DateTimeOffset]::UtcNow
    return $report
}

function Read-GitHubRebaseReport {
    <#
    .SYNOPSIS
    Inspects immutable comparison endpoints using the current target branch, not PR base.sha.
    .PARAMETER Identity
    Validated pull request identity.
    .PARAMETER Session
    Authenticated account and CLI version.
    #>
    param($Identity, $Session)
    $report = New-GitHubRebaseReport $Identity
    $report.CliVersion = $Session.CliVersion
    try {
        for ($attempt = 0; $attempt -lt 3; $attempt++) {
            $pr = Get-GitHubApiValue "repos/$($Identity.Repository)/pulls/$($Identity.Number)"
            if ($pr.rebaseable -is [bool] -and $pr.mergeable -is [bool]) { break }
            if ($attempt -lt 2) { [void][Threading.Tasks.Task]::Delay($script:GitHubTransport.DelayMilliseconds).GetAwaiter().GetResult() }
        }
        if ($pr.base.repo.full_name -ine $Identity.Repository -or $pr.number -ne $Identity.Number) { throw 'GitHubIdentityMismatch' }
        $report.Author = $pr.user.login; $report.Title = $pr.title; $report.IsDraft = $pr.draft
        $report.BaseBranch = $pr.base.ref; $report.HeadBranch = $pr.head.ref
        $report.MetadataBaseSha = $pr.base.sha; $report.HeadSha = $pr.head.sha
        $report.HeadRepository = $pr.head.repo.full_name
        $report.Rebaseable = $pr.rebaseable; $report.Mergeable = $pr.mergeable; $report.MergeState = $pr.mergeable_state
        if ($report.HeadSha -notmatch '^[0-9a-f]{40}$') { throw 'InvalidGitHubHeadSha' }
        $branch = [Uri]::EscapeDataString($report.BaseBranch)
        $reference = Get-GitHubApiValue "repos/$($Identity.Repository)/git/ref/heads/$branch"
        $report.BaseSha = $reference.object.sha
        if ($report.BaseSha -notmatch '^[0-9a-f]{40}$' -or $reference.ref -cne "refs/heads/$($report.BaseBranch)") { throw 'InvalidGitHubBaseReference' }
        $comparison = Get-GitHubApiValue "repos/$($Identity.Repository)/compare/$($report.BaseSha)...$($report.HeadSha)"
        foreach ($key in @('ahead_by', 'behind_by')) {
            if (!$comparison.ContainsKey($key) -or $comparison[$key] -isnot [long] -and $comparison[$key] -isnot [int] -or $comparison[$key] -lt 0) { throw 'InvalidGitHubComparison' }
        }
        $report.AheadBy = $comparison.ahead_by; $report.BehindBy = $comparison.behind_by
        $details = Invoke-GitHubCli -Arguments @('pr', 'view', $Identity.Url, '--json', 'reviewDecision,statusCheckRollup') -Json
        if (!$details.Success -or $null -eq $details.Value) { throw 'GitHubReviewInspectionFailed' }
        $report.ReviewDecision = $details.Value.reviewDecision; $report.Checks = @($details.Value.statusCheckRollup)
        $report.Decision = Get-GitHubRebaseDecision $pr $Session.Login $comparison
        $report.Reason = $report.Decision
    } catch { $report.Decision = 'Error'; $report.Reason = $_.Exception.Message }
    $report.ObservedAt = [DateTimeOffset]::UtcNow
    return $report
}
