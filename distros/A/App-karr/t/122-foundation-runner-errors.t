#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# karr-foundation: how the runner fails to start, or lose, an agent.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 122-foundation-runner-errors.t
# =========================================================================
{
    package K402::T122;
    use Test::More;
    local %ENV = %ENV;

# The fork override has to be in place before App::karr::Foundation::Runner is
# compiled, because a CORE::GLOBAL replacement only binds ops compiled after it.
# That is also why this lives in its own file: fork is unusable for the rest of
# the process afterwards, and the other error-message tests drive bin/karr
# through IPC::Open3.
our $FORK_FAILS;      # a package variable so the subtest below can localize it
our $LAST_CHILD_PID;  # ditto: how the parent below finds the real child to reap
BEGIN {
    *CORE::GLOBAL::fork = sub {
        return undef if $FORK_FAILS;
        my $pid = CORE::fork();
        $LAST_CHILD_PID = $pid if $pid;    # true only in the parent; child sees 0
        return $pid;
    };
}

use Test::More;
use File::Temp qw( tempdir );
use POSIX ();
use Path::Tiny qw( path );

use App::karr::Foundation::Runner;

# Ticket #77. App::karr::Foundation::Runner reported the three ways starting an
# agent command can fail at the OS level with croak, so each one handed the
# operator a line and a file inside karr:
#
#   pipe failed: Too many open files at /.../lib/App/karr/Foundation/Runner.pm line 67.
#   fork failed: Resource temporarily unavailable at /.../Runner.pm line 70.
#   open log: Permission denied at /.../Runner.pm line 83.
#
# "The kernel refused you a process" is an operator's problem, not a bug report,
# so the errno has to survive and the call site has to go.
#
# The pipe case is the one not exercised here: making pipe(2) fail means
# exhausting the descriptor table, and the soft limit on a normal box is a
# million. It shares its single line of code shape with the two below.

{
    # Stands in for App::karr::Foundation. The Runner holds it weakly, so the
    # caller has to keep it alive -- $foundation below is not a spare variable.
    package FakeFoundation;
    sub new                 { bless {}, shift }
    sub _stream_to_terminal { 0 }
    sub _prompt_for         { '' }
    sub _append_log         { }
    sub _say_verbose        { }
    sub dry_run             { 0 }
}

my $foundation = FakeFoundation->new;
my $runner     = App::karr::Foundation::Runner->new( foundation => $foundation );

subtest 'a refused fork is reported without a karr source location' => sub {
    my $repo = path( tempdir( CLEANUP => 1 ) );

    local $FORK_FAILS = 1;
    eval { $runner->_run_command( $repo, { command => 'true', max_runtime => 5 } ) };
    my $err = $@;

    ok $err, 'the run fails';
    like $err, qr/^fork failed: /, 'and says which call refused';
    unlike $err, qr/ at \S+ line \d+/, 'no "at FILE line N." suffix'
        or diag "error was:\n$err";
    unlike $err, qr/Runner\.pm/, 'no karr module path'
        or diag "error was:\n$err";
    is scalar( grep { length } split /\n/, $err ), 1, 'exactly one line'
        or diag "error was:\n$err";
};

subtest 'a log file that cannot be opened is reported the same way' => sub {
    my $repo = path( tempdir( CLEANUP => 1 ) );
    # A directory where the log belongs: open '>>' fails with EISDIR whatever
    # the caller's privileges are, so this holds for root too. In a real run the
    # foundation's own _append_log reaches the same path first; the Runner still
    # owes a clean message for the case where it does not.
    $repo->child('.karr.log')->mkpath;

    # Unlike the subtest above, this one does not set $FORK_FAILS -- it does not
    # need to. Since ticket #147 the log is opened before the fork, so the
    # failure below happens with no child in existence at all.
    local $LAST_CHILD_PID;
    eval { $runner->_run_command( $repo, { command => 'true', max_runtime => 5 } ) };
    my $err = $@;

    ok $err, 'the run fails';
    like $err, qr/^open log /, 'and says it was the log';
    like $err, qr/\Q@{[ $repo->child('.karr.log') ]}\E/,
        'naming the file, which the croak never did';
    unlike $err, qr/ at \S+ line \d+/, 'no "at FILE line N." suffix'
        or diag "error was:\n$err";
    unlike $err, qr/Runner\.pm/, 'no karr module path'
        or diag "error was:\n$err";

    # Ticket #143 made this subtest reap the child the pre-#147 Runner forked
    # before it died here, because a child that failed before its exec left no
    # trace but Test::Builder's "Forked inside subtest, but subtest never
    # finished!" on the shared STDERR -- never a counted failure, so the file
    # stayed green regardless. Ticket #147 moved the log open in front of the
    # fork, so there is now nothing to reap, and that is what this pins: the
    # error above is raised with no agent started. The block below covers the leak itself.
    is $LAST_CHILD_PID, undef, 'the failure happened before any fork'
        or diag "a child was forked before the log open failed: $LAST_CHILD_PID";
    SKIP: {
        skip 'no process groups on MSWin32', 1 if $^O eq 'MSWin32';
        is waitpid( -1, POSIX::WNOHANG() ), -1, 'and no child of this process is left over'
            or diag 'the refused run left a child behind';
    }
    if ( defined $LAST_CHILD_PID ) {    # a regression must not litter the box
        kill 'KILL', $LAST_CHILD_PID;
        waitpid( $LAST_CHILD_PID, 0 );
    }
};
}

