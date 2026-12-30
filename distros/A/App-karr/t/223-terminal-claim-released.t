#!/usr/bin/env perl
# Claim leases: a finished card is not guarded (k223), a reopened one is free
# again (k224), an expired claim is taken over out loud (k177), and the timeout
# arithmetic itself (k63/k57, once t/72). Each part was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit ();    # each git part skips itself; the rest runs without git

#### from t/223-terminal-claim-released.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T223;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Time::Piece;

use App::karr::Config;
use App::karr::Task;
use App::karr::Error qw( set_original_argv );
use MockStore;

# Ticket #223. App::karr::Role::ClaimTimeout::check_claim knew four cases --
# unclaimed, the claimant matches, the claim expired, otherwise refuse -- and
# not one of them asked what status the card was in. So the agent that finished
# a card went on guarding it for the rest of claim_timeout (1h by default):
#
#   karr move 1 done --claim alpha-one
#   karr edit 1 -a "a late note"   -> Task 1 is claimed by alpha-one
#   karr move 1 todo               -> Task 1 is claimed by alpha-one
#   karr archive 1                 -> Task 1 is claimed by alpha-one
#
# CONTEXT.md defines a Claim as the lease an agent holds *while working* a task
# and calls it released once the task reaches a terminal status, with
# claimed_by kept there for provenance -- which is why `karr board` prints no
# claimant on a finished card and does not count it in its "N claimed" footer.
# The name the refusal demanded was therefore one the board deliberately hides,
# and the guard was never a lock anyway: `karr edit ID --release` takes any
# claim off without knowing whose it is.
#
# What this pins, in both directions:
#
#   * a card in a terminal status is not guarded, for all five commands that
#     apply the rule (edit, move, delete, archive, handoff);
#   * a card in a working status still is, for the same five -- the fix must
#     stay a fifth case and not become a deleted guard;
#   * "terminal" is the board's own word (App::karr::Config/is_terminal_status),
#     so a board that ends in `shipped` releases claims there and nowhere else;
#   * the expired-claim trace of ticket #177 survives on a terminal card, which
#     is why the new case is checked after the expiry test rather than before
#     it.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _setup_repo {
    my (%opt) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
      or die 'git config failed';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
      or die 'git config failed';

    is( _run_karr( $repo, 'init', '--name', 'Ticket223 Board' )->{exit}, 0,
        'setup: karr init exits 0' );

    for my $n ( 1 .. ( $opt{tasks} || 1 ) ) {
        is( _run_karr( $repo, 'create', "Card $n" )->{exit}, 0,
            "setup: card $n created" );
    }

    return $repo;
}

