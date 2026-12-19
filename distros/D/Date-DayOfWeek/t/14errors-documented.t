use strict;
use warnings;
use Test::More;

use Date::DayOfWeek::Birthday;
use Date::DayOfWeek::Nails;
use Date::DayOfWeek::Sneeze;

# Every error in the ERRORS section of birthday(), nails() and sneeze(),
# and the same messages in the POD.

{
    package Fake::Date;
    sub new { my ( $c, @a ) = @_; bless [@a], $c }
    sub day   { $_[0][0] }
    sub month { $_[0][1] }
    sub year  { $_[0][2] }
}

my %code = (
    birthday => [ \&birthday, 'Birthday' ],
    nails    => [ \&nails,    'Nails' ],
    sneeze   => [ \&sneeze,   'Sneeze' ],
);

for my $name ( sort keys %code ) {
    my ( $sub, $module ) = @{ $code{$name} };

    # Wrong number of arguments
    for my $args ( [1], [ 1, 2 ], [ 1, 2, 3, 4 ], [undef], [ 'x', 'y' ] ) {
        eval { $sub->(@$args) };
        like( $@, qr/^\Q$name\E\(\) takes a day, month and year, or no arguments for today at /,
            "$name: " . scalar(@$args) . ' argument(s) croak' );
    }

    # Not a real date
    my @bad = (
        [ 30, 2, 2001 ],  [ 29, 2, 1900 ],  [ 31, 4, 2001 ],  [ 32, 1, 2001 ],
        [ 0, 1, 2001 ],   [ -1, 1, 2001 ],  [ 1, 0, 2001 ],   [ 1, 13, 2001 ],
        [ 1.5, 1, 2001 ], [ 1, 1.5, 2001 ], [ 1, 1, 2001.5 ], [ 'x', 1, 2001 ],
        [ 1, 'Jan', 2001 ], [ 1, 1, 'x' ], [ '', 1, 2001 ],   [ 1, '', 2001 ],
        [ 1, 1, '' ],     [ undef, 1, 2001 ], [ 1, undef, 2001 ], [ 1, 1, undef ],
        [ 1, 1, '1e3' ],
    );
    for my $args (@bad) {
        my $text = join ', ', map { defined $_ ? "'$_'" : 'undef' } @$args;
        eval { $sub->(@$args) };
        like( $@, qr/^Not a valid date \(day, month, year\): \Q$text\E at /,
            "$name: ($text) is not a valid date" );
    }

    # An object that is not a real date
    eval { $sub->( Fake::Date->new( 30, 2, 2001 ) ) };
    like( $@, qr/^Not a valid date \(day, month, year\): '30', '2', '2001' at /,
        "$name: an object holding 30 February" );

    # Not an object with day, month and year methods
    eval { $sub->( bless {}, 'No::Methods' ) };
    like( $@, qr/^Cannot get a date from No::Methods: it needs local_rd_values, utc_rd_values, or day, month and year methods at /,
        "$name: an object without date methods" );
    eval { $sub->( [] ) };
    like( $@, qr/^Cannot get a date from ARRAY: /, "$name: an array reference" );
    eval { $sub->( \'x' ) };
    like( $@, qr/^Cannot get a date from SCALAR: /, "$name: a scalar reference" );
    eval { $sub->( sub { 1 } ) };
    like( $@, qr/^Cannot get a date from CODE: /, "$name: a code reference" );
    {
        package Only::Day;
        sub new { bless {}, shift }
        sub day { 1 }
    }
    eval { $sub->( Only::Day->new ) };
    like( $@, qr/Cannot get a date from Only::Day/, "$name: an object with only a day method" );

    # Dates that are fine
    for my $args ( [ 29, 2, 2000 ], [ 1, 1, 0 ], [ 31, 12, -1 ], [ 29, 2, 0 ],
        [ 31, 12, 9999 ], [ '01', '01', '2001' ], [ '+1', '+1', '+2001' ],
        [ Fake::Date->new( 25, 10, 1971 ) ] ) {
        my $got = eval { $sub->(@$args) };
        is( $@, '', "$name: no error for a valid date" );
        ok( defined $got && length $got, "$name: and it has an answer" );
    }

    # The POD names each of these errors
    open my $fh, '<', "lib/Date/DayOfWeek/$module.pm" or die $!;
    my $pod = do { local $/; <$fh> };
    like( $pod, qr/^=head1 ERRORS$/m, "$module POD has an ERRORS section" );
    like( $pod, qr/^=item \Q$name\E\(\) takes a day, month and year, or no arguments for today$/m,
        "$module POD lists the argument count error" );
    like( $pod, qr/^=item Not a valid date \(day, month, year\): \.\.\.$/m,
        "$module POD lists the invalid date error" );
    like( $pod, qr/^=item Cannot get a date from \.\.\.$/m,
        "$module POD lists the object error" );
}

done_testing();
