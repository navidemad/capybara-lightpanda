# AGENTS.md

## Project Overview

Self-contained Capybara driver for the Lightpanda headless browser. Includes its own CDP client (WebSocket transport, command dispatch, process management) — no external browser-client gem dependency.

```
Capybara → capybara-lightpanda (driver + CDP client) → Lightpanda browser (Zig/V8)
```

## Agent instructions and skills

Edit project instructions in `AGENTS.md` and shared skills and rules in `.agents/`.
`CLAUDE.md` and the skills and rules directories under `.claude/` and `.codex/`
link to those sources. Each tool keeps its settings in its own directory.

Consult `.agents/rules/lightpanda-io.md` for browser constraints and
`.agents/rules/ruby-cdp-peers.md` for peer-driver behavior. When working on
files matched by the `paths` in `finder-hints.md` or `migration-contracts.md`,
read the corresponding rule in `.agents/rules/`.

## Commands

The local suite is Minitest (`test/`). RSpec is retained only for the Capybara
shared-spec battery distributed by the `capybara` gem (`spec/features/session_spec.rb`).

```bash
bundle install                        # Install dependencies
bundle exec rake test:incremental     # PREFERRED: run test files one at a time, skipping ones already passing.
                                      #   Records pass/fail in tmp/test_progress.json. Failed files re-run from scratch.
                                      #   Env: CLEAR=1 resets progress, FAIL_FAST=1 stops on first failure,
                                      #   ONLY=<glob> restricts the file set.
bundle exec rake test                 # Run only test/features/driver_test.rb (~2 min)
bundle exec rake test:unit            # Run test/unit/*_test.rb (~1s)
bundle exec rake test:js              # Run the Bun harness for the injected _lightpanda predicate logic
                                      #   (test/js/*.test.ts, ~0.1s). Dev-only; skips with a notice if Bun is absent.
bundle exec rake test:all             # Run every Minitest file under test/
bundle exec rake spec:shared          # Run spec/features/session_spec.rb (~5-6 min, RSpec — full Capybara shared specs)
bundle exec rake spec:shared:parallel # Same suite split across workers (default: Etc.nprocessors/2; override with RSPEC_WORKERS=N).
                                      #   Partitions examples by CRC32 of full description. ~90s on 4 workers, ~50s on 8.
bundle exec rake suite                # Full suite: test:all + spec:shared
bundle exec rake readme:readability   # README reading level (Flesch-Kincaid grade + share of basic English words). Fails above grade 9.
bundle exec rubocop                   # Lint
bundle exec rubocop -a                # Lint with auto-fix
```

## Architecture Rules

