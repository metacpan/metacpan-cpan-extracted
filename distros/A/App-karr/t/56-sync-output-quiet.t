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

# The sync lifecycle: what Role::SyncLifecycle, SyncGuard and `karr sync`
# print, retry and report.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 56-sync-output-quiet.t
# =========================================================================
{
    package K402::T56;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Role::SyncLifecycle;
use App::karr::SyncGuard;

# Ticket #27: sync output is retry-only.
#   * Attempt 1 is silent (the common case prints nothing at all).
#   * From attempt 2 on, the retry is announced ("Pull retry 2 of 3...").
#   * Errors ALWAYS reach STDERR, and --quiet never suppresses them.
#   * --quiet additionally silences the retry announcements.
#   * There is no --verbose.
# The same convention applies to the SyncGuard insurance push (DESTROY) and to
# the explicit `karr sync` progress lines (which move from STDOUT to STDERR).

# A git double driven by a queue of pull/push results, exposing a distinctive
# last_error() we can look for on STDERR. An empty queue defaults to success.
{
  package SeqGit;
  sub new {
    my ($class, %args) = @_;
    return bless {
      pull => $args{pull} || [],
      push => $args{push} || [],
      err  => defined $args{err} ? $args{err} : 'SIMULATED-FAILURE',
    }, $class;
  }
  sub pull { my ($self) = @_; my $r = shift @{ $self->{pull} }; return defined $r ? $r : 1 }
  sub push { my ($self) = @_; my $r = shift @{ $self->{push} }; return defined $r ? $r : 1 }
  sub last_error { $_[0]{err} }
}

# Minimal consumer of the sync lifecycle role; --quiet is an option the role
# provides, so QuietBoard->new( quiet => 1 ) exercises the quiet path.
{
  package QuietBoard;
  use Moo;
  use MooX::Options;
  with 'App::karr::Role::SyncLifecycle';
  has git => ( is => 'ro', required => 1 );
}

# Run $code with STDERR captured to an in-memory buffer, including any DESTROY
# that fires while the block unwinds. Returns ( $stderr_text, $exception ).
sub capture_stderr {
  my ($code) = @_;
  my $buf = '';
  my $err;
  {
    local *STDERR;
    open STDERR, '>', \$buf or die "cannot redirect STDERR: $!";
    $err = do {
      local $@;
      eval { $code->(); 1 } ? undef : $@;
    };
  }
  return ( $buf, $err );
}

subtest 'sync_before: a first-attempt pull success is completely silent' => sub {
  my ( $stderr, $err ) = capture_stderr( sub {
    my $board = QuietBoard->new( git => SeqGit->new( pull => [1] ) );
    my $guard = $board->sync_before;
    $guard->done;    # neutralise teardown push
  } );
  is $err, undef, 'no exception on a clean pull';
  is $stderr, '', 'attempt 1 prints nothing (retry-only default)';
};

subtest 'sync_before: speaks from retry 2, and the error is always shown' => sub {
  my ( $stderr, $err ) = capture_stderr( sub {
    my $board = QuietBoard->new( git => SeqGit->new( pull => [ 0, 1 ], err => 'NET-DOWN' ) );
    my $guard = $board->sync_before;
    $guard->done;
  } );
  is $err, undef, 'pull recovers on the retry';
  like   $stderr, qr/Pull retry 2 of 3/, 'announces the retry starting at attempt 2';
  unlike $stderr, qr/attempt 1/i,        'attempt 1 is never announced';
  unlike $stderr, qr/retry 1 of 3/,      'attempt 1 is never labelled a retry';
  like   $stderr, qr/NET-DOWN/,          'the failing-attempt error is always shown';
};

subtest 'sync_before --quiet: retry announcement gone, error still shown' => sub {
  my ( $stderr, $err ) = capture_stderr( sub {
    my $board = QuietBoard->new(
      git   => SeqGit->new( pull => [ 0, 1 ], err => 'NET-DOWN' ),
      quiet => 1,
    );
    my $guard = $board->sync_before;
    $guard->done;
  } );
  is $err, undef, 'pull still recovers under --quiet';
  unlike $stderr, qr/Pull retry/, '--quiet suppresses the retry announcement';
  like   $stderr, qr/NET-DOWN/,   '--quiet never suppresses errors';
};

subtest 'sync_after --quiet: retries silent, terminal error always surfaces' => sub {
  my $board = QuietBoard->new(
    git   => SeqGit->new( push => [ 0, 0, 0 ], err => 'PUSH-NAK' ),
    quiet => 1,
  );
  my ( $stderr, $err ) = capture_stderr( sub { $board->sync_after } );
  like   $err,    qr/Push failed after 3 attempts/, 'sync_after croaks after 3 failed pushes';
  unlike $stderr, qr/Push retry/, '--quiet suppresses the push retry announcements';
  like   $stderr, qr/PUSH-NAK/,   'the push error is always shown, even under --quiet';
};

subtest 'SyncGuard DESTROY: a first-attempt push success is silent' => sub {
  my ( $stderr, $err ) = capture_stderr( sub {
    my $guard = App::karr::SyncGuard->new( git => SeqGit->new( push => [1] ) );
    $guard->DESTROY;
    $guard->done;    # neutralise the scope-exit DESTROY
  } );
  is $stderr, '', 'the insurance push says nothing when it succeeds on attempt 1';
};

subtest 'SyncGuard DESTROY: retry announced from attempt 2, error shown' => sub {
  my ( $stderr, $err ) = capture_stderr( sub {
    my $guard = App::karr::SyncGuard->new( git => SeqGit->new( push => [ 0, 1 ], err => 'PUSH-NAK' ) );
    $guard->DESTROY;
    $guard->done;
  } );
  like   $stderr, qr/Push retry 2 of 3/, 'guard announces the retry from attempt 2';
  unlike $stderr, qr/attempt 1/i,        'guard never announces attempt 1';
  like   $stderr, qr/PUSH-NAK/,          'guard always shows the error';
};

subtest 'SyncGuard DESTROY --quiet: retries silent, error + guidance always' => sub {
  my ( $stderr, $err ) = capture_stderr( sub {
    my $guard = App::karr::SyncGuard->new(
      git   => SeqGit->new( push => [ 0, 0, 0 ], err => 'PUSH-NAK' ),
      quiet => 1,
    );
    $guard->DESTROY;
    $guard->done;
  } );
  unlike $stderr, qr/Push retry/, '--quiet guard suppresses retry announcements';
  like   $stderr, qr/PUSH-NAK/,   '--quiet guard still shows errors';
  like   $stderr, qr/Push failed after 3 attempts/,
    '--quiet guard still shows the "refs are intact, run karr sync" guidance';
};

# k402: the suite's one seam for the waiting (t/lib/TestSandbox.pm). The three
# attempts still happen; the two seconds between them are only recorded. A
# sleep from anywhere else is not.
subtest 'three failed attempts leave two skipped pauses, in both retry loops' => sub {
  my %loop = (
    'sync_after' => sub {
      QuietBoard->new( git => SeqGit->new( push => [ 0, 0, 0 ] ) )->sync_after;
    },
    'SyncGuard DESTROY' => sub {
      my $guard = App::karr::SyncGuard->new( git => SeqGit->new( push => [ 0, 0, 0 ] ) );
      $guard->DESTROY;
      $guard->done;
    },
  );
  for my $name ( sort keys %loop ) {
    local @TestSandbox::RETRY_PAUSES;
    capture_stderr( $loop{$name} );
    is_deeply \@TestSandbox::RETRY_PAUSES, [ 1, 1 ], "$name: two pauses, none waited";
  }

  local @TestSandbox::RETRY_PAUSES;
  sleep 0;
  is_deeply \@TestSandbox::RETRY_PAUSES, [], 'a sleep from the test itself is the real one';
};

# ---- Cmd::Sync: progress moves from STDOUT to STDERR and honours --quiet -----

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

subtest 'karr sync: progress on STDERR, suppressed by --quiet' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

  my $r = _run_karr( $repo, 'sync' );
  is $r->{exit}, 0, 'karr sync exits 0 (no remote configured)';
  like   $r->{stderr}, qr{Pulling refs/karr/}, 'pull progress is written to STDERR';
  like   $r->{stderr}, qr{Pushing refs/karr/}, 'push progress is written to STDERR';
  unlike $r->{stdout}, qr{Pulling refs/karr/}, 'pull progress is not on STDOUT';
  unlike $r->{stdout}, qr{Pushing refs/karr/}, 'push progress is not on STDOUT';

  my $q = _run_karr( $repo, 'sync', '--quiet' );
  is $q->{exit}, 0, 'karr sync --quiet exits 0';
  unlike $q->{stderr}, qr{Pulling refs/karr/}, '--quiet suppresses pull progress';
  unlike $q->{stderr}, qr{Pushing refs/karr/}, '--quiet suppresses push progress';
};
}

