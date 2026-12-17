#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use DateTime;
use File::Temp qw(tempdir);
use Monitoring::Sneck::DangerNoodle::Cron;

my $normalize = \&Monitoring::Sneck::DangerNoodle::Cron::normalize_schedule;
my $numeric   = \&Monitoring::Sneck::DangerNoodle::Cron::_numeric_schedule;
my $upcoming  = \&Monitoring::Sneck::DangerNoodle::Cron::upcoming;
my $next      = \&Monitoring::Sneck::DangerNoodle::Cron::next_run_time;

is(
    $normalize->('  */15   *  * *  mon-fri '),
    '*/15 * * * mon-fri',
    'whitespace cleaned'
);
is( $normalize->('@Daily'),           '@daily',         'macro lower cased' );
is( $numeric->('*/15 * * * mon-fri'), '*/15 * * * 1-5', 'day names' );
is( $numeric->('0 0 1 jan,Jul *'),    '0 0 1 1,7 *',    'month names' );
is( $numeric->('@hourly'),            '0 * * * *',      'macro expanded' );
is(
    $normalize->('0-30/10 1,2 * * 7'),
    '0-30/10 1,2 * * 7',
    'range step and Sunday as 7'
);

foreach my $bad (
    [ '* * * *',      qr/five fields/ ],
    [ '* * * * * *',  qr/five fields/ ],
    [ '61 * * * *',   qr/minute field "61" is out of range/ ],
    [ '* 24 * * *',   qr/hour field/ ],
    [ '* * 0 * *',    qr/day of month field/ ],
    [ '* * * 13 *',   qr/month field/ ],
    [ '* * * * 8',    qr/day of week field/ ],
    [ '5-1 * * * *',  qr/backwards range/ ],
    [ '*/0 * * * *',  qr/step of 0/ ],
    [ '5/10 * * * *', qr/step without a range/ ],
    [ '1,,2 * * * *', qr/minute field/ ],
    [ 'a * * * *',    qr/minute field/ ],
    [ '* * * foo *',  qr/month field/ ],
    [ '0 0 31 2 *',   qr/not valid/ ],
    [ '@sometimes',   qr/unknown schedule macro/ ],
    [ undef,          qr/required/ ],
  )
{
    ok(
        !eval { $normalize->( $bad->[0] ); 1 },
        'refused ' . ( $bad->[0] // 'undef' )
    );
    like( $EVAL_ERROR, $bad->[1], 'error for ' . ( $bad->[0] // 'undef' ) );
} ## end foreach my $bad ( [ '* * * *', qr/five fields/ ...])

is(
    Monitoring::Sneck::DangerNoodle::Cron::validate_timezone('America/Chicago'),
    'America/Chicago', 'timezone'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Cron::validate_timezone(
            'Nowhere/Special');
        1;
    },
    'bad timezone'
);

my $chicago =
  sub { return DateTime->new( @_, time_zone => 'America/Chicago' )->epoch };

is(
    $next->(
        '0 3 * * *', 'America/Chicago',
        $chicago->( year => 2026, month => 10, day => 22 )
    ),
    $chicago->( year => 2026, month => 10, day => 22, hour => 3 ),
    'next run in timezone'
);
is(
    $next->(
        '0 3 * * *', 'America/Chicago',
        $chicago->( year => 2026, month => 10, day => 22, hour => 3 )
    ),
    $chicago->( year => 2026, month => 10, day => 23, hour => 3 ),
    'next run is after, not at'
);
is(
    $next->(
        '30 2 * * *', 'America/Chicago',
        $chicago->( year => 2026, month => 3, day => 8 )
    ),
    $chicago->( year => 2026, month => 3, day => 9, hour => 2, minute => 30 ),
    'time missing due to DST is skipped'
);

# the hour DST ending repeats, 01:00 to 01:59 on 2026-11-01 in Chicago
{
    my $before   = $chicago->( year => 2026, month => 11, day => 1, minute => 50 );
    my $first_1  = $before + 600;     # 01:00 CDT
    my $second_1 = $before + 4200;    # 01:00 CST
    is_deeply( [ $upcoming->( '0 * * * *', 'America/Chicago', 3, $before ) ],
        [ $first_1, $second_1, $second_1 + 3600 ], 'hourly runs in both copies of the hour' );
    is( scalar( grep { $_ < $second_1 + 3600 } $upcoming->( '*/15 * * * *', 'America/Chicago', 12, $before ) ),
        8, 'every 15 minutes runs in both copies of the hour' );
    is( $next->( '0 * * * *', 'America/Chicago', $first_1 + 2700 ), $second_1, 'from the first copy to the second' );
    is_deeply(
        [ $upcoming->( '30 1 * * *', 'America/Chicago', 2, $before ) ],
        [ $first_1 + 1800, $first_1 + 1800 + 86400 + 3600 ],
        'a fixed time runs once, as cron(8)'
    );
    is( $next->( '30 1 * * *', 'America/Chicago', $first_1 + 2700 ),
        $first_1 + 1800 + 86400 + 3600, 'not again in the second copy' );
}

my @hours = $upcoming->(
    '@hourly', 'UTC', 3,
    DateTime->new( year => 2026, month => 1, day => 1 )->epoch
);
is_deeply(
    [ map { DateTime->from_epoch( epoch => $_ )->strftime('%F %T') } @hours ],
    [ '2026-01-01 01:00:00', '2026-01-01 02:00:00', '2026-01-01 03:00:00' ],
    'upcoming'
);

is(
    Monitoring::Sneck::DangerNoodle::Cron::format_time(
        $chicago->( year => 2026, month => 10, day => 23, hour => 3 ),
        'America/Chicago'
    ),
    '2026-10-23 03:00:00 CDT',
    'format_time'
);

# local is read from $LOCALTIME_FILE, so point it at known files instead of the host's
my $temp_dir = tempdir( CLEANUP => 1 );
{
    local $Monitoring::Sneck::DangerNoodle::Cron::LOCALTIME_FILE =
      $temp_dir . '/missing';
    ok(
        !eval {
            Monitoring::Sneck::DangerNoodle::Cron::validate_timezone('local');
            1;
        },
        'refused missing local'
    );
    my $set_hint = 'timedatectl';
    if ( $OSNAME eq 'freebsd' ) {
        $set_hint = 'run tzsetup';
    }
    like(
        $EVAL_ERROR,
        qr/\Q$temp_dir\E\/missing does not exist, .*\Q$set_hint\E/,
        'error for missing local'
    );

    my $garbage = $temp_dir . '/garbage';
    open( my $garbage_fh, '>', $garbage )
      or die( 'failed to write ' . $garbage . ': ' . $OS_ERROR );
    print $garbage_fh "not a tzfile\n";
    close($garbage_fh);
    $Monitoring::Sneck::DangerNoodle::Cron::LOCALTIME_FILE = $garbage;
    ok(
        !eval {
            Monitoring::Sneck::DangerNoodle::Cron::validate_timezone('local');
            1;
        },
        'refused bad local'
    );
    like(
        $EVAL_ERROR,
        qr/\Q$garbage\E is not a valid timezone file: \S/,
        'error for bad local'
    );
    unlike(
        $EVAL_ERROR,
        qr/ line \d+.*:.* line \d+/s,
        'error for bad local has one location'
    );
}

SKIP: {
    my $chicago_file = '/usr/share/zoneinfo/America/Chicago';
    skip( $chicago_file . ' not found', 3 ) if !-f $chicago_file;
    local $Monitoring::Sneck::DangerNoodle::Cron::LOCALTIME_FILE =
      $chicago_file;

    is( Monitoring::Sneck::DangerNoodle::Cron::validate_timezone('local'),
        'local', 'local timezone' );
    is(
        $next->(
            '30 2 * * *', 'local',
            $chicago->( year => 2026, month => 3, day => 8 )
        ),
        $chicago->(
            year   => 2026,
            month  => 3,
            day    => 9,
            hour   => 2,
            minute => 30
        ),
        'next run in local, DST skipped'
    );
    is(
        Monitoring::Sneck::DangerNoodle::Cron::format_time(
            $chicago->( year => 2026, month => 10, day => 23, hour => 3 ),
            'local'
        ),
        '2026-10-23 03:00:00 CDT',
        'format_time in local'
    );
} ## end SKIP:

done_testing;
