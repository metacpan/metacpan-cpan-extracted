use strict;
use warnings;
use Test::More;
use Time::Zone;
use POSIX ();

plan skip_all => 'POSIX::tzset not available' unless eval { POSIX::tzset(); 1 };

# An IANA lookup sets $ENV{TZ} for its duration; every exit path, a die
# included, must hand the caller back its own TZ and the matching libc state.

my $t = 1_700_000_000;    # 2023-11-14 22:13:20 UTC

# A host without zoneinfo data (e.g. Alpine with no tzdata) resolves no IANA zone.
# Probed before the failure tests, so the final lookup below measures the
# post-failure state independently of this capability check.
my $has_iana = do {
    my $off = tz_offset('America/Chicago', $t);
    defined $off && $off == -6 * 3600;
};

{
    local $ENV{TZ} = 'Europe/Paris';
    POSIX::tzset();
    my $before = scalar localtime($t);

    my ($off, @warnings);
    my $ok = eval {
        local $SIG{__WARN__} = sub { push @warnings, @_; die @_ };
        $off = tz_offset("\x{263a}/x");
        1;
    };
    ok($ok, 'tz_offset on a wide-character zone does not die under a dying warn handler')
        or diag $@;
    ok(!defined $off, 'tz_offset rejects a wide-character zone');
    is(scalar @warnings, 0, 'a wide-character zone never reaches setenv');
    is($ENV{TZ}, 'Europe/Paris', 'TZ unchanged after a wide-character zone');
    is(scalar localtime($t), $before, 'localtime unchanged after a wide-character zone');

    ok(!defined tz_offset("Europe/Par\x{e9}s"), 'tz_offset rejects a non-ASCII zone');
    ok(!defined tz2zone("Europe/Par\x{e9}s"), 'tz2zone rejects a non-ASCII zone');
}

{
    no warnings 'redefine';
    local *Time::Zone::calc_off = sub { die "boom\n" };

    local $ENV{TZ} = 'Europe/Paris';
    POSIX::tzset();
    my $before = scalar localtime($t);

    ok(!eval { tz_offset('America/Chicago', $t); 1 }, 'a die inside the lookup propagates');
    is($@, "boom\n", 'the original error is rethrown');
    is($ENV{TZ}, 'Europe/Paris', 'TZ restored after a die inside the lookup');
    is(scalar localtime($t), $before, 'localtime restored after a die inside the lookup');

    delete $ENV{TZ};
    POSIX::tzset();
    ok(!eval { tz_offset('America/Chicago', $t); 1 }, 'a die with TZ unset propagates');
    ok(!exists $ENV{TZ}, 'TZ stays unset after a die inside the lookup');
}

SKIP: {
    skip 'IANA time zones are not available on this host', 2 unless $has_iana;
    local $ENV{TZ} = 'Europe/Paris';
    POSIX::tzset();
    is(tz_offset('America/Chicago', $t), -6 * 3600, 'lookup still works after the failures');
    is($ENV{TZ}, 'Europe/Paris', 'TZ restored after a normal lookup');
}

done_testing;
