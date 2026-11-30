"""Stage a file without some of its lines, leaving the working copy untouched.

For a file whose changes belong to two commits: stage the version with the
later commit's lines removed, commit, then stage the whole file in the later
commit.

Usage (from the project root):
    python3 -I .claude/skills/split-commits/scripts/stage_without.py FILE \
        --drop 'regex' [--drop 'regex' ...]

Each --drop is a regular expression matched against whole lines (without the
newline). Every pattern must match at least one line, so a typo can't silently
stage the full file.
"""

import argparse
import pathlib
import re
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("file")
    parser.add_argument("--drop", action="append", required=True)
    args = parser.parse_args()

    path = pathlib.Path(args.file)
    lines = path.read_text().splitlines(keepends=True)
    patterns = [re.compile(p) for p in args.drop]

    kept, dropped = [], []
    for line in lines:
        if any(p.fullmatch(line.rstrip("\n")) for p in patterns):
            dropped.append(line)
        else:
            kept.append(line)

    unmatched = [p.pattern for p in patterns if not any(p.fullmatch(l.rstrip("\n")) for l in lines)]
    if unmatched:
        sys.exit(f"No line in {args.file} matches: {unmatched}. Nothing staged.")

    blob = subprocess.run(
        ["git", "hash-object", "-w", "--stdin"],
        input="".join(kept), capture_output=True, text=True, check=True,
    ).stdout.strip()

    mode = "100755" if path.stat().st_mode & 0o111 else "100644"
    subprocess.run(["git", "update-index", "--add", "--cacheinfo", f"{mode},{blob},{args.file}"], check=True)

    print(f"Staged {args.file} without {len(dropped)} line(s):")
    for line in dropped:
        print(f"  - {line.rstrip()}")


if __name__ == "__main__":
    main()