- All CDP classes live under `Capybara::Lightpanda` namespace (Browser, Client, Cookies, etc.)
- `Browser` is composed of include-modules under `lib/capybara/lightpanda/browser/` — `Runtime` (JS evaluation/serialization), `Finder` (element finding), `Navigation` (go_to/back/forward/refresh + readyState fallback), `Modals`, `Console` (consoleAPICalled consumers incl. Turbo sentinels). `browser.rb` keeps lifecycle/reset/reconnect, the at_exit registry, command plumbing, page-state readers, frames, and `wait_for_idle`. Instance variables are initialized in `Browser#initialize` regardless of which module uses them.
- `Browser#go_to` includes a `readyState` polling fallback — do not remove it. Lightpanda's `Page.loadEventFired` is unreliable, and like `Page.domContentEventFired` it carries no frameId and also fires for iframes: readiness waits use the main frame's `Page.frameStoppedLoading` (go_to) and `Page.lifecycleEvent` (click navigation), never those two (`visit_readiness_test.rb`).
- `Browser#back`/`#forward` run `history.back()`/`history.forward()` in the page (`traverse_history`), then `wait_for_idle`: a `pushState` entry is restored in the same document with `popstate`, a cross-document entry is a real navigation the sniff waits out. Do NOT go back to `Page.navigateToHistoryEntry` — Lightpanda reloads the document even for a `pushState` entry (state lost, no `popstate`). Path-changing `pushState` entries stay in the document thanks to our upstream #3763 (10239, in the floor; below it they reloaded, #3726). Pinned by `test/features/history_navigation_test.rb`. `Browser#refresh` uses `Page.reload` (implemented upstream in PR #1992).
- `Cookies#clear` calls `Network.clearBrowserCookies` directly (single CDP round-trip, browser-wide). Pre-PR-#2255 we swept per-origin via `Network.deleteCookies` because the bulk method crashed; once the upstream fix landed (`MINIMUM_NIGHTLY_BUILD = 5817`), the sweep was retired and `Browser#visited_origins` removed.
- `Cookies#all` calls `Network.getAllCookies` (PR #2255, merged 2026-04-27) to return cookies across every origin in the current `BrowserContext`. Per-origin scoping is still available via `Browser#command("Network.getCookies", urls: [...])` for callers that explicitly want it.
- The injected `_lightpanda` bundle lives in `javascripts/` split by concern: `turbo.js` (Turbo activity tracking), `navigation.js` (counts the top page's cross-document `navigate` requests for `wait_for_idle`) and `predicates.js` (DOM visibility/state predicates — `_lightpanda.isVisible`, `isObscured`, `isDisabled`, `isContentEditable`, `visibleText`), with `attach.js` wiring them onto `window._lightpanda` and `banner.js` as a provenance header. None of these files use IIFE/`export`/`import` — `auto_scripts.rb` is the linker: it concatenates them (order: `AutoScripts::PARTS`) inside one IIFE and prepends the `if (window._lightpanda) return;` idempotency guard. Keeping the sources free of module syntax means each parses identically as a classic browser script and as a `new Function(...)` body, which is how the Bun harness (`test/js/`) tests the predicates without a build step. XPath is not polyfilled here — native `Document.evaluate` + `XPathResult` landed in Lightpanda PR #2305 (in nightly ≥6109) and the find paths (`browser/finder.rb`) call them directly. `Browser#create_page` registers the assembled `AutoScripts::JS` via `Page.addScriptToEvaluateOnNewDocument` so Lightpanda auto-injects it on every navigation, and also evaluates it once into the `about:blank` page the target starts on (registration only reaches *later* documents; without it a `find` before the first `visit` raised `ReferenceError: _lightpanda is not defined`, `blank_page_bundle_test.rb`).
- Node identity uses CDP remote object IDs (`Runtime.callFunctionOn` with `this` binding). All node operations route through a single `call` method for centralized error handling. JS function declarations may reference `_lightpanda.*` helpers — the bundle is registered via `Page.addScriptToEvaluateOnNewDocument`, so the namespace exists in every document (top frame and iframes alike). **Lightpanda runs `callFunctionOn` in the top document's context even when `this` is inside an iframe** (verified 2026-10-11 on 1.0.0 and nightly 10426): node JS must reach its window/document through `this.ownerDocument(.defaultView)`, never bare `window`/`document`/`location` — a bare `window.location` in `CLICK_JS` made a link clicked in a frame navigate the whole page (`frame_link_navigation_test.rb`). The same goes for `Runtime.evaluate`: inside `within_frame`, `execute_script`/`evaluate_script`/`evaluate_async_script` pass `frame:` so `Runtime#call_with_args` compiles the script with the frame's own `eval` and calls it from the `<iframe>` element — not in the frame's execution context, whose world can't take the top-context node handles every frame `find` returns (`frame_script_test.rb`).
- `Node#[]` returns resolved URLs for `src`/`href`/`action` attributes via `PROPERTY_OR_ATTRIBUTE_JS` (matching Capybara's expected semantics).
- `Browser#set_viewport` (called from `create_page`) applies the `window_size` option via `Emulation.setDeviceMetricsOverride`. JS-visible viewport only — it moves `window.innerWidth`/`innerHeight` and what `matchMedia`/`@media` evaluate against; it is NOT layout, so nothing reflows and `getBoundingClientRect` stays synthetic. `Options::DEFAULT_WINDOW_SIZE` deliberately mirrors Lightpanda's native `Viewport.default` (1920×1080), not the 1024×768 some drivers default to, so the default is a no-op — do not "fix" it to 1024×768 without accepting that every existing suite's `@media` branches shift.
- `Browser#page_errors` is a **separate buffer from `#console_logs`** and must stay that way. `Console#subscribe_to_page_errors` fills it from `Runtime.exceptionThrown` (uncaught exceptions #3905, unhandled rejections #4096, iframes #4115 — all in the floor), and `Console.page_error_entry` keeps the entry shape the old `errors.js` window listeners produced (1-based line/column, `reason.message` for a rejection), pinned by `test/unit/page_error_entry_test.rb`. Merging the two would diverge from Chrome (`exceptionThrown` ≠ `consoleAPICalled`) and from Playwright/Puppeteer (`pageerror` ≠ `console`), and would break suites asserting `console_logs` holds no errors. Every `consoleAPICalled` consumer filters on `driver_sentinel?`, not on one prefix. The driver's own `Runtime.evaluate`/`callFunctionOn` failures do not emit the event (verified 2026-10-23 on 1.0.2), so they raise `JavaScriptError` and never reach the buffer.
- `Browser#wait_for_idle` (after `click`/`send_keys`/implicit submit) must sniff for the main frame's navigation *start* (`Page.frameStartedNavigating`, non-same-document, `frameId == @target_id`), not just `Runtime.executionContextsCleared`: Lightpanda emits the start ~5 ms after the click but swaps the context only when the response lands. The start can also come 60-125 ms late (1.0.6, ~1 click in 3 under the suite), past `SNIFF_WINDOW`: when the window expires, `navigation_requested?` reads the top page's Navigation API `navigate` count (`javascripts/navigation.js`, fired synchronously at the request, in the floor) and, if the click requested a cross-document navigation, keeps sniffing up to `NAVIGATION_REQUEST_GRACE` (1 s). A request the page cancels or intercepts is un-counted by the wrapped `preventDefault`/`intercept` of its event: counted, every link of a Navigation API router cost the full grace. Pinned by `test/unit/wait_for_idle_navigation_request_test.rb` and `test/js/navigation.test.ts`. The navigation ends on the main frame's new default context, `Page.frameStoppedLoading`, or `Network.loadingFailed` for its Document request — a refused connection emits only the last, and missing it hangs the click for the full timeout. Then `wait_for_document_ready` waits for the main frame's `DOMContentLoaded` `Page.lifecycleEvent` (or its `load`, the main frame stopping, or the request failing), falling back to polling `readyState == "complete"`: the new context exists before the page's module scripts (Stimulus, Turbo, Bootstrap data-api) run, and an action sent in that gap is lost. The turbo sentinel must not end the sniff — Turbo goes busy then idle within ms on a link it hands to the browser, before the navigation start arrives. Pinned by `test/features/click_navigation_wait_test.rb`.
- `Node#hover` uses native CDP mouse movement at the element’s viewport coordinates. The browser sends the pointer boundary events, including the non-bubbling `mouseenter` that Stimulus hover menus use. CSS `:hover` matches the pointer target and its ancestors on every supported version (upstream #4984).
- `Node#set` on `<input type=file>` routes through `Browser#set_file_input_files` → `DOM.setFileInputFiles` (PR #2635), which sets `input.files` + fires `change`; multipart form submission then carries the bytes (PR #2654, `webapi/net/FormData.zig`). Both halves are guaranteed by the `MINIMUM_NIGHTLY_BUILD` floor — `attach_file` uploads end-to-end.
- Frame switching stores Node objects in `Browser#frame_stack`. Finding within frames uses `callFunctionOn` on the iframe element to scope to its `contentDocument`. XPath finding in iframes works natively (per-frame `Document.evaluate` from PR #2305). A cross-origin iframe has no reachable `contentDocument`: its frame JS throws `CROSS_ORIGIN_FRAME_MARKER` and `Browser#in_frame_scope` reruns the call on the frame's own `document`, evaluated in the frame's execution context (tracked in `@frame_contexts` by frameId), where `callFunctionOn` then runs. Keep the same-origin path first: it costs no extra round trip (`cross_origin_frame_test.rb`).
- Modal handling uses Lightpanda's pre-arm model (`LP.handleJavaScriptDialog`, PR #2261). `Browser#accept_modal`/`#dismiss_modal` send the LP command BEFORE the action that triggers the dialog; Lightpanda stashes the response and consumes it when the dialog opens. `Page.javascriptDialogOpening` is still subscribed to capture the message text for `find_modal`. We do NOT call `Page.handleJavaScriptDialog` — it deliberately errors with "No dialog is showing" and points clients at the LP method.

- `STATE_MACHINES.md` maps every explicit and implicit state machine (process, transport, session, navigation events, Turbo tracker, modal pre-arm, network, …) with its invariants and transition tables, plus the defects found against them. Update it in the same change whenever lifecycle or event-driven state changes.

## Lightpanda Browser Limitations

These are browser-level limitations, not fixable in this gem:

- No rendering engine → no screenshots, no real scroll/resize, hardcoded 1920×1080 layout metrics. `getComputedStyle` is partial: CSSOM merged (PR #1797) so `checkVisibility`/inline styles work, but cascade-resolved property lookups don't.
- `Page.loadEventFired` may never fire on complex JS pages — `Browser#go_to` keeps a `readyState` polling fallback.
- `Page.handleJavaScriptDialog` deliberately errors — use `LP.handleJavaScriptDialog` pre-arm (PR #2261, in nightly ≥5900). Already wired through `Browser#accept_modal`/`#dismiss_modal`.
- `Page.addScriptToEvaluateOnNewDocument` works (PR #1993, merged 2026-03-30) — `Browser#create_page` registers the assembled `AutoScripts::JS` bundle (from `javascripts/`) once per session.

## Testing

Run Minitest and single-worker RSpec sequentially in a checkout. Both clear
`spec/tmp` before each example and can delete another test's download before
it is read. Parallel RSpec workers use separate `spec/tmp_<index>` directories
(verified 2026-12).

PR CI does not run the Capybara shared battery: the `capybara-specs` job is `if: github.event_name == 'push'`, so it only runs on `main` after merge. Run `bundle exec rake spec:shared:parallel` locally before merging anything that touches driver behavior — a green PR turned `main` red this way on 2026-09-06 and stayed red for a month.

To test against a real Rails app, add `gem "capybara-lightpanda", path: "../capybara-lightpanda"` to the app's Gemfile and run with `BROWSER=lightpanda bundle exec rails test test/system/`.

Keep real-app application code and assertions intact when fixing migration failures. Make compatibility changes in the gem or the upstream browser.

For Linux loader, libc or distro-specific browser failures, use [the distro probe](script/distro-probe/README.md) to compare images with a local Capybara session or a supplied browser build.

To reproduce a real-apps CI failure locally, use the boot harness rather than setting the app up by hand: `script/real-app/boot.sh <target>` then `script/real-app/spec.sh <target> <spec> -e "<example>"`. It ports `.github/workflows/real-apps.yml` step for step (reading the matrix out of it, so it can't drift), captures `console_logs` + `network.traffic` per failing example, and names the `causes.yml` entry the failure matches. See `script/real-app/README.md`.

For Advent, keep spec paths first in the local RSpec command. The app scans
`ARGV.join` for a word boundary before `spec/system`. After `--out report.json`
it sees `report.jsonspec/system` and selects zero examples (verified 2026-12).

For the constrained Forem benchmark, run both pg_dump and pg_restore
inside the pg16 containers. The ubuntu-26.04 host tools emit
`SET transaction_timeout = 0`, which PostgreSQL 16 rejects before the
first trial (verified 2026-12, Actions run 50181321786).

For the Advent target, load the SQLite test schema directly. On a fresh database
`db:prepare` also seeds demo users and questions, which collide with the specs'
usernames and publication dates. If running checkouts side by side, give each
Thruster server its own HTTP/Puma and broadcast ports, and point the test
`websocket_url` in `config/anycable.yml` at that checkout's HTTP port. An
incorrect URL can connect to another checkout and fail only cross-session
broadcast assertions (verified 2026-12).

## Reference: Ferrum Gem

When implementing new CDP features or improving existing ones, refer to [Ferrum](https://github.com/rubycdp/ferrum) (Ruby CDP client for Chrome) for design inspiration — especially for API patterns, error handling, and Capybara driver conventions. However, always adapt for Lightpanda's constraints: missing CDP methods, unreliable events, async navigation, and crash recovery. Never blindly copy Ferrum patterns that assume Chrome behavior (e.g., synchronous `Page.navigate`, `Page.reload`, `getAllCookies`).

## Sync Upstream

Run `/sync-upstream` (or ask your agent to run the sync-upstream skill) to check Lightpanda's upstream repo for CDP changes, fixed bugs, and new capabilities. This updates `.agents/rules/lightpanda-io.md`.

<!-- gitnexus:start -->

# GitNexus — Code Intelligence

This project is indexed by GitNexus as **capybara-lightpanda** (985 symbols, 2683 relationships, 83 execution flows). Use the GitNexus MCP tools to understand code, assess impact, and navigate safely.

> If any GitNexus tool warns the index is stale, run `gitnexus analyze` in terminal first.

## Always Do

- **MUST run impact analysis before editing any symbol.** Before modifying a function, class, or method, run `gitnexus_impact({target: "symbolName", direction: "upstream"})` and report the blast radius (direct callers, affected processes, risk level) to the user.
- **MUST run `gitnexus_detect_changes()` before committing** to verify your changes only affect expected symbols and execution flows.
- **MUST warn the user** if impact analysis returns HIGH or CRITICAL risk before proceeding with edits.
- When exploring unfamiliar code, use `gitnexus_query({query: "concept"})` to find execution flows instead of grepping. It returns process-grouped results ranked by relevance.
- When you need full context on a specific symbol — callers, callees, which execution flows it participates in — use `gitnexus_context({name: "symbolName"})`.

## Never Do

- NEVER edit a function, class, or method without first running `gitnexus_impact` on it.
- NEVER ignore HIGH or CRITICAL risk warnings from impact analysis.
- NEVER rename symbols with find-and-replace — use `gitnexus_rename` which understands the call graph.
- NEVER commit changes without running `gitnexus_detect_changes()` to check affected scope.

## Resources

| Resource                                             | Use for                                  |
| ---------------------------------------------------- | ---------------------------------------- |
| `gitnexus://repo/capybara-lightpanda/context`        | Codebase overview, check index freshness |
| `gitnexus://repo/capybara-lightpanda/clusters`       | All functional areas                     |
| `gitnexus://repo/capybara-lightpanda/processes`      | All execution flows                      |
| `gitnexus://repo/capybara-lightpanda/process/{name}` | Step-by-step execution trace             |

## CLI

| Task                                         | Read this skill file                                        |
| -------------------------------------------- | ----------------------------------------------------------- |
| Understand architecture / "How does X work?" | `.agents/skills/gitnexus/gitnexus-exploring/SKILL.md`       |
| Blast radius / "What breaks if I change X?"  | `.agents/skills/gitnexus/gitnexus-impact-analysis/SKILL.md` |
| Trace bugs / "Why is X failing?"             | `.agents/skills/gitnexus/gitnexus-debugging/SKILL.md`       |
| Rename / extract / split / refactor          | `.agents/skills/gitnexus/gitnexus-refactoring/SKILL.md`     |
| Tools, resources, schema reference           | `.agents/skills/gitnexus/gitnexus-guide/SKILL.md`           |
| Index, status, clean, wiki CLI commands      | `.agents/skills/gitnexus/gitnexus-cli/SKILL.md`             |

<!-- gitnexus:end -->
