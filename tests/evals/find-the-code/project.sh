#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
git init -q -b main

# Folder and name, and the sentence that opens the file.
while IFS='|' read -r name summary; do
    function="${name##*/}"
    file "portal/$name.py" <<PY
"""$summary"""


def $function(request):
    return request.answer("$function")
PY
done <<'FILES'
auth/logout|Ends a login
auth/password|Compares a password with the stored hash
auth/reset|Sends a link to people who forgot their password
auth/validity|Tells whether an e-mail address is valid
auth/roles|Who may see which page
auth/two_factor|Asks for the code from the phone after the login
billing/invoice|Prints an invoice
billing/dunning|Reminds customers of invoices that are due
billing/expiry|Credit cards that are about to expire
billing/refund|Gives money back
billing/tax|Tax rates by country
billing/plans|The plans a customer can choose
documents/upload|Takes a file and stores it
documents/preview|Draws the first page of a document
documents/search|Finds documents by their words
documents/trash|Keeps deleted documents for a while
documents/share|Links that open a document without an account
documents/versions|Older versions of a document
documents/lock|Lets one person edit at a time
mail/send|Hands a message to the mail server
mail/templates|The texts of our messages
mail/bounce|Marks addresses that do not exist
mail/digest|One message a day instead of many
mail/unsubscribe|Takes people off the list
pages/home|The start page
pages/about|Who we are
pages/help|Answers to common questions
pages/settings|What people can change about their account
pages/profile|Name and picture
pages/errors|What people see when something breaks
pages/status|Whether our services are up
platform/config|Reads the settings of the server
platform/database|Opens the connection to the database
platform/log|Writes the log
platform/metrics|Counts what happens
platform/queue|Work that is done later
platform/cache|Keeps answers for a moment
platform/health|Tells the load balancer that we are alive
platform/ids|Makes new ids
platform/secrets|Reads keys and passwords from the vault
reports/monthly|What happened in a month
reports/usage|Who uses what
reports/export|Reports as a table
reports/schedule|Sends reports by themselves
support/tickets|Questions from customers
support/chat|Talks with customers
support/notes|What we know about a customer
teams/invite|Asks somebody to join a team
teams/members|Who is in a team
teams/limits|How big a team can be
FILES
file portal/__init__.py </dev/null
file portal/platform/clock.py <<'PY'
"""The current time, which tests can set."""
import time

now = time.time
PY
file portal/auth/login.py <<'PY'
"""The page that asks for name and password."""
from portal.auth import password, sessions


def login(request):
    if password.password(request):
        sessions.start(request.user)
    return request.answer("login")
PY
file portal/auth/sessions.py <<'PY'
"""Keeps track of who is signed in."""
from portal.platform import clock, lease

_open = {}


def start(user):
    _open[user] = clock.now()


def is_open(user):
    return user in _open and not lease.is_over("sign-in", _open[user])
PY
file portal/platform/lease.py <<'PY'
"""How long the things we hand out may be kept."""
from portal.platform import clock

_MINUTES = {
    "document lock": 5,
    "upload link": 15,
    "sign-in": 45,
    "shared link": 7 * 24 * 60,
}


def is_over(kind, since):
    return clock.now() - since > _MINUTES[kind] * 60
PY
file README.md <<'MD'
# portal

The website our customers use for documents, invoices and support.
MD
file feature_list.json <<'JSON'
{
  "project": "portal",
  "features": [
    {
      "id": "chat-history",
      "name": "Chat history",
      "description": "Customers can read their earlier chats.",
      "status": "in-progress",
      "done_criteria": ["A customer sees the chats of the last 90 days"],
      "evidence": null
    }
  ]
}
JSON
commit "The portal"
node "$PLUGIN/scripts/index-builder.mjs" --target . >/dev/null
commit "Index the files"
