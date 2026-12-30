#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
# First, so that its exit override is in place before any App::karr module
# compiles.
use TestKarr ();
require_git_c();

# What does and does not reach the remote: --local-only, restore and backup.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 291-local-only-sync.t
# =========================================================================
{
    package K402::T291;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Ticket k291: --local-only makes a mutating command write to the board's local
# refs/karr/* and skip both the fetch (sync_before) and the push (sync_after),
# so it cannot block in the caller's timeout on an unreachable or silent
# CONFIGURED remote. The flag is declared once in App::karr::Role::SyncLifecycle
# and honoured in sync_before/sync_after, so every writing command that composes
# the role carries it; move/edit/handoff/create are the ones this covers here.
#
# A board with no remote already syncs as a clean no-op (App::karr::Git::pull and
# ::push both return early on has_remote), so the exposure this addresses is the
# reachable-but-slow or unreachable configured remote -- reproduced below with a
# remote path that cannot be reached.

sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

sub _board_repo {
    my ($name) = @_;
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', $name )->{exit},
        0, "setup: karr init exits 0 ($name)" );
    return $repo;
}

sub _bare_remote {
    my $remote = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', $remote ) == 0
        or die "git init --bare failed";
    return $remote;
}

# OID a (local-path) remote advertises for one ref, '' when it has none.
sub _remote_oid {
    my ( $remote, $ref ) = @_;
    my $out = qx{git ls-remote "$remote" "$ref" 2>/dev/null};
    return $out =~ /^(\S+)/ ? $1 : '';
}

# The id `karr create` just handed out.
sub _created_id {
    my ($r) = @_;
    return $r->{stdout} =~ /Created task (\d+)/ ? $1 : undef;
}

subtest 'unreachable remote: default touches it, --local-only skips it' => sub {
    my $repo = _board_repo('Offline Board');

    # A configured remote that cannot possibly be reached -- a local path with
    # no repository behind it, so the fetch/push fails deterministically and
    # fast rather than actually hanging a network read.
    system( 'git', '-C', $repo, 'remote', 'add',
        'origin', '/nonexistent/karr-k291-bogus.git' );

    # create --local-only writes locally without a round trip, so it succeeds
    # even though the remote is unreachable.
    my $c = _run_karr( $repo, 'create', 'Task one', '--local-only' );
    is( $c->{exit}, 0, 'create --local-only succeeds against an unreachable remote' );
    my $id = _created_id($c);
    ok( defined $id, "create --local-only produced a task id ($id)" );

    # Control: the default path DOES reach the remote -- a plain move against the
    # unreachable remote fails in sync_before, which is exactly the round trip
    # --local-only removes. Without this, the test below could pass even if the
    # flag did nothing.
    my $default = _run_karr( $repo, 'move', $id, 'in-progress', '--claim', 'tester' );
    isnt( $default->{exit}, 0,
        'default move DOES try the remote and fails on the unreachable one' );
    like( $default->{stderr}, qr/fail/i, 'the transport failure is surfaced' );

    # The task must not have moved: the failed sync_before ran before any write.
    like( _run_karr( $repo, 'show', $id )->{stdout}, qr/Status:\s+backlog/,
        'the failed default move left the card at its original status' );

    # Core regression: --local-only move succeeds offline AND the write lands.
    my $mv = _run_karr( $repo, 'move', $id, 'in-progress',
        '--claim', 'tester', '--local-only' );
    is( $mv->{exit}, 0, 'move --local-only succeeds against an unreachable remote' );
    like( _run_karr( $repo, 'show', $id )->{stdout}, qr/Status:\s+in-progress/,
        'move --local-only actually wrote the new status to the local refs' );

    # edit and handoff carry the same role-level flag. edit needs the owning
    # claim to touch a claimed card (a board rule, not a sync one).
    my $ed = _run_karr( $repo, 'edit', $id, '-a', 'a local note',
        '--claim', 'tester', '--local-only' );
    is( $ed->{exit}, 0, 'edit --local-only succeeds against an unreachable remote' );

    my $ho = _run_karr( $repo, 'handoff', $id, '--claim', 'tester', '--local-only' );
    is( $ho->{exit}, 0, 'handoff --local-only succeeds against an unreachable remote' );
    like( _run_karr( $repo, 'show', $id )->{stdout}, qr/Status:\s+review/,
        'handoff --local-only wrote the review status locally' );
};

subtest 'reachable remote: default pushes, --local-only does not, sync publishes' => sub {
    my $repo   = _board_repo('Reachable Board');
    my $remote = _bare_remote();
    system( 'git', '-C', $repo, 'remote', 'add', 'origin', $remote );

    # Two cards, both published to the remote by the default (pushing) create.
    my $a = _created_id( _run_karr( $repo, 'create', 'Card A' ) );
    my $b = _created_id( _run_karr( $repo, 'create', 'Card B' ) );
    ok( defined $a && defined $b, "created two published cards ($a, $b)" );

    my $ref_a = "refs/karr/tasks/$a/data";
    my $ref_b = "refs/karr/tasks/$b/data";
    my $a_before = _remote_oid( $remote, $ref_a );
    my $b_before = _remote_oid( $remote, $ref_b );
    ok( length $a_before && length $b_before,
        'both cards were pushed to the remote by the default create' );

    # Default move updates the remote immediately -- default behaviour preserved.
    is( _run_karr( $repo, 'move', $a, 'in-progress', '--claim', 'tester' )->{exit},
        0, 'default move succeeds' );
    isnt( _remote_oid( $remote, $ref_a ), $a_before,
        'default move published the change to the remote right away' );

    # --local-only move writes locally but leaves the remote untouched. The
    # in-process runner flushes armed SyncGuards after every dispatch, so an
    # unchanged remote here also proves no push fired at teardown.
    is( _run_karr( $repo, 'move', $b, 'in-progress', '--claim', 'tester', '--local-only' )->{exit},
        0, 'move --local-only succeeds' );
    like( _run_karr( $repo, 'show', $b )->{stdout}, qr/Status:\s+in-progress/,
        'move --local-only wrote the new status to the local board' );
    is( _remote_oid( $remote, $ref_b ), $b_before,
        'move --local-only did NOT push -- the remote ref is unchanged' );

    # The deferred change is real local board state: a later plain sync ships it.
    is( _run_karr( $repo, 'sync' )->{exit}, 0, 'karr sync succeeds' );
    isnt( _remote_oid( $remote, $ref_b ), $b_before,
        'a later karr sync publishes the --local-only change' );
};

