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
# t/99-board-identity.t
{
package P_99_board_identity;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestClosures qw( closures_kill_perl require_native_transport );
require_git_c();
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;
use Git::Native::Remote;

# Ticket #95: the wholesale-wipe guard (#82) only catches a remote that lost
# every board ref -- not one that was swapped for a DIFFERENT, non-empty
# board. A stale clone, a re-initialised origin, a typo in the remote URL:
# reconciliation treated the foreign board as the truth and converged the
# local board onto it, silently and totally. The zero-ref check cannot fire
# for that, because the ref count is not zero.
#
# The fix is a board identity: refs/karr/meta/board-id, stamped at init and
# compared on every pull, before any reconciliation.
#
#   both sides stamped, ids differ    refuse (unless the caller opted in)
#   remote stamped, local not         adopt the remote's id (clone shape)
#   local stamped, remote not         a pre-change remote: keep the local id,
#                                     the push path re-arms the remote
#   neither stamped                   a pre-change board: proceed, and stamp
#                                     it so the guard is armed from then on
#
# Both transports are exercised for the guard proper, the same property t/73
# pins (its t/85 scenes included) for the rest of pull (#41).

my $ID_A = 'a' x 32;
my $ID_B = 'b' x 32;

sub two_clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my @git;
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name', "agent-$name" );
        push @git, App::karr::Git->new( dir => "$work/$name" );
    }
    return ( $work, @git );
}

sub task {
    my ( $id, $title, $body ) = @_;
    return App::karr::Task->new(
        id => $id, title => $title, status => 'todo',
        priority => 'high', class => 'standard', body => $body // '',
    );
}

sub with_transport {
    my ( $transport, $code ) = @_;
    if ( $transport eq 'native' ) {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        return $code->();
    }
    no warnings 'redefine';
    local *Git::Native::Remote::fetch =
        sub { die "forced libgit2 fetch failure\n" };
    local *Git::Native::Remote::list_refs =
        sub { die "forced libgit2 ls failure\n" };
    return $code->();
}

# The ref content, normalized the way the comparison normalizes it. Read
# directly rather than through the new accessor, so this file fails as a
# regression test on unfixed code instead of dying on a missing method.
sub board_id_of {
    my ($git) = @_;
    my $raw = $git->read_ref('refs/karr/meta/board-id') // '';
    $raw =~ s/\s+//g;
    return length $raw ? $raw : undef;
}

sub origin_board_id {
    my ($work) = @_;
    my $raw = `git -C '$work/origin.git' cat-file blob refs/karr/meta/board-id:data 2>/dev/null`;
    chomp $raw;
    return length $raw ? $raw : undef;
}

