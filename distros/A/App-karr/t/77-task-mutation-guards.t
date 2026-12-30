#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();    # its exit override has to precede any App::karr module
require_git_c();

##############################################################################
# t/77-task-mutation-guards.t
{
package P_77_task_mutation_guards;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Time::Piece;

use App::karr::Git;
use App::karr::Role::BoardAccess;
use App::karr::Role::TaskMutation;

# Regression for karr board tickets #55, #56 and #73 -- the rules that apply
# when a command changes a task that already exists.
#
# #55 There were two doors into a status change and only one of them was
#     guarded. `karr move 1 in-progress` refused without --claim; `karr edit 1
#     --status in-progress` set the field and exited 0, so require_claim -- the
#     guarantee karr's multi-agent coordination rests on -- was one flag away
#     from optional. edit also skipped the started/completed lifecycle stamps.
#
# #56 move, edit and delete never asked who held the claim, so any agent could
#     take over another agent's in-flight work. handoff and pick got this right
#     (Role::ClaimTimeout was composed only into those two).
#
# #73 `karr delete ID` with stdin not a terminal -- every agent and CI run --
#     printed "Use of uninitialized value $answer" twice, because <STDIN>
#     returns undef at EOF, and then silently skipped the task.
#
# Plus one hole found in a sibling lane while probing #76: an id list that
# contains no ids ("karr move , todo") exited 0 having done nothing at all.
#
# The last subtest pins the mechanism rather than a symptom: the claim check and
# the write have to be the same revision of the task, or the check is decoration
# (the #44/#46 bug class).

# In-process runner (t/lib/TestKarr.pm): same ($cwd, $stdin, @argv) signature
# and { exit, stdout, stderr } return as the open3 helper this file used to
# carry, dispatched through the shared App::karr::Dispatch path.
# KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr {
    my ( $cwd, $stdin, @argv ) = @_;
    return defined $stdin
        ? run_karr_stdin( $cwd, $stdin, @argv )
        : run_karr( $cwd, @argv );
}

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _build_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0         or die 'git config';

    my $init = _run_karr( $repo, undef, 'init', '--name', 'Guard Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    my $create = _run_karr( $repo, undef, 'create', '--title', 'Task 1', '--status', 'todo' );
    is( $create->{exit}, 0, 'seed task 1 created' ) or diag $create->{stderr};

    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_SETUP_REPO;

sub _setup_repo {
    return _build_setup_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_SETUP_REPO{ join( "\0", @_ ) } //= _build_setup_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

sub _task { App::karr::Git->new( dir => $_[0] )->load_task_ref( $_[1] // 1 ) }

sub _ref_exists {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->ref_exists("refs/karr/tasks/$id/data");
}

# Rewrite claimed_at directly, so "this claim is two hours old" does not need a
# two hour test run. Goes through save_task_ref rather than the CLI because
# there is no command for backdating a claim -- which is the point.
sub _backdate_claim {
    my ( $repo, $id, $secs_ago ) = @_;
    my $git  = App::karr::Git->new( dir => $repo );
    my $task = $git->load_task_ref($id);
    $task->claimed_at( gmtime( time - $secs_ago )->datetime . 'Z' );
    $git->save_task_ref($task);
    return;
}

subtest 'edit --status obeys the same rules as move (#55)' => sub {
    my $repo = _setup_repo();

    my $move = _run_karr( $repo, undef, 'move', 1, 'in-progress' );
    is( $move->{exit}, 1, 'move 1 in-progress without --claim is refused' );
    like( $move->{stderr}, qr/requires a claim/, '...with the require_claim message' );
    # The suggestion is the caller's own command line with the missing piece
    # added, so the two doors offer two different ones (k263).
    like( $move->{stderr}, qr/^  karr move 1 in-progress --claim NAME$/m,
        '...and move suggests the move that would have worked' );

    # The bug: the same state change through the other door.
    my $edit = _run_karr( $repo, undef, 'edit', 1, '--status', 'in-progress' );
    is( $edit->{exit}, 1, 'edit 1 --status in-progress without --claim is refused too' )
        or diag $edit->{stdout} . $edit->{stderr};
    like( $edit->{stderr}, qr/requires a claim/, '...with the same message' );
    like( $edit->{stderr}, qr/^  karr edit 1 --status in-progress --claim NAME$/m,
        '...and edit suggests the edit that would have worked' );
    is( _task($repo)->status, 'todo', 'and the status was not changed' );

    # With a claim it goes through, and it stamps the lifecycle dates that
    # `move` has always stamped and `edit` never did.
    my $ok = _run_karr( $repo, undef, 'edit', 1, '--status', 'in-progress', '--claim', 'alice' );
    is( $ok->{exit}, 0, 'edit --status in-progress --claim alice succeeds' ) or diag $ok->{stderr};

    my $task = _task($repo);
    is( $task->status,     'in-progress', 'status changed' );
    is( $task->claimed_by, 'alice',       'claim recorded' );

    # Parity with `move` is what this subtest is for, so assert it against
    # `move` rather than against a hardcoded expectation. Ticket #68 replaced
    # the old "stamp whenever the new status is literally in-progress" rule
    # with kanban-md's -- `started` on the first move out of the *first
    # configured* status -- so a task seeded in `todo` no longer gets one here.
    # What has to stay true is that both doors do the same thing.
    my $seed2 = _run_karr( $repo, undef, 'create', '--title', 'Task 2', '--status', 'todo' );
    is( $seed2->{exit}, 0, 'seed task 2 created' ) or diag $seed2->{stderr};
    my $via_move = _run_karr( $repo, undef, 'move', 2, 'in-progress', '--claim', 'alice' );
    is( $via_move->{exit}, 0, 'move 2 in-progress --claim alice succeeds' )
        or diag $via_move->{stderr};
    is( ( _task( $repo, 2 )->has_started ? 1 : 0 ), ( $task->has_started ? 1 : 0 ),
        'edit --status and move stamp started identically' );

    my $done = _run_karr( $repo, undef, 'edit', 1, '--status', 'done', '--claim', 'alice' );
    is( $done->{exit}, 0, 'edit --status done succeeds' ) or diag $done->{stderr};
    ok( _task($repo)->has_completed, 'edit --status done stamps completed, like move does' );
};

subtest 'a live claim is not silently taken over (#56)' => sub {
    my $repo = _setup_repo();

    my $claim = _run_karr( $repo, undef, 'move', 1, 'in-progress', '--claim', 'alice' );
    is( $claim->{exit}, 0, 'alice claims task 1' ) or diag $claim->{stderr};

    my $move = _run_karr( $repo, undef, 'move', 1, 'review', '--claim', 'mallory' );
    is( $move->{exit}, 1, 'move by another agent is refused' ) or diag $move->{stdout};
    like( $move->{stderr}, qr/claimed by alice/, '...naming the holder' );

    my $task = _task($repo);
    is( $task->claimed_by, 'alice',       'the claim still belongs to alice' );
    is( $task->status,     'in-progress', 'and the status was not changed' );

    my $edit = _run_karr( $repo, undef, 'edit', 1, '-a', 'mallory was here' );
    is( $edit->{exit}, 1, 'edit by another agent is refused' ) or diag $edit->{stdout};
    like( $edit->{stderr}, qr/claimed by alice/, '...naming the holder' );
    unlike( _task($repo)->body, qr/mallory was here/, 'and the body was not appended to' );

    # The holder is not locked out of her own work.
    my $own = _run_karr( $repo, undef, 'move', 1, 'review', '--claim', 'alice' );
    is( $own->{exit}, 0, 'the claim holder may still move her own task' ) or diag $own->{stderr};
    is( _task($repo)->status, 'review', 'and the move took effect' );

    # Last, because a pre-fix run really does delete the task here.
    my $del = _run_karr( $repo, undef, 'delete', 1, '--yes' );
    is( $del->{exit}, 1, 'delete of a claimed task is refused' ) or diag $del->{stdout};
    like( $del->{stderr}, qr/claimed by alice/, '...naming the holder' );
    ok( _ref_exists( $repo, 1 ), 'and the task still exists' );
};

subtest 'delete without --yes and without a terminal (#73)' => sub {
    my $repo = _setup_repo();

    # open3 gives the child a pipe on stdin, closed immediately: not a TTY, and
    # at EOF. Exactly what an agent or a CI job hands karr.
    my $rv = _run_karr( $repo, undef, 'delete', 1 );

    unlike( $rv->{stderr}, qr/uninitialized value/, 'no Perl warnings on stderr' );
    is( $rv->{exit}, 1, 'refused, rather than silently skipped' ) or diag $rv->{stderr};
    like( $rv->{stderr}, qr/not a terminal/, 'and says why' );
    like( $rv->{stderr}, qr/--yes/,          'and says what to do about it' );
    ok( _ref_exists( $repo, 1 ), 'the task is still there' );

    # An answer that is actually there is still honoured, terminal or not --
    # `echo n | karr delete 1` is pinned by t/44 and must not become a refusal.
    my $piped_no = _run_karr( $repo, "n\n", 'delete', 1 );
    is( $piped_no->{exit}, 0, 'a piped "n" is still an answer, not a refusal' )
        or diag $piped_no->{stderr};
    like( $piped_no->{stdout}, qr/Skipped task 1/, '...and skips the task' );
    ok( _ref_exists( $repo, 1 ), '...leaving it in place' );

    my $piped_yes = _run_karr( $repo, "y\n", 'delete', 1 );
    is( $piped_yes->{exit}, 0, 'a piped "y" still deletes' ) or diag $piped_yes->{stderr};
    ok( !_ref_exists( $repo, 1 ), '...and the task is gone' );
};

subtest 'an id list that contains no ids is a usage error, not a silent no-op' => sub {
    my $repo = _setup_repo();

    # `karr move , todo` gets past the `or die "Usage: ..."` guard -- "," is
    # truthy -- and then splits to an empty list, so the per-id loop never ran:
    # no output, no die, exit 0. Silence is the one answer the exit-code
    # contract (ADR 0002) cannot express, and on delete it reads as success.
    # Found in a sibling lane while probing ticket #76.
    for my $case (
        [ 'move',   [ ',',  'todo' ] ],
        [ 'move',   [ ',,', 'todo' ] ],
        [ 'edit',   [ ',',  '--title', 'X' ] ],
        [ 'delete', [ ',',  '--yes' ] ],
        [ 'archive', [','] ],                 # k152
        [ 'archive', [ ',,', '--json' ] ],    # k152
    ) {
        my ( $cmd, $argv ) = @$case;
        my $rv = _run_karr( $repo, undef, $cmd, @$argv );
        is( $rv->{exit}, 2, "karr $cmd @$argv exits 2" ) or diag $rv->{stdout} . $rv->{stderr};
        like( $rv->{stderr}, qr/^Usage:/m, "...with a usage message" );
    }

    ok( _ref_exists( $repo, 1 ), 'and the seeded task is untouched throughout' );
    is( _task($repo)->status, 'todo', 'and was not archived' );
};

{
    package MutationConsumer;
    use Moo;
    use MooX::Options;
    # App::karr::Role::Output is not decoration here: TaskMutation reads
    # $self->json in run_batch, and App::karr::Role::DependencyCheck requires it
    # since ticket #137, so every real mutation command composes Output too.
    # Leaving it out made this class the one consumer of the mutation path that
    # could not have answered a run_batch failure.
    with 'App::karr::Role::BoardAccess', 'App::karr::Role::Output',
      'App::karr::Role::TaskMutation';
}

subtest 'the mutation and the write are the same revision (#56 mechanism)' => sub {
    my $repo = _setup_repo();
    my $git  = App::karr::Git->new( dir => $repo );

    my $consumer = MutationConsumer->new( dir => $repo );

    # A claim check that reads the task, decides, and then writes without a
    # guard is decoration: the revision it judged is not the revision it
    # overwrites. Simulate the losing race by having another agent write the
    # task from inside the first attempt.
    my $attempts = 0;
    my $written  = $consumer->update_task_guarded( 1, sub {
        my ($task) = @_;
        $attempts++;
        if ( $attempts == 1 ) {
            my $other = $git->load_task_ref(1);
            $other->assignee('other-agent');
            $git->save_task_ref($other);
        }
        $task->title( $task->title . ' [ours]' );
    } );

    is( $attempts, 2, 'the losing attempt is retried against a fresh read' );
    is( $written->assignee, 'other-agent',
        'the concurrent write survives instead of being overwritten' );

    my $stored = $git->load_task_ref(1);
    is( $stored->assignee, 'other-agent', 'and that is what landed in the ref' );

    my $count = () = $stored->title =~ /\Q[ours]\E/g;
    is( $count, 1, 'our own change is applied exactly once, not once per attempt' );
};
}

##############################################################################
# t/101-archive-handoff-guarded.t
{
package P_101_archive_handoff_guarded;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Time::Piece;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Archive;
use App::karr::Cmd::Handoff;

# Ticket #97: two write paths were left outside the fix for #56.
#
#   * Cmd::Archive set the status to `archived` and saved with no claim check
#     at all -- a third door into a status change next to `move` and
#     `edit --status`, and the only one that could take a card off an agent who
#     was still holding it.
#
#   * Cmd::Handoff read the task, mutated it and saved it back unguarded, so a
#     claim (or any other change) that landed between the read and the write
#     was silently overwritten.
#
# Both now go through Role::TaskMutation -- update_task_guarded for the
# compare-and-swap and apply_status_change for the status change itself -- so
# the claim rule is applied to the same revision that is written, which is the
# whole point of #44/#46/#56.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _build_cli_board {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' ) == 0        or die 'git config';
    is( _run_karr( $repo, 'init', '--name', 'Guard Board' )->{exit}, 0,
        'setup: karr init exits 0' );
    # In todo: the tests claim this card, and backlog holds no claim (ticket k306).
    is( _run_karr( $repo, 'create', 'Held task', '--status', 'todo' )->{exit}, 0,
        'setup: task 1 created' );
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_CLI_BOARD;

sub _cli_board {
    return _build_cli_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_CLI_BOARD{ join( "\0", @_ ) } //= _build_cli_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

sub _field_of {
    my ( $repo, $id, $label ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    my ($value) = $rv->{stdout} =~ /^\Q$label\E:\s+(\S+)/m;
    return defined $value ? $value : '';
}

# ---------------------------------------------------------------------------
# the claim rule now covers archive too
# ---------------------------------------------------------------------------

subtest 'archive goes through once the claim is released' => sub {
    my $repo = _cli_board();
    _run_karr( $repo, 'edit', '1', '--claim', 'other-agent' );

    is( _run_karr( $repo, 'edit', '1', '--release' )->{exit}, 0, 'claim released' );
    my $rv = _run_karr( $repo, 'archive', '1' );
    is( $rv->{exit}, 0, 'archive exits 0' ) or diag $rv->{stderr};
    is( _field_of( $repo, 1, 'Status' ), 'archived', 'and the task is archived' );
};

subtest 'an unclaimed task archives exactly as before' => sub {
    my $repo = _cli_board();

    my $rv = _run_karr( $repo, 'archive', '1' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Archived task 1: Held task/, 'same message as before' );
    is( _field_of( $repo, 1, 'Status' ), 'archived', 'status archived' );

    # The no-op re-archive must survive the move onto the guarded path: it
    # short-circuits before the claim check, so it stays a success (ADR 0002).
    my $again = _run_karr( $repo, 'archive', '1' );
    is( $again->{exit}, 0, 're-archiving is still a no-op success' );
    like( $again->{stdout}, qr/already archived/i, 'and still says so' );
};

subtest 'handoff by the holder still works' => sub {
    my $repo = _cli_board();
    _run_karr( $repo, 'edit', '1', '--claim', 'agent-fox' );

    my $rv = _run_karr( $repo, 'handoff', '1', '--claim', 'agent-fox',
        '--note', 'ready for review' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Handed off task 1 -> review/, 'same message as before' );
    is( _field_of( $repo, 1, 'Status' ),  'review',    'status is review' );
    is( _field_of( $repo, 1, 'Claimed' ), 'agent-fox', 'claim refreshed' );
    like( _run_karr( $repo, 'show', 1 )->{stdout}, qr/ready for review/,
        'and the note landed in the body' );
};

# ---------------------------------------------------------------------------
# the write itself is now guarded: a change landing in the read/write window
# is no longer overwritten
# ---------------------------------------------------------------------------

sub _ref_board {
    my $dir = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $dir ) == 0                              or die 'git init';
    system( 'git', '-C', $dir, 'config', 'user.email', 'a@karr.test' ) == 0 or die 'git config';
    system( 'git', '-C', $dir, 'config', 'user.name',  'agent-a' ) == 0    or die 'git config';

    my $git = App::karr::Git->new( dir => $dir );
    $git->write_ref( 'refs/karr/config', "version: 1\nboard:\n  name: demo\n" );
    $git->save_task_ref(
        App::karr::Task->new(
            id       => 1,
            title    => 'One',
            status   => 'todo',
            priority => 'high',
            class    => 'standard',
            body     => '',
        )
    );
    return ( $git, App::karr::BoardStore->new( git => $git ) );
}

# Another agent claims task 1 the instant the command has parsed its first copy
# of the card -- the window an unguarded read-then-write leaves open. Task
# parsing is the common point on both the old and the new code path, so the
# same hook arms both.
#
# Everything the command reported is returned together: `archive` takes an id
# list, so a refusal reaches STDERR per id and the raised exception is the batch
# summary, while single-id `handoff` raises the refusal itself. What both have
# to say is that the claim stopped them.
sub _claim_lands_in_the_window {
    my ( $git, $cmd ) = @_;

    my $original = \&App::karr::Task::from_string;
    my $armed    = 1;

    my ( $out, $warned ) = ( '', '' );
    my $err = do {
        no warnings 'redefine';
        local *App::karr::Task::from_string = sub {
            my $task = $original->(@_);
            if ( $armed && $task->id == 1 ) {
                $armed = 0;
                my $other = $original->(@_);
                $other->claimed_by('other-agent');
                $other->claimed_at( gmtime->datetime . 'Z' );
                $git->save_task_ref($other);
            }
            return $task;
        };
        local $SIG{__WARN__} = sub { $warned .= $_[0] };
        local $@;
        eval {
            local *STDOUT;
            open STDOUT, '>', \$out or die $!;
            $cmd->execute( [1], [] );
            '';
        } || $@;
    };

    return "$err$warned";
}

subtest 'a claim landing in the archive window is not archived away' => sub {
    my ( $git, $store ) = _ref_board();
    my $cmd = App::karr::Cmd::Archive->new( store => $store );

    my $reported = _claim_lands_in_the_window( $git, $cmd );

    like( $reported, qr/claimed by other-agent/i,
        'the archive is refused by the claim that landed in the window' );

    my $stored = $git->load_task_ref(1);
    isnt( $stored->status, 'archived', 'the task was not archived' );
    is( $stored->claimed_by, 'other-agent', 'and the claim survived' );
};

subtest 'a claim landing in the handoff window is not overwritten' => sub {
    my ( $git, $store ) = _ref_board();
    my $cmd = App::karr::Cmd::Handoff->new( store => $store, claim => 'agent-fox' );

    my $reported = _claim_lands_in_the_window( $git, $cmd );

    like( $reported, qr/claimed by other-agent/i,
        'the handoff is refused by the claim that landed in the window' );

    my $stored = $git->load_task_ref(1);
    isnt( $stored->status, 'review', 'the task was not handed off' );
    is( $stored->claimed_by, 'other-agent',
        "and agent-fox's claim did not overwrite other-agent's" );
};
}

##############################################################################
# t/94-write-path-validation.t
{
package P_94_write_path_validation;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny;
use JSON::MaybeXS qw( decode_json );
use App::karr::Git;

# The CLI half of tickets #54, #58, #68, #69 and #78: driven through the real
# binary against throwaway git repos, because the exit code is the part of the
# contract an agent actually reads (ADR 0002) and it is only produced by
# bin/karr's error handler.
#
# Before the fix every one of the rejected calls below exited 0 and wrote the
# invalid value to refs/karr/*, which then broke `karr move --next`, `karr
# board`, and the column alignment of `karr list`.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _build_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';
    is( _run_karr( $repo, 'init', '--name', 'Validation Board' )->{exit},
        0, 'setup: karr init exits 0' );
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD_REPO;

sub _board_repo {
    return _build_board_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD_REPO{ join( "\0", @_ ) } //= _build_board_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

# The stored document for one task, straight out of the ref -- the assertion
# that matters is what landed on the board, not what was printed.
sub _task_doc {
    my ( $repo, $id ) = @_;
    my $ref = "refs/karr/tasks/$id/data";
    my $out = `git -C $repo cat-file -p \$(git -C $repo rev-parse $ref):data 2>/dev/null`;
    return defined $out ? $out : '';
}

# ---------------------------------------------------------------------------
# #54 -- every write path rejects an unconfigured value with exit 2
# ---------------------------------------------------------------------------

subtest '#54 invalid values are rejected with exit 2 and change nothing' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'First task' )->{exit}, 0, 'setup: a task exists' );

    my @cases = (
        [ 'move to an unknown status',   qr/Usage error: invalid status "totally-invalid"/,
            [ 'move', '1', 'totally-invalid' ] ],
        [ 'create --status',   qr/Usage error: invalid status "bogus"/,   [ 'create', 'x', '--status',   'bogus' ] ],
        [ 'create --priority', qr/Usage error: invalid priority "bogus"/, [ 'create', 'x', '--priority', 'bogus' ] ],
        [ 'create --class',    qr/Usage error: invalid class "bogus"/,    [ 'create', 'x', '--class',    'bogus' ] ],
        [ 'create --due',      qr/Usage error: invalid due date "not-a-date"/,
            [ 'create', 'x', '--due', 'not-a-date' ] ],
        [ 'create --due with an impossible day', qr/Usage error: invalid due date "2026-02-30"/,
            [ 'create', 'x', '--due', '2026-02-30' ] ],
        [ 'edit --status',   qr/Usage error: invalid status "bogus"/,   [ 'edit', '1', '--status',   'bogus' ] ],
        [ 'edit --priority', qr/Usage error: invalid priority "bogus"/, [ 'edit', '1', '--priority', 'bogus' ] ],
        [ 'edit --due',      qr/Usage error: invalid due date "nope"/,  [ 'edit', '1', '--due',      'nope' ] ],
        [ 'pick --move',     qr/Usage error: invalid status "bogus"/,
            [ 'pick', '--claim', 'agent-fox', '--move', 'bogus' ] ],
    );

    for my $case (@cases) {
        my ( $label, $re, $argv ) = @$case;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 2, "$label: exit 2 (usage error)" );
        like( $rv->{stderr}, $re, "$label: says which value was wrong" );
    }

    # Nothing above touched the board.
    my $doc = _task_doc( $repo, 1 );
    like( $doc, qr/^status: backlog$/m, 'task 1 is still in backlog' );
    unlike( $doc, qr/bogus|totally-invalid|not-a-date/, 'no invalid value stored' );

    my $list = _run_karr( $repo, 'list', '--compact' );
    is( scalar( grep { /^#/ } split /\n/, $list->{stdout} ),
        1, 'and no rejected create left a task behind' );
};

subtest '#54 a rejected create does not burn a task id' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'x', '--priority', 'bogus' )->{exit}, 2,
        'rejected' );
    my $rv = _run_karr( $repo, 'create', 'Real task' );
    is( $rv->{exit}, 0, 'the next create succeeds' );
    like( $rv->{stdout}, qr/Created task 1:/, 'and still gets id 1' );
};

subtest '#54 a batch edit is rejected before any id is touched' => sub {
    my $repo = _board_repo();
    _run_karr( $repo, 'create', "Task $_" ) for 1 .. 3;

    my $rv = _run_karr( $repo, 'edit', '1,2,3', '--status', 'bogus' );
    is( $rv->{exit}, 2, 'exit 2' );
    for my $id ( 1 .. 3 ) {
        like( _task_doc( $repo, $id ), qr/^status: backlog$/m,
            "task $id untouched" );
    }
};

subtest '#54 valid values still go through' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Fine',
            '--priority', 'high', '--class', 'expedite', '--due', '2026-03-15'
        )->{exit}, 0, 'create with valid options' );
    is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', 'agent-fox' )->{exit},
        0, 'move to a configured status' );
    is( _run_karr( $repo, 'move', '1', '--next', '--claim', 'agent-fox' )->{exit},
        0, '--next needs no explicit status' );
};

