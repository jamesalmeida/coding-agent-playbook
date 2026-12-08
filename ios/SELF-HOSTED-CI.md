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
- **A LaunchDaemon, not a LaunchAgent.** The runner starts at boot with nobody logged in, as `ci`, with its own security session (`SessionCreate`).
  - The plist is at `/Library/LaunchDaemons/actions.runner.<owner>-<repo>.<name>.plist`.
  - Logs are in `/Users/ci/Library/Logs/<label>/`.
  - Xcode builds, Swift package tests, macOS app-hosted tests and iOS Simulator tests all ran fine this way.
- **Labels.** Every runner gets `self-hosted, macOS, ARM64`, plus the repo name as a label, so a workflow can't accidentally land on another repo's runner.
- **A fallback to hosted Macs.** Workflows read their runner from a repository variable, so switching to GitHub's Macs while the mini is offline needs no code change.

## One-time setup on the Mac

1. **Always on:** in System Settings › Energy, turn off sleep and turn on **Start up automatically after a power failure**. FileVault should be off, or the Mac can't boot unattended.
2. **Create the `ci` user:** System Settings › Users & Groups › **Add User…** › **Standard**. Give it a strong password and save it in your password manager. You won't need to log in as `ci`.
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
5. installs and starts the LaunchDaemon.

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

**Don't `brew install` in the workflow.** `ci` can't write to Homebrew. Use `command -v xcodegen || brew install xcodegen`, which is a no-op on the mini when the tool is already there and still works on hosted fallbacks.

## Before making a repo public

Do this **before** flipping a repo from private to public:

1. **Move CI to GitHub's runners.** Set every `runs-on` to a hosted label, for example `macos-26`. Setting the `CI_RUNS_ON` variable isn't enough: a pull request can edit the workflow.
2. **Remove the runner.** Stop and delete its LaunchDaemon (see [Operating it](#operating-it)), then delete it under the repo's Settings › Actions › Runners.
3. **Turn on approval for outside contributors.** Under Settings › Actions › General, set "Require approval for all outside collaborators" (or stricter) for fork pull request workflows.
4. **Check the history for secrets.** Making a repo public publishes every commit, not just the latest. Check the git history, Actions logs and artifacts for secrets before you flip it.

If step 1 or 2 is forgotten, the job-started hook fails every job on the Mac runner with an error naming the repo.

## Operating it

- **Jobs run one at a time per runner.** A workflow with two jobs, such as lint and test, runs them back to back. That's still far faster than a hosted queue. For parallel jobs, add a second runner for the same repo with a different name.
- **Restart:** `sudo launchctl kickstart -k system/<label>`.
- **Remove:** `sudo launchctl bootout system/<label> && sudo rm /Library/LaunchDaemons/<label>.plist`, then delete the runner under the repo's Settings › Actions › Runners.
- **Updates:** the runner updates itself between jobs.
- **Disk:** each repo's work tree and DerivedData live under `/Users/ci/actions-runners/<repo>/_work`. Clear `_work` if it grows.
- **Merging while GitHub is down:** if the runner is offline and hosted Macs are also stuck, run the same checks locally on the PR's exact head commit, for example `make lint test`. Say so in a PR comment before merging. Never merge on a guess.
