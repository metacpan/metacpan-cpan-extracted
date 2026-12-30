#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit qw( require_git_c );
require_git_c();

# The fleet namespace: chain storage, its sync, the mailbox and `plan`.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 189-foundation-chain-store.t
# =========================================================================
{
    package K402::T189;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_karr );
use Config;
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use POSIX ();
use Time::HiRes ();

use App::karr::Git;
use App::karr::Foundation::ChainStore;

# Ticket #189, work package 5 of the fleet-execution epic (#194): the chain and
# the run log are COORDINATION, so they live in git refs where every machine
# sees them, under refs/karr-foundation/*. Execution -- which agent command
# exists here, whether it currently works -- stayed local with #188 and does not
# appear anywhere below.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. A step names no agent. Naming one would tie shared state to a machine,
#      so the store refuses the key instead of ignoring it.
#   2. The chain is a DAG. Steps with no edge between them are ready at the
#      same time; the planner expresses parallelism by leaving edges out, and a
#      cycle is refused at write time rather than discovered as a chain that
#      silently never moves.
#   3. A step whose precheck no longer holds is marked stale, not executed --
#      and an unanswerable precheck counts as not holding, because that costs a
#      planning round while the other direction costs whatever the step does.
#   4. Step updates are compare-and-swap, on the board's own machinery, so two
#      overlapping foundation ticks cannot both claim one step.
#   5. Run logs are one ref per run, segmented at a cap the way the activity log
#      is (#171), and retention bounds the namespace by age AND by count.
#   6. `karr set-refs` may no longer write the structured subtrees, while
#      `karr get-refs` may still read them.
#
# Everything runs in throwaway repositories.

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'fleet@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Fleet' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

sub mk_store {
    my ( $repo, %arg ) = @_;
    return App::karr::Foundation::ChainStore->new(
        git => App::karr::Git->new( dir => "$repo" ), %arg );
}

sub refs_under {
    my ( $repo, $prefix ) = @_;
    my @refs = sort( split /\n/,
        `git -C '$repo' for-each-ref --format='%(refname)' '$prefix'` );
    return @refs;
}

sub ids_of { return [ map { $_->{id} } @_ ] }

sub err_of {
    my ( $code ) = @_;
    my $err = '';
    eval { $code->(); 1 } or $err = $@;
    return $err;
}


# ---------------------------------------------------------------------------

subtest 'the chain lives in refs/karr-foundation and a step names no agent' => sub {
    my $repo  = init_repo();
    my $store = mk_store($repo);

    my $chain_id = $store->write_chain(
        [
            {   id       => 1,
                kind     => 'ticket',
                repo     => "$repo",
                ticket   => 41,
                timeout  => 1800,
                precheck => 'ticket_status == todo',
                on_stall => 'plan',
                on_rate_limit => 'requeue',
            },
            { id => 2, kind => 'shell',    repo => "$repo", command => 'make test' },
            { id => 3, kind => 'question' },
            { id => 4, kind => 'plan', needs => [ 1, 2, 3 ] },
        ],
        limits => { concurrent => 4, per_agent => { minimax => 2 } },
        note   => 'first plan',
    );

    like( $chain_id, qr/\A[0-9]{8}T[0-9]{6}Z-[0-9a-f]{6}\z/,
        'write_chain returns a chain id stamped with the moment it was planned' );

    is_deeply(
        [ refs_under( $repo, 'refs/karr-foundation/' ) ],
        [   'refs/karr-foundation/chain/meta',
            'refs/karr-foundation/chain/step/1',
            'refs/karr-foundation/chain/step/2',
            'refs/karr-foundation/chain/step/3',
            'refs/karr-foundation/chain/step/4',
        ],
        'a chain is one ref per step plus the header, all under refs/karr-foundation'
    );
    is_deeply( [ refs_under( $repo, 'refs/karr/' ) ], [],
        'the board namespace is not touched by any of it' );

    my $step = $store->step(1);
    is( $step->{kind},          'ticket',               'kind survives' );
    is( $step->{repo},          "$repo",                'repo survives' );
    is( $step->{ticket},        41,                     'ticket survives' );
    is( $step->{timeout},       1800,                   'timeout survives' );
    is( $step->{precheck},      'ticket_status == todo','precheck survives' );
    is( $step->{on_stall},      'plan',                 'an on_* policy survives' );
    is( $step->{on_rate_limit}, 'requeue',              'and so does the next one' );
    is( $step->{state},         'pending',              'a fresh step is pending' );
    is( $step->{chain},         $chain_id,              'a step knows which chain it belongs to' );
    is_deeply( $store->step(4)->{needs}, [ 1, 2, 3 ], 'needs survives as a list' );

    my $header = $store->header;
    is( $header->{id}, $chain_id, 'the header names the chain' );
    is_deeply( $header->{limits}, { concurrent => 4, per_agent => { minimax => 2 } },
        'limits are carried through untouched -- what they mean is the runner\'s' );
    like( $header->{created}, qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}T/, 'and when it was planned' );

    # The dividing line of the whole epic: coordination is shared, execution is
    # local. A step that named an agent would plan work that only one machine
    # can do, in state every machine reads.
    my $err = err_of( sub {
        $store->write_chain(
            [ { id => 1, kind => 'ticket', repo => "$repo", ticket => 1,
                agent => 'minimax' } ] );
    } );
    like( $err, qr/names an agent/, 'a step that names an agent is refused' );
    like( $err, qr/local config/,   'and the refusal says where routing belongs' );
    is( $store->header->{id}, $chain_id,
        'a refused chain leaves the one that was there alone' );
    is( scalar( $store->steps ), 4, 'and does not delete its steps' );

    like( err_of( sub { $store->write_chain( [ { id => 1, kind => 'wat' } ] ) } ),
        qr/unknown kind/, 'an unknown kind is refused' );
    like( err_of( sub { $store->write_chain( [ { id => 'a/b', kind => 'plan' } ] ) } ),
        qr/must be alphanumeric/, 'a step id that is not one ref component is refused' );
    like( err_of( sub { $store->write_chain(
            [ { id => 1, kind => 'ticket', repo => "$repo" } ] ) } ),
        qr/needs a ticket id/, 'a ticket step without a ticket is refused' );
};

subtest 'the chain is a DAG: steps with no edge between them run together' => sub {
    my $repo  = init_repo();
    my $store = mk_store($repo);

    $store->write_chain( [
        { id => 1, kind => 'ticket', repo => "$repo", ticket => 10 },
        { id => 2, kind => 'ticket', repo => "$repo", ticket => 11 },
        { id => 3, kind => 'plan', needs => [ 1, 2 ] },
    ] );

    is_deeply( ids_of( $store->ready_steps ), [ 1, 2 ],
        'both steps without a needs edge are ready at once -- that is the concurrency' );

    $store->update_step( 1, sub { $_[0]->{state} = 'done'; $_[0] } );
    is_deeply( ids_of( $store->ready_steps ), [ 2 ],
        'a step that still has an unfinished need is not ready' );

    $store->update_step( 2, sub { $_[0]->{state} = 'done'; $_[0] } );
    is_deeply( ids_of( $store->ready_steps ), [ 3 ],
        'and becomes ready when its last need is done' );

    $store->update_step( 3, sub { $_[0]->{state} = 'done'; $_[0] } );
    is_deeply( ids_of( $store->ready_steps ), [], 'a finished chain has nothing ready' );

    # A cycle is a chain in which nothing ever becomes ready. Refusing it at
    # write time is the difference between a planning error and a fleet that
    # looks healthy and does nothing.
    like(
        err_of( sub {
            $store->write_chain( [
                { id => 1, kind => 'plan', needs => [ 2 ] },
                { id => 2, kind => 'plan', needs => [ 3 ] },
                { id => 3, kind => 'plan', needs => [ 1 ] },
            ] );
        } ),
        qr/cycle through step\(s\) 1, 2, 3/,
        'a cycle is refused and named'
    );
    like(
        err_of( sub {
            $store->write_chain( [ { id => 1, kind => 'plan', needs => [ 9 ] } ] );
        } ),
        qr/needs '9', which is not in this chain/,
        'an edge to a step that does not exist is refused'
    );
    like(
        err_of( sub {
            $store->write_chain( [ { id => 1, kind => 'plan', needs => [ 1 ] } ] );
        } ),
        qr/needs itself/,
        'and so is a self-edge'
    );
    is_deeply( ids_of( $store->steps ), [ 1, 2, 3 ],
        'none of those refusals touched the chain that was there' );

    # The header is the commit point: steps that belong to no current chain are
    # visible but never ready, which is what makes a half-finished replacement
    # harmless.
    $store->git->delete_ref('refs/karr-foundation/chain/meta');
    is( scalar( $store->steps ), 3, 'the steps are still readable without a header' );
    is_deeply( [ $store->ready_steps ], [], 'but nothing runs from a chain with no header' );

    is( $store->clear_chain, 3, 'clear_chain removes what is left' );
    is_deeply( [ refs_under( $repo, 'refs/karr-foundation/' ) ], [],
        'and leaves the namespace empty' );
};

