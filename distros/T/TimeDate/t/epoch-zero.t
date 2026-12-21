use strict;
use warnings;

# Pin "now" to a July epoch (2024-07-03, summer time in the northern zones
# below) so that treating epoch 0 as "now" fails every day of the year.
BEGIN { *CORE::GLOBAL::time = sub () { 1_720_000_000 } }

use Test::More;
use POSIX ();
use Time::Local qw(timegm);
use Time::Zone;
use Date::Format qw(time2str);

# Epoch 0 (1970-01-01T00:00:00Z) is a real time, not "now".

# POSIX::tzset() dies on MSWin32 (GH#149): the zone cannot be switched there.
my $has_tzset = eval { POSIX::tzset(); 1 };

# The first TZ string the C library itself reads as EST at epoch 0: offset,
# isdst and both of libc's name interfaces, strftime '%Z' and tzname()[0].
# libcs disagree on EST5EDT and its rule string (GH#175, GH#180), and
# tz2zone takes the name for an IANA zone from POSIX::tzname (via
# _iana_tzname), so a candidate whose tzname is not EST would only move the
# failure from the probe to test 2: reject it here instead.
# Only core localtime/strftime/tzname run here, so Time::Zone's caches stay
# empty.
my $est_off = -5 * 3600;
my $est_zone;
my @probe;
if ($has_tzset) {
    for my $cand ('EST5EDT', 'EST5EDT,M3.2.0,M11.1.0', 'America/New_York') {
        local $ENV{TZ} = $cand;
        POSIX::tzset();
        my @lt = localtime 0;
        my $off = timegm(@lt[0 .. 4], $lt[5] + 1900);
        my $name = POSIX::strftime('%Z', @lt);
        my ($tzname) = POSIX::tzname();
        push @probe, "$cand: off=$off isdst=$lt[8] name=$name tzname=$tzname";
        if ($off == $est_off && !$lt[8] && $name eq 'EST' && $tzname eq 'EST') {
            $est_zone = $cand;
            last;
        }
    }
    POSIX::tzset();
}

# tz_local_offset caches per DST flag, so it runs first, under a fixed zone.
SKIP: {
    skip 'POSIX::tzset is not available on this host', 2 unless $has_tzset;
    skip "the C library reads no EST zone as EST at epoch 0 (@{[ join '; ', @probe ]})", 2 unless defined $est_zone;
    local $ENV{TZ} = $est_zone;
    POSIX::tzset();
    is(tz_local_offset(0), $est_off, "tz_local_offset at epoch 0 is the January offset ($est_zone)");
    is(tz2zone(undef, 0), 'EST', "tz2zone at epoch 0 is the January name ($est_zone)");
}
POSIX::tzset() if $has_tzset;

# Skip when the C library cannot load IANA zones (no tzset on MSWin32, GH#149,
# or a host without zoneinfo data).
my $has_iana = eval {
    POSIX::tzset();
    my $off = Time::Zone::tz_offset('America/Chicago', 1700000000);
    defined $off && $off == -6 * 3600;
};

SKIP: {
    skip 'IANA time zones are not available on this host', 7 unless $has_iana;

    # Paris was on +0100 in January 1970 and +0200 at the pinned "now".
    is(tz_offset('Europe/Paris', 0), 3600, 'tz_offset("Europe/Paris", 0) is the January 1970 offset');
    is(time2str('%T %z', 0, 'Europe/Paris'), '01:00:00 +0100', 'time2str at epoch 0 in Paris');

    # Britain kept British Standard Time (+0100) all year from 1968 to 1971.
    is(tz_offset('Europe/London', 0), 3600, 'tz_offset("Europe/London", 0) is the 1970 offset');
    is(time2str('%T %z', 0, 'Europe/London'), '01:00:00 +0100', 'time2str at epoch 0 uses the 1970 offset');
    is(time2str('%T %z', 1, 'Europe/London'), '01:00:01 +0100', 'time2str at epoch 1 matches epoch 0');

    # An undefined or empty time still means "now" (the pinned July epoch).
    is(tz_offset('Europe/Paris', undef), 7200, 'tz_offset with an undefined time is "now"');
    is(tz_offset('Europe/Paris', ''), 7200, 'tz_offset with an empty time is "now"');
}

# An abbreviation resolves at epoch 0.
is(tz_offset('EDT', 0), -4 * 3600, 'tz_offset("EDT", 0)');

{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    tz_offset('EST', '');
    tz_local_offset('');
    is_deeply(\@w, [], 'an empty time raises no warning');
}

done_testing;
