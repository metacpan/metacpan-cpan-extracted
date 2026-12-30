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
# t/75-ref-cas-contention.t
{
package P_75_ref_cas_contention;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use Config;
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use POSIX ();
use Time::HiRes ();

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Lock;


# Both bugs under test are races, so a single-process call proves nothing:
# the old read-then-write code is perfectly correct when nothing else is
# running. These have to be real concurrent processes.
my $CONTENDERS = 12;

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0
        or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

# Fork $CONTENDERS children and have them enter the critical section at the
# same wall-clock instant. $body is called as ($n, $barrier): everything before
# $barrier->() is warm-up, and only what follows it races. Without that split
# the children queue up behind each other's first libgit2 call and the window
# never opens.
#
# Each child reports one line through a file; children never touch TAP.
sub race {
    my ( $body ) = @_;
    my $out   = path( tempdir( CLEANUP => 1 ) );
    my $start = Time::HiRes::time() + 0.4;

    my @pids;
    for my $n ( 1 .. $CONTENDERS ) {
        my $pid = fork;
        BAIL_OUT("fork failed: $!") unless defined $pid;
        if ( !$pid ) {
            my $line = eval {
                $body->( $n, sub {
                    my $left = $start - Time::HiRes::time();
                    Time::HiRes::sleep($left) if $left > 0;
                } );
            };
            $line = "died: $@" unless defined $line;
            $line =~ s/\s+/ /g;
            $out->child($n)->spew_utf8("$line\n");
            # _exit, not exit: a child that ran Test::More's END block would
            # print a second TAP stream into the parent's.
            POSIX::_exit(0);
        }
        push @pids, $pid;
    }
    waitpid $_, 0 for @pids;

    return map {
        my $file = $out->child($_);
        if ( $file->exists ) { my $l = $file->slurp_utf8; chomp $l; $l }
        else                 { "vanished without a result" }
    } 1 .. $CONTENDERS;
}

SKIP: {
skip 'fork is not available on this platform', 1 unless $Config{d_fork};

subtest 'parallel allocate_next_id never hands out the same id twice' => sub {
    my $repo = init_repo();
    # Warm libgit2 up in the parent so every child inherits it initialised and
    # the barrier is the only thing gating them.
    App::karr::Git->new( dir => $repo )->ref_exists('refs/karr/meta/next-id');

    my @lines = race( sub {
        my ( $n, $barrier ) = @_;
        my $store = App::karr::BoardStore->new(
            git => App::karr::Git->new( dir => $repo ) );
        $store->peek_next_id;
        $barrier->();
        return $store->allocate_next_id;
    } );

    my @ids = grep { /\A\d+\z/ } @lines;
    is scalar @ids, $CONTENDERS,
        "all $CONTENDERS allocations came back with an id"
        or diag join "\n", 'results:', @lines;

    my %seen;
    $seen{$_}++ for @ids;
    my @dupes = sort { $a <=> $b } grep { $seen{$_} > 1 } keys %seen;
    is_deeply \@dupes, [], 'no id was handed to two agents at once'
        or diag join "\n", "duplicated: @dupes", 'results:', @lines;

    is_deeply [ sort { $a <=> $b } @ids ], [ 1 .. $CONTENDERS ],
        'the ids handed out are exactly 1..N, with no gaps and no repeats';

    my $store = App::karr::BoardStore->new(
        git => App::karr::Git->new( dir => $repo ) );
    is $store->peek_next_id, $CONTENDERS + 1,
        'the counter ends up one past the last id it handed out';
};
}

SKIP: {
skip 'fork is not available on this platform', 1 unless $Config{d_fork};

subtest 'parallel Lock::acquire has exactly one winner' => sub {
    my $repo = init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    $git->ref_exists( App::karr::Lock->LOCK_ROOT . '1/lock' );

    my @lines = race( sub {
        my ( $n, $barrier ) = @_;
        my $lock = App::karr::Lock->new(
            git => App::karr::Git->new( dir => $repo ) );
        $lock->get(1);
        $barrier->();
        my ( $ok, $msg ) = $lock->acquire( 1, "agent-$n\@test.com" );
        return join ' ', ( $ok ? 'acquired' : 'denied' ), $n, $msg;
    } );

    my @acquired = grep { /\Aacquired / } @lines;
    my @denied   = grep { /\Adenied / } @lines;
    my @broken   = grep { !/\A(?:acquired|denied) / } @lines;

    is_deeply \@broken, [],
        'no contender died on a raw libgit2 error instead of getting an answer'
        or diag join "\n", 'results:', @lines;

    is scalar @acquired, 1, 'exactly one contender was told it acquired the lock'
        or diag join "\n", 'results:', @lines;

    is scalar @denied, $CONTENDERS - 1,
        'every other contender was cleanly denied'
        or diag join "\n", 'results:', @lines;

    is scalar( grep { /\Adenied \d+ locked by agent-\d+\@test\.com\z/ } @denied ),
        scalar @denied, 'each denial names the agent actually holding the lock';

    # The point of #46: three processes were told "acquired" while the ref could
    # only hold one of them. Comparing the ref against the set of self-declared
    # winners catches that even if the counts above were somehow satisfied.
    my $holder = $git->read_ref( App::karr::Lock->LOCK_ROOT . '1/lock' );
    is_deeply [$holder],
        [ map { my $n = ( split ' ', $_ )[1]; "agent-$n\@test.com" } @acquired ],
        'the lock ref holds exactly the one contender that was told it won';
};
}

subtest 'acquire keeps its single-process contract' => sub {
    my $repo = init_repo();
    my $lock = App::karr::Lock->new(
        git => App::karr::Git->new( dir => $repo ) );

    my ( $ok, $msg ) = $lock->acquire( 4, 'a@test.com' );
    ok $ok, 'an unheld lock is acquired';

    ( $ok, $msg ) = $lock->acquire( 4, 'a@test.com' );
    ok $ok, 'the holder may re-acquire its own lock';

    ( $ok, $msg ) = $lock->acquire( 4, 'b@test.com' );
    ok !$ok, 'another agent is refused';
    is $msg, 'locked by a@test.com', 'the refusal names the holder';

    $lock->release( 4, 'a@test.com' );
    ( $ok, $msg ) = $lock->acquire( 4, 'b@test.com' );
    ok $ok, 'the lock is available again after release';
};

subtest 'write_ref_cas only writes when the ref is where it was left' => sub {
    my $repo = init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    my $ref  = 'refs/karr/meta/cas-probe';

    is $git->write_ref_cas( $ref, "one\n", undef ), 1,
        'create-if-absent writes an absent ref';
    is $git->write_ref_cas( $ref, "two\n", undef ), 0,
        'create-if-absent is refused once the ref exists';
    is $git->read_ref($ref), 'one', 'the refused create did not land';

    my ( $oid, $value ) = $git->read_ref_with_oid($ref);
    like $oid, qr/\A[0-9a-f]{40}\z/, 'read_ref_with_oid returns the target OID';
    is $value, 'one', '...together with the content of that same commit';

    is $git->write_ref_cas( $ref, "three\n", $oid ), 1,
        'an update guarded by the current OID lands';
    is $git->write_ref_cas( $ref, "four\n", $oid ), 0,
        'the same guard a second time is refused';
    is $git->read_ref($ref), 'three', 'the stale update did not land';

    my $before = $git->pending_writes;
    is $git->write_ref_cas( $ref, "five\n", 'dead' x 10 ), 0,
        'a guard that never matched is refused';
    is $git->pending_writes, $before,
        'a refused write is not counted as a pending write';

    is_deeply [ $git->read_ref_with_oid('refs/karr/meta/absent') ], [ undef, '' ],
        'an absent ref reads back as (undef, empty)';
};
}

