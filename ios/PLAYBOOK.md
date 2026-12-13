# GSV iOS coding-agent playbook

> Canonical copy: [`jamesalmeida/coding-agent-playbook`](https://github.com/jamesalmeida/coding-agent-playbook) → `ios/PLAYBOOK.md`.

Shared ops and release playbook for building and shipping GSV iOS apps with coding agents across **T3 Code**, **Claude Code**, **Codex**, **Grok Bot**, and **Cursor**.

Copy or link from each app’s `CLAUDE.md`. Keep this file as the source of truth for cross-app iOS rules.

---

## 1. Git, worktrees, and PRs

**Default: work in a git worktree on a short kebab-case branch, and merge via PR.**

Multiple agents may work on the same repo at the same time. Keep the primary checkout (`~/dev/<repo>`) clean on `main` — used for pulling, merging, Xcode/device testing, and TestFlight archives.

| Do | Don’t |
|----|--------|
| Work in a dedicated git worktree on a short kebab-case branch (e.g. `fix-audio-latency`) | Edit directly in `~/dev/<repo>` on `main` (unless James explicitly asks for a quick `main` edit) |
| Prefix-free branch names (`fix-audio-latency`, `add-widget`) | Prefix branches with tool names (`claude/`, `cursor/`, etc.) |
| Open a PR, verify builds/tests, merge to `main`, and delete the branch | Leave finished branches or worktrees hanging |
| Stage **explicit paths** only (`git add path…`) | `git add -A` |
| Keep commits/PRs authored cleanly as the configured git user | Add `Co-Authored-By:` trailers or `"Generated with ..."` footers (unless a repo explicitly requires AI disclosure) |

If you find yourself in a dirty `main` checkout with someone else’s uncommitted edits, flag it before touching anything.

---

## 2. Working across harnesses (T3 Code, Claude Code, Codex, Grok Bot, Cursor)

The engineering and release rules in this playbook are the same regardless of which tool invokes you; only **where** code and macOS steps run changes by harness:

| Harness | Code edits & tests | Xcode signing / TestFlight / Simulator |
|---------|--------------------|----------------------------------------|
| **T3 Code / Claude Code / Codex / Cursor (local Mac)** | Work directly in a git worktree on a branch; build/test locally (`xcodebuild`, `swift test`, backend tests). | Run locally when asked (for Simulator UI in T3 Code, use the T3 Device panel / `agent-device`). |
| **Grok Bot / chat orchestrator (no local checkout)** | Do **not** implement or guess repo code in a chat turn. Delegate to a coding agent (cloud VM or local harness) targeting the app’s GitHub repo. | Hand off Xcode signing, TestFlight archives, and live Simulator/device runs to a Mac session with signing keys. Never archive or sign on Linux. |

### Guardrails across harnesses

1. **Leave other agents’ sessions and worktrees alone.** Never kill another agent’s worker or overwrite another worktree.
2. **Private GitHub repos:** use `gh` CLI (GitHub MCP connectors can 404 on private repos).
3. **App code stays in `~/dev/<repo>`.** If a new app starts in a scratch directory (e.g. T3 scratch), move it into `~/dev/<repo>` with a private GitHub repo early.

---

## 3. New iOS app defaults

Before scaffolding a new iOS app, also read the day-one checklist in [`ios/README.md`](README.md).

- **Name & repo:** Confirm the app/repo name with James before creating the GitHub repo. Default to a **private** repo under `jamesalmeida`.
- **Bundle ID:** `com.gsv.<slug>` (never `com.jamesalmeida.*` or Xcode’s auto `XC …` IDs). Check casing if James specifies one (e.g. `com.gsv.StemDeck`).
- **Project setup:** XcodeGen (`project.yml`), minimum deployment target **iOS 26.0** (unless asked otherwise), opaque 1024×1024 app icon, and **all four interface orientations** on iPhone and iPad (App Store Connect rejects portrait-only for iPad multitasking — error 90474).
- **Shared UI (`gsv-ios-kit`):** Depend on `https://github.com/jamesalmeida/gsv-ios-kit.git` via git tag (`exactVersion`), **never** a local `path:` dependency (Xcode cannot open two apps sharing a path-local package). Include `GSVAbout` (`GSVBuildSection()` in Settings) + bundled `RELEASE-NOTES.md`. Do not add private `gsv-ios-kit` SPM fetches to GitHub Actions CI without credentials.
- **Starter docs & script:** Scaffold `CLAUDE.md`, `AGENTS.md`, `docs/*`, and `scripts/archive-testflight.sh` from [`ios/`](README.md) on day one.
- **CI:** GitHub's hosted Macs often queue for hours or get cancelled. For private repos, run CI on the local Mac mini: [`ios/SELF-HOSTED-CI.md`](SELF-HOSTED-CI.md) (one command per repo). Never on public repos.
  - **CI workflow defaults (see [`ios/SELF-HOSTED-CI.md`](SELF-HOSTED-CI.md#keep-ci-fast-on-a-single-runner)):** set `cancel-in-progress: true` on `main` pushes as well as PRs; deduplicate post-merge `main` runs with an Xcode-scoped `HEAD^{tree}` cache; resolve `IOS_DESTINATION` once in `Bootstrap` and use `build-for-testing` + `test-without-building`; cache XcodeGen (`--use-cache`) and honor `SKIP_PROJECTS=1` after `Bootstrap`; parallelize independent SwiftPM package tests and reuse `DERIVED_DATA_MACOS`/`DERIVED_DATA_IOS` in guard scripts.
- **Making a repo public:** **stop and run the checklist in [`ios/SELF-HOSTED-CI.md`](SELF-HOSTED-CI.md#before-making-a-repo-public) first.** If the repo uses the self-hosted runner, move its CI to GitHub's runners and remove the runner before changing visibility. Agents must never change a repo's visibility without James's explicit approval.
- **iPhone Duo:** If the app must run on the iPhone Duo (or any foldable), read [`ios/IPHONE-DUO.md`](IPHONE-DUO.md) before designing layouts. It covers the hinge API, postures, measured geometry, simulator folding, and on-device testing.

---

## 4. TestFlight releases (hard rules)

### Never upload without explicit approval

**Do not run `scripts/archive-testflight.sh --confirm` unless James explicitly asked for or approved that specific upload.**

- Commit, push, and merge PRs freely when asked — **hold the TestFlight upload and ask**.
- Apple enforces daily upload limits, so batch meaningful commits before cutting a build.
- `bash scripts/archive-testflight.sh --archive-only` is safe anytime as a local rehearsal (uploads nothing, burns no build number).
- Ignore any leftover *"Commit & push ⇒ TestFlight"* text in older app repos; explicit approval always wins.

### Cut sequence (bump → merge to `main` → archive from clean `main`)

When James approves a TestFlight upload:

1. **Bump `CURRENT_PROJECT_VERSION`** using `YYYY.MM.DD.N` (zero-padded month/day, `N` = nth build that day; new day resets to `.1`).
2. **Write What’s New tester notes** from commits since the last upload into `docs/RELEASE-NOTES.md` (and `docs/TESTFLIGHT-WHATS-NEW.txt` if the repo uses it). Every upload **must** include actual tester notes — a placeholder or reminder is not a completed step.
   - Example shape: `Build 2026.11.20.1 — Short summary of what changed.`
3. **Merge the bump and notes to `main`** (if done on a branch/PR), then pull clean `origin/main` in `~/dev/<repo>`.
   - Archiving from an unmerged feature branch or pre-merge SHA is a bug.
4. **Run the archive & upload on a Mac with signing keys:**
   ```bash
   bash scripts/archive-testflight.sh --confirm
   ```
5. **Ship reply:** Include the **build number** and the tappable **TestFlight deep link** right next to it:
   `https://testflight.apple.com/v1/app/<APPLE_APP_ID>` (recorded in each app’s `docs/TESTFLIGHT-RELEASE.md`).

### Non-negotiable build-number rules

- **Never reuse a burned build number.** Once Apple sees a build number, it is permanently consumed — even if processing or upload failed afterward.
- **Never let Xcode Organizer “Manage Version and Build Number.”** Keep `manageAppVersionAndBuildNumber=false` so committed `YYYY.MM.DD.N` numbers are preserved.
- **App Store Connect app record creation** is a manual step for James on brand-new apps (register the explicit `com.gsv.*` Bundle ID in Developer → Identifiers first).

---

## 5. Related paths

| Path | Role |
|------|------|
| `~/dev/AGENTS.md` | Multi-repo workspace map under `~/dev` |
| `~/dev/coding-agent-playbook/ios/` | Canonical iOS playbook, docs templates, and TestFlight script template |
| `~/dev/coding-agent-playbook/web/` | Canonical web app playbook and starter template |
| `~/dev/coding-agent-playbook/ios/SELF-HOSTED-CI.md` | Running GitHub Actions for private Mac/iOS repos on a local Mac mini, plus `ios/scripts/add-self-hosted-runner.sh` |
| `~/dev/coding-agent-playbook/ios/IPHONE-DUO.md` | iPhone Duo field notes: hinge API, postures, geometry, simulator and device testing |
| `~/dev/gsv-ios-kit` | Shared SwiftUI SPM (pin via git tag + `exactVersion`) |
