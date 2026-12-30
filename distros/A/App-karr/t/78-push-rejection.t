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

# A push the remote refuses, from a command and from the insurance push.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 78-push-rejection.t
# =========================================================================
{
    package K402::T78;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestClosures qw( closures_kill_perl require_native_transport );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Time::HiRes ();
use App::karr::Git;
use App::karr::Task;
use App::karr::Role::SyncLifecycle;
use Git::Native::Remote;
use Git::Native::Remote::Result;

# Ticket #84: a push whose refs the server refused was reported as a completed
# sync. libgit2 returns 0 from git_remote_push even when every single ref was
# rejected -- a pre-receive hook, a protected ref, a non-ff on a non-forced
# refspec -- so the per-ref status exists only in the
# Git::Native::Remote::Result 0.004 hands back, and karr threw that away. The
# board then diverged from the remote with no signal at all.
#
# Note on how this is tested: libgit2's *local* transport (a file-path remote)
# bypasses a bare repo's pre-receive hook entirely -- verified while writing
# this: the hook exits 1 and the refs land on the remote anyway. So a file-path
# remote cannot produce a native server rejection, and the native half is
# covered two ways instead: with the Result handed back directly (deterministic,
# always runs), and end to end over `git daemon`, which does run receive-pack
# and its hooks (skipped where no daemon can be started). The CLI fallback runs
# the real git binary against a file-path remote, where the hook does fire.

my $DAEMON_PID;
END { kill 'TERM', $DAEMON_PID if $DAEMON_PID }

sub task {
    my ( $id, $title ) = @_;
    return App::karr::Task->new(
        id => $id, title => $title, status => 'todo',
        priority => 'high', class => 'standard', body => '',
    );
}

# A bare origin whose pre-receive hook declines everything, plus a clone with a
# board written into refs/karr/* and nothing pushed yet.
sub protected_remote {
    my (%opt) = @_;
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    if ( $opt{hook} ) {
        my $hook = path("$work/origin.git/hooks/pre-receive");
        $hook->spew("#!/bin/sh\necho 'board is protected' >&2\nexit 1\n");
        chmod 0755, "$hook";
    }
    system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    my $git = App::karr::Git->new( dir => "$work/a" );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task( 1, 'One' ) );
    return ( $work, $git );
}

sub origin_refs {
    my ($work) = @_;
    my @refs =
      `git -C '$work/origin.git' for-each-ref --format='%(refname)' 'refs/karr/'`;
    chomp @refs;
    return [ sort @refs ];
}

# ---------------------------------------------------------------------
# The native contract, taken straight off the Result: libgit2 said "fine"
# (no exception, rc 0) and the Result says two refs were refused.
#
# The native route: since k322 the board push goes out through the git CLI
# first (only the CLI makes the remote check what this clone expects it to
# hold) and through libgit2 when no git binary can be started.
# KARR_NO_CLI_FALLBACK pins the libgit2 route these Results belong to.
# ---------------------------------------------------------------------
subtest 'native: a Result with rejections fails the push and names every ref' => sub {
    my ( $work, $git ) = protected_remote();
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;   # see the native route note above

    my $rv = do {
        no warnings 'redefine';
        local *Git::Native::Remote::push = sub {
            return Git::Native::Remote::Result->new(
                updated  => [],
                rejected => [
                    { ref => 'refs/karr/config', reason => 'pre-receive hook declined' },
                    { ref => 'refs/karr/tasks/1/data', reason => 'protected ref' },
                ],
            );
        };
        $git->push;
    };

    ok !$rv, 'push reports failure instead of announcing a sync that never happened';
    like $git->last_error, qr/rejected all 2 refs/,
        'last_error says how many refs the remote refused';
    like $git->last_error, qr{refs/karr/config: pre-receive hook declined},
        'and names the first ref with the reason the server gave';
    like $git->last_error, qr{refs/karr/tasks/1/data: protected ref},
        'and the second one with its own reason, not a shared generic one';
    is_deeply [ map { $_->{ref} } @{ $git->push_rejections } ],
        [ 'refs/karr/config', 'refs/karr/tasks/1/data' ],
        'push_rejections carries the per-ref outcomes to the caller';

    # A rejection is the server's answer, not a broken connection, so it must
    # not be retried through the CLI fallback. The origin here is a perfectly
    # working bare repo without a hook: had the fallback run, the refs would
    # have landed.
    is_deeply origin_refs($work), [],
        'no CLI fallback after a rejection -- the far side already answered';
};