##############################################################################
# t/75b-ref-cas-deadline.t
{
package P_75b_ref_cas_deadline;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Time::HiRes ();

use App::karr::Git;

# The retry budget of a contended ref write is time, not a count: a writer
# that holds a ref's lock on a loaded host can be descheduled for tens of
# milliseconds, and a fixed number of short attempts then runs out while the
# ref is not wedged at all. These tests slow every attempt down by hand, so
# they do not depend on the host being busy.

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    return $repo;
}

subtest 'slow attempts that lose the race still succeed within the deadline' => sub {
    my $git   = App::karr::Git->new( dir => init_repo() );
    my $tries = 0;
    # This is about count versus time, not about the default: a deadline it
    # cannot reach keeps a loaded host from flaking it.
    local $App::karr::Git::CAS_DEADLINE = 60;
    my $got   = eval {
        $git->retry_contended( 'a slow thing', sub {
            $tries++;
            Time::HiRes::sleep(0.02);    # a descheduled writer
            return $tries >= 40 ? 'done' : ();
        } );
    };
    is $got, 'done', '40 slow lost races in a row still end in a commit'
        or diag $@;
    is $tries, 40, 'it kept trying past 32 attempts';
};

cmp_ok $App::karr::Git::CAS_DEADLINE, '>=', 2,
    'the default deadline is a few seconds';

