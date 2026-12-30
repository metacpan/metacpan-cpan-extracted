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
# t/125-dependency-warnings.t
{
package P_125_dependency_warnings;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #123: depends_on was stored, round-tripped and written into the
# frontmatter by App::karr::Task, and read by nothing. A card that recorded
# `depends_on: [5]` looked as though karr would hold it back until 5 was
# finished -- the field was accepted, kept and materialized -- while move, edit
# --status and pick handed it out with no word said. In a multi-agent board that
# is work starting in the wrong order with nothing anywhere to notice it.
#
# The decision was to warn, not to block: taking a card into a non-terminal
# status with unsatisfied dependencies proceeds and exits 0, but says so.
# "Unsatisfied" is decided by the board's own terminal statuses
# (App::karr::Config::is_terminal_status, #67/#98), never a hardcoded `done`,
# and a dependency on an id that is not on the board is reported in its own
# words, because it is a different mistake from one that is merely not finished
# yet.
#
# The channel rules follow the ones App::karr::Role::TaskMutation::run_batch
# already set for per-id errors: the human copy goes to STDERR so STDOUT stays
# parseable, --json carries it in the result object instead, and --quiet
# silences the STDERR copy.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# A fresh isolated temp repo per subtest, never the developer's real board.
# Tasks are seeded through BoardStore rather than `karr create`, because
# nothing on the CLI can set depends_on -- which is half of what made #123
# invisible.
# k402: the empty board is initialised once and copied for every caller.
my $TEMPLATE;

sub _empty_board {
    my $repo = tempdir( CLEANUP => 1 );
    if ( defined $TEMPLATE ) {
        system( 'cp', '-Rp', "$TEMPLATE/.", $repo ) == 0 or die 'copy the board';
        return $repo;
    }
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';

    my $init = _run_karr( $repo, 'init', '--name', 'Dep Board' );
    die "karr init failed: $init->{stderr}" if $init->{exit};
    return $repo if $^O eq 'MSWin32';    # no cp
    $TEMPLATE = $repo;
    return _empty_board();
}

sub _board {
    my (@specs) = @_;
    my $repo = _empty_board();

    my $git   = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );
    for my $spec (@specs) {
        $store->save_task(
            App::karr::Task->new(
                id     => $spec->{id},
                title  => $spec->{title} // "Task $spec->{id}",
                status => $spec->{status},
                ( $spec->{depends_on} ? ( depends_on => $spec->{depends_on} ) : () ),
            )
        );
    }
    # The seeded ids bypass the counter; keep it above them so a later
    # `karr create` in the same board could not collide.
    $git->write_ref( 'refs/karr/meta/next-id', "50\n" );

    return $repo;
}

sub _task {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->load_task_ref($id);
}

