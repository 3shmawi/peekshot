# Security

Security is tested, not assumed. Three layers run on every pull request.

## 1. App tests (`flutter test`, folder `test/security/`)
| Test | Guards against |
|---|---|
| `secrets_test.dart` | private keys, service-account JSON keys, Supabase secret/service-role keys, AWS/Stripe/GitHub/Google keys or hard-coded keystore passwords in `lib/`, `android/`, `ios/`, `website/`, `supabase/`, `firebase/`, `env/`, `api/`; non-empty `env/example.json`; `.gitignore` missing env/signing entries |
| `platform_config_test.dart` | cleartext HTTP, debuggable releases, extra exported Android activities, disabled iOS App Transport Security |
| `workflow_secrets_test.dart` | secrets pasted into CI scripts, a key written to a file without `scripts/mask_secrets.sh`, `set -x`, actions not pinned to a commit |
| `deep_link_test.dart` | crafted/unknown deep links crashing the app or reaching unexpected screens; open redirects via query parameters |
| `offline_test.dart` | an analytics or hosted-backend SDK coming back into the app |
| `agent_driver_test.dart` | the Flutter Driver extension (agents tapping the app, `test_driver/agent_app.dart`) reaching a store build: nothing under `lib/` may import `flutter_driver` |

## 2. CI `security` job
- **gitleaks** — scans the whole git history for committed secrets.
- **OSV-Scanner** — checks `pubspec.lock` against known vulnerabilities.
- **zizmor** — audits `.github/workflows/`: actions pinned to a commit,
  read-only tokens unless a job needs more, no credentials left after
  checkout, no untrusted text run as shell code, no risky triggers.
- **Backend access-rules tests** — Supabase: `supabase test db` runs
  `supabase/tests/*.sql` (pgTAP) against a local database built from the
  migrations (enable once: `supabase init`, commit `supabase/config.toml`).
  Firebase: `firebase/tests` runs the Firestore + Storage rules against the
  emulators (`cd firebase/tests && npm ci && npm test`). Both run when a PR
  touches the backend folder.

## 3. Rules for new code (also in CLAUDE.md)
- New route → add hostile paths to `deep_link_test.dart`.
- New table / collection → access rules + tests (Supabase: RLS +
  `supabase/tests/<table>_rls.test.sql`; Firebase: `firestore.rules` + a case in
  `firebase/tests/`).
- New input → tests for empty, huge, injection-like and malformed values.
- Auth → signed-out redirect tests + "user A can't touch user B's data" rules tests.
- Only publishable values in the app. Server secrets live on the backend
  (Supabase Edge Function secrets / Vault; Firebase: Cloud Functions
  secrets in Secret Manager).

## 4. CI and secrets
Treat every CI log and artifact as public: in a public repo they are.
GitHub hides a secret only where its **exact stored text** appears; a key
decoded from base64 or read out of a JSON secret is different text and
would be printed in full by any tool that echoes it in an error.

- Secrets reach scripts through `env:` only, never `${{ secrets.X }}` inside
  `run:`.
- A key written to a file (`.p8`, `.pem`, a service-account `.json`) is
  passed to `./scripts/mask_secrets.sh` right after it's written, before any
  tool reads it.
- Never `set -x`, `curl -v` or "print the config to debug" in CI.
- Env files are checked by `./scripts/check_env.sh`, which prints key
  **names** only (empty / wrong kind), never values.
