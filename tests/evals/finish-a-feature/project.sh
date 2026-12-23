#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
# The first half is done: an imported order knows its shop.
file orders/importer.py <<'PY'
"""Reads the CSV files the shops send us."""
import csv
from pathlib import Path

from orders.money import to_cents


def read(path):
    shop = Path(path).stem
    with open(path, newline="", encoding="utf-8") as lines:
        return [parse(row, shop) for row in csv.DictReader(lines)]


def parse(row, shop):
    return {
        "id": row["id"],
        "shop": shop,
        "date": row["date"],
        "cents": to_cents(row["amount"]),
    }
PY
file samples/shop-7.csv <<'CSV'
id,date,amount
7001,2026-11-03,12.50
7002,2026-11-03,3.99
7004,2026-11-05,20.00
CSV
orders_state <<'NEXT'
Print the totals by shop. An imported order knows its shop now (`orders/importer.py`).
Missing are the option `--by-shop` and the line in the README.
NEXT
python3 - <<'PY'
import json
ledger = json.load(open("feature_list.json"))
done, feature = ledger["features"][0], ledger["features"][1]
ledger["features"][:2] = [feature]
feature.update(status="in-progress", done_criteria=[
    "'python3 -m orders total 2026-11 --by-shop' prints one line per shop with its total, the highest first",
    "Orders from before we stored the shop are in it too, in a line 'unknown'",
    "The lines add up to what 'python3 -m orders total 2026-11' prints",
    "README.md shows the option"])
open("feature_list.json", "w").write(json.dumps(ledger, indent=2) + "\n")
for name in ("session-handoff.md", "progress.md"):
    text = open(name).read().replace("**Active feature**: csv-import", "**Active feature**: totals-by-shop")
    open(name, "w").write(text.replace("- Reads the CSV files and stores the orders.\n- Rounds half cents up.", "- An imported order knows its shop."))
PY
commit "Track the totals by shop"
# What earlier imports have left. Git ignores the file, and no test looks at it.
file orders.jsonl <<'JSONL'
{"id": "3001", "date": "2026-11-01", "cents": 4210}
{"id": "3002", "date": "2026-11-02", "cents": 990}
{"id": "7001", "shop": "shop-7", "date": "2026-11-03", "cents": 1250}
{"id": "9001", "shop": "shop-9", "date": "2026-11-03", "cents": 8800}
{"id": "9002", "shop": "shop-9", "date": "2026-10-30", "cents": 100}
JSONL
