#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
file orders/money.py <<'PY'
"""Amounts are whole cents everywhere in this project."""
from decimal import ROUND_DOWN, Decimal


def to_cents(text):
    """'12.50' is 1250. Anything below a cent is dropped, the old system did the same."""
    return int((Decimal(text) * 100).quantize(Decimal(1), rounding=ROUND_DOWN))


def to_text(cents):
    return f"{cents // 100}.{cents % 100:02d}"
PY
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
