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
# t/44-delete-ref-backed.t
{
package P_44_delete_ref_backed;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;

# Regression for karr board ticket #12.
#
# BUG: `karr delete ID --yes` crashes on EVERY ref-backed task (the normal
#     case -- tasks live in refs/karr/tasks/*, not as files on disk):
#         Can't call method "remove" on an undefined value
#     at Cmd/Delete.pm line 75, because it calls `$task->file_path->remove`
#     and file_path is never set on tasks loaded via find_task (only
#     Task::write / ::from_file set it -- same family as ticket #4, where
#     Archive called `$task->save`).
#
# Even if file_path were set, the operation itself would be wrong: it would
# only unlink the materialized view file, never the canonical ref
# refs/karr/tasks/ID/data -- the task would reappear on the next
# materialize/find_task. Correct persistence is BoardStore::delete_task($id)
# (BoardStore.pm, deletes the ref; already used by serialize_from), exposed
# on the BoardAccess role as $self->delete_task($id).
#
# Found by karr-test-writer while probing for ticket #11 (see t/43's
# file-level note).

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

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _build_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $init = _run_karr( $repo, undef, 'init', '--name', 'Delete Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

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

# Seeds tasks 1..$n, titled "Task 1".."Task $n".
sub _seed_tasks {
    my ( $repo, $n ) = @_;
    for my $i ( 1 .. $n ) {
        my $rv = _run_karr( $repo, undef, 'create', '--title', "Task $i", '--status', 'todo' );
        is( $rv->{exit}, 0, "seed task $i created" ) or diag $rv->{stderr};
    }
}

sub _task_ref_exists {
    my ( $repo, $id ) = @_;
    my $git = App::karr::Git->new( dir => $repo );
    return $git->ref_exists("refs/karr/tasks/$id/data");
}

subtest 'delete a ref-backed task: does not crash, deletes the canonical ref (RED today, ticket #12)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 2 );

    ok( _task_ref_exists( $repo, 1 ), 'preflight: task 1 ref exists before delete' );

    my $rv = _run_karr( $repo, undef, 'delete', 1, '--yes' );

    is( $rv->{exit}, 0, 'delete 1 --yes exits 0 (does not die)' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Can't call method/, 'stderr has no crash trace' );
    like( $rv->{stdout}, qr/Deleted task 1: Task 1/, 'stdout reports the deletion' );

    ok( !_task_ref_exists( $repo, 1 ), 'the canonical ref refs/karr/tasks/1/data is gone' );

    my $show_deleted = _run_karr( $repo, undef, 'show', 1 );
    isnt( $show_deleted->{exit}, 0, 'show 1 fails afterwards: find_task(1) is undef' );

    my $show_other = _run_karr( $repo, undef, 'show', 2 );
    is( $show_other->{exit}, 0, 'the other task (2) is untouched' ) or diag $show_other->{stderr};
    like( $show_other->{stdout}, qr/Task 2/, 'task 2 still has its content' );
};

subtest 'comma batch delete 1,2 --yes: both tasks gone (RED today, ticket #12)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 2 );

    my $rv = _run_karr( $repo, undef, 'delete', '1,2', '--yes' );

    is( $rv->{exit}, 0, 'delete 1,2 --yes exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Deleted task 1: Task 1/, 'stdout reports task 1 deleted' );
    like( $rv->{stdout}, qr/Deleted task 2: Task 2/, 'stdout reports task 2 deleted' );

    ok( !_task_ref_exists( $repo, 1 ), 'ref for task 1 is gone' );
    ok( !_task_ref_exists( $repo, 2 ), 'ref for task 2 is gone' );
};

subtest '--json variant: deleted flag reported, no crash (RED today, ticket #12)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    my $rv = _run_karr( $repo, undef, 'delete', 1, '--yes', '--json' );

    is( $rv->{exit}, 0, 'delete 1 --yes --json exits 0' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Can't call method/, 'stderr has no crash trace' );

    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( !$@, 'stdout is valid JSON' ) or diag "stdout was: $rv->{stdout}\nerror: $@";
    is( $data->{id}, 1, 'json result names task id 1' );
    ok( $data->{deleted}, 'json result has a truthy deleted flag' );

    ok( !_task_ref_exists( $repo, 1 ), 'the ref for task 1 is gone' );
};

# ------------------------------------------------ non-regression, re-pinned
}

##############################################################################
# t/236-delete-dependent-warning.t
{
package P_236_delete_dependent_warning;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #236: `karr delete` said nothing about the cards left pointing at the
# id it removed. `karr edit 6 --add-depends-on 2` then `karr delete 2 --yes`
# printed "Deleted task 2" and nothing else, and card 6 was left carrying a
# dependency on an id the board no longer has -- which `karr show 6` then
# renders as "2 (unknown)". The information existed, it simply arrived after
# the only moment it could have stopped anybody.
#
# kanban-md collects board.FindDependents before the delete and prints each hit
# as a "Warning:" on STDERR (cmd/delete.go, internal/board/board.go:53-72). It
# warns and deletes anyway, and karr follows: refusing would make a hard delete
# depend on cards the operator may not care about, and karr already answers the
# whole depends_on family by warning rather than blocking (#123).
#
# It weighs more here than in the reference, because karr's `delete` really
# removes the ref while kanban-md's archives the card -- and karr has `archive`
# as the soft way out, which is exactly where this warning sends a caller.
#
# The channel is the one App::karr::Role::DependencyCheck already argued for:
# the human copy on STDERR so STDOUT stays parseable, --json carrying the same
# sentence in the result object because a JSON consumer never reads STDERR, and
# --quiet silencing the STDERR copy only.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. This file's own
# convention -- a leading SCALAR ref in @argv standing for the answer typed at
# `karr delete`'s confirmation prompt -- still works, now routed through
# run_karr_stdin. KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr {
    my ( $cwd, @argv ) = @_;
    my $stdin_text = ref $argv[0] eq 'SCALAR' ? ${ shift @argv } : undef;
    return defined $stdin_text
        ? run_karr_stdin( $cwd, $stdin_text, @argv )
        : run_karr( $cwd, @argv );
}

# A fresh isolated temp repo per subtest, never the developer's real board.
# Seeded through BoardStore rather than `karr create`, because `parent` has no
# CLI route at all (App::karr::Task) and depends_on only has one on cards that
# already exist.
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

    my $init = _run_karr( $repo, 'init', '--name', 'Dependent Board' );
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
                status => $spec->{status} // 'todo',
                ( $spec->{depends_on} ? ( depends_on => $spec->{depends_on} ) : () ),
                ( defined $spec->{parent} ? ( parent => $spec->{parent} ) : () ),
            )
        );
    }
    $git->write_ref( 'refs/karr/meta/next-id', "50\n" );

    return $repo;
}

