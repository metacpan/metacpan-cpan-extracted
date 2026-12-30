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
# t/86-restore-atomicity.t
{
package P_86_restore_atomicity;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Encoding qw( yaml_dump yaml_load );

# Ticket #47: `karr restore` deleted refs/karr/* first and wrote the snapshot
# back afterwards, so a snapshot karr could not write destroyed the board on the
# way through -- locally, and then on the remote too, because the push insurance
# faithfully mirrored the half-executed destruction. The disaster-recovery tool
# was the thing that caused the disaster.
#
# Every subtest here therefore asserts the state of the board *after a failed
# restore*, on both sides, and reads a task back rather than only counting refs.

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _refs {
    my (@cmd) = @_;
    my @refs = split /\n/, TestShell::capture(@cmd);
    return sort @refs;
}

sub _local_karr_refs {
    my ($work) = @_;
    return _refs( 'git', '-C', $work, 'for-each-ref', '--format=%(refname)', 'refs/karr/' );
}

sub _origin_karr_refs {
    my ($origin) = @_;
    return _refs( 'git', "--git-dir=$origin", 'for-each-ref', '--format=%(refname)', 'refs/karr/' );
}

# A working clone with a bare origin, a board, and three tasks -- pushed, so the
# remote side of the destruction is observable.
sub _build_board_with_origin {
    my $root   = tempdir( CLEANUP => 1 );
    my $origin = "$root/origin.git";
    my $work   = "$root/work";

    _git_ok( 'git', 'init', '-q', '--bare', $origin );
    _git_ok( 'git', 'init', '-q', $work );
    _git_ok( 'git', '-C', $work, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $work, 'config', 'user.name',  'Test User' );
    _git_ok( 'git', '-C', $work, 'remote', 'add', 'origin', $origin );

    is( _run_karr( $work, 'init', '--name', 'Restore Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $work, 'create', "task $_" )->{exit}, 0, "task $_ created" ) for 1 .. 3;

    return ( $root, $work, $origin );
}

# k402: built once, copied for each subtest; MSWin32 has no cp.
my $TEMPLATE;

sub _board_with_origin {
    return _build_board_with_origin() if $^O eq 'MSWin32';
    $TEMPLATE //= ( _build_board_with_origin() )[0];
    my $root = tempdir( CLEANUP => 1 );
    _git_ok( 'cp', '-Rp', "$TEMPLATE/.", $root );
    _git_ok( 'git', '-C', "$root/work", 'remote', 'set-url', 'origin', "$root/origin.git" );
    return ( $root, "$root/work", "$root/origin.git" );
}

sub _snapshot_of {
    my ( $work, $root ) = @_;
    my $file = "$root/good.yml";
    is( _run_karr( $work, 'backup', '--output', $file )->{exit}, 0, 'backup written' );
    return ( $file, yaml_load( path($file)->slurp_utf8 ) );
}

subtest 'a ref name karr cannot write leaves the board untouched, here and on the remote' => sub {
    my ( $root, $work, $origin ) = _board_with_origin();
    my ( $file, $snapshot ) = _snapshot_of( $work, $root );

    my @before_local  = _local_karr_refs($work);
    my @before_origin = _origin_karr_refs($origin);
    ok( scalar(@before_local),  'board has refs before the restore' );
    is_deeply( \@before_origin, \@before_local, 'and the remote is in step with it' );

    # Sorts before refs/karr/config, so pre-fix it was the very first write
    # attempted after the namespace had already been deleted.
    $snapshot->{refs}{'refs/karr/bad name'} = "x\n";
    my $bad = "$root/bad.yml";
    path($bad)->spew_utf8( yaml_dump($snapshot) );

    my $rv = _run_karr( $work, 'restore', '--yes', '--input', $bad );
    isnt( $rv->{exit}, 0, 'restore refuses the snapshot' );
    like( $rv->{stderr}, qr{\Qrefs/karr/bad name\E}, 'and names the ref it cannot write' );

    is_deeply( [ _local_karr_refs($work) ], \@before_local,
        'the local board is exactly as it was' );
    is_deeply( [ _origin_karr_refs($origin) ], \@before_origin,
        'and so is the remote -- no half-executed destruction was pushed' );

    my $list = _run_karr( $work, 'list' );
    is( $list->{exit}, 0, 'the board still reads' );
    like( $list->{stdout}, qr/task 1/, 'task 1 survived' );
    like( $list->{stdout}, qr/task 3/, 'task 3 survived' );
};

subtest 'a snapshot cannot reach outside refs/karr/' => sub {
    my ( $root, $work, $origin ) = _board_with_origin();
    my ( $file, $snapshot ) = _snapshot_of( $work, $root );

    my $head = `git -C $work rev-parse HEAD 2>/dev/null`;

    $snapshot->{refs}{'refs/heads/smuggled'} = "payload\n";
    my $bad = "$root/outside.yml";
    path($bad)->spew_utf8( yaml_dump($snapshot) );

    my @before = _local_karr_refs($work);
    my $rv = _run_karr( $work, 'restore', '--yes', '--input', $bad );
    isnt( $rv->{exit}, 0, 'restore refuses a ref outside the board namespace' );
    like( $rv->{stderr}, qr/outside the board namespace/, 'and says why' );

    is_deeply( [ _local_karr_refs($work) ], \@before, 'the board is untouched' );
    is_deeply(
        [ _refs( 'git', '-C', $work, 'for-each-ref', '--format=%(refname)', 'refs/heads/smuggled' ) ],
        [], 'and no branch was created from the snapshot' );
};

subtest 'a snapshot karr can write still replaces the board exactly' => sub {
    my ( $root, $work, $origin ) = _board_with_origin();
    my ( $file, $snapshot ) = _snapshot_of( $work, $root );

    # A fourth task exists only in the live board, so the restore has to remove
    # it: restore is destructive on purpose and must stay that way.
    is( _run_karr( $work, 'create', 'task 4' )->{exit}, 0, 'a fourth task is added after the backup' );
    like( _run_karr( $work, 'list' )->{stdout}, qr/task 4/, 'and shows up on the board' );

    my $rv = _run_karr( $work, 'restore', '--yes', '--input', $file );
    is( $rv->{exit}, 0, 'restore succeeds' ) or diag $rv->{stderr};

    is_deeply( [ _local_karr_refs($work) ], [ sort keys %{ $snapshot->{refs} } ],
        'the board holds exactly the refs the snapshot carried' );

    my $list = _run_karr( $work, 'list' );
    like( $list->{stdout}, qr/task 1/, 'the snapshot tasks are back' );
    unlike( $list->{stdout}, qr/task 4/, 'and the task the snapshot did not have is gone' );

    is_deeply( [ _origin_karr_refs($origin) ], [ sort keys %{ $snapshot->{refs} } ],
        'the remote followed the successful restore' );
};
}

##############################################################################
# t/155-restore-atomic.t
{
package P_155_restore_atomic;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Try::Tiny;

use App::karr::Encoding qw( yaml_dump yaml_load );
use App::karr::Git;

# Ticket #155: `karr restore` (replace_board_refs) validates every ref and
# builds every commit in phase one, then writes the refs in place in phase
# two. Before the fix, a ref write that failed in phase two (a lock
# contention exhaustion that survived retry_contended, a real libgit2 error,
# anything that produced a die out of _write_ref_oid) left the board with
# the first N-1 snapshot refs and the last one still pointing at its
# pre-restore content -- the catastrophic half-apply the test below
# reproduces. The fix snapshots the original refs/karr/* state before phase
# two and restores it on any failure, so the board ends up exactly as it
# was before the failed restore rather than as a mixture.

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _refs {
    my (@cmd) = @_;
    my @refs = split /\n/, TestShell::capture(@cmd);
    return sort @refs;
}

sub _local_karr_refs {
    my ($work) = @_;
    return _refs( 'git', '-C', $work, 'for-each-ref', '--format=%(refname)', 'refs/karr/' );
}

sub _build_board {
    my $root = tempdir( CLEANUP => 1 );
    my $work = "$root/work";

    _git_ok( 'git', 'init', '-q', $work );
    _git_ok( 'git', '-C', $work, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $work, 'config', 'user.name',  'Test User' );

    is( _run_karr( $work, 'init', '--name', 'Atomic Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $work, 'create', "task $_" )->{exit}, 0, "task $_ created" ) for 1 .. 3;

    return ( $root, $work );
}

# k402: built once, copied for each subtest; MSWin32 has no cp.
my $TEMPLATE;

sub _board {
    return _build_board() if $^O eq 'MSWin32';
    $TEMPLATE //= ( _build_board() )[0];
    my $root = tempdir( CLEANUP => 1 );
    _git_ok( 'cp', '-Rp', "$TEMPLATE/.", $root );
    return ( $root, "$root/work" );
}

sub _snapshot_of {
    my ( $work, $root ) = @_;
    my $file = "$root/good.yml";
    is( _run_karr( $work, 'backup', '--output', $file )->{exit}, 0, 'backup written' );
    return ( $file, yaml_load( path($file)->slurp_utf8 ) );
}

subtest 'a write failure in phase two leaves the board untouched' => sub {
    my ( $root, $work ) = _board();
    my ( $file, $snapshot ) = _snapshot_of( $work, $root );

    # Mutate the snapshot so its contents differ from the live board on
    # EVERY ref. Without this change a "the refs read back the same"
    # assertion would still pass on the pre-fix code, because the snapshot
    # and the live board would be identical and the half-applied state
    # would be indistinguishable from the original state. The phase-two
    # write order is sorted, so the very first ref to land is
    # refs/karr/config -- the snapshot's config has a different `name`,
    # so the half-applied state would leave the live board with the
    # snapshot's config and the live board's tasks, which is the bug.
    $snapshot->{refs}{'refs/karr/config'} =~ s/name: \K.*/From Snapshot/m;
    for my $id ( 1 .. 3 ) {
        my $key = "refs/karr/tasks/$id/data";
        my $fm  = $snapshot->{refs}{$key};
        $fm =~ s/^title: .*$/title: "snapshot-of-task-$id"/m;
        $snapshot->{refs}{$key} = $fm;
    }
    my $mutated = "$root/mutated.yml";
    path($mutated)->spew_utf8( yaml_dump($snapshot) );

    my @before = _local_karr_refs($work);
    ok( scalar @before, 'the board has refs before the restore' );

    # Snapshot the content of every board ref so the test can compare
    # contents, not just ref names. The ref-set is the same before and
    # after a half-applied phase two; the bug is in what each ref points
    # at, which is exactly what a "compare the names" assertion misses.
    my $git = App::karr::Git->new( dir => $work );
    my %before_content = map { $_ => $git->read_ref($_) } sort keys %{ $snapshot->{refs} };

    # Phase two writes the refs in sorted order. Inject a failure on the
    # second write so ref 1 lands at the snapshot value, ref 2 fails, and
    # everything past it stays at the pre-restore value. The pre-fix
    # `replace_board_refs` returned 1 because the die happened after some
    # writes had already landed, so the half-applied state was the success
    # path, not the error path.
    my $fail_at = 2;
    my $calls   = 0;
    no warnings 'redefine';
    local *App::karr::Git::_write_ref_oid = sub {
        my ( $self, $ref, $oid ) = @_;
        $calls++;
        die "karr: could not write $ref: injected failure for ticket #155\n"
            if $calls == $fail_at;
        return $self->retry_contended( "ref $ref", sub {
            my $repo = $self->_repo;
            $repo->reference_create( $ref, $oid, force => 1 );
            $App::karr::Git::WRITES++;
            1;
        } );
    };

    my $err = try {
        $git->replace_board_refs( $snapshot->{refs} );
        undef;
    } catch {
        my $msg = "$_";
        chomp $msg;
        return $msg;
    };
    isnt( $err, undef, 'replace_board_refs dies on phase-two failure' );
    like( $err, qr/injected failure for ticket #155/,
        '...and the die is the one we injected, not a half-applied-success' );

    is_deeply( [ _local_karr_refs($work) ], \@before,
        'the board has the same refs as before the failed restore' );

    # The actual proof the bug is fixed: every ref reads back at its
    # original content. A pre-fix code path would have ref 1 carrying the
    # snapshot value and the rest still at the live value, which is the
    # half-applied state the ticket is named after.
    my %after_content = map { $_ => $git->read_ref($_) } sort keys %{ $snapshot->{refs} };
    my $contents_ok = is_deeply( \%after_content, \%before_content,
        'every ref reads back at its pre-restore content -- no half-applied snapshot' );
    if ( !$contents_ok ) {
        diag join "\n", map {
            "  $_: before=["
                . substr( ( $before_content{$_} // '' ), 0, 40 )
                . "] after=["
                . substr( ( $after_content{$_} // '' ), 0, 40 ) . "]"
        } sort keys %before_content;
    }

    # The user-facing surface for the same bug: karr list reads through the
    # same path. Pre-fix the half-applied state would surface a snapshot
    # title for the ref that landed, which is the data corruption that
    # makes a disaster recovery tool worse than the disaster.
    my $list = _run_karr( $work, 'list' );
    is( $list->{exit}, 0, 'the board still reads' );
    unlike( $list->{stdout}, qr/snapshot-of-task-/,
        'no task on the board carries the snapshot title'
    ) or diag "list output:\n$list->{stdout}";
    unlike( $list->{stdout}, qr/From Snapshot/,
        'and the board name is the live one, not the snapshot name'
    ) or diag "list output:\n$list->{stdout}";

    # A second restore with the same snapshot, with the failure removed,
    # has to succeed -- the failed restore must not leave the board in a
    # state the next restore cannot recover from.
    is( _run_karr( $work, 'restore', '--yes', '--input', $mutated )->{exit}, 0,
        'a clean restore after the failed one succeeds'
    ) or diag _run_karr( $work, 'restore', '--yes', '--input', $mutated );
};

subtest 'a write failure on the first ref also leaves the board untouched' => sub {
    # Edge case: the very first write fails. Pre-fix, the first write could
    # not have failed because the namespace was empty, so this case had no
    # precedent; the fix has to handle it too, just because the failure
    # point is "wherever libgit2 decides to fail".
    my ( $root, $work ) = _board();
    my ( $file, $snapshot ) = _snapshot_of( $work, $root );

    my @before = _local_karr_refs($work);

    my $git = App::karr::Git->new( dir => $work );
    no warnings 'redefine';
    local *App::karr::Git::_write_ref_oid = sub {
        die "karr: could not write: injected first-write failure for ticket #155\n";
    };

    my $err = try {
        $git->replace_board_refs( $snapshot->{refs} );
        undef;
    } catch {
        my $msg = "$_";
        chomp $msg;
        return $msg;
    };
    isnt( $err, undef, 'replace_board_refs dies on the first write' );

    is_deeply( [ _local_karr_refs($work) ], \@before,
        'the board is exactly as it was, even when nothing landed yet' );
};

subtest 'a write failure on the last ref also leaves the board untouched' => sub {
    # The other edge: the last write fails. Pre-fix this was the case where
    # the most damage was done, because every prior ref had already been
    # moved to the snapshot value while the last one still pointed at the
    # live board.
    my ( $root, $work ) = _board();
    my ( $file, $snapshot ) = _snapshot_of( $work, $root );

    my @before = _local_karr_refs($work);

    my $git       = App::karr::Git->new( dir => $work );
    my @wanted    = sort keys %{ $snapshot->{refs} };
    my $last_wref = $wanted[-1];
    no warnings 'redefine';
    local *App::karr::Git::_write_ref_oid = sub {
        my ( $self, $ref, $oid ) = @_;
        die "karr: could not write $ref: injected last-write failure for ticket #155\n"
            if $ref eq $last_wref;
        return $self->retry_contended( "ref $ref", sub {
            my $repo = $self->_repo;
            $repo->reference_create( $ref, $oid, force => 1 );
            $App::karr::Git::WRITES++;
            1;
        } );
    };

    my $err = try {
        $git->replace_board_refs( $snapshot->{refs} );
        undef;
    } catch {
        my $msg = "$_";
        chomp $msg;
        return $msg;
    };
    isnt( $err, undef, 'replace_board_refs dies on the last write' );

    is_deeply( [ _local_karr_refs($work) ], \@before,
        'the board is exactly as it was even when only the last write failed' );
};
}

##############################################################################
# t/27-backup-restore.t
{
package P_27_backup_restore;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Encode qw( encode_utf8 );

use App::karr::Encoding qw( yaml_load from_octets );
use App::karr::Git;

# Ticket #63: this file used to assert only which refs exist and what next_id
# is, never that a restored task's *content* survived. It therefore stayed green
# with a non-ASCII fixture even while backup/restore was destroying such a board
# (#53). The fixtures below carry non-ASCII and the restore subtests read the
# task back through the CLI.
my $TITLE = "Backup \x{dc}nicode \x{2014} task";
my $BODY  = "Body caf\x{e9} \x{2014} na\x{ef}ve";
my $TAG   = "gr\x{fc}n";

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

subtest 'backup exports refs/karr snapshot as YAML' => sub {
    my $repo = _init_repo();
    is( _run_karr( $repo, undef, 'init', '--name', 'Backup Board' )->{exit}, 0, 'board initialized' );
    is(
        _run_karr( $repo, undef, 'create', encode_utf8($TITLE),
            '--body', encode_utf8($BODY), '--tags', encode_utf8($TAG) )->{exit},
        0, 'task created'
    );

    my $rv = _run_karr( $repo, undef, 'backup' );
    is( $rv->{exit}, 0, 'backup exits successfully' );

    my $snapshot = yaml_load( from_octets( $rv->{stdout} ) );
    is( $snapshot->{version}, 1, 'snapshot version recorded' );
    ok( exists $snapshot->{refs}{'refs/karr/config'}, 'config ref included in snapshot' );
    ok( exists $snapshot->{refs}{'refs/karr/meta/next-id'}, 'next-id ref included in snapshot' );
    ok( exists $snapshot->{refs}{'refs/karr/tasks/1/data'}, 'task ref included in snapshot' );

    # The snapshot is the task document verbatim, so the characters that went in
    # must be in it -- exactly once. Under #53 the YAML on stdout was encoded
    # three times over and neither of these held.
    my $doc = $snapshot->{refs}{'refs/karr/tasks/1/data'};
    like( $doc, qr/\Qtitle: $TITLE\E/, 'snapshot carries the title as characters' );
    like( $doc, qr/\Q$BODY\E/,         'snapshot carries the body as characters' );
    ok( index( $rv->{stdout}, encode_utf8($TITLE) ) >= 0,
        'and the bytes on stdout are singly-encoded UTF-8' );
};

subtest 'restore requires --yes and replaces current refs/karr state' => sub {
    my $repo = _init_repo();
    is( _run_karr( $repo, undef, 'init', '--name', 'Restore Board' )->{exit}, 0, 'board initialized' );
    is(
        _run_karr( $repo, undef, 'create', encode_utf8($TITLE),
            '--body', encode_utf8($BODY), '--tags', encode_utf8($TAG) )->{exit},
        0, 'first task created'
    );

    my $backup = _run_karr( $repo, undef, 'backup' );
    is( $backup->{exit}, 0, 'backup succeeds' );

    is( _run_karr( $repo, undef, 'create', 'Second task' )->{exit}, 0, 'second task created after backup' );
    my $git = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/log/transient', qq({"action":"temp"}) );

    my $without_yes = _run_karr( $repo, $backup->{stdout}, 'restore' );
    isnt( $without_yes->{exit}, 0, 'restore without --yes fails' );
    like( $without_yes->{stderr}, qr/destructive/i, 'stderr warns about destructive restore' );

    my $with_yes = _run_karr( $repo, $backup->{stdout}, 'restore', '--yes' );
    is( $with_yes->{exit}, 0, 'restore with --yes succeeds' );
    like( $with_yes->{stderr}, qr/Restored refs\/karr/i, 'restore reports success on stderr' );

    is_deeply( [ $git->list_task_refs ], [1], 'task refs are replaced by snapshot contents' );
    ok( !$git->ref_exists('refs/karr/log/transient'), 'refs absent from snapshot are removed' );
    is( $git->read_next_id_ref, 2, 'next-id metadata is restored from the snapshot' );

    # #63: which refs came back is not the same question as whether what is in
    # them is still the task. Read the restored card and compare it field by
    # field with what was created.
    my $task = $git->load_task_ref(1);
    ok( $task, 'the restored task ref parses back into a task' );
    is( $task->title, $TITLE, 'restored title is intact' );
    is( $task->body,  $BODY,  'restored body is intact' );
    is_deeply( $task->tags, [$TAG], 'restored tag is intact' );

    ok( $git->ref_exists('refs/karr/meta/encoding'),
        'the encoding marker travels with the snapshot' );
    is( $git->board_encoding_version, 2,
        'so the restored board is still on the current encoding contract' );
};
}

##############################################################################
# t/28-destroy.t
{
package P_28_destroy;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );

use App::karr::Git;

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

subtest 'destroy requires --yes' => sub {
    my $repo = _init_repo();
    is( _run_karr( $repo, undef, 'init', '--name', 'Destroy Board' )->{exit}, 0, 'board initialized' );

    my $rv = _run_karr( $repo, undef, 'destroy' );
    isnt( $rv->{exit}, 0, 'destroy without --yes fails' );
    like( $rv->{stderr}, qr/destructive/i, 'stderr warns about destructive destroy' );

    my $git = App::karr::Git->new( dir => $repo );
    ok( $git->ref_exists('refs/karr/config'), 'board refs remain after refused destroy' );
};

subtest 'destroy removes local and remote board refs' => sub {
    my ( $repo, $remote ) = _init_remote_pair();
    is( _run_karr( $repo, undef, 'init', '--name', 'Destroy Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $repo, undef, 'create', 'First task' )->{exit}, 0, 'task created' );
    is( _run_karr( $repo, undef, 'sync' )->{exit}, 0, 'board synced to remote' );

    my $rv = _run_karr( $repo, undef, 'destroy', '--yes' );
    is( $rv->{exit}, 0, 'destroy succeeds with --yes' );
    like( $rv->{stderr}, qr/Deleted refs\/karr/, 'destroy reports success on stderr' );

    my $git = App::karr::Git->new( dir => $repo );
    is_deeply( [ $git->list_refs('refs/karr/') ], [], 'local board refs are gone' );

    my $remote_git = App::karr::Git->new( dir => $remote );
    is_deeply( [ $remote_git->list_refs('refs/karr/') ], [], 'remote board refs are pruned too' );
};
}

done_testing;
