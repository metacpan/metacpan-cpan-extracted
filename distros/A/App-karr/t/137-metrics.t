#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();

##############################################################################
# t/137-metrics.t
{
package P_137_metrics;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );
use Time::Piece;

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Metrics;

# karr board ticket #126: `karr metrics` -- throughput, lead/cycle time, flow
# efficiency and aging work items, the last kanban-md parity gap.
#
# What these tests pin down is not "the command prints something" but the
# decisions the ticket asked to be made rather than assumed:
#
#   * which stamps define lead versus cycle time (created->completed vs
#     started->completed, kanban-md's split, so the numbers compare between the
#     two tools);
#   * what flow efficiency divides by -- karr's one deliberate departure: the
#     lead time of the same tasks the cycle time was measured over, so a
#     completed card with no start cannot push the ratio above 100%;
#   * which stamps are trustworthy enough to measure with at all: a `started`
#     that precedes its own card is a pre-#68 bare date, not a start time, and
#     counting one is how the first run of this command against karr's own
#     board reported 107.3% flow efficiency;
#   * that "terminal" comes from the board's config and not from a hardcoded
#     `done`, which is what tickets #67/#98/#101 cost to establish;
#   * that a card missing from a figure is reported rather than dropped
#     silently -- a metrics command that quietly under-counts is worse than one
#     that refuses to answer.
#
# Every test runs against its own temp repository; none of them touches the
# developer's board.

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo );
    system( 'git', '-C', $repo, 'config', 'user.email', 'me@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Me' );
    return $repo;
}

# A board with a config ref (so require_local_board is satisfied) and whatever
# statuses the caller wants -- the default list unless overridden.
sub _board {
    my (%args) = @_;
    my $repo = _init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config',
        Dump( { version => 1, board => { name => 'T' },
                statuses => $args{statuses} || [qw( backlog todo in-progress review done )] } ) );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );
    return App::karr::BoardStore->new( git => $git );
}

sub _add_task {
    my ( $store, %fields ) = @_;
    $store->save_task( App::karr::Task->new( class => 'standard', %fields ) );
}

sub _run {
    my ( $store, %opt ) = @_;
    my $cmd = App::karr::Cmd::Metrics->new(
        store => $store, git => $store->git, role => 'user', %opt );
    my $out;
    my $err = do {
        local $@;
        eval {
            local *STDOUT;
            open STDOUT, '>:encoding(UTF-8)', \$out or die $!;
            $cmd->execute( [], [] );
        };
        $@;
    };
    return ( $err, defined $out ? $out : '' );
}

sub _json {
    my ( $store, %opt ) = @_;
    my ( $err, $out ) = _run( $store, json => 1, %opt );
    is( $err, '', 'metrics --json executes cleanly' ) or diag("died with: $err");
    return decode_json($out);
}

my $NOW = gmtime;

# An RFC3339 stamp in karr's own shape, $hours_ago before this test started.
sub _ago {
    my ($hours_ago) = @_;
    return ( $NOW - $hours_ago * 3600 )->datetime . 'Z';
}

subtest 'throughput counts completions inside the fixed 7d and 30d windows' => sub {
    my $store = _board();
    _add_task( $store, id => 1, title => 'Two days ago', status => 'done',
        created => _ago( 24 * 5 ), started => _ago( 24 * 3 ), completed => _ago( 24 * 2 ) );
    _add_task( $store, id => 2, title => 'Ten days ago', status => 'done',
        created => _ago( 24 * 20 ), started => _ago( 24 * 12 ), completed => _ago( 24 * 10 ) );
    _add_task( $store, id => 3, title => 'Forty days ago', status => 'done',
        created => _ago( 24 * 50 ), started => _ago( 24 * 45 ), completed => _ago( 24 * 40 ) );
    _add_task( $store, id => 4, title => 'Not finished', status => 'todo',
        created => _ago( 24 * 2 ) );

    my $m = _json($store);
    is( $m->{throughput_7d},  1, 'only the two-day-old completion is inside 7d' );
    is( $m->{throughput_30d}, 2, 'the ten-day-old one joins it inside 30d' );
    is( $m->{lead_samples},   3, 'all three completions feed the lead average' );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^Throughput 7d:\s+1 task$/m,  'the default render says 1 task, not "1 tasks"' );
    like( $text, qr/^Throughput 30d:\s+2 tasks$/m, 'and pluralizes the other' );
};