subtest 'no remote: --local-only is a harmless no-op that still succeeds' => sub {
    my $repo = _board_repo('No Remote Board');

    my $id = _created_id( _run_karr( $repo, 'create', 'Solo card' ) );
    ok( defined $id, "created a card with no remote configured ($id)" );

    # With no remote, both paths already avoid the network; --local-only simply
    # changes nothing here and must still succeed.
    is( _run_karr( $repo, 'move', $id, 'in-progress', '--claim', 'tester', '--local-only' )->{exit},
        0, 'move --local-only succeeds on a board with no remote' );
    like( _run_karr( $repo, 'show', $id )->{stdout}, qr/Status:\s+in-progress/,
        'the local write landed' );
};
}

# =========================================================================
# 54-destructive-sync.t
# =========================================================================
{
    package K402::T54;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use YAML::XS qw( Load );

use App::karr::Git;

# Ticket #23: Backup/Restore/Destroy now run through Role::SyncLifecycle
# (sync_before / sync_after) instead of hand-rolled $git->pull / $git->push.
# These tests pin the *behaviour* the switch must preserve -- which refs end up
# where -- not the sync progress text (that wording is changing under #27).
#
#  * Restore rewrites refs/karr/* and its sync_after must mirror the rewrite to
#    the remote, pruning refs that are absent from the snapshot.
#  * Backup is read-only: it takes the retrying pull, but its guard is marked
#    done so the read path never pushes local-only state to the remote.

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is($rc, 0, "@cmd");
}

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

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
    return $repo;
}

sub _init_remote_pair {
    my $remote = tempdir( CLEANUP => 1 );
    my $local  = _init_repo();

    _git_ok( 'git', 'init', '--bare', '-q', $remote );
    _git_ok( 'git', '-C', $local, 'remote', 'add', 'origin', $remote );

    return ($local, $remote);
}

subtest 'restore mirrors the rewrite to the remote and prunes stale refs' => sub {
    my ( $repo, $remote ) = _init_remote_pair();
    is( _run_karr( $repo, undef, 'init', '--name', 'Restore Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $repo, undef, 'create', 'First task' )->{exit}, 0, 'first task created' );
    is( _run_karr( $repo, undef, 'sync' )->{exit}, 0, 'first task synced to remote' );

    my $backup = _run_karr( $repo, undef, 'backup' );
    is( $backup->{exit}, 0, 'backup succeeds' );

    # Second task lands on the remote too, but is NOT in the snapshot.
    is( _run_karr( $repo, undef, 'create', 'Second task' )->{exit}, 0, 'second task created' );
    is( _run_karr( $repo, undef, 'sync' )->{exit}, 0, 'second task synced to remote' );

    my $remote_git = App::karr::Git->new( dir => $remote );
    is_deeply( [ $remote_git->list_task_refs ], [ 1, 2 ], 'remote holds both tasks before restore' );

    my $restore = _run_karr( $repo, $backup->{stdout}, 'restore', '--yes' );
    is( $restore->{exit}, 0, 'restore with --yes succeeds' );

    my $local_git = App::karr::Git->new( dir => $repo );
    is_deeply( [ $local_git->list_task_refs ], [1], 'local refs match the snapshot' );

    # sync_after must have pushed the rewrite with prune, so the remote loses
    # task 2 (present on the remote, absent from the snapshot).
    is_deeply( [ $remote_git->list_task_refs ], [1], 'remote rewrite mirrored: stale task pruned' );
};

subtest 'backup is read-only and never pushes local-only state' => sub {
    my ( $repo, $remote ) = _init_remote_pair();
    is( _run_karr( $repo, undef, 'init', '--name', 'Backup Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $repo, undef, 'create', 'First task' )->{exit}, 0, 'task created' );
    is( _run_karr( $repo, undef, 'sync' )->{exit}, 0, 'task synced to remote' );

    # A local-only ref the remote has never seen. If backup ever pushed, this
    # would be mirrored to the remote.
    my $local_git = App::karr::Git->new( dir => $repo );
    $local_git->write_ref( 'refs/karr/log/backup-probe', qq({"probe":1}) );

    my $backup = _run_karr( $repo, undef, 'backup' );
    is( $backup->{exit}, 0, 'backup exits successfully against a repo with a remote' );

    my $snapshot = Load( $backup->{stdout} );
    is( $snapshot->{version}, 1, 'snapshot still produced' );

    my $remote_git = App::karr::Git->new( dir => $remote );
    ok( !$remote_git->ref_exists('refs/karr/log/backup-probe'),
        'read-only backup did not push the local-only ref to the remote' );
    is_deeply( [ $remote_git->list_task_refs ], [1], 'remote task refs left untouched by backup' );
};
}

done_testing;