- A secret's value must not be a common word: GitHub stars out that text
  everywhere in every log. That's why new Android keystores use the alias
  `<repo>-upload`, not `upload` (which turned "Keep the AAB for a manual
  upload" into "… manual ***").
- Pass passwords through environment variables the tool reads, not as
  command-line arguments.
- Workflows start with `permissions: contents: read`; a job that must write
  asks for exactly that. `actions/checkout` uses
  `persist-credentials: false`.
- Third-party actions are pinned to a full commit SHA with a `# vX.Y.Z`
  comment (Dependabot updates both). Tools installed in CI are pinned to a
  version: Codemagic CLI, fastlane, zizmor, gitleaks, OSV-Scanner (see
  `docs/release.md` → "Pinned tools").
- Caches: release and staging builds (signed, uploaded to the stores) don't
  restore a Gradle cache, so a cache written by a PR run can't change what
  ships. Only PR / check jobs use `gradle-cache: 'true'` in
  `.github/actions/setup-flutter`. The repo's composite actions follow the
  same rules as workflows (pinned SHAs, zizmor, `workflow_secrets_test`).
- No `pull_request_target`. Anything a PR can control (titles, branch or
  file names, step outputs) goes through `env:` and is quoted.

## Monitoring: only real bugs
Sentry gets crash and error reports only (`Monitoring.configure`, tested):
no sessions, traces, screenshots, view hierarchy, replay or user data. Never
put player names, camera data or clothing signatures in errors, tags or
breadcrumbs. `test/security/offline_test.dart` keeps analytics out.

Monitoring (Sentry, crash and error reports only) receives bugs, not noise. In
the first apps made with the kit, nearly every Sentry crash and 504 came
from Google's test devices, and real phones sent only outages
(kit CHANGELOG, 2026-11-24).

- **Google's test devices** (`lib/core/device/test_device.dart`): Firebase
  Test Lab, which runs Google Play's pre-launch report on every release.
  x86_64 emulators (Android build `QKR1.191246.002`, a 288×448 screen, a
  real phone's name such as `OnePlus8Pro`). The system setting
  `firebase.test.lab` is `"true"` there (Firebase Test Lab docs);
  `TestDevice.detect()` asks `MainActivity` on the `app/device` channel at
  start. There, monitoring is not started (no native crash reports either).
- **Outages are not bugs** (`isOutage` in `core/network/app_failure.dart`):
  no network, a timeout, or a gateway or server that answered 502/503/504
  (`backendOutage` in `core/backend/backend_errors.dart`, `apiOutage` in
  `core/api/api_errors.dart`). `Monitoring.captureException` skips them and
  Sentry's `beforeSend` drops them, also the ones Sentry catches by itself.
  The app already shows offline or retries. A 500, a permission error or
  anything unexpected is still reported.
- A new error source (another SDK, a download library) whose "server down"
  errors aren't a `SocketException`/`TimeoutException`: add its 502/503/504
  to `backendOutage` (or `apiOutage`) with a test.

## If a key leaks (log, chat, commit)
1. **Revoke or rotate it first**, then clean up. Logs can be copied in the
   minutes they are public.
2. Delete the logs: Actions → the run → ⋯ → **Delete all logs**.
3. Replace it everywhere it's used (`~/.app-secrets/shared.env` is shared by
   all your apps) and re-run `tool/setup_secrets.sh` in each app.

| Leaked | Do this |
|---|---|
| Apple Distribution certificate / .p12 | Create a new certificate first, export a new `.p12`, update secrets in every app, then revoke the old one (apps already on the store keep working) |
| App Store Connect API key (.p8) | App Store Connect → Users and Access → Integrations → revoke, create a new key |
| Play service-account JSON | Google Cloud → IAM → Service accounts → Keys → delete the key, create a new one |
| Android upload keystore | Play Console → App integrity → request an upload key reset |
| Supabase secret key / DB password / access token | Supabase dashboard → rotate it |
| Firebase CI service-account key (`FIREBASE_SERVICE_ACCOUNT_JSON`) | Google Cloud → IAM → Service accounts → `github-deploy` → Keys → delete it, then delete `apps/<repo>/firebase-deploy.json` and re-run `tool/setup_secrets.sh` (makes a new key) |
| Sentry auth token, GitHub token | Revoke in Sentry / GitHub settings, create a new one |

## If a scan fails
- Secret found → **rotate the key first**, then remove it from history.
- Vulnerable package → `flutter pub upgrade <package>`; if no fix exists,
  document the risk in `docs/decisions/`.