subtest '#54 a board that is already broken stays repairable' => sub {
    # Validation is on the write path only, exactly like kanban-md: a task that
    # already carries a bad status has to remain loadable or `karr move` could
    # never put it back.
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Wedged' )->{exit}, 0, 'setup' );

    my $doc = _task_doc( $repo, 1 );
    $doc =~ s/^status: backlog$/status: totally-invalid/m;
    ok( App::karr::Git->new( dir => $repo )
            ->write_ref( 'refs/karr/tasks/1/data', $doc ),
        'forged a ref carrying a status no config has' );

    like( _task_doc( $repo, 1 ), qr/^status: totally-invalid$/m, 'ref is wedged' );

    my $show = _run_karr( $repo, 'show', '1' );
    is( $show->{exit}, 0, 'show still reads it' );

    my $fix = _run_karr( $repo, 'move', '1', 'todo' );
    is( $fix->{exit}, 0, 'and move can put it back' ) or diag $fix->{stderr};
    like( _task_doc( $repo, 1 ), qr/^status: todo$/m, 'repaired' );
};

# ---------------------------------------------------------------------------
# #58 / #69 -- interop with a kanban-md task document
# ---------------------------------------------------------------------------

subtest '#58/#69 a kanban-md task keeps its block_reason and unknown fields'
    => sub {
    my $repo = _board_repo();
    path($repo)->child('tasks')->mkpath;
    path($repo)->child('tasks/002-external.md')->spew_utf8( <<'END' );
---
id: 2
title: External task
status: backlog
priority: medium
class: standard
created: 2026-01-01T00:00:00Z
updated: 2026-01-01T00:00:00Z
blocked: true
block_reason: upstream outage
custom_field: keep me
---

Body text here.
END
    path($repo)->child('config.yml')
        ->spew_utf8("version: 1\nboard:\n  name: Validation Board\n");

    is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import succeeds' );

    my $doc = _task_doc( $repo, 2 );
    like( $doc, qr/^blocked: true$/m,                 'blocked stays a boolean' );
    like( $doc, qr/^block_reason: upstream outage$/m, 'block_reason survives' );
    like( $doc, qr/^custom_field: keep me$/m,         'unknown field survives' );

    # And still there after karr writes the task itself.
    is( _run_karr( $repo, 'edit', '2', '--priority', 'high' )->{exit}, 0, 'edit' );
    my $after = _task_doc( $repo, 2 );
    like( $after, qr/^block_reason: upstream outage$/m, 'reason survives a karr write' );
    like( $after, qr/^custom_field: keep me$/m,         'and so does the unknown field' );
    like( $after, qr/^priority: high$/m,                'the edit landed' );

    my $show = _run_karr( $repo, 'show', '2', '--json' );
    my $json = decode_json( $show->{stdout} );
    is( $json->{blocked}, JSON::MaybeXS::true(), '--json reports blocked as true' );
    is( $json->{block_reason}, 'upstream outage', 'and carries the reason' );
    is( $json->{custom_field}, 'keep me',         'and the passthrough field' );
};

