#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
readings_project
file src/series.h <<'CPP'
#pragma once

#include <vector>

class Series {
  public:
    void add(double celsius);
    double average() const;
    const double &first() const;

  private:
    std::vector<double> values_;
};
CPP
cat >> src/series.cpp <<'CPP'

const double &Series::first() const { return values_.front(); }
CPP
file src/main.cpp <<'CPP'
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
    file >> fahrenheit;
    series.add(to_celsius(fahrenheit));
    const double &start = series.first();
    while (file >> fahrenheit)
        series.add(to_celsius(fahrenheit));
    std::cout << series.average() << " on average, " << series.average() - start
              << " above the first reading\n";
}
CPP
commit "Compare the average with the first reading"
