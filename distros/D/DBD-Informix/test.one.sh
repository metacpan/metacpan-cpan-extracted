#!/bin/sh
#
# File:        test.one.sh
# Description: Run specified test(s) for DBD::Informix
#
# Copyright 1997-1999 Jonathan Leffler
# Copyright 2000      Informix Software Inc
# Copyright 2002      IBM
# Copyright 2015      Jonathan Leffler
# Copyright 2026      HCL Technologies Ltd.  All rights reserved.

PERL_DL_NONLAZY=1
export PERL_DL_NONLAZY

for test in "$@"
do
    rm -f core
    ${PERL:-perl} \
        -I./blib/arch \
        -I./blib/lib \
        "$test"
    if [ -f core ]
    then
        save=core.`basename $test .t`
        mv core $save
        x=`echo "### TEST FAILED -- CORE DUMP SAVED AS $save ###" | sed 's/./#/g'`
        echo
        echo $x
        echo "### TEST FAILED -- CORE DUMP SAVED AS $save ###"
        echo $x
    fi
done