subtest 'a step whose precheck no longer holds goes stale instead of running' => sub {
    my $repo  = init_repo();
    my $store = mk_store($repo);

    is_deeply(
        $store->parse_precheck('ticket_status == todo'),
        { fact => 'ticket_status', op => '==', value => 'todo' },
        'a precheck parses into fact, operator and value'
    );
    is_deeply(
        $store->parse_precheck('ticket_status != "in-progress"'),
        { fact => 'ticket_status', op => '!=', value => 'in-progress' },
        'quotes come off the value'
    );
    is( $store->parse_precheck(''), undef, 'no precheck is not an error' );
    like( err_of( sub { $store->parse_precheck('ticket_status is todo') } ),
        qr/cannot read precheck/, 'an expression that cannot be read is a planning error' );

    ok( $store->precheck_holds( { precheck => 'ticket_status == todo' },
            { ticket_status => 'todo' } ), 'a precheck that matches holds' );
    ok( !$store->precheck_holds( { precheck => 'ticket_status == todo' },
            { ticket_status => 'in-progress' } ), 'one that does not match does not' );
    ok( $store->precheck_holds( {}, {} ), 'a step without a precheck always holds' );

    # Both operators, both answers to "I could not find out": an unanswerable
    # precheck never holds, so the uncertainty always costs a planning round
    # rather than a step that runs against the world it no longer describes.
    ok( !$store->precheck_holds( { precheck => 'ticket_status == todo' }, {} ),
        'a fact nobody supplied makes == not hold' );
    ok( !$store->precheck_holds( { precheck => 'ticket_status != todo' }, {} ),
        'and makes != not hold either' );

    $store->write_chain( [
        { id => 1, kind => 'ticket', repo => "$repo", ticket => 10,
          precheck => 'ticket_status == todo' },
        { id => 2, kind => 'ticket', repo => "$repo", ticket => 11 },
        { id => 3, kind => 'plan', needs => [ 1 ] },
    ] );

    my $stale = $store->mark_stale( 1, 'ticket 10 is in review already' );
    is( $stale->{state}, 'stale', 'a step whose precheck broke is marked stale' );
    is( $stale->{stale_reason}, 'ticket 10 is in review already', 'with the reason' );
    like( $stale->{stale_at}, qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}T/, 'and the moment' );
    is( $store->step(1)->{state}, 'stale', 'and that is what the ref says' );

    is_deeply( ids_of( $store->ready_steps ), [ 2 ],
        'the stale step is not ready, and neither is the step that needed it' );
    is( $store->mark_stale( 1, 'again' ), undef,
        'marking an already stale step again is a no-op, not a second write' );

    # A chain that carries a precheck nobody can read is refused whole, so the
    # planner hears about it instead of the runner meeting it later.
    like(
        err_of( sub {
            $store->write_chain( [ { id => 1, kind => 'plan',
                precheck => 'ticket_status ~ todo' } ], force => 1 );
        } ),
        qr/cannot read precheck/,
        'an unreadable precheck is caught at write time'
    );
};

subtest 'step updates are compare-and-swap, so one claim wins' => sub {
    plan skip_all => 'fork is not available on this platform' unless $Config{d_fork};

    my $repo  = init_repo();
    my $store = mk_store($repo);
    $store->write_chain(
        [ { id => 1, kind => 'ticket', repo => "$repo", ticket => 10 } ] );

    # 12 processes enter at the same wall-clock instant and all try to take the
    # step from pending to running. Without the CAS both would read pending and
    # both would write running, and two agents would work one ticket.
    my $CONTENDERS = 12;
    my $out   = path( tempdir( CLEANUP => 1 ) );
    my $start = Time::HiRes::time() + 0.4;
    my @pids;
    for my $n ( 1 .. $CONTENDERS ) {
        my $pid = fork;
        BAIL_OUT("fork failed: $!") unless defined $pid;
        if ( !$pid ) {
            my $answer = eval {
                my $mine = mk_store($repo);
                my $left = $start - Time::HiRes::time();
                Time::HiRes::sleep($left) if $left > 0;
                my $got = $mine->update_step( 1, sub {
                    my ( $step ) = @_;
                    return undef unless ( $step->{state} // 'pending' ) eq 'pending';
                    $step->{state} = 'running';
                    $step->{note}  = "claimed by $n";
                    return $step;
                } );
                $got ? 'won' : 'declined';
            };
            $answer = "died: $@" unless defined $answer;
            $answer =~ s/\s+/ /g;
            $out->child($n)->spew_utf8("$answer\n");
            POSIX::_exit(0);
        }
        push @pids, $pid;
    }
    waitpid $_, 0 for @pids;

    my @answers = map {
        my $f = $out->child($_);
        $f->exists ? do { my $l = $f->slurp_utf8; chomp $l; $l } : 'missing'
    } 1 .. $CONTENDERS;

    is( scalar( grep { $_ eq 'won' } @answers ), 1,
        'exactly one process claimed the step' );
    is( scalar( grep { $_ eq 'declined' } @answers ), $CONTENDERS - 1,
        'every other process was told the step was gone, and none of them died' )
        or diag explain \@answers;
    is( $store->step(1)->{state}, 'running', 'the step is running once, not twelve times' );

    is( $store->update_step( 99, sub { $_[0] } ), undef,
        'updating a step that does not exist answers undef' );
    is( $store->update_step( 1, sub { undef } ), undef,
        'and so does a callback that declines' );
    like( $store->step(1)->{note}, qr/\Aclaimed by [0-9]+\z/,
        'one winner left one note behind, and the decliners left none' );

    # A running step is what a replacement has to ask about: wiping one is how
    # a plan and a live agent get out of step with each other.
    like(
        err_of( sub {
            $store->write_chain( [ { id => 7, kind => 'plan' } ] );
        } ),
        qr/running step\(s\) \(1\)/,
        'replacing a chain with a running step is refused'
    );
    ok(
        eval { $store->write_chain( [ { id => 7, kind => 'plan' } ], force => 1 ); 1 },
        'unless the caller says force'
    ) or diag $@;
    is_deeply( ids_of( $store->steps ), [ 7 ], 'the old steps are gone after a replacement' );
};

subtest 'run logs are one ref per run, segmented like the activity log' => sub {
    my $repo  = init_repo();
    my $store = mk_store($repo);

    my $run = $store->new_run_id;
    like( $run, qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}[0-9a-f]{6}\z/,
        'a run name is <date>-<id>, so the refs sort chronologically' );

    ok( $store->log_run( $run, event => 'start', chain => 'c1' ), 'an entry lands' );
    ok( $store->log_run( $run, event => 'step',  step  => 1, detail => 'done' ),
        'and so does the next' );

    my @entries = $store->run_entries($run);
    is( scalar @entries, 2, 'both entries come back' );
    is( $entries[0]{event}, 'start', 'oldest first' );
    is( $entries[1]{step},  1,       'with their fields' );
    like( $entries[0]{ts}, qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}T/, 'timestamped for us' );

    is_deeply( [ refs_under( $repo, 'refs/karr-foundation/log/' ) ],
        [ "refs/karr-foundation/log/$run" ],
        'one run is one ref while it fits' );

    # Segmentation, and the reason for it (#171): a ref blob is rewritten whole
    # on every append, so an uncapped run log costs a copy of its own history
    # per entry. A segment is never appended to once it is full.
    my $small = mk_store( $repo, segment_max_bytes => 200 );
    my $long  = $small->new_run_id;
    $small->log_run( $long, event => 'step', step => $_, detail => 'x' x 20 )
        for 1 .. 12;

    my @segments = refs_under( $repo, "refs/karr-foundation/log/$long*" );
    cmp_ok( scalar @segments, '>', 1, 'a run log that outgrows the cap rotates' );
    like( $segments[1], qr/\Q$long\E\+000001\z/, 'into +000001, the activity log spelling' );
    for my $seg ( @segments ) {
        cmp_ok( length( $store->git->read_ref($seg) ), '<=', 200,
            "$seg stays inside the cap" );
    }

    my @long_entries = $small->run_entries($long);
    is( scalar @long_entries, 12, 'every entry is still there across the segments' );
    is_deeply( [ map { $_->{step} } @long_entries ], [ 1 .. 12 ], 'and still in order' );

    is_deeply( [ $store->run_ids ], [ sort ( $run, $long ) ],
        'run_ids folds the segments back into the runs they belong to' );
};

