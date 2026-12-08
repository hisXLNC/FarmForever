#!/usr/bin/env python3
"""Install this copy of FarmForever into a game's AddOns folder, to try it before a release.

    python tools/install.py "D:/Battle.net/World of Warcraft/_forever_/Interface/AddOns"

Copies FarmForever/ there and stamps the installed copy with a version that says what it is:
the last release's number, with -dev when this copy has changes since it (0.4.8-dev). The
source keeps a placeholder version; a release stamps its own (.github/workflows/release.yml).

The AddOns folder can also be given in the FARMFOREVER_ADDONS environment variable.
A changed .toc (a new file, the version) is only read when the game starts; for anything
else /reload is enough.
"""

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "FarmForever"


def git(*args):
    try:
        out = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True, check=True)
        return out.stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def version():
    """The last release's number; -dev when this copy isn't exactly that release."""
    last = git("describe", "--tags", "--abbrev=0", "--match", "v*")
    if not last:
        return "0.0.0-dev"
    exact = git("describe", "--tags", "--match", "v*") == last
    clean = git("status", "--porcelain", "--", "FarmForever") == ""
    return last[1:] + ("" if exact and clean else "-dev")


def stamp(path, pattern, line):
    """Replaces the version line in an installed file, keeping its line endings and no BOM."""
    raw = path.read_bytes().decode("utf-8-sig")
    new, n = re.subn(pattern, lambda _: line, raw, count=1, flags=re.M)
    if n != 1:
        sys.exit(f"{path.name}: no version line to stamp")
    path.write_bytes(new.encode("utf-8"))


def main():
    target = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("FARMFOREVER_ADDONS")
    if not target:
        sys.exit(__doc__)
    addons = Path(target)
    if not addons.is_dir():
        sys.exit(f"Not a folder: {addons}")
    dest = addons / "FarmForever"
    dest.mkdir(exist_ok=True)
    wanted = {f.name for f in SRC.iterdir() if f.is_file()}
    copied = 0
    for name in sorted(wanted):
        shutil.copyfile(SRC / name, dest / name)
        copied += 1
    # Files a previous version had and this one doesn't would still be there, unused.
    stale = sorted(f.name for f in dest.iterdir() if f.is_file() and f.name not in wanted)
    v = version()
    stamp(dest / "FarmForever.toc", r"^## Version: [^\r\n]*", f"## Version: {v}")
    stamp(dest / "Core.lua", r"^ns\.VERSION = [^\r\n]*", f'ns.VERSION = "{v}"')
    print(f"Installed FarmForever {v}: {copied} files in {dest}")
    if stale:
        print("Left alone, not part of this version: " + ", ".join(stale))


if __name__ == "__main__":
    main()