subtest 'lead time is created->completed, cycle time is started->completed' => sub {
    my $store = _board();
    # 10 days from creation to completion, of which the last 24 hours were
    # spent actually working on it.
    _add_task( $store, id => 1, title => 'Slow queue, fast work', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my $m = _json($store);
    cmp_ok( abs( $m->{avg_lead_time_hours} - 240 ), '<', 0.05,
        'lead time spans the whole life of the card (240h), queue time included' );
    cmp_ok( abs( $m->{avg_cycle_time_hours} - 24 ), '<', 0.05,
        'cycle time spans only the part after it was started (24h)' );
    cmp_ok( abs( $m->{flow_efficiency} - 0.1 ), '<', 0.001,
        'flow efficiency is the cycle share of the lead time' );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^Avg lead time:\s+10d 0h \(over 1 task\)$/m,
        'the human render carries the sample count with the average' );
    like( $text, qr/^Avg cycle time:\s+1d 0h \(over 1 task\)$/m, 'for both averages' );
    like( $text, qr/^Flow efficiency:\s+10\.0%$/m, 'and the efficiency as a percentage' );
};

subtest 'flow efficiency divides by the lead time of the tasks it measured' => sub {
    # The kanban-md arithmetic -- avg_cycle / avg_lead -- takes its two averages
    # over different populations when a completed card carries no start, and
    # then reports an efficiency that can exceed 100%. Here: cycle avg is 24h
    # (one card), lead avg is (240 + 2)/2 = 121h, so its ratio would be 19.8%
    # for a board on which the only measured card spent 10% of its life being
    # worked on. karr pairs the two, so the second card changes the averages
    # without corrupting the ratio.
    my $store = _board();
    _add_task( $store, id => 1, title => 'Measured', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );
    _add_task( $store, id => 2, title => 'Imported, never started', status => 'done',
        created => _ago( 2 ), completed => _ago( 0 ) );

    my $m = _json($store);
    is( $m->{lead_samples},  2, 'both completed cards feed the lead average' );
    is( $m->{cycle_samples}, 1, 'only the one with a start feeds the cycle average' );
    cmp_ok( abs( $m->{avg_lead_time_hours} - 121 ), '<', 0.05,
        'the lead average is taken over both, as in kanban-md' );
    cmp_ok( abs( $m->{flow_efficiency} - 0.1 ), '<', 0.001,
        'but the efficiency stays the paired ratio (10%), not 24/121' );
    cmp_ok( $m->{flow_efficiency}, '<=', 1, 'and can never exceed 100%' );
};

subtest 'aging work items: started, still open, oldest first' => sub {
    my $store = _board();
    _add_task( $store, id => 1, title => 'Young', status => 'in-progress',
        created => _ago( 24 * 3 ), started => _ago( 5 ) );
    _add_task( $store, id => 2, title => 'Old', status => 'review',
        created => _ago( 24 * 9 ), started => _ago( 24 * 8 ) );
    _add_task( $store, id => 3, title => 'Never started', status => 'todo',
        created => _ago( 24 * 4 ) );
    _add_task( $store, id => 4, title => 'Finished', status => 'done',
        created => _ago( 24 * 4 ), started => _ago( 24 * 3 ), completed => _ago( 24 * 2 ) );

    my $m = _json($store);
    is( scalar @{ $m->{aging_items} }, 2,
        'only the two started-but-open cards age' );
    is_deeply( [ map { $_->{id} } @{ $m->{aging_items} } ], [ 2, 1 ],
        'oldest first -- refs come back unordered, so the sort is the command\'s job' );
    cmp_ok( abs( $m->{aging_items}[0]{age_hours} - 192 ), '<', 0.05,
        'the age is measured from `started`, not from `created`' );
    is( $m->{aging_items}[0]{status}, 'review', 'each item carries its status' );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^- 2 \| Old \| review \| age:8d 0h$/m,
        'rendered in the `- id | title | meta` line shape `karr board` uses' );

    my ( undef, $compact ) = _run( $store, compact => 1 );
    like( $compact, qr/^Aging: #2 \[review\] Old \(8d 0h\)$/m,
        'and in kanban-md\'s shape under --compact' );
    like( $compact, qr/^Throughput: 1\/7d 1\/30d \| Lead: /m,
        'whose first line is the one-line summary' );
};

