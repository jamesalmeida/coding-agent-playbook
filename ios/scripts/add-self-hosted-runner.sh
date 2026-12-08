#!/usr/bin/env bash
#
# Register a GitHub Actions self-hosted runner for ONE private repo on this Mac, and run it as
# a LaunchAgent inside the dedicated, non-admin `ci` user's login session. See ios/SELF-HOSTED-CI.md.
# `ci` must be logged in (fast user switching, or automatic login on a dedicated CI Mac): Xcode
# app and Simulator tests need the user session's testmanagerd, which a LaunchDaemon doesn't have.
#
#   bash add-self-hosted-runner.sh <owner/repo> [runner-name] [extra-labels]
#
#   bash add-self-hosted-runner.sh jamesalmeida/my-app
#   bash add-self-hosted-runner.sh jamesalmeida/my-app build-mac-my-app xcode-27
#
# Needs: an admin account with sudo (you'll be asked for your password), a standard user named
# `ci` (override with CI_USER), and `gh` logged in as a repo admin. Never use this on a public
# repo: anyone could open a pull request and run code on this Mac.
set -euo pipefail

REPO="${1:?usage: add-self-hosted-runner.sh <owner/repo> [runner-name] [extra-labels]}"
SLUG="${REPO//\//-}"
NAME="${2:-$(scutil --get LocalHostName | tr '[:upper:]' '[:lower:]')-${REPO#*/}}"
EXTRA_LABELS="${3:-}"
CI_USER="${CI_USER:-ci}"
CI_HOME="$(dscl . -read "/Users/$CI_USER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
[[ -n "$CI_HOME" ]] || { echo "✗ No user '$CI_USER'. Create a Standard user first (System Settings › Users & Groups)." >&2; exit 1; }
if id -Gn "$CI_USER" | tr ' ' '\n' | grep -qx admin; then
  echo "✗ '$CI_USER' is an admin. The runner user must be a Standard user." >&2; exit 1
fi

VISIBILITY="$(gh repo view "$REPO" --json visibility -q .visibility)"
[[ "$VISIBILITY" == "PRIVATE" ]] || { echo "✗ $REPO is $VISIBILITY. Self-hosted runners only on private repos." >&2; exit 1; }

LABELS="${REPO#*/}${EXTRA_LABELS:+,$EXTRA_LABELS}"
RUNNER_DIR="$CI_HOME/actions-runners/${REPO#*/}"
LABEL="actions.runner.${SLUG}.${NAME}"
PLIST="$CI_HOME/Library/LaunchAgents/${LABEL}.plist"
CI_UID="$(id -u "$CI_USER")"
LOG_DIR="$CI_HOME/Library/Logs/$LABEL"

echo "→ Runner '$NAME' for $REPO (labels: self-hosted, macOS, ARM64, $LABELS) in $RUNNER_DIR"
sudo -v

# Download the latest runner and check it against the SHA-256 GitHub publishes for the asset.
TAG="$(gh api repos/actions/runner/releases/latest -q .tag_name)"
VERSION="${TAG#v}"
ASSET="actions-runner-osx-arm64-${VERSION}.tar.gz"
WANT="$(gh api "repos/actions/runner/releases/tags/$TAG" -q ".assets[] | select(.name == \"$ASSET\") | .digest" | sed 's/^sha256://')"
TMP="$(mktemp -d /tmp/runner.XXXXXX)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "$TMP/$ASSET" "https://github.com/actions/runner/releases/download/$TAG/$ASSET"
GOT="$(shasum -a 256 "$TMP/$ASSET" | cut -d' ' -f1)"
[[ -n "$WANT" && "$WANT" == "$GOT" ]] || { echo "✗ Checksum mismatch for $ASSET." >&2; exit 1; }
chmod 644 "$TMP/$ASSET"; chmod 755 "$TMP"

if ! who | awk '{print $1, $2}' | grep -qx "$CI_USER console"; then
  echo "✗ '$CI_USER' is not logged in. Log in as $CI_USER once (fast user switching), switch back" >&2
  echo "  without logging out, then rerun. On a dedicated CI Mac, turn on automatic login for $CI_USER." >&2
  exit 1
fi

