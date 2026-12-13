# coding-agent-playbook

Personal playbooks, guardrails, and starter templates for building and shipping **iOS** and **web** apps with coding agents.

> **Public note:** This is my real working setup (GSV iOS conventions, `gsv-ios-kit`, Vercel + Supabase/Convex defaults), shared publicly so others can read, fork, and adapt it to their own stack and workflow.

Built to work across whichever harness I'm using on a given task — **T3 Code**, **Claude Code**, **Codex**, **Grok Bot**, or **Cursor** — without conflicting git or release rules.

## Layout

| Path | What |
|------|------|
| [`ios/`](ios/) | iOS app ops playbook ([`ios/PLAYBOOK.md`](ios/PLAYBOOK.md)), day-one scaffold ([`ios/README.md`](ios/README.md)), docs templates, and TestFlight archive script |
| [`web/`](web/) | Web app ops playbook ([`web/PLAYBOOK.md`](web/PLAYBOOK.md)), stack guardrails, and lightweight starter `CLAUDE.md` / `AGENTS.md` |
| [`skills/`](skills/) | Reusable agent skills (e.g. onboarding a dedicated app-owner bot) |

## Start here

- **iOS ops & releases:** [`ios/PLAYBOOK.md`](ios/PLAYBOOK.md) — worktree + PR workflow, cross-harness rules, `com.gsv.*` defaults, TestFlight guardrails
- **New iOS app scaffold:** [`ios/README.md`](ios/README.md) — day-one docs chain, `gsv-ios-kit`, and scripted TestFlight setup
- **CI for Mac/iOS repos:** [`ios/SELF-HOSTED-CI.md`](ios/SELF-HOSTED-CI.md) — self-hosted GitHub Actions runner on a local Mac mini (private repos only), with a one-command setup script and single-runner guidance: post-merge deduplication by git tree SHA, `build-for-testing` + `test-without-building`, cached XcodeGen, and parallel package tests
- **iPhone Duo / foldables:** [`ios/IPHONE-DUO.md`](ios/IPHONE-DUO.md) — hinge API, postures, measured geometry, simulator folding, and on-device testing
- **Web ops & hosting:** [`web/PLAYBOOK.md`](web/PLAYBOOK.md) — spend/ship guardrails, repo setup, stack defaults, and harness rules
- **New web app starter:** [`web/README.md`](web/README.md) — lightweight `CLAUDE.md` / `AGENTS.md` starter for web repos
- **Onboarding an app bot:** [`skills/onboard-ios-app-agent/SKILL.md`](skills/onboard-ios-app-agent/SKILL.md)

## Core rules (shared across iOS & web)

1. **Worktrees + short kebab-case branches + PRs by default.** Keep `~/dev/<repo>` clean on `main` for pulling, merging, and device testing. Multiple agents may work on the same repo concurrently. Never prefix branches with tool names (`claude/`, `cursor/`, etc.).
2. **Stage explicit paths only** (`git add path…`). Never `git add -A`.
3. **Never spend money or ship to production / TestFlight without explicit approval.** Setting up hosting or archiving locally is not shipping.
4. **Match the harness.** Local coding agents (T3 Code, Claude Code, Codex, Cursor) edit and test directly in a worktree. Chat orchestrators (e.g. Grok Bot) delegate repo code to a coding agent rather than writing or guessing code in chat, and hand macOS-only steps (Xcode signing, TestFlight, Simulator) to a Mac session.

## Making agents actually read this

Playbooks only work if agents discover them before scaffolding or shipping. Keep a local clone at `~/dev/coding-agent-playbook` and add a short pointer in your global agent instructions (e.g. `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`):

```markdown
## App playbooks
- Before scaffolding, configuring, or shipping an iOS app, read `~/dev/coding-agent-playbook/ios/PLAYBOOK.md` and `~/dev/coding-agent-playbook/ios/README.md`.
- Before scaffolding, hosting, or shipping a web app, read `~/dev/coding-agent-playbook/web/PLAYBOOK.md`.
```

Remote or cloud agents can fetch it directly:

```bash
gh repo clone jamesalmeida/coding-agent-playbook
# or
gh repo view jamesalmeida/coding-agent-playbook
```

<!-- docs-synced-through: 6ca6f0d (2026-12-13) -->