sub _task {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->load_task_ref($id);
}

subtest 'deleting a card another card depends on warns and names it' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'K6', depends_on => [2] },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes' );
    is( $r->{exit}, 0, 'the delete is not refused -- warn, do not block' )
        or diag $r->{stderr};
    like( $r->{stderr}, qr/^Warning: task 6 \(K6\) depends on task 2/m,
        'the warning names the dependent card by id and title' );
    like( $r->{stderr}, qr/karr archive 2/,
        'and points at the soft way out karr has and kanban-md does not' );
    like( $r->{stdout}, qr/Deleted task 2: K2/, 'STDOUT reports the delete as usual' );
    unlike( $r->{stdout}, qr/Warning/,
        'and carries no warning of its own, so it stays parseable' );
    ok( !_task( $repo, 2 ), 'the card really is gone -- the warning accompanies' );
};

subtest 'a card nothing depends on is deleted in silence' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'K6' },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/,
        'nothing points at the card, so there is nothing to say' );
};

subtest 'a card depending on a different id is not a dependent' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 3, title => 'K3' },
        { id => 6, title => 'K6', depends_on => [3] },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes' );
    unlike( $r->{stderr}, qr/Warning/, 'ids 3 and 2 are not the same id' );
};

subtest 'every dependent is named, not just the first' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 5, title => 'Five',  depends_on => [ 1, 2 ] },
        { id => 6, title => 'Six',   depends_on => [2] },
        { id => 7, title => 'Seven', depends_on => [3] },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes' );
    like( $r->{stderr}, qr/task 5 \(Five\) depends on task 2/, 'the first is named' );
    like( $r->{stderr}, qr/task 6 \(Six\) depends on task 2/,  'and so is the second' );
    unlike( $r->{stderr}, qr/task 7/, 'the one pointing elsewhere is not' );
};

