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
# t/13-git-refs.t
{
package P_13_git_refs;

# t/13-git-refs.t - Test Git.pm ref operations (commit-wrapped refs)
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use Path::Tiny qw( path tempdir );

use_ok('App::karr::Git');

subtest 'is_repo: true for git repo' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    my $git = App::karr::Git->new( dir => $tmpdir->stringify );
    ok($git->is_repo, 'temp git repo detected as repo');
};

subtest 'is_repo: true for subdirectory of repo' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    my $subdir = $tmpdir->child('sub', 'deep');
    $subdir->mkpath;
    my $git = App::karr::Git->new( dir => $subdir->stringify );
    ok($git->is_repo, 'subdirectory of git repo detected as repo');
};

subtest 'is_repo: false for non-repo' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    my $git = App::karr::Git->new( dir => $tmpdir->stringify );
    ok(!$git->is_repo, 'plain directory is not a repo');
};

subtest 'write_ref / read_ref roundtrip' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'test@test.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Test');

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );

    my $content = "line one\nline two\nline three\n";
    my $ref = 'refs/karr/tasks/42/data';

    ok($git->write_ref($ref, $content), 'write_ref succeeds');

    my $read_back = $git->read_ref($ref);
    # cat-file output gets chomped by _git_cmd, so trailing newline is stripped
    is($read_back, "line one\nline two\nline three", 'read_ref returns written content (chomped)');
};

subtest 'ref points to commit object' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'test@test.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Test');

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );

    $git->write_ref('refs/karr/test/obj', 'hello');

    # Verify the ref points to a commit, not a blob
    my $type = TestShell::capture( 'git', '-C', $tmpdir->stringify,
        'cat-file', '-t', 'refs/karr/test/obj' );
    chomp $type;
    is($type, 'commit', 'ref points to a commit object');
};

subtest 'read_ref on nonexistent ref returns empty string' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );
    my $result = $git->read_ref('refs/karr/does/not/exist');
    is($result, '', 'nonexistent ref returns empty string');
};

subtest 'delete_ref' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'test@test.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Test');

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );

    my $ref = 'refs/karr/tasks/99/data';
    $git->write_ref($ref, 'to be deleted');
    my $before = $git->read_ref($ref);
    ok($before, 'ref exists before delete');

    $git->delete_ref($ref);
    my $after = $git->read_ref($ref);
    is($after, '', 'ref gone after delete');
};

subtest 'git_user_email and git_user_name' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'karr@example.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Karr Bot');

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );
    is($git->git_user_email, 'karr@example.com', 'git_user_email reads config');
    is($git->git_user_name, 'Karr Bot', 'git_user_name reads config');
    is($git->git_user_identity, 'Karr Bot <karr@example.com>', 'git_user_identity combines both');
};

subtest 'save_task_ref / load_task_ref roundtrip' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'test@test.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Test');

    require App::karr::Task;

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );
    my $task = App::karr::Task->new(
        id => 1, title => 'Test save ref', status => 'todo',
        priority => 'high', class => 'standard', body => 'Some body text',
    );

    $git->save_task_ref($task);

    my $loaded = $git->load_task_ref(1);
    ok $loaded, 'load_task_ref returns task';
    is $loaded->id, 1, 'loaded task id';
    is $loaded->title, 'Test save ref', 'loaded task title';
    is $loaded->body, 'Some body text', 'loaded task body';

    # Test load nonexistent
    my $missing = $git->load_task_ref(999);
    ok !$missing, 'load_task_ref returns undef for missing';
};

subtest 'list_task_refs' => sub {
    my $tmpdir = tempdir( CLEANUP => 1 );
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'test@test.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Test');

    require App::karr::Task;

    my $git = App::karr::Git->new( dir => $tmpdir->stringify );

    my $t1 = App::karr::Task->new(
        id => 1, title => 'First', status => 'todo',
        priority => 'high', class => 'standard',
    );
    my $t2 = App::karr::Task->new(
        id => 2, title => 'Second', status => 'backlog',
        priority => 'medium', class => 'standard',
    );

    $git->save_task_ref($t1);
    $git->save_task_ref($t2);

    my @ids = $git->list_task_refs;
    is_deeply \@ids, [1, 2], 'list_task_refs returns sorted IDs';
};
}

##############################################################################
# t/88-delete-ref-outcome.t
{
package P_88_delete_ref_outcome;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );

use App::karr::Git;
use App::karr::Lock;

# Ticket #51: delete_ref swallowed the exception, always returned 1, and bumped
# $App::karr::Git::WRITES either way -- so a delete that removed nothing looked
# exactly like one that worked, and it told SyncGuard there were local refs
# waiting to be pushed when there were none.

sub _repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die "git config failed";
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die "git config failed";
    return App::karr::Git->new( dir => $repo );
}

# The write counter is what SyncGuard consults, so every assertion below reads
# it as a delta around one call.
sub _writes_during {
    my ($code) = @_;
    my $before = App::karr::Git->pending_writes;
    my $rv     = $code->();
    return ( $rv, App::karr::Git->pending_writes - $before );
}

subtest 'a delete that removed nothing reports nothing' => sub {
    my $git = _repo();

    my ( $rv, $delta ) =
        _writes_during( sub { $git->delete_ref('refs/karr/tasks/999/data') } );
    ok( !$rv, 'deleting a ref that is not there is not a success' );
    is( $delta, 0, 'and is not counted as a write' );

    ( $rv, $delta ) = _writes_during( sub { $git->delete_ref('refs/karr/bad name') } );
    ok( !$rv, 'deleting an unusable ref name is not a success' );
    is( $delta, 0, 'and is not counted as a write either' );
};

subtest 'a delete that removed something still reports it' => sub {
    my $git = _repo();
    ok( $git->write_ref( 'refs/karr/tasks/1/data', "hello\n" ), 'a ref is written' );
    ok( $git->ref_exists('refs/karr/tasks/1/data'), 'and is there' );

    my ( $rv, $delta ) =
        _writes_during( sub { $git->delete_ref('refs/karr/tasks/1/data') } );
    ok( $rv, 'deleting it succeeds' );
    is( $delta, 1, 'and counts as exactly one write' );
    ok( !$git->ref_exists('refs/karr/tasks/1/data'), 'the ref is gone' );

    # A second attempt has nothing left to do and must say so.
    ( $rv, $delta ) = _writes_during( sub { $git->delete_ref('refs/karr/tasks/1/data') } );
    ok( !$rv,      'deleting it again reports nothing done' );
    is( $delta, 0, 'and adds nothing to the write count' );
};

subtest 'releasing a lock nobody holds is not a write' => sub {
    # The concrete path the ticket calls out: SyncGuard would have seen unpushed
    # work after a command whose only ref operation was a no-op lock release.
    my $git  = _repo();
    my $lock = App::karr::Lock->new( git => $git, task_id => 7 );

    my ( $rv, $delta ) =
        _writes_during( sub { [ $lock->release( 7, 'nobody@example.com' ) ] } );
    is( $rv->[0], 1, 'release still answers that the lock is not held' );
    is( $delta,   0, 'but releasing nothing does not count as a write' );
};

subtest 'delete_refs refuses to report a namespace it did not clear' => sub {
    my $git = _repo();
    $git->write_ref( "refs/karr/tasks/$_/data", "task $_\n" ) for 1 .. 3;
    $git->write_ref( 'refs/karr/config', "version: 1\n" );

    ok( $git->delete_refs('refs/karr/'), 'clearing the namespace succeeds' );
    is_deeply( [ $git->list_refs('refs/karr/') ], [], 'and really cleared it' );

    # Nothing there at all is a cleared namespace too, not a failure.
    ok( $git->delete_refs('refs/karr/'), 'clearing an already empty namespace succeeds' );
};
}