sudo -u "$CI_USER" mkdir -p "$RUNNER_DIR" "$LOG_DIR" "$CI_HOME/Library/LaunchAgents"
sudo -u "$CI_USER" tar xzf "$TMP/$ASSET" -C "$RUNNER_DIR"

# Registration token: short-lived, created with your gh login, never written to disk.
TOKEN="$(gh api -X POST "repos/$REPO/actions/runners/registration-token" -q .token)"
(cd /tmp && sudo -u "$CI_USER" -H bash -c 'cd "$1" && ./config.sh --unattended --replace \
  --url "https://github.com/$2" --token "$3" --name "$4" --labels "$5" --work _work' \
  _ "$RUNNER_DIR" "$REPO" "$TOKEN" "$NAME" "$LABELS")

# config.sh records the caller's PATH; give the ci user a clean one instead.
printf '%s' '/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin' \
  | sudo -u "$CI_USER" tee "$RUNNER_DIR/.path" >/dev/null

# Job-started hook shared by every runner on this Mac: refuses any job whose repository is
# public. Owned by root, so a job (or a pull request editing the workflow) cannot disable it.
HOOK_DIR="$CI_HOME/actions-runners/hooks"
HOOK="$HOOK_DIR/refuse-public-repo.sh"
cat > "$TMP/refuse-public-repo.sh" <<'HOOK'
#!/bin/bash
# Job-started hook for self-hosted runners: refuse every job from a public repository.
# A public repo lets anyone open a pull request, and its code would run on this Mac.
# Owned by root and not writable by the runner user, so a job cannot disable it.
private="$(/usr/bin/plutil -extract repository.private raw -o - "${GITHUB_EVENT_PATH:-/dev/null}" 2>/dev/null)"
if [ "$private" != "true" ]; then
  echo "::error::This self-hosted runner only runs jobs for private repositories. ${GITHUB_REPOSITORY:-This repository} is public or its visibility is unknown. Switch its workflows to GitHub-hosted runners and remove this runner."
  exit 1
fi
HOOK
sudo install -d -o root -g wheel -m 755 "$HOOK_DIR"
sudo install -o root -g wheel -m 755 "$TMP/refuse-public-repo.sh" "$HOOK"

printf 'LANG=en_US.UTF-8\nLC_ALL=en_US.UTF-8\nACTIONS_RUNNER_HOOK_JOB_STARTED=%s\n' "$HOOK" \
  | sudo -u "$CI_USER" tee "$RUNNER_DIR/.env" >/dev/null
sudo -u "$CI_USER" cp "$RUNNER_DIR/bin/runsvc.sh" "$RUNNER_DIR/runsvc.sh"
sudo -u "$CI_USER" chmod 755 "$RUNNER_DIR/runsvc.sh"

# A LaunchAgent in ci's GUI session (gui/<uid>), so xcodebuild test can reach testmanagerd.
cat > "$TMP/$LABEL.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$RUNNER_DIR/runsvc.sh</string></array>
  <key>WorkingDirectory</key><string>$RUNNER_DIR</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>ACTIONS_RUNNER_SVC</key><string>1</string>
  </dict>
  <key>StandardOutPath</key><string>$LOG_DIR/stdout.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/stderr.log</string>
</dict>
</plist>
PLIST
plutil -lint "$TMP/$LABEL.plist" >/dev/null
sudo launchctl bootout "gui/$CI_UID/$LABEL" 2>/dev/null || true
sudo install -o "$CI_USER" -g staff -m 644 "$TMP/$LABEL.plist" "$PLIST"
sudo launchctl bootstrap "gui/$CI_UID" "$PLIST"

echo "✓ Installed $PLIST"
echo "  Status:  gh api repos/$REPO/actions/runners -q '.runners[] | \"\\(.name) \\(.status)\"'"
echo "  Logs:    $LOG_DIR/"
echo "  Remove:  sudo launchctl bootout gui/$CI_UID/$LABEL, then delete $PLIST"
echo "           then delete the runner in the repo's Settings › Actions › Runners."
echo "  Workflows: runs-on: \${{ fromJSON(vars.CI_RUNS_ON || '[\"self-hosted\", \"macOS\", \"${REPO#*/}\"]') }}"
