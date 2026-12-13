# Self-hosted CI on a Mac mini

How to run GitHub Actions for macOS and iOS repos on a Mac mini you own, instead of GitHub's hosted Macs. Use it for any **private** repo whose CI needs Xcode.

## Why

- **Hosted Macs queue or never start.** When GitHub is short of macOS arm64 capacity, jobs wait 15 minutes and are cancelled with *"The job was not acquired by Runner of type hosted even after multiple attempts"*. That can go on for hours.
- **They're expensive.** On private repos, hosted macOS minutes count ten times against the Actions allowance.
- **They lag behind Xcode.** Hosted images ship new Xcode versions late, which forces `#if compiler(...)` guards around new SDK APIs. Your own Mac runs the Xcode you develop with.

A runner on an always-on Mac mini starts jobs within seconds, costs nothing, and uses your Xcode.

## Security model (read first)

A runner executes whatever a pull request's workflow and code tell it to. So:

- **Private repos only.** Never attach a self-hosted runner to a public repo, because anyone can open a pull request there. The setup script refuses public repos.
- **A dedicated Standard user, `ci`.** The runner runs as `ci`, never as your account.
  - `ci` has **no admin rights**.
  - `ci` has **no Apple Account or iCloud**.
  - `ci` has **no signing identities** and **no App Store Connect key**.
  Your release signing keys stay in your own login keychain, out of the runner's reach.
- **A guard on the Mac refuses public repos.** Every runner gets a job-started hook, `/Users/ci/actions-runners/hooks/refuse-public-repo.sh`. It reads the repository's visibility from GitHub's event payload and fails the job before any step runs if the repo is public. It's owned by root, and the runner user can't write to it, so neither a job nor a pull request that edits the workflow can switch it off. If a repo is made public and nobody remembers to move its CI, jobs fail loudly instead of running strangers' code.
- **CI workflows get no secrets.** Use `permissions: contents: read`. Releases (TestFlight, notarization) stay as local scripts run from your account, not CI jobs on this runner.

## How it's set up

- **One runner per repo.** On a personal account, runners attach to a single repository. A GitHub organization can share one runner across all its repos, but that means moving repos into it.
  - Several runners can live side by side on one Mac. Each gets its own folder (`/Users/ci/actions-runners/<repo>`) and its own service.
  - They all share the same `ci` user, Xcode, Homebrew tools and caches.
- **A LaunchAgent in `ci`'s logged-in session.** The runner runs as `ci` inside a real login session (`gui/<uid>` with `LimitLoadToSessionType = Aqua`).
  - **Why not a LaunchDaemon:** `xcodebuild test` for app-hosted macOS tests and iOS Simulator tests needs `testmanagerd`, which only exists in a logged-in user's session. Under a LaunchDaemon, Swift package tests and plain builds work, but app tests fail with *"Failed to establish communication with the test runner … com.apple.testmanagerd.control"*. If your workflow pipes `make … | tee` without `pipefail` (see below), that failure is hidden and CI shows green.
  - The plist is at `/Users/ci/Library/LaunchAgents/actions.runner.<owner>-<repo>.<name>.plist`.
  - Logs are in `/Users/ci/Library/Logs/<label>/`.
  - **`ci` must be logged in.**
    - **Dedicated CI Mac:** set automatic login to `ci`, so it comes back by itself after a restart.
    - **Shared Mac:** another user auto-logs in. After a restart, log `ci` in once with fast user switching (screen sharing or Splashtop works), then switch back without logging out. Until then the runner is offline, and the hosted fallback applies.
- **Labels.** Every runner gets `self-hosted, macOS, ARM64`, plus the repo name as a label, so a workflow can't accidentally land on another repo's runner.
- **A fallback to hosted Macs.** Workflows read their runner from a repository variable, so switching to GitHub's Macs while the mini is offline needs no code change.

## One-time setup on the Mac

