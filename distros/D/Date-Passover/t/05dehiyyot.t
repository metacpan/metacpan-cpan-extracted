use strict;
use warnings;
use Test::More;

use Date::Passover;

# The postponement rules (dehiyyot) of the Hebrew calendar:
#   lo ADU rosh   Rosh Hashanah is never on Sunday, Wednesday or Friday.
#   BeTUTeKaPoT   a year is never 356 days long.
#   GaTaRaD       a year is never 382 days long.
# A Hebrew year has 353, 354, 355, 383, 384 or 385 days. Rosh Hashanah in
# Gregorian year Y starts one Hebrew year and ends the one before it, so the
# gap between consecutive Rosh Hashanahs is a year length.

my %weekday;
my %lengths_seen;
my $prev = roshhashanah(1)->rd;
$weekday{ $prev % 7 }++;
for my $year ( 2 .. 9999 ) {
    my $rd = roshhashanah($year)->rd;
    $weekday{ $rd % 7 }++;
    $lengths_seen{ $rd - $prev }++;
    $prev = $rd;
}

# Gregorian years are not Hebrew years: consecutive Rosh Hashanahs are
# about a year apart, but only the exact Hebrew year lengths appear below.
my %hebrew_year = map { $_ => 1 } ( 353, 354, 355, 383, 384, 385 );
my @odd = grep { !$hebrew_year{$_} } keys %lengths_seen;
is( scalar(@odd), 0, 'Rosh Hashanah to Rosh Hashanah is always a legal year length' )
  or diag("illegal lengths: @odd");

is( $weekday{0} || 0, 0, 'Rosh Hashanah is never on Sunday' );
is( $weekday{3} || 0, 0, 'Rosh Hashanah is never on Wednesday' );
is( $weekday{5} || 0, 0, 'Rosh Hashanah is never on Friday' );
ok( $weekday{1} && $weekday{2} && $weekday{4} && $weekday{6},
    'Rosh Hashanah falls on Monday, Tuesday, Thursday and Saturday' );

ok( !exists $lengths_seen{356}, 'no 356 day year (BeTUTeKaPoT)' );
ok( !exists $lengths_seen{382}, 'no 382 day year (GaTaRaD)' );
ok( exists $lengths_seen{$_}, "a $_ day year occurs" )
  for ( 353, 354, 355, 383, 384, 385 );

# Specific years.
# 2013: Rosh Hashanah is Thursday 5 September.
my @d2013 = roshhashanah(2013);
is( "@d2013", '9 5', '2013 Rosh Hashanah, Thursday 5 September' );
is( roshhashanah(2013)->dow, 4, '... which is a Thursday' );

# 2004: Rosh Hashanah is Thursday 16 September.
is( roshhashanah(2004)->ymd, '2004-09-16', '2004' );
is( roshhashanah(2004)->dow, 4,            '... a Thursday' );

done_testing();
