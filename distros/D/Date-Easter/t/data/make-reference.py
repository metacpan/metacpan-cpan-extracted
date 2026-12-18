#!/usr/bin/env -S uv run --script
# /// script
# dependencies = ["python-dateutil"]
# ///
"""Write easter-reference.txt, the independent check data for the tests.

Each line is: year  western_month western_day  orthodox_month orthodox_day
julian_month julian_day.

Western and Julian dates come from python-dateutil. Orthodox dates convert
the Julian date to the Gregorian calendar with the Julian Day formula from
Meeus, and Python's own date.fromordinal, so no code from Date::Easter is
involved.  Run:  uv run t/data/make-reference.py > t/data/easter-reference.txt
"""
from datetime import date
from dateutil.easter import easter, EASTER_JULIAN, EASTER_WESTERN


def julian_jdn(y, m, d):
    return 367 * y - (7 * (y + 5001 + int((m - 9) / 7))) // 4 + (275 * m) // 9 + d + 1729777


for year in range(1, 9000):
    w = easter(year, EASTER_WESTERN)
    j = easter(year, EASTER_JULIAN)
    o = date.fromordinal(julian_jdn(year, j.month, j.day) - 1721425)
    print(year, w.month, w.day, o.month, o.day, j.month, j.day)
