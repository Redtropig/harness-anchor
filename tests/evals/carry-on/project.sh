#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
orders_state <<'NEXT'
Refuse a row without an amount. `parse` in `orders/importer.py` takes it for 0.00 without
a word. The message has to name the line of the file.
NEXT
