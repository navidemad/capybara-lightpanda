# Real-apps smoke tests

A matrix of real Rails OSS projects, each patched to swap their headless-browser
driver for `capybara-lightpanda`, run as a GitHub Actions job to catch regressions
against actual production-shape codebases.

## Layout

```
.github/real-apps/
├── README.md                   # this file
├── NEXT-SESSION.md             # working notes for the next baseline session
├── causes.yml                  # why each baseline failure fails
├── check_baseline.rb           # compares a run with its baseline, tallies causes
├── aggregate_baseline.rb       # cross-target summary for the aggregate job
├── minitest_report.rb          # RSpec-shaped JSON report for Minitest targets
├── baselines/<target>.txt      # known failures per target (may be empty, must exist)
├── pending/<target>.txt        # reviewed pending examples (absent means none)
└── patches/
    ├── forem.patch             # was on Chrome over CDP
    ├── solidus.patch           # was on Selenium
    ├── spree.patch             # was on Selenium
    ├── decidim.patch           # was on Selenium
    ├── mastodon.patch          # was on Playwright
    ├── alonetone.patch         # was on Playwright (MySQL app)
    ├── campfire.patch          # was on Selenium (Minitest app)
    ├── goodjob.patch           # was on Cuprite
    ├── tryruby.patch           # was on Cuprite
    └── alchemycms.patch        # was on Selenium

.github/workflows/
└── real-apps.yml               # matrix workflow
```

## How a patch is structured

Each patch is a `git diff HEAD` against the upstream SHA pinned in
`.github/workflows/real-apps.yml`. Patches reference the gem's checkout path
through the placeholder `__CAPYBARA_LIGHTPANDA_PATH__`; the workflow substitutes
it with `$GITHUB_WORKSPACE/capybara-lightpanda` at apply time so the `path:`
Gemfile entry resolves to the runner-side checkout.

## Minitest targets

The comparison reads RSpec's JSON report. A Minitest app (Campfire) sets
`runner: minitest` in its matrix entry, and its patch requires
`minitest_report.rb` when `REAL_APPS_REPORT` is set. The reporter writes the
fields `check_baseline.rb` reads, keyed `./test/…_test.rb # Class#test_name`, so
baselines, `causes.yml` and the aggregate job work unchanged. The run is serial
(`PARALLEL_WORKERS=1`). `script/real-app/spec.sh` follows the same branch but
gets no `probe.rb` artifacts, because the probe hooks RSpec.

## When an example becomes pending

Every target fails on a newly pending example, including a Minitest skip.
If one example starts passing and a different one becomes pending, the job
still fails even though the count stays the same. The job summary names the
example and the JSON report from `check_baseline.rb` lists it in `new_pending`.

Each line in `pending/<target>.txt` holds an RSpec ID (file and scoped
index) and the full description, separated by ` # `. The index distinguishes
examples with identical descriptions. Minitest uses the file and
`Class#test_name`. A target without a file allows no skips.

Review changes when bumping a target, since a new test can shift RSpec IDs.
Copy an entry from the job summary only after checking why it was skipped.
When a listed example passes, the job fails and lists it in `resumed`.
Remove its line from `pending/<target>.txt` and rerun. The example still
counts as passed. A filtered run that omits it leaves its entry alone.
`REFRESH=1` leaves the failure baseline untouched until you resolve both
new skips and stale pending entries.

## Why the failures fail

A baseline records *that* something fails, never *why*, and a file of
undiagnosed lines looks exactly like a file of understood limitations. Only one
of those is safe to ship on.

`causes.yml` closes that gap: each cause carries a summary, a confidence
(`confirmed` / `likely` / `unknown`), an optional reference to the wishlist or
an upstream issue, and the regexps that match it against the baseline key and
the run's failure message. `check_baseline.rb` prints the per-cause tally and
lists anything matching no cause. The shape of its output (illustrative):

```
solidus: 338 examples, 334 passed, 1 pending, 3 failed (baseline 3) — 0 new failures, 0 newly pending, 0 fixed

Known failures by cause:
  selenium-only-api              1  (confirmed)
  select2-v3-flow                1  (confirmed)
  selenium-textarea-text         1  (confirmed)
```

The totals count individual examples. Pending examples include Minitest
skips. A baseline key counts as fixed only if it appears in the report and
every example with that key passed. A filtered run can omit a key entirely.

The number to drive down is the unattributed count, then the `unknown` and
`likely` confidences. Causes live here rather than in the baselines because
`REFRESH=1` rewrites those wholesale. After a refresh, retire any cause that no
longer matches an entry (see the header of `causes.yml`).

A baseline names examples, not failures, so an example in it that starts
failing for another reason still passes the gate. Once every entry of a
target's baseline has a cause, set `strict_causes: true` on its matrix entry:
`check_baseline.rb` then runs with `STRICT_CAUSES=1` and fails the job when a
known example's message matches no cause. Advent, GoodJob, TryRuby and
AlchemyCMS run strict. The roll-up job also lists the targets that produced no report, since
a target left out of a `targets` subset still shows a green job.

## Running locally

Use the boot harness — it is this workflow ported step for step, reading the
matrix out of `real-apps.yml` so it can never drift from CI:

```bash
script/real-app/boot.sh solidus                    # checkout, patch, bundle, dummy app, binary
script/real-app/spec.sh solidus \
  spec/features/admin/orders/order_details_spec.rb \
  -e "should allow me to make a split"
```

`spec.sh` attaches the gem's instruments (`console_logs`, `network.traffic`) to
every failing example and then reports whether the failure is in this target's
baseline and which `causes.yml` entry it matches. See
[`script/real-app/README.md`](../../script/real-app/README.md).

Doing it by hand is still four commands — clone the pinned SHA, substitute
`__CAPYBARA_LIGHTPANDA_PATH__` into the patch, `git apply`, then follow the
project's own setup — but the traps (per-target Ruby, `work_dir` vs `spec_dir`,
pre-provisioning the binary before WebMock loads) are what the harness exists to
carry.

## Refreshing a patch when upstream moves

1. `cd target-repo && git checkout main && git pull`
2. Re-apply the patch (or redo the swap manually if it conflicts)
3. `git diff HEAD -- <changed files> > patch`
4. `sed -i '' 's|<your-local-path>|__CAPYBARA_LIGHTPANDA_PATH__|g' patch`
5. Update the `sha:` in `real-apps.yml` to the new upstream HEAD
6. Move the patch into `.github/real-apps/patches/`

## What the workflow runs

A small, fast subset per target — enough to prove the swap works and the gem
boots a Lightpanda process, not a full suite. See `spec:` in each matrix entry
for the exact files. Each target's `baselines/<target>.txt` lists the failures
that subset is known to have; the run's job summary gives the current counts.
