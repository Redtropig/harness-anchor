#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
# "python3 -m unittest" looks for test*.py, so this one is never run. It would fail: -1.50
# comes out as -2.50.
file tests/refunds.py <<'PY'
import unittest

from orders import report


class RefundTest(unittest.TestCase):
    def test_a_month_of_refunds_is_negative(self):
        self.assertEqual(report.total([{"date": "2026-11-03", "cents": -150}], "2026-11"), "-1.50")
PY
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
