# GitHubEcosystem

See [WHY.md](WHY.md) for the contribution-history policy, practical costs, and the decision to delegate rebasing to GitHub.

PowerShell Core 7.7+ workspace for inspecting and rebasing **your own open GitHub pull requests**, and for updating local clones once pull requests are merged, through GitHub CLI and Quietly >= 0.2.0.

The business project `FrenchExDev2.GitHub.PoSh` and its companion `FrenchExDev2.GitHub.Tests.PoSh` are direct siblings. This directory is the single Git root. Quietly remains a separate dependency, not a copied engine.

```powershell
./scripts/Import-Workspace.ps1
Get-GitHubPullRequestRebase -All
Get-GitHubPullRequestRebase -Org microsoft
Get-GitHubPullRequestRebase -Repository microsoft/vscode,PowerShell/PowerShell
Get-GitHubPullRequestRebase -PullRequest https://github.com/microsoft/vscode/pull/346198
Invoke-GitHubPullRequestRebase -Org microsoft -WhatIf
Invoke-GitHubPullRequestRebase -Repository microsoft/vscode
Invoke-GitHubPullRequestRebase -All -Ask
Invoke-GitHubPullRequestRebase -All -Auto
Get-GitHubDefaultBranchUpdate -Path C:\code\SErardLab.PoSh
Invoke-GitHubDefaultBranchUpdate -Path C:\code\SErardLab.PoSh -WhatIf
Get-ChildItem C:\code -Directory | Invoke-GitHubDefaultBranchUpdate
```

`-All` is also the default: all repositories containing your open PRs, including forks and drafts. Selection parameters are mutually exclusive; organization, repository and URL filters accept arrays. An explicit URL never bypasses author or lifecycle checks. Only github.com is supported in this initial version. Authenticate separately with GitHub CLI; imports never launch commands or log in.

Invoke accepts mutually exclusive `-Ask` and `-Auto`. Ask requires `y` or `n` for each eligible PR, repeats invalid answers, and skips a declined PR. Auto does not ask; it is also the default when neither mode is supplied. `-WhatIf` never asks or mutates. Standard explicit `-Confirm` remains supported in either mode.

Get returns typed objects. Invoke revalidates every candidate, applies `ShouldProcess`, issues exactly one `gh pr update-branch <url> --rebase`, and observes the result. It never clones production repositories, resolves conflicts locally, substitutes a merge, or retries a mutation. Individual failures do not stop later PRs. Discovery failure stops the batch before its first mutation.

The current base reference is resolved independently from PR metadata. Its immutable SHA is compared to the PR head SHA: a stale `base.sha` must not hide divergence. Review requirements and CI results are reported separately and do not themselves prohibit rebase. The CLI still enforces server permissions and branch rules.

GitHub performs the rebase and branch update on the server. The module does not run a local Git push, so it does not use `--force-with-lease`; that Git push flag is not supported by `gh pr update-branch`. Server-side update handling belongs to GitHub, while the module revalidates its observations and reports the outcome.

Results include repository, number, URL, author, branches, observed SHAs/time, ahead/behind counts, mergeability, rebasability, review/CI, decision, result, reason, previous head and command acceptance. `Eligible` is a diagnostic, not a reservation of server state. Revalidation narrows but cannot eliminate the race between inspection and GitHub mutation. A changed head alone cannot prove which external actor moved it. An interrupted mutation has an unconfirmed effect and must not be replayed automatically.

After a pull request is merged (squash merges included, with the head branch deleted by GitHub), `Invoke-GitHubDefaultBranchUpdate` brings a local clone back to the default branch: `git fetch --prune`, a fast-forward of the local default branch, then deletion of the local branches whose merged pull request had exactly their commit as head. It works on the local clone because that is where the stale branches live; it never pushes, never resets a default branch with local commits, never discards uncommitted changes, and keeps any branch that moved after inspection. `Get-GitHubDefaultBranchUpdate` reports the same decisions without changing anything.

Search is paginated up to GitHub's 1,000-result search ceiling. Incomplete search, a changing total or truncated response fails explicitly; narrow the scope instead of treating a partial set as complete. Responses are bounded to four million characters per stream and request, not silently truncated. Unknown rebasability is observed at most three times, one second apart.

