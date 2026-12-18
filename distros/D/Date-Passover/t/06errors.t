use strict;
use warnings;
use Test::More;

use Date::Passover;

for my $func ( \&passover, \&roshhashanah ) {
    my $name = $func == \&passover ? 'passover' : 'roshhashanah';

    eval { $func->() };
    like( $@, qr/$name: a year is required/, "$name() croaks with no year" );

    eval { $func->(undef) };
    like( $@, qr/a year is required/, "$name(undef) croaks" );

    eval { $func->('next year') };
    like( $@, qr/not an integer/, "$name('next year') croaks" );

    eval { $func->('') };
    like( $@, qr/not an integer/, "$name('') croaks" );

    eval { $func->(1996.5) };
    like( $@, qr/not an integer/, "$name(1996.5) croaks" );

    eval { $func->('1996abc') };
    like( $@, qr/not an integer/, "$name('1996abc') croaks" );

    eval { $func->(0) };
    like( $@, qr/out of range/, "$name(0) croaks" );

    eval { $func->(-5) };
    like( $@, qr/out of range/, "$name(-5) croaks" );

    eval { $func->(10000) };
    like( $@, qr/out of range/, "$name(10000) croaks" );

    eval { $func->(1) };
    is( $@, '', "$name(1) is the first legal year" );

    eval { $func->(9999) };
    is( $@, '', "$name(9999) is the last legal year" );

    eval { $func->( [] ) };
    like( $@, qr/not an integer/, "$name(arrayref) croaks" );
}

# Strings that look like integers work.
is_deeply( [ passover('1996') ], [ 4, 4 ], "passover('1996')" );
is_deeply( [ passover('+1996') ], [ 4, 4 ], "passover('+1996')" );

done_testing();
