use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Text::ParseWords qw(parse_line);
use FindBin;
use Time::HiRes ();
use Cwd qw(getcwd);

use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Local::NativeCommand qw(run_shell_command);

use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Collector;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::CollectorRunner;

# Item 66 (Michael direct, 7 Dec 2026): a cron collector shows the
# wrong schedule. Michael's ch db collector carries the cron
# "*/2 6-20 * * *" and no interval, yet d2 collector list shows its
# Schedule as "each 30 seconds". Three faults, all in scope; firing
# itself is correct and is not pinned to change.
#
# Fault 1, the stamp: CollectorRunner start_loop resolves the
# configured interval as the job's interval or the default 30, and
# _start_windows_loop_process writes the job back with that value,
# so a cron job gains interval 30 the first time its loop starts.
# Part A pins the stored job around a real loop start, through the
# t/07 harness shape.
#
# Fault 2, the display order: _collector_schedule_display in
# share/private-cli/_dashboard-core reads the job's interval before
# its cron, the opposite precedence from CollectorRunner
# _schedule_mode (explicit schedule, then cron, then interval), so
# the stamp hides the cron forever.
#
# Fault 3, the wording gap: _humanise_cron returns the raw
# expression whenever the hour field is not "*", so a windowed cron
# can never show frequency plus window in words. Michael's standing
# spec (2 Dec 2026): Schedule shows the frequency readable AND the
# time window stated; a complex cron falls back to the expression
# itself. The window convention: an hour range a-b states the
# window as a:00 to b:59, and a single hour h as h:00 to h:59.
#
# Parts B and C pin the display through the route the suite already
# uses for it (the t/05 R420 shape): jobs and run states written
# into an isolated home exactly as production writes them, then one
# d2 collector list --output csv read back through parse_line.

my $under_cover = (
    ( $ENV{HARNESS_PERL_SWITCHES} || '' ) =~ /Devel::Cover/
      || ( $ENV{PERL5OPT} || '' ) =~ /Devel::Cover/
) ? 1 : 0;

# ---------------------------------------------------------------- Part A

my $home_a = tempdir( CLEANUP => 1 );
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home_a );
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

