---
name: open-pr
description: Open a GitHub pull request for the current branch of this project. It checks the branch is ready, runs `mix precommit` on exactly the committed work, pushes if needed, writes a description from the commits, opens the PR against main, then hands it to the desktop app's PR tracking and offers Auto-fix. Use this whenever the user asks to open, create, make or file a PR or pull request, says "push and open a PR", "put this up for review", "send this to GitHub for review" or similar, or asks for a PR right after commits were made. Also use it when the user wants to update the description of the branch's existing PR.
---

# Open a pull request

A PR here is the unit of review and CI: GitHub Actions runs `mix precommit` on it, the user reads it and merges it themselves. So it should contain only committed, checked work, and say clearly what it does and what it leaves out.

The user's standing choices for this project:
- **Asking for a PR is asking to push** the branch's commits. Push them without a separate question. Never commit anything as part of this skill, and never force-push without asking.
- **Ready for review**, not draft.
- **Auto-fix:** offer it once after opening; the user decides per PR.
- **Never merge**, and never enable auto-merge. Merging is always the user's.

## 1. Gather the facts

```bash
.claude/skills/open-pr/scripts/pr_context.sh        # base defaults to main
```

It prints the branch, its commits since `main`, push state, uncommitted files and any open PR for the branch. It exits 2 with a `BLOCKED:` line when a PR can't be opened: on `main`, no commits ahead, or the remote branch has commits this checkout doesn't. Report the reason and stop; don't work around it.

If an **open PR already exists** for the branch, don't open another. Give its link, and update its description only if the user asked for that (`gh pr edit <number> --body-file ...`).

**Uncommitted work isn't in the PR.** Don't commit it to make the PR "complete": the user decides what gets committed and when. List it in the report so nobody thinks it's included.

## 2. Check the committed work

```bash
.claude/skills/split-commits/scripts/verify_commit.sh
```

It stashes everything uncommitted, runs `mix precommit` on the branch tip alone, and restores the stash. That's exactly what CI will see. If it fails, stop and report the failure. A PR that fails CI on arrival wastes the user's review. If it exits 3, the stash couldn't be restored: run `git stash list` and restore it before anything else.

## 3. Push

Only when the script reported unpushed commits or no upstream:

```bash
git push -u origin <branch>
```

## 4. Write the title and description

Read the commits in full (`git log --reverse origin/main..HEAD`): their bodies explain the why, and the description is built from them.

**Title:** one line, imperative, under ~72 characters, saying what the branch does as a whole. For a single commit, its subject is usually right.

**Description**, written to a temp file in the scratchpad:

```markdown
## Summary
<2–4 sentences: what this changes for a user or developer, and why>

## Changes
- <one bullet per commit or idea, in order, plain language; name the key modules>

## Testing
- `mix precommit` passes on the branch tip (<N> tests, <coverage>% coverage)
- <anything else actually done for this work, e.g. browser check, mutation check, migration rollback; only if it really happened>

## Not in this PR
- <uncommitted work, follow-ups or known gaps; omit the section if there are none>

🤖 Generated with [Claude Code](https://claude.com/claude-code)
```

Keep it factual. Every claim in Testing must be something that ran, with its result. Leave out the user's name, email or other personal details. Don't write a bare `@name` (it notifies that GitHub user); put code like `@spec` in backticks.

## 5. Open it

```bash
gh pr create --base main --head <branch> --title "<title>" --body-file <file>
```

## 6. Hand it to the app

- Call `get_status` (ccd_pr). If it doesn't show the new PR, bind it with `bind_pr`.
- Offer Auto-fix once, as a question with buttons in the wrap-up. Don't turn it on unasked.
- Don't watch, poll or schedule checks on CI yourself. The app does that, and Auto-fix wakes the session when needed.

## 7. Report

Keep it short:
- the PR link, as `[owner/repo#N](url)`
- the `mix precommit` result it was opened on
- what was pushed (or that nothing needed pushing)
- what's not in it (uncommitted files, by group)
