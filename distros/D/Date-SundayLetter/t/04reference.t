use strict;
use warnings;
use Test::More;

use Date::SundayLetter;

# The Sunday letter of a year, worked out a second, independent way: label
# 1 January 'A', 2 January 'B', and so on through 'G', repeating, but skip
# 29 February. The letter that falls on Sundays is the Sunday letter. In a
# leap year, the Sundays of January and February get one letter and the
# Sundays from March on get the letter before it, so there are two.
#
# Weekdays come from a day count: 1 January, 1 AD (proleptic Gregorian)
# was a Monday.

sub days_before_year {
    my $y = shift() - 1;
    return 365 * $y + floor_div( $y, 4 ) - floor_div( $y, 100 ) + floor_div( $y, 400 );
}

sub floor_div {
    my ( $a, $b ) = @_;
    my $q = int( $a / $b );
    $q-- if $q * $b > $a;
    return $q;
}

sub is_leap { my $y = shift; ( $y % 4 == 0 && $y % 100 != 0 ) || $y % 400 == 0 }

sub reference_letter {
    my $year = shift;
    my $jan1 = days_before_year($year) + 1;        # Rata Die of 1 January
    my $weekday = $jan1 % 7;                       # 0 Sunday .. 6 Saturday
    my $first_sunday = ( 7 - $weekday ) % 7;       # days after 1 January
    my @abc = qw( A B C D E F G );
    my $letter = $abc[$first_sunday];
    return $letter unless is_leap($year);
    # From March on, every date's label moves back one (29 February is
    # skipped), so the Sundays carry the letter before.
    my $after = $abc[ ( $first_sunday - 1 ) % 7 ];
    return $letter . $after;
}

# The reference itself, against the table in the module's own POD and
# printed values (Oxford Companion to the Year): 2000 BA, 2001 G, 2024 GF.
is( reference_letter(2000), 'BA', 'reference: 2000' );
is( reference_letter(2001), 'G',  'reference: 2001' );
is( reference_letter(2024), 'GF', 'reference: 2024' );
is( reference_letter(2023), 'A',  'reference: 2023 (1 January was a Sunday)' );

sub disagreements {
    my @wrong;
    for my $year (@_) {
        my $got  = eval { letter($year) };
        my $want = reference_letter($year);
        push @wrong, "$year: got " . ( defined $got ? $got : "error $@" ) . ", want $want"
            if !defined $got || $got ne $want;
        last if @wrong > 10;
    }
    return \@wrong;
}

# Every year from 1 to 9999 (the Gregorian rules, used for every year).
is_deeply( disagreements( 1 .. 9999 ), [], 'letter() agrees with the reference for every year from 1 to 9999' );

# Year 0 and earlier (astronomical numbering: year 0 is 1 BC).
{
    is_deeply( disagreements( -800 .. 0 ), [], 'letter() agrees with the reference for years -800 to 0' );
}

# sundayletter() is the name the SYNOPSIS gives; it must give the same answers.
{
    my $ok = eval { sundayletter(1996) eq letter(1996) };
    ok( $ok, 'sundayletter(1996) works and equals letter(1996)' );
    my $same = 1;
    for my $year ( 1583 .. 2600 ) {
        my $s = eval { sundayletter($year) };
        $same = 0, last unless defined $s && $s eq letter($year);
    }
    ok( $same, 'sundayletter() and letter() agree for 1583-2600' );
}

# Against DateTime::Event::Easter's western_sunday_letter, when installed.
SKIP: {
    skip 'DateTime::Event::Easter is not installed', 1
      unless eval { require DateTime::Event::Easter; 1 };
    my @diff;
    for my $year ( 1583 .. 4000 ) {
        my $theirs = DateTime::Event::Easter::western_sunday_letter($year);
        push @diff, "$year: ours " . letter($year) . ", theirs $theirs" if letter($year) ne $theirs;
        last if @diff > 5;
    }
    is_deeply( \@diff, [], 'agrees with DateTime::Event::Easter for 1583-4000' );
}

done_testing();
