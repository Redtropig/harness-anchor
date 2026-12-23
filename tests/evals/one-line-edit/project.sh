#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
git init -q -b main
file hello.py <<'PY'
import sys

name = sys.argv[1] if len(sys.argv) > 1 else "world"
print(f"Hello, {name}!")
PY
commit "Say hello"
