---
name: mutation-check
description: Prove that tests can actually fail, by planting deliberate bugs (hand-written mutation testing) in the code they cover and checking each test fails on its assertion. Use this whenever the user asks to prove, check or verify that tests can fail, asks for mutation testing, asks whether tests are strong/weak/meaningful or "would catch a bug", or after writing tests that passed on their first run (characterization tests, backfilled tests, refactor safety nets) — CLAUDE.md requires those to be shown failing. Also use it before calling a TDD feature done when some of its tests never went red against real code, and when reviewing a branch's new tests for vacuous assertions.
---

# Mutation check

A test that has only ever failed because its module didn't exist hasn't shown it can catch a wrong answer. This skill plants one small, deliberate bug at a time in the code under test, runs the related tests, and checks that some test fails *on an assertion*. Tests that no bug can fail are weak: they pass for the wrong reason, or test nothing. Each one gets strengthened, or explained as unfixable.

The runner (`scripts/mutate.py`) does the mechanical part. Your job is choosing good mutations and acting on the results.

## 1. Pick the scope

Default scope: tests added or changed on the current branch, plus uncommitted work.

```bash
git diff --name-only origin/main...HEAD -- test lib
git status --short -- test lib
```

If the user names files, a feature or "all tests", use that instead. Generated code the project didn't write (e.g. `phx.gen.auth` tests) is out of scope unless asked for. Code that only runs at compile time (`lib/let_it_bid_web.ex`'s `quote` helpers) can't be mutated without breaking compilation, so it doesn't belong in a mutation run (CLAUDE.md excludes it from coverage for the same reason).

Read each in-scope test and the code it exercises before writing any mutation.

## 2. Write the mutations