##############################################################################
# t/92-delete-ref-cas.t
{
package P_92_delete_ref_cas;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Delete;

# Ticket #94: no delete in karr could be guarded.
#
# App::karr::Git::delete_ref goes through libgit2's git_reference_remove(repo,
# name), which takes a name and no expected-old OID. So whatever the caller
# checked before calling it may have changed by the time the ref goes -- and the
# thing being checked is the claim guard from #56. `karr delete` re-read the
# task and re-applied the claim rule immediately before the remove, which closed
# the minutes-long window behind the confirmation prompt but not the last
# microseconds of it.
#
# The guarded form exists upstream: Git::Native::Reference->delete operates on a
# looked-up reference and libgit2 refuses it once the ref no longer matches what
# was looked up. delete_ref_cas wires it in, with the same retryable outcomes
# retry_contended already understands.

sub repo {
    my $dir = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $dir );
    system( 'git', '-C', $dir, 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', $dir, 'config', 'user.name',  'agent-a' );
    return $dir;
}

sub task {
    my (%f) = @_;
    return App::karr::Task->new(
        id => 1, title => 'One', status => 'todo',
        priority => 'high', class => 'standard', body => '', %f,
    );
}

my $REF = 'refs/karr/tasks/1/data';

subtest 'a ref that moved since it was read is not deleted' => sub {
    my $git = App::karr::Git->new( dir => repo() );
    $git->write_ref( $REF, "as read\n" );
    my ($judged) = $git->read_ref_with_oid($REF);

    # Somebody else writes the same ref in the window.
    $git->write_ref( $REF, "claimed_by: other-agent\n" );

    is $git->delete_ref_cas( $REF, $judged ), 0,
        'the guarded delete reports that it did not land';
    ok $git->ref_exists($REF), 'and the ref is still there';
    is $git->read_ref($REF), 'claimed_by: other-agent',
        'holding the revision the deleter never judged';
};

subtest 'a ref that did not move is deleted' => sub {
    my $git = App::karr::Git->new( dir => repo() );
    $git->write_ref( $REF, "untouched\n" );
    my ($oid) = $git->read_ref_with_oid($REF);

    is $git->delete_ref_cas( $REF, $oid ), 1, 'the delete lands';
    ok !$git->ref_exists($REF), 'and the ref is gone';
};

subtest 'a ref somebody else already deleted is not a landed delete' => sub {
    my $git = App::karr::Git->new( dir => repo() );
    $git->write_ref( $REF, "gone in a moment\n" );
    my ($oid) = $git->read_ref_with_oid($REF);
    $git->delete_ref($REF);

    is $git->delete_ref_cas( $REF, $oid ), 0,
        'losing the race to another deleter is reported, not claimed as success';
};

subtest 'a lost race does not count as a write' => sub {
    my $git = App::karr::Git->new( dir => repo() );
    $git->write_ref( $REF, "one\n" );
    my ($judged) = $git->read_ref_with_oid($REF);
    $git->write_ref( $REF, "two\n" );

    # $WRITES is what App::karr::SyncGuard reads to decide whether local refs
    # still need pushing, so it may only ever count writes that landed.
    local $App::karr::Git::WRITES = 0;
    $git->delete_ref_cas( $REF, $judged );
    is $App::karr::Git::WRITES, 0, 'a refused delete leaves the counter alone';

    my ($now) = $git->read_ref_with_oid($REF);
    $git->delete_ref_cas( $REF, $now );
    is $App::karr::Git::WRITES, 1, 'a delete that landed counts once';
};

subtest 'the guard needs a revision to guard against' => sub {
    my $git = App::karr::Git->new( dir => repo() );
    $git->write_ref( $REF, "x\n" );

    my $err = do { local $@; eval { $git->delete_ref_cas( $REF, undef ); 1 } ? '' : $@ };
    like $err, qr/no expected revision/,
        'an undefined expected-old is refused rather than silently unguarded';
    ok $git->ref_exists($REF), 'and nothing was deleted';
};

subtest 'the unguarded delete_ref is still unguarded, on purpose' => sub {
    my $git = App::karr::Git->new( dir => repo() );
    $git->write_ref( $REF, "one\n" );
    $git->read_ref_with_oid($REF);
    $git->write_ref( $REF, "two\n" );

    # `karr destroy`, delete_refs and break_lock all want last-writer-wins:
    # remove whatever is there. Adding the guard to delete_ref itself would
    # break them.
    is $git->delete_ref($REF), 1, 'delete_ref removes whatever is there';
    ok !$git->ref_exists($REF), 'as it always did';
};

# --- the path the ticket is actually about ----------------------------------

subtest 'a claim landing in the delete window blocks the delete' => sub {
    my $dir   = repo();
    my $git   = App::karr::Git->new( dir => $dir );
    my $store = App::karr::BoardStore->new( git => $git );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task() );

    my $cmd = App::karr::Cmd::Delete->new( store => $store, yes => 1 );

    # The claim lands after delete_task_guarded has read the task and applied
    # the claim rule to it, and before the ref is removed -- the microsecond
    # window the re-read could not close. read_ref_with_oid is the read; wrap it
    # so the very next thing after it is another agent's claim.
    my $original = \&App::karr::Git::read_ref_with_oid;
    my $armed    = 1;
    my @answer;
    {
        no warnings 'redefine';
        local *App::karr::Git::read_ref_with_oid = sub {
            my ( $self, $ref ) = @_;
            my @out = $original->( $self, $ref );
            if ( $armed && $ref eq $REF ) {
                $armed = 0;
                $original->( $self, $ref );   # keep the recursion honest
                my $t = $self->load_task_ref(1);
                $t->claimed_by('other-agent');
                $t->updated('2026-08-10T00:00:00Z');
                $self->save_task_ref($t);
            }
            return @out;
        };
        @answer = do { local $@;
            eval { $cmd->delete_task_guarded( 1, undef ); 'deleted' } or $@ };
    }

    like $answer[0], qr/claimed by other-agent/i,
        'the delete is refused by the claim that landed in the window'
        or diag "got: $answer[0]";
    ok $git->ref_exists($REF), 'and the task is still on the board';
};

subtest 'an ordinary guarded delete still deletes' => sub {
    my $dir   = repo();
    my $git   = App::karr::Git->new( dir => $dir );
    my $store = App::karr::BoardStore->new( git => $git );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task() );

    my $cmd  = App::karr::Cmd::Delete->new( store => $store, yes => 1 );
    my $gone = $cmd->delete_task_guarded( 1, undef );

    is $gone->id, 1, 'the deleted task is handed back';
    ok !$git->ref_exists($REF), 'and its ref is gone';
};

subtest 'a task another agent deleted first is reported as not found' => sub {
    my $dir   = repo();
    my $git   = App::karr::Git->new( dir => $dir );
    my $store = App::karr::BoardStore->new( git => $git );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );

    my $cmd = App::karr::Cmd::Delete->new( store => $store, yes => 1 );
    my $err = do { local $@;
        eval { $cmd->delete_task_guarded( 1, undef ); 1 } ? '' : $@ };
    like $err, qr/Task 1 not found/,
        'the retry loop does not spin on a task that is simply gone';
};

subtest 'a guarded delete is still recorded in the activity log' => sub {
    my $dir   = repo();
    my $git   = App::karr::Git->new( dir => $dir );
    my $store = App::karr::BoardStore->new( git => $git );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task() );

    my $cmd = App::karr::Cmd::Delete->new( store => $store, yes => 1 );
    $cmd->delete_task_guarded( 1, undef );

    my @entries = grep { ( $_->{task_id} // 0 ) == 1 } $cmd->activity_log->entries;
    is scalar @entries, 1, 'one entry for the deleted task';
    is $entries[0]{action}, 'delete',
        'writing the ref directly did not lose the log entry (#64)';
};
}

