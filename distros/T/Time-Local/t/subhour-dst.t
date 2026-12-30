use strict;
use warnings;

use POSIX ();
use Test::More 0.96;
use Time::Local
    qw(timelocal timelocal_modern timelocal_posix timelocal_nocheck);

plan skip_all => 'POSIX::tzset unavailable on this platform'
    unless eval { POSIX::tzset(); 1 };

subtest 'Lord Howe half-hour backward transition' => sub {
    local $ENV{TZ} = 'Australia/Lord_Howe';
    POSIX::tzset();

    # Lord Howe moved its clocks back 30 minutes on 2025-04-06, so 01:45 happened twice, at
    # these two epochs. If localtime does not agree, the platform does not understand this
    # IANA zone name and the tests below would fail for reasons unrelated to Time::Local.
    plan skip_all => 'Australia/Lord_Howe zone data unavailable'
        unless _wall_time(1743864300) eq '2025-04-06 01:45:00'
        && _wall_time(1743866100) eq '2025-04-06 01:45:00';

    my @cases = (

        # These times are ambiguous. We expect the earlier of the two epochs.
        [ 0,  30, 1, 6, 3, 1743863400 ],
        [ 0,  45, 1, 6, 3, 1743864300 ],
        [ 59, 59, 1, 6, 3, 1743865199 ],

        # These times are not ambiguous, but they are less than an hour after the change. A
        # check that looks back a full hour lands before the change and can be fooled.
        [ 0,  0,  2, 6, 3, 1743867000 ],
        [ 0,  15, 2, 6, 3, 1743867900 ],
        [ 59, 29, 2, 6, 3, 1743868799 ],

        # This time does not exist because of the 30 minute forward change on 2025-10-05.
        [ 0, 15, 2, 5, 9, 1759592700 ],
    );

    for my $case (@cases) {
        my ( $s, $m, $h, $d, $mo, $epoch ) = @{$case};

        is(
            timelocal( $s, $m, $h, $d, $mo, 125 ), $epoch,
            "timelocal @{$case}"
        );
        is(
            timelocal_posix( $s, $m, $h, $d, $mo, 125 ), $epoch,
            "posix @{$case}"
        );
        is(
            timelocal_modern( $s, $m, $h, $d, $mo, 2025 ), $epoch,
            "modern @{$case}"
        );
        is(
            timelocal_nocheck( $s, $m, $h, $d, $mo, 125 ), $epoch,
            "nocheck @{$case}"
        );
    }

    is(
        timelocal_modern( 0.25, 45, 1, 6, 3, 2025 ), 1743864300.25,
        'fractional overlap second'
    );
};

# The "local $ENV{TZ}" in the subtest has been undone by now, but on some platforms the C
# library keeps the subtest's zone loaded until we call tzset again.
POSIX::tzset();

# This checks that the sub-hour fix did not change the results for a zone with the usual
# one-hour change.
subtest 'Paris one-hour transition controls' => sub {
    local $ENV{TZ} = 'Europe/Paris';
    POSIX::tzset();

    plan skip_all => 'Europe/Paris zone data unavailable'
        unless _wall_time(1761438600) eq '2025-10-26 02:30:00'
        && _wall_time(1761442200) eq '2025-10-26 02:30:00';

    is(
        timelocal_modern( 0, 30, 2, 26, 9, 2025 ), 1761438600,
        'earliest ambiguous hour'
    );
    is(
        timelocal_modern( 0, 15, 3, 26, 9, 2025 ), 1761444900,
        'ordinary after fallback'
    );
    is(
        timelocal_modern( 0, 15, 2, 30, 2, 2025 ), 1743297300,
        'nonexistent advances through gap'
    );
};

# See the comment after the first subtest.
POSIX::tzset();

sub _wall_time {
    return POSIX::strftime( '%Y-%m-%d %H:%M:%S', localtime(shift) );
}

done_testing();