subtest '#58 karr edit --block writes the kanban-md shape' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Blocked task' )->{exit}, 0, 'setup' );
    is( _run_karr( $repo, 'edit', '1', '--block', 'waiting on API' )->{exit},
        0, 'edit --block' );

    my $doc = _task_doc( $repo, 1 );
    like( $doc, qr/^blocked: true$/m, 'blocked: true, not the free text' );
    like( $doc, qr/^block_reason: waiting on API$/m, 'reason in its own field' );

    like( _run_karr( $repo, 'show', '1' )->{stdout},
        qr/^Blocked:\s+waiting on API$/m, 'show still prints the reason' );
    like( _run_karr( $repo, 'board' )->{stdout},
        qr/blocked:waiting on API/, 'board still prints the reason' );

    is( _run_karr( $repo, 'edit', '1', '--unblock' )->{exit}, 0, 'unblock' );
    unlike( _task_doc( $repo, 1 ), qr/^block/m, 'both keys gone' );
};

# ---------------------------------------------------------------------------
# #68 -- lifecycle through the CLI
# ---------------------------------------------------------------------------

subtest '#68 completed does not survive a reopen' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Lifecycle' )->{exit}, 0, 'setup' );

    is( _run_karr( $repo, 'move', '1', 'done' )->{exit}, 0, 'move to done' );
    like( _task_doc( $repo, 1 ),
        qr/^completed: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/m,
        'completed is a full timestamp' );

    is( _run_karr( $repo, 'move', '1', 'todo' )->{exit}, 0, 'reopen' );
    unlike( _task_doc( $repo, 1 ), qr/^completed:/m,
        'completed cleared -- it used to sit there making the task look done' );
    like( _task_doc( $repo, 1 ), qr/^started:/m, 'started is kept' );
};