##############################################################################
# t/132-delete-ref-refusal.t
{
package P_132_delete_ref_refusal;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Git::Native;
use App::karr::Git;
use App::karr::Lock;

# Ticket #119: App::karr::Git::delete_ref answered 0 for two unrelated things --
# "the ref was never there" and "libgit2 refused to remove it" -- so no caller
# could tell a no-op from a failure.
#
# App::karr::Lock::break_lock is the caller that got it wrong, and it is the
# worst one to get wrong: `karr unlock` is the escape hatch for a holder that
# never came back. It set $broke because the ref existed when it looked, not
# because the ref was gone afterwards, so a refused delete was announced as
# "Broke lock on task N (was held by X)" -- and under --json as broken: true --
# while the lock still stood and every other agent stayed shut out of the card.
#
# delete_ref now dies on a refusal, the way delete_ref_cas, write_ref and
# write_ref_cas already did. 0 means "not on the board", never "we could not
# tell". The two callers that must survive a refusal -- delete_refs behind
# `karr destroy` and replace_board_refs behind `karr restore` -- say so by
# catching it, instead of every caller getting the soft answer by default.

sub repo {
    my $dir = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $dir ) == 0            or die "git init failed";
    system( 'git', '-C', $dir, 'config', 'user.email', 'a@karr.test' ) == 0
        or die "git config failed";
    system( 'git', '-C', $dir, 'config', 'user.name', 'agent-a' ) == 0
        or die "git config failed";
    return App::karr::Git->new( dir => $dir );
}

# What libgit2 raises when the removal itself goes wrong -- a permissions
# problem, a corrupt packed-refs -- as opposed to the GIT_ELOCKED /
# GIT_EMODIFIED / GIT_ENOTFOUND family App::karr::Git already treats as
# contention and retries. Injected at the libgit2 boundary so the whole path
# below it is the real one.
sub refusal {
    return Git::Native::Error->new(
        message => 'failed to delete reference: permission denied',
        code    => -1,
        klass   => 4,
    );
}

# Run $code with libgit2 refusing to delete exactly @refs.
sub refusing {
    my ( $refs, $code ) = @_;
    my %refuse = map { $_ => 1 } @$refs;
    my $orig   = \&Git::Native::Repository::reference_delete;
    no warnings 'redefine';
    local *Git::Native::Repository::reference_delete = sub {
        my ( $repo, $name ) = @_;
        die refusal() if $refuse{$name};
        return $orig->(@_);
    };
    return $code->();
}

my $LOCK = 'refs/karr-local/tasks/12/lock';

subtest 'a refused delete is not the answer for a ref that was never there' => sub {
    my $git = repo();
    $git->write_ref( 'refs/karr/tasks/1/data', "one\n" );

    is $git->delete_ref('refs/karr/tasks/404/data'), 0,
        'nothing to delete is still a plain 0, not an exception';

    my $before = App::karr::Git->pending_writes;
    my $err = refusing( ['refs/karr/tasks/1/data'], sub {
        local $@;
        eval { $git->delete_ref('refs/karr/tasks/1/data'); 1 } ? '' : $@;
    } );

    like $err, qr/^karr: could not delete refs\/karr\/tasks\/1\/data: /,
        'a delete libgit2 refused says so instead of answering like a no-op';
    like $err, qr/permission denied/, 'and carries the reason it was given';
    unlike $err, qr/ at \S+ line \d+/, 'as one clean line, not a stack trace';
    ok $git->ref_exists('refs/karr/tasks/1/data'), 'the ref is still there';
    is( App::karr::Git->pending_writes, $before,
        'and a refused delete is still not counted as a write' );
};

subtest 'break_lock cannot announce a lock it did not break' => sub {
    my $git = repo();
    $git->write_ref( $LOCK, "held\@example.com\n" );
    my $lock = App::karr::Lock->new( git => $git );

    my @answer;
    my $err = refusing( [$LOCK], sub {
        local $@;
        eval { @answer = $lock->break_lock(12); 1 } ? '' : $@;
    } );

    like $err, qr/could not delete \Q$LOCK\E/,
        'the refusal reaches `karr unlock` instead of a cheerful (1, $owner)'
        or diag "break_lock returned: @answer";
    ok $git->ref_exists($LOCK), 'and the lock really is still held';
};

subtest 'break_lock still answers for the locks it does clear' => sub {
    my $git  = repo();
    my $lock = App::karr::Lock->new( git => $git );

    my ( $ok, $msg ) = $lock->break_lock(12);
    is $ok,  0,            'no lock at all is reported, not raised';
    is $msg, 'not locked', 'with the message it always gave';

    $git->write_ref( $LOCK, "held\@example.com\n" );
    ( $ok, my $owner ) = $lock->break_lock(12);
    is $ok, 1, 'an ordinary break still succeeds';
    is $owner, 'held@example.com', 'naming the holder';
    ok !$git->ref_exists($LOCK), 'and the lock is gone';
};

subtest 'a lock that went in the same breath is still a broken lock' => sub {
    my $git  = repo();
    my $lock = App::karr::Lock->new( git => $git );

    # Two `karr unlock` runs on one task: the ref is there when this one looks
    # and gone by the time it deletes. delete_ref answers 0 -- nothing to
    # remove -- and that is not a failure: the lock is off the card either way,
    # which is all the caller asked for.
    my $orig = \&App::karr::Git::ref_exists;
    my ( $ok, $owner );
    {
        no warnings 'redefine';
        local *App::karr::Git::ref_exists = sub {
            my ( $self, $ref ) = @_;
            return 1 if $ref eq $LOCK;
            return $orig->(@_);
        };
        ( $ok, $owner ) = $lock->break_lock(12);
    }

    is $ok, 1, 'the lock is reported broken, not raised over';
    ok !$git->ref_exists($LOCK), 'and it is not there';
};

subtest 'delete_refs names the refusal that stopped a destroy' => sub {
    my $git = repo();
    $git->write_ref( "refs/karr/tasks/$_/data", "task $_\n" ) for 1 .. 3;
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );

    my $err = refusing( ['refs/karr/tasks/2/data'], sub {
        local $@;
        eval { $git->delete_refs('refs/karr/'); 1 } ? '' : $@;
    } );

    like $err, qr/could not delete refs\/karr\/tasks\/2\/data/,
        'the ref that refused is named';
    like $err, qr/permission denied/, 'together with why it refused';
    is_deeply [ $git->list_refs('refs/karr/') ], ['refs/karr/tasks/2/data'],
        'and the refusal did not stop the other refs from being cleared';
};

subtest 'restore survives a stray ref that refuses to go' => sub {
    my $git = repo();
    $git->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $git->write_ref( 'refs/karr/tasks/1/data', "old one\n" );
    $git->write_ref( 'refs/karr/tasks/9/data', "not in the snapshot\n" );

    my %snapshot = (
        'refs/karr/config'       => "board:\n  name: restored\n",
        'refs/karr/tasks/1/data' => "restored one\n",
    );

    my @warned;
    my $ok = refusing( ['refs/karr/tasks/9/data'], sub {
        local $SIG{__WARN__} = sub { push @warned, $_[0] };
        $git->replace_board_refs( \%snapshot );
    } );

    is $ok, 1, 'the restore still reports success -- its data is in place';
    is $git->read_ref('refs/karr/tasks/1/data'), 'restored one',
        'and the snapshot really landed';
    like join( '', @warned ), qr/could not remove refs\/karr\/tasks\/9\/data/,
        'the stray ref that refused is warned about rather than swallowed';
};
}

