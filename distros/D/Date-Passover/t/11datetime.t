use strict;
use warnings;
use Test::More;

use Date::Passover;

BEGIN {
    eval { require DateTime; 1 }
      or plan skip_all => 'DateTime is not installed';
}

# A DateTime works as the year argument.
my $dt = DateTime->new( year => 1996, month => 1, day => 1 );
is_deeply( [ passover($dt) ], [ 4, 4 ], 'passover( DateTime )' );
is( roshhashanah($dt)->ymd, '1996-09-14', 'roshhashanah( DateTime )' );

# And the result can become a DateTime.
my $p = passover(1996)->datetime;
isa_ok( $p, 'DateTime' );
is( $p->ymd, '1996-04-04', 'datetime gives the same day' );
is( $p->day_of_week, 4, 'Thursday' );

# utc_rd_values agrees with DateTime, so DateTime->from_object works.
my $from = DateTime->from_object( object => scalar passover(1996) );
is( $from->ymd, '1996-04-04', 'DateTime->from_object' );

# Every year from 1900 to 2100.
my $bad = 0;
for my $year ( 1900 .. 2100 ) {
    my $d = roshhashanah($year);
    my $t = $d->datetime;
    $bad++
      unless $t->ymd eq $d->ymd
      && $t->day_of_week % 7 == $d->dow
      && ( $t->utc_rd_values )[0] == $d->rd;
}
is( $bad, 0, 'object and DateTime agree, 1900-2100' );

done_testing();
