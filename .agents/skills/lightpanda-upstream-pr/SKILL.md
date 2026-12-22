---
name: lightpanda-upstream-pr
description: >-
  Take one Lightpanda upstream contribution from the wishlist (references/upstream-wishlist.md, Section A bug or Section B missing method) to an open PR. Verifies the bug on the current nightly, fixes the Zig code in /Users/navid/code/upstream/browser with a Zig test, builds a reproducer that needs only Lightpanda and CDP, files the issue, then opens the PR that closes it. Also verifies an existing upstream branch and answers maintainer review. Use when the user says "fix A63 upstream", "tackle the next Lightpanda bug", "open a PR for the scrollIntoView bug", "implement B21 upstream", "file an issue and PR for the setTimezoneOverride gap", "branch X is done, verify it" or "address the maintainer review on PR 123" about lightpanda-io/browser. Not for gem-side code changes, nor for general upstream reconnaissance (use sync-upstream).
---

# Lightpanda Upstream PR

Drive **one** Section A or Section B item from `references/upstream-wishlist.md` to a merged-quality upstream PR. This skill is **end-to-end implementation**, not reconnaissance — you write Zig, run Zig tests, push a branch, and open the PR.

Two repos are in play. Keep them straight:

| Path                                    | Role                                    | What this skill edits                                                                                                       |
| --------------------------------------- | --------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `/Users/navid/code/personal/capybara-lightpanda` | The gem (Ruby). Source of the wishlist. | NOTHING — only reads `references/upstream-wishlist.md` (this skill's own reference) and gem workaround sources for context. |
| `/Users/navid/code/upstream/browser`             | Lightpanda upstream (Zig).              | All edits land here. New branch, new commit, PR opened from here.                                                           |

The gem stays untouched in this skill. Removing the gem-side workaround happens in a **separate** turn after the upstream PR merges — never speculatively delete a workaround in the same session as the fix.

## Reference files (load when needed)

- `references/upstream-wishlist.md` — source of truth for the Section A (`A<n>`) and Section B (`B<n>`) items. IDs are stable but not contiguous: resolved items are struck through or removed. Read at Step 0.
- `references/file-mapping.md` — wishlist item → gem-side workaround file + upstream Zig source file, plus a directory test-runner table for `webapi/`. Read at Steps 1c, 3, and 4.
- `references/templates.md` — implementation prompt, reproducer skeleton, issue body, commit message, PR body, final report. Read at Steps 4, 6, 7, 8, 9.
- `references/visual-verification.md` — GitHub markdown rendering checklist used by Steps 7c and 8d.
- `references/gfm-features.md` — advanced GitHub-flavored-markdown features (alerts, `<kbd>`, `<details>`, mermaid, color swatches). Optional polish for issue/PR bodies at Steps 7 and 8.

- `references/build-and-test.md` — toolchain pin, prebuilt V8, macOS SDK workaround, build commands and timings, known-flaky tests. Read before the first build.
- `references/verify-existing-branch.md` — read instead of Steps 0–9 when the user says a branch or PR is done and asks to verify it.
- `references/maintainer-review.md` — read instead of Steps 0–9 when the user asks to analyze or answer review comments on a PR.

## Audience: write for a Zig browser engineer, not a Rubyist

The Lightpanda maintainer works in Zig + V8 on a browser engine. They are **not** familiar with Ruby, Rails, ActiveRecord, Capybara, RSpec, Turbo, Stimulus, or any Ruby-side framework. Every issue body, PR description, commit message, and reproducer must land for that audience or it gets ignored.

Hard rules:

- **Never reproduce a bug with a Ruby/Capybara/RSpec test.** Reproducers must run with only Lightpanda + a CDP client the maintainer can run in 30 seconds: `curl` over websocket, a tiny Node script using `chrome-remote-interface`, or `lightpanda fetch` against a static HTML file. A Rails or Capybara repro is opaque — they can't run it without a Ruby toolchain they don't have.
- **Never describe behavior in framework terms.** Don't say "Capybara's `click_link` calls `Page.navigate` and then…" — say "a CDP client sending `Page.navigate` then awaiting the `Page.loadEventFired` event observes…". CDP semantics and HTML/DOM spec citations are universal; framework names aren't. Same for Turbo Drive — describe the actual DOM mutation pattern (`document.body.innerHTML = …; document.body.replaceWith(newBody)`) rather than naming the library.
- Issues show broken and expected event flows in two sequence diagrams. In the PR, choose the smallest view that explains the change: a value pair for a fallback, a table for platform differences, or a flowchart for branching or event order. State the observable result in plain Markdown so readers can follow it without rendering a diagram.
- **Cite the spec, not the consumer.** When stating expected behavior, link to: HTML Living Standard section, CDP protocol reference (`https://chromedevtools.github.io/devtools-protocol/`), or Chrome's source if the spec is silent. Never "because Capybara expects…".
- **Reproducer must be self-contained**: one `repro.html` + one `repro.sh` (or `repro.js`). No `bundle install`, no `gem install`, no `Gemfile`. If you need Node, declare the exact one-liner: `npm install --no-save chrome-remote-interface` and inline the script.

## Step 0: Pick the item

Source of truth: `references/upstream-wishlist.md`. Each entry has an ID (`A<n>` for Section A bugs, `B<n>` for Section B missing methods); the numbering has gaps, and struck-through entries are resolved.

User typically names the item directly ("fix A63"). If they don't:

- Ask which one, OR
- Suggest the next from the recommended order (Step 0a) and confirm.

**Refuse and explain** if the user names a Section C item — those are inherent (no rendering engine): specs that depend on them need a real browser, not this gem. For items that may already be addressed (already fixed, open PR by us), the duplicate check in Step 1b will catch them — don't hardcode their state here.

### Step 0a: Recommended order if the user is undecided

The wishlist's "Quick wins" section reflects the priority. If unsure, pick the smallest still-actionable item.

**First, filter through the wishlist's own annotations.** Each item in `references/upstream-wishlist.md` may carry a `**Upstream issue**:` / `**Upstream PR**:` line — items already filed by us are ineligible for this skill (don't open duplicates). Skim the candidates' wishlist entries before consulting the priority list below; Step 1b's `gh pr list` is the second-pass safety net, not the first.