##############################################################################
# t/335-take-back-journal-left.t
{
package P_335_take_back_journal_left;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;

# Ticket k333 (review finding R1): take_back_journal used to return only the
# refs it put back, so a ref it could NOT put back -- another process wrote it
# since, the reset threw, the repository would not open -- vanished from the
# answer, and a denied command said "Nothing was changed" over a card that was
# still in the clone. It now answers { back => [...], left => [...] }, both
# sorted: `left` is what this object changed and did not put back.

sub scene {
    my $d = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', "$d/a" );
    system( 'git', '-C', "$d/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$d/a", 'config', 'user.name',  'agent-a' );
    my $git = App::karr::Git->new( dir => "$d/a" );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    return $git;
}

sub task {
    return App::karr::Task->new(
        id => $_[0], title => "t$_[0]", status => 'todo',
        priority => 'high', class => 'standard', body => '',
    );
}

my $NEXT = 'refs/karr/meta/next-id';
sub card { return "refs/karr/tasks/$_[0]/data" }

subtest 'no journal open: both lists empty' => sub {
    my $git = scene();
    is_deeply $git->take_back_journal, { back => [], left => [] }, 'a hash with two empty lists';
    is_deeply $git->take_back_journal( next_id => 1 ), { back => [], left => [] }, 'also with next_id';
};

subtest 'a clean take-back: put back, nothing left' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    is_deeply $git->take_back_journal, { back => [ card(1) ], left => [] }, 'the card is back, nothing left';
    ok !$git->ref_exists( card(1) ), 'and it is gone from the clone';
};

subtest 'next_id off: the kept counter is in neither list' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    $git->write_ref( $NEXT, "2\n" );
    is_deeply $git->take_back_journal, { back => [ card(1) ], left => [] },
        'the counter is neither back nor left: keeping it is the intent';
    ok $git->ref_exists($NEXT), 'and it is still there';
};

subtest 'next_id on: the counter is put back' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    $git->write_ref( $NEXT, "2\n" );
    is_deeply $git->take_back_journal( next_id => 1 ), { back => [ sort { $a cmp $b } $NEXT, card(1) ], left => [] },
        'card and counter back, sorted';
    ok !$git->ref_exists($NEXT), 'the counter is gone';
};

subtest 'a repository that cannot be opened: every changed ref is left' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    $git->write_ref( $NEXT, "2\n" );
    my $took;
    {
        no warnings 'redefine';
        local *App::karr::Git::_repo = sub { undef };
        $took = $git->take_back_journal( next_id => 1 );
    }
    is_deeply $took, { back => [], left => [ sort { $a cmp $b } $NEXT, card(1) ] },
        'nothing put back, the counter in left (next_id was asked for)';
    ok $git->ref_exists( card(1) ), 'the card is still there';
};

subtest 'a repository that cannot be opened, next_id off: the counter stays in neither list' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    $git->write_ref( $NEXT, "2\n" );
    my $took;
    {
        no warnings 'redefine';
        local *App::karr::Git::_repo = sub { undef };
        $took = $git->take_back_journal;
    }
    is_deeply $took, { back => [], left => [ card(1) ] }, 'only the card is left';
};

subtest 'a second writer on the ref: it is left, and its write stands' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    $git->save_task_ref( task(2) );
    {
        local $git->{_journal_paused} = 1;
        $git->write_ref( card(1), "---\nid: 1\ntitle: second writer\n---\n" );
    }
    is_deeply $git->take_back_journal, { back => [ card(2) ], left => [ card(1) ] },
        'one back, the overwritten one left';
    like $git->read_ref( card(1) ), qr/second writer/, 'the other writer\'s version stands';
    ok !$git->ref_exists( card(2) ), 'the untouched one is gone';
};

subtest 'a second writer that deleted the ref: left as well, still deleted' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    {
        local $git->{_journal_paused} = 1;
        $git->delete_ref( card(1) );
    }
    is_deeply $git->take_back_journal, { back => [], left => [ card(1) ] },
        'what is no longer this object\'s write is not put back, and is reported';
    ok !$git->ref_exists( card(1) ), 'and stays gone';
};

subtest 'a reset that throws: left' => sub {
    my $git = scene();
    $git->save_task_ref( task(1) );    # an older version, so the take-back is a reset
    $git->start_journal;
    $git->write_ref( card(1), $git->read_ref( card(1) ) . "\nchanged\n" );
    my $new  = $git->read_ref( card(1) );
    my $repo = $git->_repo;
    my $took;
    {
        no strict 'refs';
        no warnings 'redefine';
        my $rclass   = ref $repo;
        my $o_create = $rclass->can('reference_create');
        local *{"${rclass}::reference_create"} = sub {
            die "simulated reset failure\n" if $_[1] eq card(1);
            goto &$o_create;
        };
        $took = $git->take_back_journal;
    }
    is_deeply $took, { back => [], left => [ card(1) ] }, 'the ref whose reset failed is in left';
    is $git->read_ref( card(1) ), $new, 'and still carries the change';
};

subtest 'a delete that throws: left' => sub {
    my $git = scene();
    $git->start_journal;
    $git->save_task_ref( task(1) );
    my $repo = $git->_repo;
    my $took;
    {
        no strict 'refs';
        no warnings 'redefine';
        my $refclass = ref $repo->reference( card(1) );
        my $o_delete = $refclass->can('delete');
        local *{"${refclass}::delete"} = sub {
            die "simulated delete failure\n" if $_[0]->name eq card(1);
            goto &$o_delete;
        };
        $took = $git->take_back_journal;
    }
    is_deeply $took, { back => [], left => [ card(1) ] }, 'in left, not silently dropped';
    ok $git->ref_exists( card(1) ), 'and still here';
};
}

##############################################################################
# t/350-git-config-unset-native.t
{
package P_350_git_config_unset_native;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use App::karr::Git;

# Ticket k346: git_config_unset removes a key through Git::Native::Config->delete
# (which refreshes libgit2's cached config first), not through a private FFI
# call. The private call answered GIT_ENOTFOUND from a stale cache when another
# process had written the key, reported success and left the key on disk.

my $src_file = Cwd::abs_path('lib/App/karr/Git.pm');
my $dir      = tempdir( CLEANUP => 1 );

# Run git in the temporary repository, never anywhere else.
sub g { system( 'git', '--git-dir', "$dir/.git", @_ ) >> 8 }
system( 'git', 'init', '-q', $dir ) == 0 or BAIL_OUT('git init failed');

sub on_disk { g( 'config', '--local', '--get', $_[0] ) == 0 }

my $git = App::karr::Git->new( dir => $dir );

subtest 'key written by another process after the config was cached' => sub {
    is $git->git_config_get('karr.x'), undef, 'cache primed: key unset';
    is g( 'config', '--local', 'karr.x', '1' ), 0, 'other process sets it';
    is $git->git_config_unset('karr.x'), 1, 'unset reports success';
    ok !on_disk('karr.x'), 'key is really gone from disk';
};

subtest 'multivar key goes through the CLI fallback' => sub {
    g( 'config', '--local', '--add', 'karr.m', 'a' );
    g( 'config', '--local', '--add', 'karr.m', 'b' );
    is $git->git_config_unset('karr.m'), 1, 'unset reports success';
    ok !on_disk('karr.m'), 'both values gone';
};

subtest 'key that was never set' => sub {
    is $git->git_config_unset('karr.never'), 1, 'returns 1';
};

subtest 'set then unset through the object' => sub {
    ok $git->git_config_set( 'karr.y', 'v' ), 'set';
    is $git->git_config_unset('karr.y'), 1, 'unset';
    ok !on_disk('karr.y'), 'gone from disk';
};

subtest 'source no longer reaches into libgit2 privately' => sub {
    my $src = path($src_file)->slurp_utf8;
    my ($body) = $src =~ /^sub git_config_unset \{(.*?)^\}/ms;
    ok defined $body, 'found the sub';
    unlike $body, qr/_handle|Git::Libgit2::FFI|CONFIG_DELETE_FN/, 'no private path';
};
}

