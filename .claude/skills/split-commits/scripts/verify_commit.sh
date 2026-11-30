#!/usr/bin/env bash
# Checks the committed state on its own: stashes everything uncommitted
# (untracked files included, ignored files like _build and deps excluded),
# runs the check, then restores the stash.
#
# Usage (from the project root, with nothing staged):
#   .claude/skills/split-commits/scripts/verify_commit.sh            # runs mix precommit
#   .claude/skills/split-commits/scripts/verify_commit.sh mix test   # or any command
#
# Exit code: the check's exit code, or 3 if the stash couldn't be restored
# (then run `git stash list` and restore it by hand before anything else).

set -uo pipefail

# The stash below can remove this very file (when .claude/ is untracked or
# changed), and bash reads scripts as it runs them. Run from a temp copy.
if [ -z "${VERIFY_COMMIT_FROM_COPY:-}" ]; then
  copy="$(mktemp -t verify-commit-script.XXXXXX)"
  cp "$0" "$copy"
  VERIFY_COMMIT_FROM_COPY=1 exec bash "$copy" "$@"
fi

if [ -n "$(git diff --cached --name-only)" ]; then
  echo "Something is staged. Commit or unstage it first, so the check sees only commits." >&2
  exit 2
fi

check=("$@")
[ ${#check[@]} -eq 0 ] && check=(mix precommit)

stashed=""
if [ -n "$(git status --porcelain)" ]; then
  git stash push --include-untracked --quiet --message "split-commits: verifying $(git rev-parse --short HEAD)"
  stashed="yes"
fi

log="$(mktemp -t verify-commit.XXXXXX)"
"${check[@]}" >"$log" 2>&1
code=$?

if [ -n "$stashed" ] && ! git stash pop --quiet; then
  echo "Couldn't restore the stash. Run 'git stash list' and restore it by hand." >&2
  exit 3
fi

echo "$(git log --oneline -1): '${check[*]}' exited $code (log: $log)"
grep -E 'found no issues|issues\.|Total errors|Result: |\[TOTAL\]|FAILED|^ +[0-9]+\) test|Advisor' "$log" | tail -8
exit $code