subtest 'native: a partial rejection is still a failed push' => sub {
    my ( $work, $git ) = protected_remote();
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;   # see the native route note above

    my $rv = do {
        no warnings 'redefine';
        local *Git::Native::Remote::push = sub {
            return Git::Native::Remote::Result->new(
                updated  => [ { ref => 'refs/karr/config', reason => '' } ],
                rejected => [ { ref => 'refs/karr/tasks/1/data', reason => 'non-fast-forward' } ],
            );
        };
        $git->push;
    };

    ok !$rv, 'one refused ref out of two is a failure, not a partial success';
    like $git->last_error, qr/rejected 1 of 2 refs/,
        'the message says how much of the push got through';
};

subtest 'native: a clean Result still succeeds, and clears earlier rejections' => sub {
    my ( $work, $git ) = protected_remote();
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;   # see the native route note above

    my $rejected = do {
        no warnings 'redefine';
        local *Git::Native::Remote::push = sub {
            return Git::Native::Remote::Result->new( updated => [],
                rejected => [ { ref => 'refs/karr/config', reason => 'nope' } ] );
        };
        $git->push;
    };
    ok !$rejected, 'the rejected push failed';
    ok @{ $git->push_rejections }, 'and left its rejections behind';

    SKIP: {
        skip $TestClosures::NO_CLOSURES, 3 if closures_kill_perl();
        ok $git->push, 'the next push, which the remote accepts, succeeds';
        is_deeply $git->push_rejections, [],
            'push_rejections is per-push state, not sticky';
        is_deeply origin_refs($work),
            [ 'refs/karr/config', 'refs/karr/tasks/1/data' ],
            'and the refs really reached the remote';
    }
};

subtest 'native: a rejected push does not update the tracking mirror' => sub {
    my ( $work, $git ) = protected_remote();
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;   # see the native route note above

    do {
        no warnings 'redefine';
        local *Git::Native::Remote::push = sub {
            return Git::Native::Remote::Result->new( updated => [],
                rejected => [ { ref => 'refs/karr/config', reason => 'nope' } ] );
        };
        $git->push;
    };

    is_deeply [ $git->list_refs('refs/karr-remote/') ], [],
        'the mirror still says the remote never saw this board';
};

# ---------------------------------------------------------------------
# The fallback transport, end to end against a real pre-receive hook. The
# CLI already exited non-zero here before the fix; what it did not do was
# report which ref was refused and why in karr's own words.
# ---------------------------------------------------------------------
subtest 'CLI fallback: a real pre-receive rejection fails with per-ref reasons' => sub {
    my ( $work, $git ) = protected_remote( hook => 1 );

    my $rv = do {
        no warnings 'redefine';
        local *Git::Native::Remote::push =
            sub { die "forced libgit2 push failure\n" };
        $git->push;
    };

    ok !$rv, 'the CLI fallback reports the failure';
    like $git->last_error, qr/rejected all 2 refs/,
        'with the same wording the native transport uses';
    like $git->last_error, qr{refs/karr/config: pre-receive hook declined},
        'naming the ref and the reason the server gave';
    like $git->last_error, qr{refs/karr/tasks/1/data: pre-receive hook declined},
        'for every rejected ref';
    is_deeply [ map { $_->{ref} } @{ $git->push_rejections } ],
        [ 'refs/karr/config', 'refs/karr/tasks/1/data' ],
        'push_rejections is filled on this transport too';
    is_deeply origin_refs($work), [], 'and the remote really is empty';
};