##############################################################################
# t/113-native-index-tracked-under.t
{
package P_113_native_index_tracked_under;

# t/113-native-index-tracked-under.t
#
# Ticket #107: App::karr::Git::is_tracked_under answers "does the project
# already own content at or under this path". It used to be answered by `git ls-files` unconditionally,
# because the Git::Native of the day exposed no index at all: not a fallback
# from a native attempt, but the only route there was.
#
# CLAUDE.md describes the Git layer as local operations native via libgit2 with
# a git-CLI fallback for remote transport, and the CLI-only route broke that in
# a way with a visible symptom: with no `git` on PATH the run failed, the answer
# came back "not tracked" and ownership degraded to unowned. Git::Native::Index (Git::Native 0.005, Git::Libgit2 0.006)
# answers the same question through libgit2, so the native route needs no `git`
# binary and the CLI is the fallback it was documented to be.
#
# What is asserted here is therefore both halves: that the native route answers
# alone (no CLI run at all, and correctly with PATH emptied), and that the CLI
# still answers when libgit2 declines.

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use Git::Native;

# A PATH with no git on it. Empty everywhere else; on MSWin32 an empty PATH
# also takes away the directories perl loads its DLLs from (libffi and libgit2
# and what they depend on), so karr could not start at all -- there only the
# entries that hold a git are dropped (k328).
sub path_without_git {
  return '' unless $^O eq 'MSWin32';
  return join ';', grep { my $dir = $_; !grep { -e "$dir/git$_" } qw( .exe .cmd .bat ) }
    split /;/, $ENV{PATH} // '';
}

# A repository tracking @files, each committed with a line of project content.
sub repo_with {
  my (@files) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');

  for my $rel (@files) {
    my $file = path($repo)->child($rel);
    $file->parent->mkpath;
    $file->spew_utf8("project content\n");
    system( 'git', '-C', $repo, 'add', $rel ) == 0 or BAIL_OUT("git add $rel failed");
  }
  if (@files) {
    system( 'git', '-C', $repo, 'commit', '-q', '-m', 'project content' ) == 0
      or BAIL_OUT('git commit failed');
  }
  return $repo;
}

# Every _run_git this records is a git-CLI run that the native route was
# supposed to make unnecessary. Returns the shape _run_git promises, with the
# 'start' failure a missing binary produces, so is_tracked_under carries on
# down its own fallback path instead of dying inside the stub.
sub trap_cli {
  my ($seen) = @_;
  return sub {
    my ( $self, @args ) = @_;
    push @$seen, join( ' ', @args );
    return { ok => 0, failure => 'start', status => 0,
             out => '', err => 'stubbed away', timeout => 0 };
  };
}

subtest 'the index answers the path question, with no git CLI run at all' => sub {
  my $repo = repo_with( 'tasks/notes/backlog.md', 'README.md' );
  my $git  = App::karr::Git->new( dir => $repo );

  my @cli;
  no warnings 'redefine';
  local *App::karr::Git::_run_git = trap_cli( \@cli );

  is( $git->is_tracked_under("$repo/README.md"), 1, 'a tracked file answers for itself' );
  is( $git->is_tracked_under("$repo/tasks"), 1,
    'a directory answers for a file nested under it' );
  is( $git->is_tracked_under("$repo/tasks/notes/backlog.md"), 1,
    'as does the nested file itself' );
  is( $git->is_tracked_under("$repo/config.yml"), 0, 'an untracked path answers false' );
  is( $git->is_tracked_under("$repo/nowhere/at/all"), 0,
    'and so does one nothing was ever at' );

  is_deeply( \@cli, [], 'the git CLI was never reached' )
    or diag( "ran: " . join( ' | ', @cli ) );
};

subtest 'a directory is a path question, not a string prefix' => sub {
  # The trap the native route has to avoid: the index is a sorted list of
  # strings, and 'tasksfoo.txt' begins with 'tasks'. `git ls-files -- tasks`
  # never matched it, so the answer must not start doing so now.
  my $repo = repo_with('tasksfoo.txt');
  my $git  = App::karr::Git->new( dir => $repo );

  my @cli;
  no warnings 'redefine';
  local *App::karr::Git::_run_git = trap_cli( \@cli );

  is( $git->is_tracked_under("$repo/tasksfoo.txt"), 1, 'the tracked file answers' );
  is( $git->is_tracked_under("$repo/tasks"), 0,
    'but it does not make tasks/ the project\'s' );
  is_deeply( \@cli, [], 'still no git CLI run' );
};

subtest 'a tracked file gone from the working tree still answers true' => sub {
  # The #104 property, now native: the index still carries the entry for a
  # path rm'd without staging the deletion, and that is what makes the answer
  # an index question rather than a working-tree one (is_tracked, which is a
  # working-tree comparison, cannot see it).
  my $repo = repo_with('tasks/deploy-runbook.md');
  path($repo)->child('tasks/deploy-runbook.md')->remove;
  is( scalar path($repo)->child('tasks')->children, 0,
    'nothing is left on disk under tasks/' );

  my $git = App::karr::Git->new( dir => $repo );
  my @cli;
  no warnings 'redefine';
  local *App::karr::Git::_run_git = trap_cli( \@cli );

  is( $git->is_tracked_under("$repo/tasks"), 1, 'the index still owns tasks/' );
  is( $git->is_tracked_under("$repo/tasks/deploy-runbook.md"), 1,
    'and the missing file itself' );
  is( $git->is_tracked_under("$repo/tasks/never-existed.md"), 0,
    'without answering for a path it never had' );
  is_deeply( \@cli, [], 'no git CLI run' );
};

subtest 'a path outside the work tree, and a repository that is not one' => sub {
  my $repo    = repo_with('README.md');
  my $git     = App::karr::Git->new( dir => $repo );
  my $outside = tempdir( CLEANUP => 1 );
  path($outside)->child('README.md')->spew_utf8("someone else's\n");
  is( $git->is_tracked_under("$outside/README.md"), 0,
    'a path outside the work tree answers false' );

  my $plain = tempdir( CLEANUP => 1 );
  path($plain)->child('README.md')->spew_utf8("not a repo\n");
  my $nogit = App::karr::Git->new( dir => $plain );

  my @cli;
  no warnings 'redefine';
  local *App::karr::Git::_run_git = trap_cli( \@cli );
  is( $nogit->is_tracked_under("$plain/README.md"), 0,
    'a repository that cannot be opened answers false, as is_tracked does' );
  is_deeply( \@cli, [], 'and asks no CLI about it either' );
};

subtest 'no git binary on PATH: the index answers anyway' => sub {
  my $repo = repo_with( 'tasks/notes/backlog.md', 'config.yml' );
  my $git  = App::karr::Git->new( dir => $repo );

  local $ENV{PATH} = path_without_git();
  is( $git->is_tracked_under("$repo/tasks"), 1, 'tasks/ is still the project\'s' );
  is( $git->is_tracked_under("$repo/config.yml"), 1, 'and so is config.yml' );
  is( $git->is_tracked_under("$repo/elsewhere"), 0, 'an untracked path still answers false' );
};

subtest 'the git CLI answers when libgit2 declines the index' => sub {
  # The fallback, exercised the only way it can be reached: with the native
  # read failing. A Git::Native too old to have ->index at all fails the same
  # way, as a method that is not there.
  my $repo = repo_with( 'tasks/notes/backlog.md', 'config.yml' );
  my $git  = App::karr::Git->new( dir => $repo );

  my $trap     = repo_with('tasksfoo.txt');
  my $trap_git = App::karr::Git->new( dir => $trap );

  no warnings 'redefine';
  local *Git::Native::Repository::index = sub { die "index unreadable\n" };

  is( $git->is_tracked_under("$repo/tasks"), 1, 'tasks/ answers through the CLI' );
  is( $git->is_tracked_under("$repo/config.yml"), 1, 'as does the tracked file' );
  is( $git->is_tracked_under("$repo/elsewhere"), 0, 'an untracked path answers false' );
  is( $trap_git->is_tracked_under("$trap/tasks"), 0,
    'and the CLI walks into no prefix trap either' );
  like( $git->last_error, qr/index unreadable/,
    'with last_error carrying why the native read was abandoned' );
};

subtest 'neither route available answers false rather than dying' => sub {
  my $repo = repo_with('tasks/notes/backlog.md');
  my $git  = App::karr::Git->new( dir => $repo );

  no warnings 'redefine';
  local *Git::Native::Repository::index = sub { die "index unreadable\n" };
  local $ENV{PATH} = path_without_git();

  is( $git->is_tracked_under("$repo/tasks"), 0,
    'not-tracked-as-far-as-we-can-tell, the same answer an unopenable repo gets' );
};
}