# =========================================================================
# 148-foundation-runner-child-leak.t
# =========================================================================
{
    package K402::T148;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'karr-foundation cannot run agents on MSWin32', 1 if $^O eq 'MSWin32';

# Ticket #147. App::karr::Foundation::Runner::_run_command owes a waitpid to
# every child it forks, and two calls that can throw sat between the two:
#
#   1. the parent opened .karr.log *after* the fork, so an unopenable log
#      croaked with the agent already exec'd;
#   2. the TIMEOUT line was appended to that log *before* the SIGTERM/SIGKILL,
#      so a log that went away during a run (the agent's own doing, e.g.)
#      skipped the only thing that stops a hung agent.
#
# Neither is fatal to the process, which is what makes it expensive:
# _run_command is called from _drain_repo, which App::karr::Foundation's
# _process_repo wraps in try/catch ("drain error in $repo") and _release_lock's
# the board anyway. The run continues to the next board, so every affected board
# leaves a live, unwatched agent behind and looks unlocked to the next tick.
#
# The fork override of the block above records the child in its own package
# variable, which this block reads.

use Test::More;
use POSIX qw( WNOHANG );
use Path::Tiny qw( tempdir );

use App::karr::Foundation;
use App::karr::Foundation::Runner;

# FakeFoundation is the one the block above defines: its _append_log never
# throws. The real one writes the START line to the very file the subtest below
# breaks and would die there first -- which is why this window was hard to see,
# not why it was safe: it is the Runner's own open that has to happen before the
# fork.

# Reap or kill whatever a regression leaves behind, so a failing run of this
# file does not also litter the machine. Only touches a pid that is still ours:
# once the library has reaped it, the number may belong to somebody else.
sub cleanup_child {
    my ($pid) = @_;
    return unless defined $pid;
    return if waitpid( $pid, WNOHANG ) != 0;
    kill 'KILL', $pid;
    waitpid( $pid, 0 );
}

subtest 'a log lost mid-run does not cost the agent its SIGTERM and its reap' => sub {
    # The reachable half: the log is writable when the run starts, so the
    # foundation's START line lands and the agent is forked -- and then the
    # agent itself replaces .karr.log with a directory and hangs past
    # max_runtime. The TIMEOUT append then fails, in the window between the tee
    # loop and the waitpid. `exec` in the command matters: without it /bin/sh
    # keeps the sleep as a grandchild that survives the kill, and this test
    # would litter the box.
    my $f    = App::karr::Foundation->new( _config_data => {} );
    my $repo = tempdir( CLEANUP => 1 );
    my $cmd  = 'rm -f .karr.log; mkdir .karr.log; exec sleep 30';

    local $K402::T122::LAST_CHILD_PID;
    my @warnings;
    my $ok = do {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        eval { $f->_run_command( $repo, { max_runtime => 1 }, $cmd ); 1 };
    };
    my $err = $@;

    ok !$ok, 'the broken log still fails the run for this board'
        or diag 'the run reported success over an unwritable log';
    like $err, qr/\.karr\.log/, 'and the error names the log';

    ok defined $K402::T122::LAST_CHILD_PID, 'the agent really was forked'
        or diag 'nothing forked -- this subtest is not exercising the window';

    SKIP: {
        skip 'nothing was forked', 3 unless defined $K402::T122::LAST_CHILD_PID;

        is waitpid( $K402::T122::LAST_CHILD_PID, WNOHANG ), -1,
            'the library reaped the agent: it is no longer a child of this process'
            or diag "pid $K402::T122::LAST_CHILD_PID is still ours -- alive, or a zombie";
        is kill( 0, $K402::T122::LAST_CHILD_PID ), 0, 'and it is not running any more'
            or diag "pid $K402::T122::LAST_CHILD_PID survived the run";
        ok scalar( grep { /cannot write .*\.karr\.log/ } @warnings ),
            'the TIMEOUT line it could not write is reported, not swallowed'
            or diag "warnings were:\n@warnings";
    }

    cleanup_child($K402::T122::LAST_CHILD_PID);
    is waitpid( -1, WNOHANG ), -1, 'no child of this process is left over'
        or diag 'the timed-out run left a child behind';
};
}
}

done_testing;
