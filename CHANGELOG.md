# Changelog

Newest first.

## 2026-12-12

### Added

- `ios/SELF-HOSTED-CI.md` gains a "Keep CI fast on a single runner" section: cancel stale `main` builds, deduplicate post-merge `main` runs with an Xcode-scoped `HEAD^{tree}` marker cache (with safe fallbacks for hosted runners and cache resets), match build and test destinations, use `build-for-testing` + `test-without-building`, cache XcodeGen and honor `SKIP_PROJECTS=1`, and parallelize independent SwiftPM package tests while reusing DerivedData in guard scripts.
- `ios/PLAYBOOK.md` links those CI workflow defaults from its iOS checklist.
