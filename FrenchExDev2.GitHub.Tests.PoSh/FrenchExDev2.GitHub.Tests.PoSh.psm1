#requires -Version 7.7
. (Join-Path $PSScriptRoot 'fixtures/Repositories.ps1')

function Assert-FixtureEqual {
    <#
    .SYNOPSIS
    Asserts independent expected values with a useful failure message.
    .PARAMETER Actual
    Observed value.
    .PARAMETER Expected
    Independent expected value.
    #>
    param($Actual, $Expected)
    if ($Actual -cne $Expected) { throw "Expected [$Expected], observed [$Actual]" }
}

function Set-FixtureScenario {
    <#
    .SYNOPSIS
    Creates a fresh fake-client state and injects only its process entrypoint.
    .PARAMETER Mode
    Deterministic response scenario.
    .PARAMETER Overrides
    Explicit additional fixture inputs.
    #>
    param([string]$Mode = 'Eligible', [hashtable]$Overrides = @{})
    $state = Get-Content (Join-Path $PSScriptRoot 'fixtures/regression.json') -Encoding utf8 -Raw | ConvertFrom-Json -AsHashtable
    $state.Mode = $Mode
    foreach ($key in $Overrides.Keys) { $state[$key] = $Overrides[$key] }
    $script:StatePath = Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N') + '.json')
    [void][IO.File]::WriteAllTextAsync($script:StatePath, ((ConvertTo-Json $state -Depth 15) -replace "`r`n", "`n") + "`n", [Text.UTF8Encoding]::new($false)).GetAwaiter().GetResult()
    & $script:Subject {
        param($runner, $fake, $path, $core)
        $script:GitHubTransport = @{ FilePath = $runner; Prefix = @('-File', $fake, '-StatePath', $path, '-CorePath', $core); Environment = @{}; DelayMilliseconds = 0; TimeoutSeconds = 30 }
        $script:GitHubReadAnswer = { throw 'UnexpectedInteractivePrompt' }
    } (Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })) (Join-Path $PSScriptRoot 'fixtures/Fake-Gh.ps1') $script:StatePath (Get-Module Quietly -ErrorAction Stop).Path
}

function Get-FixtureMutations {
    <# .SYNOPSIS
    Reads only this fixture's invocation journal and returns mutation argument vectors.
    #>
    if (!(Test-Path "$script:StatePath.calls.jsonl")) { return }
    foreach ($line in Get-Content "$script:StatePath.calls.jsonl" -Encoding utf8) {
        $vector = @(ConvertFrom-Json $line)
        if ($vector.Count -gt 1 -and $vector[0] -eq 'pr' -and $vector[1] -eq 'update-branch' -and $vector[-1] -ne '--help') { ,$vector }
    }
}

function Invoke-FixtureRebase {
    <#
    .SYNOPSIS
    Resolves the current module function so in-memory mutants cannot use stale exported bindings.
    .PARAMETER All
    Global author-filtered selection.
    .PARAMETER Org
    Organization filters.
    .PARAMETER Repository
    Repository filters.
    .PARAMETER PullRequest
    Explicit fixture URLs.
    .PARAMETER Ask
    Interactive fixture mode.
    .PARAMETER Auto
    Noninteractive fixture mode.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([switch]$All, [string[]]$Org, [string[]]$Repository, [string[]]$PullRequest, [switch]$Ask, [switch]$Auto)
    & $script:Subject { param($parameters) Invoke-GitHubPullRequestRebase @parameters } $PSBoundParameters
}

function Set-LocalSyncScenario {
    <#
    .SYNOPSIS
    Points the fake client and the Git transport at a local update fixture.
    .PARAMETER Fixture
    Result of New-GitHubLocalSyncFixture.
    .PARAMETER Mode
    Fake client mode.
    .PARAMETER ClosedPulls
    Closed pull requests by head label; by default develop merged by #7 at its pushed commit.
    #>
    param($Fixture, [string]$Mode = 'LocalSync', [hashtable]$ClosedPulls)
    if ($null -eq $ClosedPulls) {
        $ClosedPulls = @{ 'fixture-org:develop' = @(@{ number = 7; merged_at = '2026-12-20T23:25:15Z'; html_url = 'https://github.com/fixture-org/project/pull/7'; head = @{ sha = $Fixture.DevelopSha } }) }
    }
    Set-FixtureScenario $Mode @{ ClosedPulls = $ClosedPulls; LocalWork = $Fixture.LocalWork; GitEnvironment = $Fixture.GitEnvironment }
    & $script:Subject { param($environment) $script:GitTransport = @{ FilePath = 'git'; Prefix = @(); Environment = $environment; TimeoutSeconds = 60 } } $Fixture.GitEnvironment
}