subtest 'a satisfied dependency says nothing' => sub {
    my $repo = _board(
        { id => 1, status => 'done' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'in-progress', '--claim', 'agent-a' );
    is( $r->{exit}, 0, 'move succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/,
        'a dependency in a terminal status is satisfied, so nothing is said' );
    is( _task( $repo, 2 )->status, 'in-progress', 'and the card moved' );
};

subtest 'an unfinished dependency warns and still moves' => sub {
    my $repo = _board(
        { id => 1, status => 'todo' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'in-progress', '--claim', 'agent-a' );
    is( $r->{exit}, 0, 'the move is not blocked -- warn, do not refuse' )
        or diag $r->{stderr};
    like( $r->{stderr}, qr/task 2 depends on task 1, which is still todo/,
        'the warning names both cards and the state of the dependency' );
    like( $r->{stdout}, qr/Moved task 2/, 'STDOUT reports the move as usual' );
    unlike( $r->{stdout}, qr/depends on/,
        'and carries no warning of its own, so it stays parseable' );
    is( _task( $repo, 2 )->status, 'in-progress', 'the card really did move' );
};

subtest 'a dependency on an id that is not on the board is a different warning' => sub {
    my $repo = _board(
        { id => 2, status => 'todo', depends_on => [99] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'in-progress', '--claim', 'agent-a' );
    is( $r->{exit}, 0, 'still not blocked' ) or diag $r->{stderr};
    like( $r->{stderr}, qr/task 2 depends on task 99, which does not exist/,
        'a missing dependency is reported as missing' );
    unlike( $r->{stderr}, qr/still/,
        'and not in the words used for one that is merely unfinished' );
};

subtest 'every unsatisfied dependency is reported, not just the first' => sub {
    my $repo = _board(
        { id => 1, status => 'done' },
        { id => 2, status => 'backlog' },
        { id => 3, status => 'todo', depends_on => [ 1, 2, 99 ] },
    );

    my $r = _run_karr( $repo, 'move', '3', 'in-progress', '--claim', 'agent-a' );
    is( $r->{exit}, 0, 'move succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on task 1\b/, 'the finished one is silent' );
    like( $r->{stderr}, qr/depends on task 2, which is still backlog/,
        'the unfinished one is named' );
    like( $r->{stderr}, qr/depends on task 99, which does not exist/,
        'and so is the missing one' );
};

subtest 'a move into a terminal status never warns' => sub {
    my $repo = _board(
        { id => 1, status => 'todo' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'done' );
    is( $r->{exit}, 0, 'move succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/,
        'finishing a card is not taking it up, so the dependency is moot' );
    is( _task( $repo, 2 )->status, 'done', 'the card is done' );
};

subtest 'the board decides what terminal means, not the word done' => sub {
    # backlog / doing / shipped: `shipped` is this board's finish line, so a
    # dependency sitting in it is satisfied and a move into it is a finish.
    # A hardcoded done/archived pair gets both of these backwards.
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';

    my $git = App::karr::Git->new( dir => $repo );
    $git->write_ref(
        'refs/karr/config',
        "---\nversion: 1\nboard:\n  name: Custom\nstatuses:\n  - backlog\n  - doing\n  - shipped\n"
    );
    $git->write_ref( 'refs/karr/meta/next-id', "50\n" );
    my $store = App::karr::BoardStore->new( git => $git );
    $store->save_task( App::karr::Task->new( id => 1, title => 'Dep', status => 'shipped' ) );
    $store->save_task(
        App::karr::Task->new(
            id => 2, title => 'Dependent', status => 'backlog', depends_on => [1] ) );
    $store->save_task(
        App::karr::Task->new(
            id => 3, title => 'Other', status => 'backlog', depends_on => [2] ) );

    my $ok = _run_karr( $repo, 'move', '2', 'doing' );
    is( $ok->{exit}, 0, 'move succeeds' ) or diag $ok->{stderr};
    unlike( $ok->{stderr}, qr/depends on/,
        'a dependency in the board own final column is satisfied' );

    my $fin = _run_karr( $repo, 'move', '3', 'shipped' );
    is( $fin->{exit}, 0, 'move succeeds' ) or diag $fin->{stderr};
    unlike( $fin->{stderr}, qr/depends on/,
        'and a move into that column is a finish, so it does not warn' );
};

subtest '--json carries the warning in the object and not on STDERR' => sub {
    my $repo = _board(
        { id => 1, status => 'todo' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'in-progress', '--claim', 'agent-a', '--json' );
    is( $r->{exit}, 0, 'move succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/,
        'nothing on STDERR: a JSON consumer would never see it there' );

    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT is still one decodable JSON object' )
        or diag "stdout was: $r->{stdout}";
    is( ref $data->{dependency_warnings}, 'ARRAY',
        'the warning rides in the result object' );
    is( scalar @{ $data->{dependency_warnings} }, 1, 'one unsatisfied dependency' );
    like( $data->{dependency_warnings}[0], qr/depends on task 1, which is still todo/,
        'and it is the same sentence STDERR would have carried' );
};

subtest '--json omits the key entirely when there is nothing to say' => sub {
    my $repo = _board(
        { id => 1, status => 'done' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'in-progress', '--claim', 'agent-a', '--json' );
    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT decodes' ) or diag "stdout was: $r->{stdout}";
    ok( !exists $data->{dependency_warnings},
        'no empty array to make a consumer test for length' );
};

subtest '--quiet silences it' => sub {
    my $repo = _board(
        { id => 1, status => 'todo' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'move', '2', 'in-progress', '--claim', 'agent-a', '--quiet' );
    is( $r->{exit}, 0, 'move succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/, 'STDERR says nothing under --quiet' );
    unlike( $r->{stdout}, qr/depends on/, 'and it did not move to STDOUT either' );
    is( _task( $repo, 2 )->status, 'in-progress', 'the move still happened' );
};

subtest 'edit --status takes the same path and so gets the same warning' => sub {
    my $repo = _board(
        { id => 1, status => 'todo' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'edit', '2', '--status', 'in-progress', '--claim', 'agent-e' );
    is( $r->{exit}, 0, 'edit succeeds' ) or diag $r->{stderr};
    like( $r->{stderr}, qr/task 2 depends on task 1, which is still todo/,
        'the second door into a status change warns like the first (#55)' );
    is( _task( $repo, 2 )->status, 'in-progress', 'and the status changed' );
};

subtest 'edit without --status does not warn' => sub {
    my $repo = _board(
        { id => 1, status => 'todo' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'edit', '2', '--title', 'Renamed' );
    is( $r->{exit}, 0, 'edit succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/,
        'retitling a card is not taking it up' );
};

subtest 'pick --move warns about the card it hands out' => sub {
    my $repo = _board(
        { id => 1, status => 'backlog' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo,
        'pick', '--claim', 'agent-p', '--status', 'todo', '--move', 'in-progress' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    like( $r->{stdout}, qr/Picked task 2/, 'task 2 was handed out' );
    like( $r->{stderr}, qr/task 2 depends on task 1, which is still backlog/,
        'and the agent is told what it is about to start on top of' );
};

subtest 'pick --move into a terminal status does not warn' => sub {
    my $repo = _board(
        { id => 1, status => 'backlog' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo,
        'pick', '--claim', 'agent-p', '--status', 'todo', '--move', 'done' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/, 'nothing is being started' );
};

subtest 'a bare pick warns too -- the claim is the taking-up' => sub {
    # No --move anywhere. `karr pick --claim X` is the commonest call there is,
    # and after it the agent holds the card and starts; whether the status
    # changed on the way is beside the point. While this one stayed silent,
    # #123's own sentence -- "karr pick hands it out regardless" -- was still
    # true of the command it was written about.
    my $repo = _board(
        { id => 1, status => 'backlog' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'pick', '--claim', 'agent-p', '--status', 'todo' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    like( $r->{stdout}, qr/Picked task 2/, 'the card is handed out' );
    like( $r->{stderr}, qr/task 2 depends on task 1, which is still backlog/,
        'and the agent is told what is still open under it' );
    is( _task( $repo, 2 )->claimed_by, 'agent-p', 'the claim landed' );
    is( _task( $repo, 2 )->status, 'todo', 'and the status is untouched' );
};

subtest 'a bare pick with a satisfied dependency stays silent' => sub {
    my $repo = _board(
        { id => 1, status => 'done' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'pick', '--claim', 'agent-p', '--status', 'todo' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    like( $r->{stdout}, qr/Picked task 2/, 'the card is handed out' );
    unlike( $r->{stderr}, qr/depends on/, 'nothing outstanding, nothing said' );
};

subtest 'a bare pick of an already finished card says nothing' => sub {
    # --status is the one way a terminal card reaches the claim at all: the
    # shared App::karr::Role::PickRules/pickable excludes terminal statuses
    # only when --status is absent. So the status the card *stays in* has to
    # be the one judged when there is no --move, or picking up a finished card
    # would lecture about dependencies that stopped mattering when it was
    # finished.
    my $repo = _board(
        { id => 1, status => 'backlog' },
        { id => 2, status => 'done', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'pick', '--claim', 'agent-p', '--status', 'done' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    like( $r->{stdout}, qr/Picked task 2/, 'the finished card is handed out' );
    unlike( $r->{stderr}, qr/depends on/, 'and draws no dependency warning' );
};

subtest 'a bare pick puts the warning in --json, not on STDERR' => sub {
    my $repo = _board(
        { id => 1, status => 'backlog' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo,
        'pick', '--claim', 'agent-p', '--status', 'todo', '--json' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/, 'not on STDERR under --json' );

    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT decodes' ) or diag "stdout was: $r->{stdout}";
    like( ( $data->{dependency_warnings} || [] )->[0] // '',
        qr/depends on task 1, which is still backlog/,
        'the same sentence rides in the object' );
};

subtest 'pick --json carries the warning in the object' => sub {
    my $repo = _board(
        { id => 1, status => 'backlog' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'pick', '--claim', 'agent-p',
        '--status', 'todo', '--move', 'in-progress', '--json' );
    is( $r->{exit}, 0, 'pick succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/depends on/, 'not on STDERR under --json' );

    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT decodes' ) or diag "stdout was: $r->{stdout}";
    is( $data->{id}, 2, 'the picked card is still the payload' );
    like( ( $data->{dependency_warnings} || [] )->[0] // '',
        qr/depends on task 1, which is still backlog/,
        'with the warning alongside it' );
};

subtest 'show displays depends_on with the state of each dependency' => sub {
    my $repo = _board(
        { id => 1, status => 'done' },
        { id => 3, status => 'in-progress' },
        { id => 2, status => 'todo', depends_on => [ 1, 3, 99 ] },
    );

    my $r = _run_karr( $repo, 'show', '2' );
    is( $r->{exit}, 0, 'show succeeds' ) or diag $r->{stderr};
    like( $r->{stdout}, qr/^Depends:\s+\S/m,
        'the field is finally visible where a human looks' );
    like( $r->{stdout}, qr/1 \(done\)/,        'a finished dependency shows its status' );
    like( $r->{stdout}, qr/3 \(in-progress\)/, 'so does an unfinished one' );
    like( $r->{stdout}, qr/99 \(unknown\)/,    'and a missing one is marked as such' );
};

subtest 'show says nothing about dependencies when there are none' => sub {
    my $repo = _board( { id => 1, status => 'todo' } );

    my $r = _run_karr( $repo, 'show', '1' );
    is( $r->{exit}, 0, 'show succeeds' ) or diag $r->{stderr};
    unlike( $r->{stdout}, qr/^Depends:/m, 'no empty row for a card with no deps' );
};

subtest 'show --json still exposes the raw list' => sub {
    my $repo = _board(
        { id => 1, status => 'done' },
        { id => 2, status => 'todo', depends_on => [1] },
    );

    my $r = _run_karr( $repo, 'show', '2', '--json' );
    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT decodes' ) or diag "stdout was: $r->{stdout}";
    is_deeply( $data->{depends_on}, [1],
        'the machine-readable view keeps the ids themselves' );
};
}

##############################################################################
# t/127-depends-on-cli.t
{
package P_127_depends_on_cli;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;

# Ticket #124: depends_on could not be set from the CLI at all. Neither
# `create` nor `edit` had an option for it -- the field was reachable only
# through `karr import` of a file view or a hand edit, so after #123 karr
# warned about a relationship karr itself could not express (the #123 tests
# had to seed it through BoardStore directly).
#
#   create --depends-on 2,3            comma-separated ids, the --tags shape
#   edit   --add-depends-on 2,3        append-unique, the --add-tag shape
#   edit   --remove-depends-on 2       remove, absent ids are a no-op
#
# Set-time validation comes with it (kanban-md ValidateDependencyIDs,
# internal/task/validate.go:155), split along karr's own exit-code contract:
#
#   - a non-numeric id and an id the board does not have are wrong for every
#     id in the batch at once, so they condemn the whole invocation as a
#     usage error (exit 2) before anything is written -- on create, before
#     the id is allocated, so a rejected create burns no id (#54)
#   - a self-reference is per-id: `edit 4,5 --add-depends-on 5` is valid for
#     4 and wrong for 5, so it is a per-id failure inside the batch (#61),
#     exit 1, with the other ids still written
#
# Stored as numbers, not strings: the ids must round-trip numerically through
# the frontmatter and come out of --json as JSON numbers, the same care
# run_batch takes when it echoes ids.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

sub _build_init_board {
  my ( $name, @titles ) = @_;
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', $name )->{exit}, 0, "board '$name' initialized" );
  is( _run_karr( $repo, 'create', $_ )->{exit}, 0, "created: $_" ) for @titles;
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_INIT_BOARD;

sub _init_board {
    return _build_init_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_INIT_BOARD{ join( "\0", @_ ) } //= _build_init_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

sub _depends_on {
  my ( $repo, $id ) = @_;
  my $task = App::karr::Git->new( dir => $repo )->load_task_ref($id);
  return $task ? $task->depends_on : undef;
}

subtest 'create --depends-on sets the list' => sub {
  my $repo = _init_board( 'Create Board', 'Dep one', 'Dep two' );

  my $rv = _run_karr( $repo, 'create', 'Needs both', '--depends-on', '1,2' );
  is( $rv->{exit}, 0, 'create --depends-on succeeds' ) or diag( $rv->{stderr} );

  is_deeply( _depends_on( $repo, 3 ), [ 1, 2 ], 'the new card carries both ids' );

  # A repeated id inside one flag value carries no meaning and must not store
  # [1, 1] the way kanban-md's own unvalidated IntSlice would.
  is( _run_karr( $repo, 'create', 'Dup card', '--depends-on', '1,1' )->{exit},
    0, 'a duplicated id is accepted' );
  is_deeply( _depends_on( $repo, 4 ), [1], 'and collapsed to one entry' );
};

subtest 'the ids are numbers in the frontmatter and in --json' => sub {
  my $repo = _init_board( 'Numeric Board', 'Dep one', 'Dep two' );
  is( _run_karr( $repo, 'create', 'Needs both', '--depends-on', '1,2' )->{exit},
    0, 'card created with dependencies' );

  # The frontmatter must round-trip kanban-md's IntSlice: unquoted integers.
  # A Perl string "1" would dump as '1', which go-yaml then refuses to
  # unmarshal into an int.
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'view materialized' );
  my $card = path($repo)->child( 'tasks', '003-needs-both.md' )->slurp_utf8;
  like( $card, qr/^depends_on:\n- 1\n- 2$/m,
    'the file view carries unquoted integers' )
    or diag("wrote:\n$card");

  # Same on the JSON side: numbers, not strings -- asserted on the raw text,
  # because a Perl-side decode cannot tell 1 from "1".
  my $json = _run_karr( $repo, 'show', '3', '--json' );
  is( $json->{exit}, 0, 'show --json succeeds' );
  like( $json->{stdout}, qr/"depends_on":\[1,2\]/,
    '--json emits the ids as JSON numbers' )
    or diag( $json->{stdout} );
};

subtest 'edit --add-depends-on appends without duplicating' => sub {
  my $repo = _init_board( 'Add Board', 'Dep one', 'Dep two', 'Dep three', 'Needs them' );

  is( _run_karr( $repo, 'edit', '4', '--add-depends-on', '1,2' )->{exit},
    0, 'first add succeeds' );
  is_deeply( _depends_on( $repo, 4 ), [ 1, 2 ], 'both ids are on the card' );

  # 2 is already there and must not double up; 3 is new and must land -- and a
  # duplicate within the flag itself (3,3) must collapse too.
  is( _run_karr( $repo, 'edit', '4', '--add-depends-on', '2,3,3' )->{exit},
    0, 'second add succeeds' );
  is_deeply( _depends_on( $repo, 4 ), [ 1, 2, 3 ],
    'both duplicates are dropped, the new id is appended once' );
};

subtest 'edit --remove-depends-on removes, absent ids are a no-op' => sub {
  my $repo = _init_board( 'Remove Board', 'Dep one', 'Dep two', 'Needs them' );
  is( _run_karr( $repo, 'edit', '3', '--add-depends-on', '1,2' )->{exit},
    0, 'dependencies added' );

  is( _run_karr( $repo, 'edit', '3', '--remove-depends-on', '1' )->{exit},
    0, 'remove succeeds' );
  is_deeply( _depends_on( $repo, 3 ), [2], 'the removed id is gone' );

  # Removing an id that is not on the card must stay a success: it is how a
  # dependency on a since-deleted task is cleaned up, which is exactly the
  # state the #123 move-time warning reports.
  my $rv = _run_karr( $repo, 'edit', '3', '--remove-depends-on', '99' );
  is( $rv->{exit}, 0, 'removing an absent id is a no-op, not an error' )
    or diag( $rv->{stderr} );
  is_deeply( _depends_on( $repo, 3 ), [2], 'and the card is unchanged' );
};

subtest 'a self-reference is a per-id failure, not a batch abort' => sub {
  my $repo = _init_board( 'Self Board', 'Dep one', 'Dep two', 'Card four', 'Card five' );

  # Valid for 3, a self-reference for 4: #61 semantics say 3 is still written,
  # the batch exits 1, and the failure names the id.
  my $rv = _run_karr( $repo, 'edit', '3,4', '--add-depends-on', '4' );
  is( $rv->{exit}, 1, 'the batch exits 1' ) or diag( $rv->{stderr} );
  like( $rv->{stderr}, qr/Task 4 cannot depend on itself/,
    'the self-reference is named' );
  like( $rv->{stderr}, qr/1 of 2 ids failed/, 'and counted' );

  is_deeply( _depends_on( $repo, 3 ), [4], 'the valid id was still written' );
  is_deeply( _depends_on( $repo, 4 ), [], 'the self-reference was not' );
};

subtest 'an unknown id condemns the whole invocation as a usage error' => sub {
  my $repo = _init_board( 'Unknown Board', 'Dep one', 'Target' );

  my $create = _run_karr( $repo, 'create', 'Never born', '--depends-on', '1,99' );
  is( $create->{exit}, 2, 'create exits 2' ) or diag( $create->{stderr} );
  like( $create->{stderr}, qr/dependency task 99 does not exist on this board/,
    'the missing id is named' );

  # The #54 rule: validation runs before the id is allocated, so the rejected
  # create burned nothing and the next create still gets id 3.
  my $next = _run_karr( $repo, 'create', 'Id three' );
  is( $next->{exit}, 0, 'the next create succeeds' );
  like( $next->{stdout}, qr/Created task 3:/,
    'and got the id the rejected create did not burn' )
    or diag( $next->{stdout} );

  my $edit = _run_karr( $repo, 'edit', '2', '--add-depends-on', '99' );
  is( $edit->{exit}, 2, 'edit exits 2' ) or diag( $edit->{stderr} );
  like( $edit->{stderr}, qr/dependency task 99 does not exist on this board/,
    'with the same message' );
  is_deeply( _depends_on( $repo, 2 ), [], 'and the card is untouched' );
};

subtest 'a non-numeric id is a usage error before anything is written' => sub {
  my $repo = _init_board( 'Format Board', 'Dep one', 'Target' );

  my $create = _run_karr( $repo, 'create', 'Never born', '--depends-on', '1,x9' );
  is( $create->{exit}, 2, 'create exits 2' ) or diag( $create->{stderr} );
  like( $create->{stderr}, qr/invalid --depends-on id "x9"/,
    'the flag and the offending value are named' );

  my $add = _run_karr( $repo, 'edit', '2', '--add-depends-on', 'abc' );
  is( $add->{exit}, 2, 'edit --add-depends-on exits 2' );
  like( $add->{stderr}, qr/invalid --add-depends-on id "abc"/,
    'the add flag is named' );

  my $remove = _run_karr( $repo, 'edit', '2', '--remove-depends-on', 'abc' );
  is( $remove->{exit}, 2, 'edit --remove-depends-on exits 2' );
  like( $remove->{stderr}, qr/invalid --remove-depends-on id "abc"/,
    'the remove flag is named' );

  is_deeply( _depends_on( $repo, 2 ), [], 'the card is untouched throughout' );
};

subtest 'a batch with an unknown dependency writes no id at all' => sub {
  # The whole point of checking before the loop (#54): the same invocation as
  # a per-id failure would have written the first id before dying on the flag.
  my $repo = _init_board( 'Batch Board', 'Dep one', 'Card two', 'Card three' );

  my $rv = _run_karr( $repo, 'edit', '2,3', '--add-depends-on', '99' );
  is( $rv->{exit}, 2, 'the invocation is condemned as a whole' );
  is_deeply( _depends_on( $repo, 2 ), [], 'the first id was not written' );
  is_deeply( _depends_on( $repo, 3 ), [], 'nor the second' );
};
}

##############################################################################
# t/266-dependency-check-coverage.t
{
package P_266_dependency_check_coverage;

use strict;
use warnings;
use Test::More;

# Ticket k266: Devel::Cover reported low coverage for
# App::karr::Role::DependencyCheck. A targeted run of the tests that already
# exist (t/125-dependency-warnings.t, t/192-cross-board-dependencies.t and
# friends) turned out to already exercise every statement and every branch in
# the file -- what was still open was one *condition* inside a compound
# boolean (see the last unit subtest below) and a handful of edge cases the
# ticket named explicitly: cycles, a satisfied-vs-unsatisfied mix, and a
# command (handoff) that calls into this role but had no test of its own.
#
# The first half below composes App::karr::Role::DependencyCheck onto a bare
# stub -- the same style t/135-dependency-check-requires.t already
# uses to test this role in isolation --
# rather than driving it through `karr move`/`karr pick`. That is deliberate
# here: a self-reference, a two-card cycle, and a hand-planted stash value are
# all about the algorithm inside check_dependencies/dependency_report, not
# about any one command's wiring, and constructing them through the CLI would
# either be impossible (nothing lets an operator create a self-referencing
# depends_on) or would just be re-proving t/125's ground one more time. No
# git repository is touched by that half, exactly as none is touched by 135 or
# 140 -- there is no board state involved, only the role's own bookkeeping.
#
# The second half is the opposite: `karr handoff` composes this role through
# App::karr::Role::TaskMutation (t/135 pins that) but, unlike move/edit/pick,
# had no test asserting it actually warns. That is a real command-level gap
# and belongs behind the CLI, in its own isolated temp git repo, the way
# t/125's subtests are.

package DC::TestConsumer;
use Moo;

# Minimal stand-ins for the four collaborators DependencyCheck requires
# (t/135 pins the list). `store` returns $self so is_terminal_status lives
# right here rather than needing a second stub object. Declared before `with`
# below, the same order t/135's StubConsumer uses -- Role::Tiny checks
# `requires` at composition time, so a method meant to satisfy it has to exist
# on the class before the role is applied.
has _terminal => ( is => 'rw', default => sub { {} } );
has _tasks    => ( is => 'rw', default => sub { {} } );
has json      => ( is => 'rw', default => sub { 1 } );
has quiet     => ( is => 'rw', default => sub { 0 } );

sub store              { $_[0] }
sub is_terminal_status { my ( $self, $status ) = @_; return $self->_terminal->{$status} ? 1 : 0 }
sub find_task          { my ( $self, $id )     = @_; return $self->_tasks->{$id} }

with 'App::karr::Role::DependencyCheck';

package main;

use App::karr::Role::DependencyCheck;
use App::karr::Task;

sub _consumer {
    my $dc = DC::TestConsumer->new;
    $dc->_terminal( { done => 1, archived => 1 } );
    return $dc;
}

subtest 'a terminal move clears a previously stashed warning, not just skips reporting it' => sub {
    my $dc = _consumer();
    my $a  = App::karr::Task->new( id => 1, title => 'A', status => 'todo' );
    my $b  = App::karr::Task->new( id => 2, title => 'B', status => 'todo', depends_on => [1] );
    $dc->_tasks( { 1 => $a, 2 => $b } );

    my @first = $dc->check_dependencies( $b, 'in-progress' );
    is( scalar @first, 1, 'the unfinished dependency is stashed' );
    my %report1 = $dc->dependency_report(2);
    ok( exists $report1{dependency_warnings}, 'and dependency_report can see it' );

    # check_dependencies deletes the stashed slot for this id BEFORE it looks
    # at whether $new_status is terminal (App::karr::Role::DependencyCheck.pm,
    # the `delete ...; return () if ... is_terminal_status` order). A finish
    # is not a report -- it does not just decline to add a new warning, it
    # wipes out whatever the last check for this id left behind.
    my @second = $dc->check_dependencies( $b, 'done' );
    is_deeply( \@second, [], 'finishing the card returns no warnings' );
    my %report2 = $dc->dependency_report(2);
    ok( !exists $report2{dependency_warnings},
        'and the stale warning from the earlier, unfinished check is gone too' );
};

subtest 'a self-referencing dependency warns about itself without looping' => sub {
    my $dc = _consumer();
    my $c  = App::karr::Task->new( id => 3, title => 'C', status => 'todo', depends_on => [3] );
    $dc->_tasks( { 3 => $c } );

    my @w = $dc->check_dependencies( $c, 'in-progress' );
    is( scalar @w, 1, 'one warning -- reaching this line at all is the point' );
    like( $w[0], qr/task 3 depends on task 3, which is still todo/,
        'it is named the same way any other unfinished dependency is' );
};

subtest 'a dependency cycle warns on both sides without looping' => sub {
    my $dc = _consumer();
    my $x  = App::karr::Task->new( id => 10, title => 'X', status => 'todo', depends_on => [11] );
    my $y  = App::karr::Task->new( id => 11, title => 'Y', status => 'todo', depends_on => [10] );
    $dc->_tasks( { 10 => $x, 11 => $y } );

    # check_dependencies looks each dependency's status up directly -- it does
    # not walk the graph -- so a cycle is not a special case in the code. The
    # test still earns its place: it is exactly the kind of input a hand-typed
    # --depends-on invites, and this pins that it stays two independent,
    # unremarkable warnings rather than a hang or a crash.
    my @wx = $dc->check_dependencies( $x, 'in-progress' );
    is( scalar @wx, 1, 'X names Y' );
    like( $wx[0], qr/task 10 depends on task 11, which is still todo/, '...unfinished' );

    my @wy = $dc->check_dependencies( $y, 'in-progress' );
    is( scalar @wy, 1, 'and Y names X right back' );
    like( $wy[0], qr/task 11 depends on task 10, which is still todo/, '...also unfinished' );
};

subtest 'a local dependency and a cross-board link on the same card both stash, local first' => sub {
    my $dc = _consumer();
    my $a  = App::karr::Task->new( id => 1, title => 'A', status => 'todo' );
    my $d  = App::karr::Task->new(
        id => 20, title => 'D', status => 'todo',
        depends_on => [1], tags => ['needs:other#7'],
    );
    $dc->_tasks( { 1 => $a, 20 => $d } );

    my @w = $dc->check_dependencies( $d, 'in-progress' );
    is( scalar @w, 2, 'both warnings are recorded from the one call' );
    like( $w[0], qr/task 20 depends on task 1, which is still todo/,
        'the board-local one, from the depends_on loop, comes first' );
    like( $w[1], qr/task 20 waits on other#7 on another board/,
        'the cross-board one, from the needs loop, follows it' );
};

subtest 'dependency_report treats a defined-but-empty stash the same as no stash at all' => sub {
    # check_dependencies never leaves this state behind on its own: it only
    # ever stores a non-empty arrayref (`... = \@warnings if @warnings`) or
    # deletes the slot outright, so dependency_report's `$warnings &&
    # @$warnings` guard has a branch -- $warnings true, @$warnings false --
    # that no call through check_dependencies can reach. Devel::Cover's
    # condition report is exactly what flagged it (App::karr::Role::
    # DependencyCheck.pm:174). The guard is still there on purpose, and this
    # plants the state by hand to pin what it is defending: an id whose stash
    # is a reference to an empty list must report nothing, not an empty
    # warning entry.
    my $dc = _consumer();
    $dc->_dependency_warnings->{99} = [];

    my %report = $dc->dependency_report(99);
    is_deeply( \%report, {}, 'nothing is reported, and the key is absent' );
};

subtest 'a card with neither depends_on nor a needs tag never touches the stash' => sub {
    my $dc = _consumer();
    my $e  = App::karr::Task->new( id => 30, title => 'E', status => 'todo' );
    $dc->_tasks( { 30 => $e } );

    my @w = $dc->check_dependencies( $e, 'in-progress' );
    is_deeply( \@w, [], 'nothing to warn about' );
    my %report = $dc->dependency_report(30);
    is_deeply( \%report, {}, 'and nothing was ever stashed for it to find' );
};

# ---------------------------------------------------------------------------
# The command-level gap: `karr handoff` calls into this role exactly as
# move/edit/pick do (App::karr::Cmd::Handoff -> apply_status_change ->
# check_dependencies, then its own dependency_report call), but unlike them
# had no test asserting it. Through the CLI now, in its own throwaway repo.
# ---------------------------------------------------------------------------

use lib 't/lib';
use TestGit qw( git_at_least );
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;

sub _board {
    my (@specs) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';

    my $init = run_karr( $repo, 'init', '--name', 'Handoff Dep Board' );
    die "karr init failed: $init->{stderr}" if $init->{exit};

    my $git   = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );
    for my $spec (@specs) {
        $store->save_task(
            App::karr::Task->new(
                id     => $spec->{id},
                title  => $spec->{title} // "Task $spec->{id}",
                status => $spec->{status},
                ( $spec->{depends_on} ? ( depends_on => $spec->{depends_on} ) : () ),
            )
        );
    }
    $git->write_ref( 'refs/karr/meta/next-id', "50\n" );
    return $repo;
}

# The unit half above needs no git; only the CLI half does, and karr's support
# floor is git 2.4. Skip just that half on an older git (k374) -- a
# require_git_c here would plan skip_all after the unit subtests already ran.
SKIP: {
    skip( 'git older than 2.4: the CLI half needs a git karr supports', 3 )
        unless git_at_least( 2, 4 );

    subtest 'karr handoff warns about an unfinished dependency, same as move/edit/pick' => sub {
        my $repo = _board(
            { id => 1, status => 'todo' },
            { id => 2, status => 'todo', depends_on => [1] },
        );

        my $r = run_karr( $repo, 'handoff', '2', '--claim', 'agent-h' );
        is( $r->{exit}, 0, 'handoff succeeds' ) or diag $r->{stderr};
        like( $r->{stderr}, qr/task 2 depends on task 1, which is still todo/,
            'apply_status_change into the review column warns exactly as a move would (k123)' );
        like( $r->{stdout}, qr/Handed off task 2 -> review/, 'STDOUT reports the handoff as usual' );
        unlike( $r->{stdout}, qr/depends on/, 'and carries no warning of its own' );
    };

    subtest 'and carries it in --json, the same key move/edit/pick use' => sub {
        my $repo = _board(
            { id => 1, status => 'todo' },
            { id => 2, status => 'todo', depends_on => [1] },
        );

        my $r = run_karr( $repo, 'handoff', '2', '--claim', 'agent-h', '--json' );
        is( $r->{exit}, 0, 'handoff succeeds' ) or diag $r->{stderr};
        unlike( $r->{stderr}, qr/depends on/, 'nothing on STDERR under --json' );

        my $data = decode_json( $r->{stdout} );
        is( ref $data->{dependency_warnings}, 'ARRAY', 'the warning rides in the result object' );
        is( scalar @{ $data->{dependency_warnings} }, 1, 'one unsatisfied dependency' );
        like( $data->{dependency_warnings}[0], qr/depends on task 1, which is still todo/,
            'the same sentence STDERR would have carried' );
    };

    subtest 'a satisfied dependency at handoff time says nothing' => sub {
        my $repo = _board(
            { id => 1, status => 'done' },
            { id => 2, status => 'todo', depends_on => [1] },
        );

        my $r = run_karr( $repo, 'handoff', '2', '--claim', 'agent-h' );
        is( $r->{exit}, 0, 'handoff succeeds' ) or diag $r->{stderr};
        unlike( $r->{stderr}, qr/depends on/,
            'a dependency in a terminal status is satisfied, so handoff says nothing either' );
    };
}
}

##############################################################################
# t/301-k-prefix-task-id.t
{
package P_301_k_prefix_task_id;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Git;
use App::karr::CrossBoard;
use App::karr::Encoding qw( json_decode );

# Board ticket 301: the house `kNNN` spelling is accepted as a local task id
# wherever a bare number was expected -- `karr show k30` names the same card as
# `karr show 30`. Before this change `k30` reached refs/karr/tasks/k30/data and
# failed with "Task k30 not found" (exit 1); reproduced by hand on a temp board
# before the fix. The strip is surgical and only at the CLI-argument rim
# (App::karr::Role::BoardAccess/normalize_task_id, parse_ids, Handoff,
# App::karr::Role::DependencyArgs/parse_dependency_ids, and the id side of a
# cross-board BOARD#ID reference). The ref names built from the result stay
# numeric.
#
# A `k`/`K` is stripped only when it sits immediately in front of a run of
# digits with nothing else around it. Every other token -- a bare number, a
# lone `k`, `k1a`, `kanban`, `abc` -- is left verbatim and fails as before,
# which is what keeps the normalizer from being too greedy.

# In-process runner (t/lib/TestKarr.pm): ($cwd, @argv) in, { exit, stdout,
# stderr } out, dispatched through the shared App::karr::Dispatch path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

sub _build_init_board {
  my ( $name, @titles ) = @_;
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', $name )->{exit}, 0, "board '$name' initialized" );
  is( _run_karr( $repo, 'create', $_ )->{exit}, 0, "created: $_" ) for @titles;
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_INIT_BOARD;

sub _init_board {
    return _build_init_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_INIT_BOARD{ join( "\0", @_ ) } //= _build_init_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

sub _task { App::karr::Git->new( dir => $_[0] )->load_task_ref( $_[1] ) }

subtest 'parse_ids: k30 resolves the same card as 30 (show)' => sub {
  my $repo = _init_board( 'Show Board', 'First card', 'Second card' );

  my $bare = _run_karr( $repo, 'show', '1' );
  my $kform = _run_karr( $repo, 'show', 'k1' );
  is( $kform->{exit}, 0, 'show k1 succeeds' ) or diag( $kform->{stderr} );
  is( $kform->{stdout}, $bare->{stdout}, 'show k1 prints exactly what show 1 does' );

  # Case-insensitive.
  my $upper = _run_karr( $repo, 'show', 'K1' );
  is( $upper->{exit}, 0, 'show K1 succeeds' );
  is( $upper->{stdout}, $bare->{stdout}, 'show K1 matches show 1 too' );

  # A mixed batch: k1, 2 and K2 (deduped by the command) all land.
  my $batch = _run_karr( $repo, 'show', 'k1,2' );
  is( $batch->{exit}, 0, 'mixed batch k1,2 succeeds' ) or diag( $batch->{stderr} );
  like( $batch->{stdout}, qr/First card/,  'card 1 shown via k1' );
  like( $batch->{stdout}, qr/Second card/, 'card 2 shown via bare 2' );
};

subtest 'parse_ids: a mutating batch command applies to the k-form id' => sub {
  my $repo = _init_board( 'Move Board', 'Movable' );

  my $rv = _run_karr( $repo, 'move', 'k1', 'in-progress', '--claim', 'agent-a' );
  is( $rv->{exit}, 0, 'move k1 succeeds' ) or diag( $rv->{stderr} );
  is( _task( $repo, 1 )->status, 'in-progress', 'card 1 was moved' );
};

subtest 'Handoff: the direct pos[0] path accepts k-notation' => sub {
  my $repo = _init_board( 'Handoff Board', 'Handoffable' );
  is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', 'agent-a' )->{exit},
    0, 'card started' );

  my $rv = _run_karr( $repo, 'handoff', 'K1', '--claim', 'agent-a' );
  is( $rv->{exit}, 0, 'handoff K1 succeeds' ) or diag( $rv->{stderr} );
  like( $rv->{stdout}, qr/Handed off task 1/, 'the numeric id is reported' );
};

subtest 'dependency ids: --depends-on / --add-depends-on accept k-notation' => sub {
  my $repo = _init_board( 'Dep Board', 'Dep one', 'Dep two', 'Needs them' );

  my $create = _run_karr( $repo, 'create', 'Needs k1', '--depends-on', 'k1,2' );
  is( $create->{exit}, 0, 'create --depends-on k1,2 succeeds' ) or diag( $create->{stderr} );
  is_deeply( _task( $repo, 4 )->depends_on, [ 1, 2 ],
    'the k-form and the bare id are both stored as numbers' );

  my $edit = _run_karr( $repo, 'edit', '3', '--add-depends-on', 'K1' );
  is( $edit->{exit}, 0, 'edit --add-depends-on K1 succeeds' ) or diag( $edit->{stderr} );
  is_deeply( _task( $repo, 3 )->depends_on, [1], 'the dependency landed as a number' );
};

subtest 'a token that is not k+digits is left verbatim and still fails' => sub {
  my $repo = _init_board( 'Reject Board', 'Only card' );

  # `kanban` and `k1a` are not the kNNN shape: unchanged, and still not found.
  my $word = _run_karr( $repo, 'show', 'kanban' );
  isnt( $word->{exit}, 0, 'show kanban fails' );
  like( $word->{stderr}, qr/Task kanban not found/, 'the token is echoed verbatim' );

  my $tail = _run_karr( $repo, 'show', 'k1a' );
  isnt( $tail->{exit}, 0, 'show k1a fails' );
  like( $tail->{stderr}, qr/Task k1a not found/, 'a trailing non-digit is not stripped' );

  # A bad dependency id keeps its usage error, and names the value as typed.
  my $dep = _run_karr( $repo, 'edit', '1', '--add-depends-on', 'k1a' );
  is( $dep->{exit}, 2, 'edit --add-depends-on k1a is a usage error' );
  like( $dep->{stderr}, qr/invalid --add-depends-on id "k1a"/,
    'the offending value is named as the caller typed it' );
};

subtest 'CrossBoard: the id side of BOARD#ID accepts k-notation' => sub {
  my $bare  = App::karr::CrossBoard->parse_ref( '--needs', 'other-repo#7' );
  my $kform = App::karr::CrossBoard->parse_ref( '--needs', 'other-repo#k7' );
  is_deeply( $kform, $bare, 'other-repo#k7 parses identically to other-repo#7' );
  is( $kform->{id}, 7, 'the id is the bare number' );

  # A single k only, and still nothing but digits after it.
  eval { App::karr::CrossBoard->parse_ref( '--needs', 'other-repo#kk7' ) };
  like( $@, qr/invalid --needs reference/, 'other-repo#kk7 is still refused' );
  eval { App::karr::CrossBoard->parse_ref( '--needs', 'other-repo#k' ) };
  like( $@, qr/invalid --needs reference/, 'other-repo#k with no digits is refused' );
};

# Board ticket 310: `karr log --task` was left out of k301. Its option was
# declared `format => 'i'`, so Getopt::Long refused `k5` before karr ever saw it
# ("Value "k5" invalid for option task (number expected)", exit 2) -- while the
# Changes entry promised the k spelling works anywhere a bare number does.
# Reproduced against the pre-fix code: both k-form checks below failed there.
subtest 'log --task: k5 and K5 filter exactly like 5' => sub {
  my $repo = _init_board( 'Log Board', map {"Card $_"} 1 .. 5 );
  # A second entry each for 5 and for 1, so the filter has something to drop
  # and something to keep beyond the create entries.
  is( _run_karr( $repo, 'move', '5', 'todo' )->{exit}, 0, 'card 5 moved' );
  is( _run_karr( $repo, 'move', '1', 'todo' )->{exit}, 0, 'card 1 moved' );

  my $bare = _run_karr( $repo, 'log', '--task', '5' );
  is( $bare->{exit}, 0, 'log --task 5 succeeds' ) or diag( $bare->{stderr} );

  my @lines = split /\n/, $bare->{stdout};
  is( scalar @lines, 2, 'task 5 has its create and its move entry' );
  is( scalar( grep { !/ task#5 / } @lines ), 0, 'and only task 5 entries are shown' );

  for my $spelling (qw( k5 K5 )) {
    my $rv = _run_karr( $repo, 'log', '--task', $spelling );
    is( $rv->{exit}, 0, "log --task $spelling succeeds" ) or diag( $rv->{stderr} );
    is( $rv->{stdout}, $bare->{stdout}, "log --task $spelling prints exactly what --task 5 does" );
  }

  my $json = _run_karr( $repo, 'log', '--json', '--task', 'k5' );
  is( $json->{exit}, 0, 'log --json --task k5 succeeds' ) or diag( $json->{stderr} );
  my $entries = eval { json_decode( $json->{stdout} ) } || [];
  is_deeply( [ map { $_->{task_id} } @$entries ], [ 5, 5 ],
    'the JSON payload holds the two task 5 entries' );
};

subtest 'log --task: a token that is not an id is still a usage error' => sub {
  my $repo = _init_board( 'Log Reject Board', 'Only card' );

  # What held before the fix and has to hold after it: exit 2, the value named
  # as typed, and no log line printed in its place.
  for my $token (qw( abc k kk5 k5x )) {
    my $rv = _run_karr( $repo, 'log', '--task', $token );
    is( $rv->{exit}, 2, "log --task $token exits 2" );
    like( $rv->{stderr}, qr/"\Q$token\E"/, "the value $token is named verbatim" );
    unlike( $rv->{stdout}, qr/task#/, 'no log entry is printed' );
  }

  # Validated before the board is looked up, like --since and --action: a
  # repository with no board still answers a bad --task with exit 2.
  my $bare_repo = _init_repo();
  my $rv = _run_karr( $bare_repo, 'log', '--task', 'abc' );
  is( $rv->{exit}, 2, 'log --task abc exits 2 on a repository with no board' );
};

# Board ticket 312: after k310, --task filtered only when the id was truthy, so
# `--task 0` and `--task k0` applied no filter and printed the whole log, while
# `--task 00` (a true string) filtered for task 0 and printed none -- two
# answers for one value, and neither says the value is wrong. Task ids start
# at 1, so 0 in any spelling is a usage error like every other value that
# names no task. Reproduced against the pre-fix code: 0 and k0 exited 0 with
# both create entries on STDOUT, 00 and K00 exited 0 with "No log entries.".
subtest 'log --task: 0 in any spelling is a usage error, not "no filter"' => sub {
  my $repo = _init_board( 'Log Zero Board', 'Card one', 'Card two' );

  for my $token (qw( 0 k0 K0 00 k00 )) {
    my $rv = _run_karr( $repo, 'log', '--task', $token );
    is( $rv->{exit}, 2, "log --task $token exits 2" );
    like( $rv->{stderr}, qr/invalid --task id "\Q$token\E" \(ids start at 1\)/,
      "the value $token is named verbatim, with the reason" );
    is( $rv->{stdout}, '', 'nothing is printed on STDOUT' );
  }

  # Validated before the board is looked up, like the other --task checks.
  my $bare_repo = _init_repo();
  my $rv = _run_karr( $bare_repo, 'log', '--task', '0' );
  is( $rv->{exit}, 2, 'log --task 0 exits 2 on a repository with no board' );

  # A leading zero on a real id still names that id: 01 is card 1.
  my $one  = _run_karr( $repo, 'log', '--task', '1' );
  my $zero = _run_karr( $repo, 'log', '--task', '01' );
  is( $zero->{exit}, 0, 'log --task 01 succeeds' ) or diag( $zero->{stderr} );
  is( $zero->{stdout}, $one->{stdout}, 'log --task 01 prints exactly what --task 1 does' );
};

# The check k312 asked for: dependency ids do not share the log hole. 0 on the
# adding side is already refused before anything is written, through
# assert_dependencies_exist (no card 0 exists); on the removing side it is the
# same no-op as any id the card does not carry -- deliberately legal, because
# removing an absent id is how a stale dependency is cleaned up. Pinned so the
# adding side cannot start storing a 0.
subtest 'dependency ids: 0 is never added as a dependency' => sub {
  my $repo = _init_board( 'Dep Zero Board', 'Only card' );

  for my $token (qw( 0 k0 00 )) {
    my $create = _run_karr( $repo, 'create', 'Needs zero', '--depends-on', $token );
    is( $create->{exit}, 2, "create --depends-on $token is a usage error" );
    like( $create->{stderr}, qr/dependency task 0 does not exist/, 'the reason is given' );

    my $edit = _run_karr( $repo, 'edit', '1', '--add-depends-on', $token );
    is( $edit->{exit}, 2, "edit --add-depends-on $token is a usage error" );
  }
  is_deeply( _task( $repo, 1 )->depends_on, [], 'card 1 carries no dependency' );
  ok( !App::karr::Git->new( dir => $repo )->load_task_ref(2), 'and no card was created' );
};

subtest 'dependency ids: --remove-depends-on accepts k-notation' => sub {
  my $repo = _init_board( 'Remove Dep Board', 'Dep one', 'Dep two', 'Needs them' );
  is( _run_karr( $repo, 'edit', '3', '--add-depends-on', '1,2' )->{exit},
    0, 'card 3 depends on 1 and 2' );

  my $lower = _run_karr( $repo, 'edit', '3', '--remove-depends-on', 'k1' );
  is( $lower->{exit}, 0, 'edit --remove-depends-on k1 succeeds' ) or diag( $lower->{stderr} );
  is_deeply( _task( $repo, 3 )->depends_on, [2], 'k1 removed dependency 1' );

  my $upper = _run_karr( $repo, 'edit', '3', '--remove-depends-on', 'K2' );
  is( $upper->{exit}, 0, 'edit --remove-depends-on K2 succeeds' ) or diag( $upper->{stderr} );
  is_deeply( _task( $repo, 3 )->depends_on, [], 'K2 removed dependency 2' );
};

subtest 'dependency ids: the usage error names the kNNN spelling' => sub {
  my $repo = _init_board( 'Dep Message Board', 'Only card' );

  my $rv = _run_karr( $repo, 'edit', '1', '--add-depends-on', 'abc' );
  is( $rv->{exit}, 2, 'edit --add-depends-on abc is a usage error' );
  like( $rv->{stderr},
    qr/invalid --add-depends-on id "abc" \(ids are comma-separated numbers or kNNN\)/,
    'the message says the k spelling is accepted too' );
};
}

done_testing;
