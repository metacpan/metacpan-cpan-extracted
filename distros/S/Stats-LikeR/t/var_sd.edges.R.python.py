#!/usr/bin/env python3
"""Expected values for t/var_sd.edges.R.python.t.

Run from the distribution root:

    python3 t/var_sd.edges.R.python.py

and paste its output over the %EXACT table in the .t file. The test never
runs this script.

statistics.variance() and statistics.stdev() (Python 3.14.4, Lib/statistics.py)
convert every float to a Fraction and sum the squared deviations exactly, so
their answers are the exact sample variance rounded once to a double. The
NumPy column, var(ddof=1), is printed for the divergence the test records.
"""

import statistics

import numpy as np

E = 2.0 ** -52
CASES = {
    'one_two_ulps': [1.0, 1 + E, 1 + E],
    'two_three_ulps': [1.0, 1.0, 1 + E, 1 + E, 1 + E],
}

for name, x in CASES.items():
    print(f"\t{name} => {{ var => {statistics.variance(x)!r}, "
          f"sd => {statistics.stdev(x)!r} }},"
          f"  # NumPy {np.__version__}: var / 2**-104 = {float(np.var(x, ddof=1) / E**2)!r}")