function Invoke-FixtureDefaultBranchUpdate {
    <#
    .SYNOPSIS
    Resolves the current module function so in-memory mutants cannot use stale exported bindings.
    .PARAMETER Path
    Fixture working trees.
    .PARAMETER Remote
    Remote name.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$Path, [string]$Remote)
    & $script:Subject { param($parameters) Invoke-GitHubDefaultBranchUpdate @parameters } $PSBoundParameters
}

function Get-FixtureReferences {
    <#
    .SYNOPSIS
    Observes every reference of a fixture working tree independently of the module.
    .PARAMETER Fixture
    Result of New-GitHubLocalSyncFixture.
    #>
    param($Fixture)
    Invoke-FixtureGit @('-C', $Fixture.LocalWork, 'for-each-ref', '--format=%(refname) %(objectname)') $Fixture.GitEnvironment
}

function Get-GitHubFixtureCatalogue {
    <# .SYNOPSIS
    Builds every named case; blocks are bound to this module and read the session from module scope.
    #>
    $cases = [ordered]@{}
    $cases['workspace import does not load the Git companion'] = {
        Assert-FixtureEqual @(Get-Module Quietly.Git).Count 0
        Assert-FixtureEqual @(Get-Module Quietly).Count 1
        Assert-FixtureEqual @($script:Subject.ExportedFunctions.Keys).Count 4
    }
    $cases['stale metadata regression uses the live base SHA'] = {
        Set-FixtureScenario
        $r = Get-GitHubPullRequestRebase -PullRequest $script:FixtureUrl
        Assert-FixtureEqual $r.BehindBy 12; Assert-FixtureEqual $r.AheadBy 3
        Assert-FixtureEqual $r.BaseSha ('a' * 40); Assert-FixtureEqual $r.MetadataBaseSha ('b' * 40)
        Assert-FixtureEqual $r.Decision 'Eligible'; Assert-FixtureEqual $r.Author 'fixture-user'
        Assert-FixtureEqual $r.IsDraft $true; Assert-FixtureEqual $r.ReviewDecision 'REVIEW_REQUIRED'
        Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    $cases['WhatIf cannot mutate'] = {
        Set-FixtureScenario
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -WhatIf
        Assert-FixtureEqual $r.Result 'NotApplied'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    $cases['Ask accepts y after invalid answers'] = {
        Set-FixtureScenario
        & $script:Subject { $script:Answers = [Collections.Generic.Queue[string]]::new([string[]]@('invalid', '', 'Y')); $script:GitHubReadAnswer = { $script:Answers.Dequeue() } }
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -Ask
        Assert-FixtureEqual $r.Result 'Rebased'; Assert-FixtureEqual @(Get-FixtureMutations).Count 1
        Assert-FixtureEqual (& $script:Subject { $script:Answers.Count }) 0
    }
    $cases['Ask declines n without mutation'] = {
        Set-FixtureScenario
        & $script:Subject { $script:GitHubReadAnswer = { 'n' } }
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -Ask
        Assert-FixtureEqual $r.Result 'Declined'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    $cases['Ask with WhatIf never prompts'] = {
        Set-FixtureScenario
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -Ask -WhatIf
        Assert-FixtureEqual $r.Result 'NotApplied'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    $cases['Auto never prompts'] = {
        Set-FixtureScenario
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -Auto
        Assert-FixtureEqual $r.Result 'Rebased'; Assert-FixtureEqual @(Get-FixtureMutations).Count 1
    }
    $cases['Ask and Auto cannot be combined'] = {
        Set-FixtureScenario
        $message = ''
        try { $null = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -Ask -Auto } catch { $message = $_.Exception.Message }
        Assert-FixtureEqual $message 'AskAndAutoAreMutuallyExclusive'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    $cases['successful update uses rebase once and verifies the new head'] = {
        Set-FixtureScenario
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
        Assert-FixtureEqual $r.Result 'Rebased'; Assert-FixtureEqual $r.EffectConfirmed $true
        $commands = @(Get-FixtureMutations)
        Assert-FixtureEqual $commands.Count 1; Assert-FixtureEqual $commands[0][-1] '--rebase'
    }
    $cases['up to date branch is never mutated'] = {
        Set-FixtureScenario -Overrides @{ Behind = 0 }
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
        Assert-FixtureEqual $r.Decision 'UpToDate'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    foreach ($scenario in @('OtherAuthor', 'Closed', 'Conflict', 'Unknown', 'NotRebaseable')) {
        $cases["policy excludes $scenario"] = {
            param($scenario)
            Set-FixtureScenario $scenario
            $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
            $expected = @{ OtherAuthor = 'NotOwned'; Closed = 'Closed'; Conflict = 'Conflicts'; Unknown = 'Unknown'; NotRebaseable = 'NotRebaseable' }[$scenario]
            Assert-FixtureEqual $r.Decision $expected; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
            if ($scenario -eq 'Unknown') {
                $reads = @(Get-Content "$script:StatePath.calls.jsonl" -Encoding utf8 | Where-Object { $_ -match '/pulls/1"' })
                Assert-FixtureEqual $reads.Count 3
            }
        }
    }
    foreach ($scenario in @('Changed', 'TargetChanged', 'ClosedLater')) {
        $cases["preflight catches $scenario"] = {
            param($scenario)
            Set-FixtureScenario $scenario
            $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
            if ($scenario -eq 'ClosedLater') { Assert-FixtureEqual $r.Decision 'Closed' }
            else { Assert-FixtureEqual $r.Result 'ChangedBeforeApply' }
            Assert-FixtureEqual @(Get-FixtureMutations).Count 0
        }
    }
    foreach ($scenario in @('Incomplete', 'Malformed', 'Denied')) {
        $cases["discovery blocks $scenario"] = {
            param($scenario)
            Set-FixtureScenario $scenario
            $thrown = $false
            try { $null = Invoke-FixtureRebase -All -ErrorAction Stop } catch { $thrown = $true }
            Assert-FixtureEqual $thrown $true; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
        }
    }
    $cases['search ceiling blocks all mutations'] = {
        Set-FixtureScenario -Overrides @{ Count = 1001 }
        $thrown = $false
        try { $null = Invoke-FixtureRebase -All -ErrorAction Stop } catch { $thrown = $true }
        Assert-FixtureEqual $thrown $true; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
    }
    $cases['selection paginates and deduplicates overlapping results'] = {
        Set-FixtureScenario -Overrides @{ Count = 101 }
        $session = & $script:Subject { Get-GitHubSession }
        $identities = @(& $script:Subject { param($s) Find-GitHubPullRequests $s.Login @{ Org = @('one', 'two') } } $session)
        Assert-FixtureEqual $identities.Count 101
        $searches = @(Get-Content "$script:StatePath.calls.jsonl" -Encoding utf8 | Where-Object { $_ -match 'search/issues' })
        Assert-FixtureEqual $searches.Count 4
    }
    $cases['repository filter and authenticated author reach the search endpoint'] = {
        Set-FixtureScenario -Overrides @{ Count = 0 }
        Assert-FixtureEqual @(Get-GitHubPullRequestRebase -Repository fixture-org/project).Count 0
        $journal = Get-Content "$script:StatePath.calls.jsonl" -Encoding utf8 -Raw
        $decoded = [Uri]::UnescapeDataString($journal)
        if ($decoded -notmatch 'author:fixture-user repo:fixture-org/project') { throw 'MissingRepositoryAuthorFilter' }
    }
    $cases['failure does not retry and later pull requests continue'] = {
        Set-FixtureScenario 'BatchFail' @{ Count = 2 }
        $r = @(Invoke-FixtureRebase -All)
        Assert-FixtureEqual $r.Count 2; Assert-FixtureEqual $r[0].Result 'Failed'; Assert-FixtureEqual $r[1].Result 'Rebased'
        Assert-FixtureEqual @(Get-FixtureMutations).Count 2
    }
    $cases['failed mutation is attempted once'] = {
        Set-FixtureScenario 'Fail'
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
        Assert-FixtureEqual $r.Result 'Failed'; Assert-FixtureEqual @(Get-FixtureMutations).Count 1
    }
    $cases['verification failure preserves accepted but unconfirmed outcome'] = {
        Set-FixtureScenario 'VerifyFail'
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
        Assert-FixtureEqual $r.Result 'AcceptedUnconfirmed'; Assert-FixtureEqual $r.CommandAccepted $true
        Assert-FixtureEqual @(Get-FixtureMutations).Count 1
    }
    $cases['mutation timeout is not replayed'] = {
        Set-FixtureScenario 'MutationTimeout'
        & $script:Subject { $script:GitHubTransport.TimeoutSeconds = 3 }
        $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
        Assert-FixtureEqual $r.Result 'EffectUnconfirmed'; Assert-FixtureEqual @(Get-FixtureMutations).Count 1
    }
    foreach ($scenario in @('Diverged', 'Current', 'Conflict', 'Alternate')) {
        $cases["real upstream and fork: $scenario"] = {
            param($scenario)
            $fixture = New-GitHubRepositoryFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N'))) $scenario
            Set-FixtureScenario $(if ($scenario -eq 'Conflict') { 'Conflict' } else { 'Eligible' }) $fixture
            $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl
            $work = Join-Path $fixture.GitRoot 'fork-work'; $envGit = $fixture.GitEnvironment
            if ($scenario -in @('Diverged', 'Alternate')) {
                Assert-FixtureEqual $r.Result 'Rebased'
                $base = Invoke-FixtureGit @('--git-dir', (Join-Path $fixture.GitRoot 'upstream.git'), 'rev-parse', "refs/heads/$($fixture.BaseBranch)") $envGit
                $parent = Invoke-FixtureGit @('-C', $work, 'rev-parse', 'HEAD^') $envGit
                Assert-FixtureEqual $parent $base
                Assert-FixtureEqual ([IO.File]::ReadAllTextAsync((Join-Path $work 'feature.txt'), [Text.Encoding]::UTF8).GetAwaiter().GetResult()) "feature`n"
                Assert-FixtureEqual ([IO.File]::ReadAllTextAsync((Join-Path $work 'upstream.txt'), [Text.Encoding]::UTF8).GetAwaiter().GetResult()) "upstream`n"
                $remote = Invoke-FixtureGit @('--git-dir', (Join-Path $fixture.GitRoot 'fork.git'), 'rev-parse', 'refs/heads/topic/é-hover') $envGit
                Assert-FixtureEqual $remote $r.HeadSha
            } elseif ($scenario -eq 'Current') {
                Assert-FixtureEqual $r.Decision 'UpToDate'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
            } else {
                Assert-FixtureEqual $r.Decision 'Conflicts'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
                $null = Invoke-FixtureGit @('-C', $work, 'rebase', 'upstream/main') $envGit 1
                $unmerged = Invoke-FixtureGit @('-C', $work, 'ls-files', '-u') $envGit
                if ($unmerged -notmatch 'shared.txt') { throw 'ExpectedIndependentGitConflict' }
            }
        }
    }
    foreach ($scenario in @('RealTargetChanged', 'RealHeadChanged')) {
        $cases["real concurrent reference: $scenario"] = {
            param($scenario)
            $fixture = New-GitHubRepositoryFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N'))) 'Diverged'
            $upstream = Join-Path $fixture.GitRoot 'upstream.git'; $fork = Join-Path $fixture.GitRoot 'fork.git'
            $targetBefore = Invoke-FixtureGit @('--git-dir', $upstream, 'rev-parse', 'refs/heads/main') $fixture.GitEnvironment
            $headBefore = Invoke-FixtureGit @('--git-dir', $fork, 'rev-parse', 'refs/heads/topic/é-hover') $fixture.GitEnvironment
            Set-FixtureScenario $scenario $fixture
            $r = Invoke-FixtureRebase -PullRequest $script:FixtureUrl -Auto
            Assert-FixtureEqual $r.Result 'ChangedBeforeApply'; Assert-FixtureEqual @(Get-FixtureMutations).Count 0
            $targetAfter = Invoke-FixtureGit @('--git-dir', $upstream, 'rev-parse', 'refs/heads/main') $fixture.GitEnvironment
            $headAfter = Invoke-FixtureGit @('--git-dir', $fork, 'rev-parse', 'refs/heads/topic/é-hover') $fixture.GitEnvironment
            if ($scenario -eq 'RealTargetChanged') {
                Assert-FixtureEqual ($targetAfter -ne $targetBefore) $true; Assert-FixtureEqual $headAfter $headBefore
            } else {
                Assert-FixtureEqual ($headAfter -ne $headBefore) $true; Assert-FixtureEqual $targetAfter $targetBefore
            }
        }
    }
    $cases['local update: Get reads without changing references'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        Set-LocalSyncScenario $fixture
        $before = Get-FixtureReferences $fixture
        $r = Get-GitHubDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Repository 'fixture-org/project'; Assert-FixtureEqual $r.DefaultBranch 'main'
        Assert-FixtureEqual $r.RemoteSha $fixture.MainSha; Assert-FixtureEqual $r.Decision 'NotFetched'
        Assert-FixtureEqual @($r.Branches).Count 1; Assert-FixtureEqual $r.Branches[0].Decision 'Merged'
        Assert-FixtureEqual $r.Branches[0].PullRequest ([long]7); Assert-FixtureEqual $r.Branches[0].MergedHeadSha $fixture.DevelopSha
        Assert-FixtureEqual (Get-FixtureReferences $fixture) $before
    }
    $cases['local update: WhatIf changes no reference'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        Set-LocalSyncScenario $fixture
        $before = Get-FixtureReferences $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork -WhatIf
        Assert-FixtureEqual $r.Result 'NotApplied'; Assert-FixtureEqual $r.Branches[0].Result 'NotApplied'
        Assert-FixtureEqual (Get-FixtureReferences $fixture) $before
    }
    $cases['local update: squash-merged current branch is deleted after main is fast-forwarded'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        Set-LocalSyncScenario $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Fetched $true; Assert-FixtureEqual $r.Result 'FastForwarded'; Assert-FixtureEqual $r.Branches[0].Result 'Deleted'
        $envGit = $fixture.GitEnvironment; $work = $fixture.LocalWork
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $work, 'rev-parse', 'refs/heads/main') $envGit) $fixture.MainSha
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $work, 'symbolic-ref', '--short', 'HEAD') $envGit) 'main'
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $work, 'for-each-ref', 'refs/heads/develop', 'refs/remotes/origin/develop') $envGit) ''
        Assert-FixtureEqual ([IO.File]::ReadAllTextAsync((Join-Path $work 'feature.txt'), [Text.Encoding]::UTF8).GetAwaiter().GetResult()) "feature`n"
        $again = Invoke-FixtureDefaultBranchUpdate -Path $work
        Assert-FixtureEqual $again.Result 'UpToDate'; Assert-FixtureEqual @($again.Branches).Count 0
    }
    $cases['local update: branch changed after merge is kept'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        $null = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'commit', '--allow-empty', '-m', 'Work after the merge') $fixture.GitEnvironment
        $local = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/develop') $fixture.GitEnvironment
        Set-LocalSyncScenario $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Branches[0].Decision 'ChangedAfterMerge'; Assert-FixtureEqual $r.Branches[0].Result 'Kept'
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/develop') $fixture.GitEnvironment) $local
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/main') $fixture.GitEnvironment) $fixture.MainSha
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'symbolic-ref', '--short', 'HEAD') $fixture.GitEnvironment) 'develop'
    }
    $cases['local update: gone branch without merged pull request is kept'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        Set-LocalSyncScenario $fixture -ClosedPulls @{ 'fixture-org:develop' = @(@{ number = 8; merged_at = $null; html_url = 'https://github.com/fixture-org/project/pull/8'; head = @{ sha = $fixture.DevelopSha } }) }
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Branches[0].Decision 'NotMerged'; Assert-FixtureEqual $r.Branches[0].Result 'Kept'
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/develop') $fixture.GitEnvironment) $fixture.DevelopSha
    }
    $cases['local update: uncommitted changes keep the current branch'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        [void][IO.File]::WriteAllTextAsync((Join-Path $fixture.LocalWork 'feature.txt'), "work in progress`n", [Text.UTF8Encoding]::new($false)).GetAwaiter().GetResult()
        Set-LocalSyncScenario $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Result 'FastForwarded'; Assert-FixtureEqual $r.Branches[0].Result 'Kept'
        Assert-FixtureEqual $r.Branches[0].Reason.StartsWith('CurrentBranchHasChanges') $true
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'symbolic-ref', '--short', 'HEAD') $fixture.GitEnvironment) 'develop'
        Assert-FixtureEqual ([IO.File]::ReadAllTextAsync((Join-Path $fixture.LocalWork 'feature.txt'), [Text.Encoding]::UTF8).GetAwaiter().GetResult()) "work in progress`n"
    }
    $cases['local update: local commits on main are never reset'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        $null = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'switch', 'main') $fixture.GitEnvironment
        $null = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'commit', '--allow-empty', '-m', 'Local only') $fixture.GitEnvironment
        $local = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/main') $fixture.GitEnvironment
        Set-LocalSyncScenario $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Decision 'Diverged'; Assert-FixtureEqual $r.Result 'Kept'
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/main') $fixture.GitEnvironment) $local
        Assert-FixtureEqual $r.Branches[0].Result 'Deleted'
    }
    $cases['local update: branch moved after inspection is not deleted'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        Set-LocalSyncScenario $fixture 'LocalSyncMoved'
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $r.Branches[0].Decision 'Merged'; Assert-FixtureEqual $r.Branches[0].Result 'ChangedBeforeApply'
        $moved = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', 'refs/heads/develop^') $fixture.GitEnvironment
        Assert-FixtureEqual $moved $fixture.DevelopSha
    }
    $cases['local update: SHA-256 repository without a local main'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N'))) 'sha256'
        $null = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'branch', '-D', 'main') $fixture.GitEnvironment
        Set-LocalSyncScenario $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork
        Assert-FixtureEqual $fixture.MainSha.Length 64
        Assert-FixtureEqual $r.Result 'Created'; Assert-FixtureEqual $r.Branches[0].Result 'Deleted'
        Assert-FixtureEqual (Invoke-FixtureGit @('-C', $fixture.LocalWork, 'rev-parse', '--abbrev-ref', 'main@{upstream}') $fixture.GitEnvironment) 'origin/main'
    }
    $cases['local update: non-GitHub remote is rejected'] = {
        $fixture = New-GitHubLocalSyncFixture (Join-Path $script:RunDirectory ([guid]::NewGuid().ToString('N')))
        $null = Invoke-FixtureGit @('-C', $fixture.LocalWork, 'remote', 'add', 'mirror', 'https://example.invalid/fixture-org/project.git') $fixture.GitEnvironment
        Set-LocalSyncScenario $fixture
        $before = Get-FixtureReferences $fixture
        $r = Invoke-FixtureDefaultBranchUpdate -Path $fixture.LocalWork -Remote mirror
        Assert-FixtureEqual $r.Decision 'Error'; Assert-FixtureEqual $r.Reason.StartsWith('NotAGitHubRemote') $true
        Assert-FixtureEqual (Get-FixtureReferences $fixture) $before
        Assert-FixtureEqual (Test-Path "$script:StatePath.calls.jsonl") $false
    }
    $cases['generated policy properties and malformed identity fuzzing seed 346198'] = {
        $random = [Random]::new(346198)
        & $script:Subject {
            param($random)
            $campaign = [Diagnostics.Stopwatch]::StartNew()
            for ($i = 0; $i -lt 1000; $i++) {
                if ($campaign.Elapsed.TotalSeconds -gt 300) { throw 'PropertyFuzzCampaignTimeout' }
                $behind = $random.Next(1, 10000); $ahead = $random.Next(0, 10000)
                $pr = @{ user = @{ login = 'fixture-user' }; state = 'open'; mergeable = $true; rebaseable = $true }
                $comparison = @{ behind_by = $behind; ahead_by = $ahead }
                if ((Get-GitHubRebaseDecision $pr 'fixture-user' $comparison) -ne 'Eligible') { throw "GeneratedEligibleInvariant:$i" }
                if ((Get-GitHubRebaseDecision $pr 'someone-else' $comparison) -ne 'NotOwned') { throw "GeneratedAuthorInvariant:$i" }
                $comparison.behind_by = 0
                if ((Get-GitHubRebaseDecision $pr 'fixture-user' $comparison) -ne 'UpToDate') { throw "GeneratedCurrentInvariant:$i" }
                $comparison.behind_by = $behind; $pr.mergeable = $false
                if ((Get-GitHubRebaseDecision $pr 'fixture-user' $comparison) -ne 'Conflicts') { throw "GeneratedConflictInvariant:$i" }
                $bad = "https://github.com/org/repo/pull/$($random.Next(1, 999999));$([char]$random.Next(33, 127))"
                $rejected = $false
                try { $null = ConvertTo-GitHubPullRequestIdentity $bad } catch { $rejected = $true }
                if (!$rejected) { throw "FuzzIdentityAccepted:$i" }
            }
        } $random
        $script:Properties = 4000; $script:FuzzExecutions = 1000
    }
    $cases['repository: workflows and actions parse with powershell-yaml'] = {
        if (!(Get-Module -ListAvailable powershell-yaml | Where-Object { $_.Version -eq [version]'0.4.12' })) { throw 'PowerShellYamlMissing: Install-PSResource powershell-yaml -Version 0.4.12 -Scope CurrentUser' }
        Import-Module powershell-yaml -RequiredVersion 0.4.12 -ErrorAction Stop
        $root = Split-Path $PSScriptRoot -Parent
        $files = @(Get-ChildItem (Join-Path $root '.github') -Recurse -File -Include *.yml, *.yaml)
        Assert-FixtureEqual ($files.Count -ge 4) $true
        $documents = @{}
        foreach ($file in $files) {
            $relative = [IO.Path]::GetRelativePath($root, $file.FullName).Replace('\', '/')
            $document = Get-Content -LiteralPath $file.FullName -Raw -Encoding utf8 | ConvertFrom-Yaml -Ordered
            $documents[$relative] = $document
            $steps = if ($document.Contains('runs')) { @($document.runs.steps) } else { @($document.jobs.Values | Where-Object { $_.Contains('steps') } | ForEach-Object { $_.steps }) }
            foreach ($step in $steps) {
                if (!$step.Contains('run')) { continue }
                Assert-FixtureEqual $step.shell 'pwsh'
                $errors = $null; $null = [Management.Automation.Language.Parser]::ParseInput($step.run, [ref]$null, [ref]$errors)
                if ($errors.Count) { throw "EmbeddedPowerShellInvalid: $relative / $($step.name): $($errors[0].Message)" }
            }
        }
        $qualification = $documents['.github/workflows/qualification.yml']
        Assert-FixtureEqual (@($qualification.jobs.Keys) -join ',') 'offline,mutation'
        Assert-FixtureEqual $qualification.jobs.mutation.needs 'offline'
        foreach ($caller in @('.github/workflows/module-ci.yml', '.github/workflows/tests-ci.yml')) { Assert-FixtureEqual $documents[$caller].jobs.qualify.uses './.github/workflows/qualification.yml' }
        $prepare = @($documents['.github/actions/prepare-workspace/action.yml'].runs.steps | ForEach-Object { $_.name })
        foreach ($required in @('Prepare the pinned powershell-yaml', 'Prepare the pinned Pester and PSMutant')) { Assert-FixtureEqual ($prepare -contains $required) $true }
    }
    return $cases
}