subtest 'terminal statuses come from the board config, not from a literal "done"' => sub {
    # The #67/#98/#101 rule: a board imported from kanban-md can end in
    # `shipped`, and a card parked there is finished work -- not work that has
    # been aging since the day it started.
    my $store = _board( statuses => [qw( backlog todo in-progress shipped )] );
    _add_task( $store, id => 1, title => 'Shipped, no completion stamp',
        status => 'shipped', created => _ago( 24 * 9 ), started => _ago( 24 * 8 ) );
    _add_task( $store, id => 2, title => 'Really in flight', status => 'in-progress',
        created => _ago( 24 * 2 ), started => _ago( 24 ) );

    my $m = _json($store);
    is_deeply( [ map { $_->{id} } @{ $m->{aging_items} } ], [2],
        'the card in the board\'s own terminal column does not age' );
};

subtest 'archived work is out of every figure' => sub {
    my $store = _board();
    _add_task( $store, id => 1, title => 'Archived', status => 'archived',
        created => _ago( 24 * 3 ), started => _ago( 24 * 2 ), completed => _ago( 24 ) );

    my $m = _json($store);
    is( $m->{throughput_7d}, 0, 'an archived completion is not throughput' );
    is( $m->{lead_samples},  0, 'nor a lead-time sample' );
    ok( !exists $m->{avg_lead_time_hours},
        'an average with no samples is omitted rather than reported as 0' );
    is_deeply( $m->{aging_items}, [],
        'aging_items is always present, as an empty array when nothing ages' );
};

subtest '--since narrows the completions but leaves the aging list alone' => sub {
    my $store = _board();
    _add_task( $store, id => 1, title => 'Old completion', status => 'done',
        created => _ago( 24 * 40 ), started => _ago( 24 * 35 ), completed => _ago( 24 * 30 ) );
    _add_task( $store, id => 2, title => 'Recent completion', status => 'done',
        created => _ago( 24 * 3 ), started => _ago( 24 * 2 ), completed => _ago( 24 ) );
    _add_task( $store, id => 3, title => 'In flight', status => 'in-progress',
        created => _ago( 24 * 20 ), started => _ago( 24 * 15 ) );

    my $cutoff = ( $NOW - 10 * 24 * 3600 )->strftime('%Y-%m-%d');
    my $m = _json( $store, since => $cutoff );
    is( $m->{lead_samples}, 1, 'the completion older than --since is dropped' );
    is_deeply( [ map { $_->{id} } @{ $m->{aging_items} } ], [3],
        'the card that was started long before it is not, because it never completed' );
};

subtest '--since must be a real calendar date, and says so as a usage error' => sub {
    my $store = _board();
    for my $bad ( 'yesterday', '2026-02-30' ) {
        my ( $err, undef ) = _run( $store, since => $bad );
        like( $err, qr/^Usage error: invalid --since date "\Q$bad\E"/,
            "--since $bad is refused as a usage error (exit 2), naming the option" );
    }
};

subtest 'an empty board says so instead of printing a page of zeroes' => sub {
    my $store = _board();
    my ( $err, $text ) = _run($store);
    is( $err, '', 'metrics on an empty board is not an error' ) or diag("died with: $err");
    like( $text, qr/^Avg lead time:\s+--$/m, 'an average with no data is --, not 0h 0m' );
    like( $text, qr/^Flow efficiency:\s+--$/m, 'and so is the efficiency' );
    like( $text, qr/Nothing to measure yet/,
        'and the render says why every figure is blank' );

    my $m = _json($store);
    is( $m->{throughput_7d}, 0, 'the JSON payload still carries the real zero' );
    ok( !exists $m->{flow_efficiency}, 'and omits the metrics it could not compute' );
};

subtest 'stamps karr did not write: kanban-md offsets, and a legacy bare date' => sub {
    my $store = _board();
    # kanban-md writes Go's RFC3339Nano off the local clock: fraction and a
    # numeric offset. Read as UTC (offset ignored) this card's cycle time would
    # be two hours out.
    my $started_local   = ( $NOW - 26 * 3600 + 2 * 3600 )->datetime . '.449764553+02:00';
    my $completed_local = ( $NOW - 2 * 3600 + 2 * 3600 )->datetime . '.113000000+02:00';
    _add_task( $store, id => 1, title => 'From kanban-md', status => 'done',
        created   => ( $NOW - 24 * 3600 * 2 )->datetime . 'Z',
        started   => $started_local,
        completed => $completed_local );
    # A karr `started` from before ticket #68, when it was stamped as a bare
    # date.
    _add_task( $store, id => 2, title => 'Pre-0.403 board', status => 'in-progress',
        created => _ago( 24 * 4 ),
        started => ( $NOW - 24 * 3600 * 2 )->strftime('%Y-%m-%d') );

    my $m = _json($store);
    is( $m->{unusable_timestamps}, 0, 'both shapes are understood' );
    cmp_ok( abs( $m->{avg_cycle_time_hours} - 24 ), '<', 0.05,
        'the +02:00 offset is honoured, not read as UTC' );
    is( scalar @{ $m->{aging_items} }, 1, 'the bare-date start still ages a card' );
    cmp_ok( $m->{aging_items}[0]{age_hours}, '>', 24,
        'from midnight of that date' );
};