**Treat `(open as of YYYY-MM-DD)` annotations as hints, not facts.** The wishlist is hand-maintained and stale fast — items can flip from `open` to merged-and-shipped on the same day you start work. Always cross-check `git fetch && git log --oneline origin/main -20` and `gh pr list --state all --limit 20` before committing to an item. Step 1a/1b run these checks anyway, but a stale annotation can mislead the _recommended-order_ picking before you ever get there.

Then take the wishlist's **Quick wins → "Unfiled items most worth claiming"** list as the order, skipping struck-through and already-filed entries. Don't keep a copy of that order here — every item this file once listed (cookie clearing, `requestSubmit`, dialogs, XPath…) has since left the wishlist.

Section A bugs > Section B missing methods, generally — bugs have clearer "want" semantics (Chrome behavior). Missing methods may need design discussion upstream first.

### Step 0b: Scope rules

- One item per branch, issue and PR, because reviewers reject mixed changes. The exception is items that share one root cause fixed by a single change.
- File the issue before the PR (Steps 7 and 8). It holds the reproducer and lets the maintainer weigh in on the approach before code review.
- Every fix gets a Zig test: a `test "..."` block in the same `.zig` file, or a fixture under `src/browser/tests/`. CI requires it.
- On the gem side, use the existing tests as a regression check (Step 5) and write no new spec.
- If the bug can't be reduced to a CDP and HTML reproducer (Step 6), it isn't isolated enough to fix yet.
- If we already have an open PR for the item (Step 1b), report its status and stop.

### Step 0c: Pivot policy when verification surfaces an adjacent bug

The Step 1a probe sometimes retracts the original wishlist item AND incidentally exposes a real bug in a sibling code path. For example, A4 (`form.submit() doesn't navigate`) was retracted, while the same probe matrix revealed A20 (`formaction`/`formmethod`/`formenctype` on submit button ignored) — distinct bug, same `Frame.submitForm` function.

When this happens, decide between **pivot in-session** or **stop and let the user pick the next item**:

- **Pivot in-session** when ALL of the following hold:
  - The adjacent bug lives in the same Zig file (or a sibling file in the same area) as the retracted item — fix scope is similar.
  - The verification probe you just wrote covers ≥80% of the new item's reproducer (no fresh fixture/server design needed).
  - The new bug has a clear spec-citable "want" behavior (HTML Living Standard, CDP protocol, Chrome source). Avoid pivoting to bugs whose correct behavior is ambiguous.
  - The new bug doesn't require a different fix shape (e.g. don't pivot from "missing CDP method" to "wrong event timing" — those are different review surfaces).
