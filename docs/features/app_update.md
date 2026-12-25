# Feature: app update gate

## What it does
Nothing yet: without a backend the app has nowhere to read the latest
version from, so the update gate (`lib/core/update/`) stays off. Add your
REST API (`scripts/add_module.sh api`) and serve
`GET /app-versions/{platform}` to turn it on.
