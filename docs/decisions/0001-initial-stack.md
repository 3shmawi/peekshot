# 0001 — Initial stack

Date: 2026-12-25 · Status: accepted

| Area | Choice |
|---|---|
| Environments | staging, prod |
| Architecture | Layered clean architecture (data + domain + presentation, use cases) |
| State management | flutter_bloc (Cubit) |
| Backend | None |
| Monitoring | Sentry, crash and error reports only |
| Analytics & feature flags | None |
| CI/CD | GitHub Actions (public repository) |
| Routing / deep links | go_router |
| Localization | Arabic + English, RTL |

## Why
- The owner decided the app is fully offline: no backend, accounts or
  analytics.
- The owner chose to keep Sentry, for crash reports only.
- The owner chose a public repository with GitHub Actions to start (changed
  from private + Codemagic on 2026-12-25).
- `scripts/kit_sync.sh` keeps deleted files deleted, but shared files may
  conflict when the kit changes PostHog code: resolve those by keeping it
  out.

## Revisit when
<!-- e.g. "the app gets offline sync" or "more than one developer joins". -->