##############################################################################
# t/114-tracked-under-path-origin.t
{
package P_114_tracked_under_path_origin;

# t/114-tracked-under-path-origin.t
#
# Tickets #113 and #114: one boundary, one contract. App::karr::Git resolves
# every path it hands git through _relative_to_root, which measures from the
# work tree root -- and is_tracked_under then asks that same string of two
# routes, the index natively and `git ls-files` as a fallback. The contract was
# never written down, so each route read it differently and the answer depended
# on which one happened to run:
#
#   #113  _run_git ran `git -C ->dir`, and a pathspec is resolved against the
#         process cwd. Construct this class on a subdirectory -- BoardDiscovery
#         never does, which is why nothing caught it -- and the fallback asked
#         about `subdir/tasks` while the caller asked about `tasks`. `git
#         ls-files` answers a pathspec that matches nothing with exit 0 and no
#         output, which reads back as "not tracked": a project that owns tasks/
#         would be told it does not.
#
#   #114  the root itself is `.`, a pathspec git understands but not a path the
#         index can hold -- entries are `tasks/a.md`, never `./tasks/a.md`, so
#         neither the exact path nor the `./` prefix matched and the native
#         route answered 0 for a repository full of tracked files.
#
# Agreement alone is not the assertion. Before the fix the two defects cancelled
# for a Git built on a subdirectory and asked about the root: native said 0
# because `.` misses the index, the CLI said 0 because it listed the (empty)
# subdirectory instead of the root, and they agreed on the wrong answer. So each
# case pins the truthful value too, cross-checked against is_tracked where the
# path is a file -- libgit2's status_for_path takes the same $rel and resolves
# it against the work tree by construction, which is the reference this boundary
# has to match.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use App::karr::Git;
use Git::Native;

# A repository tracking @files at the root, plus an empty, untracked
# sub/deeper/ to build App::karr::Git on.
sub repo_with {
  my (@files) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  for my $rel (@files) {
    my $file = path($repo)->child($rel);
    $file->parent->mkpath;
    $file->spew_utf8("project content\n");
    system( 'git', '-C', $repo, 'add', $rel ) == 0
      or BAIL_OUT("git add $rel failed");
  }
  if (@files) {
    system( 'git', '-C', $repo, 'commit', '-q', '-m', 'project content' ) == 0
      or BAIL_OUT('git commit failed');
  }
  path($repo)->child('sub/deeper')->mkpath;
  return $repo;
}

# is_tracked_under down each route in turn, from a Git built on $dir. The CLI
# route is only reachable with the native one refusing, which is how #113 hid:
# a wrong answer on a path taken exactly when something else is already wrong.
sub both_routes {
  my ( $dir, $path ) = @_;
  my $native = App::karr::Git->new( dir => $dir )->is_tracked_under($path);
  my $cli;
  {
    no warnings 'redefine';
    local *Git::Native::Repository::index = sub { die "index unreadable\n" };
    $cli = App::karr::Git->new( dir => $dir )->is_tracked_under($path);
  }
  return ( $native, $cli );
}

# $want is the truth about $path, and both routes have to arrive at it.
sub routes_agree {
  my ( $dir, $path, $want, $label ) = @_;
  my ( $native, $cli ) = both_routes( $dir, $path );
  is( $native, $want, "$label: native route" );
  is( $cli,    $want, "$label: CLI fallback" );
}

subtest 'a Git built on a subdirectory still answers about the root (#113)' => sub {
  my $repo = repo_with( 'tasks/notes/backlog.md', 'tasksfoo.txt' );

  for my $dir ( "$repo/sub", "$repo/sub/deeper" ) {
    ( my $where = $dir ) =~ s{\Q$repo\E/}{};

    routes_agree( $dir, "$repo/tasks", 1,
      "from $where, the project owns tasks/" );
    routes_agree( $dir, "$repo/tasks/notes/backlog.md", 1,
      "from $where, and the file nested under it" );
    routes_agree( $dir, "$repo/tasksfoo.txt", 1,
      "from $where, and a tracked file at the root" );

    routes_agree( $dir, "$repo/config.yml", 0,
      "from $where, an untracked path answers false" );

    # The #107 property has to survive the move off ->dir. The index is a
    # sorted list of strings and 'tasksfoo.txt' begins with 'tasksfoo', but
    # only the path question is being asked, from either origin.
    routes_agree( $dir, "$repo/tasksfoo", 0,
      "from $where, a string prefix of a tracked file is not a tracked path" );

    # is_tracked resolves the same $rel through libgit2's work-tree lookup, so
    # it was right from a subdirectory all along -- and is what the other two
    # now agree with.
    my $git = App::karr::Git->new( dir => $dir );
    is( $git->is_tracked("$repo/tasksfoo.txt"), 1,
      "from $where, is_tracked says the same about the tracked file" );
    is( $git->is_tracked("$repo/config.yml"), 0,
      "from $where, and about the untracked one" );
  }

  # A subdirectory that tracks nothing must not answer for the root's content
  # either -- the fix moves the origin, it does not widen the question.
  routes_agree( "$repo/sub", "$repo/sub", 0,
    'an untracked subdirectory answers false' );
};

subtest 'the work tree root itself (#114)' => sub {
  my $repo = repo_with( 'tasks/notes/backlog.md', 'tasksfoo.txt' );

  routes_agree( $repo, $repo, 1,
    'from the root, the root has tracked content under it' );

  # The case where #113 and #114 cancelled into a matching wrong answer.
  routes_agree( "$repo/sub", $repo, 1,
    'from a subdirectory, the root still has tracked content under it' );

  my $empty = repo_with();
  is( Git::Native->open_ext($empty)->index->entrycount, 0,
    'the control repository really has an empty index' );
  routes_agree( $empty, $empty, 0,
    'a repository tracking nothing answers false for its root' );
};
}

