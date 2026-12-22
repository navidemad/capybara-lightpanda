# Templates

Load this file when reaching Step 4 (implementation), Step 6 (reproducer), Step 7 (issue), Step 8 (PR), or Step 9 (report). The fenced blocks below use ` ```` ` (four backticks) on the outside so the inner ` ``` ` mermaid/markdown fences survive copy-paste — strip the outer fence when pasting into GitHub.

Sections:

- [Implementation prompt (Step 4)](#implementation-prompt-step-4) — TDD brief for the Zig change
- [CDP test gotchas (Step 4)](#cdp-test-gotchas-step-4) — non-obvious behaviors of `src/server/cdp/testing.zig` that bite first-time test authors
- [Reproducer skeleton (Step 6)](#reproducer-skeleton-step-6) — `repro.js` + `repro.sh` with the non-default `chrome-remote-interface` config Lightpanda needs
- [Issue body (Step 7)](#issue-body-step-7) — bug report with broken-vs-expected sequence diagrams
- [Commit message (Step 8)](#commit-message-step-8) — area-prefixed, includes `Closes #<n>`
- [PR description (Step 8)](#pr-description-step-8) — review question, observed evidence, and relevant performance costs
- [Final report to user (Step 9)](#final-report-to-user-step-9) — what shipped, what's next

---

## Implementation prompt (Step 4)

Use this as a self-contained brief. Two ways to apply it:

- **Inline** — work through the TDD steps yourself in the current conversation. Default if the change is small (single file, <100 LOC).
- **Subagent** — spawn a `general-purpose` agent with the prompt as `prompt:`. Better when the change spans multiple Zig files or you want to keep the main context lean.

Either way, fill in the `<...>` placeholders before applying — the prompt assumes a self-contained brief, no outside context.

````
**Context**: Working in `/Users/navid/code/upstream/browser`, the Lightpanda browser
(Zig 0.17 + V8). Branch `fix-<id>-<slug>`. Need to fix item `<ID>` from the
gem's upstream wishlist: `<one-line description>`.

**Today's behavior**: `<copy from wishlist>`

**Want**: `<copy from wishlist>`

**Where to look**:
- Primary: `<file from file-mapping.md>`
- Related: `<any test fixtures or sibling files>`

**TDD steps** (local builds are fast — global mise pin handles Zig 0.17, `build.zig` finds the prebuilt V8 that `make download-v8` cached in the checkout, so `zig build check` finishes in <10s and a filtered `zig build test` in 30s–2min):

1. Write a failing test in `<test file>` that exercises the bug. For CDP fixes
   use `test "cdp.<Domain> <method>"` blocks in the domain `.zig` file
   (pattern: see existing tests in `src/server/cdp/domains/network.zig`). For JS API
   fixes use HTML fixtures under `src/browser/tests/<area>/` (pattern: see
   `src/browser/tests/element/duplicate_ids.html` from PR #2244). Before
   adding a `test "..."` block in `webapi/<File>.zig`, consult the
   "Directory test runners" table in `references/file-mapping.md` — many
   webapi files own an entire `tests/<dir>/` directory via
   `htmlRunner("<dir>", .{})` and an extra block duplicates work.
2. Run the targeted test against unmodified production and confirm it
   **fails**:
   `TEST_FILTER='<test name>' zig build test`.
   Both halves of `TEST_FILTER` are substring matches via `std.mem.indexOf`
   — be specific (e.g. `'WebApi: Element#attribute_value_escapes.html'` for
   an HTML fixture, `'cdp.network: clearBrowserCookies'` for a Zig unit test).
3. Implement the fix in `<primary file>`. Keep the diff minimal — no
   surrounding cleanup, no formatting churn unrelated to the fix.
4. Re-run the targeted test and confirm it **passes**. Then run
   `zig build check` (project-wide type-check) and
   `zig build test` (full unit-test suite, no filter) to
   catch regressions in adjacent code. Cross-reference any failures against
   the "Known-flaky-on-macOS tests" list in `build-and-test.md` — only investigate
   failures NOT on that list.
5. Toggle the fix off and confirm the targeted test **fails again** — this
   proves the test exercises the fix, not some unrelated path. Use the
   pattern that matches where the test lives (full detail in `SKILL.md`
   Step 4a):
   - **Test in the same `.zig` file as the fix** (common for CDP changes):
     surgically `Edit` the production lines back to their pre-fix shape;
     don't `git stash` (sweeps the new test out alongside the fix and the
     re-run reports `0 of 0 tests passed`).
   - **Test is an HTML fixture under `src/browser/tests/<dir>/`** (common
     for `htmlRunner` directories): `git checkout $(git merge-base origin/main HEAD) -- <production-file>`,
     then restore via `git checkout HEAD -- <production-file>` AFTER
     committing the fix (HEAD == main pre-commit means the restore is a
     silent no-op that loses your fix).
   Restore the fix and confirm the targeted test passes once more before
   moving on.
6. Document any spec/CDP-protocol assumption in a code comment **only if** the
   assumption is non-obvious from the code itself.
````

---

## CDP test gotchas (Step 4)

The `src/server/cdp/testing.zig` harness is the standard scaffold for `test "cdp.<Domain> <method>"` blocks, but a few non-obvious behaviors will burn an iteration if you don't know them up front.

- **`expectSentEvent("Method", .{}, .{})` is a *strict* empty-object match, not a wildcard.** The `params: .{}` parameter serializes to JSON `"params": {}` and is deep-compared against the received message. Real CDP events almost always carry a populated `params` object (e.g. `Page.frameNavigated` has `params.frame.{id, loaderId, url, ...}`), so an empty-struct expectation never matches and the assertion times out with `ErrorNotFound` on a perfectly-correct fixture. Two workable alternatives:
  - Match a discriminating field: `try ctx.expectSentEvent("Page.frameNavigated", .{ .frame = .{ .loaderId = "LID-0000000002" } }, .{})`. Mind that the loader/frame ID counters are **shared across tests in the same `zig build test` run** — don't hard-pin a value if your test order isn't deterministic.
  - Skip event matching entirely and drain the runner: `var runner = try bc.session.runner(.{}); try runner.wait(.{ .ms = 2000 });`. Cleaner when you only need "navigation finished, now I'll inspect the frame state" without caring which event fired.
- **`Frame.navigate` asserts `_load_state == .waiting`.** A second direct `frame.navigate(...)` on a frame that already loaded panics with `frame.renavigate`. The CDP-side handlers (`navigate`, `doReload` in `src/server/cdp/domains/page.zig`) work around this: they call `frame.navigate` only while `canNavigateInPlace` holds (state `.waiting`, main world untouched) and otherwise go through `session.initiateRootNavigation`. Mirror that pattern in tests that want to drive multiple navigations on the same browser context — or do the second navigation *as the first* on a context you set up by hand (`cdp_inst.createBrowserContext()` + `bc.session.createPage()`).
- **`loadBrowserContext({ .url = "..." })` does a GET only.** There's no parameter for `method` / `body` / `header`. If your test needs the first navigation to be POST, hand-roll the setup (`createBrowserContext` → set `bc.id`/`session_id`/`target_id` → `bc.session.createPage()` → `frame.navigate(url, .{ .method = .POST, .body = ..., .header = ... })`) instead of trying to bend `loadBrowserContext`.
- **Adding HTTP routes goes in `src/testing.zig`'s `testHTTPHandler`.** It's a flat `if (std.mem.eql(u8, path, ...))` chain that responds via `req.respond(...)`. The handler runs synchronously per request; `req.head.method` gives the HTTP method, and you don't have to read or discard the request body before responding. Reuse existing routes (`/xhr`, `/xhr/json`) where possible to keep the test surface small.
- **`loadBrowserContext({ .url = "anything.html" })` creates a real V8 JS context even when the URL 404s.** The test HTTP handler responds with a 404 for any unmapped path under `/src/browser/tests/`, but `frame.navigate` still initializes the JS runtime. Existing tests like `cdp.frame: addScriptToEvaluateOnNewDocument` lean on this — `hi.html` doesn't exist on disk. Useful when your test only needs JS execution, not fixture content. If you want a *real* fixture, drop one in `src/browser/tests/cdp/` (CDP-test-specific area; the directory test runners ignore it) and reference it as `.url = "cdp/<name>.html"`.
- **Driving JS in a test and reading values back: use `frame.js.localScope` + `ls.local.exec`, not Runtime.evaluate.** Pattern (verbatim from `cdp.frame: addScriptToEvaluateOnNewDocument`):
  ```zig
  const frame = bc.session.currentFrame() orelse unreachable;
  var ls: js.Local.Scope = undefined;
  frame.js.localScope(&ls);
  defer ls.deinit();
  const v = try ls.local.exec("confirm('proceed?')", null);
  try testing.expectEqual(true, v.toBool());
  ```
  `Value` conversions: `.toBool()` (bool), `.toI32() !i32`, `.toStringSlice() ![]u8`, `.isNull() bool`, `.isUndefined()`, `.isTrue()`. Cheaper than going through `Runtime.evaluate` + `expectSentResult` — the test reads the JS value directly without a CDP round-trip.
- **`cmd.params(struct{...})` returns `?T`, not `T`.** Required params: unwrap with `orelse return error.InvalidParams`. Optional params: declare them with `?T = null` defaults inside the struct. The pre-existing pattern across `src/server/cdp/domains/*.zig` is `(try cmd.params(struct{...})) orelse return error.InvalidParams`.
- **`expectSentResult(null, .{ .id = N })` asserts a successful empty response** — i.e. the dispatch handler called `cmd.sendResult(null, .{})`. Matching shape on the wire: `{"id": N, "result": {}}`. Use this for any handler whose contract is "no payload, just success" (`Page.handleJavaScriptDialog`, `Network.clearBrowserCookies`, `Page.enable`, etc.).

---

## Reproducer skeleton (Step 6)

**First decide whether you need CDP at all.** For pure JS-visible behavior (getters, constructors, DOM APIs — no CDP events, navigation waits, or network) the whole harness collapses to `lightpanda fetch --dump html` + a static page that writes its verdict into the DOM: no Node, no `ws`, no serve/attach dance, and the maintainer runs it with just the binary + python3. Pattern: page script probes the behavior, appends human-readable lines plus machine-greppable `verdict-*: ...` lines into a `<pre id=out>`; `repro.sh` serves the dir, runs `fetch --dump html`, greps the verdicts, exits 1 on bug / 0 on fix (guard verdicts for behavior the fix must NOT change are cheap and catch over-fixing). Remember `--dump html` — without it `fetch` exits 0 with empty stdout. Reference implementation: `/Users/navid/code/upstream/browser/repro/a53-mouseevent-fractional-coords/`. Only fall through to the CDP skeleton below when the bug genuinely needs protocol traffic.

Use raw `ws` (not `chrome-remote-interface`) and the vendored helpers in `references/probe-lib/cdp.js`. Two reasons:

- **Lightpanda fights `chrome-remote-interface` at every layer.** `/json/list` returns `[]` (errors `No inspectable targets` — workaround: `target: 'ws://...'`). `/json/protocol` returns 404 (errors `Not found` — workaround: `local: true`). After both workarounds, the default flow still assumes a single implicit session, but Lightpanda needs `Target.createTarget` + `Target.attachToTarget` returning a `sessionId` that has to be passed on every subsequent call. Once you've stacked all three patches, c-r-i is no shorter than raw `ws`.
- **The probe-lib already wraps the right pattern**, so each new probe is ~30 LOC of orchestration instead of re-inventing `makeClient` + the attach flow. See `references/probe-lib/README.md` for the full rationale and copy-into-repro instructions.

Plus a third gotcha that's not specific to Lightpanda but bites silently: a stale `lightpanda serve` left over from a previous run will keep answering CDP without ever loading the new test fixture, so the reproducer's readiness loop must do more than check that the port is open. The skeleton kills any prior listener on the CDP/HTTP ports, then probes `/json/version` and asserts the `Browser` field starts with `Lightpanda` before driving the harness.

### Files in the repro directory

Copy these into `repro/<id>-<slug>/` (gitignored — see Step 6a). The repro must stay self-contained: copy `cdp.js` from probe-lib alongside, don't `require` paths outside the directory.

```bash
cp .agents/skills/lightpanda-upstream-pr/references/probe-lib/cdp.js \
   /Users/navid/code/upstream/browser/repro/<id>-<slug>/cdp.js
```

Cap the harness at ~80 lines of shell + ~50 lines of orchestration in `probe.js` (the helpers in `cdp.js` don't count). If the bug needs more, isolate further.

`probe.js` (CDP driver, using probe-lib):

````
// <one-line description: what assertion distinguishes broken vs. fixed>
const { connect } = require('./cdp.js');

(async () => {
  const c = await connect();
  await c.navigate('http://127.0.0.1:8765/');

  // <fire the action that exposes the bug, e.g.:>
  // await c.eval('document.querySelector("#submit").click()');

  // <wait for the observable side-effect, e.g.:>
  // const ok = await c.waitFor('window.location.href.includes("/expected")');

  c.close();
  // process.exit(ok ? 0 : 1);  -- exit 0 = fix in place, exit 1 = bug reproduces
})().catch(e => { console.error(e); process.exit(2); });
````

`repro.sh` (harness — same as before, just runs `node probe.js`):

````
#!/usr/bin/env bash
# <one-line description of what the script asserts>
#
# Prerequisites: node >= 18, python3, a lightpanda binary on PATH or LIGHTPANDA_BIN=...
# Run:           ./repro.sh
# Expected today (bug): <exact observed output>     exit 1
# Expected after fix:   <exact expected output>     exit 0

set -euo pipefail

REPRO_DIR="$(cd "$(dirname "$0")" && pwd)"
LIGHTPANDA_BIN="${LIGHTPANDA_BIN:-lightpanda}"
HTTP_PORT="${HTTP_PORT:-9580}"
CDP_PORT="${CDP_PORT:-9222}"

# Kill any prior listeners on our ports — a stale lightpanda will silently
# keep answering CDP and break the harness (the new target is created against
# the wrong browser). This is the root cause; the readiness probe below
# defends against it as a backup.
lsof -ti:"$CDP_PORT"  2>/dev/null | xargs -r kill 2>/dev/null || true
lsof -ti:"$HTTP_PORT" 2>/dev/null | xargs -r kill 2>/dev/null || true

PIDS=()
cleanup() {
  for pid in "${PIDS[@]:-}"; do kill "$pid" 2>/dev/null || true; done
}
trap cleanup EXIT

cd "$REPRO_DIR"
python3 -m http.server "$HTTP_PORT" >http.log 2>&1 &
PIDS+=("$!")

LIGHTPANDA_DISABLE_TELEMETRY=true \
  "$LIGHTPANDA_BIN" serve --host 127.0.0.1 --port "$CDP_PORT" >lightpanda.log 2>&1 &
PIDS+=("$!")

# Readiness probe: assert the listener is *Lightpanda*, not a stale Chrome or
# a port collision answering 200s. /json/version must contain "Lightpanda".
for _ in $(seq 1 50); do
  body="$(curl -fsS "http://127.0.0.1:${CDP_PORT}/json/version" 2>/dev/null || true)"
  if [[ "$body" == *'"Browser": "Lightpanda'* ]]; then break; fi
  sleep 0.1
done

if [ ! -d node_modules/ws ]; then
  npm install --no-save --silent ws
fi

exec node probe.js
````

### Run order: pre-fix → post-fix → draft issue body

Step 6c says to verify the repro pre-fix (against installed nightly, exit 1) and post-fix (against local debug build, exit 0). **Do both before drafting Step 7's issue body**, because the issue body's `Today` and `Expected after the fix` blocks should paste the actual exit lines verbatim — not paraphrased. Order:

1. Build the local debug binary (`zig build`) — only needed once per branch.
2. `bash repro.sh` against installed nightly → capture exit code + last 5 lines of output.
3. `LIGHTPANDA_BIN=<worktree>/zig-out/bin/lightpanda bash repro.sh` → capture exit code + output.
4. *Then* draft `/tmp/<id>-issue-body.md` (Step 7a), pasting both captured outputs into the `Run` section.

Reference implementation (already verified to exit 1 against bug / format-correct against fix): `/Users/navid/code/upstream/browser/repro/a20-form-attrs-on-submitter/`.

---

## Mermaid gotchas (Step 7 + Step 8)

GitHub's mermaid renderer is stricter than the playground; bugs that look fine in raw markdown silently fail to render. Two patterns to avoid:

- **Quoted node labels with backslash escapes or HTML entities.** `A["selector with \"quotes\""]` and `A["uses &#92; backslash"]` both trip GitHub's parser with `Unable to render rich display — Parse error on line 2`. Use plain unquoted labels (`A[selector with backslash escape]`) and put the literal selector / characters in the prose or a code block above the diagram. Diagrams illustrate flow, not literal syntax — let the prose carry the exact bytes.
- **Long labels with internal punctuation.** Even unquoted, parens/brackets/colons inside a label can confuse the parser. Keep labels to short noun phrases (`parser walks string`, `escape decoded`, `attribute matched`) and let the arrows + nearby prose explain the semantics.

If the visual-verification snapshot at Step 7c / 8d shows the diagram source rendering as a `mermaid` code block instead of a graph, this is almost always the cause. Strip quotes/escapes from labels and re-publish.

---

## Issue body (Step 7)

````markdown
## Summary

<one paragraph describing the bug in CDP / browser-spec terms. No framework names. State the API surface (CDP method, JS API, DOM mutation pattern) and the observed wrong behavior.>

## Today's behavior

<two or three sentences: which CDP method or JS API, which event, which API surface. Include the exact wrong response/state.>

```mermaid
sequenceDiagram
    participant Client as CDP Client
    participant LP as Lightpanda
    participant V8 as V8 / DOM
    Client->>LP: <CDP method or JS API call>
    LP->>V8: <internal call>
    V8-->>LP: <wrong intermediate state>
    LP-->>Client: <observed wrong response>
    Note over LP,V8: <where in src/ the wrong behavior lives>
```

## Expected behavior

<spec citation: HTML Living Standard section URL, CDP protocol reference URL, or Chrome behavior reference. State exactly what should happen.>

```mermaid
sequenceDiagram
    participant Client as CDP Client
    participant LP as Lightpanda
    participant V8 as V8 / DOM
    Client->>LP: <same call>
    LP->>V8: <correct internal call>
    V8-->>LP: <correct intermediate state>
    LP-->>Client: <correct response>
```

## Reproducer

Self-contained: one HTML fixture + one shell script. Runs against a fresh `lightpanda serve` with no Ruby/Node ecosystem dependencies (or one `npm install --no-save chrome-remote-interface` if the CDP client is Node).

`repro.html`:
```html
<paste minimal HTML>
```

`repro.sh`:
```bash
<paste shell script>
```

(Optional) `repro.js`:
```js
<paste Node CDP driver if needed>
```

**Run**: `bash repro.sh`
- Today: prints `<exact observed output>` and exits 1.
- Expected: prints `<exact expected output>` and exits 0.

## Likely fix location

`src/<path>/<file>.zig` — `<function name>`. <one-line about what changes; no implementation specifics — that's the PR's job>.

## Environment

- Lightpanda: <commit sha or `main` HEAD>
- OS: <darwin/linux>
- CDP client: <curl / chrome-remote-interface vX.Y.Z>
````

### Filing it

Stage the body via the `Write` tool to `/tmp/<id>-issue-body.md`, then pass `--body-file`. Don't shell out a heredoc — body content frequently contains substrings (`process.env.X`, dotfile paths) that trip local pre-tool hooks; `--body-file` sidesteps them and makes re-publish a single command.

```bash
gh issue create --repo lightpanda-io/browser \
  --title "<title — area: short description>" \
  --body-file /tmp/<id>-issue-body.md
```

Capture the issue number from the response (e.g., `https://github.com/lightpanda-io/browser/issues/2400` → `2400`). The PR description and commit message both reference this number — wrong number means broken auto-close.

---

## Commit message (Step 8)

```
<area>: <one-line summary, imperative mood>

<2-4 sentence body explaining root cause and fix in CDP/browser-spec terms.
No framework jargon. No mention of capybara-lightpanda or any specific
downstream consumer.>

Closes #<issue-num>
```

Match the project's commit style — check `git log --oneline -20` for examples. Lightpanda uses lowercase area prefixes (`cdp:`, `dom:`, `forms:`, `page:`, `runtime:`, `network:`).

---

## PR description (Step 8)

Lead with the observable behavior. When the maintainer needs to decide a compatibility or performance trade-off, put the question and its consequence in the opening. Use exact API and symbol names so the description is searchable.

````markdown
<Trigger, previous result, and patched result in one or two sentences.>

Closes #<issue-num>

## Change

<Identify the code path and the decision that changes. Cite the relevant spec where it explains the choice.>

## Evidence

- <Named regression or linked issue probe, same input> — baseline: <observed result>; patched: <observed result>.
- <Additional control or integration result, if useful. Identify the platform or companion patches it required.>
````

A value change such as `block` → `inline-block` can stand on its own. Add a table for platform-dependent results or one diagram when branches or event order would be hard to follow in prose. Report suite totals after the targeted observation. If a probe ran on only one revision, say which one.

### When to include `## Performance`

The implementing agent answers three questions when a patch could materially affect runtime, memory or I/O, or when it claims a speedup. Omit the section when there is no material performance question.

1. **What pays, and how often?** Identify the operation, allocation or retained data and its frequency. An allocation per navigation and one per style read have different costs.
2. **What is the cheapest check that answers the question?** For a packed struct, compare bytes per entry. For a repeated traversal, exercise the same reads at increasing row sizes on the base and patch. Keep the machine and build mode fixed. Give the fixture or command, input sizes, metric and units. For timings, include the run count and spread.
3. **What conclusion does the evidence support?** State the observed change for that workload. If runtime impact is unmeasured, describe the extra work and what determines its size. Keep broader claims within the limits of the measurement.

Bring in a performance specialist only when designing or interpreting the measurement needs specialist judgment: for example, the workload's representativeness is disputed, noise obscures the effect, or a hot-path decision depends on distinguishing competing explanations. Give the specialist the decision to resolve, the workload and any existing results. The author incorporates the supported conclusion into the draft before independent review.

#### When a benchmark shows a slowdown

1. **Check what each revision did.** Keep the original base-to-PR result and record the observable outcome on each build. If the base skipped work, add a control on the same fixture that produces the patched outcome. For example, assign the known caret endpoint, explicitly focus and restore the known dialog target, or call `togglePopover()` after the same click. Assert the selection, focus sequence or toggle events the workload depends on.
2. **Locate the extra work.** Compare the control with the feature and profile the affected path if attribution is unclear. State what the control bypasses, such as discovering a target. If the API path or timing method differs, explain what the comparison can establish. Avoid assigning the whole difference to one operation. If equivalent behavior cannot be reproduced, report that limit.
3. **Confirm a candidate before pushing it.** Compare the PR head before optimization with the candidate using the original benchmark. Keep the fixture, input sizes, timing boundaries, build mode and machine fixed. Assert equivalent outcomes, warm up both builds and alternate run order. Report the revisions, median paired change, spread and how many pairs improved. If noise obscures the result, repeat the original workload. Push the optimization only when that benchmark shows a reproducible gain on the affected workload and its controls support the conclusion. If results remain mixed across runs or input sizes, keep the existing code and record the experiment in the PR.

Do **not** mention `capybara-lightpanda` or the wishlist by name. The fix should stand on its own merits — Lightpanda is a browser used by many clients, and naming one downstream consumer biases reviewers. Refer to "downstream CDP clients" generically if context demands.

---

## Final report to user (Step 9)

```
Item: <ID> — <title>
Branch: fix-<id>-<slug>
Issue: <URL>
PR:    <URL>
Follow-ups filed during review: <list issue URLs, or "none">
  └─ Each follow-up is separate scope. They will NOT auto-close when this PR
     merges, even when cross-referenced in the body — only the literal
     `Closes #<n>` line in this PR's body triggers auto-close, and that
     line points at <issue from Step 7> only. Each follow-up needs its own PR.

Diff: <files changed>, <lines>
Tests: <new Zig test names>
Reproducer: repro/<id>-<slug>/repro.sh — exits 1 on main, 0 with PR
Validation: <one-line — did the gem's workaround become deletable in principle? yes/no/partial>

Next:
- Wait for nightly to ship the fix.
- Follow-up gem PR: delete <workaround> in /Users/navid/code/personal/capybara-lightpanda when nightly drops.
- When the PR merges (and again when the fix ships in a tagged nightly), refresh the wishlist annotation in `references/upstream-wishlist.md` for `<ID>` — flip status from `(open as of YYYY-MM-DD)` to `merged ...` / `shipped in <nightly>`. The `/sync-upstream` skill audits this if you'd rather batch it.
- For each follow-up issue listed above: open its own branch + PR later, applying this skill end-to-end.
```

If you stopped before submitting (because the bug was already fixed, a duplicate exists, or the fix needed design discussion), the report explains why and what's needed to unblock — no issue/PR URL, but if you filed an issue without a PR, surface that URL.
