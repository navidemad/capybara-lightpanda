# AGENTS.md

Capybara driver for the Lightpanda headless browser, with its own CDP client (WebSocket transport, command dispatch, process management). Keep it self-contained: no external browser-client gem dependency.

`CLAUDE.md` links to this file. Skills and rules live in `.agents/`; the `skills` and `rules` directories under `.claude/` and `.codex/` link there. Edit the sources, not the links.

## Read before you change something

Each rule file states the paths it covers. Claude Code loads one when it opens a matching file with its Read tool. In any other case (another agent, a file opened with a shell command, or a worktree the session was not started in), read it yourself first.

| Before working on | Read |
| --- | --- |
| the driver, its injected JavaScript or their tests | `.agents/rules/driver-invariants.md` |
| anything that depends on browser behavior or a CDP method | `.agents/rules/lightpanda-io.md` |
| a design that Ferrum or Cuprite also has to solve | `.agents/rules/ruby-cdp-peers.md` |
| finders and text filtering | `.agents/rules/finder-hints.md` |
| the Selenium-named methods and downloads | `.agents/rules/migration-contracts.md` |
| real-app CI, its patches, baselines or local boot | `.agents/rules/real-apps.md` |
| lifecycle or event-driven state | `STATE_MACHINES.md`, and update it in the same change, because it is the only map of the invariants between those states |

## Tests

Local tests are Minitest (`test/`). RSpec only runs the Capybara shared specs, which the `capybara` gem ships in that format.

```bash
bundle exec rake test:incremental      # default: skips files that already passed with the same lib/. ONLY=<glob>, FAIL_FAST=1, CLEAR=1
bundle exec rake test:unit             # ~1 s
bundle exec rake test:js               # injected predicates; skips with a notice when Bun is absent
bundle exec rake spec:shared:parallel  # Capybara shared specs, ~50-90 s. RSPEC_WORKERS=N
bundle exec rake readme:readability    # after a README edit; fails above grade 9
bundle exec rubocop
```

- Run `spec:shared:parallel` before merging a change to driver behavior. PR CI skips the shared specs and only runs them on `main` after the merge: a green PR broke `main` that way on 2026-09-06 and it stayed red for a month.
- Run Minitest and single-worker RSpec one after the other in a checkout. Both clear `spec/tmp` before each example, so one can delete the other's download. Parallel workers have their own `spec/tmp_<index>`.
- To run the suites on a specific browser, set `LIGHTPANDA_BIN=<path>`.
- For a failure tied to a Linux loader, libc or distribution, use [the distro probe](script/distro-probe/README.md).