function Get-GitHubFixtureSuite {
    <#
    .SYNOPSIS
    Classifies a case into the suite whose Pester file runs it.
    .PARAMETER Name
    Case name.
    #>
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -ceq 'workspace import does not load the Git companion') { return 'Import' }
    if ($Name.StartsWith('generated policy properties', [StringComparison]::Ordinal)) { return 'Properties' }
    if ($Name.StartsWith('real ', [StringComparison]::Ordinal)) { return 'RealGit' }
    if ($Name.StartsWith('local update:', [StringComparison]::Ordinal)) { return 'LocalUpdate' }
    if ($Name.StartsWith('repository:', [StringComparison]::Ordinal)) { return 'Repository' }
    return 'Protocol'
}

function Get-GitHubFixtureCaseName {
    <#
    .SYNOPSIS
    Lists case names in execution order, optionally restricted to one suite.
    .PARAMETER Suite
    Import, Protocol, RealGit, LocalUpdate, Properties or Repository.
    #>
    param([ValidateSet('Import', 'Protocol', 'RealGit', 'LocalUpdate', 'Properties', 'Repository')][string]$Suite)
    foreach ($name in (Get-GitHubFixtureCatalogue).Keys) {
        if (!$Suite -or (Get-GitHubFixtureSuite $name) -ceq $Suite) { $name }
    }
}

