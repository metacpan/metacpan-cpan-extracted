#!/usr/bin/env perl
use strict; use warnings;

my $SRC="../jima_shared";

# Update shared test modules from $SRC/t/ into ./t but do not over-write
# a newer local version.  Exits non-zero if a newer local version exists.

unless (0==system("echo 'b7f3fee5d3ca29aac22c7d0612fb62e1  ${SRC}/SIGNATURE'|md5sum -c --status 2>/dev/null")) {
    die "$0: SRC=$SRC **is an imposter** (SIGNATURE check failed)";
}

my $r = qx{set -x; rsync -n -va --update --info=skip2 ../jima_shared/t/ t/};
#warn "### r=$r\n";

if ($r =~ /^(.*) is newer/m) {
    die "./t/$1 is NEWER than the version in ${SRC}/t\n",
        "(need to run diff_t_common.pl --update??)\ndied";
}
exit 0;
