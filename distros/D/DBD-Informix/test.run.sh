#!/bin/sh
#
# vim: set ts=4 sw=4 et:
#
# Run specified test(s)
#
# Copyright 1998      Jonathan Leffler
# Copyright 2000      Informix Software Inc
# Copyright 2002      IBM
# Copyright 2004-2015 Jonathan Leffler
# Copyright 2026      HCL Technologies Ltd.  All rights reserved.

PERL_DL_NONLAZY=1
export PERL_DL_NONLAZY

exec ${PERL:-perl} \
    -I./blib/arch \
    -I./blib/lib \
    "$@"
