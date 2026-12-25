# Getting started

## 1. Environment files
Each environment (staging, prod) has `env/<name>.json` (git-ignored; the
template is `env/example.json`). Fill in:

| Key | Where to find it |
|---|---|
| `SENTRY_DSN` | Filled by `tool/setup_secrets.sh` (it creates the Sentry project if missing); by hand: Sentry → Project → Client keys |

Crash reports are off while the key is empty, so the app runs before this is
set up, and every CI build warns about it (`scripts/check_env.sh`). The app
has no analytics (docs/decisions/0001).

## 2. Backend (None)
No backend in this repo — [backend.md](backend.md) says what the app
expects from your API (or that it keeps its data on the device).

## 3. Run
```bash
./scripts/run.sh            # staging
./scripts/run.sh prod -d <device>
```
VS Code: pick a configuration in Run and Debug (one per environment).

## 4. Everyday commands
```bash
flutter test                         # unit + widget tests
flutter test integration_test --flavor staging --dart-define-from-file=env/staging.json
dart fix --apply && dart format .    # fix lints + format
flutter gen-l10n                     # after editing lib/l10n/*.arb
./scripts/new_feature.sh <name>      # scaffold a feature + its doc
```

## 5. Let an agent run the app (Dart MCP server)
The official [Dart & Flutter plugin](https://github.com/flutter/agent-plugins)
(Dart MCP server, skills) is pinned in `.claude/settings.json` (checked
2026-11-16: plugin 1.0.7, docs.flutter.dev/ai/mcp-server). It needs Dart 3.9+
on your `PATH` (the project's Flutter has it).

- **Claude Code on your Mac**: trust the folder and accept the plugin prompt,
  or `claude plugin marketplace add flutter/agent-plugins && claude plugin install dart-flutter@dart-flutter`.
- **Devices**: Xcode with an iOS Simulator for iOS; Android Studio with an
  emulator (Device Manager → create one) for Android.
- **Run**: ask the agent to test on a device, or run it yourself:
  ```bash
  ./scripts/agent_run.sh ios          # or: android, a device id; env optional
  ./scripts/agent_run.sh status
  ./scripts/agent_run.sh shot ios     # build/agent/ios.png
  ./scripts/agent_run.sh stop
  ```
  The agent connects the MCP server to the printed DTD URI and taps, types,
  takes screenshots, reads runtime errors and hot reloads (CLAUDE.md →
  "Running the app as an agent"). Both platforms can run at once.
- **Cloud sessions** have no simulator or emulator: agents there use
  `flutter test` and widget screenshots instead.

## 6. Design reviews (Elephant-Goldfish Model)
Big features get a written spec reviewed by fresh AI reviewers before any
code (rules in `CLAUDE.md`). The
[EGM plugin](https://github.com/google/elephant-goldfish-model) is pinned in
`.claude/settings.json`:

- **Claude Code on your Mac**: trust the folder when Claude Code asks, then
  accept the prompt to install `egm@egm`. Or install it yourself:
  `claude plugin marketplace add google/elephant-goldfish-model#v0.1.1 && claude plugin install egm@egm`.
- **Claude Code cloud sessions** don't install plugins from a repo's
  settings. The setup script in the kit's README installs it for every
  session (environment menu → **Edit** → **Setup script**).
- **Codex / Antigravity**: see the plugin's README for the one-time install.

```text
/egm:egm-brainstorm Add offline favorites   → concepts_brief.md
/egm:egm-draft                              → design_draft.md, section by section
/egm:egm-review design_draft.md             → fresh reviewers, five stages
/egm:egm-resolve                            → agree on fixes, then approve
```

Save the approved spec as `docs/designs/<feature>.md`. A full review starts
several sub-agents, so it uses more tokens than a normal session; skip it
for small changes. To upgrade EGM, change `ref` in `.claude/settings.json`
and the version in `docs/release.md` → "Pinned tools".
