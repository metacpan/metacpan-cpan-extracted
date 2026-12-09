use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Collector;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::CollectorRunner;

# R603 (tracker item 57, Michael's feature): a collector controlled
# by a cron style schedule shows the paused icon in two cases -
# when it is outside its running window, and when it has not
# actually started. Inside its window and actually running, it
# keeps its normal indicator as today.
#
# The seam is IndicatorStore::sync_collectors, which the web layer
# calls to keep collector indicators in step with the configured
# jobs: it builds each job's candidate through
# collector_indicator_candidate, where the status today defaults
# to the existing status or 'missing' - nothing ever sets 'paused'
# for a cron collector, although 'paused' already exists as a
# status with an icon. That is the red this file pins.
#
# The cron window is read from the wall clock (CollectorRunner's
# _cron_due matches the current minute against the expression and
# there is no clock injection seam), so the expressions here are
# built relative to the run moment: '* * * * *' is always inside
# its window, and a minute half an hour ahead is always outside.
#
# 'Actually started' state is arranged through the public store
# surfaces: a job that has run through CollectorRunner::run_once
# carries last_started_at and the indicator its run wrote, exactly
# as a live started collector does.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::Collector->new( paths => $paths );
my $ind   = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => $ind,
    paths      => $paths,
);

my $outside_minute = ( ( localtime() )[1] + 30 ) % 60;

sub _synced_status {
    my ( $job, $store ) = @_;
    $store ||= $ind;
    $store->sync_collectors( [$job] );
    my $indicator = $store->get_indicator( $job->{name} );
    return if !defined $indicator;
    return $indicator->{status};
}

# Outside its running window: paused, even though the collector is
# configured and enabled.
{
    my $job = {
        name      => 'outside.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        cron      => "$outside_minute * * * *",
        indicator => {},
    };
    is( _synced_status($job), 'paused',
        'cron collector outside its running window shows paused' );
}

# Inside its window but never started: paused.
{
    my $job = {
        name      => 'never-started.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        cron      => '* * * * *',
        indicator => {},
    };
    is( _synced_status($job), 'paused',
        'cron collector that has not actually started shows paused' );
}

# Inside its window and actually running: the normal indicator the
# run produced is kept, exactly as today.
{
    my $job = {
        name      => 'running.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        cron      => '* * * * *',
        indicator => {},
    };
    my $result = $runner->run_once($job);
    is( $result->{exit_code}, 0, 'running collector job runs' );
    my $after_run = $ind->get_indicator('running.collector');
    is( $after_run->{status}, 'ok', 'the run leaves its normal indicator' );
    is( _synced_status($job), 'ok',
        'cron collector running inside its window keeps its normal indicator' );
}

# The ruling is cron-only: a collector on any other schedule that
# has never started keeps today's behaviour and is not paused.
{
    my $job = {
        name      => 'interval.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        interval  => 60,
        indicator => {},
    };
    isnt( _synced_status($job), 'paused',
        'non-cron collector is never forced to paused by this rule' );
}

# R624 (Q review 6195688081 on PR 153): the helper guards a
# missing indicator explicitly. A disabled collector gets no
# indicator record from a sync, so get_indicator returns undef
# for it (measured directly against the store), and the helper
# returns undef for it by its guard, so an assertion on the case
# fails cleanly naming what is absent. Measured honestly: on this
# Perl the unguarded read already returned undef for the missing
# record - reading a key of an undefined value is not fatal - so
# this case is a regression guard for the contract, not a
# red-first pin; the guard makes the behaviour deliberate instead
# of a side effect of the dereference. The case runs against its
# own fresh store: on the shared store above, earlier syncs leave
# the name resolvable, and the absence this case pins is only
# real where nothing has ever been recorded for the name.
{
    my $fresh_home = tempdir( CLEANUP => 1 );
    my $fresh_paths = Developer::Dashboard::PathRegistry->new(
        home            => $fresh_home,
        workspace_roots => [ File::Spec->catdir( $fresh_home, 'workspace' ) ],
    );
    my $fresh_ind = Developer::Dashboard::IndicatorStore->new( paths => $fresh_paths );
    my $job = {
        name      => 'disabled.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        cron      => '* * * * *',
        indicator => {},
        disable   => 1,
    };
    is( _synced_status( $job, $fresh_ind ), undef,
        'a collector with no indicator recorded reads as undef through the guard' );
}

# Two-cycle guards (R636). Q's re-review 6196961618 claimed the
# $started predicate in _collector_sync_plan makes 'paused'
# self-perpetuating across a window reopen, because a 'paused'
# record satisfies the predicate. The mechanism is real and the
# consequence does not reproduce, verified by probe before these
# guards were written: a never-run collector's retained 'paused'
# is the contract-correct value (it has not actually started),
# and a run-produced status is protected from the forced-paused
# override by the write path's preserve machinery. These cycles
# lock both behaviours; they pass today and are guards, not
# red-first pins.
{
    my $job = {
        name      => 'reopen.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        cron      => "$outside_minute * * * *",
        indicator => {},
    };
    is( _synced_status($job), 'paused',
        'never-run collector is paused outside its window (cycle one)' );
    $job->{cron} = '* * * * *';
    is( _synced_status($job), 'paused',
        'never-run collector stays paused when its window reopens - it still has not started' );
}
{
    my $job = {
        name      => 'ranbefore.collector',
        command   => q{perl -e 'print 1'},
        cwd       => 'home',
        cron      => '* * * * *',
        indicator => {},
    };
    my $result = $runner->run_once($job);
    is( $result->{exit_code}, 0, 'ran-before collector job runs' );
    is( _synced_status($job), 'ok',
        'ran-before collector keeps ok inside its window' );
    $job->{cron} = "$outside_minute * * * *";
    is( _synced_status($job), 'ok',
        'ran-before collector keeps its run-produced ok through a closed window - the forced pause does not displace it' );
    $job->{cron} = '* * * * *';
    is( _synced_status($job), 'ok',
        'ran-before collector still shows ok when its window reopens' );
}

done_testing();

__END__

=head1 NAME

t/1018-cron-paused-indicator.t - pins the cron collector paused indicator (R603)

=head1 PURPOSE

Pins Michael's item 57 feature: a cron-scheduled collector's
indicator reads paused when the collector is outside its running
window or has not actually started, and keeps its normal
indicator while running inside its window.

=head1 WHY IT EXISTS

IndicatorStore::sync_collectors builds each collector's
indicator candidate with the existing status or 'missing';
nothing sets 'paused' for a cron collector, so a collector that
is merely waiting for its window, or was never started, looks
the same as any other. This file fails on exactly that until the
sync honours the rule.

=head1 WHEN TO USE

Run it when changing IndicatorStore sync, the collector
indicator candidate, or cron schedule handling.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1018-cron-paused-indicator.t

=head1 WHAT USES IT

The R603 TDD cycle: Faye's pin first, Robin's implementation
against it, then the five-leg Jenkins proof.

=head1 EXAMPLES

The outside.collector job builds its cron minute half an hour
ahead of the run moment, so it is outside its window on any leg
at any time of day; '* * * * *' is always inside its window.

=head1 EXPECTED STATE

On current master the two paused assertions fail (the synced
status is 'missing') and the running and non-cron controls pass.
Once the sync sets paused for the two ruled cases, the file
passes in full on every leg.

=cut
