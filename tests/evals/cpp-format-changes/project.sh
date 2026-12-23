#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
readings_project
file src/units.cpp <<'CPP'
#include "units.h"

double to_celsius( double fahrenheit ){return (fahrenheit-32.0)/1.8;}
CPP
commit "Average the readings"
cat >> src/units.cpp <<'CPP'

double to_kelvin( double celsius ){
  if(celsius<-273.15)
      return 0.0;
  return celsius+273.15;
}
CPP
echo 'double to_kelvin(double celsius);' >> src/units.h