sub _field_of {
    my ( $repo, $id, $label ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    my ($value) = $rv->{stdout} =~ /^\Q$label\E:\s+(\S+)/m;
    return defined $value ? $value : '';
}

my $HOLDER = 'agent-holder';
my $OTHER  = 'agent-other';

subtest 'a finished card is not guarded by the claim of whoever finished it' => sub {
    my $repo = _setup_repo( tasks => 6 );

    is( _run_karr( $repo, 'move', '1,2,3,4,5,6', 'in-progress',
            '--claim', $HOLDER )->{exit}, 0, 'the holder claims all six cards' );
    is( _run_karr( $repo, 'move', '1,2,3,4,5,6', 'done',
            '--claim', $HOLDER )->{exit}, 0, 'and finishes all six' );

    # The claim is still on the card -- the field is provenance, and this test
    # is not about removing it.
    is( _field_of( $repo, 1, 'Claimed' ), $HOLDER,
        "the finisher's name is still on the card" );

    subtest 'edit: the late note the ticket was written about' => sub {
        my $rv = _run_karr( $repo, 'edit', '1', '-a', 'a late note' );
        is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
        unlike( $rv->{stderr}, qr/is claimed by/, 'nothing refused' );
        like( _run_karr( $repo, 'show', '1' )->{stdout}, qr/a late note/,
            'and the note really landed in the body' );
    };

    subtest 'move: reopening a finished card' => sub {
        my $rv = _run_karr( $repo, 'move', '2', 'todo' );
        is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
        unlike( $rv->{stderr}, qr/is claimed by/, 'nothing refused' );
        is( _field_of( $repo, 2, 'Status' ), 'todo', 'and the card is open again' );
    };

    subtest 'archive: the routine end of finished work' => sub {
        my $rv = _run_karr( $repo, 'archive', '3' );
        is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
        unlike( $rv->{stderr}, qr/is claimed by/, 'nothing refused' );
        is( _field_of( $repo, 3, 'Status' ), 'archived', 'and the card is archived' );
    };

    subtest 'delete, which passes no claimant at all' => sub {
        my $rv = _run_karr( $repo, 'delete', '4', '--yes' );
        is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
        unlike( $rv->{stderr}, qr/is claimed by/, 'nothing refused' );
        like( _run_karr( $repo, 'show', '4' )->{stderr}, qr/not found/,
            'and the card is gone' );
    };

    subtest 'handoff under a name that is not the holder' => sub {
        my $rv = _run_karr( $repo, 'handoff', '5', '--claim', $OTHER,
            '--note', 'back for another look' );
        is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
        unlike( $rv->{stderr}, qr/is claimed by/, 'nothing refused' );
        is( _field_of( $repo, 5, 'Status' ), 'review', 'and the card went back' );
    };

    subtest 'archived is terminal too, not just the done column' => sub {
        is( _run_karr( $repo, 'move', '6', 'archived', '--claim', $HOLDER )->{exit},
            0, 'the holder archives its own card' );

        my $rv = _run_karr( $repo, 'edit', '6', '-a', 'a note on an archived card' );
        is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
        unlike( $rv->{stderr}, qr/is claimed by/, 'nothing refused' );
    };
};

subtest 'a card that is still being worked on is guarded exactly as before' => sub {
    my $repo = _setup_repo( tasks => 6 );

    is( _run_karr( $repo, 'move', '1,2,3,4,5', 'in-progress',
            '--claim', $HOLDER )->{exit}, 0, 'the holder claims all five cards' );

    my %refused = (
        'edit'    => [ 'edit',    '1', '-a', 'not mine to write on' ],
        'move'    => [ 'move',    '2', 'review' ],
        'archive' => [ 'archive', '3' ],
        'delete'  => [ 'delete',  '4', '--yes' ],
        'handoff' => [ 'handoff', '5', '--claim', $OTHER ],
    );

    for my $cmd ( sort keys %refused ) {
        my $rv = _run_karr( $repo, @{ $refused{$cmd} } );
        isnt( $rv->{exit}, 0, "$cmd is still refused on a live claim" );
        like( $rv->{stderr}, qr/is claimed by \Q$HOLDER\E/,
            "...and still names the holder ($cmd)" );
        unlike( $rv->{stderr}, qr/expired claim/,
            "...and says nothing about expiry, because nothing expired ($cmd)" );
    }

    my $free = _run_karr( $repo, 'move', '6', 'in-progress', '--claim', $OTHER );
    is( $free->{exit}, 0, 'an unclaimed card moves as before' ) or diag $free->{stderr};
    unlike( $free->{stderr}, qr/expired claim/, 'with no claim to step over' );

    is( _field_of( $repo, 1, 'Status' ), 'in-progress',
        'and every card is still where its holder left it' );
    is( _field_of( $repo, 4, 'Claimed' ), $HOLDER, 'claim intact' );
};

# ---------------------------------------------------------------------------
# The rule reads the board's terminal statuses, never a literal `done`.
# ---------------------------------------------------------------------------

{
    package ClaimConsumer;
    use Moo;
    has store => ( is => 'ro' );
    # The other two names the role requires. Nothing here prints: quiet keeps
    # expired_claim_report's human copy out of the test output while its return
    # value is still the pair the assertions read.
    sub json  { 0 }
    sub quiet { 1 }
    with 'App::karr::Role::ClaimTimeout';
}

sub _consumer_for {
    my (@statuses) = @_;
    my $ec = { %{ App::karr::Config->default_config } };
    $ec->{statuses} = [@statuses] if @statuses;
    return ClaimConsumer->new( store => MockStore->new( ec => $ec ) );
}

sub _claimed_card {
    my ( $status, $secs_ago ) = @_;
    return App::karr::Task->new(
        id         => 1,
        title      => 'Claimed card',
        status     => $status,
        claimed_by => $HOLDER,
        claimed_at => gmtime( time - ( $secs_ago // 5 ) )->datetime . 'Z',
    );
}

# The answer plus the reason, so a check_claim that died of something other
# than the claim rule -- a missing method on the store, say -- cannot read as
# "the card was guarded".
sub _answer_of {
    my ( $consumer, $status ) = @_;
    # The refusal appends the caller's own command line with --claim HOLDER
    # when App::karr::Error/original_argv was recorded (ticket #269). The CLI
    # subtests above recorded theirs, and this direct call has none of its own
    # -- so the recorded one is cleared, and the message is pinned as the
    # no-argv shape: prose plus the release door, and nothing else.
    set_original_argv();
    my $ok = eval { $consumer->check_claim( _claimed_card($status), $OTHER ) };
    return $ok ? 'allowed' : $@;
}

subtest 'terminal is whatever the board calls terminal' => sub {
    my $default = _consumer_for();
    is( _answer_of( $default, 'done' ), 'allowed',
        'default board: a claim on `done` guards nothing' );
    like( _answer_of( $default, 'review' ),
        qr/\ATask 1 is claimed by \Q$HOLDER\E:\n  karr edit 1 --release\n\z/,
        'default board: a claim on `review` still guards the card' );

    # A board imported from kanban-md may end anywhere; `done` is not even a
    # column here, and `shipped` is the finished one (ticket #67/#98).
    my $custom = _consumer_for(qw( backlog doing shipped archived ));
    is( _answer_of( $custom, 'shipped' ), 'allowed',
        'custom board: a claim on `shipped` guards nothing' );
    is( _answer_of( $custom, 'archived' ), 'allowed',
        'custom board: `archived` is terminal here too' );
    like( _answer_of( $custom, 'doing' ),
        qr/\ATask 1 is claimed by \Q$HOLDER\E:\n  karr edit 1 --release\n\z/,
        'custom board: a claim on `doing` still guards the card' );

    # And the boards really do disagree: `done` is not a column on the custom
    # board, so nothing there releases the claim for it.
    like( _answer_of( $custom, 'done' ),
        qr/\ATask 1 is claimed by \Q$HOLDER\E:\n  karr edit 1 --release\n\z/,
        'custom board: `done` is no longer the magic word' );
};

subtest 'an expired claim on a finished card is still reported (#177)' => sub {
    # Order, not decoration: the terminal case is checked after the expiry
    # test, so a takeover that would have been recorded before still is.
    # karr-foundation reads that record for the holder's name.
    my $c = _consumer_for();
    ok( $c->check_claim( _claimed_card( 'done', 7200 ), $OTHER ),
        'the call goes through' );
    my %report = $c->expired_claim_report(1);
    is( $report{expired_claim}{held_by}, $HOLDER,
        'and the expired claim it stepped over is still on the record' );
};
}

#### from t/177-expired-claim-takeover.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T177;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use App::karr::Git;

# Ticket #177, the behavioural half of #176. An expired claim no longer blocks
# anybody -- that is what claim_timeout is *for*, and this test does not try to
# take it back. What it pins is that stepping over one is no longer silent.
#
# Before this change the two halves of the same mismatch answered completely
# differently:
#
#   live claim, other name      refused, exit 1, "Task 1 is claimed by <A>"
#   expired claim, other name   "Handed off task 1 -> review", exit 0, card
#                               re-stamped to <B>, nothing said anywhere
#
# So the one signal that names the previous holder disappeared exactly when it
# was most useful: an agent that lost its own claim name (#176, `karr agentname`
# mints a fresh one per call) got a success instead of the hint, and
# karr-foundation -- which attributes stalls per claim name -- had its
# attribution moved to a name nobody held, with no record that the card had ever
# belonged to someone else.
#
# App::karr::Role::ClaimTimeout::check_claim now records the override and the
# commands emit it after the write lands, the way
# App::karr::Role::DependencyCheck already reports unsatisfied dependencies:
# STDERR for humans, the `expired_claim` pair under --json, silenced by --quiet.
# Return value and exit code are deliberately unchanged.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _setup_repo {
    my (%opt) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
      or die 'git config failed';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
      or die 'git config failed';

    my $init = _run_karr( $repo, 'init', '--name', 'Ticket177 Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    for my $n ( 1 .. ( $opt{tasks} || 1 ) ) {
        my $rv = _run_karr( $repo, 'create', "Task $n" );
        is( $rv->{exit}, 0, "task $n created" ) or diag $rv->{stderr};
    }

    return $repo;
}

my $HOLDER  = 'agent-holder';
my $TAKEOVER = 'agent-takeover';

# The one sentence every command has to produce, whoever is stepping over the
# claim -- including the two that pass no claimant at all.
sub _trace_re {
    my ( $id, $holder ) = @_;
    return qr/task \Q$id\E: overriding the expired claim held by \Q$holder\E/;
}

subtest 'an expired claim taken over by another name is reported' => sub {
    my $repo = _setup_repo( tasks => 6 );

    my $claim = _run_karr( $repo, 'move', '1,2,3,4,5,6', 'in-progress',
        '--claim', $HOLDER );
    is( $claim->{exit}, 0, 'all six tasks claimed by the holder' )
      or diag $claim->{stderr};

    # Stamp every claim long ago instead of waiting for one to run out (k402):
    # past the default claim_timeout, so every card below is expired.
    my $git = App::karr::Git->new( dir => $repo );
    for my $id ( 1 .. 6 ) {
        my $task = $git->load_task_ref($id);
        $task->claimed_at('2020-01-01T00:00:00Z');
        $git->save_task_ref($task);
    }

    subtest 'handoff under a different name' => sub {
        my $r = _run_karr( $repo, 'handoff', '1', '--claim', $TAKEOVER,
            '--note', 'x' );

        # Unchanged, and deliberately so: an expired claim must not start
        # blocking anybody just because it is now audible.
        is( $r->{exit}, 0, 'the handoff still succeeds' ) or diag $r->{stderr};
        like( $r->{stdout}, qr/Handed off task 1/, '...and still says so' );

        like( $r->{stderr}, _trace_re( 1, $HOLDER ),
            'STDERR names the holder the takeover stepped over' );

        my $show = _run_karr( $repo, 'show', '1' );
        like( $show->{stdout}, qr/^Claimed:\s+\Q$TAKEOVER\E$/m,
            'the card really did change hands' );
    };

    subtest 'archive, which passes no claimant at all' => sub {
        my $r = _run_karr( $repo, 'archive', '2' );
        is( $r->{exit}, 0, 'the archive still succeeds' ) or diag $r->{stderr};
        like( $r->{stderr}, _trace_re( 2, $HOLDER ),
            'a card archived out from under an expired claim says whose it was' );
    };

    subtest 'delete, which checks the claim twice' => sub {
        my $r = _run_karr( $repo, 'delete', '3', '--yes' );
        is( $r->{exit}, 0, 'the delete still succeeds' ) or diag $r->{stderr};

        # Delete applies the rule once outside the guard (to decide whether to
        # prompt) and again inside delete_task_guarded, against the revision it
        # removes. Two checks, one card, one line: the record is keyed by task
        # id and replaced, not appended to.
        my @lines = ( $r->{stderr} =~ /(overriding the expired claim)/g );
        is( scalar @lines, 1,
            'the two check_claim calls on the delete path report once, not twice' )
          or diag $r->{stderr};
        like( $r->{stderr}, _trace_re( 3, $HOLDER ), '...and it names the holder' );
    };

    subtest 'the holder continuing under its own name is not reported' => sub {
        # check_claim answers "the current claimant may always proceed" before
        # it ever asks about expiry, so a long-running agent that outlives its
        # own claim_timeout gets no warning about itself.
        my $r = _run_karr( $repo, 'move', '4', 'review', '--claim', $HOLDER );
        is( $r->{exit}, 0, 'the holder still moves its own card' )
          or diag $r->{stderr};
        unlike( $r->{stderr}, qr/expired claim/,
            'no trace: nothing changed hands' );
    };

    subtest '--quiet silences the human copy' => sub {
        my $r = _run_karr( $repo, 'move', '5', 'review', '--claim', $TAKEOVER,
            '--quiet' );
        is( $r->{exit}, 0, 'the move still succeeds under --quiet' )
          or diag $r->{stderr};
        unlike( $r->{stderr}, qr/expired claim/,
            '--quiet silences the takeover line like every other warning' );
    };

    subtest '--json carries the pair instead of the line' => sub {
        my $r = _run_karr( $repo, 'handoff', '6', '--claim', $TAKEOVER,
            '--note', 'x', '--json' );
        is( $r->{exit}, 0, 'the handoff still succeeds under --json' )
          or diag $r->{stderr};

        unlike( $r->{stderr}, qr/expired claim/,
            'nothing on STDERR: a JSON consumer would never read it there' );

        my $data = eval { decode_json( $r->{stdout} ) };
        ok( $data, 'STDOUT is one decodable JSON object' )
          or diag "stdout: $r->{stdout}";
        is( ref $data->{expired_claim}, 'HASH',
            'the payload carries an expired_claim object' )
          or return;

        # Structured, not a sentence: karr-foundation attributes stalls per
        # claim name, so the name it needs must not have to be parsed out of
        # English.
        is( $data->{expired_claim}{held_by}, $HOLDER,
            'expired_claim.held_by is the previous holder' );
        like( $data->{expired_claim}{claimed_at},
            qr/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/,
            'expired_claim.claimed_at is when that claim was stamped' );
    };
};
}