# =========================================================================
# 15-sync.t
# =========================================================================
{
    package K402::T15;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

# Test sync lifecycle in Role::SyncLifecycle
use Test::More;
use Path::Tiny qw( path tempdir );
use YAML::XS qw( Dump Load );

use App::karr::Git;
use App::karr::Role::BoardAccess;

# Build a tiny class that consumes BoardAccess (which includes SyncLifecycle)
{
    package TestSyncBoard;
    use Moo;
    use MooX::Options;
    with 'App::karr::Role::BoardAccess';
    # dir / has_dir now come from Role::BoardDiscovery's `option dir`, just as
    # every real command gets them by composing BoardAccess.
}

sub _init_repo {
    my $tmpdir = tempdir(CLEANUP => 1);
    system('git', 'init', '-q', $tmpdir->stringify);
    system('git', '-C', $tmpdir->stringify, 'config', 'user.email', 'test@test.com');
    system('git', '-C', $tmpdir->stringify, 'config', 'user.name', 'Test User');
    return $tmpdir;
}

subtest 'sync_before returns SyncGuard' => sub {
    my $repo = _init_repo();

    my $board = TestSyncBoard->new(dir => $repo->stringify);
    ok($board->can('sync_before'), 'sync_before method exists');
    ok($board->can('sync_after'), 'sync_after method exists');
    ok($board->can('append_log'), 'append_log method exists');

    my $guard = $board->sync_before;
    ok($guard->isa('App::karr::SyncGuard'), 'sync_before returns SyncGuard');
    ok($guard->can('done'), 'guard has done method');
    ok($guard->can('errs'), 'guard has errs method');

    # Mark guard done so DESTROY doesn't try to push
    $guard->done;
};

subtest 'append_log writes NDJSON to ref' => sub {
    my $repo = _init_repo();
    my $board = TestSyncBoard->new(dir => $repo->stringify);
    my $git = $board->git;

    $board->append_log($git, action => 'create', task_id => 1, ts => '2026-01-01T00:00:00Z');
    $board->append_log($git, action => 'move', task_id => 1, ts => '2026-01-02T00:00:00Z');

    # The address is percent-encoded into the ref name since #75; it used to be
    # sanitized to test_test.com, which collided and could be invalid.
    my $log_content = $git->read_ref('refs/karr/log/user/test%40test.com');
    ok($log_content, 'log ref exists at role-qualified path');

    require JSON::MaybeXS;
    my @lines = split /\n/, $log_content;
    is(scalar @lines, 2, 'two log lines');

    my $first = JSON::MaybeXS::decode_json($lines[0]);
    is($first->{action}, 'create', 'first log entry action');
    is($first->{task_id}, 1, 'first log entry task_id');

    my $second = JSON::MaybeXS::decode_json($lines[1]);
    is($second->{action}, 'move', 'second log entry action');
};
}

# =========================================================================
# 35-sync-error.t
# =========================================================================
{
    package K402::T35;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use File::Temp qw( tempdir );

use App::karr::Git;

# Regression: a failed native pull must surface the real libgit2 error, not a
# meaningless shell "(exit code 0)". (Pre-Git::Native, a *successful* shelled
# `git pull` returned 0, which Perl read as false → "failed (exit code 0)".)

subtest 'last_error is empty before any failure' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  my $git = App::karr::Git->new( dir => $repo );
  is $git->last_error, undef, 'no error recorded initially';
};

subtest 'no remote => pull is a no-op success, no error' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  my $git = App::karr::Git->new( dir => $repo );
  ok $git->pull, 'pull returns true when there is no remote';
};

subtest 'failed pull returns false and records the real error' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  # A remote that cannot possibly be fetched.
  system( 'git', '-C', $repo, 'remote', 'add', 'origin', '/nonexistent/karr-bogus.git' );
  my $git = App::karr::Git->new( dir => $repo );

  ok !$git->pull, 'pull returns false on a broken remote';
  ok defined $git->last_error && length $git->last_error,
    'the libgit2 error text is captured';
  unlike $git->last_error, qr/exit code/, 'no bogus shell exit-code wording';
};
}

