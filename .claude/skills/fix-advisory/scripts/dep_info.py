"""Everything needed to decide how to update one Hex package.

Prints: the locked version, recent releases, the requirement in mix.exs (if
it's a direct dependency), and every locked package that depends on it, with
the version range each one allows. A package that allows only versions below
the fix is what blocks the update.

Usage (from the project root):
    python3 -I .claude/skills/fix-advisory/scripts/dep_info.py PACKAGE
"""

import pathlib
import re
import subprocess
import sys


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    pkg = sys.argv[1]

    lock = pathlib.Path("mix.lock").read_text()
    entries = dict(re.findall(r'^\s+"([a-z0-9_]+)": (\{.*\}),$', lock, re.M))
    if pkg not in entries:
        sys.exit(f"{pkg} is not in mix.lock")

    locked = re.search(r'\{:hex, :\w+, "([^"]+)"', entries[pkg])
    print(f"{pkg}: locked at {locked.group(1) if locked else '(not a hex package)'}")

    direct = re.search(rf'\{{:{pkg},\s*"([^"]+)"', pathlib.Path("mix.exs").read_text())
    print(f"mix.exs: {'requires ' + direct.group(1) if direct else 'not a direct dependency'}")

    print("Required by:")
    found = False
    for name, entry in sorted(entries.items()):
        for req in re.findall(rf'\{{:{pkg}, "([^"]+)"', entry):
            version = re.search(r'\{:hex, :\w+, "([^"]+)"', entry)
            print(f"  {name} {version.group(1) if version else ''}: {req}")
            found = True
    if not found:
        print("  (nothing else; only mix.exs)")

    info = subprocess.run(["mix", "hex.info", pkg], capture_output=True, text=True).stdout
    releases = re.search(r"Recent releases:\n((?:[ \t]+\d[^\n]*\n)+)", info)
    print("Recent releases:")
    print(releases.group(1).rstrip() if releases else "  (couldn't read `mix hex.info`)")


if __name__ == "__main__":
    main()