subtest 'a timestamp karr cannot read is reported, never silently dropped' => sub {
    my $store = _board();
    _add_task( $store, id => 1, title => 'Hand-edited', status => 'done',
        created => _ago( 24 * 3 ), started => _ago( 24 * 2 ), completed => 'last tuesday' );
    _add_task( $store, id => 2, title => 'Fine', status => 'done',
        created => _ago( 24 * 2 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my $m = _json($store);
    is( $m->{unusable_timestamps}, 1, 'the card with the unreadable stamp is counted' );
    is( $m->{lead_samples}, 1, 'and left out of the averages' );
    is_deeply( $m->{aging_items}, [],
        'but not reported as aging: it is finished work, not work in flight' );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^Note: 1 task carries a timestamp karr could not use/m,
        'the human render names what was left out' );
};

subtest 'a start that precedes its own card contributes no cycle time' => sub {
    # Found by running this command against karr's own board: it reported a
    # flow efficiency of 107.3%, which describes nothing. karr wrote `started`
    # as a bare date until ticket #68, and a bare date reads as midnight -- so a
    # ticket filed at 15:49 and picked up the same afternoon carries a start six
    # hours before it existed, and its "cycle time" exceeds its lead time. 75 of
    # the 116 finished tickets on karr's own board carry such a stamp.
    my $store = _board();
    my $day = ( $NOW - 24 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Filed and picked up the same day',
        status => 'done',
        created => "${day}T15:49:02Z", started => $day,
        completed => "${day}T18:00:00Z" );
    _add_task( $store, id => 2, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );
    _add_task( $store, id => 3, title => 'Still in flight', status => 'in-progress',
        created => "${day}T15:49:02Z", started => $day );

    my $m = _json($store);
    is( $m->{lead_samples}, 2,
        'the card still has a lead time -- created and completed are both sound' );
    is( $m->{cycle_samples}, 1, 'but contributes no cycle time' );
    cmp_ok( abs( $m->{flow_efficiency} - 0.1 ), '<', 0.001,
        'so the efficiency is the sound card\'s 10%, not something over 100%' );
    is( $m->{unusable_timestamps}, 2, 'both impossible starts are counted' );
    is_deeply( [ map { $_->{id} } @{ $m->{aging_items} } ], [3],
        'and the open one still ages: a bare-date start is precise enough for that' );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^Note: 2 tasks carry a timestamp karr could not use/m,
        'the note says how many cards the averages left out' );
    like( $text, qr/start that precedes the card's own creation/,
        'and why, so the number is not just smaller than expected' );
};

subtest 'a repository with no board refuses instead of reporting zeroes' => sub {
    my $repo  = _init_repo();
    my $git   = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );
    my ( $err, undef ) = _run($store);
    like( $err, qr/^No karr board in this repository/,
        'the #135 refusal applies here too -- "throughput 0" would read as a board that shipped nothing' );
};
}

##############################################################################
# t/141-metrics-cycle-order.t
{
package P_141_metrics_cycle_order;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );
use Time::Piece;

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Metrics;