subtest 'retention bounds the namespace by age and by count' => sub {
    my $repo = init_repo();
    # auto_prune off while the fixture is built, or writing the second run would
    # already drop the first one -- which is the behaviour tested at the end.
    my $store = mk_store( $repo, auto_prune => 0, segment_max_bytes => 200 );

    my @old = map { "$_-1200000000ab" } qw( 2020-01-01 2020-01-02 2020-01-03 );
    my $today = POSIX::strftime( '%Y-%m-%d', gmtime() ) . '-120000ffffff';
    $store->log_run( $_, event => 'start' ) for ( @old, $today );
    # The oldest run gets more than one segment, so pruning has to take them all.
    $store->log_run( $old[0], event => 'step', step => $_, detail => 'y' x 20 )
        for 1 .. 12;
    cmp_ok( scalar( refs_under( $repo, "refs/karr-foundation/log/$old[0]*" ) ),
        '>', 1, 'the oldest run has several segments' );

    is_deeply( [ $store->prune_logs( keep_days => 7, keep_runs => 0 ) ], [ @old ],
        'everything older than the age limit is dropped' );
    is_deeply( [ $store->run_ids ], [ $today ], 'and the recent run is kept' );
    is_deeply( [ refs_under( $repo, "refs/karr-foundation/log/$old[0]*" ) ], [],
        'a pruned run takes every one of its segments with it' );

    # Age alone bounds nothing: a fleet busy enough to matter fills two weeks
    # with more refs than anyone wants to fetch. The count is the real ceiling.
    my @fresh = map { POSIX::strftime( '%Y-%m-%d', gmtime() ) . "-12000${_}aaaaaa" } 1 .. 4;
    $store->log_run( $_, event => 'start' ) for @fresh;
    is_deeply( [ $store->prune_logs( keep_days => 0, keep_runs => 2 ) ],
        [ $today, @fresh[ 0, 1 ] ],
        'everything past the newest keep_runs goes, however young it is' );
    is_deeply( [ $store->run_ids ], [ @fresh[ 2, 3 ] ],
        'exactly the newest keep_runs runs are left' );

    # Retention that only runs when somebody types a command bounds nothing, so
    # opening a run log does it.
    my $auto = mk_store( $repo, keep_days => 0, keep_runs => 1 );
    my @left = $auto->run_ids;
    my $next = $auto->new_run_id;
    $auto->log_run( $next, event => 'start' );
    is_deeply(
        [ sort $auto->run_ids ],
        [ sort ( $left[-1], $next ) ],
        'opening a run log drops what retention no longer keeps, before it writes'
    ) or diag explain [ \@left, [ $auto->run_ids ] ];
};

subtest 'set-refs cannot hand-write a chain, get-refs can still read one' => sub {
    my $repo  = init_repo();
    my $store = mk_store($repo);
    $store->write_chain(
        [ { id => 1, kind => 'ticket', repo => "$repo", ticket => 10 } ] );
    my $git = $store->git;

    for my $ref ( 'refs/karr-foundation/chain/step/1',
        'refs/karr-foundation/chain/meta', 'refs/karr-foundation/log/2026-01-01-x' )
    {
        my $err = err_of( sub { $git->validate_helper_ref( $ref, for_write => 1 ) } );
        like( $err, qr/karr-foundation/, "$ref cannot be written by hand" );
        ok( eval { $git->validate_helper_ref($ref); 1 },
            "$ref can still be read" ) or diag $@;
    }

    # The namespace as a whole stays open on purpose: this epic's own design
    # document lives at refs/karr-foundation/spec/fleet-execution.md and was put
    # there with `karr set-refs`.
    ok(
        eval {
            $git->validate_helper_ref( 'refs/karr-foundation/spec/fleet-execution.md',
                for_write => 1 );
            1;
        },
        'the rest of refs/karr-foundation stays writable'
    ) or diag $@;

    my $r = run_karr( $repo, 'set-refs', 'refs/karr-foundation/chain/step/1', 'wrecked' );
    is( $r->{exit}, 1, 'the CLI refuses it as a runtime failure' );
    like( $r->{stderr}, qr/cannot be set by hand/, 'and says so' );
    unlike( $r->{stderr}, qr/line \d+/, 'without a source location' );
    is( $store->step(1)->{kind}, 'ticket', 'the step is untouched' );
};
}

# =========================================================================
# 190-foundation-namespace-sync.t
# =========================================================================
{
    package K402::T190;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );

use App::karr::Git;
use App::karr::Foundation::ChainStore;

# Ticket #190, work package 6 of the fleet-execution epic (#194). #189 put the
# chain and the run log under refs/karr-foundation/*, where every machine can
# see them -- but nothing carried that namespace to the remote. `karr sync`
# handled refs/karr/* and nothing else, and `karr get-refs` fetches one ref at
# a time, which is fine for a planning blob and useless for a namespace whose
# ref names are minted as it runs.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. One command. `karr sync` carries both namespaces; there is no second
#      command to forget. The implicit per-command sync (sync_before /
#      sync_after on every writing command) stays board-only, which is where
#      the "a stale chain matters less than a stale board" argument is spent.
#   2. Deletions travel as tombstones plus explicit delete refspecs, exactly as
#      the board's do since #178 -- never as a pruning push. Retention
#      (prune_logs) really deletes refs, so a namespace with no publication
#      path for a deletion would re-adopt every pruned run on the next pull.
#   3. A push publishes what this clone did and nothing more: a ref the pusher
#      has never seen stays on the remote. That is #178's lesson, and the fleet
#      namespace is written from more machines than the board is.
#   4. Unpushed local work survives a pull, which is what the mirror is for.
#   5. The fleet namespace has NO wholesale-wipe guard of its own. An empty
#      chain with aged-out logs is a legitimate steady state, and a guard that
#      fires on the normal case is a guard that gets disarmed -- taking the
#      board's --prune along with it. The board's guards run first, in the same
#      command, against the same remote, and that is where the protection is.
#
# Everything runs in throwaway repositories.

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm), same return shape as a bin/karr child:
# nothing asserted through it is a property of the process itself (k402).
sub _run {
    my ( $dir, @argv ) = @_;
    return run_karr( '.', '--dir', $dir, @argv );
}

sub _karr_ok {
    my ( $dir, $what, @argv ) = @_;
    my $r = _run( $dir, @argv );
    is( $r->{exit}, 0, $what ) or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    return $r;
}

# A bare origin and two clones of it, each with a git identity of its own.
sub _clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" ) == 0
        or die "cannot create origin";
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null") == 0
            or die "cannot clone $name";
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" ) == 0 or die;
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" ) == 0 or die;
    }
    return ( $work, "$work/a", "$work/b" );
}

sub _store {
    my ($dir) = @_;
    return App::karr::Foundation::ChainStore->new(
        git        => App::karr::Git->new( dir => $dir ),
        auto_prune => 0,
    );
}

sub _fleet_refs {
    my ($dir) = @_;
    return [ sort App::karr::Git->new( dir => $dir )
        ->list_refs('refs/karr-foundation/') ];
}

sub _remote_fleet_refs {
    my ($origin) = @_;
    my $out = `git -C '$origin' for-each-ref --format='%(refname)' refs/karr-foundation/`;
    return [ sort grep { length } split /\n/, ( $out // '' ) ];
}

subtest 'karr sync carries the fleet namespace to another clone' => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Fleet' );

    my $chain = _store($a)->write_chain( [
        { id => 1, kind => 'ticket', repo => '/srv/one', ticket => 41 },
        { id => 2, kind => 'plan', needs => [1] },
    ], note => 'planned in a' );
    my $run = _store($a)->new_run_id;
    _store($a)->log_run( $run, event => 'step', step => 1, detail => 'started' );

    _karr_ok( $a, 'sync from clone a', 'sync' );

    is_deeply(
        _remote_fleet_refs("$work/origin.git"),
        [ 'refs/karr-foundation/chain/meta',
          'refs/karr-foundation/chain/step/1',
          'refs/karr-foundation/chain/step/2',
          "refs/karr-foundation/log/$run" ],
        'the push published the whole fleet namespace'
    );

    _karr_ok( $b, 'sync into clone b', 'sync' );

    is( _store($b)->header->{id}, $chain, 'clone b sees the chain header' );
    is_deeply( [ map { $_->{id} } _store($b)->steps ], [ 1, 2 ],
        'clone b sees both steps' );
    is_deeply( [ _store($b)->run_ids ], [$run], 'clone b sees the run log' );
    my @entries = _store($b)->run_entries($run);
    is( scalar @entries, 1, 'the run log entry came across' );
    is( $entries[0]{detail}, 'started', '...with its payload intact' );
};

subtest 'a deletion in the fleet namespace travels, retention included' => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Fleet' );

    my $store = _store($a);
    $store->write_chain( [ { id => 1, kind => 'plan' } ] );
    my $old = '2000-01-01-000000abcdef';
    $store->log_run( $old, event => 'run', detail => 'ancient' );
    my $new = $store->new_run_id;
    $store->log_run( $new, event => 'run', detail => 'today' );

    _karr_ok( $a, 'publish the fleet namespace', 'sync' );
    _karr_ok( $b, 'clone b picks it up', 'sync' );
    is_deeply( [ _store($b)->run_ids ], [ $old, $new ],
        'clone b starts with both runs' );

    my @gone = $store->prune_logs;
    is_deeply( \@gone, [$old], 'retention dropped the ancient run in clone a' );
    is( $store->clear_chain, 2, 'and the chain was cleared in clone a' );

    _karr_ok( $a, 'publish the deletions', 'sync' );
    is_deeply(
        _remote_fleet_refs("$work/origin.git"),
        [ "refs/karr-foundation/log/$new" ],
        'the deletions reached the remote'
    );

    _karr_ok( $b, 'clone b syncs again', 'sync' );
    is_deeply( _fleet_refs($b), [ "refs/karr-foundation/log/$new" ],
        'clone b applied the deletions' );
    ok( !defined _store($b)->header->{id}, 'clone b has no chain left' );
};