# A board stamped the way a current karr init stamps it, published by A and
# synced once by B -- so B's mirror holds the remote as it was and B has
# adopted the board's identity.
sub stamped_board {
    my ($transport) = @_;
    my ( $work, $a, $b ) = two_clones();
    $a->write_ref( 'refs/karr/config',        "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id',  "3\n" );
    $a->write_ref( 'refs/karr/meta/board-id', "$ID_A\n" );
    $a->save_task_ref( task( $_, "Task $_" ) ) for 1 .. 2;
    $a->push or die 'A could not publish the board';
    with_transport( $transport, sub { $b->pull } ) or die 'B could not sync';
    return ( $work, $a, $b, [ sort $b->list_refs('refs/karr/') ] );
}

# The accident from #95: origin is readable, answers cleanly, and holds a
# whole board -- just not this one.
sub swap_in_foreign_board {
    my ($work) = @_;
    system("rm -rf '$work/origin.git'");
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/foreign' 2>/dev/null");
    system( 'git', '-C', "$work/foreign", 'config', 'user.email',
        'f@karr.test' );
    system( 'git', '-C', "$work/foreign", 'config', 'user.name', 'agent-f' );
    my $f = App::karr::Git->new( dir => "$work/foreign" );
    $f->write_ref( 'refs/karr/config',        "board:\n  name: foreign\n" );
    $f->write_ref( 'refs/karr/meta/board-id', "$ID_B\n" );
    $f->save_task_ref( task( 77, 'Foreign task' ) );
    $f->push or die 'the foreign board could not be published';
    return;
}

for my $transport (qw( native cli )) {
    subtest "$transport transport: a swapped remote is refused, and the opted-in pull adopts it" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b, $before ) = stamped_board($transport);
        is board_id_of($b), $ID_A, 'setup: B carries the board identity';

        swap_in_foreign_board($work);

        my $rv  = eval { with_transport( $transport, sub { $b->pull } ) };
        my $err = $@;
        ok !$rv, 'the pull does not quietly report success';
        like $err, qr/refusing to sync/,
            'it refuses, instead of converging onto the foreign board';
        like $err, qr/different board/, 'and says what the remote turned into';
        like $err, qr/karr sync --push/,
            'and names the republish way through';
        like $err, qr/accept-foreign-board/,
            'and the deliberate adoption way through';
        is_deeply [ sort $b->list_refs('refs/karr/') ], $before,
            'every board ref is still there';
        is board_id_of($b), $ID_A, 'and the identity was not rewritten';

        # The refusal has to be repeatable: the mirror is rolled back, so the
        # next pull sees the same foreign board and refuses again.
        my $again = eval { with_transport( $transport, sub { $b->pull } ) };
        ok !$again, 'the second pull refuses too, rather than passing silently';
        is_deeply [ sort $b->list_refs('refs/karr/') ], $before,
            'and the board is still intact after it';

        # The caller that opts in, on the same swapped remote.
        my $rv2 = eval {
            with_transport( $transport,
                sub { $b->pull( 'origin', accept_foreign => 1 ) } );
        };
        ok $rv2, 'the caller that opted in gets the reconciliation'
            or diag $@;
        is board_id_of($b), $ID_B, "the remote's identity is adopted with its board";
        ok $b->ref_exists('refs/karr/tasks/77/data'),
            'the foreign content is here';
        ok !$b->ref_exists('refs/karr/tasks/1/data'),
            'and the old board content is gone';

        my $next = eval { with_transport( $transport, sub { $b->pull } ) };
        ok $next, 'the standoff is over: the next plain pull is fine again';
    };

    subtest "$transport transport: a fresh remote is not a foreign board" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a ) = two_clones();
        $a->write_ref( 'refs/karr/config',        "board:\n  name: fresh\n" );
        $a->write_ref( 'refs/karr/meta/board-id', "$ID_A\n" );
        $a->save_task_ref( task( 1, 'Local only' ) );

        my $rv = eval { with_transport( $transport, sub { $a->pull } ) };
        ok $rv, 'a pull against an empty remote proceeds' or diag $@;
        is_deeply [ sort $a->list_refs('refs/karr/') ],
            [ sort qw(
                refs/karr/config
                refs/karr/meta/board-id
                refs/karr/tasks/1/data
            ) ],
            'the never-pushed board is untouched';

        ok $a->push, 'and the push publishes it';
        is origin_board_id($work), $ID_A,
            'including the identity, arming the remote';
    };

    subtest "$transport transport: a pre-change board proceeds and gets stamped" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b ) = two_clones();
        # The shape every board had before identities existed: no board-id
        # ref on either side.
        $a->write_ref( 'refs/karr/config',       "board:\n  name: old\n" );
        $a->write_ref( 'refs/karr/meta/next-id', "3\n" );
        $a->save_task_ref( task( $_, "Task $_" ) ) for 1 .. 2;
        $a->push or die 'A could not publish the pre-change board';

        my $rv = eval { with_transport( $transport, sub { $b->pull } ) };
        ok $rv, 'the pull proceeds -- no identities anywhere to conflict'
            or diag $@;
        my $stamped = board_id_of($b);
        ok defined $stamped, 'B stamped the board on the way through';
        like $stamped, qr/\A[0-9a-f]{32}\z/, 'and the stamp looks like an id';
        ok $b->ref_exists('refs/karr/tasks/2/data'),
            'and the board content is untouched';

        ok $b->push, 'B pushes';
        is origin_board_id($work), $stamped,
            'the normal push path carried the stamp to the remote';

        my $back = eval { with_transport( $transport, sub { $a->pull } ) };
        ok $back, 'A pulls the now-stamped board without a refusal';
        is board_id_of($a), $stamped,
            'and adopts the identity rather than stamping its own';
    };

    subtest "$transport transport: a remote that lost its stamp is re-armed, not refused" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b ) = stamped_board($transport);

        # A pre-change karr's forced, pruning push drops the stamp off the
        # remote while the rest of the board stays. That remote is still this
        # board -- so the pull must neither refuse nor let reconciliation read
        # the missing ref as "the remote deleted the identity".
        system( 'git', '-C', "$work/origin.git", 'update-ref', '-d',
            'refs/karr/meta/board-id' );

        my $rv = eval { with_transport( $transport, sub { $b->pull } ) };
        ok $rv, 'the pull proceeds' or diag $@;
        is board_id_of($b), $ID_A, "B's identity survived the pull";

        ok $b->push, 'B pushes';
        is origin_board_id($work), $ID_A,
            'and the remote carries the same stamp again';
    };

    subtest "$transport transport: nothing anywhere stamps nothing" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b ) = two_clones();
        my $rv = eval { with_transport( $transport, sub { $b->pull } ) };
        ok $rv, 'an empty pull from an empty remote succeeds' or diag $@;
        is_deeply [ $b->list_refs('refs/karr/') ], [],
            'and no stray identity ref is left on a board that does not exist';
    };
}
}