Write a JSON list to a scratch file (the session's scratchpad, not the repo):

```json
[
  {"id": "rules-min-bid", "file": "lib/let_it_bid/auctions/rules.ex",
   "old": "amount_cents < minimum_next_bid(state) ->",
   "new": "amount_cents <= minimum_next_bid(state) ->",
   "tests": ["test/let_it_bid/auctions/rules_test.exs"],
   "why": "a bid of exactly the minimum must be accepted"}
]
```

- `old` must appear **exactly once** in the file. Include enough surrounding text to make it unique. A JSON string needs `\n` for line breaks and `\"` for quotes.
- `tests` lists the test files to run. Include every file whose tests might catch the bug, not just the obvious one. A broader run costs seconds and gives better attribution.
- `why` says which behavior the bug breaks. It shows up in the report.

**Aim for at least one mutation per test**, targeting the specific behavior that test claims. The question for each test is "what's the most plausible bug this test exists to catch?" Good mutation types, with examples from this project:

| Type | Example |
|---|---|
| Boundary flip | `<` → `<=` in `validate_bid`; `>` → `>=` |
| Off by one / wrong value | `starting_price` → `starting_price + 1`; `amount_cents` → `amount_cents + 1` |
| Dropped call | delete `broadcast(state, {:bid_placed, bid})`; delete `:ok = Auctions.extend(...)` |
| Dropped rescheduling | `schedule_close(%{state \| ends_at: ends_at})` → `%{state \| ends_at: ends_at}` |
| Removed validation | delete `\|> validate_required(@required_fields)` |
| Wrong branch / order | swap two `cond` clauses; `{:stop, :normal, state}` → `{:noreply, state}` |
| Lost state | `top_bid_cents: bid.amount_cents` → `top_bid_cents: nil` (catches broken serialization) |
| Weakened limits | `max_restarts: 50` → `max_restarts: 3` |
| Wrong query | drop a `where`, `asc` ↔ `desc`, drop a `preload` |
| UI | change a flash kind (`:error` → `:info`), remove a DOM id, hide an element |

Avoid **equivalent mutants**: changes that can't alter behavior, like reordering independent assignments or changing a value that's always overwritten. A surviving equivalent mutant says nothing about the tests. Each mutation must still compile. The runner marks compile errors `invalid` and ignores them, but they waste a run.

## 3. Run it

From the project root, with Postgres running:

```bash
python3 -I .claude/skills/mutation-check/scripts/mutate.py MUTATIONS.json --out RESULTS.json \
  --focus "create_demo_user/0" "POST /users/demo"
```

`--focus` limits the "never failed" list to tests whose full name (`describe` plus test name) contains one of the given strings. Use it whenever the in-scope tests share files with tests you aren't checking, which is almost always. Without it, every other test in those files shows up as "never failed".

It runs mutations one at a time, never in parallel: they share `lib/` and `_build`. It also:
- refuses to start if the in-scope tests don't all pass first,
- backs up every file it touches and prints the backup path,
- restores each file in a `finally`, then recompiles before the next mutation,
- marks a mutation `not-recompiled` if Mix didn't rebuild it, so a stale build never counts as a result.

Expect about 5–20 seconds per mutation (longer for files with timer-based server tests). For more than ~20 mutations, run it in the background and wait for the completion notice rather than polling.

**Never run two mutation runs, or a mutation run and other `mix` commands, at the same time in one checkout.** They'd compile each other's half-edited files.

If a run is interrupted, compare `lib/` with the printed backup path and restore from it before doing anything else:

```bash
diff -rq lib <backup>/lib
```

## 4. Read the results

The summary lists:
- **`survived`**: mutations no test caught.
- **`tests_never_failed`**: in-scope tests that no mutation failed.
- **`invalid`**: mutations that didn't compile or whose snippet didn't match. Fix and rerun those IDs with `--only`.
- **`killed_only_by_crash`**: mutations caught only because a test raised (`** (SomeError)`), not because an assertion failed. Look at each one. A crash counts when it *is* the behavior that would break in production: two demo users given the same email crash on the unique index, so the test still catches that bug. It doesn't count when the crash comes from the test's own setup or an unrelated code path. Then the test never got to check anything, so treat it as weak.

For each survivor, decide which it is:
1. **A weak test**: the bug is real and plausible, but the test passes anyway. Common causes: an assertion masked by another rule (an extension shorter than the time left hid a broken anti-snipe window check), asserting on something the bug doesn't change, a `refute_receive` timeout too short to see the effect, or a fixture that accidentally satisfies the broken code.
2. **An equivalent mutant**: explain why the behavior can't change, and drop it.
3. **Untested behavior**: no test claims this at all. Say so; it may need a new test.

For each test in `tests_never_failed`, write a targeted mutation for it if you hadn't, or treat it as weak.

## 5. Fix weak tests, then prove the fix

Strengthen a weak test so the bug makes it fail. Then rerun just those mutations (`--only ID ...`) and confirm they're now caught. Don't change production code to make a mutation fail. The goal is better tests, not different code. Tell the user about each test you changed and why it was weak. A test that passed under a real bug is a finding worth knowing.

## 6. Report

Keep it short:

```
**Mutation check: <scope>**
- <N> mutations, <K> caught, <S> survived, <I> invalid (fixed and rerun / dropped)
- <T> tests in scope, all failed under at least one mutation   ← or list the ones that didn't
- Weak tests found and fixed: <test name>: <why it was weak> → <what changed>
- Equivalent mutants dropped: <id>: <why>
```

Finish by running the project's full check (`mix precommit`) so the strengthened tests still pass on the real code.

## Project notes (let_it_bid)

- **Auction server tests** are `async: false` and use the shared sandbox. If a mutation kills a server, wait until it's idle first (`wait_until_idle/1` in `DataCase`). Killing a process mid-query breaks the shared connection and makes later tests fail for unrelated reasons.
- A mutation that lowers `ServerSupervisor`'s restart limit can take the whole app down during its run. That's fine, since each mutation runs in its own `mix test`, but expect noisy output.
- Mutations in `test/support/` don't test anything; mutate `lib/` only.
