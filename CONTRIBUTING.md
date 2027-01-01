# Contributing to Harnexit

Start with a task you can reproduce in a disposable workspace. For an unexpected result, [report a bug](https://github.com/moshekhorshidi/Harnexit/issues/new?template=bug.md). For a new workflow, [describe the use case](https://github.com/moshekhorshidi/Harnexit/issues/new?template=feature.md) before investing in a large change.

Report vulnerabilities privately using [SECURITY.md](SECURITY.md). Follow the [code of conduct](CODE_OF_CONDUCT.md) in issues, reviews and discussions.

## Set up a change

1. Fork the repository and create a focused branch from the latest `main`.
2. Follow the [source build instructions](README.md#run-from-a-checkout). Use synthetic files from `tests/fixtures/home` in a temporary directory for manual testing.
3. Add a regression test that demonstrates the behavior. Keep unrelated formatting and generated files out of the patch.

## Push and see results

From a clean feature branch, run `./scripts/push-check` after committing. It checks the source locally, pushes the current branch to origin and follows the GitHub check for that commit. It requires an authenticated GitHub CLI (`gh auth login`). It never commits, merges or publishes a release.

With plain `git push`, open [Quick checks](https://github.com/moshekhorshidi/Harnexit/actions/workflows/quick.yml) and click your commit. Each branch push checks Swift syntax, scripts, the formula and site links on Linux. Run `./scripts/quick-check` for the same feedback offline. This catches syntax errors but cannot type-check SwiftUI or run the app.

Open a PR for the full app tests when Mac source or build inputs change. Follow them in the PR checks or with `gh pr checks --watch`. A green quick check alone is insufficient for release.

## Run the checks

On macOS, use a Swift 6.1 or newer toolchain and Python 3.11 or newer. Run from the repository root.

Run `./scripts/check-app` for quick feedback. It checks formatting and site links, runs Swift tests and checks Finder and the CLI with a temporary bundle that is removed on exit.

To review the current change before deployment, run `./scripts/check-app --release` and open `build/Harnexit.app`. This is the only persistent app in the build directory. Quit any running Harnexit copy first so macOS opens the correct build. Neither check updates Applications or Homebrew.

- During development, use `./scripts/test-macos --filter renameByEditingHeader` to run one test. Check the reported count because Swift accepts filters that match zero tests.
- For site changes, run `python3 scripts/check-site`.
- Before shipping, use `./scripts/check-app --release` for an optimized build and follow the [release checks](docs/distribution.md).
- Run `git diff --check` before pushing.

Run `./scripts/test-container` with Docker and Compose for the Linux CLI. For changes to scanning, search, rendering or Git performance, compare the same profiles before and after using [the performance guide](docs/performance.md).

## What reviewers need

| Change | Evidence to include |
| --- | --- |
| Agent discovery | Link the vendor documentation. Test personal and project roots, shared destinations and linked entries. |
| Storage or sync | Test existing libraries, stale edits, interrupted writes and recovery. Explain what happens to permissions and backups. |
| Interface | Show light and dark appearances with synthetic data. Check keyboard access, VoiceOver labels and larger text. |
| Git or MCP | Use local test servers and disposable repositories. Include denied trust, timeouts and redacted failures. |

## Open a pull request

Explain the user-visible problem, the change and how to verify it. Record commands, outcomes and skipped checks. Update the guide or changelog when behavior changes. Remove personal paths, credentials and private configuration from logs, screenshots and fixtures. Wait for the checks triggered by your changes before merging.

## Which checks run

- **Security** scans every push and pull request.
- **Pages** checks site changes and publishes them from main. Documentation edits skip Mac builds.
- **Verify** tests and builds the Mac app when its source, tests or build inputs change. Pull requests reuse the test build. Main and manual runs check the optimized app. The README badge tracks this workflow.
- **Linux CLI** runs the container test for shared inventory code, CLI, package, fixture and container changes.
- **Homebrew** tests formula and installer pull requests on a clean Mac runner, including an upgrade from the previous stable version.
- **Mac compatibility** and **Verify source release** run for version tags. Mac compatibility also supports manual runs before tagging.
- **Performance** uploads a weekly baseline and supports manual benchmarks.

If GitHub reports that a Mac job never acquired a runner, select the same branch in Actions and run Verify or Homebrew on another available Mac runner. Confirm the commit matches before relying on that result. A manual run does not clear a required PR check.

## Check for secrets before pushing

Install Gitleaks 8.30.1 or newer. On macOS, run `brew install gitleaks`. If your checkout uses the default hooks directory and has no existing pre-push hook, install the reviewed hook from the repository root.

```sh
hook="$(git rev-parse --git-path hooks/pre-push)"
test ! -e "$hook" && install -m 755 .githooks/pre-push "$hook"
```

If you already use hooks, integrate the scan into your existing setup so both checks run. The hook scans the history and exported files of each outgoing commit tip. GitHub also runs **Secret scan** for pushes and pull requests. The remote check runs after upload. Keep the local check enabled and never commit real credentials, even temporarily. See [Security](SECURITY.md) for reporting and recovery.
