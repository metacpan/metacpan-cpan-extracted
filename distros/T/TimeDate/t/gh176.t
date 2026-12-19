use strict;
use warnings;
use Test::More;
use File::Path qw(mkpath);
use File::Temp qw(tempdir);
use Time::Zone;

# GH#176: zone files outside /usr/share/zoneinfo (Termux, Haiku) are still
# found, and with no zoneinfo directory at all unknown names are left to libc.

my $tmp = tempdir(CLEANUP => 1);

# _zoneinfo_dirs() accepts only /-rooted paths; a Windows tempdir (C:\...)
# is invisible to it, so the directory detection is exercised only where
# the tempdir path is Unix absolute.
SKIP: {
    skip 'no /-rooted tempdir: zoneinfo detection needs Unix absolute paths', 9
        unless $tmp =~ m{\A/};

    {
        # A host whose zone files live only in a directory beyond the usual three.
        my $zi = "$tmp/share/zoneinfo";
        mkpath("$zi/Area");
        open my $fh, '>', "$zi/Area/Known" or die "$zi/Area/Known: $!";
        close $fh;

        local $ENV{TZDIR};
        local @Time::Zone::ZONEINFO_DIRS = ("$tmp/missing", $zi);
        is_deeply([Time::Zone::_zoneinfo_dirs()], [$zi], 'only the existing directory is used');
        ok(!Time::Zone::_iana_unknown('Area/Known'), 'a name with a zone file there is known');
        ok(Time::Zone::_iana_unknown('Foo/Bar'), 'a name without one is unknown');
        ok(Time::Zone::_iana_unknown(':Foo/Bar'), 'a leading ":" is ignored');
        ok(!defined tz_offset('Foo/Bar', 1700000000), 'tz_offset() of an unknown name is undef');
        ok(!Time::Zone::_iana_unknown('EST5EDT,M3.2.0/2,M11.1.0'), 'a POSIX rule string is left to libc');
    }

    {
        # A host with no zoneinfo directory at all: t/gh145.t skips its unknown-zone checks.
        local $ENV{TZDIR};
        local @Time::Zone::ZONEINFO_DIRS = ("$tmp/missing");
        is(scalar(() = Time::Zone::_zoneinfo_dirs()), 0, 'no zoneinfo directory is found');
        ok(!Time::Zone::_iana_unknown('Foo/Bar'), 'an unknown name is left to libc');

        local $ENV{TZDIR} = 'relative/zoneinfo';
        is(scalar(() = Time::Zone::_zoneinfo_dirs()), 0, 'a relative TZDIR is ignored');
    }
}

done_testing;