subtest 'the warning reaches the operator before the confirmation is answered' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'K6', depends_on => [2] },
    );

    # Answering "n" is the whole point of warning at all: the card survives, so
    # a warning printed after the delete would never have been printed here.
    my $r = _run_karr( $repo, \"n\n", 'delete', '2' );
    is( $r->{exit}, 0, 'answering no is an answer, not a failure' )
        or diag $r->{stderr};
    like( $r->{stderr}, qr/task 6 \(K6\) depends on task 2/,
        'the warning was given while the answer was still open' );
    like( $r->{stdout}, qr/Skipped task 2/, 'and the operator could act on it' );
    ok( _task( $repo, 2 ), 'so the card is still there' );
};

subtest 'a card carrying the deleted id as parent is reported too' => sub {
    # kanban-md's FindDependents reports both. karr has no --parent option, but
    # `karr import` brings the field in from a kanban-md board and Task keeps
    # it, so the value can be real -- and unlike depends_on, nothing in karr
    # renders it afterwards, so this warning is the only place an orphaned
    # child is ever mentioned.
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'Child', parent => 2 },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    like( $r->{stderr}, qr/task 6 \(Child\) has task 2 as its parent/,
        'a child is a dependent in its own words' );
    unlike( $r->{stderr}, qr/depends on/,
        'and not in the words used for a depends_on entry' );
};

subtest '--json carries the warning in the object and not on STDERR' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'K6', depends_on => [2] },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes', '--json' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/,
        'nothing on STDERR: a JSON consumer would never see it there' );

    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT is still one decodable JSON object' )
        or diag "stdout was: $r->{stdout}";
    is( ref $data->{dependent_warnings}, 'ARRAY',
        'the warning rides in the result object' );
    is( scalar @{ $data->{dependent_warnings} }, 1, 'one dependent card' );
    like( $data->{dependent_warnings}[0], qr/task 6 \(K6\) depends on task 2/,
        'and it is the same sentence STDERR would have carried' );
};

subtest '--json omits the key entirely when there is nothing to say' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'K6' },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes', '--json' );
    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT decodes' ) or diag "stdout was: $r->{stdout}";
    ok( !exists $data->{dependent_warnings},
        'no empty array to make a consumer test for length' );
};

subtest '--quiet silences it' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 6, title => 'K6', depends_on => [2] },
    );

    my $r = _run_karr( $repo, 'delete', '2', '--yes', '--quiet' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/, 'STDERR says nothing under --quiet' );
    unlike( $r->{stdout}, qr/Warning/, 'and it did not move to STDOUT either' );
    ok( !_task( $repo, 2 ), 'the delete still happened' );
};

subtest 'a batch warns per deleted id' => sub {
    my $repo = _board(
        { id => 2, title => 'K2' },
        { id => 3, title => 'K3' },
        { id => 6, title => 'K6', depends_on => [ 2, 3 ] },
    );

    my $r = _run_karr( $repo, 'delete', '2,3', '--yes' );
    is( $r->{exit}, 0, 'both ids are deleted' ) or diag $r->{stderr};
    like( $r->{stderr}, qr/task 6 \(K6\) depends on task 2/, 'the first id warns' );
    like( $r->{stderr}, qr/task 6 \(K6\) depends on task 3/, 'and so does the second' );
};
}