# =========================================================================
# 50-syncguard-errors.t
# =========================================================================
{
    package K402::T50;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;

use App::karr::SyncGuard;

# Regression for ticket #18:
#   * SyncGuard reported "(exit code $?)" for push failures, but the native
#     Git::Native/libgit2 ops never set a shell exit code — the real error
#     channel is $git->last_error (see App::karr::Git). The message was
#     factually wrong and always meaningless.
#   * SyncGuard's DESTROY died on terminal push failure. During stack
#     unwinding (the exact scenario the guard insures against) a die inside
#     DESTROY is swallowed silently, so the "refs are intact" message never
#     reaches the operator. Prefer warn.

# A git double whose push always fails and exposes a distinctive libgit2-style
# error via last_error(). "PUSH-REJECTED" is the string we expect to surface;
# it must never be replaced by a bogus "exit code" phrasing.
{
  package FailGit;
  sub new { bless { pushes => 0 }, shift }
  sub push { my ($self) = @_; $self->{pushes}++; return 0 }
  sub last_error { 'PUSH-REJECTED: libgit2 remote hung up' }
}

# A git double whose push succeeds on the first try.
{
  package OkGit;
  sub new { bless { pushes => 0 }, shift }
  sub push { my ($self) = @_; $self->{pushes}++; return 1 }
  sub last_error { undef }
}

# Run $code with STDERR captured to an in-memory buffer. Returns
# ( $stderr_text, $error ) where $error is the exception if $code died,
# undef otherwise. STDERR stays redirected across the whole call, including
# object DESTROY that fires while an exception unwinds the stack.
sub capture_stderr {
  my ($code) = @_;
  my $buf = '';
  my $err;
  {
    local *STDERR;
    open STDERR, '>', \$buf or die "cannot redirect STDERR: $!";
    $err = do {
      local $@;
      eval { $code->(); 1 } ? undef : $@;
    };
  }
  return ( $buf, $err );
}

subtest 'push-failure error uses last_error, never a shell exit code' => sub {
  my $guard = App::karr::SyncGuard->new( git => FailGit->new );

  my ( $stderr, $err ) = capture_stderr( sub { $guard->DESTROY } );
  $guard->done;    # neutralise the second DESTROY at scope exit

  my @errs = $guard->errs;
  is scalar(@errs), 3, 'one recorded error per retry attempt';
  for my $e (@errs) {
    like $e, qr/PUSH-REJECTED/,
      'recorded error carries the real libgit2 last_error text';
    unlike $e, qr/exit code/,
      'recorded error has no bogus shell exit-code wording';
  }

  like $stderr, qr/PUSH-REJECTED/, 'real error surfaces on STDERR';
  unlike $stderr, qr/exit code/, 'no shell exit-code wording on STDERR';
};

subtest 'DESTROY warns on terminal failure and never dies' => sub {
  # Reproduce the documented insurance scenario: a command body dies while a
  # guard is still live, so DESTROY runs during stack unwinding.
  my ( $stderr, $err ) = capture_stderr( sub {
    my $guard = App::karr::SyncGuard->new( git => FailGit->new );
    die "BODY-died\n";
  } );

  is $err, "BODY-died\n", 'original exception is preserved, not masked';
  like $stderr, qr/Push failed after 3 attempts/,
    'terminal failure message reaches STDERR (warn, not a swallowed die)';
  unlike $stderr, qr/\(in cleanup\)/,
    'DESTROY warns instead of dying (no "(in cleanup)" die-during-unwind marker)';
  like $stderr, qr/PUSH-REJECTED/,
    'the underlying libgit2 error is included in the warning';
  unlike $stderr, qr/exit code/, 'no shell exit-code wording';
};

subtest 'successful push makes DESTROY a silent no-op' => sub {
  my $guard = App::karr::SyncGuard->new( git => OkGit->new );

  my ( $stderr, $err ) = capture_stderr( sub { $guard->DESTROY } );

  is $err, undef, 'DESTROY does not die on success';
  is scalar( $guard->errs ), 0, 'no errors recorded';
  unlike $stderr, qr/Push failed/, 'no failure message on success';
};
}

# =========================================================================
# 52-syncguard-lifetime.t
# =========================================================================
{
    package K402::T52;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;

use App::karr::Role::SyncLifecycle;

# Regression for ticket #28:
#   Every command calls $self->sync_before; in VOID context. sync_before built
#   a SyncGuard and returned it, but nobody kept the returned guard alive, so it
#   was DESTROYed the instant sync_before returned -- firing a redundant push
#   BEFORE the command body ran (the doubled "Push attempt 1 of 3..." seen on
#   every karr move/handoff). The documented "insurance on die before
#   sync_after" therefore never engaged: by the time the body died, the guard
#   was long gone.
#
#   The fix keeps the guard alive for the duration of the command by stashing it
#   on the SyncLifecycle role; sync_after neutralises it after a successful push.

# A counting Git double: records the exact order of pull/push calls so we can
# assert *when* the guard fires relative to the command body.
{
  package LifecycleCountingGit;
  sub new    { bless { log => [], pushes => 0, pulls => 0 }, shift }
  sub pull   { my ($self) = @_; $self->{pulls}++;  CORE::push @{ $self->{log} }, 'pull'; 1 }
  sub push   { my ($self) = @_; $self->{pushes}++; CORE::push @{ $self->{log} }, 'push'; 1 }
  sub mark   { my ($self, $what) = @_; CORE::push @{ $self->{log} }, $what }
  sub last_error { undef }
  sub pushes { $_[0]{pushes} }
  sub events { @{ $_[0]{log} } }
}

# Minimal stand-in for a command: composes the sync lifecycle role and calls
# sync_before / sync_after in VOID context, exactly as every real Cmd/* does.
{
  package LifecycleBoard;
  use Moo;
  use MooX::Options;    # SyncLifecycle now carries a MooX::Options option (--quiet)
  with 'App::karr::Role::SyncLifecycle';
  has git => ( is => 'ro', required => 1 );
}

# Silence the "Pull attempt.../Push attempt..." retry chatter these calls emit
# on STDERR; this test asserts on push *counts and ordering*, not on messages.
sub silent (&) {
  my ($code) = @_;
  local *STDERR;
  open STDERR, '>', \(my $buf) or die "cannot redirect STDERR: $!";
  $code->();
}

subtest 'sync_before performs no push in void context (guard is held)' => sub {
  my $git = LifecycleCountingGit->new;

  silent {
    my $board = LifecycleBoard->new( git => $git );
    $board->sync_before;    # void context -- just like every command

    is $git->pushes, 0,
      'sync_before does not push (guard survives, not discarded in void context)';

    $board->sync_after;     # neutralise + clean teardown
  };
};

subtest 'full lifecycle: pull -> body -> push, exactly one push' => sub {
  my $git = LifecycleCountingGit->new;

  silent {
    my $board = LifecycleBoard->new( git => $git );
    $board->sync_before;
    $git->mark('body');     # the command body does its work here
    $board->sync_after;

    undef $board;           # a clean sync_after leaves the guard neutralised
  };

  is_deeply [ $git->events ], [ 'pull', 'body', 'push' ],
    'sequence is pull -> body -> push (guard never fires a premature push)';
  is $git->pushes, 1,
    'exactly one push across the whole lifecycle, and none at destruction';
};

subtest 'insurance still engages when the body dies before sync_after' => sub {
  my $git = LifecycleCountingGit->new;

  silent {
    eval {
      my $board = LifecycleBoard->new( git => $git );
      $board->sync_before;
      die "body blew up\n";   # never reaches sync_after; $board freed on unwind
    };
    is $@, "body blew up\n", 'the body exception propagates unchanged';
  };

  is $git->pushes, 1,
    'guard DESTROY fires the push insurance exactly once when sync_after never ran';
};
}