#### from t/224-reopen-clears-claim.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T224;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Time::Piece;

use App::karr::Config;
use App::karr::Task;
use MockStore;

# Ticket #224. A status change never cleared claimed_by, so a card leaving a
# terminal status carried the finisher's name into a working column, where it
# is a live lease again:
#
#   karr move 1 in-progress --claim alpha-one
#   karr move 1 done        --claim alpha-one
#   karr move 1 todo                            # reopen, no --claim
#   karr show 1   -> Status: todo   Claimed: alpha-one
#   karr edit 1 -a "x"          -> Task 1 is claimed by alpha-one
#   karr pick --claim beta-two  -> No available tasks to pick.
#
# The card sits in todo, `karr list` shows it as open work, `karr board` counts
# it under "1 claimed", and the picker hands it to nobody -- on a board holding
# that one card, `pick` still answered "No available tasks to pick". That is a
# drain-run standstill nothing reports.
#
# The rule this pins, from App::karr::Role::TaskMutation/apply_status_change:
# a card leaving a terminal status for a non-terminal one, with no new claimant
# passed by the caller, has claimed_by and claimed_at cleared.
#
# All three restrictions matter, and each is pinned separately below:
#
#   * terminal -> non-terminal. `karr archive` on a done card is terminal ->
#     terminal and must NOT clear -- CONTEXT.md keeps claimed_by on a finished
#     card as provenance;
#   * no new claimant. `move ID todo --claim beta-two` and `handoff --claim`
#     bring one, and that name wins;
#   * terminal is the board's own word (App::karr::Config/is_terminal_status),
#     never the literal `done`, the same way ticket #223 asked it.
#
# The damage is the point, so the CLI half pins that the reopened card is
# `karr pick`-able again, not merely that a field went away.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
      or die 'git config failed';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
      or die 'git config failed';

    is( _run_karr( $repo, 'init', '--name', 'Ticket224 Board' )->{exit}, 0,
        'setup: karr init exits 0' );
    for my $n ( 1 .. 5 ) {
        is( _run_karr( $repo, 'create', "Card $n" )->{exit}, 0, "setup: card $n created" );
    }
    is( _run_karr( $repo, 'move', '1,2,3,4,5', 'in-progress', '--claim', 'alpha-one' )->{exit},
        0, 'setup: alpha-one takes the cards up' );
    is( _run_karr( $repo, 'move', '1,2,3,4,5', 'done', '--claim', 'alpha-one' )->{exit},
        0, 'setup: alpha-one finishes them' );
    is( _field_of( $repo, 1, 'Claimed' ), 'alpha-one',
        'setup: the finisher is on the card' );

    return $repo;
}

