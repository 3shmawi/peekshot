# Backend — none in this repo

The app keeps its data on the device (SharedPreferences for settings).
There is no server, so there's nothing to configure or deploy, and the
version-update gate is off.

Need a server later?
- your own REST API: `scripts/add_module.sh api` (Dio client generated
  from an OpenAPI spec, docs/features/api.md);
- Supabase or Firebase: create a new project with the kit and move the
  features over (switching backends in place isn't automatic).