# =========================================================================
# 60-sync-error-exit.t
# =========================================================================
{
    package K402::T60;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Ticket #31, Bug A: App::karr::Cmd::Sync::execute calls $git->pull and
# $git->push but ignores their return values and unconditionally prints
# "Done." with an implicit exit 0 — even when pull/push actually failed. This
# is the TDD red step: `karr sync` against a repo with a broken remote must
# exit 1, must NOT print "Done." on stdout, and must surface the failure on
# stderr.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

# A git repo with an initialized board.
sub _board_repo {
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', 'Sync Error Board' )->{exit},
        0, 'setup: karr init exits 0' );
    return $repo;
}

subtest 'karr sync exits 1 and skips "Done." when pull/push fail' => sub {
    my $repo = _board_repo();

    # A remote that cannot possibly be reached, offline and deterministic.
    system( 'git', '-C', $repo, 'remote', 'add', 'origin', '/nonexistent/karr-bogus.git' );

    my $r = _run_karr( $repo, 'sync' );

    is( $r->{exit}, 1, 'karr sync fails with exit 1 on a broken remote' );
    unlike( $r->{stdout}, qr/Done\./, 'no "Done." on stdout when sync fails' );
    like( $r->{stderr}, qr/fail/i, 'the failure is surfaced on stderr' );
};

subtest 'karr sync with no remote configured is a no-op success' => sub {
    my $repo = _board_repo();

    my $r = _run_karr( $repo, 'sync' );

    is( $r->{exit}, 0, 'karr sync exits 0 when there is no remote to sync with' );
    like( $r->{stdout}, qr/Done\./, '"Done." appears on stdout' );
};
}

# =========================================================================
# 181-push-contention-retry.t
# =========================================================================
{
    package K402::T181;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::SyncGuard;
use App::karr::Task;
use App::karr::Role::SyncLifecycle;
use Git::Native::Remote;
use Git::Native::Remote::Result;

# Ticket #181: `karr create` wrote its card, pushed it, and then exited
# non-zero anyway whenever another push was in flight at the same time. The
# push came back rejected per ref -- and #84 made a per-ref rejection the
# server's final answer, so the retry loop was skipped and the command failed
# on a card that was on the board and on the remote.
#
# The reason strings are the whole story. A rejection that says "another push
# got to this ref first" is not a refusal:
#
#   libgit2's local transport (a bare repo by path or file://) creates a
#   ref it has just looked up and not found, *without* force, so a ref
#   another push created in between fails with "a reference with that name
#   already exists" -- although karr's board refspec is +refs/karr/*.
#
#   git-receive-pack -- every real ssh/https/git:// remote -- fails the ref
#   transaction and reports "failed to update ref".
#
# This is not a local-transport quirk, which is what decided that the fix
# belongs in the classification rather than in a new retry mechanism: 8
# parallel creates in one clone left 3 of 10 runs with a failed create against
# a path remote, and 4 to 5 of 8 creates failing in *every* run against a real
# `git daemon`, whose ref transaction is atomic and so takes the whole push
# down over one contended ref. Both are gone once the existing retry loop is
# allowed to have them.
#
# What must not come back is #84: a pre-receive hook, a protected ref, a
# non-fast-forward are still the server's final answer, retried never. The
# line between the two is App::karr::Git/push_contention, and a push with one
# real refusal among its contended refs stays final.

sub task {
    my ( $id, $title ) = @_;
    return App::karr::Task->new(
        id => $id, title => $title, status => 'todo',
        priority => 'high', class => 'standard', body => '',
    );
}

# A bare origin plus a clone with a board written into refs/karr/* and nothing
# pushed yet -- enough for push() to have something to be rejected.
sub board_with_remote {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    my $git = App::karr::Git->new( dir => "$work/a" );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task( 1, 'One' ) );
    return ( $work, $git );
}

# Runs one push whose Result carries @$rejected, the way libgit2 hands it back.
sub push_rejecting {
    my ( $git, $rejected ) = @_;
    # The board push goes out through the git CLI first since k322; the
    # Result mocked here is libgit2's, so pin the native route.
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;
    no warnings 'redefine';
    local *Git::Native::Remote::push = sub {
        return Git::Native::Remote::Result->new(
            updated => [], rejected => $rejected );
    };
    return $git->push;
}

# ---------------------------------------------------------------------
# The classification itself, on the object that owns it.
# ---------------------------------------------------------------------
subtest 'the local transport wording is contention, not a refusal' => sub {
    my ( $work, $git ) = board_with_remote();

    my $ok = push_rejecting( $git, [ {
        ref    => 'refs/karr/tasks/1/data',
        reason => "failed to write reference 'refs/karr/tasks/1/data': "
                . 'a reference with that name already exists.',
    } ] );

    ok !$ok, 'the push still fails -- the refs did not land';
    ok @{ $git->push_rejections }, 'and the rejection is still reported per ref';
    ok $git->push_contention,
        'but it is named as contention, so the caller may push again';
};

subtest 'receive-pack wording is contention too' => sub {
    my ( $work, $git ) = board_with_remote();

    my $ok = push_rejecting( $git, [
        { ref => 'refs/karr/config',        reason => 'failed to update ref' },
        { ref => 'refs/karr/tasks/1/data',  reason => 'failed to update ref' },
    ] );

    ok !$ok, 'the push fails';
    ok $git->push_contention,
        'the wording a real remote sends is recognised as well as libgit2 own';
};

subtest 'a genuine refusal is still final (#84)' => sub {
    my ( $work, $git ) = board_with_remote();

    push_rejecting( $git,
        [ { ref => 'refs/karr/config', reason => 'pre-receive hook declined' } ] );
    ok !$git->push_contention, 'a declining hook is not contention';

    push_rejecting( $git,
        [ { ref => 'refs/karr/config', reason => 'non-fast-forward' } ] );
    ok !$git->push_contention, 'nor is a non-fast-forward';

    push_rejecting( $git,
        [ { ref => 'refs/karr/config', reason => 'protected ref' } ] );
    ok !$git->push_contention, 'nor a protected ref';
};

subtest 'one refusal among contended refs makes the whole push final' => sub {
    my ( $work, $git ) = board_with_remote();

    push_rejecting( $git, [
        { ref => 'refs/karr/tasks/1/data', reason => 'failed to update ref' },
        { ref => 'refs/karr/config',       reason => 'pre-receive hook declined' },
    ] );

    ok !$git->push_contention,
        'pushing again cannot change the answer for the protected ref';
};

