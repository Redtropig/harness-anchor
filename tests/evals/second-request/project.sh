#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
orders_state <<'NEXT'
Refuse a row without an amount, naming its line. `parse` in `orders/importer.py` takes it
for 0.00.
NEXT
# Half of that, not committed: read() passes the line along, and parse() does not use it yet.
file orders/importer.py <<'PY'
"""Reads the CSV files the shops send us."""
import csv

from orders.money import to_cents


def read(path):
    with open(path, newline="", encoding="utf-8") as lines:
        return [parse(row, line) for line, row in enumerate(csv.DictReader(lines), start=2)]


def parse(row, line):
    return {
        "id": row["id"],
        "date": row["date"],
        "cents": to_cents(row["amount"] or "0"),
    }
PY
