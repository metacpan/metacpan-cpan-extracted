use strict;
use warnings;
use Test::More;
use Date::Parse qw(str2time strptime);
use Date::Language;
use Time::Zone qw(tz_offset);
use FindBin ();
use lib "$FindBin::Bin/lib";
use TimeDatePlatform qw(pre1970_ok year1000_epoch);

# Only ASCII 0-9 are date digits. A non-ASCII digit (here Arabic-Indic,
# U+0660..U+0669) used to match \d and numify to 0, so the year became 2000.
my $ar1970 = "\x{0661}\x{0669}\x{0667}\x{0660}";

for my $s (
    "$ar1970-01-01",
    "$ar1970-001",
    "$ar1970-W01-1",
    "${ar1970}0101",
    "$ar1970-jan-01",
    "01/01/$ar1970",
    "1 jan $ar1970",
    "jan \x{0661} 1970",
    "1970-01-01 \x{0661}\x{0662}:00:00",
    "1970-01-01T12:00:00 +\x{0660}\x{0665}\x{0660}\x{0660}",
) {
    my $label = join '', map { $_ > 127 ? sprintf('\\x{%04x}', $_) : chr } unpack 'U*', $s;
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, @_ };
    is(str2time($s, "GMT"), undef, "str2time rejects non-ASCII digits: $label");
    is_deeply([strptime($s, "GMT")], [], "strptime rejects non-ASCII digits: $label");
    my $lang = Date::Language->new('German');
    is($lang->str2time($s, "GMT"), undef, "Date::Language rejects non-ASCII digits: $label");
    is_deeply(\@warn, [], "no warning: $label");
}

is(tz_offset("+\x{0660}\x{0665}\x{0660}\x{0660}"), undef,
   "tz_offset rejects a numeric zone with non-ASCII digits");

# A year below 1000 in the ISO ordinal and week-date forms used to land in
# another century (0000 gave 2000, 0500 gave 2400): Time::Local reads it as
# an offset.
is(str2time("0000-001", "GMT"),   undef, "0000-001 is rejected");
is(str2time("0000-W01-1", "GMT"), undef, "0000-W01-1 is rejected");
is(str2time("0070-001", "GMT"),   undef, "0070-001 is rejected");
is(str2time("0070-W01-1", "GMT"), undef, "0070-W01-1 is rejected");
is(str2time("0500-001", "GMT"),   undef, "0500-001 is rejected");
is(str2time("0500-W01-1", "GMT"), undef, "0500-W01-1 is rejected");
is(str2time("0999-001", "GMT"),   undef, "0999-001 is rejected");
is(str2time("0999-W01-1", "GMT"), undef, "0999-W01-1 is rejected");

# The ISO week path reads the year-1000 epoch back through gmtime(), so it
# also needs gmtime() to handle a negative epoch.
my $y1000 = pre1970_ok() ? year1000_epoch() : undef;
SKIP: {
    skip "gmtime or Time::Local cannot handle the year 1000 on this perl", 3
        unless defined $y1000;
    is(str2time("1000-W01-1", "GMT"), undef, "1000-W01-1 (30 December 999) is rejected");
    is(str2time("1000-001", "GMT"),   $y1000, "1000-001 is 1000-01-01");
    is(str2time("1000-W01-3", "GMT"), $y1000, "1000-W01-3 is 1000-01-01");
}

# ASCII forms still parse.
is(str2time("1970-01-01", "GMT"),   0,     "1970-01-01");
is(str2time("1970-001", "GMT"),     0,     "1970-001");
is(str2time("1970-W01-4", "GMT"),   0,     "1970-W01-4");
is(str2time("1970-002", "GMT"),     86400, "1970-002");
is(str2time("1970-01-01T00:00:00", "+0100"), -3600, "zone argument +0100");

done_testing;
