#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
readings_project
file src/units.cpp <<'CPP'
#include "units.h"

double to_celsius(float fahrenheit) { return (fahrenheit - 32.0) / 1.8; }
CPP
sed 's| src/units.cpp||' CMakeLists.txt > new && mv new CMakeLists.txt
commit "Average the readings"
