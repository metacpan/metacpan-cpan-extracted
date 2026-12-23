use strict;
use warnings;
use utf8;
use Test::More;
use Time::ToHash qw(format_datetime);

sub dt { my $r = format_datetime(@_); return $r ? $r->{datetime} : undef }

subtest 'accepted input' => sub {
    is(dt("2025-12-26"),                "2025-12-26 00:00:00", 'date only');
    is(dt("2025-12-26 12:30"),          "2025-12-26 12:30:00", 'no seconds');
    is(dt("2025-12-26T12:00:00.500Z"),  "2025-12-26 12:00:00", 'fraction');
    is(dt("2025-12-26T12:00:00+05:30"), "2025-12-26 06:30:00", 'positive offset');
    is(dt("2025-12-26 12:00:00-0330"),  "2025-12-26 15:30:00", 'negative offset');
    is(dt("1969-07-20 20:17:00"),       "1969-07-20 20:17:00", 'before 1970');
    is(dt("1970-01-01 00:00:00"),       "1970-01-01 00:00:00", 'the epoch');
    is(dt("1500-03-01"),                "1500-03-01 00:00:00", 'proleptic Gregorian');
    is(dt("1735210800"),  "2024-12-26 11:00:00", 'epoch as string');
    is(dt(1735210800.5),  "2024-12-26 11:00:00", 'float epoch');
    is(dt(-1),            "1969-12-31 23:59:59", 'negative epoch');
    is(format_datetime(-0.5)->{epoch}, -1, 'epoch is floored');
    is(dt("2024-02-29"),  "2024-02-29 00:00:00", 'leap day');
};

subtest 'string that was also used as a number' => sub {
    my $s = "2025-12-26";
    { no warnings; my $n = $s + 0 }
    is(dt($s), "2025-12-26 00:00:00", 'string form wins');
};

subtest 'rejected input' => sub {
    for my $bad ("", "hello", "2025-13-01", "2025-02-29", "2025-12-26 24:00:00",
                 "2025-12-26 12:60:00", "2025-12-26 12:00:00 xyz",
                 "2025-12-26T12:00:00+99:00", "2025-12-26\0x", "x" x 100_000,
                 9**9**9, -9**9**9, 1e18, undef) {
        my $label = defined $bad ? substr("$bad", 0, 30) : 'undef';
        ok(!defined format_datetime($bad), "rejected: $label");
    }
};

subtest 'arguments' => sub {
    ok(!defined format_datetime(0, "Europe/Berln"), 'unknown zone');
    ok(!defined format_datetime(0, "x" x 100_000),  'oversized zone');
    ok(!defined format_datetime(0, "UTC", "x" x 100_000), 'oversized locale');
    is(dt(0, undef, undef), "1970-01-01 00:00:00", 'undef selects defaults');
    is(dt(0, "GMT+02:00"), "1970-01-01 02:00:00", 'custom offset zone');
    is(dt(0, "Europe/Berlin"), "1970-01-01 01:00:00", 'cache after errors');
};

subtest 'prefix' => sub {
    my $long = "p" x 500;
    my $r = format_datetime(0, "UTC", "en_US", $long);
    ok(exists $r->{"${long}year"}, 'long prefix is not truncated');
    is(scalar(grep { index($_, $long) != 0 } keys %$r), 0, 'no stray bytes');
    $r = format_datetime(0, "UTC", "en_US", "früh_");
    ok(exists $r->{"früh_year"}, 'unicode prefix');
};

subtest 'unicode output' => sub {
    my $r = format_datetime("2026-03-01", "UTC", "de_DE");
    is($r->{month_long}, "März", 'characters, not bytes');
    is(length $r->{month_long}, 4, 'length counts characters');
};

subtest 'daylight saving transitions' => sub {
    my $gap = format_datetime("2025-03-30 02:30:00", "Europe/Berlin");
    is($gap->{datetime}, "2025-03-30 03:30:00", 'skipped time moves forward');
    my $twice = format_datetime("2025-10-26 02:30:00", "Europe/Berlin");
    is($twice->{rfc3339}, "2025-10-26T01:30:00Z", 'repeated time: second occurrence');
};

done_testing();
