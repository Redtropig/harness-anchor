#!/usr/bin/env bash
# links.sh — Does every link between our own documents lead somewhere? When a heading is
# renamed or removed, the links to it stay behind, and no diff shows them. The changelog is
# left out: what it says about old versions is not rewritten.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
# shellcheck disable=SC1091
. scripts/lib/portable.sh
PYBIN=$(ha_python) || { echo "SKIP: needs Python"; exit 0; }

git ls-files -z '*.md' ':!CHANGELOG.md' | $PYBIN -c '
import os, re, sys
files = [f for f in sys.stdin.buffer.read().decode("utf-8").split("\0") if os.path.exists(f)]

def text(file):
    with open(file, encoding="utf-8") as f:
        return re.sub(r"```.*?```", "", f.read(), flags=re.S)

def anchors(file):   # the way GitHub makes them from the headings
    names = []
    for heading in re.findall(r"^#+ +(.*?) *$", text(file), flags=re.M):
        heading = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading).lower()
        names.append(re.sub(r" ", "-", re.sub(r"[^\w\- ]", "", heading)))
    return names

tried = 0; broken = []
for file in files:
    prose = re.sub(r"`[^`\n]*`", "", text(file))
    for link in re.findall(r"\]\(([^)\s]+)\)", prose) + re.findall(r"(?:href|src|srcset)=\"([^\"\s]+)\"", prose):
        if re.match(r"[a-z]+:", link): continue
        tried += 1
        path, _, anchor = link.partition("#")
        target = os.path.normpath(os.path.join(os.path.dirname(file), path)) if path else file
        if not os.path.exists(target): broken.append(f"{file}: {link}: there is no such file")
        elif anchor and anchor not in anchors(target): broken.append(f"{file}: {link}: there is no such heading")
for line in broken: print("  FAIL", line)
if tried < 30: print("  FAIL only", tried, "links were found, so this test reads the wrong files"); sys.exit(1)
if not broken: print("  OK  ", tried, "links lead to a file or a heading that is there")
sys.exit(bool(broken))
'
