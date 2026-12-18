use strict;
use warnings;
use Test::More;
use File::Spec;

# The examples in the SYNOPSIS sections, with the results the POD gives.

{
    use Date::DayOfWeek;
    my $dow = dayofweek( 25, 10, 1971 );
    is( $dow, 1, 'Date::DayOfWeek SYNOPSIS: dayofweek(25, 10, 1971) is 1, a Monday' );
}

{
    package Syn::Two;
    use Date::DayOfWeek qw( dayofweek dayname valid_date days_in_month is_leap );
    use Test::More;
    is( dayname( 25, 10, 1971 ), 'Monday',    'SYNOPSIS: dayname with a date' );
    is( dayname(3),              'Wednesday', 'SYNOPSIS: dayname(3)' );
    ok( !valid_date( 30, 2, 2001 ), 'SYNOPSIS: 30 February 2001 is not valid' );
    is( valid_date( 29, 2, 2000 ), 1, 'valid_date: 1' );
    is( valid_date( 29, 2, 1900 ), 0, 'valid_date: 0' );
    is( days_in_month( 2, 2100 ), 28, 'days_in_month: 28' );
    is( is_leap(2000), 1, 'is_leap(2000)' );
    is( is_leap(1900), 0, 'is_leap(1900)' );
    is( dayofweek( 4, 7, 1776 ), 4, 'POD: 4 July 1776 was a Thursday' );
}

{
    package Syn::Three;
    use Date::Doomsday;
    use Test::More;
    is( doomsday(1945), 3, 'Date::Doomsday SYNOPSIS: doomsday(1945) is 3, a Wednesday' );
    my $now = ( localtime(time) )[5] + 1900;
    is( doomsday(), doomsday($now), 'doomsday() is the current year' );
    is( doomsday(2001), 3, 'POD: doomsday in 2001 is Wednesday' );
}

{
    package Syn::Four;
    use Date::DayOfWeek::Birthday;
    use Date::DayOfWeek::Nails;
    use Date::DayOfWeek::Sneeze;
    use Test::More;
    is( birthday( 25, 10, 1971 ), "Monday's child is fair of face.", 'Birthday SYNOPSIS' );
    is( nails( 25, 10, 1971 ), 'Cut your nails on a Monday, cut them for news.', 'Nails SYNOPSIS' );
    is( sneeze( 25, 10, 1971 ), 'If you sneeze on a Monday, you sneeze for danger.', 'Sneeze SYNOPSIS' );
}

# The script's SYNOPSIS
SKIP: {
    skip 'bin/dayofweek not found', 3 unless -f 'bin/dayofweek';
    my %cases = (
        '25 10 1971'          => "Monday\n",
        '1971-10-25'          => "Monday\n",
        '--number 25 10 1971' => "1\n",
        '--doomsday 1971'     => "Sunday\n",
    );
    for my $args ( sort keys %cases ) {
        my $out = `"$^X" -Ilib bin/dayofweek $args`;
        is( $out, $cases{$args}, "bin/dayofweek $args" );
    }
}

# Every POD file passes podchecker, when Pod::Checker is there
SKIP: {
    eval { require Pod::Checker; 1 } or skip 'Pod::Checker is not installed', 6;
    for my $file ( 'lib/Date/Doomsday.pm', 'lib/Date/DayOfWeek.pm',
        'lib/Date/DayOfWeek/Birthday.pm', 'lib/Date/DayOfWeek/Nails.pm',
        'lib/Date/DayOfWeek/Sneeze.pm', 'bin/dayofweek' ) {
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( $file, $null );
        is( $checker->num_errors, 0, "podchecker: $file has no errors" );
    }
}

done_testing();
