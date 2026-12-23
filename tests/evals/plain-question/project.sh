#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