##############################################################################
# t/104-board-identity-lifecycle.t
{
package P_104_board_identity_lifecycle;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Git;
use App::karr::BoardStore;

# Ticket #95, the lifecycle half: where the board identity comes from and how
# it survives the board's own destructive round trips.
#
#   * karr init stamps a new board -- and completing a half-board never
#     re-keys one, or every other clone would read it as foreign
#   * karr import, the other board-birth path (#30), stamps too
#   * karr restore of a snapshot onto the same board must not look like a
#     foreign board: a snapshot that carries the id restores it, and one from
#     before identities existed keeps the board's standing id rather than
#     stripping it
#   * end to end through the CLI: a swapped remote stops a writing command,
#     and karr sync --accept-foreign-board / karr sync --push are the two
#     deliberate ways through

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

sub _repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

# In-process runner (t/lib/TestKarr.pm): this file's own _run_karr never
# chdirs into $dir -- it always ran karr from the test process's own cwd and
# pointed it at the target with --dir, so '.' (a no-op chdir) plus the same
# --dir argument keeps that exact shape. KARR_TEST_SUBPROC=1 restores the old
# open3 path.
sub _run_karr {
    my ( $dir, @argv ) = @_;
    return run_karr( '.', '--dir', $dir, @argv );
}

sub board_id_of {
    my ($git) = @_;
    my $raw = $git->read_ref('refs/karr/meta/board-id') // '';
    $raw =~ s/\s+//g;
    return length $raw ? $raw : undef;
}

subtest 'init stamps a new board, and completing a half-board keeps the stamp' => sub {
    my $repo = _repo();
    is( _run_karr( $repo, 'init', '--name', 'Stamped' )->{exit}, 0, 'init succeeds' );

    my $git = App::karr::Git->new( dir => $repo );
    my $id  = board_id_of($git);
    ok defined $id, 'the board carries an identity';
    like $id, qr/\A[0-9a-f]{32}\z/, 'and it looks like an id';

    # init refuses a board that exists, so the re-init path that must not
    # re-key a board is the half-board completion (#62): tasks and a counter
    # -- and now an identity -- but no config.
    _git_ok( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/config' );
    is( _run_karr( $repo, 'init', '--name', 'Completed' )->{exit}, 0,
        'init completes the half-board' );
    is board_id_of($git), $id, 'the identity survived the re-init';
};

subtest 'import, the other board-birth path, stamps too' => sub {
    my $repo  = _repo();
    my $tasks = "$repo/tasks";
    mkdir $tasks or die "mkdir $tasks: $!";
    open my $fh, '>', "$tasks/1-imported.md" or die $!;
    binmode $fh;    # a task file is LF everywhere; text mode writes CRLF on MSWin32 (k328)
    print {$fh} <<'MD';
---
id: 1
title: Imported task
status: backlog
priority: medium
class: standard
created: 2026-01-01T00:00:00Z
updated: 2026-01-01T00:00:00Z
---

Imported body.
MD
    close $fh;

    is( _run_karr( $repo, 'import', $repo, '--yes' )->{exit}, 0, 'import succeeds' );
    like board_id_of( App::karr::Git->new( dir => $repo ) ),
        qr/\A[0-9a-f]{32}\z/, 'an imported board is born with an identity';
};

# ---------------------------------------------------------------------
# End to end through the CLI: the swapped remote from #95, the refusal a
# writing command runs into, and the two documented ways through.
# ---------------------------------------------------------------------
sub _clone_pair {
    my $work = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        _git_ok( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        _git_ok( 'git', '-C', "$work/$name", 'config', 'user.name', "agent-$name" );
    }
    return $work;
}

sub _swap_in_foreign_board {
    my ($work) = @_;
    system("rm -rf '$work/origin.git'");
    _git_ok( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/foreign' 2>/dev/null");
    _git_ok( 'git', '-C', "$work/foreign", 'config', 'user.email',
        'f@karr.test' );
    _git_ok( 'git', '-C', "$work/foreign", 'config', 'user.name', 'agent-f' );
    is( _run_karr( "$work/foreign", 'init', '--name', 'Foreign' )->{exit}, 0,
        'setup: a different board is initialised at the same URL' );
    is( _run_karr( "$work/foreign", 'create', 'Foreign task' )->{exit}, 0,
        'setup: and has its own work' );
    return;
}

subtest 'end to end: a swapped remote is refused, and both ways through work' => sub {
    my $work = _clone_pair();

    is( _run_karr( "$work/a", 'init', '--name', 'Original' )->{exit}, 0,
        'A creates the board' );
    is( _run_karr( "$work/a", 'create', 'Original task' )->{exit}, 0,
        'A creates a task' );
    is( _run_karr( "$work/b", 'sync', '--pull' )->{exit}, 0, 'B syncs it in' );
    like( _run_karr( "$work/b", 'list', '--compact' )->{stdout},
        qr/Original task/, 'B has the board' );

    my $id_before = board_id_of( App::karr::Git->new( dir => "$work/b" ) );
    ok defined $id_before, 'B carries the board identity';

    _swap_in_foreign_board($work);

    my $blocked = _run_karr( "$work/b", 'create', 'Another task' );
    isnt( $blocked->{exit}, 0,
        'a writing command on B fails instead of converging onto the foreign board' );
    like( $blocked->{stderr}, qr/refusing to sync/, 'and says it refused' );
    like( $blocked->{stderr}, qr/different board/, 'and what the remote became' );
    like( $blocked->{stderr}, qr/accept-foreign-board/,
        'and how to adopt the foreign board if that is really wanted' );
    like( _run_karr( "$work/b", 'list', '--compact' )->{stdout},
        qr/Original task/, 'B still has its own board while the question is open' );

    # Way through number one: the remote is the truth now, adopt it.
    my $adopted = _run_karr( "$work/b", 'sync', '--accept-foreign-board' );
    is( $adopted->{exit}, 0, 'karr sync --accept-foreign-board succeeds' )
        or diag $adopted->{stderr};
    like( _run_karr( "$work/b", 'list', '--compact' )->{stdout},
        qr/Foreign task/, 'B now carries the foreign board' );
    unlike( _run_karr( "$work/b", 'list', '--compact' )->{stdout},
        qr/Original task/, 'and the old board is gone' );
    is( _run_karr( "$work/b", 'create', 'After the takeover' )->{exit}, 0,
        'and writing commands work again' );

    # Way through number two, on the same swap: A still holds the original
    # board and republishes it over the wrong remote.
    my $refused = _run_karr( "$work/a", 'create', 'Second task' );
    isnt( $refused->{exit}, 0, 'the swap stops the next writing command on A' );
    like( $refused->{stderr}, qr/refusing to sync/, 'with the refusal' );
    # Since k322 a plain push only sends what changed against what this clone
    # last saw on the remote, and never overwrites another board's refs.
    # Republishing is the explicit --force, and the refusal names it.
    like( $refused->{stderr}, qr/karr sync --push --force/,
        'naming the command that republishes' );

    is( _run_karr( "$work/a", 'sync', '--push', '--force' )->{exit}, 0,
        'sync --push --force republishes this board over the foreign one' );
    is( _run_karr( "$work/a", 'create', 'Third task' )->{exit}, 0,
        'and ordinary commands resume once the remote agrees again' );
    like( _run_karr( "$work/a", 'list', '--compact' )->{stdout},
        qr/Original task/, 'the board itself was never touched' );
};

subtest 'restore keeps the standing identity when the snapshot predates it' => sub {
    my $repo = _repo();
    my $git  = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );

    $store->save_config( App::karr::Config->default_config );
    $store->ensure_board_id;
    my $standing = $store->board_id;
    ok defined $standing, 'setup: the board has an identity';

    # A backup taken before identities existed carries no board-id. Installing
    # it verbatim would strip the identity, and the push that follows would
    # prune it off the remote too -- the board would disarm itself.
    my $snapshot = $store->snapshot;
    delete $snapshot->{refs}{'refs/karr/meta/board-id'};

    ok $store->restore_snapshot($snapshot), 'the restore runs';
    is $store->board_id, $standing,
        'and the identity the board already had is still its identity';
};

subtest 'restore installs the identity a snapshot carries' => sub {
    my $repo = _repo();
    my $git  = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );

    $store->save_config( App::karr::Config->default_config );
    $store->ensure_board_id;
    my $snapshot = $store->snapshot;
    my $own = $store->board_id;

    # Same board: the id travels with the snapshot and comes back unchanged.
    ok $store->restore_snapshot($snapshot), 'same-board restore runs';
    is $store->board_id, $own, 'identity unchanged by its own snapshot';

    # A foreign snapshot is a deliberate takeover: its id is installed as is.
    $snapshot->{refs}{'refs/karr/meta/board-id'} = 'f' x 32 . "\n";
    ok $store->restore_snapshot($snapshot), 'foreign restore runs';
    is $store->board_id, 'f' x 32, 'a foreign snapshot re-keys the board on purpose';
};
}

done_testing;
