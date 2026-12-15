use strict;
use warnings;
use Test::More;
use lib 't/try/lib';

use Try;

my $err;

try {
    require Error1;
}
catch {
    $err = $_;
}
like(
    $err,
    qr/Can't call method "finallyy" without a package or object reference at |Can't locate object method "finallyy" via package "1"/,
);

try {
    require Error2;
}
catch {
    $err = $_;
}
like(
    $err,
    qr/Can't call method "catch" without a package or object reference at |Can't locate object method "catch" via package "1"/,
);

done_testing;
