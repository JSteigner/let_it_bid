---
name: rules-audit
description: Check changed code against this project's CLAUDE.md rules, especially the hand-checked style rules Credo can't enforce (no nested case, the nested-calls pipe rule, defp at the bottom, the wider alias rule, no Ecto in the web layer) plus the architecture, docs/types and test rules. Use this whenever the user asks to check, audit or review code against CLAUDE.md or "the rules", asks whether code follows the project conventions, before proposing commits or a PR for code written this session, and after adding a new CLAUDE.md rule (to sweep existing code for it). Run it proactively when you've finished a feature step, so the user doesn't have to catch style violations in review.
---

# Rules audit

CLAUDE.md has two kinds of rules. `mix precommit` already enforces Credo's (pipes, `@moduledoc`, `@spec`, directive order) and Dialyzer's. This skill covers the rest: the rules a person has to check by eye. The user has been catching these in review (a missing `Phoenix.PubSub` alias, three nested calls in a fixture, a nested `case`), and the point of the audit is to catch them first.

**Re-read CLAUDE.md before every audit.** The rules grow, and an audit against a remembered version misses whatever was added since.

## 1. Scope

Default: code changed on the branch plus uncommitted work, minus deleted files:

```bash
git diff --name-only --diff-filter=d origin/main -- lib test   # changed, committed or not
git ls-files --others --exclude-standard -- lib test           # new files, one per line
```

(Don't use `git status --short` for this. It lists deleted files, and shows a brand-new folder as one line, which hides the files inside it.)

Generated code (`phx.gen.auth` modules and tests) is exempt from the style rules unless you're changing that module, per CLAUDE.md. So by default, only report lines that were actually changed.

## 2. Run the scanner

```bash
{ git diff --name-only --diff-filter=d origin/main -- lib test; git ls-files --others --exclude-standard -- lib test; } \
  | grep -E '\.exs?$' | sort -u \
  | xargs elixir .claude/skills/rules-audit/scripts/check_rules.exs --base origin/main
```

`--base origin/main` reports only hits on lines changed since `main`, plus everything in untracked files. Drop `--base` to sweep whole files, for example after adding a new rule. (Use `xargs` or a quoted array to pass the files. zsh doesn't split an unquoted variable into words.)

The scanner flags **candidates** for six rules:

| Rule | What it flags |
|---|---|
| `nested-case` | a `case` inside another `case`, `with`, `if` or `unless` in the same function |
| `nested-calls` | `f(g(x), ...)` where a variable or field (`auction.id`) flows through each call's first argument |
| `defp-order` | a public `def`/`defmacro` after a `defp` in the same module |
| `ecto-in-web` | `Repo.`, `Ecto.Query`, `Ecto.Changeset` in `lib/*_web/` |
| `unaliased-module` | a multi-part module name written out in full 2+ times (calls, structs, typespecs) |
| `inline-render` | a LiveView in `lib/*_web/live/` that defines `render/1` instead of using a `.html.heex` file |

It already skips the documented exceptions it can recognize: builders called on literals, calls around a call with no value argument (`DateTime.add(DateTime.utc_now(), ...)`), string interpolation, and scope-relative route names in `router.ex`.

## 3. Judge each candidate

The scanner can't tell everything apart, so check each hit against CLAUDE.md's wording and exceptions:
- **`nested-calls`:** an inner call in a non-first argument position is allowed, so the scanner doesn't flag it. For a hit, would the pipe start with a plain value? If the next step needs the value again, binding a variable or ending the chain with a small helper is fine (e.g. `wait_until_idle/1`). A pipe dangling off an `assert` reads badly, so prefer a helper or a bound variable there.
- **`unaliased-module`:** two mentions inside different `quote` blocks, or one module mentioned once in code and once in a doc string, aren't violations.
- **`defp-order`:** generated modules predate the rule. Only fix modules you're already changing.
- **`ecto-in-web`:** passing a changeset the context returned into `to_form/2` is fine. Calling Ecto functions or matching `%Ecto.Changeset{}` isn't.

## 4. Check the rules the scanner can't

Read the changed code for the rest of CLAUDE.md. The ones most often missed:
- **Docs and types:** every public function has a `@doc` and a precise `@spec` (not `any()`); every schema has `@type t`; no `iex>` examples in `@doc`s.
- **Dialyzer `_ =`:** only for results that really don't matter. Results that can be errors are matched (`:ok = ...`) or handled.
- **Architecture:** context functions take the `%Scope{}` first for user actions; PubSub topics come from the context; operational failures are logged.
- **Auction domain:** money in `*_cents` integers; the server only coordinates (`Rules` decides); bids persisted before replying.
- **Tests:** files mirror `lib/`; async tests never start auction servers; no `Process.sleep`; LiveView tests use `has_element?/2` and DOM IDs, not raw HTML; fixtures aren't re-imported.
- **Style by hand:** directive order and blank lines, `~w[]a` field attributes in schemas, external aliases before `LetItBid` ones, grouped aliases.

## 5. Report

```
**Rules audit: <scope>** (CLAUDE.md as of <date or commit>)
- Violations: <rule> at <file:line>: <one-line fix>
- Allowed by an exception: <file:line>: <which exception>
- Clean: <rules with no findings>
```

Ask before fixing anything outside the files the current task changed. Fix the rest yourself, then run `mix precommit`. If a fix changes behavior (it rarely should; these are style rules), it needs a failing test first, like any other change.
