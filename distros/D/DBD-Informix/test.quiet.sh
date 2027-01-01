#!/bin/sh
#
# File:        test.quiet.sh
# Description: Run specified test(s) quietly for DBD::Informix
#
# Copyright 1998 Jonathan Leffler
# Copyright 2000 Informix Software Inc
# Copyright 2002 IBM
# Copyright 2015 Jonathan Leffler
# Copyright 2026 HCL Technologies Ltd.  All rights reserved.

pad=""
testlist=
for file in $*
do
    testlist="$testlist$pad'$file'"
    pad=", "
done

PERL_DL_NONLAZY=1 \
${PERL:-perl} -I./blib/arch -I./blib/lib \
     -e "use Test::Harness qw(&runtests);
        runtests  $testlist;"