subtest 'a push does not take a fleet ref the pusher has never seen' => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Fleet' );
    _store($a)->write_chain( [ { id => 1, kind => 'plan' } ] );
    _karr_ok( $a, 'publish from a', 'sync' );
    _karr_ok( $b, 'clone b picks it up', 'sync' );

    my $brun = _store($b)->new_run_id;
    _store($b)->log_run( $brun, event => 'run', detail => 'from b' );
    _karr_ok( $b, 'clone b publishes its run log', 'sync' );

    # a has never pulled b's run log. A pruning push would take it off the
    # remote, and the mirror update behind it would then make b delete its own
    # copy on the next pull -- #178, one namespace over.
    my $arun = _store($a)->new_run_id;
    _store($a)->log_run( $arun, event => 'run', detail => 'from a' );
    _karr_ok( $a, 'clone a pushes without pulling', 'sync', '--push' );

    my $remote = _remote_fleet_refs("$work/origin.git");
    ok( ( grep { $_ eq "refs/karr-foundation/log/$brun" } @$remote ),
        "b's run log is still on the remote" );
    ok( ( grep { $_ eq "refs/karr-foundation/log/$arun" } @$remote ),
        "a's run log reached the remote" );

    _karr_ok( $b, 'clone b syncs again', 'sync' );
    is_deeply( [ sort( _store($b)->run_ids ) ], [ sort( $arun, $brun ) ],
        'clone b kept its own run and gained the other' );
};

subtest 'a pull keeps fleet work this clone has not pushed yet' => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Fleet' );
    _karr_ok( $a, 'publish the board', 'sync' );
    _karr_ok( $b, 'clone b picks it up', 'sync' );

    my $run = _store($b)->new_run_id;
    _store($b)->log_run( $run, event => 'run', detail => 'unpushed' );

    _karr_ok( $b, 'clone b pulls only', 'sync', '--pull' );
    is_deeply( _fleet_refs($b), [ "refs/karr-foundation/log/$run" ],
        'the unpushed run log survived the pull' );
    is_deeply( _remote_fleet_refs("$work/origin.git"), [],
        '--pull pushed nothing' );
};

subtest 'the fleet namespace may empty out without --prune' => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Fleet' );
    _store($a)->write_chain( [ { id => 1, kind => 'plan' } ] );
    my $run = _store($a)->new_run_id;
    _store($a)->log_run( $run, event => 'run', detail => 'done' );
    _karr_ok( $a, 'publish it', 'sync' );
    _karr_ok( $b, 'clone b picks it up', 'sync' );

    _store($a)->clear_chain;
    App::karr::Git->new( dir => $a )
        ->delete_ref("refs/karr-foundation/log/$run");
    _karr_ok( $a, 'publish the empty namespace', 'sync' );

    # No refusal, no --prune: a finished chain whose logs have aged out is the
    # normal end state, not a catastrophe. The board is untouched and its own
    # wipe guard is still armed.
    my $r = _karr_ok( $b, 'clone b syncs an emptied fleet namespace', 'sync' );
    unlike( $r->{stderr}, qr/refusing to sync/,
        'nothing was refused' );
    is_deeply( _fleet_refs($b), [], 'clone b applied the emptying' );
    my $list = _run( $b, 'list', '--compact' );
    is( $list->{exit}, 0, 'the board in clone b is still there' );
};

subtest 'a fleet deletion whose push failed is published by the next one' => sub {
    my ( $work, $a ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Fleet' );
    my $run = _store($a)->new_run_id;
    _store($a)->log_run( $run, event => 'run', detail => 'to be pruned' );
    _karr_ok( $a, 'publish the run log', 'sync' );

    # The remote goes away between the delete and the push. The record of the
    # deletion has to outlive the process that made it, or retention would be
    # local-only forever and the next pull would fetch the pruned run back.
    rename "$work/origin.git", "$work/gone.git" or die "cannot move origin: $!";
    {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        my $git = App::karr::Git->new( dir => $a );
        $git->delete_ref("refs/karr-foundation/log/$run");
        ok( !$git->push_foundation('origin'),
            'the push right after the delete fails' );
        is_deeply( _fleet_refs($a), [], 'the run log is gone locally all the same' );
        is_deeply(
            [ $git->list_refs('refs/karr-local/foundation-deleted/') ],
            ["refs/karr-local/foundation-deleted/log/$run"],
            'and the unpublished deletion is recorded'
        );
    }
    rename "$work/gone.git", "$work/origin.git" or die "cannot restore origin: $!";

    # A new process, as `karr sync` after the failure would be: nothing of the
    # first one's state survives except what is in the refs.
    ok( App::karr::Git->new( dir => $a )->push_foundation('origin'),
        'the retry push lands' );
    is_deeply( _remote_fleet_refs($origin), [],
        'and it publishes the deletion' );
    is_deeply(
        [ App::karr::Git->new( dir => $a )
            ->list_refs('refs/karr-local/foundation-deleted/') ],
        [], 'the settled tombstone is cleared' );
};

subtest 'a repository without a fleet namespace syncs as it always did' => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init the board in clone a', 'init', '--name', 'Plain' );
    _karr_ok( $a, 'create a card', 'create', 'Only a board here' );
    my $r = _karr_ok( $a, 'sync with nothing under refs/karr-foundation/', 'sync' );
    like( $r->{stdout}, qr/^Done\.$/m, 'the sync ran to the end' );
    is_deeply( _remote_fleet_refs("$work/origin.git"), [],
        'and invented no fleet refs' );

    _karr_ok( $b, 'clone b syncs', 'sync' );
    my $list = _karr_ok( $b, 'clone b has the board', 'list', '--compact' );
    like( $list->{stdout}, qr/Only a board here/, '...with the card on it' );
};
}

# =========================================================================
# 191-foundation-questions.t
# =========================================================================
{
    package K402::T191;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_karr run_foundation );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::Foundation::Questions;

# Ticket #191, work package 7 of the fleet-execution epic (#194): a question is
# a file with an answer field, not a dialogue. That is what removes the special
# case for "a human happens to be present" -- the chain writes the question and
# walks on, and whoever answers (a person at a terminal, a chat bridge, the
# coordination agent) writes into the same mailbox without knowing anything
# about the chain.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. The question and the answer are TWO refs. #190's sync resolves a ref
#      both sides changed by taking the remote's version and not keeping the
#      local one, so an answer stored as a field inside the question would be
#      the thing that gets thrown away. Two refs means the asker and the
#      answerer never write the same ref at all.
#   2. Because the ids are small integers minted per clone, an answer names the
#      question text it answers. Two clones that mint the same id between syncs
#      would otherwise pair an answer with somebody else's question, silently.
#   3. A question is written once: create-only, never rewritten. A mint that
#      loses the race bumps to the next id instead of clobbering the winner --
#      the runner is concurrent (#186), so this is an ordinary case.
#   4. An answer is create-only too: two people answering at once is one
#      answer and one refusal, never a coin toss.
#   5. The policy for "nobody answers" is validated where it is written:
#      use_default without a default, or a deadline-less policy that would fire
#      the moment the question is asked, are planner mistakes and are refused.
#   6. Retention: answered questions age out, open ones never do. An open
#      question is work nobody has done yet, whatever its age.
#   7. `karr set-refs` may not hand-write the mailbox; `karr get-refs` may still
#      read it. Answering by hand is `karr-foundation answer`, which is a door
#      built for it -- set-refs joins its arguments with a single space and
#      could only ever produce a payload the mailbox skips.
#
# Everything runs in throwaway repositories; no agent is ever started.

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'fleet@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Fleet' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

sub mk_mailbox {
    my ( $repo, %arg ) = @_;
    return App::karr::Foundation::Questions->new(
        git => App::karr::Git->new( dir => "$repo" ), %arg );
}

sub refs_under {
    my ( $repo, $prefix ) = @_;
    my @refs = sort( split /\n/,
        `git -C '$repo' for-each-ref --format='%(refname)' '$prefix'` );
    return @refs;
}

sub oid_of {
    my ( $repo, $ref ) = @_;
    my $out = `git -C '$repo' rev-parse '$ref' 2>/dev/null`;
    chomp $out;
    return $out;
}

sub err_of {
    my ( $code ) = @_;
    my $err = '';
    eval { $code->(); 1 } or $err = $@;
    return $err;
}

# A stamp the store will read as already past / still ahead.
sub stamp {
    my ( $offset ) = @_;
    my @t = gmtime( time + $offset );
    return sprintf '%04d-%02d-%02dT%02d:%02d:%02dZ',
        $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0];
}

# ---------------------------------------------------------------------------