subtest 'a ref that never frees up gives up inside the deadline' => sub {
    my $git = App::karr::Git->new( dir => init_repo() );
    local $App::karr::Git::CAS_DEADLINE = 0.5;
    my $tries = 0;
    my $t0    = Time::HiRes::time();
    my $ok    = eval {
        $git->retry_contended( 'a wedged thing', sub { $tries++; return () } );
        1;
    };
    my $took = Time::HiRes::time() - $t0;
    ok !$ok, 'it dies';
    like $@, qr/gave up updating a wedged thing after \d+ attempts/,
        'with the gave-up message';
    cmp_ok $took, '>=', 0.4, 'not before the deadline';
    cmp_ok $took, '<', 2, 'and not long after it';
};

subtest 'a real lock file on the ref wedges the write, and it gives up in time' => sub {
    my $repo = init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    my $ref  = 'refs/karr/meta/test-wedge';
    $git->write_ref( $ref, 'one' );
    path( $repo, '.git', "$ref.lock" )->spew('held');

    local $App::karr::Git::CAS_DEADLINE = 0.5;
    my $t0   = Time::HiRes::time();
    my $ok   = eval { $git->write_ref( $ref, 'two' ); 1 };
    my $took = Time::HiRes::time() - $t0;
    ok !$ok, 'the write dies while the lock never goes away';
    like $@, qr/gave up/, 'with the gave-up message';
    cmp_ok $took, '<', 3, 'within seconds';
};
}

##############################################################################
# t/156-activity-log-cas.t
{
package P_156_activity_log_cas;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use Config;
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use POSIX ();
use Time::HiRes ();

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::ActivityLog;


# Ticket #156: ActivityLog::log_entry did a read-modify-write on the log ref
# with no CAS guard. Two processes that took the same identity ref would
# both read the same existing content, both append their own line, and both
# write the result -- the loser overwrites the winner's entry, and the log
# loses a record of something the task itself already happened. The bug is
# only visible under concurrent writers, so this test has to fork.
my $CONTENDERS = 12;

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0
        or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or BAIL_OUT('git config failed');
    # The board has to be initialised before any log entry has a ref to land
    # in -- log_entry writes to refs/karr/log/<role>/<encoded_email>, and an
    # empty repo has no committed yet.
    my $git = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );
    return $repo;
}

# Fork $CONTENDERS children and have them enter the critical section at the
# same wall-clock instant. $body is called as ($n, $barrier); everything before
# $barrier->() is warm-up, and only what follows it races. Without that split
# the children queue up behind each other's first libgit2 call and the
# contention window never opens.
#
# Each child reports one line through a file; children never touch TAP.
sub race {
    my ( $body ) = @_;
    my $out   = path( tempdir( CLEANUP => 1 ) );
    my $start = Time::HiRes::time() + 0.4;

    my @pids;
    for my $n ( 1 .. $CONTENDERS ) {
        my $pid = fork;
        BAIL_OUT("fork failed: $!") unless defined $pid;
        if ( !$pid ) {
            my $line = eval {
                $body->( $n, sub {
                    my $left = $start - Time::HiRes::time();
                    Time::HiRes::sleep($left) if $left > 0;
                } );
            };
            $line = "died: $@" unless defined $line;
            $line =~ s/\s+/ /g;
            $out->child($n)->spew_utf8("$line\n");
            # _exit, not exit: a child that ran Test::More's END block would
            # print a second TAP stream into the parent's.
            POSIX::_exit(0);
        }
        push @pids, $pid;
    }
    waitpid $_, 0 for @pids;

    return map {
        my $file = $out->child($_);
        if ( $file->exists ) { my $l = $file->slurp_utf8; chomp $l; $l }
        else                 { "vanished without a result" }
    } 1 .. $CONTENDERS;
}