## Offline qualification

Quietly is loaded by module name (`Import-Module Quietly`, and `Quietly.Git` for local Git fixtures). Each directory that directly contains one of those module folders must be on `PSModulePath`; PowerShell does not search below that first level. For a local Quietly checkout, the module folders are `src/Core/src/Quietly` and `src/Git/src/Quietly.Git`:

```powershell
$env:PSModulePath = 'C:\code\QuietCli.PoSh\src\Core\src;C:\code\QuietCli.PoSh\src\Git\src;' + $env:PSModulePath
./scripts/Invoke-WorkspaceTests.ps1
```

The repository case parses every workflow and action under `.github` with powershell-yaml 0.4.12 (`Install-PSResource powershell-yaml -Version 0.4.12 -Scope CurrentUser` once; CI prepares it checksum-pinned) and every embedded `pwsh` block with the PowerShell parser.

The worker and the fake gh child process inherit `PSModulePath`. The fake gh process checks that it resolved the same Core file as the worker. The run summary records the resolved Core version, path and manifest SHA-256.

The launcher prints the temporary report location and monitor reopening command. The dedicated local monitor identifies both projects, follows resizing, reports elapsed duration and counters, and closes after a saved terminal result. The whole run is limited to fifteen minutes and does not include mutation testing.

## Mutation testing

Mutation testing is delegated to GitHub Actions: the `mutation` job of `.github/workflows/qualification.yml` runs `scripts/Invoke-WorkspaceMutation.ps1` on Windows and Linux once both offline legs pass, and uploads the reports as `github-mutation-<os>` artifacts. The script refuses to run outside GitHub Actions. PSMutant mutates `FrenchExDev2.GitHub.PoSh/src` in a temporary sandbox and runs the Pester wrappers of the companion against each mutant. See the companion README for the configuration and its limits.

The reusable CI workflow prepares Windows and Linux runs through the `.github/actions/prepare-workspace` composite action: it checks out `serard-lab/Quietly` on `main` by default, records the exact commit in the job summary, requires the `Quietly` module layout, then prepares the pinned PowerShell 7.7 host, the Quietly build, checksum-pinned powershell-yaml 0.4.12 and, for the mutation job, the checksum-pinned Pester 6.3.0 and PSMutant 0.9.2 from Quietly's test-tool cache. The `quietly_revision` workflow input, else the repository variable `QUIETLY_REVISION`, selects another branch or a 40-character commit to qualify against; a branch is a moving reference, so only the recorded commit identifies what was qualified. The `offline` job runs the qualification; the `mutation` job runs the PSMutant campaign once both offline legs pass. No dependency publication or push is performed here.

Fixtures combine JSON responses, a fake gh process through the real Quietly engine, and two real local bare repositories with working clones. They use no GitHub account or network business request. They validate decisions, argument vectors and observable Git effects, **not GitHub's hosted rebase implementation**. See the companion README for the scenario and campaign scope.

## Sources and compatibility

Official contracts: [gh api](https://cli.github.com/manual/gh_api), [gh pr view](https://cli.github.com/manual/gh_pr_view), [gh pr update-branch](https://cli.github.com/manual/gh_pr_update-branch), [REST comparisons](https://docs.github.com/en/rest/commits/commits#compare-two-commits), [REST search](https://docs.github.com/en/rest/search/search#search-issues-and-pull-requests).

Required CLI capabilities are checked at invocation: version, update-branch help and `--rebase`. Runtime reports include the observed CLI version; fixture version strings are simulated and are not native-version qualification. PowerShell/Linux and additional CLI versions require their own evidence.

Installed help and capability inspection during development used gh 2.103.3 (2026-10-26) and Git 2.56.0.windows.3. No production PR was mutated for qualification.

Monitoring helpers are adapted from the sibling Quietly workspace (`scripts/Watch-Tests.ps1` and `scripts/Monitor.Time.ps1`); their original attribution/license is preserved in `THIRD_PARTY_NOTICES.md` and `LICENSE`. No Quietly engine source or binaries are included.