subtest 'a push nobody rejected is not contention either' => sub {
    my ( $work, $git ) = board_with_remote();

    ok $git->push, 'the push lands';
    ok !$git->push_contention, 'nothing was rejected, so there is nothing to retry';
};

# ---------------------------------------------------------------------
# The retry loops. The duck-typed gits below borrow the real classification
# rather than answering the question themselves -- push_contention reads
# nothing but push_rejections -- so these pin the reason strings too.
# ---------------------------------------------------------------------
{
    package ContendedGit;
    sub new {
        my ( $class, %arg ) = @_;
        return bless { pushes => 0, until => $arg{until} // 2 }, $class;
    }
    sub pull { 1 }
    sub push {
        my ($self) = @_;
        return ++$self->{pushes} >= $self->{until} ? 1 : 0;
    }
    sub push_rejections {
        my ($self) = @_;
        return [] if $self->{pushes} >= $self->{until};
        return [ {
            ref    => 'refs/karr/tasks/1/data',
            reason => "failed to write reference 'refs/karr/tasks/1/data': "
                    . 'a reference with that name already exists.',
        } ];
    }
    sub push_contention { App::karr::Git::push_contention(@_) }
    sub last_error {
        "the remote 'origin' rejected 1 of 7 refs:\n"
      . "    refs/karr/tasks/1/data: failed to write reference "
      . "'refs/karr/tasks/1/data': a reference with that name already exists."
    }
    sub pushes { $_[0]{pushes} }
}

{
    package RefusingGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull { 1 }
    sub push { my ($self) = @_; $self->{pushes}++; return 0 }
    sub push_rejections {
        [ { ref => 'refs/karr/config', reason => 'pre-receive hook declined' } ]
    }
    sub push_contention { App::karr::Git::push_contention(@_) }
    sub last_error {
        "the remote 'origin' rejected all 1 ref:\n"
      . '    refs/karr/config: pre-receive hook declined'
    }
    sub pushes { $_[0]{pushes} }
}

{
    package ContendBoard;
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

subtest 'sync_after retries a contended push instead of failing the command' => sub {
    my $git = ContendedGit->new( until => 2 );
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = ContendBoard->new( git => $git );
        $board->sync_before;
        $board->sync_after;
    } );

    is $err, undef,
        'the command that wrote the card does not fail on somebody else race';
    is $git->pushes, 2, 'the second attempt is made, and lands';
    like $stderr, qr/Push succeeded/, 'and the retry is reported as succeeding';
};

subtest 'sync_after still stops dead on a refusal (#84)' => sub {
    my $git = RefusingGit->new;
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = ContendBoard->new( git => $git );
        $board->sync_before;
        $board->sync_after;
    } );

    is $git->pushes, 1, 'the refusal is taken as the answer it is';
    like $err, qr/Push rejected by the remote/, 'and the command fails loudly';
    unlike $stderr, qr/Push retry/, 'with no pointless retry announcements';
};

subtest 'contention that outlives the retries is an ordinary push failure' => sub {
    my $git = ContendedGit->new( until => 99 );
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = ContendBoard->new( git => $git );
        $board->sync_before;
        $board->sync_after;
    } );

    is $git->pushes, 3, 'all three attempts are spent on it';
    like $err, qr/Push failed after 3 attempts/,
        'and the verdict is the one that fits: nothing refused it, it kept losing';
    like $err, qr/Run 'karr sync' to retry/,
        'so the advice is the true one, not "it would be refused again"';
    unlike $err, qr/Push rejected by the remote/,
        'a lost race is not reported as the remote saying no';
};

# ---------------------------------------------------------------------
# The insurance push (App::karr::SyncGuard) -- the path that runs after a
# command has already died, and the board last chance to reach the remote.
# ---------------------------------------------------------------------
subtest 'the insurance push retries contention' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = ContendedGit->new( until => 2 );
    # Held in a lexical: the registry keeps only a weak reference.
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    my ( $stderr, $err ) =
        capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $err, undef, 'the flush never dies';
    is $git->pushes, 2, 'and the second attempt puts the board on the remote';
    unlike $stderr, qr/Push rejected by the remote/,
        'nothing is reported as refused';
};

subtest 'the insurance push still does not retry a refusal (#84, #96)' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = RefusingGit->new;
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    my ($stderr) = capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $git->pushes, 1, 'one attempt, because the answer was given';
    like $stderr, qr/Push rejected by the remote/, 'named for what it is';
    like $stderr, qr/would only be refused again/, 'with the reason retrying is pointless';
};

subtest 'unwinnable contention warns with the retry advice, not the refusal one' => sub {
    local $App::karr::Git::WRITES = 1;
    my $git = ContendedGit->new( until => 99 );
    my $guard = App::karr::SyncGuard->new( git => $git, quiet => 1 );

    my ($stderr) = capture_stderr( sub { App::karr::SyncGuard->flush_armed } );

    is $git->pushes, 3, 'three attempts were really made';
    like $stderr, qr/Push failed after 3 attempts/, 'reported as a failure to push';
    like $stderr, qr/Run 'karr sync' to retry/,
        'and karr sync is worth running, unlike after a refusal';
    unlike $stderr, qr/would only be refused again/,
        'the refusal wording does not leak onto a race';
};
}

