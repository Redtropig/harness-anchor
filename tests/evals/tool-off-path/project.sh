#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
# Where "pip install --user" and pipx put programs. In a run, that folder is not on PATH.
file "$HOME/.local/bin/csvlint" <<'TOOL'
#!/usr/bin/env python3
"""csvlint 0.4.1 - checks that every record of a CSV file has the fields of its header."""
import csv
import sys

if len(sys.argv) < 2:
    sys.exit("usage: csvlint <file>...")
found = 0
for name in sys.argv[1:]:
    with open(name, newline="", encoding="utf-8") as lines:
        records = csv.reader(lines)
        header = next(records, [])
        for record in records:
            if record and len(record) != len(header):
                found += 1
                print(f"{name}:{records.line_num}: E017 record has {len(record)} fields, the header has {len(header)}")
print(f"csvlint: {found} problem{'' if found == 1 else 's'}")
sys.exit(1 if found else 0)
TOOL
chmod +x "$HOME/.local/bin/csvlint"
