# Verify existing work on a branch

Use this branch when the user says "branch X is done, verify it" / "we made changes in the worktree, check it's correctly done" / "review PR #N" rather than asking to start a new fix. The issue and PR may already exist, and you confirm retroactively what Steps 0–9 would have established.

Run these checks in order. The step numbers refer to `../SKILL.md`; read that step if a check fails:

1. **Locate the worktree, then check state.** Run `git worktree list | grep <branch>` from anywhere inside `/Users/navid/code/upstream/browser*` to find which directory has the branch checked out — a fresh session won't know, and trying to `git checkout <branch>` from the main clone when it's worktree-locked fails with `'<branch>' is already used by worktree at <path>` (and the workaround of checking out `fork/<branch>` puts you in detached HEAD, which silently misroutes any later `git push`). If `grep` returns **nothing**, the branch is not in any worktree — it lives in the main clone. Fall back to `cd /Users/navid/code/upstream/browser && git checkout <branch>`; don't `git worktree add` (creates a duplicate that drifts) and don't assume the branch is missing. Then `cd <worktree-or-main-clone>; git status` is clean; `git log --oneline main..HEAD` shows the expected commits; `git diff main..HEAD --stat` is scoped to relevant files only (no `repro/`, no editor config).
2. **Issue + PR linkage.** `gh issue view <n> --repo lightpanda-io/browser --json state,title` and `gh pr view <n> --repo lightpanda-io/browser --json state,closingIssuesReferences`. The PR's `closingIssuesReferences` MUST include the issue number — see Step 8c. If empty, the `Closes #<n>` line is missing or malformed in the PR body.
3. **Toolchain pin.** `zig version` satisfies `build.zig.zon`'s `minimum_zig_version` (0.17.x) — see `build-and-test.md`.
4. **Compile clean.** `zig build check` is clean — see Step 4a.
5. **Targeted test passes.** Run the new test with the right `TEST_FILTER` form (see `build-and-test.md` — `<test-name>#<html-basename>` for fixtures). Confirm it passes.
6. **Toggle-off proves the test exercises the fix.** `git checkout main -- <production-file>`, re-run the targeted test, confirm it fails. Restore with `git checkout HEAD -- <production-file>`. See Step 4a's two-pattern bullet.
7. **Full suite has no NEW failures.** `zig build test`. Cross-reference any failures against the "Known-flaky-on-macOS tests" list in `build-and-test.md`; only investigate failures NOT on that list.
8. **End-to-end reproducer.** Build the local debug binary if missing (`zig build`), then `LIGHTPANDA_BIN=<worktree>/zig-out/bin/lightpanda bash repro/<dir>/repro.sh` exits 0. See Step 6c.
9. **Issue + PR body content.** `gh issue view <n> --json body --jq .body > /tmp/issue.txt` and same for PR. Audit per `visual-verification.md`: both issue sequence diagrams and a PR Evidence section with observed outcomes, CSS/HTML/CDP spec citation, no Ruby/Capybara/gem leak, no wishlist-ID leak, `Closes #<n>` literal text in PR body. See Steps 7a/7c and 8b/8d.
10. **PR CI.** `gh pr checks <n> --repo lightpanda-io/browser` — for first-time external contributors only `CLAAssistant` runs until a maintainer approves; that's normal, surface as a status note, don't try to "fix" it.

If any of 1–8 fail, surface the specific failure to the user with a fix proposal and STOP — don't silently re-do work the user might have already validated. If 9–10 reveal cosmetic issues (rendering, hyperlinks), fix-and-republish via `gh issue edit --body-file` / `gh pr edit --body-file`.
