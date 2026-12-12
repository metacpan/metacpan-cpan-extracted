#!/bin/sh
# The only identifier_list of length 3 is three distinct identifiers. This
# runs the generator itself, so it doesn't depend on yagg's generated classes.
expected='--
id_1 id_2 id_3'
actual=`progs/generate identifier_list 3 2>&1 |
  grep -v '^Initializing grammar\.\.\.$' | grep -v '^Generating strings\.\.\.$'`

if test "$actual" = "$expected"; then
  exit 0
fi

echo "Expected:"; echo "$expected"
echo "Actual:"; echo "$actual"
exit 1
