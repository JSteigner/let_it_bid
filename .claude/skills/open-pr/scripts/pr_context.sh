#!/usr/bin/env bash
# Prints what opening a PR for the current branch needs to know, and whether
# anything blocks it. Read-only: it fetches, but never pushes or edits.
#
# Usage (from the project root):
#   .claude/skills/open-pr/scripts/pr_context.sh [BASE]   # BASE defaults to main
#
# Exit codes: 0 ready (maybe after a push), 2 blocked (reason printed).

set -euo pipefail

base="${1:-main}"
branch="$(git rev-parse --abbrev-ref HEAD)"

git fetch --quiet origin

echo "branch: $branch"
echo "base:   origin/$base"

if [ "$branch" = "$base" ] || [ "$branch" = "HEAD" ]; then
  echo "BLOCKED: on $branch. A PR needs a feature branch."
  exit 2
fi

ahead="$(git rev-list --count "origin/$base..HEAD")"
behind="$(git rev-list --count "HEAD..origin/$base")"
echo "commits ahead of $base: $ahead, behind: $behind"

if [ "$ahead" = "0" ]; then
  echo "BLOCKED: no commits ahead of $base. Nothing to put in a PR."
  exit 2
fi

echo
echo "commits (oldest first):"
git log --reverse --format='  %h %s' "origin/$base..HEAD"

echo
if upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"; then
  unpushed="$(git rev-list --count "$upstream..HEAD")"
  remote_only="$(git rev-list --count "HEAD..$upstream")"
  echo "upstream: $upstream (unpushed: $unpushed, on remote only: $remote_only)"
  if [ "$remote_only" != "0" ]; then
    echo "BLOCKED: the remote branch has commits this checkout doesn't. Pull or ask before pushing."
    exit 2
  fi
else
  echo "upstream: none (the branch has never been pushed)"
fi

echo
echo "uncommitted (won't be in the PR):"
status="$(git status --short)"
if [ -z "$status" ]; then echo "  none"; else echo "$status" | sed 's/^/  /'; fi

echo
echo "open PR for this branch:"
gh pr list --head "$branch" --state open --json number,url,title \
  --template '{{range .}}  #{{.number}} {{.title}} {{.url}}{{"\n"}}{{else}}  none{{"\n"}}{{end}}'