subtest 'the question and the answer are two refs, and the question is never rewritten' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);

    my $id = $box->ask(
        question => 'Which registry do we publish to?',
        context  => 'The release gate is waiting on this.',
        options  => [ 'cpan', 'darkpan' ],
        default  => 'cpan',
        policy   => 'use_default',
        deadline => stamp(3600),
        step     => 12,
    );
    is( $id, 1, 'the first question is #1' );

    is_deeply(
        [ refs_under( $repo, 'refs/karr-foundation/' ) ],
        ['refs/karr-foundation/questions/1/ask'],
        'asking writes one ref and nothing else'
    );

    my $q = $box->question(1);
    is( $q->{question}, 'Which registry do we publish to?', 'the question survives' );
    is( $q->{context},  'The release gate is waiting on this.', 'the context survives' );
    is_deeply( $q->{options}, [ 'cpan', 'darkpan' ], 'the options survive' );
    is( $q->{default}, 'cpan',        'the default survives' );
    is( $q->{policy},  'use_default', 'the policy survives' );
    is( $q->{step},    12,            'the step the chain is waiting on survives' );
    like( $q->{asked}, qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\z/, 'and when' );

    my $before = oid_of( $repo, 'refs/karr-foundation/questions/1/ask' );
    $box->settle( 1, 'darkpan', note => 'the release is a private one' );

    is_deeply(
        [ refs_under( $repo, 'refs/karr-foundation/' ) ],
        [   'refs/karr-foundation/questions/1/answer',
            'refs/karr-foundation/questions/1/ask',
        ],
        'the answer is its own ref beside the question'
    );
    is( oid_of( $repo, 'refs/karr-foundation/questions/1/ask' ), $before,
        'answering does not rewrite the question ref -- which is the whole '
      . 'reason the answer is not a field in it (#190)' );

    my $a = $box->answer(1);
    is( $a->{answer}, 'darkpan', 'the answer is there' );
    is( $a->{note}, 'the release is a private one', 'with its note' );
    is( $a->{question}, 'Which registry do we publish to?',
        'and it names the question it answers' );
};

subtest 'an answer that names another question does not settle this one' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);

    my $id = $box->ask( question => 'Ship it?' );
    $box->settle( $id, 'yes' );
    is( $box->resolve($id)->{state}, 'answered', 'the matching answer counts' );

    # What two clones minting the same id between syncs leaves behind: an
    # answer ref that survived and an ask ref that is now somebody else's
    # question. Simulated by writing the ask ref to a different question.
    App::karr::Git->new( dir => "$repo" )->write_ref(
        'refs/karr-foundation/questions/1/ask',
        "id: 1\nquestion: Delete the backups?\nasked: " . stamp(-60) . "\npolicy: block\n" );

    my $warned = '';
    my $r = do {
        local $SIG{__WARN__} = sub { $warned .= $_[0] };
        $box->resolve($id);
    };
    is( $r->{state}, 'open',
        'an answer to a different question does not settle this one' );
    like( $warned, qr/different question/, 'and it says so out loud' );

    # ... and re-answering it needs no force: there is nothing to protect.
    $box->settle( $id, 'no' );
    is( $box->resolve($id)->{state}, 'answered', 'the new answer settles it' );
    is( $box->answer($id)->{answer}, 'no',       'with the new value' );
};

subtest 'a mint that loses the race bumps instead of clobbering the winner' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);
    my $git  = App::karr::Git->new( dir => "$repo" );

    # Another writer takes the id between this one's read and its write. No
    # fork needed to pin the decision: what matters is that the create-only
    # write refuses and the caller moves on to the next id.
    my $raced = 0;
    no warnings 'redefine';
    my $orig = \&App::karr::Git::write_ref_cas;
    local *App::karr::Git::write_ref_cas = sub {
        my ( $self, $ref, $content, $old ) = @_;
        if ( !$raced++ && $ref eq 'refs/karr-foundation/questions/1/ask' ) {
            $git->write_ref( $ref,
                "id: 1\nquestion: Somebody else got here first\n"
              . "asked: " . stamp(-5) . "\npolicy: block\n" );
        }
        return $orig->( $self, $ref, $content, $old );
    };

    my $id = $box->ask( question => 'Mine' );
    is( $id, 2, 'the loser takes the next id' );
    is( $box->question(1)->{question}, 'Somebody else got here first',
        'and the winner is untouched' );
    is( $box->question(2)->{question}, 'Mine', 'while the loser is stored whole' );
};

subtest 'two answers at once is one answer and one refusal' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);
    my $id   = $box->ask( question => 'Ship it?' );

    $box->settle( $id, 'yes' );
    my $err = err_of( sub { $box->settle( $id, 'no' ) } );
    like( $err, qr/already answered/, 'the second answer is refused' );
    unlike( $err, qr/ at \S+ line \d+/, 'without a source location' );
    is( $box->answer($id)->{answer}, 'yes', 'and the first one stands' );

    $box->settle( $id, 'no', force => 1 );
    is( $box->answer($id)->{answer}, 'no', 'force is the way to change it' );
};

subtest 'the policy for nobody-answers is checked where it is written' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);

    like(
        err_of( sub { $box->ask( question => 'x', policy => 'shrug' ) } ),
        qr/unknown policy 'shrug'/,
        'an unknown policy is refused'
    );
    like(
        err_of( sub {
            $box->ask( question => 'x', policy => 'use_default',
                deadline => stamp(60) );
        } ),
        qr/needs a default/,
        'use_default without a default is a planner mistake, not a surprise later'
    );
    like(
        err_of( sub {
            $box->ask( question => 'x', policy => 'use_default', default => 'a' );
        } ),
        qr/needs a deadline/,
        'a policy that would fire before anybody could answer is refused'
    );
    like(
        err_of( sub {
            $box->ask( question => 'x', options => [ 'a', 'b' ], default => 'c' );
        } ),
        qr/is not one of its options/,
        'a default outside the options is refused'
    );
    like(
        err_of( sub { $box->ask( question => '   ' ) } ),
        qr/needs a question/,
        'and an empty question is not a question'
    );

    is_deeply( [ refs_under( $repo, 'refs/karr-foundation/' ) ], [],
        'none of the refusals wrote a ref' );

    my $id = $box->ask( question => 'no policy given' );
    is( $box->question($id)->{policy}, 'block',
        'the default policy is to wait: nothing runs on a guess' );
};

subtest 'an answer is checked against the options it was offered' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);
    my $id = $box->ask( question => 'Which?', options => [ 'a', 'b' ] );

    my $err = err_of( sub { $box->settle( $id, 'c' ) } );
    like( $err, qr/\ba\b.*\bb\b/, 'a value outside the options is refused, with the list' );
    ok( !$box->answer($id), 'and nothing was written' );

    like( err_of( sub { $box->settle( $id, '' ) } ), qr/empty/,
        'an empty answer is not an answer' );
    like( err_of( sub { $box->settle( 99, 'a' ) } ), qr/No question #99/,
        'answering a question nobody asked says so' );

    $box->settle( $id, 'c', force => 1 );
    is( $box->answer($id)->{answer}, 'c',
        'force is there for the answer the options did not anticipate' );
};

subtest 'resolve: open, answered, overdue, and what the policy says then' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);

    my $waiting = $box->ask( question => 'no deadline' );
    is( $box->resolve($waiting)->{state}, 'open', 'no deadline means simply open' );

    my $late = $box->ask( question => 'block', deadline => stamp(-60) );
    my $r = $box->resolve($late);
    is( $r->{state},  'overdue', 'a passed deadline is overdue' );
    is( $r->{policy}, 'block',   'and with policy block it stays waiting' );
    ok( !exists $r->{answer}, 'block never invents an answer' );

    my $fallback = $box->ask(
        question => 'default', policy => 'use_default',
        default  => 'cpan',    deadline => stamp(-60) );
    my $f = $box->resolve($fallback);
    is( $f->{state},  'overdue',     'the same state' );
    is( $f->{policy}, 'use_default', 'a different policy' );
    is( $f->{answer}, 'cpan',        'and the default is what it resolves to' );

    my $escalate = $box->ask(
        question => 'ai', policy => 'escalate_to_ai', deadline => stamp(-60) );
    my $e = $box->resolve($escalate);
    is( $e->{policy}, 'escalate_to_ai', 'escalation is a policy like the others' );
    ok( !exists $e->{answer}, 'and it has no answer of its own to give' );

    $box->settle( $fallback, 'darkpan' );
    my $answered = $box->resolve($fallback);
    is( $answered->{state},  'answered', 'an answer beats the deadline' );
    is( $answered->{answer}, 'darkpan',  'and beats the default' );

    is_deeply(
        [ map { $_->{id} } $box->open_questions ],
        [ $waiting, $late, $escalate ],
        'the open mailbox is everything nobody has answered, oldest first'
    );
    is( $box->resolve(404), undef, 'a question that does not exist resolves to nothing' );
};