subtest 'CLI fallback: a transport failure is still reported as one' => sub {
    my ( $work, $git ) = protected_remote();
    system( 'git', '-C', "$work/a", 'remote', 'set-url', '--push', 'origin',
        '/nonexistent-karr-remote.git' );

    my $rv = do {
        no warnings 'redefine';
        local *Git::Native::Remote::push =
            sub { die "forced libgit2 push failure\n" };
        $git->push;
    };

    ok !$rv, 'a broken remote fails';
    # The board push runs the CLI first since k322, so its failure is
    # reported in the CLI's own words rather than as a fallback's.
    like $git->last_error, qr/git push failed/,
        'and is not dressed up as a per-ref rejection';
    is_deeply $git->push_rejections, [],
        'push_rejections stays empty when no ref was individually refused';
};

# ---------------------------------------------------------------------
# sync_after: a refusal is final, so it is not retried three times.
# ---------------------------------------------------------------------
{
    package RejectingGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull { 1 }
    sub push { my ($self) = @_; $self->{pushes}++; return 0 }
    sub push_rejections {
        [ { ref => 'refs/karr/tasks/1/data', reason => 'pre-receive hook declined' } ]
    }
    sub last_error {
        "the remote 'origin' rejected all 1 ref:\n"
      . "    refs/karr/tasks/1/data: pre-receive hook declined"
    }
    sub pushes { $_[0]{pushes} }
}

{
    package FlakyGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull { 1 }
    sub push { my ($self) = @_; return ++$self->{pushes} >= 3 ? 1 : 0 }
    sub push_rejections { [] }
    sub last_error { 'connection reset' }
    sub pushes { $_[0]{pushes} }
}

{
    package RejectBoard;
    use Moo;
    use MooX::Options;
    with 'App::karr::Role::SyncLifecycle';
    has git => ( is => 'ro', required => 1 );
}

sub capture_stderr {
    my ($code) = @_;
    my ( $buf, $err ) = ( '', undef );
    {
        local *STDERR;
        open STDERR, '>', \$buf or die "cannot redirect STDERR: $!";
        $err = do { local $@; eval { $code->(); 1 } ? undef : $@ };
    }
    return ( $buf, $err );
}

subtest 'sync_after: a rejected push is reported once, not retried three times' => sub {
    my $git = RejectingGit->new;
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = RejectBoard->new( git => $git );
        $board->sync_before;
        $board->sync_after;
    } );

    is $git->pushes, 1, 'the refusal is taken as the answer it is';
    like $err, qr/Push rejected by the remote/, 'and the command fails loudly';
    like $err, qr/Saved in this clone, not on the remote/,
        'and says where the change is, and where it is not';
    unlike $err, qr/Local refs are intact/, 'without the reassurance that hid the missing remote copy';
    like $stderr, qr{refs/karr/tasks/1/data: pre-receive hook declined},
        'the per-ref reason reaches the user, not just a generic failure';
    unlike $stderr, qr/Push retry/, 'no pointless retry announcements';
};

subtest 'sync_after: an ordinary transport failure is still retried' => sub {
    my $git = FlakyGit->new;
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = RejectBoard->new( git => $git );
        $board->sync_before;
        $board->sync_after;
    } );

    is $err, undef, 'the third attempt succeeds';
    is $git->pushes, 3, 'the retry loop is untouched for non-rejection failures';
};

# A rejection message is one line per refused ref, so printing it once per
# attempt buries the thing worth reading. Repeats of the identical error are
# dropped; a different one on a later attempt is not.
{
    package RepeatingGit;
    sub new { bless {}, shift }
    sub pull { 0 }
    sub push { 0 }
    sub push_rejections { [] }
    sub last_error {
        "the remote 'origin' rejected all 1 ref:\n"
      . "    refs/karr/tasks/1/data: DISTINCTIVE-REASON"
    }
}

{
    package ChangingGit;
    sub new { bless { n => 0 }, shift }
    sub pull { 0 }
    sub push { 0 }
    sub push_rejections { [] }
    sub last_error { my ($self) = @_; 'ERROR-NUMBER-' . ++$self->{n} }
}

sub count_of {
    my ( $text, $needle ) = @_;
    my $n = 0;
    $n++ while $text =~ /\Q$needle\E/g;
    return $n;
}

