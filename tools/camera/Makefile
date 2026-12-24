# SPDX-License-Identifier: GPL-2.0-only
CXX ?= g++
CXXFLAGS ?= -O2 -std=c++17 -Wall -Wextra
PYTHON ?= python3
LENSES := imx890 s5k3p9 imx581 imx709

.PHONY: all test clean
all: raw

raw: raw.cpp
	$(CXX) $(CXXFLAGS) raw.cpp -o raw

test: raw
	@for lens in $(LENSES); do ./raw . $$lens test; done
	$(PYTHON) -B encode-rgb.py --self-test

clean:
	rm -f raw
