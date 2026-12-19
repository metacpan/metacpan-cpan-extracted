use strict;
use warnings;

# Pin "now" to a July epoch (2024-07-03, summer time in the northern zones
# below) so that treating epoch 0 as "now" fails every day of the year.
BEGIN { *CORE::GLOBAL::time = sub () { 1_720_000_000 } }

use Test::More;
use POSIX ();
use Time::Zone;
use Date::Format qw(time2str);

# Epoch 0 (1970-01-01T00:00:00Z) is a real time, not "now".

# tz_local_offset caches per DST flag, so it runs first, under a fixed zone.
# POSIX::tzset() dies on MSWin32 (GH#149): the zone cannot be switched there.
my $has_tzset = eval { POSIX::tzset(); 1 };
SKIP: {
    skip 'POSIX::tzset is not available on this host', 2 unless $has_tzset;
    # Explicit US rules: musl with no zoneinfo reads a bare EST5EDT as EDT all year.
    local $ENV{TZ} = 'EST5EDT,M3.2.0,M11.1.0';
    POSIX::tzset();
    is(tz_local_offset(0), -5 * 3600, 'tz_local_offset at epoch 0 is the January offset');
    is(tz2zone(undef, 0), 'EST', 'tz2zone at epoch 0 is the January name');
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