subtest 'the same failure three times over is reported once, not three times' => sub {
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = RejectBoard->new( git => RepeatingGit->new );
        $board->sync_before;
    } );

    like $err, qr/Pull failed after 3 attempts/, 'the pull still fails loudly';
    is count_of( $stderr, 'DISTINCTIVE-REASON' ), 1,
        'the per-ref reason is on STDERR exactly once, not once per attempt';
    like $stderr, qr/Pull retry 2 of 3/,
        'the retries are still announced, so the wait is not unexplained';
};

subtest 'a failure that changes between attempts is reported each time' => sub {
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = RejectBoard->new( git => ChangingGit->new );
        $board->sync_before;
    } );

    like $stderr, qr/ERROR-NUMBER-1/, 'the first cause is shown';
    like $stderr, qr/ERROR-NUMBER-2/, 'and so is a different one after it';
    like $stderr, qr/ERROR-NUMBER-3/, 'deduplication never hides new information';
};

# ---------------------------------------------------------------------
# The native transport end to end, against a server that really runs
# receive-pack. This is the only setup that produces a genuine libgit2
# push rejection; it needs a `git daemon` on a loopback port.
# ---------------------------------------------------------------------
sub start_daemon {
    my ($work) = @_;
    for ( 1 .. 5 ) {
        my $port = 20000 + int rand 20000;
        # No fork on MSWin32, and a signal sent to the pseudo-process perl
        # gives instead takes the test down with it: start git there as a
        # process of its own (k328).
        my $pid = $^O eq 'MSWin32'
            ? system( 1, 'git', 'daemon', '--export-all', '--enable=receive-pack',
                "--base-path=$work", "--port=$port", $work )
            : fork();
        return () unless defined $pid;
        if ( !$pid ) {
            open STDOUT, '>',  "$work/daemon.log";
            open STDERR, '>>', "$work/daemon.log";
            exec( 'git', 'daemon', '--export-all', '--enable=receive-pack',
                "--base-path=$work", "--port=$port", $work );
            exit 1;
        }
        for ( 1 .. 25 ) {
            Time::HiRes::sleep(0.1);
            system("git ls-remote 'git://127.0.0.1:$port/origin.git' >/dev/null 2>&1");
            return ( $pid, $port ) if $? == 0;
        }
        kill 'TERM', $pid;
        waitpid $pid, 0;
    }
    return ();
}

subtest 'native, end to end: a real receive-pack rejection fails the push' => sub {
    require_native_transport();
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my $hook = path("$work/origin.git/hooks/pre-receive");
    $hook->spew("#!/bin/sh\necho 'board is protected' >&2\nexit 1\n");
    chmod 0755, "$hook";
    path("$work/origin.git/git-daemon-export-ok")->spew('');

    my ( $pid, $port ) = start_daemon($work);
    plan skip_all => 'no git daemon on a loopback port here' unless $pid;
    $DAEMON_PID = $pid;

    system("git clone -q 'git://127.0.0.1:$port/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    my $git = App::karr::Git->new( dir => "$work/a" );
    $git->save_task_ref( task( 1, 'One' ) );

    # Native only: no fallback may paper over what libgit2 reports.
    my $rv = do {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        $git->push;
    };

    ok !$rv, 'libgit2 returned 0, the server said no, and karr reports the no';
    like $git->last_error, qr{refs/karr/tasks/1/data: pre-receive hook declined},
        'with the reason receive-pack sent back';
    is_deeply origin_refs($work), [], 'and nothing reached the remote';

    kill 'TERM', $pid;
    waitpid $pid, 0;
    undef $DAEMON_PID;
};
}