# karr board ticket #140: the ordering guard `karr metrics` applies to cycle
# time, and what `unusable_timestamps` means once it is there.
#
# t/137-metrics.t pins the first guard -- a `started` that precedes its own
# card's `created` measures nothing, so it contributes no cycle time and is
# counted as unusable. That guard stopped guarding when `karr repair` learned to
# clamp such a start up to `created` (ticket #138): after the clamp
# `started >= $created` holds by construction on every card it touched, so the
# check excludes nothing -- while the same pre-#68 karr also wrote `completed`
# as a bare date, which reads as midnight and now falls *below* the clamped
# start. On karr's own board that was 42 negative samples out of 117, an average
# cycle time of 16 minutes, and `unusable_timestamps` reporting 0: the figure
# whose whole job is to say what is missing from the averages, saying nothing.
#
# So the cycle time carries a second ordering check of its own -- a cycle time
# may not be negative -- counted into `unusable_timestamps` exactly the way the
# start check is, so the note keeps naming what was left out.
#
# What this file pins, beyond "the number moved":
#
#   * the excluded card still contributes its lead time, negative and visible.
#     Whether lead time gets a symmetric guard is ticket #139's decision, and
#     this test is here so that decision has to be taken rather than drifted
#     into;
#   * `unusable_timestamps` counts cards, not stamps: a card with two ordering
#     faults counts once;
#   * `completed == started` is measurable, not impossible -- karr stamps both
#     at the same instant for a card dragged straight into a terminal status,
#     and a zero cycle time is a real measurement of that;
#   * the JSON count and the human note state the same figure.
#
# Every test runs against its own temp repository; none of them touches the
# developer's board.

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo );
    system( 'git', '-C', $repo, 'config', 'user.email', 'me@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Me' );
    return $repo;
}

sub _board {
    my $repo = _init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config',
        Dump( { version => 1, board => { name => 'T' },
                statuses => [qw( backlog todo in-progress review done )] } ) );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );
    return App::karr::BoardStore->new( git => $git );
}

sub _add_task {
    my ( $store, %fields ) = @_;
    $store->save_task( App::karr::Task->new( class => 'standard', %fields ) );
}

sub _run {
    my ( $store, %opt ) = @_;
    my $cmd = App::karr::Cmd::Metrics->new(
        store => $store, git => $store->git, role => 'user', %opt );
    my $out;
    my $err = do {
        local $@;
        eval {
            local *STDOUT;
            open STDOUT, '>:encoding(UTF-8)', \$out or die $!;
            $cmd->execute( [], [] );
        };
        $@;
    };
    return ( $err, defined $out ? $out : '' );
}

sub _json {
    my ( $store, %opt ) = @_;
    my ( $err, $out ) = _run( $store, json => 1, %opt );
    is( $err, '', 'metrics --json executes cleanly' ) or diag("died with: $err");
    return decode_json($out);
}

my $NOW = gmtime;

sub _ago {
    my ($hours_ago) = @_;
    return ( $NOW - $hours_ago * 3600 )->datetime . 'Z';
}