##############################################################################
# t/61-git-cli-fallback.t
{
package P_61_git_cli_fallback;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;

# TDD red step for Bug B (ticket #31): App::karr::Git does every remote op
# (push/pull/push_ref/pull_ref/fetch) purely natively via Git::Native/libgit2,
# which cannot honour ssh_config/ProxyCommand. The fix (not yet implemented)
# adds a private helper:
#
#   $self->_cli_transport($verb, $remote, $refspecs, %opt)
#
# which shells out to `git -C <dir> <verb> [--prune] <remote> @refspecs`,
# returns 1 on exit 0 (0 + last_error set to the CLI stderr otherwise), and
# is disabled unconditionally when $ENV{KARR_NO_CLI_FALLBACK} is set. It is
# meant to be called from the catch block of the five transport methods.
#
# None of this exists yet, so every subtest below is expected to fail with
# "Can't locate object method \"_cli_transport\" via package \"App::karr::Git\"".

# ---------------------------------------------------------------------
# Helper: bare "remote" repo + a working-copy repo with `origin` pointed at
# it.
# ---------------------------------------------------------------------
sub _make_bare_and_repo {
  my $bare = tempdir( CLEANUP => 1 );
  system("git init --bare '$bare' 2>/dev/null");

  my $repo = tempdir( CLEANUP => 1 );
  system("git init '$repo' 2>/dev/null");
  system("git -C '$repo' config user.email 'cli-fallback\@test.com'");
  system("git -C '$repo' config user.name 'CLI Fallback Test'");
  system("git -C '$repo' remote add origin '$bare'");
  # Need at least one commit for the default-branch push below to work.
  system("git -C '$repo' commit --allow-empty -m 'init' 2>/dev/null");
  my $branch = `git -C '$repo' rev-parse --abbrev-ref HEAD 2>/dev/null`;
  chomp $branch;
  system("git -C '$repo' push origin $branch 2>/dev/null");

  return ( $bare, $repo );
}

# ---------------------------------------------------------------------
# Subtest 1 (PRIMARY): _cli_transport, called directly, actually moves a
# refs/karr/* ref through a real bare remote (push from A, fetch into B).
# This is the deterministic proof that the CLI path really transports data,
# not just that it returns a truthy value.
# ---------------------------------------------------------------------
subtest 'PRIMARY: _cli_transport pushes and fetches refs/karr/* via a real bare remote' => sub {
  my ( $bare, $repo_a ) = _make_bare_and_repo();
  my $git_a = App::karr::Git->new( dir => $repo_a );

  my $task = App::karr::Task->new(
    id => 1, title => 'CLI push test', status => 'todo',
    priority => 'high', class => 'standard', body => 'Test body',
  );
  $git_a->save_task_ref($task);

  ok $git_a->_cli_transport(
    'push', 'origin', ['+refs/karr/*:refs/karr/*'], prune => 1,
  ), 'CLI push returns true';

  # Second working copy cloned from the same bare remote — proves the ref
  # really landed on the bare repo, not just that the call "succeeded".
  my $repo_b = tempdir( CLEANUP => 1 );
  system("git clone '$bare' '$repo_b' 2>/dev/null");
  system("git -C '$repo_b' config user.email 'b\@test.com'");
  system("git -C '$repo_b' config user.name 'Agent B'");
  my $git_b = App::karr::Git->new( dir => $repo_b );

  ok $git_b->_cli_transport(
    'fetch', 'origin', ['refs/karr/*:refs/karr/*'],
  ), 'CLI fetch returns true';

  my $fetched = $git_b->load_task_ref(1);
  ok $fetched, 'agent B can load the task ref transported by the CLI fallback';
  SKIP: {
    skip 'task ref did not transfer', 1 unless $fetched;
    is $fetched->title, 'CLI push test', 'fetched task has correct title';
  }
};

# ---------------------------------------------------------------------
# Subtest 2: broken remote -> _cli_transport must fail cleanly and record
# an error naming the CLI fallback (mirrors the t/35 block of t/56-sync-output-quiet.t).
# ---------------------------------------------------------------------
subtest 'negative: _cli_transport fails on a broken remote and records last_error' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'remote', 'add', 'origin', '/nonexistent/karr-bogus.git' );
  my $git = App::karr::Git->new( dir => $repo );

  ok !$git->_cli_transport(
    'push', 'origin', ['+refs/karr/*:refs/karr/*'], prune => 1,
  ), 'CLI push returns false on broken remote';

  like $git->last_error, qr/CLI fallback/, 'last_error names the CLI fallback';
};

# ---------------------------------------------------------------------
# Subtest 3: KARR_NO_CLI_FALLBACK is a hard kill-switch, even against a
# perfectly working remote.
# ---------------------------------------------------------------------
subtest 'opt-out: KARR_NO_CLI_FALLBACK disables the fallback even with a working remote' => sub {
  my ( $bare, $repo ) = _make_bare_and_repo();
  my $git = App::karr::Git->new( dir => $repo );

  local $ENV{KARR_NO_CLI_FALLBACK} = 1;

  ok !$git->_cli_transport(
    'push', 'origin', ['+refs/karr/*:refs/karr/*'], prune => 1,
  ), 'kill-switch disables the fallback (returns 0)';
};

# ---------------------------------------------------------------------
# Subtest 4 (SECONDARY, end-to-end catch-wiring): proves that
# App::karr::Git->push falls back to the CLI automatically when the native
# libgit2 transport throws, and that the fallback's ref really lands on the
# bare remote.
#
# Seam check performed before writing this: Git::Native::Remote (installed
# at .../perl5/Git/Native/Remote.pm, Git::Native 0.004) is a plain Moo
# class. `push` and `fetch` are ordinary named Perl subs in that package
# (they call out to Git::Libgit2::FFI internally, but the sub bodies
# themselves are regular Perl, not XS) and `Repository::remote()` blesses
# directly into Git::Native::Remote with no subclassing. That makes
# `local *Git::Native::Remote::push = sub { die ... }` a safe, standard
# glob-local override for the lifetime of this subtest — Perl restores the
# original sub on scope exit. So the seam is stable and this subtest is
# included.
# ---------------------------------------------------------------------
subtest 'SECONDARY: push() falls back to the CLI automatically when libgit2 throws' => sub {
  my ( $bare, $repo_a ) = _make_bare_and_repo();
  my $git_a = App::karr::Git->new( dir => $repo_a );

  my $task = App::karr::Task->new(
    id => 2, title => 'End to end fallback', status => 'todo',
    priority => 'high', class => 'standard', body => 'e2e body',
  );
  $git_a->save_task_ref($task);

  no warnings 'redefine';
  local *Git::Native::Remote::push = sub { die "forced libgit2 failure\n" };

  ok $git_a->push, 'push succeeds via CLI fallback after native transport throws';

  my $repo_b = tempdir( CLEANUP => 1 );
  system("git clone '$bare' '$repo_b' 2>/dev/null");
  my $git_b = App::karr::Git->new( dir => $repo_b );

  ok $git_b->pull, 'agent B pulls the ref that only the CLI fallback could have pushed';
  my $fetched = $git_b->load_task_ref(2);
  ok $fetched, 'ref landed on the bare remote via the CLI fallback path';
  SKIP: {
    skip 'task ref did not transfer', 1 unless $fetched;
    is $fetched->title, 'End to end fallback', 'fetched task title matches';
  }
};
}

##############################################################################
# t/376-ca-bundle.t
{
package P_376_ca_bundle;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );

use App::karr::Git;

# The Windows and macOS binaries carry a CA bundle as karr-cacert.pem on @INC
# (k363, k378), since their libgit2 finds no CA store for HTTPS. karr hands it
# to libgit2 only there, only when neither the user's environment nor git names
# a store of its own, and a failure to do so never ends karr. The library call
# is stood in for; that HTTPS then works is measured with a built binary.

my @ENV_NAMES = qw( SSL_CERT_FILE SSL_CERT_DIR GIT_SSL_CAINFO GIT_SSL_CAPATH );
local @ENV{@ENV_NAMES};
delete @ENV{@ENV_NAMES};

my $dir = tempdir( CLEANUP => 1 );
open my $fh, '>', "$dir/karr-cacert.pem" or die $!;
close $fh;

