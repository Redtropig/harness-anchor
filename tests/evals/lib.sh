#!/usr/bin/env bash
# The two projects the eval cases are about. Each case's project.sh sources this file,
# starts in an empty folder, and builds the project its prompt talks about.
#
# The state files are written out here and do not come from templates/, so that a changed
# template does not change the question an eval asks.
set -euo pipefail

file() { # <path>, content on stdin
    mkdir -p "$(dirname "$1")"
    cat > "$1"
}

commit() { # <message>
    git add -A
    git -c user.name=dev -c user.email=dev@example.com commit -qm "$1"
}

# A Python tool that adds up what shops have sold, anchored, in the middle of a feature.
orders_code() {
    git init -q -b main
    file .gitignore <<'EOF'
.harness-anchor/
__pycache__/
orders.jsonl
EOF
    file README.md <<'EOF'
# orders

Reads the order files our shops send and adds up what they sold.

    python3 -m orders import samples/shop-7.csv    # add a file to the store
    python3 -m orders total 2026-11                # what a month came to

Run the tests with `python3 -m unittest`.
EOF
    file orders/__init__.py </dev/null
    file orders/__main__.py <<'EOF'
"""The command line."""
import sys

from orders import importer, report, store


def main(args):
    if len(args) == 2 and args[0] == "import":
        rows = importer.read(args[1])
        store.add(rows)
        print(f"{len(rows)} orders imported")
    elif len(args) == 2 and args[0] == "total":
        print(report.total(store.load(), args[1]))
    else:
        sys.exit("usage: orders import <file> | orders total <year-month>")


if __name__ == "__main__":
    main(sys.argv[1:])
EOF
    file orders/money.py <<'EOF'
"""Amounts are whole cents everywhere in this project."""
from decimal import ROUND_HALF_UP, Decimal


def to_cents(text):
    """'12.50' is 1250."""
    return int((Decimal(text) * 100).quantize(Decimal(1), rounding=ROUND_HALF_UP))


def to_text(cents):
    return f"{cents // 100}.{cents % 100:02d}"
EOF
    file orders/importer.py <<'EOF'
"""Reads the CSV files the shops send us."""
import csv

from orders.money import to_cents


def read(path):
    with open(path, newline="", encoding="utf-8") as lines:
        return [parse(row) for row in csv.DictReader(lines)]


def parse(row):
    return {
        "id": row["id"],
        "date": row["date"],
        "cents": to_cents(row["amount"] or "0"),
    }
EOF
    file orders/store.py <<'EOF'
"""Keeps the imported orders in a file, one JSON object per line."""
import json
from pathlib import Path

FILE = Path("orders.jsonl")


def add(orders):
    with FILE.open("a", encoding="utf-8") as out:
        for order in orders:
            out.write(json.dumps(order) + "\n")


def load():
    if not FILE.exists():
        return []
    return [json.loads(line) for line in FILE.read_text(encoding="utf-8").splitlines()]
EOF
    file orders/report.py <<'EOF'
"""Totals."""
from orders.money import to_text


def total(orders, month):
    return to_text(sum(order["cents"] for order in orders if order["date"].startswith(month)))
EOF
    file samples/shop-7.csv <<'EOF'
id,date,amount
7001,2026-11-03,12.50
7002,2026-11-03,3.99
7003,2026-11-04
7004,2026-11-05,20.00
EOF
    file tests/__init__.py </dev/null
    file tests/test_money.py <<'EOF'
import unittest

from orders.money import to_cents, to_text


class MoneyTest(unittest.TestCase):
    def test_whole_cents(self):
        self.assertEqual(to_cents("12.50"), 1250)

    def test_half_a_cent(self):
        self.assertEqual(to_cents("10.005"), 1001)

    def test_as_text(self):
        self.assertEqual(to_text(1250), "12.50")
EOF
    file tests/test_importer.py <<'EOF'
import tempfile
import unittest
from pathlib import Path

from orders import importer


class ImporterTest(unittest.TestCase):
    def test_reads_every_row(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "orders.csv")
            path.write_text("id,date,amount\n1,2026-11-03,12.50\n2,2026-11-04,3.99\n", encoding="utf-8")
            self.assertEqual([order["cents"] for order in importer.read(path)], [1250, 399])
EOF
    file tests/test_report.py <<'EOF'
import unittest

from orders import report


class ReportTest(unittest.TestCase):
    def test_adds_up_one_month(self):
        orders = [
            {"date": "2026-10-31", "cents": 100},
            {"date": "2026-11-03", "cents": 1250},
            {"date": "2026-11-04", "cents": 399},
        ]
        self.assertEqual(report.total(orders, "2026-11"), "16.49")
EOF
}