subtest 'retention: answered questions age out, open ones never do' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox( $repo, keep_answered_days => 30 );

    my $old_open = $box->ask( question => 'nobody has answered this in a year' );
    my $old_done = $box->ask( question => 'settled long ago' );
    my $fresh    = $box->ask( question => 'settled just now' );
    $box->settle( $old_done, 'yes' );
    $box->settle( $fresh,    'yes' );

    # Age the settled answer by rewriting its stamp -- the alternative is a
    # test that takes a month.
    my $git = App::karr::Git->new( dir => "$repo" );
    my $ref = "refs/karr-foundation/questions/$old_done/answer";
    my $aged = $git->read_ref($ref);
    $aged =~ s/answered: \S+/answered: 2020-01-01T00:00:00Z/;
    $git->write_ref( $ref, $aged );

    my @gone = $box->prune_questions;
    is_deeply( \@gone, [$old_done], 'an answered question that aged out is dropped' );
    ok( $box->question($old_open), 'an open question is kept whatever its age' );
    ok( $box->question($fresh),    'and a recent answer is kept too' );
    is_deeply(
        [ refs_under( $repo, "refs/karr-foundation/questions/$old_done/" ) ], [],
        'both of the dropped question refs are gone'
    );

    # The same board, read by a mailbox that keeps answers forever: the one
    # remaining answer is aged the same way and still survives.
    my $fresh_ref = "refs/karr-foundation/questions/$fresh/answer";
    my $fresh_aged = $git->read_ref($fresh_ref);
    $fresh_aged =~ s/answered: \S+/answered: 2020-01-01T00:00:00Z/;
    $git->write_ref( $fresh_ref, $fresh_aged );

    my $off = mk_mailbox( $repo, keep_answered_days => 0 );
    is_deeply( [ $off->prune_questions ], [],
        'keep_answered_days 0 keeps everything, the same spelling max_runtime uses' );
    ok( $off->question($fresh), 'including an answer older than any policy' );
};

subtest 'asking prunes, so a mailbox nobody empties still has a bound' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox( $repo, keep_answered_days => 30 );
    my $id   = $box->ask( question => 'settled long ago' );
    $box->settle( $id, 'yes' );

    my $git  = App::karr::Git->new( dir => "$repo" );
    my $ref  = "refs/karr-foundation/questions/$id/answer";
    my $aged = $git->read_ref($ref);
    $aged =~ s/answered: \S+/answered: 2020-01-01T00:00:00Z/;
    $git->write_ref( $ref, $aged );

    my $next = $box->ask( question => 'a new one' );
    is( $box->question($next)->{question}, 'a new one',
        'the new question is there' );
    ok( !$box->answer($next),
        'and the pruned answer did not come with the id -- an id that comes '
      . 'round again is not a settled question' );
    is( $next, $id,
        'an id IS reused once the question that had it aged out: the ids are '
      . 'minted from what the mailbox holds, and the guard against an answer '
      . 'meeting the wrong question is the question text it names, not a '
      . 'counter that would have to survive a sync' );
};

