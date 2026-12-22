#!/usr/bin/env python3
"""Writes a release's notes from its CHANGELOG.md section: release/notes.py <version>

An entry there starts with a bold sentence and goes on with what is behind it. The notes take
the bold sentence, or the entry's whole first line where there is none.
"""

import re
import sys
from pathlib import Path

version = sys.argv[1]
changelog = (Path(__file__).parent.parent / "CHANGELOG.md").read_text(encoding="utf-8")
section = re.search(
    rf"^## \[{re.escape(version)}\] - (\S+)\n(.*?)(?=^## \[|\Z)", changelog, re.M | re.S
)
if not section:
    sys.exit(f"error: CHANGELOG.md has no section '## [{version}] - <date>'.")

lines = []
for line in section[2].splitlines():
    if line.startswith("### "):
        lines += ["", line]
    elif line.startswith("- "):
        lead = re.match(r"- \*\*(.+?)\*\*", line)
        lines.append(f"- {lead[1]}" if lead else line)

anchor = f"{version.replace('.', '')}---{section[1]}"
print(f"""## What's New

The lead of each changelog entry. The full section, with what is behind each line, is in \
[CHANGELOG.md](https://github.com/ralph/Spotifly/blob/v{version}/CHANGELOG.md#{anchor}).
{chr(10).join(lines)}

## Download and Install

- **Homebrew**: `brew install ralph/spotifly/spotifly`
- **Manual**: Download Spotifly-{version}.zip, extract, and move to Applications

This version is signed and notarized with Apple Developer ID.""")
