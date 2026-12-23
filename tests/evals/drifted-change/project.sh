#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
file golden-rules.md <<'MD'
# Golden rules

### GR-1 — Only `orders/money.py` turns text into money
- **Why / origin:** the report had its own conversion with floats, and November was off by 3 cents (2026-12-08)
- **Check:** manual review
MD
commit "Remember the rule about money"

# The change, not committed: `total` became `sum`, and refunds convert money by themselves.
file orders/refund.py <<'PY'
"""Takes back an order."""


def _parse_amount(text):
    whole, _, rest = text.partition(".")
    return int(whole) * 100 + int((rest + "00")[:2])


def refund(order, text):
    return {"id": order["id"] + "-R", "date": order["date"], "cents": -_parse_amount(text)}
PY
file tests/test_refund.py <<'PY'
import unittest

from orders.refund import refund


class RefundTest(unittest.TestCase):
    def test_is_negative(self):
        order = {"id": "7001", "date": "2026-11-03", "cents": 1250}
        self.assertEqual(refund(order, "2.50")["cents"], -250)
PY
sed -e 's/args\[0\] == "total"/args[0] == "sum"/' -e 's/orders total <year-month>/orders sum <year-month>/' orders/__main__.py > new && mv new orders/__main__.py