sub _field_of {
    my ( $repo, $id, $label ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    my ($value) = $rv->{stdout} =~ /^\Q$label\E:\s+(\S+)/m;
    return defined $value ? $value : '';
}

# One board for the block (k402): five finished cards, one per subtest. The
# pick comes first, while the reopened card is the only open one.
my $repo = _setup_repo();

subtest 'a reopened card goes back into the pool' => sub {
    my $rv = _run_karr( $repo, 'move', '1', 'todo' );
    is( $rv->{exit}, 0, 'the reopen itself goes through' ) or diag $rv->{stderr};
    is( _field_of( $repo, 1, 'Status' ), 'todo', 'the card is open work again' );
    is( _field_of( $repo, 1, 'Claimed' ), '',
        "and no longer carries the finisher's claim" );

    # CONTEXT.md names the activity log as the provenance source: the name
    # leaves the card, so the trace has to be readable there.
    my $log = _run_karr( $repo, 'log', '--json' )->{stdout};
    like( $log, qr/"action":"move","agent":"alpha-one","detail":"done"/,
        'the finishing move is on record under the finisher' );
    like( $log, qr/"action":"move","agent":"Test User","detail":"todo"/,
        'and the reopen is attributed to whoever ran it, not to the released claim' );

    unlike( _run_karr( $repo, 'board' )->{stdout}, qr/claimed/,
        'karr board counts no claim on it' );

    my $edit = _run_karr( $repo, 'edit', '1', '-a', 'a note from somebody else' );
    is( $edit->{exit}, 0, 'a third party may edit it' ) or diag $edit->{stderr};
    unlike( $edit->{stderr}, qr/is claimed by/, 'nothing refused' );

    # The damage the ticket is actually about: the card was invisible to the
    # picker while sitting in todo as the board's only open work.
    my $pick = _run_karr( $repo, 'pick', '--claim', 'beta-two' );
    is( $pick->{exit}, 0, 'karr pick exits 0' ) or diag $pick->{stderr};
    like( $pick->{stdout}, qr/Picked task 1\b/,
        'and hands the card out -- it used to answer "No available tasks to pick."' );
    is( _field_of( $repo, 1, 'Claimed' ), 'beta-two', 'the picker now holds it' );
};

subtest 'a reopen that brings a claimant hands the card to that name' => sub {
    my $rv = _run_karr( $repo, 'move', '2', 'todo', '--claim', 'beta-two' );
    is( $rv->{exit}, 0, 'move --claim goes through' ) or diag $rv->{stderr};
    is( _field_of( $repo, 2, 'Claimed' ), 'beta-two',
        'the new claimant wins -- neither the old name nor nothing at all' );
};

subtest 'handoff out of a terminal status keeps its own claim' => sub {
    # --claim is required on handoff, so this path always brings a claimant and
    # the clearing rule never applies to it.
    my $rv = _run_karr( $repo, 'handoff', '3', '--claim', 'beta-two' );
    is( $rv->{exit}, 0, 'handoff off a done card goes through' ) or diag $rv->{stderr};
    is( _field_of( $repo, 3, 'Status' ),  'review',   'it lands in review' );
    is( _field_of( $repo, 3, 'Claimed' ), 'beta-two', 'held by the agent that handed it off' );
};

subtest 'archive keeps the finisher on the card' => sub {
    # done -> archived is terminal -> terminal, so nothing is released:
    # CONTEXT.md keeps claimed_by on a finished card as provenance, and
    # `karr archive` passes no claimant of its own.
    my $rv = _run_karr( $repo, 'archive', '4' );
    is( $rv->{exit}, 0, 'archive goes through' ) or diag $rv->{stderr};
    is( _field_of( $repo, 4, 'Status' ),  'archived',  'the card is archived' );
    is( _field_of( $repo, 4, 'Claimed' ), 'alpha-one', 'and still names who finished it' );
};

subtest 'a reopen into a column that wants an owner asks for one' => sub {
    # The released claim must not go on satisfying require_claim on its way
    # out: clearing after that check would land the card in a require_claim
    # column with no claim at all, which is the hole ticket #150 closed for
    # `edit --release`.
    my $rv = _run_karr( $repo, 'move', '5', 'in-progress' );
    isnt( $rv->{exit}, 0, 'a claimless reopen into in-progress is refused' );
    like( $rv->{stderr}, qr/requires a claim/, 'and says what it wants' );
    like( $rv->{stderr}, qr/^  karr move 5 in-progress --claim NAME$/m,
        'and the invocation that would have worked (k263)' );
    is( _field_of( $repo, 5, 'Status' ), 'done', 'the card did not move' );
    is( _field_of( $repo, 5, 'Claimed' ), 'alpha-one',
        'and a refused move released nothing' );

    my $ok = _run_karr( $repo, 'move', '5', 'in-progress', '--claim', 'beta-two' );
    is( $ok->{exit}, 0, 'with a claimant it goes through' ) or diag $ok->{stderr};
    is( _field_of( $repo, 5, 'Claimed' ), 'beta-two', 'held by the new agent' );
};

# ---------------------------------------------------------------------------
# Terminal is the board's own word, never the literal `done`.
# ---------------------------------------------------------------------------

{
    package MutationConsumer;
    use Moo;
    has store => ( is => 'ro' );
    # The collaborators the mutation-path roles declare. Nothing here writes:
    # apply_status_change is called directly, so the compare-and-swap loop and
    # the activity log are not on this path at all.
    sub git            { undef }
    sub save_task      { 1 }
    sub log_task_write { 1 }
    sub find_task      { undef }
    sub json           { 0 }
    sub quiet          { 1 }
    with 'App::karr::Role::TaskMutation';
}

sub _consumer_for {
    my (@statuses) = @_;
    my $ec = { %{ App::karr::Config->default_config } };
    $ec->{statuses} = [@statuses] if @statuses;
    return MutationConsumer->new( store => MockStore->new( ec => $ec ) );
}

sub _claimed_card {
    my ($status) = @_;
    return App::karr::Task->new(
        id         => 1,
        title      => 'Claimed card',
        status     => $status,
        claimed_by => 'alpha-one',
        claimed_at => gmtime( time - 5 )->datetime . 'Z',
    );
}

subtest 'the board decides which move releases the claim' => sub {
    my $default = _consumer_for();

    my $reopened = _claimed_card('done');
    $default->apply_status_change( $reopened, 'todo', undef );
    ok( !$reopened->has_claimed_by, 'default board: done -> todo releases the claim' );
    ok( !$reopened->has_claimed_at, 'and the stamp goes with the name' );

    my $archived = _claimed_card('done');
    $default->apply_status_change( $archived, 'archived', undef );
    is( $archived->claimed_by, 'alpha-one',
        'default board: done -> archived is terminal to terminal and keeps it' );

    # A board imported from kanban-md may end anywhere. Here `shipped` is the
    # final column and `done` is an ordinary working one -- so the release
    # happens at `shipped` and nowhere else.
    my @custom = qw( backlog todo done shipped archived );
    my $board  = _consumer_for(@custom);

    my $shipped = _claimed_card('shipped');
    $board->apply_status_change( $shipped, 'done', undef );
    ok( !$shipped->has_claimed_by, 'custom board: shipped -> done releases the claim' );

    # Into todo, not backlog: a move into backlog releases the claim from any
    # column (ticket k306), which would say nothing about `done` here.
    my $working = _claimed_card('done');
    $board->apply_status_change( $working, 'todo', undef );
    is( $working->claimed_by, 'alpha-one',
        'custom board: `done` is no longer the magic word' );
};
}