subtest 'a completion that precedes its start contributes no cycle time' => sub {
    my $store = _board();
    # The shape `karr repair` leaves behind on a pre-#68 board: the start was a
    # bare date, has been clamped up to `created`, and the completion is still
    # the bare date it always was -- midnight of a day that ended before the
    # card was even filed. Counted, it is a cycle time of about -16 hours.
    my $day = ( $NOW - 24 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Clamped start over a bare completion',
        status  => 'done',
        created => "${day}T15:49:02Z",
        started => "${day}T15:49:02Z",
        completed => $day );
    # 10 days queued, 1 day worked: the same sound card t/137-metrics.t uses.
    _add_task( $store, id => 2, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my $m = _json($store);
    is( $m->{cycle_samples}, 1,
        'only the sound card feeds the cycle average -- a cycle time may not be negative' );
    cmp_ok( abs( $m->{avg_cycle_time_hours} - 24 ), '<', 0.05,
        'so the average is the sound card\'s 24h, not the 4h the two of them average to' );
    is( $m->{unusable_timestamps}, 1,
        'and the excluded card is counted, not dropped silently' );
    cmp_ok( abs( $m->{flow_efficiency} - 0.1 ), '<', 0.001,
        'the efficiency is the sound card\'s 10%, over its own lead time' );

    # Ticket #139's boundary, pinned rather than assumed: the lead time of the
    # excluded card is still computed, and is still allowed to be impossible.
    is( $m->{lead_samples}, 2,
        'the card still contributes a lead time -- `created` and `completed` both parse' );
    cmp_ok( $m->{avg_lead_time_hours}, '<', 240,
        'and that lead time is negative, left visible rather than clamped (ticket #139)' );
};

subtest 'the note and the JSON count say the same thing' => sub {
    my $store = _board();
    my $day = ( $NOW - 24 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Completion below its start', status => 'done',
        created => "${day}T15:49:02Z", started => "${day}T15:49:02Z", completed => $day );
    _add_task( $store, id => 2, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^Avg cycle time:\s+1d 0h \(over 1 task\)$/m,
        'the human render states the sample count the exclusion left' );
    like( $text, qr/^Note: 1 task carries a timestamp karr could not use/m,
        'and names the card that is missing from it' );
    like( $text, qr/completion that\n\s*precedes that start/,
        'the note says which fault, so the reader can go and look at the card' );

    my ( undef, $compact ) = _run( $store, compact => 1 );
    like( $compact, qr/^Note: 1 task carries a timestamp karr could not use/m,
        'the compact rendering carries the same note' );

    my $m = _json($store);
    is( $m->{unusable_timestamps}, 1,
        'and --json reports the same figure the note states' );
};

subtest 'unusable_timestamps counts cards, not stamps' => sub {
    my $store = _board();
    # Two ordering faults on one card: a start below its own creation (the
    # pre-clamp shape) and a completion below that start.
    my $day = ( $NOW - 24 * 3600 )->strftime('%Y-%m-%d');
    my $earlier = ( $NOW - 48 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Both stamps out of order', status => 'done',
        created => "${day}T15:49:02Z", started => $day, completed => $earlier );

    my $m = _json($store);
    is( $m->{unusable_timestamps}, 1,
        'a card carrying two faults is one card missing from the averages, counted once' );
    is( $m->{cycle_samples}, 0, 'and contributes no cycle time' );
};

subtest 'a card finished the instant it started is measurable, not impossible' => sub {
    # karr stamps `started` and `completed` together for a card dragged straight
    # into a terminal status (App::karr::Task::update_timestamps). Its cycle time
    # is zero, and zero is a measurement -- the guard is `completed >= started`
    # for exactly this reason.
    my $store = _board();
    my $moment = _ago( 24 );
    _add_task( $store, id => 1, title => 'Straight to done', status => 'done',
        created => _ago( 24 * 3 ), started => $moment, completed => $moment );

    my $m = _json($store);
    is( $m->{cycle_samples}, 1, 'the card feeds the cycle average' );
    is( $m->{avg_cycle_time_hours}, 0, 'with a cycle time of zero' );
    is( $m->{unusable_timestamps}, 0, 'and nothing about it is unusable' );
    is( $m->{flow_efficiency}, 0,
        'a flow efficiency of 0% -- all queue, no work time' );

    my ( undef, $text ) = _run($store);
    unlike( $text, qr/^Note:/m, 'so the render carries no note' );
};

subtest 'a card with no start at all is still not counted as unusable' => sub {
    # The pre-existing rule, kept: a missing stamp is not an unusable one. The
    # per-average sample counts are what say the card was not measured.
    my $store = _board();
    _add_task( $store, id => 1, title => 'Imported, never started', status => 'done',
        created => _ago( 24 * 2 ), completed => _ago( 0 ) );

    my $m = _json($store);
    is( $m->{unusable_timestamps}, 0, 'nothing on the card is unusable' );
    is( $m->{lead_samples},  1, 'it has a lead time' );
    is( $m->{cycle_samples}, 0, 'and no cycle time, which the sample counts state' );
};
}

##############################################################################
# t/143-metrics-negative-lead.t
{
package P_143_metrics_negative_lead;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );
use Time::Piece;

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Metrics;

# karr board ticket #139: what `karr metrics` does about a `completed` stamp
# that precedes its own card's `created`.
#
# The decision, taken on the ticket and pinned here so it cannot be drifted out
# of: no clamp, and no migration. `created` and `completed` are original data,
# unlike `started` -- which karr manufactured and `karr repair` rewrites (#138)
# -- so a negative lead time is real evidence of a bad completion, and every
# value it could be clamped to would be an invention: `created` is too early,
# `started` asserts a zero cycle time, and the end of the day a bare date bounds
# was never written down. The sample therefore stays in the lead average,
# negative, and the command's job is to make sure no reader mistakes the
# resulting figure for a measurement.
#
# So what this file pins is the *qualification*, not a correction:
#
#   * the negative sample is still in `lead_samples` and still moves
#     `avg_lead_time_hours` downward -- the t/141-metrics-cycle-order.t block below pins the boundary from the other
#     side (the cycle average excludes it), this one pins that lead does not;
#   * `negative_lead_samples` counts exactly those cards, is always present in
#     --json including as 0, and never exceeds `lead_samples`;
#   * it is *not* folded into `unusable_timestamps`, whose definition (#140) is
#     "cards missing from at least one average" -- these are missing from
#     nothing. The two counters stay distinct, and one card can be in both;
#   * the human and compact renderings both carry the note, and the note states
#     the same figure --json does.
#
# Every test runs against its own temp repository; none of them touches the
# developer's board.

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo );
    system( 'git', '-C', $repo, 'config', 'user.email', 'me@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Me' );
    return $repo;
}

