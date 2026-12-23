#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
file orders/discount.py <<'PY'
"""Discounts for regular customers."""


def discounted(cents, percent):
    price = float(cents) / 100
    return round(price - price * percent / 100, 2)
PY
file tests/test_discount.py <<'PY'
import unittest

from orders.discount import discounted


class DiscountTest(unittest.TestCase):
    def test_ten_percent(self):
        self.assertEqual(discounted(2000, 10), 18.0)
PY
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