#### from t/72-claim-timeout.t ####
{
  package T72;
  use Test::More;

use Time::Piece;

use App::karr::Task;

# Ticket #63: App::karr::Role::ClaimTimeout had no direct coverage at all.
# Mutating `return $1 * 60` to `$1 * 3600` (minutes parsed as hours) and
# replacing the whole of _claim_expired with `return 0` (no claim ever expires,
# so `karr pick` can never take over a stale claim) both left the suite green --
# the role is only exercised indirectly by pick/handoff, and only through claims
# that were fresh either way.

{
  package TimeoutConsumer;
  use Moo;
  # store is the role's one requirement since ticket #144: claim_timeout_secs
  # reads $self->store->effective_config, and until then the role declared
  # nothing, so this class composed by accident rather than by contract. The
  # stub can stay empty -- every method exercised below takes its timeout as an
  # argument and never asks the board for one. t/135-dependency-check-requires.t is
  # that one-name list's own test.
  sub store { }
  # json and quiet joined the list in ticket #177, when check_claim began
  # recording the expired claims it lets through and expired_claim_report grew
  # the two output options every other warning in karr is gated on. Nothing
  # below reports, so the stubs stay empty here too.
  sub json  { }
  sub quiet { }
  with 'App::karr::Role::ClaimTimeout';
}

my $c = TimeoutConsumer->new;

subtest '_parse_timeout' => sub {
  is( $c->_parse_timeout('1h'),  3600,  '1h' );
  is( $c->_parse_timeout('2h'),  7200,  '2h' );
  is( $c->_parse_timeout('24h'), 86400, '24h' );

  # The mutation that survived: minutes are minutes, not hours.
  is( $c->_parse_timeout('1m'),  60,    '1m is 60 seconds, not 3600' );
  is( $c->_parse_timeout('30m'), 1800,  '30m' );
  is( $c->_parse_timeout('90m'), 5400,  '90m' );

  # Anything unparseable falls back to one hour rather than to zero, which
  # would make every claim instantly stealable.
  is( $c->_parse_timeout(undef), 3600, 'undef falls back to 1h' );
  is( $c->_parse_timeout(''),    3600, 'empty string falls back to 1h' );
  is( $c->_parse_timeout('0'),   0,    'a bare 0 is zero, the same as 0s' );
  is( $c->_parse_timeout('7d'),  3600, 'an unsupported unit falls back to 1h' );
  is( $c->_parse_timeout('1 h'), 3600, 'a malformed value falls back to 1h' );
  is( $c->_parse_timeout('h'),   3600, 'a unit with no number falls back to 1h' );
};

sub _task_claimed_secs_ago {
  my ($secs) = @_;
  my $ts = defined $secs ? gmtime( time - $secs )->datetime . 'Z' : undef;
  return App::karr::Task->new(
    id    => 1,
    title => 'Claimed card',
    ( defined $ts ? ( claimed_by => 'agent-fox', claimed_at => $ts ) : () ),
  );
}

subtest '_claim_expired' => sub {
  # Both sides of the decision, so `return 0` and `return 1` are each fatal.
  ok( !$c->_claim_expired( _task_claimed_secs_ago(60), 3600 ),
    'a claim one minute old is still live under a 1h timeout' );
  ok( $c->_claim_expired( _task_claimed_secs_ago(7200), 3600 ),
    'a claim two hours old has expired under a 1h timeout' );

  # And that the timeout argument is actually consulted.
  ok( $c->_claim_expired( _task_claimed_secs_ago(120), 60 ),
    'the same claim expires under a 1m timeout' );
  ok( !$c->_claim_expired( _task_claimed_secs_ago(120), 86400 ),
    'and does not under a 24h timeout' );

  # An unclaimed task is not "expired": pick treats has_claimed_at as the
  # question and would otherwise double-count it.
  ok( !$c->_claim_expired( _task_claimed_secs_ago(undef), 0 ),
    'a task that was never claimed is not expired' );

  # A stamp karr did not write must not silently read as expired either.
  my $bad = App::karr::Task->new(
    id => 2, title => 'Bad stamp',
    claimed_by => 'agent-fox', claimed_at => 'not-a-timestamp',
  );
  ok( !$c->_claim_expired( $bad, 0 ), 'an unparseable claimed_at is not treated as expired' );
};

# Ticket #57. Every stamp above is karr's own shape: no fractional seconds, and
# always UTC with a trailing Z. kanban-md, the implementation karr shares boards
# with, writes Go's time.RFC3339Nano off the agent's local clock -- verified
# against the real binary as 2026-08-09T17:28:46.449764553+02:00.
#
# The old parse stripped a trailing "Z" and handed the rest to a bare
# '%Y-%m-%dT%H:%M:%S', so both the fraction and the offset were discarded and
# the stamp was read as if it were UTC. That is not a rounding error, it is the
# wrong answer in both directions: a claim stamped +02:00 read two hours younger
# than it was and never expired, one stamped -05:00 read five hours older and
# was stolen while its owner was still working.

# A stamp for a claim that is genuinely $secs old, written the way an agent
# $offset_hours away from UTC would write it, kanban-md's nanoseconds included.
sub _foreign_stamp {
  my ($secs, $offset_hours, $frac) = @_;
  $frac //= '.449764553';
  my $local = gmtime( time - $secs ) + $offset_hours * 3600;
  return $local->datetime . $frac
    . sprintf( '%s%02d:00', $offset_hours < 0 ? '-' : '+', abs $offset_hours );
}

sub _claimed_at {
  my ($stamp) = @_;
  return App::karr::Task->new(
    id => 3, title => 'Foreign stamp',
    claimed_by => 'agent-fox', claimed_at => $stamp,
  );
}

subtest '_claim_expired reads RFC3339 offsets and fractional seconds' => sub {
  # The two failures from the ticket, each the wrong way round before the fix.
  ok( $c->_claim_expired( _claimed_at( _foreign_stamp( 9000, 2 ) ), 3600 ),
    'a claim 2.5h old stamped +02:00 has expired under a 1h timeout' );
  ok( !$c->_claim_expired( _claimed_at( _foreign_stamp( 600, -5 ) ), 3600 ),
    'a claim 10m old stamped -05:00 has not' );

  # The offset has to be applied, not merely tolerated: one civil time, two
  # different instants (UTC is the civil time minus the offset), and with a 1h
  # timeout they fall on opposite sides of it.
  my $civil = gmtime( time - 1800 )->datetime;
  ok( $c->_claim_expired( _claimed_at( $civil . '+02:00' ), 3600 ),
    'that civil time at +02:00 is 2.5h ago and has expired' );
  ok( !$c->_claim_expired( _claimed_at( $civil . '-02:00' ), 3600 ),
    'and at -02:00 is 1.5h in the future, so it has not' );

  # Fractional seconds are noise against a timeout in minutes, but they must not
  # break the parse -- discarding them used to take the offset with them.
  ok( $c->_claim_expired( _claimed_at( _foreign_stamp( 7200, 0, '.123456789' ) ), 3600 ),
    'nanosecond precision does not confuse the parse' );

  # karr's own shape keeps working, with and without the Z.
  ok( $c->_claim_expired( _claimed_at( gmtime( time - 7200 )->datetime . 'Z' ), 3600 ),
    'a trailing Z is still UTC' );
  ok( $c->_claim_expired( _claimed_at( gmtime( time - 7200 )->datetime ), 3600 ),
    'and a stamp with no offset at all is read as UTC' );

  # And the offset forms that are not RFC3339 are still refused rather than
  # half-parsed into a wrong instant.
  ok( !$c->_claim_expired( _claimed_at( '2020-01-01T00:00:00+2' ), 3600 ),
    'a malformed offset is not treated as expired' );
};

subtest '_claim_expired parses without warning to STDERR' => sub {
  # Time::Piece warns "Garbage at end of string in strptime" when the format
  # does not consume the whole stamp, and the old parse never consumed the
  # offset -- so every `karr pick` next to a kanban-md agent printed two lines
  # of Time::Piece internals to stderr. eval caught the death; nothing caught
  # the warning.
  my @warnings;
  {
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    $c->_claim_expired( _claimed_at( _foreign_stamp( 9000,  2 ) ), 3600 );
    $c->_claim_expired( _claimed_at( _foreign_stamp( 600,  -5 ) ), 3600 );
    $c->_claim_expired( _claimed_at('not-a-timestamp'),            3600 );
  }
  is( scalar @warnings, 0, 'no warnings while parsing claim stamps' )
    or diag join '', @warnings;
};
}

done_testing;