sub _board {
    my $repo = _init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config',
        Dump( { version => 1, board => { name => 'T' },
                statuses => [qw( backlog todo in-progress review done )] } ) );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );
    return App::karr::BoardStore->new( git => $git );
}

sub _add_task {
    my ( $store, %fields ) = @_;
    $store->save_task( App::karr::Task->new( class => 'standard', %fields ) );
}

sub _run {
    my ( $store, %opt ) = @_;
    my $cmd = App::karr::Cmd::Metrics->new(
        store => $store, git => $store->git, role => 'user', %opt );
    my $out;
    my $err = do {
        local $@;
        eval {
            local *STDOUT;
            open STDOUT, '>:encoding(UTF-8)', \$out or die $!;
            $cmd->execute( [], [] );
        };
        $@;
    };
    return ( $err, defined $out ? $out : '' );
}

sub _json {
    my ( $store, %opt ) = @_;
    my ( $err, $out ) = _run( $store, json => 1, %opt );
    is( $err, '', 'metrics --json executes cleanly' ) or diag("died with: $err");
    return decode_json($out);
}

my $NOW = gmtime;

sub _ago {
    my ($hours_ago) = @_;
    return ( $NOW - $hours_ago * 3600 )->datetime . 'Z';
}

# The pre-#68 shape: a card filed at 15:49 and finished the same day, whose
# completion was written as a bare `YYYY-MM-DD` and so reads as the midnight
# *before* it was created. A lead time of about -16 hours.
sub _bare_date_completion {
    my ($store) = @_;
    my $day = ( $NOW - 24 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Bare-date completion', status => 'done',
        created => "${day}T15:49:02Z", started => "${day}T15:49:02Z",
        completed => $day );
    return;
}

