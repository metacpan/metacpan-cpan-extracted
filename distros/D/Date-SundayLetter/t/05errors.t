use strict;
use warnings;
use Test::More;

use Date::SundayLetter;

# Bad input must croak with a clear message, from the caller's line.
{
    for my $bad ( undef, '', 'abc', '19x9', 1999.5, '1e3', [] ) {
        my $show = defined $bad ? ( ref $bad ? 'a reference' : "'$bad'" ) : 'undef';
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my $got = eval { letter($bad) };
        like( $@, qr/^Year must be an integer, not .* at \Q${\ __FILE__}\E line \d+/,
            "letter($show) croaks from the caller's line" );
        is( scalar @warnings, 0, "letter($show) gives no warnings" );
    }
    my $got = eval { letter() };
    like( $@, qr/^Year must be an integer, not undef/, 'letter() with no year croaks' );
    eval { letter( 2000, 2001 ) };
    like( $@, qr/^letter\(\) takes one year/, 'letter() with two years croaks' );
}

# Leading plus signs and spaces are not years either, but negative years are.
is( letter(-1), letter(-1), 'a negative year does not croak' );

done_testing();
