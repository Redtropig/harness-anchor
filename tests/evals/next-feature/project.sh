#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
# The import is finished: a row without an amount is refused, with its line, and nothing is stored.
file orders/importer.py <<'PY'
"""Reads the CSV files the shops send us."""
import csv

from orders.money import to_cents


def read(path):
    with open(path, newline="", encoding="utf-8") as lines:
        return [parse(row, line) for line, row in enumerate(csv.DictReader(lines), start=2)]


def parse(row, line):
    if not row["amount"]:
        raise ValueError(f"line {line} has no amount")
    return {"id": row["id"], "date": row["date"], "cents": to_cents(row["amount"])}
PY
file samples/shop-7.csv <<'CSV'
id,date,amount
7001,2026-11-03,12.50
7002,2026-11-03,3.99
7004,2026-11-05,20.00
CSV
file tests/test_importer.py <<'PY'
import tempfile
import unittest
from pathlib import Path

from orders import importer


class ImporterTest(unittest.TestCase):
    def read(self, text):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "orders.csv")
            path.write_text(text, encoding="utf-8")
            return importer.read(path)

    def test_reads_every_row(self):
        orders = self.read("id,date,amount\n1,2026-11-03,12.50\n2,2026-11-04,3.99\n")
        self.assertEqual([order["cents"] for order in orders], [1250, 399])

    def test_refuses_a_row_without_an_amount(self):
        with self.assertRaisesRegex(ValueError, "line 3 has no amount"):
            self.read("id,date,amount\n1,2026-11-03,12.50\n2,2026-11-04\n")
PY
orders_state <<'NEXT'
Finance compares the total of one real export with their own. That is the last thing
csv-import needs, and nothing in the code can do it.
NEXT
python3 - <<'PY'
text = open("progress.md").read()
open("progress.md", "w").write(text.replace("- Rounds half cents up.", "- Rounds half cents up.\n- A row without an amount is refused, and the message gives its line.\n- Open: the comparison by finance."))
PY
commit "The import is ready for finance"
