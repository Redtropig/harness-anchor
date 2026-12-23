#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
readings_project
commit "Average the readings"
file src/series.h <<'CPP'
#pragma once

#include <cstddef>
#include <vector>

class Series {
  public:
    Series() {}
    explicit Series(std::size_t limit) : limit_(limit) {}

    void add(double celsius);
    double average() const;
    bool full() const { return values_.size() >= limit_; }

  private:
    std::size_t limit_;
    std::vector<double> values_;
};
CPP
sed 's|^void Series::add.*|void Series::add(double celsius) {\
    if (!full())\
        values_.push_back(celsius);\
}|' src/series.cpp > new && mv new src/series.cpp