1. **Always on:** in System Settings › Energy, turn off sleep and turn on **Start up automatically after a power failure**. FileVault should be off, or the Mac can't boot unattended.
2. **Create the `ci` user:** System Settings › Users & Groups › **Add User…** › **Standard**. Give it a strong password and save it in your password manager. **Log in as `ci` once** (fast user switching), skip the Apple Account and Siri setup, then switch back without logging out. On a dedicated CI Mac, turn on automatic login for `ci`.
3. **Tools available to all users:** Xcode in `/Applications/Xcode.app` with its license accepted (`sudo xcodebuild -license accept`), and Homebrew tools such as `xcodegen` and `swiftlint` in `/opt/homebrew/bin`. `ci` uses them but can't install new ones, so install them from your account first.
4. **`gh`** logged in as an admin of the repos.

## Add a runner for a repo

From your admin account:

```sh
bash ~/dev/coding-agent-playbook/ios/scripts/add-self-hosted-runner.sh <owner>/<repo>
```

The script:
1. refuses public repos and admin `ci` users;
2. downloads the latest runner and checks its SHA-256 against GitHub's published digest;
3. registers it with a short-lived token from `gh` (never written to disk);
4. gives it a clean `PATH`;
5. installs and starts the LaunchAgent in `ci`'s session. It stops with instructions if `ci` isn't logged in.

It asks for your password once, for `sudo`. Run it again to reinstall; it replaces the existing registration.

Check it's online:

```sh
gh api repos/<owner>/<repo>/actions/runners -q '.runners[] | "\(.name) \(.status) busy=\(.busy)"'
```

## Point the workflow at it

In each job:

```yaml
runs-on: ${{ fromJSON(vars.CI_RUNS_ON || '["self-hosted", "macOS", "<repo>"]') }}
```

- **To fall back to hosted Macs,** set the repository variable `CI_RUNS_ON` to `"macos-26"`, quotes included, under Settings › Secrets and variables › Actions › Variables.
- **To switch back,** delete the variable.

**Select Xcode without `sudo`.** `ci` can't run `sudo xcode-select`. Export `DEVELOPER_DIR` for the job instead:

```bash
app="${XCODE_APP:-$(ls -d /Applications/Xcode_*.app 2>/dev/null | grep -vi beta | sort -V | tail -1)}"
app="${app:-/Applications/Xcode.app}"
echo "DEVELOPER_DIR=$app/Contents/Developer" >> "$GITHUB_ENV"
```

**Make piped steps fail properly.** Set the workflow's default shell to `bash`, which GitHub runs with `-eo pipefail`. Without it, a step like `make test 2>&1 | tee test.log` reports `tee`'s exit status, and failing tests pass:

```yaml
defaults:
  run:
    shell: bash
```

In a Makefile, a `for` loop over packages also hides failures: `bash -e` doesn't stop a loop at a failing command. Collect them and `exit 1` at the end.

**Don't `brew install` in the workflow.** `ci` can't write to Homebrew. Use `command -v xcodegen || brew install xcodegen`, which is a no-op on the mini when the tool is already there and still works on hosted fallbacks.

## Keep CI fast on a single runner

With one self-hosted runner per repo, duplicate post-merge runs and redundant Xcode compilation quickly become the bottleneck. Build these into every repo's CI workflow from the start.

### Deduplicate post-merge `main` runs and cancel stale builds

- **Cancel stale `main` builds too.** Set `concurrency.cancel-in-progress: true` for `push` to `main` as well as `pull_request`:

  ```yaml
  concurrency:
    group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
    cancel-in-progress: true
  ```

  With one runner per repo, merging two PRs back-to-back otherwise queues stale `main` runs behind each other and blocks the next PR from starting.

