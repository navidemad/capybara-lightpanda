---
paths: [".github/real-apps/**", ".github/workflows/real-apps.yml", "script/real-app/**", "script/real-app-coverage/**"]
---

# Real-app runs

- Keep the app's code and assertions intact when fixing a migration failure. Make compatibility changes in the gem or the upstream browser, so that the fix reaches every user.
- Reproduce a CI failure with `script/real-app/boot.sh <target>`, then `script/real-app/spec.sh <target> <spec> -e "<example>"`. The harness reads the workflow's matrix, captures console and network traffic per failure, and names the matching `causes.yml` entry. Details: `script/real-app/README.md`.
- For an app outside the matrix, add `gem "capybara-lightpanda", path: "<checkout>"` to its Gemfile.

## Advent (verified 2026-12)

- Keep spec paths first in the RSpec command. The app scans `ARGV.join` for a word boundary before `spec/system`, so after `--out report.json` it sees `report.jsonspec/system` and selects zero examples.
- Load the SQLite test schema directly. On a fresh database `db:prepare` also seeds demo users and questions, which collide with the specs' usernames and publication dates.
- To run checkouts side by side, give each Thruster server its own HTTP, Puma and broadcast ports, and point the test `websocket_url` in `config/anycable.yml` at that checkout's HTTP port. A wrong URL reaches another checkout and fails only the cross-session broadcast assertions.

## Forem benchmark (verified 2026-12, Actions run 50181321786)

Run both `pg_dump` and `pg_restore` inside the pg16 containers. The ubuntu-26.04 host tools emit `SET transaction_timeout = 0`, which PostgreSQL 16 rejects before the first trial.
