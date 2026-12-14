use strict;
use warnings;
use Test::More;
use POSIX ();
use Date::Parse qw(str2time strptime);
use Date::Language;

# An undef ZONE (passed only to reach EPOCH) means "no zone": the date is
# read as local time at that date, not with the local offset of today.
# One summer and one winter date, so one of them is off by the DST shift
# whenever the bug is present, whatever the season the test runs in.

local $ENV{TZ} = 'America/Chicago';
my $tz_ok = eval { POSIX::tzset(); 1 }
  && (localtime(1403000000))[8] == 1     # 2014-06-17: CDT
  && (localtime(1389000000))[8] == 0;    # 2014-01-06: CST
plan skip_all => 'cannot switch TZ to America/Chicago with DST' unless $tz_ok;

plan tests => 12;

my $lang = Date::Language->new('English');
my $ref  = 1276603200;    # 2010-06-15 12:00:00 UTC

for my $date ('1994-06-16 07:29:35', '1994-01-16 07:29:35') {
    my $local = str2time($date);
    ok(defined $local, "str2time('$date') is defined");

    is(str2time($date, undef, $ref), $local,
        "Date::Parse::str2time: undef zone with epoch is local time at the date");
    is(str2time($date, undef), $local,
        "Date::Parse::str2time: explicit undef zone is local time at the date");
    is((strptime($date, undef))[6], undef,
        "Date::Parse::strptime: explicit undef zone returns no zone");
    is($lang->str2time($date, undef, $ref), $local,
        "Date::Language::str2time: undef zone with epoch is local time at the date");
    is(($lang->strptime($date, undef))[6], undef,
        "Date::Language::strptime: explicit undef zone returns no zone");
}
