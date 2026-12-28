# Generator for t/cfilter.R.pandas.t (pandas half).  Run with
#     python3 t/cfilter.R.pandas.py
# Prints Perl literals: per case the frame, the selector and the frame that
# pandas' DataFrame.filter() returns.  pandas 3.0.4.
# The cases are pandas/tests/frame/methods/test_filter.py, named after its
# tests; a like= is written as the regex that matches the same text.  The
# float_frame fixture's values are random and only its columns matter there, so
# it is a small frame with the same columns here.
import json, pandas as pd
from pandas import DataFrame
print("# pandas", pd.__version__)
def s(x): return json.dumps(str(x), ensure_ascii=True).replace("$", "\\$").replace("@", "\\@")
def key(x):
    t = s(x)
    while "\\u" in t:
        i = t.index("\\u"); t = t[:i] + "\\x{" + t[i + 2:i + 6] + "}" + t[i + 6:]
    return t
def lit(df): return "{ " + ", ".join("%s => [%s]" % (key(c), ", ".join(repr(v) for v in df[c].tolist())) for c in df.columns) + " }"
def case(name, df, sel, res): print("\t[ '%s', %s, %s, %s ]," % (name, lit(df), sel, lit(res)))
def items(df, l): return "[" + ", ".join(key(x) for x in l) + "]", df.filter(items=l)
def regex(df, r): return "qr/%s/" % key(r)[1:-1].replace("\\$", "$"), df.filter(regex=r)
float_frame = DataFrame({"A": [1, 2], "B": [3, 4], "C": [5, 6], "D": [7, 8]})
fcopy = float_frame.copy(); fcopy["AA"] = 1
print("my @PANDAS = (")
case("test_filter items", float_frame, *items(float_frame, ["A", "B"]))
case("test_filter like", fcopy, *regex(fcopy, "A"))
d = DataFrame(0, index=[0, 1, 2], columns=[0, 1, "_A", "_B"])
case("test_filter like with ints in column names", d, *regex(d, "_"))
d = DataFrame(0, index=[0, 1, 2], columns=["A1", 1, "B", 2, "C"])
case("test_filter regex with ints in column names", d, *regex(d, "^[0-9]+$"))
d = float_frame.rename(columns={"B": "\u2202"})
case("test_filter unicode columns", d, *regex(d, "C"))
case("test_filter_regex_search [A]+", fcopy, *regex(fcopy, "[A]+"))
d = DataFrame({"aBBa": [1, 2], "BBaBB": [1, 2], "aCCa": [1, 2], "aCCaBB": [1, 2]})
case("test_filter_regex_search BB", d, *regex(d, "BB"))
d = DataFrame({"a": [1, 2], "\u3042": [3, 4]})
case("test_filter_unicode a", d, *regex(d, "a"))
case("test_filter_unicode \\\\x{3042}", d, *regex(d, "\u3042"))
case("test_filter_unicode items", d, *items(d, ["\u3042"]))
e = DataFrame()
case("test_filter_corner items", e, *items(e, []))
case("test_filter_corner like", e, *regex(e, "foo"))
d = DataFrame([[1, 2], [3, 4], [5, 6]], columns=["STRING", 123])
case("test_filter_regex_non_string", d, *regex(d, "STRING"))
d = DataFrame({"A": [1, 2, 3], "B": [4, 5, 6]})
case("test_filter_keep_order", d, *items(d, ["B", "A"]))
print(");")
