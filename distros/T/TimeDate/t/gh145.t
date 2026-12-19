use strict;
use warnings;
use Test::More;
use POSIX ();
use Time::Local qw(timegm);
use Time::Zone;
use Date::Format qw(time2str strftime);

# GH#145: (1) an unknown IANA-shaped zone must not pass for UTC, and
# (2) time2str/strftime must not upper-case an IANA zone name (Linux file
# names are case-sensitive, so "AMERICA/CHICAGO" is not found there).

my $t = 1700000000;    # 2023-11-14 22:13:20 UTC: northern standard time

# Skip when the C library cannot load IANA zones (no tzset on MSWin32, GH#149,
# or a host without zoneinfo data).
my $has_iana = eval {
    POSIX::tzset();
    my $off = Time::Zone::tz_offset('America/Chicago', $t);
    defined $off && $off == -6 * 3600;
};
plan skip_all => 'IANA time zones are not available on this host' unless $has_iana;

# Unknown names are detected only where a zoneinfo directory exists; elsewhere
# (Termux without tzdata, GH#176) they are left to libc, as documented.
my $has_zoneinfo = Time::Zone::_zoneinfo_dirs() ? 1 : 0;

# (1) unknown zone
SKIP: {
    skip 'no zoneinfo directory found: unknown zones are left to libc', 9 unless $has_zoneinfo;
    ok(!defined tz_offset('Foo/Bar', $t), 'tz_offset("Foo/Bar") is undef');
    ok(!defined tz_offset('Nowhere/Atlantis', $t), 'tz_offset("Nowhere/Atlantis") is undef');
    ok(!defined tz_offset(':Foo/Bar', $t), 'tz_offset(":Foo/Bar") is undef');
    is(time2str('%Z %z', $t, 'Foo/Bar'), 'UTC +0000', 'time2str labels an unknown zone UTC');
    is(time2str('%T', $t, 'Foo/Bar'), '22:13:20', 'time2str formats an unknown zone as UTC time');

    # Area/Location-shaped names whose prefix libc would read as an offset.
    for my $bad ('UTC0/x', 'EST5/x') {
        ok(!defined tz_offset($bad, $t), "tz_offset('$bad') is undef");
        is(time2str('%Z %z', $t, $bad), 'UTC +0000', "time2str labels '$bad' UTC");
    }
}

# A string with "/" that is neither an Area/Location name nor a POSIX rule
# string is unknown too, whatever offset libc reads from its prefix, so its
# text never reaches %Z.
for my $bad ('<script>/x', '%s%n/x', 'America/Chicago/', '/', 'a//b', '<script>5/x') {
    ok(!defined tz_offset($bad, $t), "tz_offset('$bad') is undef");
    is(time2str('%Z %z', $t, $bad), 'UTC +0000', "time2str labels '$bad' UTC");
}

# Real zones whose offset is 0 still resolve.
is(tz_offset('Etc/UTC', $t), 0, 'Etc/UTC is 0');
is(tz_offset('Europe/London', $t), 0, 'Europe/London (winter) is 0');
is(time2str('%Z %z', $t, 'Etc/UTC'), 'Etc/UTC +0000', 'time2str keeps Etc/UTC');

# POSIX TZ rule strings containing "/" are left to the C library.
is(tz_offset('GMT0BST,M3.5.0/1,M10.5.0', $t), 0, 'POSIX rule string with "/" still resolves');

# A lowercase rule passes the shape check; its offset is the C library's own
# reading (glibc rejects a lowercase "m" rule and reads 3600, macOS reads 0).
ok(defined tz_offset('gmt0bst,m3.5.0/1,m10.5.0', $t), 'a lowercase POSIX rule string is not rejected');

# Haiku's libc reads a rule string with a transition rule as offset 0 (GH#176).
# Probe the C library itself, not tz_offset(), so a regression in the code
# under test fails these checks instead of turning them into skips.
my $libc_rules = do {
    my $off;
    {
        local $ENV{TZ} = 'EST5EDT,M3.2.0/2,M11.1.0';
        POSIX::tzset();
        $off = timegm(localtime $t) - $t;
    }
    POSIX::tzset();    # back to the ambient TZ
    defined $off && $off == -5 * 3600;
};
SKIP: {
    skip 'the C library does not apply POSIX rule strings', 2 unless $libc_rules;
    is(tz_offset('EST5EDT,M3.2.0/2,M11.1.0', $t), -5 * 3600, 'POSIX rule string EST5EDT with "/" resolves');
    is(tz_offset('<+0330>-3:30<+0430>,J79/24,J263/24', $t), 3.5 * 3600, 'POSIX rule string with quoted names resolves');
}
is(tz_offset('America/Argentina/Buenos_Aires', $t), -3 * 3600, 'three-part IANA name resolves');
is(tz_offset('Etc/GMT+5', $t), -5 * 3600, 'Etc/GMT+5 resolves');

# (2) IANA names keep their case
is(time2str('%T %z', $t, 'America/Chicago'), '16:13:20 -0600', 'America/Chicago is -0600 in November');
# A summer epoch shifts by the summer offset whatever the date the suite runs.
is(time2str('%T %z', 1690000000, 'America/Chicago'), '23:26:40 -0500', 'America/Chicago is -0500 in July');
is(time2str('%T %z', 1690000000, 'Europe/Paris'), '06:26:40 +0200', 'Europe/Paris is +0200 in July');
is(time2str('%Z', $t, 'America/Chicago'), 'America/Chicago', '%Z keeps the IANA name as given');
is(time2str('%T %z', $t, 'Europe/Paris'), '23:13:20 +0100', 'Europe/Paris is +0100 in November');
is(time2str('%T %z', $t, 'Asia/Kolkata'), '03:43:20 +0530', 'Asia/Kolkata is +0530');
my @lt = localtime $t;
is(strftime('%z', @lt, 'America/Chicago'), '-0600', 'strftime keeps the IANA name case');

# Abbreviations and POSIX rule strings are still upper-cased (existing behaviour).
SKIP: {
    skip 'the C library does not apply POSIX rule strings', 1 unless $libc_rules;
    is(time2str('%T %z', $t, 'est5edt,m3.2.0/2,m11.1.0'), '17:13:20 -0500',
       'a lowercase POSIX rule string with "/" is still upper-cased');
}
is(time2str('%Z %z', $t, 'est'), 'EST -0500', 'an abbreviation is still upper-cased');

done_testing;
