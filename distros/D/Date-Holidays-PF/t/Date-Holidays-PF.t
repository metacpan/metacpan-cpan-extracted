use strict;
use Test::More tests => 23;

BEGIN {
	use_ok('Date::Holidays::PF')
};

ok(!is_pf_holiday(2004, 1, 2));
ok(!is_pf_holiday(2004, 7, 11));
ok(!is_pf_holiday(2004, 12, 24));

ok(is_pf_holiday(2004, 4, 12));
like(is_pf_holiday(2004, 5, 31), qr/pentec/i);
like(is_pf_holiday(2004, 5, 20), qr/ascension/i);

my $year = (localtime)[5];
like(is_pf_holiday($year, 1, 1), qr/an/i);
like(is_pf_holiday($year, 3, 5), qr/vangile/i);
like(is_pf_holiday($year, 5, 1), qr/travail/i);
like(is_pf_holiday($year, 5, 8), qr/armistice/i);
like(is_pf_holiday($year, 7, 14), qr/nationale/i);
like(is_pf_holiday($year, 8, 15), qr/assomption/i);
like(is_pf_holiday($year, 11, 1), qr/toussaint/i);
like(is_pf_holiday($year, 11, 11), qr/armistice/i);
like(is_pf_holiday($year, 11, 20), qr/abondance/i);
like(is_pf_holiday($year, 12, 25), qr/no/i);

my ($month, $day) = Date::Holidays::PF::get_easter(2004);
is($month, 4);
is($day, 11);

($month, $day) = Date::Holidays::PF::get_ascension(2004);
is($month, 5);
is($day, 20);

($month, $day) = Date::Holidays::PF::get_pentecost(2004);
is($month, 5);
is($day, 31);