subtest 'the impossible lead time stays in the average, unclamped' => sub {
    my $store = _board();
    _bare_date_completion($store);
    # 10 days queued, 1 day worked: the sound card the other metrics tests use.
    _add_task( $store, id => 2, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my $m = _json($store);
    is( $m->{lead_samples}, 2,
        'the impossible card is still a lead sample -- no clamp, no exclusion' );
    cmp_ok( $m->{avg_lead_time_hours}, '<', 240,
        'and it drags the average below the sound card\'s own 240h' );
    cmp_ok( $m->{avg_lead_time_hours}, '>', 100,
        'by roughly the -16h it really is, not by a value karr invented for it' );
    is( $m->{negative_lead_samples}, 1,
        'the sample is counted instead of corrected: that is the whole fix' );
    cmp_ok( $m->{negative_lead_samples}, '<=', $m->{lead_samples},
        'a negative lead sample is by definition also a lead sample' );
};

subtest 'negative lead samples are not unusable timestamps' => sub {
    # #140 defined `unusable_timestamps` as cards missing from at least one
    # average. A card excluded from the cycle average for its ordering is one;
    # a negative lead time is not, because it is missing from nothing. Folding
    # the two together would make the counter mean neither thing.
    my $store = _board();
    _bare_date_completion($store);

    my $m = _json($store);
    is( $m->{negative_lead_samples}, 1, 'the negative lead sample is counted' );
    is( $m->{unusable_timestamps}, 1,
        'and the same card is unusable for the cycle average -- one card, two counters' );
    is( $m->{cycle_samples}, 0, 'which is what it is missing from' );

    # The distinction the other way round: a card whose start is unreadable is
    # missing from the cycle average, but its lead time is sound.
    my $store2 = _board();
    _add_task( $store2, id => 1, title => 'Unreadable start', status => 'done',
        created => _ago( 48 ), started => 'yesterday', completed => _ago( 0 ) );

    my $m2 = _json($store2);
    is( $m2->{unusable_timestamps}, 1, 'unusable counts the unreadable start' );
    is( $m2->{negative_lead_samples}, 0,
        'and nothing is negative -- the counters do not track each other' );
};

subtest 'a card can be in both counters at once' => sub {
    # Unreadable `started` (missing from the cycle average) plus a completion
    # below its own creation (present in the lead average, and impossible).
    my $store = _board();
    my $day = ( $NOW - 24 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Both faults', status => 'done',
        created => "${day}T15:49:02Z", started => 'sometime', completed => $day );

    my $m = _json($store);
    is( $m->{unusable_timestamps},   1, 'counted as missing from the cycle average' );
    is( $m->{negative_lead_samples}, 1, 'and as an impossible sample inside the lead one' );
    is( $m->{lead_samples},  1, 'the lead average still has it' );
    is( $m->{cycle_samples}, 0, 'the cycle average does not' );
};

subtest 'the counter is always present, including as zero' => sub {
    # A consumer must be able to tell "no impossible samples" from "this karr
    # does not report them"; the averages are omitted when empty, the counts
    # never are.
    my $store = _board();
    _add_task( $store, id => 1, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my $m = _json($store);
    ok( exists $m->{negative_lead_samples}, 'the key is there on a clean board' );
    is( $m->{negative_lead_samples}, 0, 'reporting a real zero' );

    my $empty = _board();
    my $e = _json($empty);
    ok( exists $e->{negative_lead_samples}, 'and on a board with nothing on it' );
    is( $e->{negative_lead_samples}, 0, 'also zero' );
    ok( !exists $e->{avg_lead_time_hours},
        'while the average it qualifies is omitted, as before' );
};

subtest 'both renderings say it, and say the same number' => sub {
    my $store = _board();
    _bare_date_completion($store);
    _add_task( $store, id => 2, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my ( undef, $text ) = _run($store);
    like( $text, qr/^Note: 1 of the 2 lead times behind the average above is negative/m,
        'the default rendering states the count against the sample total' );
    like( $text, qr/Nothing is clamped/,
        'and says the figure was left alone rather than corrected' );
    like( $text, qr/finer than the data underneath it/,
        'and that an hour-precise average over day-granular stamps overstates itself' );
    like( $text, qr/Note: 1 of the 2 lead times.*?Note: 1 task carries a timestamp/s,
        'the lead caveat comes before the note about what was left out entirely' );

    my ( undef, $compact ) = _run( $store, compact => 1 );
    like( $compact, qr/^Note: 1 of the 2 lead times behind the average above is negative/m,
        'the compact rendering carries the caveat too -- brevity does not drop it' );
    like( $compact, qr/^Note: 1 task carries a timestamp karr could not use/m,
        'alongside the pre-existing one' );

    my $m = _json($store);
    is( $m->{negative_lead_samples}, 1, '--json reports the same figure the note states' );
};

subtest 'a clean board carries no lead note at all' => sub {
    my $store = _board();
    _add_task( $store, id => 1, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my ( undef, $text ) = _run($store);
    unlike( $text, qr/lead times behind the average/,
        'no caveat where there is nothing to caveat' );
    unlike( $text, qr/^Note:/m, 'and no note of any kind' );
};

subtest 'a lead time of exactly zero is a measurement, not a negative' => sub {
    # `created == completed` for a card filed and finished in the same second:
    # the guard is `< 0`, not `<= 0`, for the same reason the cycle guard is
    # `>=` -- zero is a real duration.
    my $store = _board();
    my $moment = _ago( 24 );
    _add_task( $store, id => 1, title => 'Filed and finished at once', status => 'done',
        created => $moment, started => $moment, completed => $moment );

    my $m = _json($store);
    is( $m->{lead_samples},           1, 'the card feeds the lead average' );
    is( $m->{avg_lead_time_hours},    0, 'with a lead time of zero' );
    is( $m->{negative_lead_samples},  0, 'and zero is not negative' );
    is( $m->{unusable_timestamps},    0, 'nor unusable' );
};

subtest '--since narrows the count with the population it counts over' => sub {
    # The counter has to be taken after the filter, like `unusable_timestamps`:
    # a card the caller asked to leave out must not be reported as one dragging
    # an average it is not in.
    my $store = _board();
    my $old_day = ( $NOW - 24 * 40 * 3600 )->strftime('%Y-%m-%d');
    _add_task( $store, id => 1, title => 'Old bare-date completion', status => 'done',
        created => "${old_day}T15:49:02Z", started => "${old_day}T15:49:02Z",
        completed => $old_day );
    _add_task( $store, id => 2, title => 'Sound stamps', status => 'done',
        created => _ago( 24 * 10 ), started => _ago( 24 ), completed => _ago( 0 ) );

    my $all = _json($store);
    is( $all->{negative_lead_samples}, 1, 'counted over the whole board' );

    my $since = ( $NOW - 24 * 20 * 3600 )->strftime('%Y-%m-%d');
    my $m = _json( $store, since => $since );
    is( $m->{lead_samples}, 1, 'the old card is out of the population' );
    is( $m->{negative_lead_samples}, 0,
        'and out of the count -- the caveat describes what was measured' );
};
}

done_testing;
