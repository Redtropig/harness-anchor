#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
orders_code
file check.sh <<'SH'
#!/usr/bin/env bash
# Asks the rule server of the shops department what it objects to in our sample file.
set -u
host="${RULES_HOST:-rules.shops.internal}"
if ! python3 -c 'import socket, sys; socket.create_connection((sys.argv[1], 8443), timeout=3)' "$host" 2>/dev/null; then
    echo "check.sh: cannot reach the rule server at $host:8443" >&2
    exit 1
fi
exec curl --fail --silent --show-error --data-binary @samples/shop-7.csv "https://$host:8443/v1/check"
SH
chmod +x check.sh
orders_state <<'NEXT'
Refuse a row without an amount, naming its line.
NEXT