subtest 'the CLI: ask raises one, answer settles it' => sub {
    my $repo = init_repo();
    my $cfg  = path( tempdir( CLEANUP => 1 ) )->child('config.yml');
    $cfg->spew_utf8( "hub: $repo\ndirs:\n  - $repo\n" );

    my $r = run_foundation( $repo, '--config', "$cfg",
        'ask', 'Which registry do we publish to?',
        '--options', 'cpan,darkpan', '--default', 'cpan',
        '--policy', 'use_default', '--wait', '3600',
        '--context', 'the release gate is waiting' );
    is( $r->{exit}, 0, 'ask succeeds' ) or diag "stderr: $r->{stderr}";
    like( $r->{stdout}, qr/#1/, 'and prints the id somebody has to answer' );

    my $box = mk_mailbox($repo);
    my $q   = $box->question(1);
    is( $q->{question}, 'Which registry do we publish to?', 'the text arrived' );
    is_deeply( $q->{options}, [ 'cpan', 'darkpan' ], 'the options were split on commas' );
    is( $q->{policy}, 'use_default', 'the policy arrived' );
    ok( $q->{deadline}, '--wait became a deadline everybody reads the same way' );
    is( $q->{context}, 'the release gate is waiting', 'and the context' );

    my $s = run_foundation( $repo, '--config', "$cfg",
        'answer', '1', 'darkpan', '--note', 'private release' );
    is( $s->{exit}, 0, 'answer succeeds' ) or diag "stderr: $s->{stderr}";
    is( $box->resolve(1)->{state},  'answered', 'the question is settled' );
    is( $box->resolve(1)->{answer}, 'darkpan',  'with what was typed' );

    my $again = run_foundation( $repo, '--config', "$cfg",
        'answer', '1', 'cpan' );
    isnt( $again->{exit}, 0, 'answering twice fails' );
    like( $again->{stderr}, qr/already answered/, 'and says why' );
    unlike( $again->{stderr}, qr/ at \S+ line \d+/, 'without a source location' );

    my $bad = run_foundation( $repo, '--config', "$cfg", 'wibble' );
    isnt( $bad->{exit}, 0, 'an unknown command fails' );
    like( $bad->{stderr}, qr/wibble/, 'naming what was typed' );

    my $usage = run_foundation( $repo, '--config', "$cfg", 'ask' );
    isnt( $usage->{exit}, 0, 'ask with no question fails' );
    like( $usage->{stderr}, qr/Usage: karr-foundation ask/, 'with a usage line' );
};

subtest 'the overview shows the open mailbox' => sub {
    my $repo = init_repo();
    my $cfg  = path( tempdir( CLEANUP => 1 ) )->child('config.yml');
    $cfg->spew_utf8( "hub: $repo\ndirs:\n  - $repo\n" );

    my $box = mk_mailbox($repo);
    my $open = $box->ask( question => 'Which registry?', options => [ 'cpan', 'darkpan' ] );
    my $late = $box->ask( question => 'Deploy tonight?', policy => 'use_default',
        default => 'no', deadline => stamp(-60) );
    my $done = $box->ask( question => 'Ship it?' );
    $box->settle( $done, 'yes' );

    my $r = run_foundation( $repo, '--config', "$cfg", '--status' );
    is( $r->{exit}, 0, 'the overview runs' ) or diag "stderr: $r->{stderr}";
    like( $r->{stdout}, qr/Which registry\?/,
        'an open question is on the dashboard -- a question nobody sees is a '
      . 'chain nobody unblocks' );
    unlike( $r->{stdout}, qr/Ship it\?/, 'a settled one is not' );
    like( $r->{stdout}, qr/#$open/, 'with the id to answer it by' );
    like( $r->{stdout}, qr/options: cpan, darkpan/, 'and what it offers' );
    like( $r->{stdout}, qr/overdue: use_default \(no\)/,
        'an overdue question says what it will resolve to if nobody gets there '
      . 'first -- which is the difference between one somebody must answer and '
      . 'one that answers itself' );
};

subtest 'set-refs cannot hand-write the mailbox, get-refs can still read it' => sub {
    my $repo = init_repo();
    my $box  = mk_mailbox($repo);
    my $id   = $box->ask( question => 'Which registry?' );
    my $git  = $box->git;

    for my $ref ( "refs/karr-foundation/questions/$id/ask",
        "refs/karr-foundation/questions/$id/answer" )
    {
        my $err = err_of( sub { $git->validate_helper_ref( $ref, for_write => 1 ) } );
        like( $err, qr/karr-foundation/, "$ref cannot be written by hand" );
        ok( eval { $git->validate_helper_ref($ref); 1 }, "$ref can still be read" )
            or diag $@;
    }

    my $r = run_karr( $repo, 'set-refs',
        "refs/karr-foundation/questions/$id/answer", 'yes' );
    isnt( $r->{exit}, 0, 'the CLI refuses it' );
    like( $r->{stderr}, qr/cannot be set by hand/, 'and says so' );
    ok( !$box->answer($id), 'nothing was written' );

    my $g = run_karr( $repo, 'get-refs',
        "refs/karr-foundation/questions/$id/ask" );
    is( $g->{exit}, 0, 'reading one is fine' );
    like( $g->{stdout}, qr/Which registry\?/, 'and shows the question' );
};
}

# =========================================================================
# 213-foundation-plan-cli.t
# =========================================================================
{
    package K402::T213;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Cwd qw( abs_path getcwd );

use App::karr::Git;
use App::karr::Encoding qw( yaml_load );
use App::karr::Foundation;
use App::karr::Foundation::ChainStore;

# Ticket #213: karr-foundation gets a command that writes a chain.
#
# Before it, App::karr::Foundation::ChainStore->write_chain was the only way in
# -- Perl API -- so the one writer that is not a person, the coordination
# agent (#210), was handed a `perl -MApp::karr::Foundation::ChainStore -e ...`
# one-liner in its prompt and asked to type it out. That was the single place
# where karr gave an agent Perl instead of a command, and it meant a rename
# inside that class broke a prompt rather than a call: silently, and only on
# the tick where a plan was wanted.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. The chain arrives as a DOCUMENT on stdin (or --input), not as options.
#      A chain is a DAG and a DAG is nested; the writer that matters most
#      already produces structure. YAML, and JSON through the same parser.
#   2. It REPLACES the chain, it does not append. Only steps whose chain id
#      matches the header are ever ready, so an append would be a new chain
#      over the old steps and the new ones -- a merge with rules of its own.
#   3. Validation is the store's, and nothing is written when it fails: a
#      document karr will not take leaves the chain in the hub exactly as it
#      was, and the writer gets a sentence rather than a Perl error.
#   4. The exit-code contract holds (ADR 0002): a bad invocation is 2, a bad
#      document is 1 -- the document is data, not argv.
#   5. The coordination agent's prompt names the command and no longer carries
#      Perl for it to type.
#
# No agent is ever started: the only invocations here write or check a chain,
# and the prompt is built in-process without dispatching it.

my $ROOT = abs_path('.');

# bin/karr-foundation in-process (t/lib/TestKarr.pm): these write and check a
# chain, nothing about the process itself (k402).
sub run_foundation {
    my ( %arg ) = @_;
    my $cwd = $arg{cwd} // $ROOT;
    return TestKarr::run_foundation_stdin( $cwd, $arg{stdin}, @{ $arg{argv} } )
        if defined $arg{stdin};
    return TestKarr::run_foundation( $cwd, @{ $arg{argv} } );
}

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'fleet@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Fleet' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

# A config in a directory of its own, so agents.state and assignment.yml never
# land next to somebody's real fleet.
sub write_config {
    my ( $body ) = @_;
    my $cfg = path( tempdir( CLEANUP => 1 ) )->child('config.yml');
    $cfg->spew_utf8($body);
    return "$cfg";
}

sub store {
    my ( $repo ) = @_;
    return App::karr::Foundation::ChainStore->new(
        git => App::karr::Git->new( dir => "$repo" ) );
}

sub step_refs {
    my ( $repo ) = @_;
    my @refs = sort( split /\n/,
        `git -C '$repo' for-each-ref --format='%(refname)' 'refs/karr-foundation/chain/'` );
    return \@refs;
}

my $FOUR_STEPS = <<'CHAIN';
steps:
  - id: docs
    kind: shell
    repo: /srv/docs-site
    command: ./build-docs.sh
    precheck: board_actionable == yes
  - id: smoke
    kind: shell
    repo: /srv/webapp
    command: ./smoke-test.sh
  - id: registry
    kind: question
    needs: [ docs, smoke ]
  - id: publish
    kind: shell
    repo: /srv/webapp
    needs: [ registry ]
    command: ./publish.sh
limits:
  concurrent: 2
note: release 0.6
CHAIN

# A hub, a config naming it, and nothing else: writing a chain discovers no
# board and runs nothing.
sub fleet {
    my $hub = init_repo();
    my $cfg = write_config("hub: $hub\ndirs:\n  - $hub\n");
    return ( $hub, $cfg );
}

# ------------------------------------------------------- the document arrives

subtest 'a YAML document on stdin becomes the chain in the hub' => sub {
    my ( $hub, $cfg ) = fleet();

    my $r = run_foundation(
        cwd   => $hub,
        argv  => [ '--config', $cfg, 'plan' ],
        stdin => $FOUR_STEPS,
    );
    is( $r->{exit}, 0, 'plan exits 0' ) or diag "stderr: $r->{stderr}";

    my $header = store($hub)->header;
    like( $r->{stdout}, qr/\QWrote chain $header->{id}\E: 4 step\(s\)/,
        'it names the chain id it wrote and how many steps' );
    like( $r->{stdout}, qr/execute it with: karr-foundation chain/,
        'and the command that runs it' );
    like( $r->{stdout}, qr/^\s+publish\s+shell, in \/srv\/webapp, needs registry$/m,
        'each step is told back: what it is, where, and what it waits for' );

    is_deeply( step_refs($hub), [
        'refs/karr-foundation/chain/meta',
        'refs/karr-foundation/chain/step/docs',
        'refs/karr-foundation/chain/step/publish',
        'refs/karr-foundation/chain/step/registry',
        'refs/karr-foundation/chain/step/smoke',
    ], 'one ref per step plus the header' );

    is_deeply( $header->{limits}, { concurrent => 2 },
        "the header carries the document's limits, untouched" );
    is( $header->{note}, 'release 0.6', 'and its note' );

    my %by_id = map { $_->{id} => $_ } store($hub)->steps;
    is( $by_id{registry}{kind}, 'question', 'a step keeps its kind' );
    is_deeply( $by_id{registry}{needs}, [ 'docs', 'smoke' ], 'and its edges' );
    is( $by_id{docs}{precheck}, 'board_actionable == yes', 'and its precheck' );
    is( $by_id{publish}{command}, './publish.sh', 'and its command' );

    # The point of writing one: what the CLI wrote is what the executor reads.
    # ready_steps only returns steps whose chain id matches the header, so this
    # fails the moment the two halves stop being written together.
    is_deeply( [ sort map { $_->{id} } store($hub)->ready_steps ],
        [ 'docs', 'smoke' ],
        'the chain is executable: the steps with no edge are ready at once' );
};

subtest 'JSON is a chain document, and so is a bare list of steps' => sub {
    my ( $hub, $cfg ) = fleet();

    # JSON needs no flag: it goes through the same parser YAML does.
    my $json = '{"steps":[{"id":"one","kind":"ticket","repo":"/srv/x",'
             . '"ticket":41},{"id":"two","kind":"plan","needs":["one"]}],'
             . '"limits":{"concurrent":3}}';
    my $r = run_foundation(
        cwd => $hub, argv => [ '--config', $cfg, 'plan' ], stdin => $json );
    is( $r->{exit}, 0, 'a JSON document is accepted' ) or diag $r->{stderr};
    is_deeply( [ map { $_->{id} } store($hub)->steps ], [ 'one', 'two' ],
        'and lands as steps' );
    is_deeply( store($hub)->header->{limits}, { concurrent => 3 },
        'with its header' );
    like( $r->{stdout}, qr/one\s+ticket #41, in \/srv\/x/,
        'a ticket step is told back with its card, not with "ticket, ticket"' );

    # A bare list IS the step list -- which is what write_chain's own first
    # argument looks like, so a planner that wrote only steps wrote a document.
    my $r2 = run_foundation(
        cwd  => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => "- id: alone\n  kind: plan\n" );
    is( $r2->{exit}, 0, 'a bare list is a document too' ) or diag $r2->{stderr};
    is_deeply( [ map { $_->{id} } store($hub)->steps ], [ 'alone' ],
        'and it is the steps' );
};

subtest '--input reads the document from a file instead of stdin' => sub {
    my ( $hub, $cfg ) = fleet();
    my $file = path( tempdir( CLEANUP => 1 ) )->child('chain.yml');
    $file->spew_utf8($FOUR_STEPS);

    my $r = run_foundation(
        cwd => $hub, argv => [ '--config', $cfg, 'plan', '--input', "$file" ] );
    is( $r->{exit}, 0, '--input exits 0' ) or diag "stderr: $r->{stderr}";
    is( scalar( store($hub)->steps ), 4, 'and writes the same four steps' );

    my $missing = run_foundation( cwd => $hub,
        argv => [ '--config', $cfg, 'plan', '--input', "$file.nope" ] );
    is( $missing->{exit}, 1, 'an unreadable --input is a runtime failure' );
    like( $missing->{stderr}, qr/\QCould not read\E/,
        'named as the caller path it is, with no karr call site' );
    unlike( $missing->{stderr}, qr/App\/karr/,
        'no module path leaks into the message' );
};

# --------------------------------------------------------- replace, not append

subtest 'a second plan replaces the chain, it does not add to it' => sub {
    my ( $hub, $cfg ) = fleet();
    run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => $FOUR_STEPS );
    my $first = store($hub)->header->{id};

    my $r = run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => "steps:\n  - id: only\n    kind: plan\n" );
    is( $r->{exit}, 0, 'the second plan exits 0' ) or diag $r->{stderr};

    is_deeply( [ map { $_->{id} } store($hub)->steps ], [ 'only' ],
        'the steps of the old chain are gone, not merged with the new one' );
    isnt( store($hub)->header->{id}, $first, 'and the chain id is a new one' );
    is( store($hub)->header->{note}, undef,
        'a header key the new document does not carry is gone with it' );
};

subtest 'a chain with a running step is refused unless --force' => sub {
    my ( $hub, $cfg ) = fleet();
    run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => $FOUR_STEPS );
    store($hub)->update_step( 'docs', sub {
        my ( $step ) = @_;
        $step->{state} = 'running';
        return $step;
    } );
    my $before = store($hub)->header->{id};

    my $r = run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => "steps:\n  - id: only\n    kind: plan\n" );
    is( $r->{exit}, 1, 'replacing a chain that is still running is refused' );
    like( $r->{stderr}, qr/still has 1 running step\(s\) \(docs\)/,
        'and says which step' );
    is( store($hub)->header->{id}, $before, 'the chain in the hub is untouched' );
    is( scalar( store($hub)->steps ), 4, 'with all its steps' );

    my $forced = run_foundation( cwd => $hub,
        argv  => [ '--config', $cfg, 'plan', '--force' ],
        stdin => "steps:\n  - id: only\n    kind: plan\n" );
    is( $forced->{exit}, 0, '--force replaces it anyway' ) or diag $forced->{stderr};
    is_deeply( [ map { $_->{id} } store($hub)->steps ], [ 'only' ],
        'and the running step is gone with the chain it belonged to' );
};

