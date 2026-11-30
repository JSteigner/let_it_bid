---
name: split-commits
description: Split uncommitted work into a series of small, logical commits where each commit compiles and passes `mix precommit` on its own, including partial staging when one file's changes belong to two commits. Use this whenever the user asks to divide, split, organize or group work into commits, asks "how should this be committed", or says to commit a multi-part change. Also use it to propose a commit plan when a feature step finishes with several unrelated changes in the working tree. It proposes the split and waits for the user's go-ahead before committing anything.
---

# Split commits

The goal is a history where every commit is one idea and works on its own: a reviewer can read them in order, and `git bisect` never lands on a broken commit. Getting there takes three things: a good grouping, partial staging where files cross groups, and checking each commit by itself, not just the final tree.

**This user decides when to commit.** Propose the split, then wait for an explicit go-ahead. Don't push or open a PR unless asked. (Auto-fix CI fixes are the exception: the user's standing authorization covers those.)

## 1. Inventory

```bash
git status --short
git diff --stat
git diff            # read it: grouping needs the content, not just file names
```

Also note anything that shouldn't be committed at all (scratch files, local config) and say so.

## 2. Group and order

Group by idea, not by file type. A feature's code, its migration and its tests usually belong together. Order the groups so every commit compiles and passes its own tests:
- A module comes before anything that calls it. A schema and its migration come before the context that queries it.
- Dependency bumps (`mix.lock`) go alone and first, since they're unrelated to the feature.
- Docs and CLAUDE.md rule changes usually go last. They can't break anything, and they read best after the code they describe.
- Pure refactors go in their own commit, before the feature that needed them.

**Files that cross groups** need partial staging. Common cases: a test-support file that imports a module added by a later commit; a router or `application.ex` that gains entries for two features; a config file with settings for two steps. Identify the exact lines that belong to the later commit.

## 3. Propose, then wait

Show the plan as a table and stop:

```
| # | Commit message | Files | Partial staging |
|---|---|---|---|
| 1 | Update db_connection for CVE-… | mix.lock | — |
| 2 | Add Auctions.Rules | rules.ex, rules_test.exs | — |
| 3 | Add the OTP core | auctions.ex, server.ex, … | data_case.ex: whole file (the AuctionsFixtures import held back from #2) |
```

Each commit message gets a subject (imperative, under ~72 characters) and a body explaining *why*, plus the attribution lines this session's instructions call for.

## 4. Commit and check each one (after the go-ahead)

For each commit in order:

1. **Stage it.** Whole files: `git add <files>`. Part of a file: stage the version without the later commit's lines. The working copy stays as it is.
   ```bash
   python3 -I .claude/skills/split-commits/scripts/stage_without.py test/support/data_case.ex \
     --drop '\s*import LetItBid\.AuctionsFixtures'
   ```
   Each `--drop` regex must match whole lines, and every pattern must match something (it refuses to stage otherwise).
2. **Look at what's staged** with `git diff --cached --stat` and `git diff --cached`, checking for stray files or lines.
3. **Commit.**
4. **Check the commit alone.** It stashes everything uncommitted, runs `mix precommit` on just the committed state, and restores the stash:
   ```bash
   .claude/skills/split-commits/scripts/verify_commit.sh
   ```
   Pass another command to check something narrower (`verify_commit.sh mix test test/foo_test.exs`).

If a check fails:
- **The cause is in the commit** (a missing file, an import that belonged earlier): unstaged work is safe in the stash, which the script already restored. Fix it with `git commit --amend` (only before pushing), then check again.
- **The failure isn't about this split** (a new `hex.audit` advisory, a flaky test): stop and tell the user. Don't paper over it inside a feature commit.

If the script exits 3, the stash couldn't be restored. Run `git stash list` and restore it before doing anything else.

## 5. Finish

```bash
git status --short      # should be clean, or only what you said wouldn't be committed
git log --oneline origin/main..HEAD
```

Report each commit with its check result. Run one last check on the full tip if the last commit had no check of its own (e.g. docs only, whose code matches the previous commit's).

## Notes

- Check migrations from an empty database too, once, at the end. The local test database may already have the tables, so `mix precommit` alone won't prove a fresh migrate works:
  `MIX_ENV=test mix ecto.drop && MIX_ENV=test mix ecto.create && MIX_ENV=test mix ecto.migrate`.
- Never use `git add -p` or `git rebase -i`: interactive commands don't work here. `stage_without.py` replaces `add -p` for line-level splits.