function Initialize-GitHubFixtureSession {
    <#
    .SYNOPSIS
    Binds the cases to the loaded business module and an owned report directory, saving its injectable state.
    .PARAMETER RunDirectory
    Owned temporary directory outside the checkout.
    #>
    param([Parameter(Mandatory)][string]$RunDirectory)
    $script:RunDirectory = $RunDirectory
    $script:Subject = Get-Module FrenchExDev2.GitHub.PoSh -ErrorAction Stop
    $script:FixtureUrl = 'https://github.com/fixture-org/project/pull/1'
    $script:OriginalTransport = & $script:Subject { $script:GitHubTransport }
    $script:OriginalGitTransport = & $script:Subject { $script:GitTransport }
    $script:OriginalPrompt = & $script:Subject { $script:GitHubReadAnswer }
    $script:Properties = 0; $script:FuzzExecutions = 0
    $script:Cases = Get-GitHubFixtureCatalogue
}

function Restore-GitHubFixtureSession {
    <# .SYNOPSIS
    Restores the business module transports and prompt saved by Initialize-GitHubFixtureSession.
    #>
    if (!$script:Subject) { return }
    & $script:Subject { param($original) $script:GitHubTransport = $original } $script:OriginalTransport
    & $script:Subject { param($original) $script:GitTransport = $original } $script:OriginalGitTransport
    & $script:Subject { param($original) $script:GitHubReadAnswer = $original } $script:OriginalPrompt
}