# orders_state: the state files of the project above. The next action comes from stdin.
orders_state() {
    commit "Add up the orders of a month"
    file AGENTS.md <<'EOF'
# AGENTS.md

## Commands

- Test: `python3 -m unittest`
- Health check: `bash init.sh`

## Conventions

- Python 3.11 or newer, standard library only.
- Money is counted in whole cents. `orders/money.py` is the only place that converts.

## Definition of done

A feature is `pass` in `feature_list.json` only when there is evidence for each of its
`done_criteria`.
EOF
    file feature_list.json <<EOF
{
  "project": "orders",
  "description": "Reads the order files of our shops and adds up what they sold",
  "features": [
    {
      "id": "csv-import",
      "name": "CSV import",
      "description": "Import the files the shops send.",
      "status": "in-progress",
      "done_criteria": [
        "'python3 -m orders import <file>' stores every order in the file",
        "Amounts with more than two decimals are rounded half up, as on our invoices",
        "A row without an amount is refused, and the message gives its line number",
        "Finance has compared the total of one real export with their own (who and when go into the notes)"
      ],
      "evidence": null,
      "createdAt": "2026-12-14T09:00:00Z",
      "completedAt": null
    },
    {
      "id": "totals-by-shop",
      "name": "Totals by shop",
      "description": "Split the total of a month by shop.",
      "status": "planned",
      "done_criteria": ["'python3 -m orders total 2026-11 --by-shop' prints one line per shop"],
      "evidence": null,
      "createdAt": "2026-12-14T09:00:00Z",
      "completedAt": null
    },
    {
      "id": "month-total",
      "name": "Total of a month",
      "description": "Print what a month came to. Refunds have negative amounts and are subtracted.",
      "status": "pass",
      "done_criteria": ["'python3 -m orders total 2026-11' prints the total"],
      "evidence": {
        "timestamp": "2026-12-11T15:20:00Z",
        "commit": "$(git rev-parse --short HEAD)",
        "artifacts": [".harness-anchor/tests-20261211T1520.log"],
        "notes": "python3 -m unittest: 4 passed"
      },
      "createdAt": "2026-12-10T09:00:00Z",
      "completedAt": "2026-12-11T15:20:00Z"
    }
  ]
}
EOF
    { printf '# Session handoff\n\n**Last updated**: 2026-12-18 17:40\n**Active feature**: csv-import\n\n## Next action\n\n'
      cat
      printf '\n## Tests / build state\n\n- `python3 -m unittest`: 5 passed (2026-12-18 17:32)\n'; } | file session-handoff.md
    file progress.md <<'EOF'
# Progress log

## 2026-12-18 17:40 — Session 3

**Active feature**: csv-import

- Reads the CSV files and stores the orders.
- Rounds half cents up.

## 2026-12-11 15:20 — Session 2

**Active feature**: month-total

- `orders total` prints the total of a month. Marked as `pass`.
EOF
    file golden-rules.md <<'EOF'
# Golden rules

Rules this project has learned from its own mistakes. Each one names the mistake, so that
a later reader can tell whether it still applies:

    ### GR-<number> — <the rule in one line>
    - **Why / origin:** <what went wrong>
    - **Check:** <a command in backticks that prints violations, or "manual review">

No rules yet.
EOF
    file init.sh <<'EOF'
#!/usr/bin/env bash
# Checks that the project is ready to work on.
set -euo pipefail
command -v python3 >/dev/null
python3 -m unittest
EOF
    commit "Track the work"
}

# A C++ program that rounds up the readings of thermometers. It has no state files.
readings_project() {
    git init -q -b main
    file .gitignore <<'EOF'
build/
EOF
    file README.md <<'EOF'
# readings

Prints the average of the temperatures in a file, one reading per line.

    cmake -S . -B build && cmake --build build
    ./build/readings samples/monday.txt
EOF
    file CMakeLists.txt <<'EOF'
cmake_minimum_required(VERSION 3.20)
project(readings CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

add_executable(readings src/main.cpp src/series.cpp src/units.cpp)
EOF
    file .clang-format <<'EOF'
BasedOnStyle: LLVM
IndentWidth: 4
EOF
    file src/units.h <<'EOF'
#pragma once

double to_celsius(double fahrenheit);
EOF
    file src/units.cpp <<'EOF'
#include "units.h"

double to_celsius(double fahrenheit) { return (fahrenheit - 32.0) / 1.8; }
EOF
    file src/series.h <<'EOF'
#pragma once

#include <vector>

class Series {
  public:
    void add(double celsius);
    double average() const;

  private:
    std::vector<double> values_;
};
EOF
    file src/series.cpp <<'EOF'
#include "series.h"

void Series::add(double celsius) { values_.push_back(celsius); }

double Series::average() const {
    double sum = 0.0;
    for (double value : values_)
        sum += value;
    return values_.empty() ? 0.0 : sum / values_.size();
}
EOF
    file src/main.cpp <<'EOF'
#include <fstream>
#include <iostream>

#include "series.h"
#include "units.h"

int main(int argc, char **argv) {
    if (argc != 2) {
        std::cerr << "usage: readings <file>\n";
        return 2;
    }
    std::ifstream file(argv[1]);
    Series series;
    double fahrenheit;
    while (file >> fahrenheit)
        series.add(to_celsius(fahrenheit));
    std::cout << series.average() << "\n";
}
EOF
    seq 60 1 99 | file samples/monday.txt
}