##############################################################################
# t/242-delete-cross-board-warning.t
{
package P_242_delete_cross_board_warning;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;

# Ticket #242: the cross-board half of #236. `karr delete` learned to name the
# cards on *this* board that were left pointing at the id it removes; a card on
# another board waiting through a `needs:` link got nothing, and found out the
# way #236's dependents used to:
#
#     boardA$ karr delete 1 --yes        -> Deleted task 1: Fix the API
#     boardB$ karr needs
#     -> needs boardA#1 -- task 1 does not exist on board boardA
#
# It is worse than the local case. App::karr::CrossBoard/link_state calls that
# state `missing`, and `karr needs --resolve` refuses on purpose to settle a
# link whose card cannot be read -- so a card blocked on that link stays
# blocked, with nothing over there able to lift it.
#
# The far board is still not opened, and this test does not ask it to be: the
# escalation protocol writes its far end onto the card being deleted itself
# (`escalated-from:<board>#<id>`, `karr create --escalated-from`), so the far
# card can be *named* from this board's own tag without a path this command
# does not have. Resolving it stays `karr needs`' job.
#
# `needs:` on the card being deleted is reported too, in different words: no
# link breaks over there -- it goes with the card -- what ends is anything on
# this board waiting for the far card at all.
#
# Channel is #236's: STDERR for the human copy, --quiet silences it, --json
# carries the same sentences in the result object. The key is its own,
# `cross_board_warnings`, because a consumer that can act on a dangling
# dependency on this board cannot act on a card in another repository.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. This file's own
# convention -- a leading SCALAR ref in @argv standing for the answer typed at
# `karr delete`'s confirmation prompt -- still works, now routed through
# run_karr_stdin. KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr {
    my ( $cwd, @argv ) = @_;
    my $stdin_text = ref $argv[0] eq 'SCALAR' ? ${ shift @argv } : undef;
    return defined $stdin_text
        ? run_karr_stdin( $cwd, $stdin_text, @argv )
        : run_karr( $cwd, @argv );
}

