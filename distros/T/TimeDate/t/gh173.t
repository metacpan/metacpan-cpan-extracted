use strict;
use warnings;
use Test::More;
use Date::Parse qw(str2time strptime);
use Date::Language;
use FindBin ();
use lib "$FindBin::Bin/lib";
use TimeDatePlatform qw(year1000_epoch);

# GH#173: a YYYY-MM-DD, compact YYYYMMDD or YYYY-Mon-DD date with a year
# below 1000 landed in another century (0500 gave 2400, 0050 gave 2050):
# Time::Local reads a year in 100..999 as an offset from 1900, and a year
# below 100 was windowed to 19xx/20xx. Reject it, as the ISO ordinal and
# week-date forms already do.
my $lang = Date::Language->new('English');

for my $s (
    "0000-01-01",
    "0050-01-01",
    "0500-01-01",
    "0999-12-31",
    "0500:01:01",
    "0500-01-01T12:00:00",
    "00000101",
    "00500101",
    "05000101",
    "09991231",
    "05000101T120000",
    "0500-jan-01",
    "0500jan01",
    "0999-dec-31",
) {
    is(str2time($s, "GMT"), undef, "str2time rejects $s");
    is_deeply([strptime($s, "GMT")], [], "strptime rejects $s");
    is($lang->str2time($s, "GMT"), undef, "Date::Language rejects $s");
}

# Year 1000 is the first year Time::Local reads as an absolute year.
my $y1000 = year1000_epoch();
SKIP: {
    skip "Time::Local cannot handle the year 1000 on this perl", 3
        unless defined $y1000;
    is(str2time("1000-01-01", "GMT"),  $y1000, "1000-01-01 still parses");
    is(str2time("10000101", "GMT"),    $y1000, "10000101 still parses");
    is(str2time("1000-jan-01", "GMT"), $y1000, "1000-jan-01 still parses");
}
is(str2time("1970-01-01", "GMT"),  0,      "1970-01-01 still parses");
is(str2time("19700101", "GMT"),    0,      "19700101 still parses");

done_testing;