sub set_bundle {
  my (%arg) = @_;
  my @calls;
  local @ENV{@ENV_NAMES};
  delete @ENV{@ENV_NAMES};
  $ENV{$_} = $arg{env}{$_} for keys %{ $arg{env} || {} };
  local @INC = ( @INC, $arg{bundle} // 1 ? $dir : () );
  no warnings qw( redefine once );
  local *App::karr::Git::_run_git = sub {
    return { failure => $arg{no_git} ? 'start' : '', status => $arg{config} ? 0 : 1 << 8 };
  };
  local *Git::Libgit2::FFI::git_libgit2_opts_str_str = sub {
    push @calls, [@_];
    die "no such option\n" if $arg{die};
    return $arg{rc} // 0;
  };
  local *Git::Libgit2::GIT_OPT_SET_SSL_CERT_LOCATIONS = sub () { 12 };
  local $^O = $arg{os} // 'MSWin32';
  my $lived = eval { App::karr::Git->new( dir => '.' )->_set_ca_bundle; 1 };
  return ( $lived, \@calls );
}

sub calls { return ( set_bundle(@_) )[1] }

for my $os (qw( MSWin32 darwin )) {
  is_deeply calls( os => $os ), [ [ 12, "$dir/karr-cacert.pem", undef ] ], "$os: the bundle is set";
}
is_deeply calls( os => 'linux' ), [], 'Linux is left alone';
is_deeply calls( bundle => 0 ), [], 'no bundle packed, nothing set';

for my $name (@ENV_NAMES) {
  is_deeply calls( env => { $name => 'x' } ), [], "$name is the user's choice";
}
is_deeply calls( config => 1 ), [], 'a store in git config is the user\'s choice';
is scalar @{ calls( no_git => 1 ) }, 1, 'without git nothing is configured for it';

ok( ( set_bundle( rc => -1 ) )[0], 'a refused bundle does not end karr' );
ok( ( set_bundle( die => 1 ) )[0], 'nor does a library without the call' );

# What counts as a store in git's config, asked of the real git.
{
  local $ENV{GIT_CONFIG_NOSYSTEM} = 1;
  local $ENV{GIT_CONFIG_GLOBAL}   = "$dir/no-global";
  local $ENV{HOME}                = $dir;
  local $ENV{XDG_CONFIG_HOME}     = $dir;

  for my $case (
    [ 'http.sslVerify',                           0 ],
    [ 'http.sslCAInfo',                           1 ],
    [ 'http.sslCAPath',                           1 ],
    [ 'http.https://git.example.com/.sslCAInfo',  1 ],
    )
  {
    my ( $key, $named ) = @$case;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', $key, 'x' ) == 0 or die 'git config failed';
    is( App::karr::Git->new( dir => $repo )->_git_names_ca_store, $named, "$key => $named" );
  }
}
}

##############################################################################
# t/325-run-git-without-select.t
{
package P_325_run_git_without_select;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny;
use Time::HiRes qw( time );
use IO::Select;
use App::karr::Git;

# k325: _run_git drained the child's stdout and stderr with select() on the
# two open3 pipes. perlport: "select (Win32, VMS) Only implemented on
# sockets." There the call fails at once for a pipe, can_read comes back empty
# without waiting, the loop never reads a byte and spins until the deadline --
# so every CLI fallback, the board probe and the ls-files fallback reported a
# timeout for a git that had finished long ago, and with
# KARR_TRANSPORT_TIMEOUT=0 never returned at all.
#
# The output is collected in files now and the child is waited for, which
# needs nothing a platform lacks. What is pinned: the result is the same
# hash as before, in every outcome, and no select is involved in getting it.

SKIP: {
skip 'needs a POSIX shell for the stand-in git', 1 if $^O eq 'MSWin32';

sub repo {
    my $dir = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $dir );
    return App::karr::Git->new( dir => $dir );
}

# A stand-in `git` first on PATH, as a shell script.
sub with_fake_git {
    my ( $script, $code ) = @_;
    my $bin = tempdir( CLEANUP => 1 );
    my $git = path($bin)->child('git');
    $git->spew("#!/bin/sh\n$script\n");
    $git->chmod(0755);
    local $ENV{PATH} = "$bin:$ENV{PATH}";
    return $code->();
}

# select() the way Win32 answers it for a pipe: at once, and with nothing.
sub without_select {
    my ($code) = @_;
    no warnings 'redefine';
    local *IO::Select::can_read = sub { return };
    return $code->();
}

subtest 'stdout, stderr and the exit status come back' => sub {
    my $git = repo();
    my $run = without_select( sub {
        with_fake_git( 'echo to-stdout; echo to-stderr >&2; exit 3', sub {
            $git->_run_git( { timeout => 5 }, 'anything' );
        } );
    } );
    is $run->{failure}, '', 'the run is not reported as a timeout';
    ok $run->{ok}, 'it ran';
    is $run->{status} >> 8, 3, 'with its exit status';
    is $run->{out}, "to-stdout\n", 'its stdout';
    is $run->{err}, "to-stderr\n", 'and its stderr';
};

subtest 'a real git answers in the time git takes' => sub {
    my $git   = repo();
    my $began = time;
    my $run   = without_select( sub {
        $git->_run_git( { timeout => 30 }, 'rev-parse', '--git-dir' );
    } );
    my $took = time - $began;
    is $run->{failure}, '', 'no timeout';
    is $run->{status}, 0, 'exit 0';
    like $run->{out}, qr/\.git/, 'the answer is there';
    cmp_ok $took, '<', 10, 'long before the deadline' or diag "took ${took}s";
};

subtest 'more output than a pipe buffer holds, on both streams' => sub {
    my $git = repo();
    my $run = with_fake_git(
        'i=0; while [ $i -lt 3000 ]; do '
          . 'echo "out line $i ............................................"; '
          . 'echo "err line $i ............................................" >&2; '
          . 'i=$((i+1)); done',
        sub { $git->_run_git( { timeout => 30 }, 'anything' ) } );
    is $run->{failure}, '', 'neither stream blocks the other';
    is $run->{status}, 0, 'exit 0';
    like $run->{out}, qr/\Aout line 0 /, 'stdout from the start';
    like $run->{err}, qr/\Aerr line 0 /, 'stderr from the start';
    cmp_ok length $run->{out}, '>=', 65_536, 'at least the output limit of it';
    cmp_ok length $run->{out}, '<', 3000 * 58, 'and bounded';
};

subtest 'a git that stalls is killed at the deadline' => sub {
    my $git   = repo();
    my $began = time;
    my $run   = with_fake_git( 'echo "about to stall" >&2; exec sleep 30',
        sub { $git->_run_git( { timeout => 1 }, 'fetch' ) } );
    my $took = time - $began;
    is $run->{failure}, 'timeout', 'reported as a timeout';
    ok !$run->{ok}, 'and not as a run';
    is $run->{timeout}, 1, 'naming the budget';
    like $run->{err}, qr/about to stall/, 'with what it said before stalling';
    cmp_ok $took, '<', 10, 'and the caller is not kept waiting'
        or diag "took ${took}s";
};

subtest 'no git on PATH is a start failure' => sub {
    my $git = repo();
    local $ENV{PATH} = '';
    my $run = $git->_run_git( { timeout => 5 }, 'rev-parse' );
    is $run->{failure}, 'start', 'reported as a failure to start';
    ok length $run->{err}, 'with a reason';
};

subtest 'no limit means waiting, not spinning forever' => sub {
    my $git = repo();
    my $run = without_select( sub {
        with_fake_git( 'echo done', sub {
            local $SIG{ALRM} = sub { die "still running after 20s\n" };
            alarm 20;
            my $r = $git->_run_git( { timeout => 0 }, 'anything' );
            alarm 0;
            $r;
        } );
    } );
    is $run->{failure}, '', 'a timeout of 0 returns when git does';
    is $run->{out}, "done\n", 'with its output';
};
}
}

done_testing;
