use strict;
use warnings;

# t/1013-collector-indicator-status.t
#
# Item 30 (Michael's feature, queued behind items 29 and 28): the
# collector status indicator shows ORANGE while a worker is running,
# GREEN when the run finishes well (exit 0), and RED when it finishes
# badly (non-zero exit or timeout).
#
# Where the indicator lives: each collector with an indicator block
# carries a record in the IndicatorStore, and every dashboard surface
# (page header, prompt) renders that record's status through the
# store's icon resolution (page_header_items). Today
# CollectorRunner::run_once writes the indicator only AFTER the run,
# with status ok or error, so during a run the indicator still shows
# whatever the last finished run left (or missing), and the icon
# resolution has no orange at all: its two groups are ok (a green
# check entity) and error (a siren entity). The page status icon
# vocabulary this codebase already uses for stored icons is the
# circle family - green circle &#x1F7E2; and red circle &#x1F534;
# (see _is_legacy_core_docker_indicator in IndicatorStore.pm) - so
# the pins below read the three states in that family, with orange
# circle &#x1F7E0; for running.
#
# The pins sit at the store layer, the data every surface renders
# from:
# - while a worker is on a run, the collector's indicator status is
#   'running' and its page icon is the orange circle;
# - when the run finishes with exit 0, the status is 'ok' and the
#   page icon is the green circle;
# - when the run finishes non-zero, or times out, the status is
#   'error' and the page icon is the red circle.
#
# The running fixture starts the collector's loop through the
# runner's own loop machinery (start_loop, the same launch the
# supervisor uses) with a 12-second job on a long interval, and
# polls the store from the parent, so the running state is
# observed while the worker is genuinely mid-run, not simulated.

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths      = Developer::Dashboard::PathRegistry->new;
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner     = Developer::Dashboard::CollectorRunner->new(
    collectors => $collectors,
    files      => $files,
    indicators => $indicators,
    paths      => $paths,
);

sub _stored_status {
    my ($indicator_name) = @_;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $record = eval { $store->get_indicator($indicator_name) } || {};
    return $record->{status};
}

sub _page_icon {
    my ($indicator_name) = @_;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my ($item) = grep { $_->{prog} eq $indicator_name } $store->page_header_items;
    return $item ? $item->{status} : undef;
}

# Fixture 1 and 2: one collector's lifecycle - orange while its
# worker is running, green when the run finishes well. The run is
# launched through the runner's own loop machinery (start_loop,
# the launch the supervisor uses; t/246 forbids a bare fork in a
# test file), on a long interval so the loop runs the job once
# and then idles until the fixture stops it.
{
    my $job = {
        name      => 'worker.collector',
        command   => 'perl -e "sleep 12"',
        cwd       => $home,
        interval  => 3600,
        indicator => { name => 'worker-ind' },
    };
    $runner->start_loop($job);
    my $seen_running = 0;
    my $icon_while_running;
    for my $attempt ( 1 .. 30 ) {
        if ( ( _stored_status('worker-ind') || '' ) eq 'running' ) {
            $seen_running       = 1;
            $icon_while_running = _page_icon('worker-ind');
            last;
        }
        sleep 1;
    }
    ok( $seen_running, 'collector indicator status is running while its worker is on a run' );
    is( $icon_while_running, '&#x1F7E0;', 'collector indicator shows the orange circle while its worker is running' );
    my $finished = 0;
    for my $attempt ( 1 .. 30 ) {
        if ( ( _stored_status('worker-ind') || '' ) eq 'ok' ) { $finished = 1; last; }
        sleep 1;
    }
    $runner->stop_loop('worker.collector');
    is( _stored_status('worker-ind'), 'ok', 'collector indicator status is ok after a run that exits 0' );
    is( _page_icon('worker-ind'), '&#x1F7E2;', 'collector indicator shows the green circle after a run that exits 0' );
}

# Fixture 3: a run that finishes badly (non-zero exit) shows red.
{
    $runner->run_once(
        {
            name      => 'bad.collector',
            command   => 'perl -e "exit 3"',
            cwd       => $home,
            indicator => { name => 'bad-ind' },
        }
    );
    is( _stored_status('bad-ind'), 'error', 'collector indicator status is error after a run that exits non-zero' );
    is( _page_icon('bad-ind'), '&#x1F534;', 'collector indicator shows the red circle after a run that exits non-zero' );
}

# Fixture 4: a run that times out finishes badly and shows red.
{
    my $result = $runner->run_once(
        {
            name      => 'slow.collector',
            command   => 'perl -e "sleep 30"',
            cwd       => $home,
            timeout   => 1,
            indicator => { name => 'slow-ind' },
        }
    );
    ok( $result->{timed_out}, 'the slow fixture run really timed out' );
    is( _stored_status('slow-ind'), 'error', 'collector indicator status is error after a run that times out' );
    is( _page_icon('slow-ind'), '&#x1F534;', 'collector indicator shows the red circle after a run that times out' );
}

done_testing();

__END__

=head1 NAME

t/1013-collector-indicator-status.t - the collector status indicator
colour contract (item 30): orange while running, green on a good
finish, red on a bad finish.

=head1 PURPOSE

Michael's item 30: the collector list status indicator shows orange
while a worker is running, green when the run finishes well (exit
0), and red when it finishes badly (non-zero exit or timeout). This
file pins that contract at the IndicatorStore layer - the stored
status and the page icon every dashboard surface renders from - for
the three states, driven through the real CollectorRunner::run_once
path the loop worker uses.

=head1 WHY IT EXISTS

Before this file, nothing pinned the indicator's running state at
all: run_once wrote the indicator only after a run finished, so a
collector mid-run kept showing its previous state, and the icon
resolution had no orange. The finished-good and finished-bad states
existed as statuses (ok and error) but rendered as a green check and
a siren, not the green and red circles Michael's rule names and the
codebase's stored page icons already use. Writing these tests first
gives the implementation a failing target for each of the three
states.

=head1 WHEN TO USE

Run this file when changing CollectorRunner's indicator writes,
IndicatorStore's status icon resolution, or anything that changes
what a collector's indicator shows during or after a run. It is part
of the standard test suite and runs wherever t/ runs.

=head1 HOW TO USE

Run it like any other test file:

    prove -Ilib t/1013-collector-indicator-status.t

The fixtures build an isolated home in a temporary directory, so
the file is safe to run anywhere. The running fixture starts the
collector's loop through the runner's own loop machinery with a
12-second job; the parent polls the store once a second for up to
30 seconds, so the file takes roughly 15 seconds plus the
1-second timeout fixture.

=head1 WHAT USES IT

Nothing in the product code uses this file. The test suite (t/15's
documentation gate included) reads it, and the item 30 work is
reviewed against it: the implementation is done when this file
passes without its assertions changing.

=head1 EXAMPLES

A collector whose worker is mid-run:

    status 'running', page icon '&#x1F7E0;' (orange circle)

The same collector after its run exits 0:

    status 'ok', page icon '&#x1F7E2;' (green circle)

A collector whose run exits 3, or times out:

    status 'error', page icon '&#x1F534;' (red circle)

=head1 EXPECTED STATE

On the head this file was written against (master c882d920, the
PR #123 merge), the file is RED: the running status is never
written, and the ok and error states resolve to the check and siren
entities rather than the green and red circles. When item 30 is
implemented, all assertions pass and the file is GREEN.

=cut
