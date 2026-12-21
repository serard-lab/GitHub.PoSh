# FrenchExDev2.GitHub.Tests.PoSh

Offline companion for the sibling GitHub module. Run it through `../scripts/Invoke-WorkspaceTests.ps1`, which creates a visible local monitor and saves reports outside the checkout. Do not invoke production GitHub rebases as tests.

The fake gh process runs through real Quietly, journals exact argument vectors and returns deterministic JSON. Real Git scenarios build an independent upstream bare repository, fork bare repository and their working clones. Local rebase/push results are checked against Git parents, refs and file contents; conflict expectations are independently checked with Git. JSON scenarios additionally model server-only behavior such as review requirements and denied permissions.

Workspace import does not load the `Quietly.Git` companion. Only local Git fixtures load it lazily, immediately before their first native Git invocation; gh business operations require Core alone.

The regression corpus includes a stale PR base SHA hiding twelve upstream commits, three head commits, Unicode branch paths, forks, drafts, unknown mergeability, author restriction, pagination/deduplication, search ceilings, preflight reference changes, WhatIf, one-shot mutations, batch continuation, failed verification and timeout uncertainty.

Local update scenarios use a bare remote and a working clone after a squash merge of `develop` into `main` and the deletion of `develop` (SHA-1, and SHA-256 for one scenario). The configured remote URL stays `git@github.com:fixture-org/project.git`; `url.<base>.insteadOf` redirects Git to the bare repository, and the fake gh answers the closed pull request query. They check references, the current branch and file contents with Git, independently of the module: Get and WhatIf change no reference; a squash-merged current branch is deleted after a fast-forward of `main`; a branch changed after the merge, a branch without merged pull request, uncommitted changes, local commits on `main` and a branch moved during inspection are all kept.

Seed 346198 drives 4,000 policy property assertions and 1,000 malformed URL probes. The repository case parses the GitHub workflows and actions with powershell-yaml 0.4.12, parses their embedded `pwsh` blocks and checks the job graph (`mutation` needs `offline`) and the pinned tool steps.

The cases live in one named catalogue. `Invoke-GitHubFixtureTests` runs all of them for qualification; `Initialize-GitHubFixtureSession`, `Invoke-GitHubFixtureCase` and `Restore-GitHubFixtureSession` run them one at a time. The private fake transport, Git transport and prompt are restored after every session.

## Mutation testing (PSMutant)

Mutation testing is a separate campaign delegated to GitHub Actions: the `mutation` job runs `../scripts/Invoke-WorkspaceMutation.ps1`, which refuses to run elsewhere, with [PSMutant](https://github.com/Fortigi/PSMutant) 0.9.2 under Pester 6.3.0 from the checksum-pinned CI tool cache. PSMutant generates mutants from the AST of `FrenchExDev2.GitHub.PoSh/src/*.ps1`, splices each into a temporary sandbox copy, never into the checkout, and runs the covering Pester wrappers there.

- `pester/Protocol.Tests.ps1`, `RealGit.Tests.ps1`, `LocalUpdate.Tests.ps1` and `Properties.Tests.ps1` each wrap one suite of the catalogue: every `It` runs one named case against the sources next to it.
- `mutation/psmutant.config.json` maps each source file to the suites that execute it and enables the four default operators plus `ConditionForcing` and `ComparisonOperator`, which reach guards such as the author filter, the WhatIf checks, the merged-head check, the fast-forward-only rule, the branch lease and the uncommitted-changes check.
- The import case stays in qualification only: PSMutant reuses one runspace across mutants, where `Quietly.Git` is already loaded.
- Reports (JSON, SARIF of survivors, mutation-testing-elements) are saved in the run directory outside the checkout. A campaign that evaluates no mutant or leaves a file without mutants fails.
- The threshold is 100%: every mutant on a line the suites execute must be killed (a timeout counts as killed and is reported apart). A mutant that provably cannot change behaviour is declared with its reason in `equivalents`, or with a `# PSMutant-Equivalent: <original> -> <mutated>: <reason>` comment directly above its line; PSMutant fails the run if a declaration is ever killed or no longer matches. Mutants on lines no suite executes are left out of this score and counted in `totalMutationScore`.

PSMutant operators do not reproduce three semantic mutants of the former hand-written catalogue (merge instead of rebase, the stale PR base SHA, a repeated mutation); the cases that assert them remain in qualification. All generated Git repositories are owned temporary fixtures. No real GitHub credentials, real gh process or network business calls are used. These tests do not qualify the hosted GitHub service.