sub _start_and_stop {
    my ($job) = @_;
    my $pid;
    {
        no warnings 'redefine';

        # start_loop must return promptly, but _write_loop_state
        # settles 0.05s on Windows before the atomic state replace:
        # let that deliberate settle through and die only on a real
        # wait (the t/07 shape).
        local *Developer::Dashboard::CollectorRunner::sleep = sub {
            my ($secs) = @_;
            die "stop loop\n" if defined $secs && $secs > 0.05;
            Time::HiRes::sleep( $secs // 0 );
        };
        $pid = $runner->start_loop($job);
    }
    $runner->stop_loop( $job->{name} ) if $pid;
    return $pid;
}

SKIP: {
    skip 'loop spawn is not exercised under Devel::Cover (the t/07 shape)', 5
      if $under_cover;

    $store->write_job(
        'plain.interval',
        {   name     => 'plain.interval',
            command  => q{perl -e "print qq(ok)"},
            cwd      => 'home',
            interval => 300,
        }
    );
    my $pid_interval = _start_and_stop( $store->read_job('plain.interval') );
    ok( $pid_interval, 'start_loop starts the interval job loop' );
    is( $store->read_job('plain.interval')->{interval},
        300, 'A2: an interval job keeps its own configured interval through loop start' );

    $store->write_job(
        'windowed.cron',
        {   name    => 'windowed.cron',
            command => q{perl -e "print qq(ok)"},
            cwd     => 'home',
            cron    => '*/2 6-20 * * *',
        }
    );
    my $pid_cron = _start_and_stop( $store->read_job('windowed.cron') );
    ok( $pid_cron, 'start_loop starts the cron job loop' );
    my $stored_cron = $store->read_job('windowed.cron');
    ok( !defined $stored_cron->{interval},
        'A1: a cron-only job carries no interval in the stored job after its loop starts' );
    is( $runner->_schedule_mode($stored_cron),
        'cron', 'A3: a cron job stays in cron mode after loop start' );
}

# ------------------------------------------------------------- Parts B and C

my $repo      = getcwd();
my $perl      = $^X;
my $lib       = File::Spec->catdir( $repo, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );

my $home_b = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home_b;

my ( $init_out, $init_err, $init_exit ) = run_shell_command(
    "cd '$home_b' && '$perl' -I'$lib' '$dashboard' init",
    { timeout => 120 },
);
is( $init_exit, 0, 'the display home initialises' ) or diag $init_err;

my $display_store = Developer::Dashboard::Collector->new(
    paths => Developer::Dashboard::PathRegistry->new_from_all_folders );

my @fixtures = (
    {   name   => 'both.cronfirst',
        job    => { cron => '*/2 * * * *', interval => 30 },
        mode   => 'cron',
        expect => 'each 2 minutes',
        label  => 'B1: a job carrying cron and interval displays the cron wording',
    },
    {   name   => 'interval.only',
        job    => { interval => 300 },
        mode   => 'interval',
        expect => 'each 5 minutes',
        label  => 'B2: an interval-only job displays its interval text, unchanged',
    },
    {   name   => 'stamped.windowed',
        job    => { cron => '*/2 6-20 * * *', interval => 30 },
        mode   => 'cron',
        expect => 'each 2 minutes, 06:00-20:59',
        label  => 'B3: a stamped windowed cron job displays the windowed cron wording, not each 30 seconds',
    },
    {   name   => 'window.step2',
        job    => { cron => '*/2 6-20 * * *' },
        mode   => 'cron',
        expect => 'each 2 minutes, 06:00-20:59',
        label  => 'C1: */2 6-20 renders each 2 minutes with the 06:00-20:59 window',
    },
    {   name   => 'window.step5',
        job    => { cron => '*/5 9-17 * * *' },
        mode   => 'cron',
        expect => 'each 5 minutes, 09:00-17:59',
        label  => 'C2: */5 9-17 renders each 5 minutes with the 09:00-17:59 window',
    },
    {   name   => 'window.step15',
        job    => { cron => '*/15 9 * * *' },
        mode   => 'cron',
        expect => 'each 15 minutes, 09:00-09:59',
        label  => 'C3: */15 9 renders each 15 minutes with the 09:00-09:59 window',
    },
    {   name   => 'plain.step5',
        job    => { cron => '*/5 * * * *' },
        mode   => 'cron',
        expect => 'each 5 minutes',
        label  => 'C4: */5 with no window keeps rendering each 5 minutes',
    },
    {   name   => 'plain.list',
        job    => { cron => '0,30 * * * *' },
        mode   => 'cron',
        expect => 'each 30 minutes',
        label  => 'C4: the evenly spaced minute list keeps its current rendering',
    },
    {   name   => 'dom.step5',
        job    => { cron => '*/5 * 2 * *' },
        mode   => 'cron',
        expect => '*/5 * 2 * *',
        label  => 'C4: a cron with a day-of-month field set falls back to the raw expression',
    },
    {   name   => 'dow.step5',
        job    => { cron => '*/5 * * * 1' },
        mode   => 'cron',
        expect => '*/5 * * * 1',
        label  => 'C4: a cron with a weekday field set falls back to the raw expression',
    },
    {   name   => 'window.list',
        job    => { cron => '0,30 6-20 * * *' },
        mode   => 'cron',
        expect => '0,30 6-20 * * *',
        label  => 'C4: a windowed minute list is outside the pinned shapes and falls back to the raw expression',
    },
);

for my $fixture (@fixtures) {
    $display_store->write_job(
        $fixture->{name},
        {   name    => $fixture->{name},
            command => q{perl -e "print qq(ok)"},
            cwd     => 'home',
            %{ $fixture->{job} },
        }
    );
    $display_store->mark_run_started( $fixture->{name},
        { enabled => 1, schedule => $fixture->{mode} } );
    $display_store->mark_run_finished(
        $fixture->{name},
        exit_code => 0,
        stdout    => "ok\n",
        stderr    => '',
    );
}

my ( $csv, $csv_err, $csv_exit ) = run_shell_command(
    "cd '$home_b' && '$perl' -I'$lib' '$dashboard' collector list --output csv",
    { timeout => 120 },
);
is( $csv_exit, 0, 'd2 collector list runs in the display home' ) or diag $csv_err;

my @csv_lines = split /\n/, $csv;
my @header    = parse_line( ',', 0, $csv_lines[0] );
my ($schedule_col) = grep { $header[$_] eq 'Schedule' } 0 .. $#header;
ok( defined $schedule_col, 'd2 collector list has a Schedule column' );

my %rows;
for my $line (@csv_lines) {
    next if $line !~ /\A([a-z0-9._-]+),/;
    $rows{$1} = [ parse_line( ',', 0, $line ) ];
}

for my $fixture (@fixtures) {
    is( $rows{ $fixture->{name} }[$schedule_col],
        $fixture->{expect}, $fixture->{label} );
}

done_testing();

__END__

=head1 NAME

t/1026-collector-schedule-stamp.t - pins for the collector schedule stamp, display order and windowed cron wording (item 66)

=head1 PURPOSE

Pin the three faults behind a cron collector showing the wrong
schedule: the loop-start write-back stamping a default interval
onto a cron job, the list display reading interval before cron,
and the cron wording helper never rendering a windowed cron.

=head1 WHY IT EXISTS

Michael's ch db collector carries cron "*/2 6-20 * * *" and no
interval, yet d2 collector list showed its Schedule as "each 30
seconds". The stamp hid the cron permanently, and the wording
helper could not have shown the windowed frequency even without
the stamp.

=head1 WHEN TO USE

Run it on the TDD branch for the red state, and again on the
joined branch after the fix, where every assertion must pass.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1026-collector-schedule-stamp.t

=head1 WHAT USES IT

The item 66 TDD cycle: Faye's pins first, Robin's implementation
against them, then the five-leg Jenkins proof.

=head1 EXAMPLES

The stamped.windowed fixture is Michael's case exactly: cron
"*/2 6-20 * * *" plus a stamped interval 30, which must display
"each 2 minutes, 06:00-20:59" once the display order and the
wording are fixed, healing through the display alone.

=head1 EXPECTED STATE

On master fb48ede4 the demanding pins fail for their stated
reasons: A1 (the stored cron job gains interval 30), B1 and B3
(the interval wins the display), C1 to C3 (the raw expression
stands in for the windowed wording) and the C4 fallback pins for
day-of-month and weekday shapes (the wording helper never
inspects those fields, so a stepped minute renders its frequency
anyway). The fence pins pass: A2, A3, B2, the plain C4 shapes and
the windowed minute list fallback. After the fix the whole file
passes.

=cut
