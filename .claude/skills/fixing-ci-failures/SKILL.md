---
name: fixing-ci-failures
description: User-invoked only. Fix failing GitHub Actions workflows of this repo end to end (check real status, diagnose, fix tests/workflows alone, push develop, watch, update main); stops for any real Nix config change.
disable-model-invocation: true
argument-hint: "[what failed, optional]"
---

# Fixing CI failures

The user calls this when CI is broken and wants to come back to a green
develop and an updated main, without being asked about things that only touch
tests or CI plumbing. They do want to be asked before any Nix code outside the
tests changes, dev-environment templates included. Works for every workflow in `.github/workflows/`.

## The stop line

| Fix touches | What to do |
|---|---|
| `templates/tests/**` (including its `.nix` files), `.github/**`, docs, memory | Fix it alone |
| Any other `.nix` file, `flake.nix`, `flake.lock` (hosts, modules, users, packages, and `templates/` outside `templates/tests/`) | **Stop.** Report and ask |
| Skipping, deleting or weakening a test, coverage or gate that is not proven wrong | **Stop.** Ask |

Stale or wrong assertions, timeouts and retries may be changed alone when the
evidence proves the old value wrong. Turning CI green by checking less is not a
fix. Secrets and repository settings also go to the user.

## 1. Find out what is really failing

Do not trust the user's account: it is often one workflow short. Run

```bash
git fetch --all --prune
git status -sb   # work on develop, level with origin/develop
bash .claude/skills/fixing-ci-failures/scripts/ci-status.sh
```

It prints the latest run of every workflow on develop and main. Read it like this:

- A failure on develop, or on main at the same commit as develop, is in scope.
- If more (or fewer) workflows fail than the user said, say so in one short
  message and carry on with what is really failing. No need to wait for a reply.
- `cancelled` is neither pass nor fail: look at why, and at the run before it.
- A run still in progress on the newest commit: wait for it. A run stuck
  `pending` does not block diagnosis or a report; cancel stale runs only once
  you are watching your own push (step 5). Likewise, do not hold back a proven
  "needs a config change" report while other runs finish.
- Workflows that are green are assumed fine. Do not rerun or watch them unless
  your fix can affect them.

## 2. Diagnose before editing

Diagnose **every** failing workflow first, then act: if one needs a Nix config
change, you stop before pushing anything, and the user gets one complete report.

Delegate to `nix-debugger` with a diagnose-only brief (run and job ids, commit,
last green run; ask for failing item, exact error, root cause, which row of the
stop line, minimal fix). The repo CLAUDE.md agent rules apply throughout:
`nix-debugger` diagnoses, `nix-config-architect` / `nix-test-author` write,
`nix-checker` verifies.

A red gate step is only the messenger. Get the real error from the test logs
(`gh run download <run id> -D <new scratchpad dir>`) or the notify job's
`HANDOFF.md` (`gh run view --job <notify job id> --log`); `--log-failed` mostly
returns setup noise. Earlier red runs may have had a different cause, so
compare against the last green one. Some tests swallow the error (`tryEval`
prints only "not instantiable"); reproduce locally then. Read
`Documentation/usage/ci/build-workflows.md` before touching any workflow.

A proposed config fix may be tried in a scratch copy (`git archive` into the
scratchpad), never in the repo.

Each cause must be **proven** (reproduced locally, or an exact log line tied to
a change) before a push. Never push a guess to see what CI says.

**Outage or flake** (network, cache 5xx, dead runner, nothing wrong in the
repo): `gh run rerun <id> --failed`, at most twice. If it recurs and the cause
is clear, harden the workflow (retry, timeout); otherwise report it.

## 3. If it needs a Nix config change

Stop. Report every failure in one message: where reality differed from what the
user said, root cause in plain words, the exact proposed change, whether it is
temporary, what was and was not verified, and any test-only fixes you are
holding (describe them, do not apply them: they go in with the approved change,
or on their own if the user says no). End with the question. Send a PushNotification, since work is now blocked on
the user. Change nothing and leave main alone.

If the user approves, apply it through `nix-config-architect` and continue at
step 4. Approval covers that change only: a later, different config change
stops again.

## 4. Fix, verify, push develop

1. Fix through the owning agent. Test changes follow the `adding-nix-tests`
   skill (docs sync included); workflow edits also update `build-workflows.md`
   and pass `.github/scripts/check-workflow-invariants.py`.
2. Verify locally what can be verified, with only the affected tests
   (`nix-checker`; before heavy tests run
   `.claude/skills/_shared/resource-check.sh`). New files must be `git add`ed
   first.
3. Commit only your own files. The pre-commit hook runs `git add -u`, which
   would sweep in the user's unfinished edits: if the tree has unrelated
   changes, format your files yourself and commit with `--no-verify`. No
   attribution lines.
4. `git push origin develop`.

**Temporary workarounds**, once applied (pin, override, filter, disabled check, permit) each
get their own memory file, so `/auditing-nix-workarounds` can find and undo
them: frontmatter description starting with `ACTIVE temporary workaround`, the
date and commit, every site, why, the removal condition, exact revert steps and
how to verify the revert. Add the `MEMORY.md` line.

## 5. Watch

Watch the workflows that were failing, plus any your diff can actually affect:
a workflow file or script affects the workflows that run it; `templates/tests`
or any file a test reads
affects the test workflows of the platforms that run those folders (`common/`
is both Linux and macOS) and `Check CI workflow files`; anything the builds evaluate
affects the build workflows. Say which you picked and why.

Run in the background (builds can take hours). Workflow names must match the
`ci-status.sh` output exactly:

```bash
bash .claude/skills/fixing-ci-failures/scripts/watch-ci.sh "$(git rev-parse HEAD)" "NixOS Tests" "Darwin Tests"
```

It also handles a known annoyance: after consecutive pushes, the newest run
often sits `pending` behind a superseded run that never cancels. After 5
minutes the script force-cancels the older run of the same workflow and branch.
That applies to any workflow on the pushed commit, watched or not.

## 6. Loop or finish

- **Red:** back to step 2 with the new logs. At most **3 pushes for the same
  failure**, then stop and report what you learned. A different failure that
  appears gets its own count.
- **All watched green:** main may lag develop but never lead it.

  ```bash
  git fetch origin
  git log --oneline origin/main..origin/develop   # goes in the summary
  git push origin origin/develop:main             # fast-forward only, never force
  git fetch origin main:main
  ```

  Commits already on develop ride along; that is intended. If the push is not a
  fast-forward, main has something develop lacks: stop and tell the user. If
  the user committed to develop after the watched commit, push the watched
  commit (`<sha>:main`), not the newer untested one. Do not wait for main's CI.

## Final summary

Short, in this order: what was failing (and where that differed from what the
user said), root cause per failure, what changed (commits), watched runs and
results, reruns or force-cancels, commits that reached main, temporary
workarounds recorded, anything unverified or left for the user. If anything is
the user's to do, put it last.