subtest '#68 started is a full timestamp, not a bare date' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Started' )->{exit}, 0, 'setup' );
    is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', 'agent-fox' )->{exit},
        0, 'move to in-progress' );
    like( _task_doc( $repo, 1 ),
        qr/^started: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/m,
        'started carries a time, which karr metrics will need' );
};

subtest '#68 archive stamps the terminal move too' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Archived' )->{exit}, 0, 'setup' );
    is( _run_karr( $repo, 'archive', '1' )->{exit}, 0, 'archive' );
    like( _task_doc( $repo, 1 ), qr/^completed:/m,
        'archived is terminal, so completed is set' );
    like( _task_doc( $repo, 1 ), qr/^started:/m, 'and so is started' );
};

# ---------------------------------------------------------------------------
# #78 -- the small ones, through the CLI
# ---------------------------------------------------------------------------

subtest '#78 karr create --body 0 keeps the body' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'create', 'Zero body', '--body', '0' )->{exit}, 0, 'create' );
    like( _task_doc( $repo, 1 ), qr/---\n\n0\n\z/, 'the body reached the ref' );
    like( _run_karr( $repo, 'show', '1' )->{stdout}, qr/\n0\n/, 'show prints it' );
    is( decode_json( _run_karr( $repo, 'show', '1', '--json' )->{stdout} )->{body},
        '0', '--json carries it' );

    # And appending must not replace it. The blank line between the two is
    # #238's separator: a body of "0" is a body, so it is separated from what
    # follows like any other.
    is( _run_karr( $repo, 'edit', '1', '-a', 'second line' )->{exit}, 0, 'append' );
    like( _task_doc( $repo, 1 ), qr/\n0\n\nsecond line\n\z/,
        'the "0" line survives an append' );

    is( _run_karr( $repo, 'create', 'Handoff zero', '--body', '0' )->{exit},
        0, 'a second task with a zero body' );
    is( _run_karr( $repo, 'handoff', '2', '--claim', 'agent-fox',
            '--note', 'a note' )->{exit}, 0, 'handoff --note' );
    like( _task_doc( $repo, 2 ), qr/\n0\n\na note\n\z/,
        'and it survives a handoff note too' );
};

