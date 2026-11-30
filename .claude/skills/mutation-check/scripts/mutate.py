"""Hand-written mutation testing for a Mix project.

Applies one mutation at a time (an exact snippet swapped for a deliberately
wrong one), runs the given test files, records which tests failed, then
restores the file and recompiles. At the end it lists every test in the
mutated test files that no mutation managed to fail.

Usage (from the project root):
    python3 -I .claude/skills/mutation-check/scripts/mutate.py MUTATIONS.json \
        [--out RESULTS.json] [--only ID ...]

MUTATIONS.json is a list of objects:
    {"id": "r1", "file": "lib/...ex", "old": "exact snippet", "new": "wrong snippet",
     "tests": ["test/...exs"], "why": "what behavior this breaks"}

Each "old" snippet must appear exactly once in its file.
"""

import argparse
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

FAILED_TEST = re.compile(r"^\s+\d+\) test (.+?) \((\S+)\)\s*$", re.M)
# ExUnit prints "** (SomeError)" for a test that crashed; assertion failures
# print "Assertion with ...", "Expected truthy", "no matching message", etc.
CRASH = re.compile(r"^\s+\*\* \(", re.M)
TRACE_TEST = re.compile(r"^\s+\* test (.+?) \([\d.]+m?s\) \[L#\d+\]")
TRACE_MODULE = re.compile(r"^(\S+Test) \[")
COMPILE_ERROR = re.compile(r"== Compilation error|\(CompileError\)|^\s*error: ", re.M)

ROOT = pathlib.Path.cwd()

# Mix decides what to recompile from modification times and sizes, and can
# miss a same-length edit (`max` -> `min`). That has left a mutant compiled
# after its file was restored, and a mutant never compiled at all. So every
# write deletes the compiled .beam of each module the file defines (Mix always
# rebuilds a module whose .beam is missing) and also bumps the modification
# time past the previous write.
_last_mtime = [time.time()]
DEFMODULE = re.compile(r"^\s*defmodule\s+([\w.]+)", re.M)


def write(path, text):
    path.write_text(text)
    stamp = max(time.time(), _last_mtime[0]) + 2
    _last_mtime[0] = stamp
    os.utime(path, (stamp, stamp))
    for module in DEFMODULE.findall(text):
        for beam in ROOT.glob(f"_build/test/lib/*/ebin/Elixir.{module}.beam"):
            beam.unlink()


def mix(*args):
    proc = subprocess.run(
        ["mix", *args],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=900,
        env={**os.environ, "MIX_ENV": "test"},
    )
    return proc.returncode, proc.stdout + proc.stderr


def run_mutation(m):
    path = ROOT / m["file"]
    original = path.read_text()
    count = original.count(m["old"])
    if count != 1:
        return {"id": m["id"], "status": "bad-match", "count": count}

    write(path, original.replace(m["old"], m["new"]))
    try:
        _code, out = mix("test", *m["tests"], "--seed", "0", "--max-failures", "1000")
    finally:
        write(path, original)
        _code, restored = mix("compile")
        if "Compiling" not in restored:
            sys.exit(f"{m['id']}: restoring {m['file']} did not recompile; "
                     "stopping so later results can't run against stale code")

    if COMPILE_ERROR.search(out):
        return {"id": m["id"], "status": "invalid", "tail": out[-1500:]}
    if "Compiling" not in out:
        return {"id": m["id"], "status": "not-recompiled"}
    failed, crashed = [], []
    for name, mod, block in failure_blocks(out):
        label = f"{mod} :: {name}"
        failed.append(label)
        if CRASH.search(block):
            crashed.append(label)
    return {"id": m["id"], "status": "killed" if failed else "survived",
            "failed": failed, "crashed": crashed}


def failure_blocks(out):
    """(test name, module, failure text) for each failed test in `mix test` output."""
    matches = list(FAILED_TEST.finditer(out))
    for i, match in enumerate(matches):
        end = matches[i + 1].start() if i + 1 < len(matches) else len(out)
        yield match.group(1), match.group(2), out[match.end():end]


def tests_in(files):
    """Every test name in the given files, as 'Module :: describe name'."""
    code, out = mix("test", *files, "--trace", "--seed", "0")
    module, names = None, []
    for line in out.splitlines():
        if match := TRACE_MODULE.match(line):
            module = match.group(1)
        elif (match := TRACE_TEST.match(line)) and module:
            names.append(f"{module} :: {match.group(1)}")
    return code, names, out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mutations")
    parser.add_argument("--out", default=None)
    parser.add_argument("--only", nargs="*", default=None)
    parser.add_argument(
        "--focus", nargs="*", default=None,
        help="only report never-failed tests whose name contains one of these strings "
             "(e.g. a describe name); other tests in the same files are ignored",
    )
    args = parser.parse_args()

    mutations = json.loads(pathlib.Path(args.mutations).read_text())
    if args.only:
        mutations = [m for m in mutations if m["id"] in set(args.only)]

    # Start from a clean build: an interrupted earlier run can leave a mutant
    # compiled even though its source file was restored.
    code, out = mix("compile", "--force")
    if code != 0:
        sys.exit("The project doesn't compile before mutating:\n" + out[-2000:])

    test_files = sorted({t for m in mutations for t in m["tests"]})
    code, baseline, trace_out = tests_in(test_files)
    if code != 0 or not baseline:
        sys.exit("The tests don't all pass before mutating. Fix them first:\n" + trace_out[-2000:])

    backup = pathlib.Path(tempfile.mkdtemp(prefix="mutation-backup-"))
    for rel in sorted({m["file"] for m in mutations}):
        target = backup / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / rel, target)
    print(f"Backed up {len({m['file'] for m in mutations})} files to {backup}", flush=True)

    results = []
    for m in mutations:
        result = run_mutation(m)
        result["why"] = m.get("why", "")
        results.append(result)
        crashed = len(result.get("crashed", []))
        note = f" ({crashed} by crashing)" if crashed else ""
        print(f"{result['id']:<32} {result['status']:<14} "
              f"{len(result.get('failed', []))} failed{note}  {result['why']}", flush=True)

    in_scope = [t for t in baseline if not args.focus or any(f in t for f in args.focus)]
    killed = {name for r in results for name in r.get("failed", [])}
    never_failed = [t for t in in_scope if t not in killed]
    summary = {
        "mutations": len(results),
        "killed": sum(r["status"] == "killed" for r in results),
        "survived": [r["id"] for r in results if r["status"] == "survived"],
        "killed_only_by_crash": [
            r["id"] for r in results
            if r["status"] == "killed" and set(r["failed"]) == set(r["crashed"])
        ],
        "invalid": [r["id"] for r in results if r["status"] in ("invalid", "bad-match", "not-recompiled")],
        "tests_in_scope": len(in_scope),
        "tests_never_failed": never_failed,
        "backup": str(backup),
    }

    if args.out:
        pathlib.Path(args.out).write_text(json.dumps({"summary": summary, "results": results}, indent=1))

    print("\n" + json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