- **Skip duplicate `main` runs with a git tree-SHA cache.** Add a small helper (for example `scripts/ci-tree-cache.sh`) keyed by `git rev-parse HEAD^{tree}` under the runner's Xcode-scoped cache directory (`passed-trees/<job>/<tree-sha>`):
  - GitHub Actions' `pull_request` event already checks out the synthetic `PR + main` merge commit. When a PR job passes, write a marker for its tree SHA.
  - On `push` to `main`, if `HEAD^{tree}` already has a passing marker (and `clean_cache` isn't set), skip the duplicate build and test in ~3 seconds. Because it hashes the tree rather than the commit SHA, it works identically for merge commits, squash merges, and rebase merges whenever `main` didn't move.
  - If concurrent merges or direct pushes produce a new tree SHA, full CI still runs automatically.
  - Degrade safely on hosted fallback runners (`CI_RUNS_ON`, where the cache is empty so full CI runs), clear markers on `clean_cache` or Xcode upgrades (by scoping the cache path to the Xcode version), and prune markers older than 30 days.

### Avoid redundant Xcode builds and serial bottlenecks

- **Match build and test iOS destinations.** Don't build with `generic/platform=iOS Simulator` and test with a concrete simulator UDID — the destination mismatch triggers recompilation during `test`. Resolve `IOS_DESTINATION` once in a `Bootstrap` step and export it via `$GITHUB_ENV` so every subsequent step uses the exact same destination.
- **Use `build-for-testing` + `test-without-building` in CI.** Run `xcodebuild build-for-testing` in the `Build` step and `xcodebuild test-without-building` in the `Test` step (and in any secondary test schemes, such as pseudo-localization, that share the same test bundle). Keep local `make test` defaulting to `xcodebuild test`.
- **Don't regenerate XcodeGen projects repeatedly.** Run `xcodegen generate --use-cache --cache-path .build/xcodegen-cache/<app>` in `Bootstrap`, and honor `SKIP_PROJECTS=1` across all downstream Makefile targets and guard scripts so they don't re-run XcodeGen on every step.
- **Parallelize independent SwiftPM package tests and reuse DerivedData in guards.** Packages with separate `--scratch-path` directories can run `swift test` in parallel — capture per-package logs and exit codes, then fail at the end if any package failed. Guard scripts that call `xcodebuild -showBuildSettings` should point at the existing platform-specific `DERIVED_DATA_MACOS` / `DERIVED_DATA_IOS` subdirectories instead of creating a third DerivedData root.

## Before making a repo public

Do this **before** flipping a repo from private to public:

1. **Move CI to GitHub's runners.** Set every `runs-on` to a hosted label, for example `macos-26`. Setting the `CI_RUNS_ON` variable isn't enough: a pull request can edit the workflow.
2. **Remove the runner.** Stop and delete its LaunchAgent (see [Operating it](#operating-it)), then delete it under the repo's Settings › Actions › Runners.
3. **Turn on approval for outside contributors.** Under Settings › Actions › General, set "Require approval for all outside collaborators" (or stricter) for fork pull request workflows.
4. **Check the history for secrets.** Making a repo public publishes every commit, not just the latest. Check the git history, Actions logs and artifacts for secrets before you flip it.

If step 1 or 2 is forgotten, the job-started hook fails every job on the Mac runner with an error naming the repo.

## Operating it

- **Jobs run one at a time per runner.** A workflow with two jobs, such as lint and test, runs them back to back. That's still far faster than a hosted queue. For parallel jobs, add a second runner for the same repo with a different name.
- **Restart:** `sudo launchctl kickstart -k gui/$(id -u ci)/<label>`.
- **Remove:** `sudo launchctl bootout gui/$(id -u ci)/<label>`, delete `/Users/ci/Library/LaunchAgents/<label>.plist`, then delete the runner under the repo's Settings › Actions › Runners.
- **After a restart (shared Mac):** log `ci` in again with fast user switching. Check with `who`, which should list `ci console`.
- **Updates:** the runner updates itself between jobs.
- **Disk:** each repo's work tree and DerivedData live under `/Users/ci/actions-runners/<repo>/_work`. Clear `_work` if it grows.
- **Merging while GitHub is down:** if the runner is offline and hosted Macs are also stuck, run the same checks locally on the PR's exact head commit, for example `make lint test`. Say so in a PR comment before merging. Never merge on a guess.