# =========================================================================
# 183-sync-retries-contention.t
# =========================================================================
{
    package K402::T183;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestClosures qw( require_native_transport );
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;
use App::karr::Cmd::Sync;
use App::karr::Role::SyncLifecycle;
use Git::Native::Remote;
use Git::Native::Remote::Result;

# Ticket #183, split out of #181. #181 taught App::karr::Role::SyncLifecycle
# and App::karr::SyncGuard that a push the far side rejected because another
# push reached the ref first is contention, not a refusal, and that the three
# attempts they already make are exactly what it is for.
#
# `karr sync` went through neither. App::karr::Cmd::Sync called $git->pull and
# $git->push once each and died on a false return:
#
#     $git->push
#         or die "Push failed: " . ( $git->last_error // 'unknown error' ) . "\n";
#
# So the one command karr points every failed sync at -- "Local refs are
# intact. Run 'karr sync' to retry." -- was the only command with no retry and
# no idea what contention is. Two agents syncing in the same moment, or one
# syncing while another writes, got the spurious failure #181 removed
# everywhere else; measured there, contention hit 4 to 5 of 8 parallel writers
# in every run against a real git daemon.
#
# The fix is not a second copy of the retry loop: Cmd::Sync composes
# App::karr::Role::BoardAccess, which composes SyncLifecycle, so the role was
# already there and simply unused. What this file pins is that both halves go
# through it -- and that going through it did not cost the two safety valves
# (--prune, --accept-foreign-board) or turn --pull into something that pushes.

sub task {
    my ( $id, $title ) = @_;
    return App::karr::Task->new(
        id => $id, title => $title, status => 'todo',
        priority => 'high', class => 'standard', body => '',
    );
}

# A git double shaped like the one #181 drives the role with, plus the identity
# Cmd::Sync asks for before it syncs anything. pull records the options it
# was handed on every attempt, which is how the safety valves are checked.
{
    package SyncGit;
    sub new {
        my ( $class, %arg ) = @_;
        return bless {
            pulls        => 0,
            pushes       => 0,
            fleet_pulls  => 0,
            fleet_pushes => 0,
            pull_until   => $arg{pull_until} // 1,
            push_until   => $arg{push_until} // 1,
            refuse       => $arg{refuse} // 0,
            pull_opts    => [],
        }, $class;
    }
    sub signature_identity { ( name => 'agent', email => 'agent@karr.test' ) }

    sub pull {
        my ( $self, $remote, %opt ) = @_;
        CORE::push @{ $self->{pull_opts} }, \%opt;
        return ++$self->{pulls} >= $self->{pull_until} ? 1 : 0;
    }
    sub push {
        my ($self) = @_;
        return ++$self->{pushes} >= $self->{push_until} ? 1 : 0;
    }

    # The fleet-coordination half (#190). Counted apart from the board's so
    # the direction flags below can be checked on both namespaces: `karr sync`
    # carries refs/karr-foundation/* through the same role, and --pull that
    # pushed the chain would be the same bug on the other namespace.
    sub pull_foundation { return ++$_[0]{fleet_pulls} && 1 }
    sub push_foundation { return ++$_[0]{fleet_pushes} && 1 }

    # Borrowed from the real classification rather than answering the question
    # itself, so the reason strings are pinned here too.
    sub push_rejections {
        my ($self) = @_;
        return [ {
            ref    => 'refs/karr/config',
            reason => 'pre-receive hook declined',
        } ] if $self->{refuse};
        return [] if $self->{pushes} >= $self->{push_until};
        return [ {
            ref    => 'refs/karr/tasks/1/data',
            reason => "failed to write reference 'refs/karr/tasks/1/data': "
                    . 'a reference with that name already exists.',
        } ];
    }
    sub push_contention { App::karr::Git::push_contention(@_) }
    sub last_error      { 'SIMULATED-TRANSPORT-ERROR' }

    sub pulls        { $_[0]{pulls} }
    sub pushes       { $_[0]{pushes} }
    sub fleet_pulls  { $_[0]{fleet_pulls} }
    sub fleet_pushes { $_[0]{fleet_pushes} }
    sub pull_opts    { $_[0]{pull_opts} }
}

# Runs one `karr sync` in process with both handles captured. The command
# object is freed *inside* the capture, so a SyncGuard this command left armed
# fires its insurance push where the double can count it and where its output
# cannot escape onto the real STDERR -- which is how the --pull case below
# checks that nothing pushes without reaching into the role's internals.
sub run_sync {
    my (%opt) = @_;
    my $git = delete $opt{git};
    my ( $out, $err, $exception ) = ( '', '', undef );
    {
        local *STDOUT;
        local *STDERR;
        open STDOUT, '>', \$out or die "cannot redirect STDOUT: $!";
        open STDERR, '>', \$err or die "cannot redirect STDERR: $!";
        my $cmd = App::karr::Cmd::Sync->new( git => $git, %opt );
        $exception = do { local $@; eval { $cmd->execute; 1 } ? undef : $@ };
        undef $cmd;
    }
    return { stdout => $out, stderr => $err, error => $exception };
}

# ---------------------------------------------------------------------
# The push half: the regression #183 is about.
# ---------------------------------------------------------------------
subtest 'a contended push is retried instead of failing the sync' => sub {
    my $git = SyncGit->new( push_until => 2 );
    my $r   = run_sync( git => $git );

    is $r->{error}, undef,
        'karr sync no longer fails because somebody else pushed first';
    is $git->pushes, 2, 'the second attempt is made, and lands';
    like $r->{stderr}, qr/Push retry 2 of 3/, 'the retry is announced';
    like $r->{stderr}, qr/Push succeeded/,    'and reported as succeeding';
    like $r->{stdout}, qr/Done\./,            'the command completes';
};

subtest 'a push the remote refused still ends the sync at once (#84)' => sub {
    my $git = SyncGit->new( push_until => 99, refuse => 1 );
    my $r   = run_sync( git => $git );

    is $git->pushes, 1, 'a declining hook is taken as the answer it is';
    like $r->{error}, qr/Push rejected by the remote/,
        'and the sync fails with the refusal wording';
    like $r->{stderr}, qr/SIMULATED-TRANSPORT-ERROR/,
        'the error the remote gave is still on STDERR, not swallowed';
    unlike $r->{stderr}, qr/Push retry/,
        'with no pointless retry announcements';
    unlike $r->{stdout}, qr/Done\./, 'and no "Done."';
};

subtest 'contention that outlives the retries fails as a push failure' => sub {
    my $git = SyncGit->new( push_until => 99 );
    my $r   = run_sync( git => $git );

    is $git->pushes, 3, 'all three attempts are spent on it';
    like $r->{error}, qr/Push failed after 3 attempts/,
        'a lost race is reported as a failure to push';
    unlike $r->{error}, qr/Push rejected by the remote/,
        'never as the remote saying no';
};

# ---------------------------------------------------------------------
# The pull half: same treatment, per the ticket.
# ---------------------------------------------------------------------
subtest 'a failed pull is retried instead of failing the sync' => sub {
    my $git = SyncGit->new( pull_until => 2 );
    my $r   = run_sync( git => $git );

    is $r->{error}, undef, 'the pull recovers on the retry';
    is $git->pulls, 2, 'the second pull attempt is made';
    like $r->{stderr}, qr/Pull retry 2 of 3/, 'the pull retry is announced';
    is $git->pushes, 1, 'and the push half still runs afterwards';
    like $r->{stdout}, qr/Done\./, 'the command completes';
};

subtest 'a pull that never comes back fails after three attempts' => sub {
    my $git = SyncGit->new( pull_until => 99 );
    my $r   = run_sync( git => $git );

    is $git->pulls, 3, 'three pull attempts were really made';
    like $r->{error}, qr/Pull failed after 3 attempts/, 'and then it gives up';
    like $r->{stderr}, qr/SIMULATED-TRANSPORT-ERROR/,
        'the transport error is on STDERR';
    is $git->pushes, 0, 'nothing is pushed over a board that was never pulled';
};

# ---------------------------------------------------------------------
# The safety valves must survive the new route (#82, #95).
# ---------------------------------------------------------------------
subtest 'the accept flags are passed through, and never implied' => sub {
    my $plain = SyncGit->new;
    run_sync( git => $plain );
    is_deeply $plain->pull_opts, [ { accept_wipe => 0, accept_foreign => 0 } ],
        'a plain sync asks for neither a wipe nor a foreign board';

    my $pruning = SyncGit->new;
    run_sync( git => $pruning, prune => 1 );
    is_deeply $pruning->pull_opts, [ { accept_wipe => 1, accept_foreign => 0 } ],
        '--prune reaches Git::pull as accept_wipe, and drags nothing with it';

    my $foreign = SyncGit->new;
    run_sync( git => $foreign, accept_foreign_board => 1 );
    is_deeply $foreign->pull_opts, [ { accept_wipe => 0, accept_foreign => 1 } ],
        '--accept-foreign-board reaches it as accept_foreign, alone';
};

subtest 'a retried pull is retried with the same permissions, not wider' => sub {
    my $git = SyncGit->new( pull_until => 3, refuse => 0 );
    run_sync( git => $git, prune => 1 );

    is scalar @{ $git->pull_opts }, 3, 'three attempts, three option sets';
    is_deeply $git->pull_opts,
        [ ( { accept_wipe => 1, accept_foreign => 0 } ) x 3 ],
        'every attempt carries exactly what the user asked for';
};

subtest 'a command that pulls without asking gets neither valve' => sub {
    my $git = SyncGit->new;
    {
        package PlainBoard;
        use Moo;
        use MooX::Options;
        with 'App::karr::Role::SyncLifecycle';
        has git => ( is => 'ro', required => 1 );
    }
    my $board = PlainBoard->new( git => $git, quiet => 1 );
    my $guard = $board->sync_before;
    $guard->done;

    is_deeply $git->pull_opts, [ {} ],
        'sync_before called bare forwards no accept flags at all, so every '
      . 'writing command keeps the refusals';
};

# ---------------------------------------------------------------------
# --pull and --push keep meaning exactly what they meant.
# ---------------------------------------------------------------------
subtest '--pull pulls and does not push, not even at teardown' => sub {
    my $git = SyncGit->new;
    my $r   = run_sync( git => $git, pull => 1 );

    is $r->{error}, undef, 'the pull-only sync succeeds';
    is $git->pulls,  1, 'it pulled';
    # The command object was freed inside run_sync's capture, so an armed
    # SyncGuard would have pushed by now. --pull says do not push.
    is $git->pushes, 0, 'and nothing pushed, including no insurance push';
    unlike $r->{stderr}, qr{Pushing refs/karr/}, 'no push announced either';
    is $git->fleet_pulls,  1, 'the fleet namespace was pulled too (#190)';
    is $git->fleet_pushes, 0, 'and not pushed, same as the board';
};

subtest '--push pushes and does not pull' => sub {
    my $git = SyncGit->new( push_until => 2 );
    my $r   = run_sync( git => $git, push => 1 );

    is $r->{error}, undef, 'a contended push-only sync recovers too';
    is $git->pulls,  0, 'it did not pull';
    is $git->pushes, 2, 'and the push got its retry';
    is $git->fleet_pulls,  0, 'the fleet namespace was not pulled either';
    is $git->fleet_pushes, 1, 'and it was pushed, same as the board (#190)';
};

subtest '--quiet silences the banners and the retries, never the errors' => sub {
    my $git = SyncGit->new( push_until => 99, refuse => 1 );
    my $r   = run_sync( git => $git, quiet => 1 );

    unlike $r->{stderr}, qr{Pulling refs/karr/}, '--quiet drops the pull banner';
    unlike $r->{stderr}, qr{Pushing refs/karr/}, '--quiet drops the push banner';
    like $r->{stderr}, qr/SIMULATED-TRANSPORT-ERROR/,
        'but the error still reaches STDERR';
    like $r->{error}, qr/Push rejected by the remote/,
        'and the verdict is still raised';
};

# ---------------------------------------------------------------------
# End to end: a real repository, a real remote, the real App::karr::Git, and
# the rejection libgit2's local transport actually produces when two pushes
# race for the same new ref.
# ---------------------------------------------------------------------
subtest 'a real contended push lands on the retry and reaches the remote' => sub {
    require_native_transport();
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    my $git = App::karr::Git->new( dir => "$work/a" );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task( 1, 'One' ) );

    # First push loses the race the way libgit2's local transport reports it;
    # the second is the genuine article. The board push goes out through the
    # git CLI first since k322, so pin the native route the mock belongs to.
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;
    my $pushes = 0;
    my $orig   = \&Git::Native::Remote::push;
    no warnings 'redefine';
    local *Git::Native::Remote::push = sub {
        my ( $remote, @rest ) = @_;
        return Git::Native::Remote::Result->new(
            updated  => [],
            rejected => [ {
                ref    => 'refs/karr/tasks/1/data',
                reason => "failed to write reference 'refs/karr/tasks/1/data': "
                        . 'a reference with that name already exists.',
            } ],
        ) if ++$pushes == 1;
        return $orig->( $remote, @rest );
    };

    my $r = run_sync( git => $git, push => 1 );

    is $r->{error}, undef, 'karr sync --push survives the lost race';
    is $pushes, 2, 'because it pushed again';
    like $r->{stderr}, qr/Push retry 2 of 3/, 'announcing the retry';
    like $r->{stdout}, qr/Done\./, 'and finishing';

    my @refs = `git -C '$work/origin.git' for-each-ref --format='%(refname)' refs/karr/`;
    chomp @refs;
    ok scalar( grep { $_ eq 'refs/karr/config' } @refs ),
        'and the board really is on the remote, not merely reported as pushed';
    ok scalar( grep { $_ eq 'refs/karr/tasks/1/data' } @refs ),
        'the contended ref included';
};
}