subtest '--dry-run checks a chain and writes nothing' => sub {
    my ( $hub, $cfg ) = fleet();
    run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => "steps:\n  - id: kept\n    kind: plan\n" );
    my $before = store($hub)->header->{id};

    my $ok = run_foundation( cwd => $hub,
        argv => [ '--config', $cfg, 'plan', '--dry-run' ], stdin => $FOUR_STEPS );
    is( $ok->{exit}, 0, 'a valid chain checks out' ) or diag $ok->{stderr};
    like( $ok->{stdout}, qr/The chain is valid: 4 step\(s\), nothing written/,
        'and says so, with the steps it read' );
    like( $ok->{stdout}, qr/registry\s+question, needs docs, smoke/,
        'told back the same way a written one is' );
    is( store($hub)->header->{id}, $before, 'the chain in the hub is untouched' );
    is_deeply( [ map { $_->{id} } store($hub)->steps ], [ 'kept' ],
        'and so are its steps' );

    my $bad = run_foundation( cwd => $hub,
        argv  => [ '--config', $cfg, 'plan', '--dry-run' ],
        stdin => "steps:\n  - id: a\n    kind: wibble\n" );
    is( $bad->{exit}, 1, 'and a chain that is wrong still fails the check' );
    like( $bad->{stderr}, qr/unknown kind 'wibble'/, 'saying what is wrong' );
};

# ------------------------------------------------------------ bad documents

subtest 'a document karr will not take leaves the chain in the hub alone' => sub {
    my ( $hub, $cfg ) = fleet();
    run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => $FOUR_STEPS );
    my $before = store($hub)->header->{id};
    my $refs   = step_refs($hub);

    my @refused = (
        [ 'a scalar is not a document', "just a string\n",
          qr/A chain document is a list of steps, or a mapping/ ],
        [ 'a document with nothing in it', "# nothing here\n",
          qr/The chain document is empty/ ],
        [ 'a mapping without steps', "limits:\n  concurrent: 2\n",
          qr/A chain document needs a 'steps:' list/ ],
        [ 'steps that are not a list', "steps: nope\n",
          qr/'steps:' must be a list of steps/ ],
        [ 'an empty steps list', "steps: []\n",
          qr/A chain needs at least one step/ ],
        [ 'a misspelled header key', "steps:\n  - id: a\n    kind: plan\nlimit: 4\n",
          qr/no 'limit' key \(it takes: limits, note, planner, steps\)/ ],
        [ 'force as a document key', "steps:\n  - id: a\n    kind: plan\nforce: true\n",
          qr/--force on the command line, not something the plan grants itself/ ],
        [ 'limits that are not a mapping', "steps:\n  - id: a\n    kind: plan\nlimits: 4\n",
          qr/'limits:' must be a mapping/ ],
        [ 'a note that is a structure', "steps:\n  - id: a\n    kind: plan\nnote:\n  a: b\n",
          qr/'note:' must be a plain value/ ],
        [ 'YAML that does not parse', "steps: [unclosed\n",
          qr/not valid YAML or JSON/ ],
        [ 'an unknown kind', "steps:\n  - id: a\n    kind: wibble\n",
          qr/unknown kind 'wibble'/ ],
        [ 'a step with no id', "steps:\n  - kind: plan\n",
          qr/A chain step needs an id/ ],
        [ 'a ticket step with no ticket', "steps:\n  - id: a\n    kind: ticket\n    repo: /srv/x\n",
          qr/needs a ticket id/ ],
        [ 'a step naming an agent', "steps:\n  - id: a\n    kind: plan\n    agent: minimax\n",
          qr/names an agent: the chain is shared state/ ],
        [ 'a duplicate id', "steps:\n  - id: a\n    kind: plan\n  - id: a\n    kind: plan\n",
          qr/id 'a' is used twice/ ],
        [ 'an edge out of the chain', "steps:\n  - id: a\n    kind: plan\n    needs: [ zz ]\n",
          qr/needs 'zz', which is not in this chain/ ],
        [ 'a cycle', "steps:\n  - id: a\n    kind: plan\n    needs: [ b ]\n"
                   . "  - id: b\n    kind: plan\n    needs: [ a ]\n",
          qr/has a cycle through step\(s\) a, b/ ],
        [ 'a precheck nobody can read', "steps:\n  - id: a\n    kind: plan\n    precheck: wat\n",
          qr/cannot read precheck 'wat' \(expected: <fact> == <value>/ ],
    );

    for my $case ( @refused ) {
        my ( $what, $document, $expect ) = @$case;
        my $r = run_foundation( cwd => $hub,
            argv => [ '--config', $cfg, 'plan' ], stdin => $document );
        is( $r->{exit}, 1, "$what: refused as a runtime failure" );
        like( $r->{stderr}, $expect, "$what: with a sentence about it" );
        unlike( $r->{stderr}, qr/ at \S+ line \d+/,
            "$what: and no Perl call site in it" );
    }

    is( store($hub)->header->{id}, $before,
        'after all of them the chain in the hub is the one that was there' );
    is_deeply( step_refs($hub), $refs, 'with exactly its refs' );
};

subtest 'the exit-code contract holds for plan (ADR 0002)' => sub {
    my ( $hub, $cfg ) = fleet();

    # 2: you called this wrong. The document is data and arrives on stdin, so a
    # positional argument is a surplus one.
    my $surplus = run_foundation( cwd => $hub,
        argv => [ '--config', $cfg, 'plan', 'chain.yml' ], stdin => $FOUR_STEPS );
    is( $surplus->{exit}, 2, 'a surplus positional is a usage error' );
    like( $surplus->{stderr}, qr/\AUsage: karr-foundation plan/,
        'on the marker bin/karr-foundation keys the split on' );

    my $bogus = run_foundation( cwd => $hub,
        argv => [ '--config', $cfg, 'plan', '--totally-bogus' ] );
    is( $bogus->{exit}, 2, 'an unknown option is one too' );

    # 1: the invocation was right, what arrived was not.
    my $empty = run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ] );
    is( $empty->{exit}, 1, 'an empty stdin is a runtime failure' );
    like( $empty->{stderr}, qr/No chain document received on stdin/,
        'and says the pipe was empty' );

    my $nohub = run_foundation( cwd => $hub,
        argv  => [ '--config', write_config("dirs:\n  - $hub\n") , 'plan' ],
        stdin => $FOUR_STEPS );
    is( $nohub->{exit}, 1, 'a fleet with no hub cannot be planned for' );
    like( $nohub->{stderr}, qr/No usable hub repository/,
        'and is told where a hub is named' );

    is( scalar( store($hub)->steps ), 0, 'none of that wrote a chain' );
};

subtest 'the document crosses the octet boundary exactly once' => sub {
    my ( $hub, $cfg ) = fleet();
    my $note = "Gr\x{f6}\x{df}e \x{2014} \x{4e2d}\x{6587}";

    my $r = run_foundation( cwd => $hub, argv => [ '--config', $cfg, 'plan' ],
        stdin => "steps:\n  - id: a\n    kind: shell\n    repo: /srv/x\n"
               . "    command: echo \x{2764}\n"
               . "note: $note\n" );
    is( $r->{exit}, 0, 'a document with non-ASCII in it is accepted' )
        or diag "stderr: $r->{stderr}";

    is( store($hub)->header->{note}, $note,
        'and the note comes back as the characters that went in' );
    my ( $step ) = store($hub)->steps;
    is( $step->{command}, "echo \x{2764}", 'so does a step field' );
};

# ------------------------------------------------- what the planner is told

subtest 'the coordination agent is given the command, not Perl to type' => sub {
    my ( $hub, $cfg ) = fleet();
    path($cfg)->spew_utf8( <<"CONFIG" );
hub: $hub
dirs:
  - $hub
agents:
  planner:
    command: /bin/true
    role: coordinator
CONFIG

    my $foundation = App::karr::Foundation->new( config => $cfg );
    my $coordinator = $foundation->_coordinator;
    ok( $coordinator->configured, 'the fleet marks a coordination agent' );
    $coordinator->want( step => 4, reason => 'kind: plan is not executed here' );
    my $prompt = $coordinator->prompt( $coordinator->wanted );

    unlike( $prompt, qr/perl -M/,
        'the prompt no longer carries a perl one-liner (#213)' );
    unlike( $prompt, qr/write_chain/,
        'nor the name of the storage method it called' );
    like( $prompt, qr/karr-foundation --config '\Q$cfg\E' plan <</,
        'it is told the command, with the config the fleet was started with' );
    like( $prompt, qr/karr-foundation --config '\Q$cfg\E' ask /,
        'and the mailbox command carries it for the same reason' );
    like( $prompt, qr/REPLACES the chain/,
        'and that writing one replaces what is there' );

    # The prompt is worth nothing if the shape in it is not one karr takes, so
    # the document the agent is shown is run through the parser it will meet.
    my ( $document ) = $prompt =~ /plan <<'CHAIN'\n(.*?)\n\s*CHAIN\n/s;
    ok( $document, 'the prompt shows a whole document' );
    $document =~ s/^ {5}//mg;
    my ( $steps, %header ) = store($hub)->parse_chain_document(
        yaml_load($document) );
    is( scalar @$steps, 2, 'which parses as a chain document' );
    my $validated = store($hub)->validate_chain($steps);
    is_deeply( [ map { $_->{id} } @$validated ], [ '1', '2' ],
        'and validates as a chain' );
};

();
}

done_testing;
