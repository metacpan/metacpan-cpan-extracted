use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

sub on {
    my ( $y, $m, $d ) = @_;
    return Date::Discordian->new( year => $y, month => $m, day => $d );
}

my $plain = on( 2001, 1, 6 );    # Sweetmorn, Chaos 6, 3167
my $holy  = on( 2001, 1, 5 );    # Setting Orange (Mungday), Chaos 5
my $tibbs = on( 2000, 2, 29 );

# --- Each code ---
is( $plain->format('%A'), 'Sweetmorn', '%A' );
is( $plain->format('%a'), 'SM',        '%a' );
is( $plain->format('%B'), 'Chaos',     '%B' );
is( $plain->format('%b'), 'Chs',       '%b' );
is( $plain->format('%d'), '6',         '%d' );
is( $plain->format('%e'), '6th',       '%e' );
is( $plain->format('%Y'), '3167',      '%Y' );
is( $plain->format('%H'), '',          '%H on an ordinary day is empty' );
is( $holy->format('%H'),  'Mungday',  '%H on a holyday' );
is( $plain->format('a%nb%tc'), "a\nb\tc", '%n and %t' );
is( $plain->format('100%%'), '100%',   '%%' );
is( $plain->format('%.'), 'Or is it?', '%.' );
is( $plain->format('no codes'), 'no codes', 'plain text' );
is( $plain->format(''), '', 'empty format' );

# --- Abbreviations ---
is( join( ' ', map { on( 2001, 1, $_ )->format('%a') } 1 .. 5 ),
    'SM BT PD PP SO', 'weekday abbreviations' );
is( join( ' ', map { on( 2001, $_, 1 )->format('%b') } 1, 4, 7, 10, 12 ),
    'Chs Dsc Cfn Bcy Afm', 'season abbreviations' );

# --- Ordinals ---
is( join( ' ', map { on( 2001, 1, $_ )->format('%e') } 1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 31 ),
    '1st 2nd 3rd 4th 11th 12th 13th 21st 22nd 23rd 31st', 'ordinals' );
is( on( 2001, 3, 14 )->format('%e'), '73rd', '73rd' );
is( on( 2001, 1, 22 )->format('%e'), '22nd', '22nd' );

# --- %N: the rest is printed only on a holyday ---
is( $holy->format('Today%N is a holyday: %H'), 'Today is a holyday: Mungday', '%N on a holyday' );
is( $plain->format('Today%N is a holyday: %H'), 'Today', '%N on an ordinary day' );

# --- St. Tib's Day ---
is( $tibbs->format('%{%A, %e of %B%}, %Y'), "St. Tib's Day, 3166", '%{ %} on St. Tib\'s Day' );
is( $plain->format('%{%A, %e of %B%}, %Y'), 'Sweetmorn, 6th of Chaos, 3167', '%{ %} on another day' );
is( $tibbs->format('[%A][%B][%d][%H]'), '[][][][]', 'codes are empty on St. Tib\'s Day' );
is( $tibbs->format('%Y'), '3166', '%Y on St. Tib\'s Day' );
is( $tibbs->format('%{x%}%{y%}'), "St. Tib's DaySt. Tib's Day", 'two groups' );

# --- X-Day, July 5, 8661 ---
is( on( 8661, 7, 5 )->format('%X'), '0',  'X-Day itself' );
is( on( 8661, 7, 4 )->format('%X'), '1',  'the day before X-Day' );
is( on( 8661, 7, 6 )->format('%X'), '-1', 'the day after X-Day' );
is( $holy->format('%X'), '2432696', 'X-Day countdown from Jan 5, 2001' );

# --- Time of day does not matter ---
is( Date::Discordian->new( ical => '20010106T235959Z' )->format('%A %d'), 'Sweetmorn 6', 'late in the day' );

# --- Errors ---
for my $bad ( '%q', '%', 'abc%', '%z%A' ) {
    eval { $plain->format($bad) };
    like( $@, qr/Unknown format code|lone %/, "refused: '$bad'" );
}
eval { $plain->format(undef) };
like( $@, qr/format string/, 'undef format is refused' );

# --- Agreement with ddate(1), when it is installed ---
my ($ddate) = grep { -x $_ } map { "$_/ddate" } split /:/, $ENV{PATH} || '';

SKIP: {
    skip 'ddate is not installed', 8 unless $ddate;

    my $fmt = '%A|%a|%B|%b|%d|%e|%Y|%N%H';

    for my $year ( 2001, 2000, 1900, 2100 ) {
        my ( $mismatch, $checked ) = ( [], 0 );
        my $start = timegm( 0, 0, 0, 1, 0, $year );
        my $days  = ( timegm( 0, 0, 0, 1, 0, $year + 1 ) - $start ) / 86400;
        for my $i ( 0 .. $days - 1 ) {
            my ( undef, undef, undef, $d, $m, $y ) = gmtime( $start + $i * 86400 );
            my $mine = Date::Discordian->new( epoch => $start + $i * 86400 );
            open( my $fh, '-|', $ddate, "+$fmt", $d, $m + 1, $y + 1900 ) or die "ddate: $!";
            my $theirs = do { local $/; <$fh> };
            close $fh;
            $theirs =~ s/\n\z//;

            if ( $mine->format('%{%A%}') eq "St. Tib's Day" ) {

                # ddate prints St. Tib's Day, and its own idea of the other codes
                $theirs = ddate_tibbs( $ddate, $d, $m + 1, $y + 1900 );
                is( $theirs, "St. Tib's Day", "$year: ddate also sees St. Tib's Day" );
                next;
            }
            # ddate spells two names differently
            $theirs =~ s/Prickle-Prickle/Prickle Prickle/;
            $theirs =~ s/The Aftermath/Aftermath/;
            my $got = $mine->format($fmt);
            push @$mismatch, "$d/" . ( $m + 1 ) . ": mine '$got', ddate '$theirs'"
              if $got ne $theirs;
            $checked++;
        }
        is_deeply( $mismatch, [], "$year: $checked days agree with ddate(1)" );
    }
}

sub ddate_tibbs {
    my ( $ddate, $d, $m, $y ) = @_;
    open( my $fh, '-|', $ddate, '+%{%A%}', $d, $m, $y ) or die "ddate: $!";
    my $out = do { local $/; <$fh> };
    close $fh;
    $out =~ s/\n\z//;
    return $out;
}

done_testing();