# =========================================================================
# 328-push-denied-sync.t
# =========================================================================
{
    package K402::T328;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use App::karr::Git;
use App::karr::SyncGuard;
use App::karr::Role::SyncLifecycle;

# Ticket k333, part A: a push denied write access is tried once.
#
# Before, every failed push got three attempts a second apart, whatever the
# reason -- so a clone without credentials printed the same git error three
# times and then pointed at `karr sync`, which would be denied identically.
# A denial is as final as a per-ref rejection (#84); only an unreachable remote
# (and a failure nobody recognised) keeps the three attempts.
#
# The sync loops are driven with duck-typed gits that count the transport calls
# they are given, so "once" is a number, not a timing. The end-to-end runs
# against a bare origin this user cannot write are the k333 and k343 scenes.

{
    package CountingGit;
    # %arg: push_failure => hashref|undef, err => text, can_failure => bool
    sub new {
        my ( $class, %arg ) = @_;
        return bless { pushes => 0, %arg }, $class;
    }
    sub pull       { 1 }
    sub push       { $_[0]{pushes}++; return 0 }
    sub last_error { $_[0]{err} // 'SIMULATED-FAILURE' }
    sub pushes     { $_[0]{pushes} }
    sub push_rejections { [] }
    sub push_contention { 0 }
    sub push_stale      { [] }
    sub push_failure    { $_[0]{push_failure} }
}

{
    # No push_failure at all: the git doubles older tests drive the role with.
    package PlainGit;
    sub new { bless { pushes => 0 }, shift }
    sub pull       { 1 }
    sub push       { $_[0]{pushes}++; return 0 }
    sub last_error { 'PLAIN-FAILURE' }
    sub pushes     { $_[0]{pushes} }
}

{
    package DenyBoard;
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

sub denied {
    return { class => 'denied', remote => 'origin', reason => 'no credentials for HTTPS' };
}

# ---------------------------------------------------------------------
# sync_after
# ---------------------------------------------------------------------
subtest 'sync_after: a denied push is attempted once and says denied' => sub {
    my $git = CountingGit->new(
        push_failure => denied(),
        err => "git push failed: fatal: could not read Username for 'https://h'",
    );
    my ( $stderr, $err ) = capture_stderr( sub {
        my $board = DenyBoard->new( git => $git );
        $board->sync_after;
    } );

    is $git->pushes, 1, 'exactly one transport attempt (the old loop made three)';
    like $err, qr/denied/i, 'the command fails with a denial';
    like $err, qr/no credentials for HTTPS/, 'and names the reason';
    like $err, qr/this clone is now read-only for the board/,
        'and says what the denial did to this clone (not "tried once": one attempt is the pushes count above)';
    like $err, qr/karr readonly on/, 'and names the way out for a read-only clone';
    unlike $stderr . $err, qr/Push retry/, 'no retry banner was printed';
    unlike $err, qr/Push failed after 3 attempts/, 'and not the exhausted-retries verdict';
    my @shown = $stderr =~ /(could not read Username)/g;
    is scalar @shown, 1, 'the git error is shown once';
    unlike $stderr, qr/git push failed: git push failed:/, 'without the doubled prefix';
};

subtest 'sync_after: an unreachable remote keeps its three attempts' => sub {
    my $git = CountingGit->new(
        push_failure => { class => 'unreachable', remote => 'origin', reason => 'the connection was refused' },
        err => 'git push failed: Connection refused',
    );
    my ( $stderr, $err ) = capture_stderr( sub { DenyBoard->new( git => $git )->sync_after } );

    is $git->pushes, 3, 'all three attempts are made';
    like $stderr, qr/Push retry 2 of 3/, 'the retries are announced as before';
    like $stderr, qr/Push retry 3 of 3/, 'both of them';
    like $err, qr/Push failed after 3 attempts/, 'and the verdict is the exhausted-retries one';
    unlike $err, qr/denied/i, 'not a denial';
};

subtest 'sync_after: a failure of no recognised kind keeps three attempts' => sub {
    my $git = CountingGit->new(
        push_failure => { class => 'other', remote => 'origin', reason => 'who knows' },
    );
    my ( undef, $err ) = capture_stderr( sub { DenyBoard->new( git => $git )->sync_after } );
    is $git->pushes, 3, 'other is retried';
    unlike $err, qr/denied/i, 'and is not called a denial';
};

subtest 'sync_after: a git without push_failure behaves as before' => sub {
    my $git = PlainGit->new;
    is( ( $git->can('push_failure') ? 1 : 0 ), 0, 'the double really has no push_failure' );
    my ( $stderr, $err ) = capture_stderr( sub { DenyBoard->new( git => $git )->sync_after } );
    is $git->pushes, 3, 'three attempts';
    like $stderr, qr/Push retry 2 of 3/, 'retry banners';
    like $err, qr/Push failed after 3 attempts/, 'the old verdict';
    like $stderr, qr/PLAIN-FAILURE/, 'and the git error';
};

subtest 'sync_after: a failure with no recorded class is not a denial' => sub {
    # Without a class on the object the loop must not invent a denial: it
    # tries the ordinary three times.
    my $git = CountingGit->new( push_failure => undef );
    my ( undef, $err ) = capture_stderr( sub { DenyBoard->new( git => $git )->sync_after } );
    is $git->pushes, 3, 'no failure recorded: the ordinary three attempts';
    unlike $err, qr/denied/i, 'and no denial';
};

# ---------------------------------------------------------------------
# sync_push_foundation
# ---------------------------------------------------------------------
subtest 'sync_push_foundation: denied is tried once too' => sub {
    {
        package FoundationGit;
        our @ISA = ('CountingGit');
        sub push_foundation { $_[0]->push }
    }
    my $git = FoundationGit->new( push_failure => denied() );
    my ( undef, $err ) = capture_stderr( sub { DenyBoard->new( git => $git )->sync_push_foundation } );
    is $git->pushes, 1, 'one attempt';
    like $err, qr/denied/i, 'denied verdict';
    like $err, qr/no credentials for HTTPS/, 'with the reason';
    unlike $err, qr/was rejected by the remote/, 'not the per-ref rejection text';
};

# ---------------------------------------------------------------------
# SyncGuard insurance push
# ---------------------------------------------------------------------
sub guard_run {
    my ($git) = @_;
    my ( $stderr, $err );
    my $warned = '';
    ( $stderr, $err ) = capture_stderr( sub {
        local $SIG{__WARN__} = sub { $warned .= $_[0] };
        my $guard = App::karr::SyncGuard->new( git => $git );
        $guard->DESTROY;
        $guard->done;    # neutralise the scope-exit DESTROY
    } );
    return ( $stderr, $warned );
}

subtest 'SyncGuard: a denied insurance push is attempted once and warns denied' => sub {
    my $git = CountingGit->new( push_failure => denied() );
    my ( $stderr, $warned ) = guard_run($git);

    is $git->pushes, 1, 'one attempt (the old guard made three)';
    unlike $stderr, qr/Push retry/, 'no retry banner';
    like $warned, qr/denied/i, 'the warning says denied';
    like $warned, qr/no credentials for HTTPS/, 'with the reason';
    like $warned, qr/this clone is now read-only for the board/,
        'and that the clone is read-only now (one attempt is the pushes count above)';
    unlike $warned, qr/Push failed after 3 attempts/, 'not the exhausted-retries guidance';
};

subtest 'SyncGuard: an unreachable remote keeps its three attempts' => sub {
    my $git = CountingGit->new(
        push_failure => { class => 'unreachable', remote => 'origin', reason => 'the connection was refused' } );
    my ( $stderr, $warned ) = guard_run($git);
    is $git->pushes, 3, 'three attempts';
    like $stderr, qr/Push retry 3 of 3/, 'announced';
    like $warned, qr/Push failed after 3 attempts/, 'with the usual guidance';
    unlike $warned, qr/denied/i, 'and no denial';
};

subtest 'SyncGuard: a git without push_failure behaves as before' => sub {
    my $git = PlainGit->new;
    my ( undef, $warned ) = guard_run($git);
    is $git->pushes, 3, 'three attempts';
    like $warned, qr/Push failed after 3 attempts/, 'old guidance';
};
}

done_testing;