# =========================================================================
# 93-syncguard-push-rejection.t
# =========================================================================
{
    package K402::T93;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;

use TestKarr qw( run_karr run_karr_subproc );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Time::HiRes ();
use App::karr::Git;
use App::karr::SyncGuard;

# Ticket #96: App::karr::SyncGuard has its own push path -- the insurance push,
# drained from bin/karr's END block (#37) -- and it never got #84's treatment.
#
# #84 taught `karr push` to read Git::Native::Remote::Result and fail on a
# non-empty ->rejected, and taught App::karr::Role::SyncLifecycle to stop
# retrying a refusal: the server was reached and gave its answer. The guard
# still made three attempts at a push the far side had already declined, a
# second apart, and then always ended with the same generic advice -- "Local
# refs are intact. Run 'karr sync'..." -- which after a refusal points at a
# command that will be refused identically.
#
# So the one path that runs when a command has already died was the one that
# reported the least. It has to consume the same contract on both transports.

# The rejection contract as App::karr::Git answers it: push returns false and
# push_rejections carries the per-ref outcomes.
{
    package GuardRejectingGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull { 1 }
    sub push { my ($self) = @_; $self->{pushes}++; return 0 }
    sub push_rejections {
        [ { ref => 'refs/karr/tasks/1/data', reason => 'pre-receive hook declined' } ]
    }
    sub last_error {
        "the remote 'origin' rejected all 1 ref:\n"
      . "    refs/karr/tasks/1/data: pre-receive hook declined"
    }
    sub pushes { $_[0]{pushes} }
}

# Reached, but nothing individually refused: a lost connection. Still retried.
{
    package UnreachableGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull { 1 }
    sub push { my ($self) = @_; $self->{pushes}++; return 0 }
    sub push_rejections { [] }
    sub last_error { 'connection reset by peer' }
    sub pushes { $_[0]{pushes} }
}

# A git object from before push_rejections existed, which the guard must not
# blow up on -- the sync tests drive it with duck-typed objects like this.
{
    package OldGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull { 1 }
    sub push { my ($self) = @_; $self->{pushes}++; return 0 }
    sub last_error { 'some old failure' }
    sub pushes { $_[0]{pushes} }
}

sub capture_stderr {
    my ($code) = @_;
    my ( $buf, $err ) = ( '', undef );
    {
        local *STDERR;
        open STDERR, '>', \$buf or die "cannot redirect STDERR: $!";
        $err = do { local $@; eval { $code->(); 1 } ? undef : $@ };
    }
    return ( $buf, $err );
}

subtest 'the insurance push does not retry a refusal' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = GuardRejectingGit->new;
    # Held in a lexical on purpose: the registry keeps only a weak reference, so
    # a guard created in void context is reaped -- and pushes -- immediately.
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    my ( $stderr, $err ) =
        capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $err, undef, 'the flush never dies';
    is $git->pushes, 1,
        'the refusal is taken as the answer it is, not attempted three times';
    unlike $stderr, qr/Push retry/, 'and no retry is announced';
};

subtest 'it says what the remote refused instead of advising a retry' => sub {
    local $App::karr::Git::WRITES = 1;
    my $guard = App::karr::SyncGuard->new( git => GuardRejectingGit->new, quiet => 1 );

    my ($stderr) = capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    like $stderr, qr/Push rejected by the remote/,
        'the failure is named for what it is';
    like $stderr, qr{refs/karr/tasks/1/data: pre-receive hook declined},
        'the per-ref reason reaches the user';
    like $stderr, qr/Saved in this clone, not on the remote/,
        'karr still says where the change is, and where it is not';
    unlike $stderr, qr/Local refs are intact/, 'without the reassurance that hid the missing remote copy';
    like $stderr, qr/would only be refused again/,
        'and says why retrying is not the answer';
    unlike $stderr, qr/Run 'karr sync' to retry/,
        'so it does not send the user at a command that fails identically';
    unlike $stderr, qr/Push failed after 3 attempts/,
        'and does not claim three attempts it never made';
};

subtest 'an ordinary transport failure is still retried, and still advised' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = UnreachableGit->new;
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    my ($stderr) = capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $git->pushes, 3, 'the retry loop is untouched where retrying can work';
    like $stderr, qr/Push failed after 3 attempts/, 'reported as before';
    like $stderr, qr/Run 'karr sync' to retry/,
        'with the advice that is still true here';
    unlike $stderr, qr/Push rejected by the remote/,
        'a lost connection is not dressed up as a refusal';
};

