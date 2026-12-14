use strict;
use warnings;
use Test::More tests => 18;
use Time::Local qw(timegm timelocal);
use Date::Parse ();
use Date::Language;

# GH#155: Date::Parse::_strptime_to_epoch() is the epoch conversion shared by
# Date::Parse::str2time and Date::Language::str2time. Exercise it directly
# with strptime-shaped lists: ($ss,$mm,$hh,$day,$month,$year,$zone,$century).

my $conv = \&Date::Parse::_strptime_to_epoch;
my $now  = 1276603200;  # 2010-06-15 12:00:00 UTC

# Empty strptime result
is($conv->($now), undef, 'empty list returns undef');

# Zone (timegm) path
is($conv->($now, 0, 0, 12, 15, 5, 110, 0, 20), 1276603200,
   'zone path: 4-digit year (century set)');
is($conv->($now, 0, 0, 12, 15, 5, 110, 7200, 20), 1276603200 - 7200,
   'zone path: offset is subtracted');
is($conv->($now, 0, 0, 12, 15, 5, 10, 0), 1276603200,
   'two-digit year 10 maps to 2010');
is($conv->($now, 0, 0, 0, 1, 0, 70, 0), 0,
   'two-digit year 70 maps to 1970');
is($conv->($now, 59, 59, 23, 31, 11, 69, 0), -1,
   'zone path: 1969-12-31 23:59:59 GMT is a valid -1 epoch');
is($conv->($now, '0.5', 0, 12, 15, 5, 110, 0, 20), 1276603200.5,
   'fractional seconds are kept');

# Local (timelocal) path
is($conv->($now, 0, 0, 12, 15, 5, 110, undef, 20),
   timelocal(0, 0, 12, 15, 5, 2010),
   'local path: no zone uses timelocal');

# Missing fields are filled from $now (local time)
{
    my @lt = localtime($now);
    is($conv->($now, 0, 30, 10, undef, undef, undef, 0),
       timegm(0, 30, 10, $lt[3], $lt[4], $lt[5] + 1900),
       'missing day/month/year come from $now');
    is($conv->($now, undef, undef, undef, 15, 5, 110, 0, 20),
       timegm(0, 0, 0, 15, 5, 2010),
       'missing hh/mm/ss default to 0');
}

# A month later than $now without a year resolves to the previous year
is($conv->($now, 0, 0, 0, 1, 11, undef, 0),
   timegm(0, 0, 0, 1, 11, 2009),
   'future month without year falls back to previous year');
is($conv->($now, 0, 0, 0, 1, 1, undef, 0),
   timegm(0, 0, 0, 1, 1, 2010),
   'past month without year stays in current year');

# Out-of-range fields
is($conv->($now, 0, 0, 0, 1, 12, 110, 0, 20),  undef, 'month 12 is invalid');
is($conv->($now, 0, 0, 0, 0, 5, 110, 0, 20),   undef, 'day 0 is invalid');
is($conv->($now, 0, 0, 0, 32, 5, 110, 0, 20),  undef, 'day 32 is invalid');
is($conv->($now, 0, 0, 24, 1, 5, 110, 0, 20),  undef, 'hour 24 is invalid');
is($conv->($now, 0, 60, 0, 1, 5, 110, 0, 20),  undef, 'minute 60 is invalid');

# Date::Language::str2time goes through the same helper
{
    my $lang = Date::Language->new('English');
    my $str  = '15 Jun 2010 12:00:00 +0200';
    is($lang->str2time($str),
       $conv->(time, $lang->strptime($str)),
       'Date::Language::str2time matches _strptime_to_epoch');
}