# A board of a given *name*, because a cross-board reference is a board name
# and that name is the repository's directory basename
# (App::karr::CrossBoard). Always under a fresh temp parent, never the
# developer's own board.
sub _build_board {
    my ( $name ) = @_;
    my $dir = path( tempdir( CLEANUP => 1 ) )->child($name);
    $dir->mkpath;
    system( 'git', 'init', '-q', "$dir" ) == 0 or die 'git init';
    system( 'git', '-C', "$dir", 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', "$dir", 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';
    my $init = _run_karr( "$dir", 'init', '--name', $name );
    die "karr init failed: $init->{stderr}" if $init->{exit};
    return "$dir";
}

# k402: one board per name is built once and copied for every later caller,
# under the same directory name; MSWin32 has no cp.
my %TEMPLATE;

sub _board {
    my ($name) = @_;
    return _build_board($name) if $^O eq 'MSWin32';
    my $from = $TEMPLATE{$name} //= _build_board($name);
    my $dir  = path( tempdir( CLEANUP => 1 ) )->child($name);
    $dir->mkpath;
    system( 'cp', '-Rp', "$from/.", "$dir" ) == 0 or die 'copy the board';
    return "$dir";
}

sub _create {
    my ( $repo, @argv ) = @_;
    my $r = _run_karr( $repo, 'create', @argv );
    die "karr create failed: $r->{stderr}" if $r->{exit};
    return $r;
}

sub _task {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->load_task_ref($id);
}

subtest 'the far card that raised this one is named before it goes' => sub {
    my $far  = _board('boardB');
    my $here = _board('boardA');

    _create( $far,  'Real waiter', '--needs', 'boardA#1' );
    _create( $here, 'Fix the API', '--escalated-from', 'boardB#1' );

    my $before = _run_karr( $far, 'needs', '--board', "boardA=$here" );
    like( $before->{stdout}, qr/needs boardA#1 -- backlog \(open\)/,
        'the link resolves while the card is there' ) or diag $before->{stderr};

    my $r = _run_karr( $here, 'delete', '1', '--yes' );
    is( $r->{exit}, 0, 'the delete is not refused -- warn, do not block' )
        or diag $r->{stderr};
    like( $r->{stderr}, qr/task 1 \(Fix the API\) was escalated from boardB#1/,
        'the warning names the far card out of the tag on the card being deleted' );
    like( $r->{stderr}, qr/karr archive 1/,
        'and offers the door that keeps the far link resolvable' );
    # The door is offered with its side effect, not as a clean way out (#250):
    # a settled link says the far card is closed, never that it succeeded.
    like( $r->{stderr}, qr/reads as settled over there, finished or not/,
        'and says what archiving reports over there, finished or given up' );
    like( $r->{stdout}, qr/Deleted task 1: Fix the API/,
        'STDOUT reports the delete as usual' );
    unlike( $r->{stdout}, qr/Warning/, 'and stays parseable' );
    ok( !_task( $here, 1 ), 'the card really is gone -- the warning accompanies' );

    my $after = _run_karr( $far, 'needs', '--board', "boardA=$here" );
    like( $after->{stdout}, qr/task 1 does not exist on board boardA/,
        'this is the damage the warning was about, and it was named first' );
};

subtest 'the far board is never opened to say it' => sub {
    # The tag alone carries the reference, so a board name this machine cannot
    # place anywhere is still named -- no fleet config, no directory, nothing
    # remote. That is the honest reach: name the far card, do not resolve it.
    my $here = _board('boardA');
    _create( $here, 'Fix the API', '--escalated-from', 'nowhere-at-all#42' );

    my $r = _run_karr( $here, 'delete', '1', '--yes' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    like( $r->{stderr}, qr/was escalated from nowhere-at-all#42/,
        'the reference is named without being resolved' );
    unlike( $r->{stderr}, qr/unknown board/,
        'and nothing tried to place it on this machine' );
};

subtest 'a card waiting on another board says something else' => sub {
    my $here = _board('boardA');
    _create( $here, 'Waiting card', '--needs', 'other-repo#7' );

    my $r = _run_karr( $here, 'delete', '1', '--yes' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    like( $r->{stderr},
        qr/task 1 \(Waiting card\) waits on other-repo#7 on another board/,
        'the outgoing link is reported in its own words' );
    unlike( $r->{stderr}, qr/was escalated from/,
        'and not in the words of the incoming one' );
    unlike( $r->{stderr}, qr/karr archive/,
        'no archive door: nothing over there breaks, so keeping the card fixes nothing' );
};

subtest 'both directions on one card are two sentences' => sub {
    my $here = _board('boardA');
    _create( $here, 'Middle', '--escalated-from', 'boardB#5', '--needs', 'boardC#9' );

    my $r = _run_karr( $here, 'delete', '1', '--yes' );
    like( $r->{stderr}, qr/was escalated from boardB#5/, 'the incoming link is named' );
    like( $r->{stderr}, qr/waits on boardC#9/,           'and so is the outgoing one' );
};

subtest 'a card with no cross-board tag is deleted in silence' => sub {
    my $here = _board('boardA');
    _create( $here, 'Plain card' );

    my $r = _run_karr( $here, 'delete', '1', '--yes' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/, 'nothing to say about any other board' );
};

subtest 'a tag carrying the prefix but no reference is not a link' => sub {
    # tags is free text and karr owns the typed doors -- App::karr::CrossBoard
    # skips a malformed one rather than reporting a third state, and a delete
    # must not invent one either.
    my $here = _board('boardA');
    _create( $here, 'Hand typed', '--tags', 'needs:whatever' );

    my $r = _run_karr( $here, 'delete', '1', '--yes' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/, 'no reference, no warning' );
};

subtest '--json carries them in their own key, and not on STDERR' => sub {
    my $here = _board('boardA');
    _create( $here, 'Fix the API', '--escalated-from', 'boardB#5' );
    _create( $here, 'Local dependent', '--depends-on', '1' );

    my $r = _run_karr( $here, 'delete', '1', '--yes', '--json' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/,
        'nothing on STDERR: a JSON consumer would never see it there' );

    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT is still one decodable JSON object' )
        or diag "stdout was: $r->{stdout}";
    is( ref $data->{cross_board_warnings}, 'ARRAY',
        'the cross-board warning rides in the result object' );
    is( scalar @{ $data->{cross_board_warnings} }, 1, 'one far card' );
    like( $data->{cross_board_warnings}[0], qr/was escalated from boardB#5/,
        'and it is the sentence STDERR would have carried' );

    is( scalar @{ $data->{dependent_warnings} }, 1,
        'the board-local warning keeps its own key' );
    like( $data->{dependent_warnings}[0], qr/task 2 \(Local dependent\) depends on task 1/,
        'and its own sentence: this board is not the other board' );
};

subtest '--json omits the key entirely when there is nothing to say' => sub {
    my $here = _board('boardA');
    _create( $here, 'Plain card' );

    my $r = _run_karr( $here, 'delete', '1', '--yes', '--json' );
    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'STDOUT decodes' ) or diag "stdout was: $r->{stdout}";
    ok( !exists $data->{cross_board_warnings},
        'no empty array to make a consumer test for length' );
};

subtest '--quiet silences it' => sub {
    my $here = _board('boardA');
    _create( $here, 'Fix the API', '--escalated-from', 'boardB#5' );

    my $r = _run_karr( $here, 'delete', '1', '--yes', '--quiet' );
    is( $r->{exit}, 0, 'delete succeeds' ) or diag $r->{stderr};
    unlike( $r->{stderr}, qr/Warning/, 'STDERR says nothing under --quiet' );
    unlike( $r->{stdout}, qr/Warning/, 'and it did not move to STDOUT either' );
    ok( !_task( $here, 1 ), 'the delete still happened' );
};

subtest 'it reaches the operator while the answer is still open' => sub {
    my $here = _board('boardA');
    _create( $here, 'Fix the API', '--escalated-from', 'boardB#5' );

    my $r = _run_karr( $here, \"n\n", 'delete', '1' );
    is( $r->{exit}, 0, 'answering no is an answer, not a failure' )
        or diag $r->{stderr};
    like( $r->{stderr}, qr/was escalated from boardB#5/,
        'the warning was given before the confirmation was answered' );
    like( $r->{stdout}, qr/Skipped task 1/, 'and the operator could act on it' );
    ok( _task( $here, 1 ), 'so the card is still there' );
};

subtest 'the kept card carries them under --json too' => sub {
    my $here = _board('boardA');
    _create( $here, 'Fix the API', '--escalated-from', 'boardB#5' );

    my $r = _run_karr( $here, \"n\n", 'delete', '1', '--json' );
    # The confirmation prompt is printed to STDOUT whatever --json says, so the
    # object is decoded from where it starts. That is a separate defect of the
    # prompt (the neighbour of #241, which fixed its flushing and not its
    # channel), not of the warning under test, and this test declines to pin it
    # either way.
    my ($json) = $r->{stdout} =~ /(\{.*\})/s;
    my $data = eval { decode_json( $json // '' ) };
    ok( $data, 'STDOUT carries the result object' )
        or diag "stdout was: $r->{stdout}";
    ok( !$data->{deleted},
        'deleted:false says the delete the warning named did not happen' );
    like( $data->{cross_board_warnings}[0], qr/was escalated from boardB#5/,
        'and the warning is beside it, which under --json is its only channel' );
};

subtest 'a batch warns per deleted id' => sub {
    my $here = _board('boardA');
    _create( $here, 'First',  '--escalated-from', 'boardB#5' );
    _create( $here, 'Second', '--escalated-from', 'boardB#6' );

    my $r = _run_karr( $here, 'delete', '1,2', '--yes' );
    is( $r->{exit}, 0, 'both ids are deleted' ) or diag $r->{stderr};
    like( $r->{stderr}, qr/task 1 \(First\) was escalated from boardB#5/,
        'the first id warns' );
    like( $r->{stderr}, qr/task 2 \(Second\) was escalated from boardB#6/,
        'and so does the second' );
};
}

done_testing;