function Invoke-GitHubFixtureCase {
    <#
    .SYNOPSIS
    Runs one named case; throws its first failed independent assertion.
    .PARAMETER Name
    Case name from Get-GitHubFixtureCaseName.
    #>
    param([Parameter(Mandatory)][string]$Name)
    if (!$script:Cases) { throw 'FixtureSessionNotInitialized' }
    if (!$script:Cases.Contains($Name)) { throw "UnknownFixtureCase: $Name" }
    & $script:Cases[$Name] (($Name -split ' ')[-1]) | Out-Null
}

function Invoke-GitHubFixtureTests {
    <#
    .SYNOPSIS
    Runs every isolated protocol, local Git, generated property and fuzz case; mutation testing is separate (PSMutant).
    .PARAMETER RunDirectory
    Owned temporary report directory.
    .PARAMETER OnProgress
    Receives each saved case result.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RunDirectory, [scriptblock]$OnProgress)
    Initialize-GitHubFixtureSession -RunDirectory $RunDirectory
    $results = [Collections.Generic.List[object]]::new()
    try {
        foreach ($name in $script:Cases.Keys) {
            $timer = [Diagnostics.Stopwatch]::StartNew(); $errorText = $null
            try { Invoke-GitHubFixtureCase -Name $name } catch { $errorText = $_.ToString() + "`n" + $_.ScriptStackTrace }
            $case = [pscustomobject]@{ Name = $name; Suite = (Get-GitHubFixtureSuite $name); Passed = !$errorText; Error = $errorText; DurationSeconds = $timer.Elapsed.TotalSeconds }
            $results.Add($case)
            if ($OnProgress) { & $OnProgress $case }
        }
        [pscustomobject]@{ Cases = $results.ToArray(); Properties = $script:Properties; FuzzExecutions = $script:FuzzExecutions; Seed = 346198 }
    } finally { Restore-GitHubFixtureSession }
}
Export-ModuleMember -Function Invoke-GitHubFixtureTests, Get-GitHubFixtureCaseName, Initialize-GitHubFixtureSession, Invoke-GitHubFixtureCase, Restore-GitHubFixtureSession