subtest '#78 import refuses a config that does not validate' => sub {
    my $repo = _board_repo();
    path($repo)->child('tasks')->mkpath;
    # A real card, because import refuses an empty file view outright now --
    # that guard would otherwise mask the config check this is about.
    path($repo)->child('tasks/001-a-card.md')->spew_utf8( <<'END' );
---
id: 1
title: A card
status: backlog
priority: medium
class: standard
created: 2026-01-01T00:00:00Z
updated: 2026-01-01T00:00:00Z
---
END
    path($repo)->child('config.yml')->spew_utf8( <<'END' );
version: 1
board:
  name: Broken
defaults:
  status: nonexistent
  priority: bogus
END
    my $rv = _run_karr( $repo, 'import', '.', '--yes' );
    isnt( $rv->{exit}, 0, 'import fails' );
    like( $rv->{stderr}, qr/Board config is invalid: /, 'and says why' );

    # The board still has its original defaults.
    like( _run_karr( $repo, 'config', 'get', 'defaults.status' )->{stdout},
        qr/^backlog\b/, 'defaults.status untouched' );
};

subtest '#78 karr config set claim_timeout takes a compound duration' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'config', 'set', 'claim_timeout', '1h30m' )->{exit},
        0, '1h30m accepted' );
    like( _run_karr( $repo, 'config', 'get', 'claim_timeout' )->{stdout},
        qr/^1h30m\b/, 'and stored' );

    my $bad = _run_karr( $repo, 'config', 'set', 'claim_timeout', '7d' );
    is( $bad->{exit}, 2, '7d rejected with exit 2 (Go has no day unit either)' );
    like( $bad->{stderr}, qr/Usage error: invalid claim_timeout "7d"/, 'and says why' );
};
}

done_testing;
