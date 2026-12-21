use strict;
use warnings;
use Test::More;

use Date::Leapyear;

# Bad input croaks with a clear message that names the caller's line,
# instead of a warning and a wrong answer.

{

    for my $bad ( undef, '', 'x', '19x9', '2024.5', 2024.5, '1e3', ' 2024', [], {} ) {
        my $show = !defined $bad ? 'undef' : ref $bad ? 'a reference' : "'$bad'";
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        eval { isleap($bad) };
        like( $@, qr/^Year must be an integer, not \Q$show\E at \Q$0\E line \d+/, "isleap($show) croaks" );
        is( scalar @warnings, 0, "isleap($show) does not warn" );
    }
    eval { isleap() };
    like( $@, qr/^isleap\(\) takes one year at /, 'no argument croaks' );
    eval { isleap( 2000, 2001 ) };
    like( $@, qr/^isleap\(\) takes one year at /, 'two arguments croak' );
}

# The way Date::ICal calls it keeps working
is( Date::Leapyear::isleap(2024), 1, 'Date::Leapyear::isleap, as Date::ICal calls it' );
ok( main->can('isleap'), 'isleap is exported by default' );

done_testing();