subtest 'a git without push_rejections still behaves as it always did' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = OldGit->new;
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    my ( $stderr, $err ) =
        capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $err, undef, 'no exception on an object that cannot answer the question';
    is $git->pushes, 3, 'and it takes the retry path';
    like $stderr, qr/Push failed after 3 attempts/, 'with the generic report';
};

subtest 'the same holds when the guard is released by scope exit' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = GuardRejectingGit->new;

    # Not the END-block flush this time: DESTROY on an ordinary scope exit,
    # which is the embedder's path. Both share _insurance_push, and both have to
    # stop at the refusal.
    my ($stderr) = capture_stderr( sub {
        my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );
        undef $guard;
    } );

    is $git->pushes, 1, 'one attempt from DESTROY too';
    like $stderr, qr/Push rejected by the remote/, 'with the same report';
};

subtest 'a rejection still leaves the guard spent' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = GuardRejectingGit->new;
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    capture_stderr( sub { App::karr::SyncGuard->flush_armed } );
    capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $git->pushes, 1,
        'the insurance fires once per guard, refusal or not';
};

# --- end to end, against a server that really refuses ------------------------
#
# libgit2's local transport bypasses a bare repo's pre-receive hook entirely, so
# a file-path remote cannot produce a real rejection. `git daemon` runs
# receive-pack and its hooks, which is what makes this a genuine test of the
# whole path: a command that writes refs, dies, and hits the END-block flush
# against a remote that says no.

my $DAEMON_PID;
END { kill 'TERM', $DAEMON_PID if $DAEMON_PID }

# The first block's: one loopback `git daemon` starter for both.
BEGIN { *start_daemon = \&K402::T78::start_daemon }

subtest 'end to end: a command that dies into a refused push says so' => sub {
    # k358: git-daemon under Git for Windows does not take the push ("unable to
    # set SO_KEEPALIVE on socket", then the push times out); a limit of the
    # daemon there, not something karr does.
    plan skip_all => 'git daemon does not accept pushes on MSWin32' if $^O eq 'MSWin32';
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    path("$work/origin.git/git-daemon-export-ok")->spew('');

    my ( $pid, $port ) = start_daemon($work);
    plan skip_all => 'no git daemon on a loopback port here' unless $pid;
    $DAEMON_PID = $pid;

    system("git clone -q 'git://127.0.0.1:$port/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    # k358: a setup step that fails says what it saw -- the Windows smoke run
    # reported only "got 1" here, with the command's own reason nowhere.
    my $init = run_karr( "$work/a", 'init', '--name', 'Demo' );
    is $init->{exit}, 0, 'setup: the board is created and pushed'
        or diag "stdout: $init->{stdout}\nstderr: $init->{stderr}";
    my $create = run_karr( "$work/a", 'create', 'task one' );
    is $create->{exit}, 0, 'setup: and carries a task'
        or diag "stdout: $create->{stdout}\nstderr: $create->{stderr}";

    # Only now does the server start refusing.
    my $hook = path("$work/origin.git/hooks/pre-receive");
    $hook->spew("#!/bin/sh\necho 'board is protected' >&2\nexit 1\n");
    chmod 0755, "$hook";

    # Writes task 1, then dies on the missing 999 -- so the push happens from
    # the END-block flush, with no sync_after ever reached. The END block is
    # bin/karr's, so this one run is a real process.
    my $r = run_karr_subproc( "$work/a", 'move', '1,999', 'in-progress',
        '--claim', 'flush-agent' );

    is $r->{exit}, 1, 'the command still fails on its own error';
    like $r->{stderr}, qr/Task 999 not found/,
        'and that error still reaches the user';

    like $r->{stderr}, qr{refs/karr/tasks/1/data: pre-receive hook declined},
        'the insurance push names the ref the server refused';
    like $r->{stderr}, qr/Push rejected by the remote/,
        'and reports it as a refusal';
    unlike $r->{stderr}, qr/Push retry \d of 3/,
        'without retrying an answer that was already given';
    unlike $r->{stderr}, qr/Run 'karr sync' to retry/,
        'and without advising a sync that would be refused identically';

    kill 'TERM', $pid;
    waitpid $pid, 0;
    undef $DAEMON_PID;
};
}

done_testing;