- **Stop** otherwise. Surface the new finding to the user (one paragraph: what you saw, where, why it's distinct from the retracted item) and ask whether to pivot to it, file a tracking issue without a PR, or move to the next wishlist item.

When you pivot:

1. Add a new entry for the discovered bug to `references/upstream-wishlist.md` (mirror the format of existing items: Today / Want / Gem workaround / Drop-on-fix). Pick the next free `A##` or `B##` ID.
2. Retract the original entry per the `A4`/`A5`/`A9` precedent (NOT A BUG with empirical evidence + git-blame citation).
3. Restart the skill flow at Step 1c for the new item — Steps 0/0a/0b are already satisfied (you just selected it).
4. Reuse the verification probe from Step 1a — usually it's already 80% of Step 6's reproducer.

## Step 1: Pre-flight

Before touching any code, confirm three things. **Do this before Step 2** — the entire branch + tasks + issue draft is wasted work if the bug is already fixed or already filed.

### 1a. Verify the bug with a pure-CDP probe (the wishlist's `Today` line is not authoritative)

The wishlist entries are written from gem-level Capybara observation by humans on a specific date. The gem routes through workarounds (CLICK_JS, fetch+swap, polyfills) that can mask or _misdiagnose_ what's actually broken upstream — you'll see this most often when the wishlist's `Today` claim is broader than the actual bug. **Always confirm with a pure-CDP probe before bootstrapping the branch.**

```bash
cd /Users/navid/code/upstream/browser
git fetch origin && git log --oneline origin/main -10
```

Four confirmation paths, in order of cheapness:

0. **`lightpanda fetch --dump html` against a static page** — cheapest of all, and sufficient whenever the bug is pure JS-visible behavior (a getter, a constructor, a DOM API — no CDP events, navigation, or network involved). Write a page whose script runs the check and writes results into a `<pre id=out>`, serve it (`python3 -m http.server`), run `lightpanda fetch --dump html <url>` and grep the serialized DOM. **The trap (burned 2026-08-24): `fetch` prints NOTHING without `--dump html`** — exit 0, empty stdout, empty stderr — which reads exactly like "the probe page didn't run". The same page + a 3-line assertion script later becomes the Step 6 reproducer with zero CDP client for the maintainer to install (precedent: the A53 repro).
1. **Pure-CDP probe against the installed nightly** — the strongest signal and the right default for any DOM / event / navigation / form / cookie bug. Copy `references/probe-lib/cdp.js` into `/tmp/probe-<id>/`, write a 30-line `probe.js` that exercises the bug via `Page.navigate` + `Runtime.evaluate` + `Target.attachToTarget`, and run it against a `lightpanda serve` from the binary already on disk. Asserts the wishlist's claim with no gem code in the loop. **Do this even if you "know" the bug is real** — the 5 minutes saves the 30+ minutes of branch + tests + issue-draft work that gets thrown away when you discover the bug is already fixed.
2. **Grep the relevant `.zig` file for the missing symbol** — only valid for _pure absence_ (e.g. a DOM interface that doesn't exist anywhere in `src/browser/webapi/`, or a CDP method missing from its domain's dispatch enum). Absence is the repro. Don't use this path for "method exists but misbehaves" — that needs a probe.
3. **Build local debug binary + re-run probe** — only when the installed nightly is older than recent commits to the relevant `.zig` file AND the probe against nightly is ambiguous. `zig build` then `LIGHTPANDA_BIN=./zig-out/bin/lightpanda <re-run probe>`.

**Cross-check intuition with `git blame`**: if the wishlist comment says "method X doesn't navigate" but `git blame src/<path>.zig` on the relevant function shows the navigation call has been in place for weeks/months, trust blame. The wishlist note is one author's empirical claim from a single timestamp; blame is what's actually in `main` right now. A4 cost an hour because the gem's `CLICK_JS` comment authoritatively claimed `form.submit()` doesn't navigate, but `git blame Frame.zig:3756-3768` showed the navigation logic had been there for a month — the gem author had misdiagnosed a symptom.

If the bug appears already fixed, **stop and tell the user**. Either:

- The wishlist is stale → retract the entry per the `A4`/`A5` precedent (NOT A BUG with empirical evidence + git-blame citation in the wishlist + `lightpanda-io.md`) and recommend a follow-up gem cleanup PR if a workaround can now be deleted.
- The fix is in `main` but not in the installed nightly → record it as `merged + waiting for nightly` in the wishlist; pick a different item.

If verification surfaces an _adjacent_ real bug (the original is fixed but a sibling code path is broken), see Step 0c.

### 1b. No existing upstream issue or PR addresses it

```bash
# Issues touching this area
gh issue list --repo lightpanda-io/browser --search "<keyword>" --state all --limit 10

# PRs (open OR recently merged)
gh pr list --repo lightpanda-io/browser --search "<keyword>" --state all --limit 10
```

Keywords to use per item: the CDP method or DOM API the entry names — e.g. `scrollIntoView` for A63, `setTimezoneOverride` for B21, `execCommand` for B23, `loadEventFired` for A10.

If a PR exists:

- **Open** — link it, ask user whether to add to it (comment) or skip. Don't open a duplicate.
- **Merged but not in nightly** — wait for next nightly, don't re-do.
- **Closed unmerged** — read the close reason. Either upstream rejected the approach (don't re-file the same way) or it was superseded (find the successor).
- **Closed issue with merged-but-partial fix PR** — closures are sometimes partial. Read the closing PR's description for explicit deferrals (`"future work"`, `"follow-up"`, `"could follow separately"`, `"larger change"`). The deferred portion is usually un-filed and is the actual scope for a fresh issue+PR. Frame your new issue as the follow-up — link the closing PR (`PR #X (closing #Y) wired up Z but explicitly deferred W: <quote>. This issue tracks that follow-up.`) so the maintainer immediately recognizes the lineage.

### 1c. Locate the gem-side workaround for context

The wishlist says where the workaround lives, and `references/file-mapping.md` has the full table (item → gem file). Read the workaround. The fix has to make it unnecessary, so understanding what the workaround does pins down the spec — exact return shape, error code, event name the upstream fix must match.

**Read gem-side comments as one author's hypothesis, not as authoritative spec.** Comments like "Lightpanda's `form.submit()` does NOT navigate — it parses, validates, but never issues an HTTP request" describe what the gem author observed at a single point in time, often via a Capybara-level test that routes through several gem layers. The actual upstream behavior may differ — symptom misattribution is common when the bug surfaces through framework code. **Cross-check every load-bearing claim in a gem comment against `git blame` on the upstream production code.** If blame shows the relevant call has been in place for months, the comment is wrong (or stale, or referring to a different code path). Step 1a's pure-CDP probe is the tiebreaker.

**Verify only the item you're fixing — don't take _adjacent_ wishlist items at face value.** The wishlist is updated by hand and entries drift between reviews; a neighbor item described as broken may have been silently fixed upstream. If the design of your reproducer or fix depends on a neighbor item's behavior (e.g., A6's reproducer happens to call `form.submit()`, and A4 claims `form.submit()` doesn't navigate), spend two minutes confirming the neighbor is still broken — empirically, via a tiny CDP probe — before designing around the wishlist's claim. Cheaper than over-engineering a workaround you didn't need.

## Step 2: Bootstrap branch in `/Users/navid/code/upstream/browser`

Branch from an up-to-date `origin/main`, even if the clone was on `main` recently. Upstream moves fast, and a stale base misses fixes and conflicts on day one.

```bash
cd /Users/navid/code/upstream/browser
git status                                     # must be clean
git checkout main                              # not whatever was checked out last
git pull origin main                           # start from the current upstream
git log --oneline -5                           # sanity-check the new HEAD
git checkout -b fix-<item-id>-<slug>           # e.g. fix-a14-requestsubmit, fix-a1-clearbrowsercookies
```

If the main clone is on a different open-PR branch (because a previous session left it there), prefer creating a worktree for the new fix — keeps the main clone's branch intact and matches the existing per-fix-worktree pattern. Use `git worktree add -b fix-<id>-<slug> ../browser-<slug> origin/main`; the worktree starts from a fresh `origin/main` automatically. Budget for the cold build: the worktree gets its own empty `.zig-cache`, so its first `zig build test` / `zig build` is a from-scratch compile (see `references/build-and-test.md` — run it in background, don't chain invocations).

**`git worktree list` only enumerates worktrees of the repo containing CWD.** Running it from `/Users/navid/code/personal/capybara-lightpanda` (the gem) returns the gem's worktrees, not the browser's. To see browser worktrees you must `cd /Users/navid/code/upstream/browser && git worktree list` (or any subdirectory of the browser repo). The same applies when answering a review.

If `git status` is dirty (uncommitted work from a previous session, stray repro artifacts, etc.), stop and surface it to the user — do not stash, reset, or clean without permission. The user decides whether to keep, discard, or move that work.

**Remote naming**: this clone uses two remotes — `origin = lightpanda-io/browser` (upstream, where `git pull` reads from) and a personal fork (e.g. `fork = navidemad/browser`, where pushes go). Run `git remote -v` to confirm. The pull above targets `origin`; **the push at Step 8a targets the fork** (`git push -u fork ...`) and `gh pr create` needs `--head <fork-owner>:<branch> --repo lightpanda-io/browser` since the source branch lives on the fork. If `git remote -v` shows only `origin` pointing at your fork, the convention collapses to plain `origin` — but verify before assuming.

Before the first build, check the Zig toolchain and fetch the prebuilt V8 as described in `references/build-and-test.md`. The wrong Zig produces stdlib errors that look like real bugs.

## Step 3: Locate the Zig code

`references/file-mapping.md` has the item → Zig file map and `rg` recipes for finding CDP dispatch enums and JS API bindings. Use it as a starting point, then confirm with grep — file layout drifts.

## Step 4: Implement fix + Zig test

Use the implementation prompt template in `references/templates.md` to drive the Zig changes. The template can be applied two ways — work through it inline (default for small single-file changes) or paste it into a `general-purpose` subagent (better for multi-file changes or to keep main context lean). The template is self-contained either way; fill in the `<...>` placeholders before applying.

Before adding a `test "..."` block in `src/browser/webapi/<File>.zig`, consult the **Directory test runners** table in `references/file-mapping.md`. Many webapi files own an entire `tests/<dir>/` directory via `htmlRunner("<dir>", .{})` — adding a sibling test block that re-runs a fixture in that directory duplicates work and gets flagged in review. Drop new fixtures into the directory the runner already covers and skip the extra `test "..."` block.

Work TDD: failing test → confirm it fails → implement → confirm it passes → no regressions.

### 4a. Verification gates before moving on

Use the commands in `references/build-and-test.md`:

- `zig version` satisfies `build.zig.zon`'s `minimum_zig_version`.
- `zig build check` is clean. No compile errors anywhere in the project (not just the file you edited).
- A new `test "..."` block exists in the appropriate `.zig` file covering the fix. Run `TEST_FILTER=<test name> zig build test` and confirm it passes.
- Toggle the fix off and confirm the new test fails — this proves the test actually exercises the fix, not some unrelated path. Restore the fix afterwards. Two patterns by where the test lives:
  - **Test in the same `.zig` file as the fix** (common for CDP changes — both live in `src/server/cdp/domains/<domain>.zig`): **Use `Edit` to surgically revert just the production lines, NOT `git stash`**. A `git stash` sweeps the test out alongside the fix and the toggle re-run reports `0 of 0 tests passed` instead of a real failure. The reliable pattern is: `Edit` the fix call site to its pre-fix shape (e.g. delete the `.method/.body/.header` fields, hardcode `.method = .GET`), run, observe failure, `Edit` it back. If you do reach for `git stash`, stage the test first (`git add <test-file>`) so `--keep-index` actually retains it.
  - **Test is an HTML fixture under `src/browser/tests/<dir>/`** (common for `htmlRunner` directories like `tests/element/`, `tests/document/`): the production code and the fixture live in different paths, so use `git checkout main -- <production-file>` to surgically revert just the production code. The fixture stays untouched and the same `TEST_FILTER='<runner>#<fixture>.html'` re-run reports a real fail (e.g. for the B7 fix: `git checkout main -- src/browser/webapi/selector/Parser.zig`, then `TEST_FILTER='WebApi: Element#attribute_value_escapes.html' zig build test`). Restore with `git checkout HEAD -- <production-file>` ONLY IF the branch has at least one commit on it. **If you haven't committed the fix yet, HEAD points at the same SHA as `main` and the restore is a silent no-op** — your edited Input.zig is gone and the next run validates the wrong-and-restored production code with no warning. Two ways to avoid the trap: (a) commit the fix first, then toggle, then `git checkout HEAD --` actually restores; or (b) `cp <production-file> /tmp/<file>.fix` before the `git checkout main --`, then `cp /tmp/<file>.fix <production-file>` to restore. Either way, sanity-check after the restore by grepping for a unique token from your fix (e.g. `grep -c snapToStep src/<path>` should be ≥1).
  - **Verify the test actually ran the new fixture, not nothing.** Both `WebApi: Element` and `WebApi: HTML.Input` are valid test names but each owns _different_ fixtures via separate `htmlRunner(...)` calls — `tests/element/*.html` (top-level) vs. `tests/element/html/*.html` (subdirectory, registered explicitly per file). A wrong `TEST_FILTER` matches the test name but skips your fixture entirely; both pre- and post-fix runs print `1 of 1 test passed` and look fine, hiding the bug. Two tells: (1) the timing — a fixture-less run finishes in ~0.1ms; a real fixture run shows tens of ms (e.g. `9.46ms`). (2) The output should print `- src/browser/tests/.../<your-fixture>.html` under the test name. If it doesn't, the filter missed; `grep htmlRunner src/browser/webapi/<area>/<File>.zig` to find which test name owns your fixture.
- `zig build test` (full suite, no filter) passes — catches regressions in adjacent code.
- The reproducer from Step 6 has been confirmed to exit 1 (bug observed) against the current nightly binary already on disk. Recommended: build a local debug binary with `zig build` and re-run the reproducer against `./zig-out/bin/lightpanda` to confirm exit 0 (bug fixed end-to-end). This is the strongest pre-push signal — it validates the unit test, the binary, and the reproducer together. (The local debug build needs ~5 GB free in `.zig-cache`; if `df -h .` shows less, skip it — the unit test + pre-fix reproducer + CI cover the same ground, and a `NoSpaceLeft` error here only burns time. Don't auto-clean caches without asking the user.)
- The diff matches the surrounding file's existing style (naming, comment density, helper layout) and contains no "while-we're-here" reformatting. Outsider PRs get reviewed line-by-line — reviewers reject mixed scope. Every changed line traces directly to the bug; if you wrote 200 lines and 50 would do, rewrite.
- `git diff` shows only files relevant to the fix. No editor config, no local-only artifacts.

Local pass is necessary but not sufficient — upstream CI runs on Linux against the upstream toolchain and may surface platform-specific issues you can't see on macOS. Treat CI as the authoritative final check after a clean local pass.

### 4b. If upstream CI is broken for unrelated reasons

If recent `main` runs in upstream's GitHub Actions are red without your changes (toolchain mismatch, dependency churn, transient breakage), **stop and report the failing CI URL to the user**. Check via `gh run list --repo lightpanda-io/browser --branch main --limit 5`. Do not paper over it by editing `.zig-version`, bumping deps, or rebasing onto an older commit — those are separate decisions the user has to make. Possible next steps to surface: pin to the last green commit, file a separate upstream issue about the breakage, or wait it out. Local `zig build test` passing on a red-CI `main` is a useful data point but doesn't substitute — surface the CI breakage anyway.

## Step 5: Validate against the gem (sanity check, no edits)

The point of this PR is to make the gem's workaround unnecessary. Spot-check that the fix actually does that, **without modifying gem code**:

```bash
cd /Users/navid/code/personal/capybara-lightpanda
# Read the workaround from Step 1c.
# Mentally trace: with the upstream fix in place, would the workaround's gem-side
# fallback path still trigger? If yes, the upstream fix is incomplete.
```

For items where the gem skip-lists tests (`spec/spec_helper.rb`), the test should be runnable after the fix lands — but **don't unskip in this PR's scope**. That belongs to a follow-up gem PR.

For items where the gem implements a polyfill (e.g. A22's `_lightpanda.isContentEditable` helper), confirm the upstream behavior matches what the polyfill emulates — same return shape, same event sequence, same error semantics. If it doesn't, the polyfill won't be deletable, which means the fix is incomplete or the polyfill diverged from spec.

If the validation reveals a gap (fix works but doesn't fully obsolete the workaround): document the residual gap in the PR description rather than expanding scope. A partial fix is fine; a misleading PR is not.

## Step 6: Build the reproducer

Before filing anything, build a self-contained reproducer the maintainer can run with no Ruby toolchain. This artifact is referenced by both the issue (Step 7) and the PR (Step 8), so do it once, well.

A working `repro.js` + `repro.sh` skeleton lives in `references/templates.md` ("Reproducer skeleton (Step 6)"). It already encodes the non-default `chrome-remote-interface` config Lightpanda needs (`target: ws://...` + `local: true`), the `/json/version` readiness probe that asserts the listener is actually Lightpanda, and the port-cleanup pre-step. Start from that skeleton — don't rebuild it from scratch.

### 6a. Where to put it

Local workspace only — do **not** commit the reproducer to the upstream branch. Suggested layout:

```
/Users/navid/code/upstream/browser/repro/<id>-<slug>/
  repro.html            # minimal fixture, no frameworks
  repro.sh              # orchestrates lightpanda + driver + assertions
  repro.js              # (if needed) Node CDP client using chrome-remote-interface
  README.md             # what the script asserts; expected vs. actual output
```

Add the `repro/` directory to `.git/info/exclude` so it can't accidentally be committed.

### 6b. Reproducer requirements

The script must:

1. Start `lightpanda serve --host 127.0.0.1 --port 9222` in the background, with a clean PID trap so it dies when the script exits.
2. Serve `repro.html` over HTTP (`python3 -m http.server` on a free port is fine).
3. Drive the browser through CDP — pure curl/websocket if simple enough, otherwise a small Node script using `chrome-remote-interface` (one `npm install --no-save chrome-remote-interface` line at the top).
4. Print **exactly** the observation that demonstrates the bug, then `exit 1` if the bug is observed and `exit 0` if not. The maintainer should see the bug in one terminal command.
5. Include a header comment listing: prerequisites, what to run, expected output today, expected output after the fix.

Cap the whole thing at ~80 lines of shell + ~50 lines of JS. If the bug requires more than that to reproduce, the bug isn't isolated enough — split it.

**Keep the wishlist ID out of the file _contents_.** The directory name (`a6-page-reload-replay-post/`) is private — the maintainer never sees it. But anything inside the files (HTML `<title>`, JS comments, shell header comment, FAIL messages, Python module docstring) gets pasted verbatim into the issue body at Step 7, where strings like "A6 reproducer" or "see wishlist A4" are meaningless project-internal IDs that read as a downstream-consumer leak. Use generic, behavior-describing wording in the file contents — `"reload-replay-POST repro"`, `"FAIL: Page.reload regressed to GET."`, etc. The same rule applies to references to `capybara-lightpanda`, `Capybara`, `RSpec`, `Turbo`, etc. — none of those have any business appearing inside an upstream-facing reproducer.

### 6c. Verify the reproducer pre-fix and (recommended) post-fix

Run the reproducer against the current nightly binary already on disk and confirm exit code 1 (bug observed). This proves the bug exists in nightly and the reproducer correctly catches it.

After Step 4 implements the fix, build a local debug binary with `zig build` and re-run the reproducer against `./zig-out/bin/lightpanda` to confirm exit 0 (bug fixed). This is the most direct end-to-end signal — it exercises the fix through the same CDP surface the maintainer will use to verify the patch. If the unit test passes but the reproducer still exits 1, the fix is incomplete (often: the test exercises an internal helper but the CDP dispatch path was missed).

## Step 7: File the issue first

**Compat/design questions get a different close to the flow.** When correct behavior is genuinely contested — spec says X, Chrome ships Y (A50's stream bodies, A53's coordinate flooring) — the issue lays out both options with empirical control data (probe the real Chrome via `agent-browser` on the same fixture page; pin the exact operation with edge values, e.g. negatives distinguish floor from round) and explicitly asks the maintainer to pick. Default: stop there, no PR (A50 precedent). Exception: when one option is clearly dominant — established multi-engine consensus plus upstream's own direction (e.g. they're actively chasing WPT parity in the same area) — ship the PR same-day implementing it, with a Notes section that names the tradeoff and offers the close-both-if-you-prefer-the-other-option exit (A53 precedent: #3258 + #3259). Never ship a PR that silently picks a side the issue framed as open.

The issue is filed **before** the PR, even when both go up the same day. The PR will close it via `Closes #<n>`. Filing the issue first gives the maintainer a place to comment on approach if they disagree, and gives the bug a permanent searchable record independent of any single PR's life.

### 7a. Compose the body

Use the issue body template in `references/templates.md`. The template includes both required mermaid sequence diagrams (broken vs. expected CDP flow) and slots for the reproducer.

### 7b. File the issue

**Use the `Write` tool to stage the body file at `/tmp/<id>-issue-body.md`, then pass it via `--body-file`.** Don't shell out a `cat <<'EOF' ... EOF` heredoc — body content frequently contains substrings (`process.env.X`, dotfile paths, `.env`-style references) that trip local pre-tool hooks and reject the bash invocation. `--body-file` also makes the re-publish loop cleaner: edit the file, then `gh issue edit <n> --body-file <same-file>`.

```bash
gh issue create --repo lightpanda-io/browser \
  --title "<title — area: short description>" \
  --body-file /tmp/<id>-issue-body.md
```

Capture the issue number from the response (e.g., `https://github.com/lightpanda-io/browser/issues/2400` → `2400`). The PR description and commit message both reference this number — wrong number means broken auto-close.

### 7c. Visually verify the issue rendering

Mermaid diagrams, nested code fences, and HEREDOC escape edge cases break in subtle ways that look fine in source but render wrong on GitHub. Apply the checklist from `references/visual-verification.md` (common section + issue-only section). If anything renders wrong or could read better, edit and re-publish before moving on.

## Step 8: Open the PR linked to the issue

Push the branch and open the PR. The PR body needs a literal `Closes #<issue-num>` line with the number from Step 7, so that GitHub links the issue and closes it on merge. Step 8c checks that GitHub parsed it.

### 8a. Prepare, review, and publish

Stage the PR body the same way as the issue body — use the `Write` tool to put it at `/tmp/<id>-pr-body.md`, then pass `--body-file`. Heredoc invocations get tripped by local hooks; `--body-file` survives them and makes re-publish a single command.

```bash
cd /Users/navid/code/upstream/browser
git status                                     # confirm only intended files (no repro/, no editor config)
git diff --stat                                # confirm reasonable surface
git add <specific files>                       # not `git add -A`: the repro dir is local-only
git commit                                     # use commit message template in references/templates.md, including "Closes #<issue-num>"
```

**Independent review before publication.** For every upstream PR, once the patch is committed and the draft body and test output are ready, start a fresh read-only reviewer who did not implement the fix. Give them the issue, worktree, base and head revisions, draft body, and recorded repro, test and performance output. Ask them to inspect the full base-to-head diff and answer:

1. Which plausible input or event order could still produce incorrect behavior?
2. Which claim in the draft goes beyond what the recorded evidence demonstrates?
3. Where could the change multiply work or memory, and would the chosen workload expose it? If a benchmark slowed down, check the equivalent-behavior control and the original benchmark results for any proposed optimization against the [slowdown rubric](references/templates.md#when-a-benchmark-shows-a-slowdown).

For each finding, request a file and symbol or exact draft claim, the consequence, and the smallest check that could confirm it. A reviewer who finds no actionable issue can say so. Wait for the review before publishing. If no independent reviewer is available, keep the draft local and report the pending review.

Verify each finding and commit any resulting code and test changes. Capture the candidate commit before rerunning affected checks in the clean upstream worktree:

```bash
tested_head=$(git rev-parse HEAD)
test -z "$(git status --porcelain)" || { echo "Commit pending changes before verification"; exit 1; }
```

Update the draft with the observed results. If the fixes materially redesign the patch, give the independent reviewer that commit and evidence. Resolve any further findings the same way. Before publishing, confirm the verified commit is still current. If either check fails, repeat verification on the intended commit.

```bash
test -z "$(git status --porcelain)" || { echo "Uncommitted changes after verification"; exit 1; }
test "$(git rev-parse HEAD)" = "$tested_head" || { echo "HEAD changed after verification"; exit 1; }
branch=$(git symbolic-ref --short HEAD) || exit 1
fork_remote=fork  # use origin if it points to your personal fork (Step 2)
fork_owner=$(gh repo view "$(git remote get-url "$fork_remote")" --json owner --jq .owner.login) || exit 1
git push "$fork_remote" "${tested_head}:refs/heads/${branch}" || exit 1

# Sanity-check the prepared PR body BEFORE invoking gh pr create:
# - contains "Closes #<actual issue number from Step 7>" (not "<issue-num>" placeholder)
# - the Evidence section identifies the baseline and patched observations
# - issue number is the real one captured in 7b, not a guess
grep -E "Closes #[0-9]+" /tmp/<id>-pr-body.md || { echo "MISSING Closes line — abort"; exit 1; }

gh pr create --repo lightpanda-io/browser \
  --base main --head "${fork_owner}:${branch}" \
  --title "<title>" \
  --body-file /tmp/<id>-pr-body.md
```

### 8b. Templates

Commit message and PR description templates are in `references/templates.md`. Match the project's commit style — check `git log --oneline -20` for examples. Lightpanda uses lowercase area prefixes (`cdp:`, `dom:`, `forms:`, `page:`, `runtime:`, `network:`).

Do **not** mention `capybara-lightpanda` or the wishlist by name in the PR or commit. The fix should stand on its own merits — Lightpanda is a browser used by many clients, and naming one downstream consumer biases reviewers. Refer to "downstream CDP clients" generically if context demands.

### 8c. Verify the auto-close link is wired up

Right after `gh pr create` returns the URL, verify GitHub actually parsed the `Closes #<n>` and linked the issue. A typo (`Close #1234.`, `closes#1234`, wrong number) silently fails and leaves the issue orphaned.

```bash
gh pr view <pr-num> --repo lightpanda-io/browser \
  --json closingIssuesReferences \
  --jq '.closingIssuesReferences[].number'
```

This must print the issue number from Step 7. If it's empty: edit the PR body via `gh pr edit <pr-num> --body-file <file>` to fix the `Closes` line, then re-run the check. Don't move on to Step 8d until the auto-close is confirmed.

### 8d. Visually verify the PR rendering

Same drill as 7c, against the PR URL this time. Apply the checklist from `references/visual-verification.md` (common and PR-only checks for evidence, performance when relevant, and issue linkage). Fix-and-republish if anything reads sloppy.

### 8e. Post-submit hygiene

After the PR opens and the auto-close link is verified:

1. Capture both URLs (issue + PR) in the report back to the user.
2. **Do not** mark the wishlist item as fixed in `references/upstream-wishlist.md` yet — only when the PR merges and ships in a nightly. Add a note next to the item: `**Upstream issue**: #<i>, **Upstream PR**: #<n> (open as of YYYY-MM-DD)`.
3. **Do not** delete the gem-side workaround — that's a follow-up gem PR after the nightly ships, in a separate turn.

## Step 9: Report back

Use the final-report template in `references/templates.md`. If you stopped before submitting (because the bug was already fixed, a duplicate exists, or the fix needed design discussion), the report explains why and what's needed to unblock — no issue/PR URL, but if you filed an issue without a PR, surface that URL.
