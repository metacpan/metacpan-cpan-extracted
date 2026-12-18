use strict;
use warnings;
use Test::More;

use Date::DayOfWeek qw( dayofweek valid_date );
use Date::DayOfWeek::Birthday;
use Date::DayOfWeek::Nails;
use Date::DayOfWeek::Sneeze;

# 1 to 7 January 2001 were Monday to Sunday.
my @dates = map { [ $_, 1, 2001 ] } 1 .. 7;

my %rhyme = (
    birthday => [
        "The child that is born on the Sabbath day\nis great, and good, and fair, and gay.",
        "Monday's child is fair of face.",
        "Tuesday's child is full of grace.",
        "Wednesday's child is full of woe.",
        "Thursday's child has far to go.",
        "Friday's child is loving and giving.",
        "Saturday's child works hard for his living.",
    ],
    nails => [
        "Cut your nails on a Sunday, you cut them for evil,\nFor all the next week you'll be ruled by the devil.",
        "Cut your nails on a Monday, cut them for news.",
        "Cut your nails on a Tuesday, a new pair of shoes.",
        "Cut your nails on a Wednesday, cut them for health.",
        "Cut your nails on a Thursday, cut them for wealth.",
        "Cut your nails on a Friday, cut them for woe.",
        "Cut your nails on a Saturday, a journey to go.",
    ],
    sneeze => [
        "Sneeze on a Sunday, your safety seek:\nThe devil will have you the whole of the week.",
        "If you sneeze on a Monday, you sneeze for danger.",
        "Sneeze on a Tuesday, kiss a stranger.",
        "Sneeze on a Wednesday, sneeze for a letter.",
        "Sneeze on a Thursday something better.",
        "Sneeze on a Friday, sneeze for sorrow.",
        "Sneeze on a Saturday, see your sweetheart tomorrow.",
    ],
);

my %code = (
    birthday => \&birthday,
    nails    => \&nails,
    sneeze   => \&sneeze,
);

# Monday 1 January 2001 is dayofweek 1; Sunday 7 January is 0.
for my $name ( sort keys %rhyme ) {
    for my $i ( 0 .. 6 ) {
        my ( $d, $m, $y ) = @{ $dates[ ( $i + 6 ) % 7 ] };    # Sunday is 7 Jan
        is( dayofweek( $d, $m, $y ), $i, "2001-01-$d is weekday $i" );
        is( $code{$name}->( $d, $m, $y ), $rhyme{$name}[$i],
            "$name: weekday $i, word for word" );
    }
}

# Every day of a leap year gets the rhyme for its weekday.
my $wrong = 0;
for my $m ( 1 .. 12 ) {
    for my $d ( 1 .. Date::DayOfWeek::days_in_month( $m, 2000 ) ) {
        my $w = dayofweek( $d, $m, 2000 );
        for my $name ( keys %rhyme ) {
            $wrong++ if $code{$name}->( $d, $m, 2000 ) ne $rhyme{$name}[$w];
        }
    }
}
is( $wrong, 0, 'every day of 2000 gets the rhyme for its weekday' );

# No arguments is today
my ( $d, $m, $y ) = ( localtime(time) )[ 3, 4, 5 ];
my $w = dayofweek( $d, $m + 1, $y + 1900 );
for my $name ( sort keys %rhyme ) {
    is( $code{$name}->(), $rhyme{$name}[$w], "$name() with no arguments is today" );
}

# Dates the author's tests used, before the calendar was settled
is( birthday( 4, 7, 1776 ), $rhyme{birthday}[4], 'the Declaration of Independence: Thursday' );
is( nails( 1, 3, 1900 ), $rhyme{nails}[4], '1 March 1900 was a Thursday' );
is( sneeze( 29, 2, 2000 ), $rhyme{sneeze}[2], '29 February 2000 was a Tuesday' );

# The wording has to match the documentation
for my $module (qw( Birthday Nails Sneeze )) {
    my $file = "lib/Date/DayOfWeek/$module.pm";
    open my $fh, '<', $file or die "$file: $!";
    my $pod = do { local $/; <$fh> };
    my $name = lc $module eq 'birthday' ? 'birthday' : lc $module eq 'nails' ? 'nails' : 'sneeze';
    for my $line ( map { split /\n/ } @{ $rhyme{$name} } ) {
        ( my $text = $line ) =~ s/^\s+//;
        ok( index( $pod, $text ) >= 0, "$module POD has: $text" );
    }
}

done_testing();
