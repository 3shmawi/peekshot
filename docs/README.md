# Peekshot — documentation

Start with [`../CLAUDE.md`](../CLAUDE.md) (rules + stack), then:

- [Design](design.md) — Claude Design links, tokens → code, screen checklist
- [Getting started](getting_started.md) — run the app, env files
- [Backend](backend.md) — None: setup, credentials, deploys, rules
- [Release & CI/CD](release.md) — how merging to `main` ships to the stores
- [Deep links](deep_links.md)
- [Security](security.md) — what is tested and how
- [Decisions](decisions/) — why the stack looks the way it does
- [Technical review](decisions/0002-technical-review.md) — hit detection, player identity, risks, PoC goals
- [Licences](licenses.md) — models and packages, checked
- [Designs](designs/) — approved specs for big features, reviewed with EGM
  ([getting started](getting_started.md) → "Design reviews")

## Features
- [Local link: offline matches between phones](features/local_link.md)
- [App update gate](features/app_update.md)
- [Settings (language & theme)](features/settings.md)
- [Store rating prompt](features/review_prompt.md)
