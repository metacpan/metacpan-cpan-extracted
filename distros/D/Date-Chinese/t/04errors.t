use strict;
use warnings;
use Test::More;

use Date::Chinese;

# Bad input croaks with a clear message that names the caller's line,
# instead of a warning and a made-up year.

{

    for my $bad ( undef, '', 'x', '19x9', '2024.5', 2024.5, '1e3', ' 2024', [], {} ) {
        my $show = !defined $bad ? 'undef' : ref $bad ? 'a reference' : "'$bad'";
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        eval { yearofthe($bad) };
        like( $@, qr/^Year must be an integer, not \Q$show\E at \Q$0\E line \d+/, "yearofthe($show) croaks" );
        is( scalar @warnings, 0, "yearofthe($show) does not warn" );
    }
    eval { yearofthe() };
    like( $@, qr/^yearofthe\(\) takes one year at /, 'no argument croaks' );
    eval { yearofthe( 2000, 2001 ) };
    like( $@, qr/^yearofthe\(\) takes one year at /, 'two arguments croak' );
}

ok( main->can('yearofthe'), 'yearofthe is exported by default' );

done_testing();