SKIP: {
skip 'fork is not available on this platform', 1 unless $Config{d_fork};

subtest 'parallel log_entry keeps every entry' => sub {
    my $repo = init_repo();
    # Warm libgit2 up in the parent so every child inherits it initialised
    # and the barrier is the only thing gating them.
    App::karr::Git->new( dir => $repo )->ref_exists('refs/karr/meta/next-id');

    my @lines = race( sub {
        my ( $n, $barrier ) = @_;
        my $log = App::karr::ActivityLog->new(
            git => App::karr::Git->new( dir => $repo ) );
        $barrier->();
        my $ok = $log->log_entry(
            agent   => "agent-$n",
            action  => 'create',
            task_id => $n,
            detail  => 'backlog',
        );
        return $ok ? "logged $n" : "lost $n";
    } );

    my @logged = grep { /\Alogged \d+\z/ } @lines;
    my @lost   = grep { /\Alost \d+\z/ } @lines;
    my @broken = grep { !/\A(?:logged|lost) \d+\z/ } @lines;

    is_deeply \@broken, [],
        'no contender died on a raw libgit2 error instead of getting an answer'
        or diag join "\n", 'results:', @lines;

    is scalar @lost, 0,
        'no log_entry reported a lost write'
        or diag join "\n", 'results:', @lines;

    is scalar @logged, $CONTENDERS,
        "all $CONTENDERS log_entry calls returned success"
        or diag join "\n", 'results:', @lines;

    # The actual ticket #156 failure: only one entry in the ref after N
    # writers, because every loser overwrote the winner's append.
    my $git = App::karr::Git->new( dir => $repo );
    my $log = App::karr::ActivityLog->new( git => $git );
    my @entries = $log->entries;
    is scalar @entries, $CONTENDERS,
        'the log ref holds every entry its writers thought they appended'
        or diag join "\n", 'stored entries:', map { $_->{action} . ' ' . $_->{task_id} } @entries;

    my %seen;
    $seen{$_->{task_id}}++ for @entries;
    my @dupes = sort { $a <=> $b } grep { $seen{$_} > 1 } keys %seen;
    is_deeply \@dupes, [],
        'no entry was written twice by a retry loop'
        or diag join "\n", "duplicated: @dupes";

    is_deeply [ sort { $a <=> $b } map { $_->{task_id} } @entries ],
        [ 1 .. $CONTENDERS ],
        'every task_id 1..N appears exactly once';
};
}

subtest 'log_entry keeps its single-process contract' => sub {
    # The CAS guard should be invisible to the single-writer case -- nobody
    # ever sees a "lost write" because no one was racing to win.
    my $repo = init_repo();
    my $log = App::karr::ActivityLog->new(
        git => App::karr::Git->new( dir => $repo ) );

    ok $log->log_entry( agent => 'alpha', action => 'edit',   task_id => 1, detail => 'backlog'  ),
        'the first entry writes';
    ok $log->log_entry( agent => 'alpha', action => 'move',   task_id => 1, detail => 'in-progress' ),
        'the second entry writes';
    ok $log->log_entry( agent => 'alpha', action => 'edit',   task_id => 1, detail => 'in-progress' ),
        'the third entry writes';

    my @entries = $log->entries;
    is scalar @entries, 3, 'all three entries land in the ref';
    is_deeply [ map { $_->{action} } @entries ], [ 'edit', 'move', 'edit' ],
        'the entries come back in the order they were appended';
};
}

done_testing;
