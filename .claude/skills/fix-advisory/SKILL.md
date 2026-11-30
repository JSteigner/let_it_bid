---
name: fix-advisory
description: Fix a dependency security advisory or retired package reported by `mix hex.audit`, locally or in CI, by finding the patched version, working out whether it fits the current constraints or which parent dependency blocks it, updating only what's needed, assessing whether the vulnerability affects this app, and verifying with `mix precommit`. Use this whenever `mix precommit` or CI fails at `hex.audit`, the user mentions a CVE, GHSA or security advisory in a dependency, asks to update a vulnerable package, or an Auto-fix CI event points at a failed audit. Also use it for a "retired package" error from hex.audit.
---

# Fix a dependency advisory

`hex.audit` runs inside `mix precommit` and in CI, and it fails the whole run as soon as any locked package has a published advisory. New ones appear often (four in the first week of this project), so most failures aren't caused by your change. Fix them in their own small commit, not mixed into feature work.

## 1. Read the advisory

From the failing output (local or `gh run view <id> --log-failed`):

```
Advisories:
  db_connection 2.10.2 - EEF-CVE-2026-133555 (HIGH)
    Code execution via the :log option of forged DBConnection.Stream structs
    https://osv.dev/vulnerability/EEF-CVE-2026-133555
```

Note the package, the locked version, the ID, the severity and the one-line summary. Then ask: **does this affect this app?** Check whether the app uses the vulnerable feature (`grep -rn` for the module or option named). For example, the LiveView advisory about skipped `live_session` `on_mount` hooks *did* affect this app, because its auth runs through those hooks. Say which it is when you report. Fix it either way: the audit gate fails regardless, and unused code paths can become used later.

## 2. Find the fix and what constrains it

```bash
python3 -I .claude/skills/fix-advisory/scripts/dep_info.py <package>
```

It prints the locked version, recent releases, the `mix.exs` requirement (if it's a direct dependency), and every locked package that depends on it, with the range each one allows. The patched release is normally the newest one, published around the advisory date. Check the advisory link if unsure.

That gives one of three cases:

| Case | Example | Do |
|---|---|---|
| **Patch or minor fix within every range** | `db_connection` 2.10.3, allowed by `~> 2.9` in `ecto_sql` and `postgrex` | `mix deps.update <package>` |
| **A parent's range blocks the fix** | `idna` 8.0.0 was blocked by `swoosh` 1.29 (`< 8.0.0`) | find a parent release that allows it (`mix hex.info <parent> <version>` lists its requirements), then `mix deps.update <parent> <package>` |
| **The fix needs a `mix.exs` change** | a direct dependency's `~> 1.2.0` excludes the fixed 1.3 | that's editing `mix.exs`: ask the user first (CLAUDE.md), and read the changelog for breaking changes |

Ask the user first, too, before any **major-version** bump, even one that happens inside the lock (like `idna` 7 → 8). Explain what moves and why.

`mix deps.update` may move other packages that the new version requires (`phoenix` 1.8.16 → 1.8.17 came with LiveView 1.2.14). Read its "Upgraded:" list and report every package that moved.

## 3. Verify on its own

Run the checks with any unrelated uncommitted work set aside, so the result reflects only the dependency change:

```bash
git stash push --include-untracked --quiet --message "fix-advisory: unrelated work" -- . ':!mix.lock'
mix precommit; echo "exit=$?"
git stash pop --quiet
```

`hex.audit` must pass, and so must everything after it: compile, Credo, Dialyzer and the tests. A dependency bump can change behavior. If the stash fails to restore, check `git stash list` and restore it before anything else.

## 4. Commit (when allowed)

Only `mix.lock` (and `mix.exs` if the user approved a constraint change):

```
Update <package> to <version> for <CVE id>

<One line on the vulnerability, and whether it affects this app.> <Any
packages that moved with it.> Found by hex.audit <locally / in CI>.
```

Add the attribution lines this session's instructions call for. Commit only when the user says so, or when an Auto-fix event authorized the fix. If you're on a feature branch and `main` is affected too, suggest putting the fix on its own branch from `main`, so it can merge without waiting for the feature.

## 5. Report

```
**<package> <old> → <new>** (<CVE id>, <severity>)
- What it is: <one line>. Affects this app: <yes/no, because ...>
- Also moved: <packages>
- `mix precommit` passes with only this change (<N> tests)
```

## Retired packages

`hex.audit` also fails for a retired release ("retired: security" / "deprecated"). Same steps: `dep_info.py` shows the releases, and `mix hex.info <package> <version>` shows the retirement reason.
