#!/bin/sh
#
# File:        test.all.sh
# Description: Run tests against different databases for DBD::Informix
#
# Default database names: logged, unlogged, mode_ansi
#
# Copyright 1997-1998 Jonathan Leffler
# Copyright 2000      Informix Software Inc
# Copyright 2002      IBM
# Copyright 2015      Jonathan Leffler
# Copyright 2026      HCL Technologies Ltd.  All rights reserved.

dblist=${DBD_INFORMIX_DBLIST:-"logged unlogged mode_ansi"}

status=0
for dbase in $dblist
do
    echo
    echo "Testing database $dbase"
    if  DBD_INFORMIX_DATABASE=$dbase \
        PERL_DL_NONLAZY=1 ${PERL:-perl} \
        -I./blib/arch \
        -I./blib/lib \
        -e 'use Test::Harness qw(&runtests $verbose);
            $verbose='${TEST_VERBOSE:-0}'; runtests @ARGV;' ${*:-t/*.t}
    then : OK
    else status=1
    fi
done
exit $status
