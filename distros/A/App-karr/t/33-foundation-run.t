#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
BEGIN { plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32' }

# karr-foundation: the runner and its agent processes.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 33-foundation-run.t
# =========================================================================
{
    package K402::T33;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Foundation;

# Isolate HOME so the default ~/.config/karr-foundation/config.yml path
# cannot resolve to a real file on the machine running the tests. Every
# _run_command call below reaches it through _prompt_for (no prompt/ticket
# override is given), so this covers the whole file rather than one subtest
# the way t/30-foundation.t does.
local $ENV{HOME} = tempdir( CLEANUP => 1 );

my $f = App::karr::Foundation->new;

subtest 'captures output and exit code, appends to .karr.log' => sub {
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my ( $code, $out ) = $f->_run_command( $repo, { max_runtime => 60 }, 'echo hello-karr' );
  is $code, 0, 'exit code 0';
  like $out, qr/hello-karr/, 'stdout captured into in-memory buffer';
  like $repo->child('.karr.log')->slurp_utf8, qr/hello-karr/, 'output also appended to .karr.log';
};

subtest 'non-zero exit code propagates' => sub {
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my ( $code, $out ) = $f->_run_command( $repo, { max_runtime => 60 }, 'exit 7' );
  is $code, 7, 'exit code 7 propagated';
};

subtest 'merges stderr into the captured output' => sub {
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my ( $code, $out ) = $f->_run_command( $repo, { max_runtime => 60 }, 'echo oops >&2' );
  like $out, qr/oops/, 'stderr merged into output';
};

subtest 'max_runtime: 0 disables the timeout' => sub {
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my ( $code, $out ) = $f->_run_command( $repo, { max_runtime => 0 }, 'echo nolimit' );
  is $code, 0, 'runs to completion with no deadline';
  like $out, qr/nolimit/, 'output captured under undef-timeout path';
};
}

# =========================================================================
# 151-foundation-shell-expansion.t
# =========================================================================
{
    package K402::T151;
    use Test::More;
    local %ENV = %ENV;

# Ticket #159. App::karr::Foundation::Runner::_run_command used to splice %ENV
# into the command string in Perl before handing it to /bin/sh -c:
#
#   $command =~ s/\$\{(\w+)\}/$ENV{$1} \/\/ ''/ge;
#   $command =~ s/\$(\w+)/$ENV{$1} \/\/ ''/ge;
#
# PROMPT, KARR_REPO and KARR_ROLE are exported into the child's environment
# anyway, so the shell could expand them itself -- and safely, because it does
# not rescan an expanded value for substitutions. Splicing first meant the shell
# parsed the *values*, with two consequences this file pins:
#
#   1. a prompt is board content written in Markdown, so its backtick spans and
#      $(...) ran as commands, in the board's own directory, and the agent then
#      received an instruction nobody wrote;
#   2. the substitution reached inside single quotes, where sh guarantees a
#      literal, so the output-shaping technique the foundation POD documents
#      (`... | jq -r '...'`) broke silently: awk '{print $2}' arrived at awk as
#      '{print }'.
#
# Both halves need a real fork and a real /bin/sh, so they go through
# _run_command rather than a unit test of a substitution that should not exist.

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use Path::Tiny qw( tempdir );

use App::karr::Foundation;

# _stream_to_terminal is pinned off: on a TTY the runner tees the agent's output
# to STDOUT, which under prove would be TAP.
my $f = App::karr::Foundation->new(
  _config_data        => {},
  _stream_to_terminal => 0,
);

subtest 'a prompt is data: backticks and $(...) in it are not executed' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  my $tick = $repo->child('RAN-BACKTICK');
  my $dollar = $repo->child('RAN-DOLLAR-PAREN');

  my $prompt = "Run `touch $tick` and \$(touch $dollar), keep it under \$500";

  my ( $code, $out ) = $f->_run_command(
    $repo,
    { prompt => $prompt, max_runtime => 60 },
    'printf "%s" "$PROMPT"',
  );

  is $code, 0, 'command ran';
  ok !$tick->exists,   'the backtick span was not executed';
  ok !$dollar->exists, 'the $(...) was not executed';
  is $out, $prompt,
    'the agent receives the prompt verbatim, $500 and all';
};

subtest q{single quotes protect $2: awk '{print $2}' reaches awk} => sub {
  my $repo = tempdir( CLEANUP => 1 );

  # POSIX awk; if this ever fails to *run*, check that awk exists before
  # reading it as a regression.
  my ( $code, $out ) = $f->_run_command(
    $repo,
    { max_runtime => 60 },
    q{echo "alpha beta" | awk '{print $2}'},
  );

  is $code, 0, 'command ran';
  is $out, "beta\n",
    'the single-quoted awk program is passed through untouched';
};

subtest 'the variables a template may reference all still expand' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  local $ENV{KARR_TEST_INHERITED} = 'from-parent';

  my ( $code, $out ) = $f->_run_command(
    $repo,
    { prompt => 'PROMPT-VALUE', max_runtime => 60 },
    'printf "%s|%s|%s|%s|[%s]"'
      . ' "$PROMPT" "${KARR_REPO}" "$KARR_ROLE"'
      . ' "$KARR_TEST_INHERITED" "$KARR_TEST_NEVER_SET"',
  );

  is $code, 0, 'command ran';
  is $out, "PROMPT-VALUE|$repo|agent|from-parent|[]",
    'PROMPT, ${VAR} braced form, KARR_ROLE, an inherited var; unset is empty';
};

subtest 'the synthesized claude command hands the prompt over as one argument'
  => sub {
  my $bin_dir = tempdir( CLEANUP => 1 );
  my $bin     = $bin_dir->child('fake-claude');
  $bin->spew_utf8( <<'SH' );
#!/bin/sh
printf 'argc=%s\n' "$#"
for a in "$@"; do printf 'arg=[%s]\n' "$a"; done
SH
  chmod 0755, "$bin" or die "chmod $bin: $!";

  my $repo = tempdir( CLEANUP => 1 );
  $repo->child('globbed.txt')->spew_utf8('x');   # something for * to catch
  my $ran = $repo->child('RAN');

  # Everything a Markdown prompt throws at a shell: a glob, a backtick span,
  # word-splitting whitespace, a metacharacter and an apostrophe.
  my $prompt = "Pick * next; run `touch $ran`, mind the spaces, don't quote";

  my $karr = {
    claude      => 1,
    claude_bin  => "$bin",
    prompt      => $prompt,
    max_runtime => 60,
  };

  my $cmd = $f->_agent_command( $repo, $karr );
  like $cmd, qr/-p "\$PROMPT"/,
    'the synthesized template quotes $PROMPT for the shell';

  my ( $code, $out ) = $f->_run_command( $repo, $karr, $cmd );

  is $code, 0, 'command ran';
  like $out, qr/^argc=6$/m,
    'six arguments: the prompt was neither word-split nor globbed';
  like $out, qr/\Qarg=[$prompt]\E/,
    'the prompt arrives as exactly one argument, verbatim';
  ok !$ran->exists, 'and its backtick span did not run';
};

subtest 'the START log line records the template handed to /bin/sh' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  my $cmd  = 'printf "%s" "$PROMPT" >/dev/null';

  $f->_run_command( $repo, { prompt => 'PROMPT-VALUE', max_runtime => 60 }, $cmd );

  my ($start) = grep { /START command=/ }
    split /\n/, $repo->child('.karr.log')->slurp_utf8;

  like $start, qr/\QSTART command=$cmd\E/,
    'the template is logged verbatim';
  unlike $start, qr/PROMPT-VALUE/,
    'not the substituted result: env values stay out of .karr.log';
};
}

# =========================================================================
# 161-foundation-deadline-on-eof.t
# =========================================================================
{
    package K402::T161;
    use Test::More;
    local %ENV = %ENV;

# Ticket #161. Foundation::Runner::_run_command armed the max_runtime
# deadline only inside the IO::Select read loop. A child that closed its
# stdout/stderr while still running -- the canonical
# `exec >/dev/null 2>&1; sleep N` an operator writes to keep their own
# agent log -- gave the parent EOF, the parent left the loop with
# $timed_out == 0 and entered a bare `waitpid($pid, 0)`. No deadline, no
# WNOHANG. .karr.lock stayed held, every later board in the same run
# waited behind it, and an unattended run could stall indefinitely.
#
# The fix is a deadline that is independent of the read loop: SIGALRM
# sets a flag, and the post-EOF reap polls with WNOHANG against the wall
# clock and escalates to the SIGTERM/SIGKILL pair once max_runtime has
# elapsed. The post-EOF reap is what closes the gap the bug describes.
#
# The first subtest pins the gap: _run_command with max_runtime=1 and the
# EOF-before-deadline command must come back inside max_runtime, not at the
# agent's natural end, and with the SIGTERM exit code (128+15=143), so a
# stalled agent still surfaces as a failure rather than a successful run.
# The second is the control: an EOF agent that ends on its own is clean. An
# agent that holds the pipe open instead (the alarm path) is the first subtest
# of the 352-foundation-grace-reap block below.

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Foundation;

subtest 'deadline is enforced after EOF -- the run returns inside max_runtime' => sub {
    # Exact command from the ticket body: it closes stdout and stderr so
    # the parent's read loop hits EOF, then keeps sleeping past max_runtime.
    # Old code returned at t+20 with exit=0; new code returns shortly after
    # t+1 with exit=143 (128+SIGTERM, the timeout-path exit code).
    my $repo = path( tempdir( CLEANUP => 1 ) );
    my $f    = App::karr::Foundation->new( _config_data => {} );

    my $start = time;
    my ( $code, $out ) = $f->_run_command(
        $repo, { max_runtime => 1 }, 'exec >/dev/null 2>&1; sleep 20',
    );
    my $elapsed = time - $start;

    ok $elapsed < 10,
        "the run returns inside max_runtime (took ${elapsed}s; would be 20 with the bug)"
        or diag "the runner waited for the agent's sleep -- deadline was not enforced after EOF";
    isnt $code, 0, "an agent that exceeded max_runtime is not booked as exit 0"
        or diag "exit code is 0 -- the deadline path never ran, this is the ticket #164 shape";
    is $code, 143, 'the run is reported as 128+SIGTERM, the timeout-path convention';

    my @timeouts = map { /\A\[[^]]+\] \d+: (TIMEOUT.*)\z/ ? $1 : () }
        split /\n/, $repo->child('.karr.log')->slurp_utf8;
    is scalar @timeouts, 1, 'the post-EOF timeout writes exactly one TIMEOUT line';
    like $timeouts[0] // '',
        qr/\ATIMEOUT after \d+s -- sending SIGTERM to (\d+) \(group -\1\)\z/,
        'the post-EOF TIMEOUT line has the standard timeout wording';
};

# A control: an EOF agent that finishes on its own well inside max_runtime
# is reported as a clean exit, NOT a timeout. The fix must not over-trigger
# on the post-EOF path -- it has to be a deadline, not "anything that EOFs
# is suspicious".
subtest 'EOF agent that exits naturally is reported as a clean run' => sub {
    my $repo = path( tempdir( CLEANUP => 1 ) );
    my $f    = App::karr::Foundation->new( _config_data => {} );

    my ( $code, $out ) = $f->_run_command(
        $repo, { max_runtime => 30 }, 'exec >/dev/null 2>&1; exit 0',
    );

    is $code, 0, 'clean exit is reported as 0, not 128+SIGTERM'
        or diag "the EOF-then-exit path is being booked as a timeout ($code)";
};
}

# =========================================================================
# 148-foundation-runner-group-kill.t
# =========================================================================
{
    package K402::T148;
    use Test::More;
    local %ENV = %ENV;

# Ticket #148. Foundation::Runner::_run_command used to kill only the shell
# it exec'd: `kill 'TERM', $pid; waitpid $pid, 0`. When the agent's command
# string had a pipeline, a `;` or a `&`, the real agent was the shell's
# *child*, not the shell itself. Killing the shell reparented the agent to
# init, waitpid reaped the (now dead) shell, and the agent ran unbounded
# against the board. Concretely: t/33-foundation-run.t used to leave a
# `sleep 30` behind on every run of the suite, because the test's own
# `sleep 30` was the agent.
#
# The fix is a process group around the agent, with the timeout signalling
# the group rather than the pid. setpgid(0,0) in the child puts the agent
# in a group whose pgid is its own pid; the parent signals that group with
# kill 'TERM', -$pid. SIGTERM is catchable so we give it 2s, then SIGKILL
# the same group.
#
# The test below reproduces the original failure shape with a command
# whose shell forks before exec: `sleep 30 & exec sleep 30`. Without the
# fix, the backgrounded `sleep 30` is reparented to init and survives the
# runner. With the fix, both the shell and its backgrounded child are in
# the same process group (because they were forked before setpgid(0,0) ran
# in the grandchild), and the SIGTERM/SIGKILL pair reaches both.
#
# The agent writes down its own pid ($$, which exec keeps) and the
# backgrounded sleep's ($!) in the directory it runs in; the test reads a
# process group with getpgrp(PID), which is getpgid(2), and liveness with
# kill 0. It used to scan /proc for them instead, and /proc is
# Linux-shaped where it exists at all: on FreeBSD the directory is there
# and empty, so the agent was never found and the orphan check passed
# without looking (k350).

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use POSIX qw( WNOHANG );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use lib "t/lib";
use TestProc qw( proc_running );

use App::karr::Foundation;

# A pid the agent wrote with `echo`, once the whole line is there: the
# shell's redirection creates the file before echo writes into it.
sub read_pid {
    my ($file) = @_;
    return unless -e $file;
    my $content = eval { $file->slurp_utf8 } // return;
    return $content =~ /\A([0-9]+)\n\z/ ? $1 : undef;
}

sub wait_for_pid {
    my ( $file, $max ) = @_;
    my $end = time + $max;
    while ( time < $end ) {
        my $pid = read_pid($file);
        return $pid if $pid;
        select undef, undef, undef, 0.05;
    }
    return;
}

# A killed process stays visible to kill 0 until whoever inherited it
# reaps it, so give that a moment. A stranger handed the same pid within
# these few seconds could only make this fail, never pass.
sub gone_within {
    my ( $pid, $max ) = @_;
    my $end = time + $max;
    while ( time < $end ) {
        return 1 unless proc_running($pid);
        select undef, undef, undef, 0.05;
    }
    return 0;
}

sub reap_wait {
    my ( $pid, $max ) = @_;
    # The runner already reaped its child. We are reaping what *we* forked,
    # which is the test process's own background helpers.
    my $end = time + $max;
    while ( time < $end ) {
        my $w = waitpid( $pid, WNOHANG );
        return 1 if $w > 0 || $w < 0;
        select undef, undef, undef, 0.05;
    }
    kill 'KILL', $pid;
    waitpid( $pid, 0 );
    return 1;
}

subtest 'backgrounded sleep is killed by the timeout, not reparented to init' => sub {
    my $repo = path( tempdir( CLEANUP => 1 ) );

    # The agent: a shell that forks a sleep into the background, then
    # execs a foreground sleep. The backgrounded sleep is the regression
    # we want to see killed -- under the old code it was reparented to
    # init and lived for 30s after the runner returned.
    my $cmd = 'sleep 30 & echo $! > bg.pid; exec sleep 30';

    my $f = App::karr::Foundation->new( _config_data => {} );
    my $start = time;
    my ( $code, $out ) = $f->_run_command(
        $repo, { max_runtime => 1 }, $cmd,
    );
    my $elapsed = time - $start;

    # The runner should report SIGTERM death and have killed the agent
    # promptly -- not waited 30s for the foreground sleep to finish.
    is $code, 143, 'timed-out run reports 128+SIGTERM';
    ok $elapsed < 10, "killed promptly (took ${elapsed}s)"
        or diag "the runner waited the full sleep -- group kill is broken";

    # The bug-shaped check: the sleep the agent backgrounded must not
    # outlive the run. Under the old code it was still running, now a child
    # of init, for the rest of its 30 seconds.
    my $bg_pid = read_pid( $repo->child('bg.pid') );
    ok $bg_pid, 'the agent wrote down the pid of the sleep it backgrounded'
        or diag 'without it there is nothing to look for';

    SKIP: {
        skip 'no backgrounded sleep to look for', 1 unless $bg_pid;
        ok gone_within( $bg_pid, 5 ),
            "the backgrounded sleep ($bg_pid) did not outlive the run"
            or do {
                diag "pid $bg_pid is still running -- the group kill missed it";
                kill 'KILL', $bg_pid;
            };
    }
};

# Group identity: the agent's pgid must equal its own pid, because the
# runner relies on `kill 'TERM', -$pgid` to signal the whole group. We
# spawn the runner, read the group of the pid the agent wrote down while
# it is alive, and confirm pgid == pid.
subtest 'runner puts the agent in a process group whose pgid is its own pid' => sub {
    my $repo = path( tempdir( CLEANUP => 1 ) );
    # $$ in the shell is the pid the runner forked; exec keeps it.
    my $cmd  = 'echo $$ > agent.pid; exec sleep 5';

    # Fork a child that drives the runner; the parent watches the agent.
    my $driver_pid = fork // die "fork driver: $!";
    if ( $driver_pid == 0 ) {
        # child driver
        my $f = App::karr::Foundation->new( _config_data => {} );
        $f->_run_command( $repo, { max_runtime => 8 }, $cmd );
        exit 0;
    }

    my $agent_pid = wait_for_pid( $repo->child('agent.pid'), 5 );

    ok $agent_pid, 'found the agent process'
        or diag 'the agent the driver started never wrote agent.pid';

    SKIP: {
        skip 'no agent to inspect', 2 unless $agent_pid;

        my $pgid = getpgrp($agent_pid);
        is $pgid, $agent_pid,
            "agent's pgid equals its own pid ($agent_pid); runner can signal the group"
            or diag "agent $agent_pid has pgid $pgid -- group kill would miss";

        # And it is not the test's group -- the runner has to create a
        # *new* group, not inherit ours, otherwise SIGTERM to the group
        # would also signal the test.
        isnt $pgid, getpgrp(), 'agent is in a new group, not the test\'s';
    }

    # Stop the agent instead of leaving its sleep behind, then let the
    # driver finish. An agent that got no group of its own leaves no group
    # -$agent_pid to signal: a no-op then, never a signal to ours.
    kill 'TERM', -$agent_pid if $agent_pid;
    reap_wait( $driver_pid, 10 );
};
}

# =========================================================================
# 164-foundation-signal-exit.t
# =========================================================================
{
    package K402::T164;
    use Test::More;
    local %ENV = %ENV;

# Ticket #164. Foundation::Runner used `$exit_code = $? >> 8` directly,
# which is 0 for any child that died from a signal. `$? & 127` was
# never inspected. An agent killed by the OOM-killer, an external
# SIGTERM, or SIGSEGV was booked as a clean exit-0 run -- no
# last_error, no cooldown backoff, last_exit: 0, and the next cron
# tick re-launched at full rate. Exactly the failure mode the cooldown
# exists for was the one that never triggered it.
#
# The fix is _classify_exit in Foundation/Runner.pm: read both halves
# of $?, surface a signal death as 128 + signum (the shell convention),
# fall through to the high-bits path otherwise. The timeout path's exit
# code (143, 128+SIGTERM) already used this convention; #164 pins the
# classifier for every signal, including the ones we don't fire
# ourselves.
#
# Tests below cover the classifier directly (cheap) and one end-to-end
# shape: an agent exec'd into a wrapper that execs sleep, killed
# externally with SIGKILL (standing in for the OOM-killer -- no
# special setup required), and the runner reports 128+SIGKILL = 137.

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use POSIX qw( WNOHANG SIGTERM SIGKILL SIGSEGV SIGINT );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Foundation;
use App::karr::Foundation::Runner;

# -----------------------------------------------------------------------
# Unit: _classify_exit
# -----------------------------------------------------------------------

# waitpid(2) encodes the child's exit as `$?`: for a normal exit, the high
# 8 bits are the exit code (low 8 are 0); for a signal death, the low 7
# bits are the signal number (high bits are 0). The runner reads `$?`
# directly, so the unit test feeds it the same encoding.

sub _status_from_exit {
    my ($code) = @_;
    return ($code & 0xff) << 8;
}

sub _status_from_signal {
    my ($sig) = @_;
    return $sig & 0x7f;
}

subtest 'classify_exit: a clean exit code passes through unchanged' => sub {
    my $runner = App::karr::Foundation::Runner->new(
        foundation => App::karr::Foundation->new( _config_data => {} ),
    );
    is $runner->_classify_exit( _status_from_exit(0) ),   0,   'exit 0';
    is $runner->_classify_exit( _status_from_exit(7) ),   7,   'exit 7';
    is $runner->_classify_exit( _status_from_exit(255) ), 255, 'exit 255';
    is $runner->_classify_exit( undef ), 0,  'undef treated as no-status';
};

subtest 'classify_exit: a signal death becomes 128 + signum' => sub {
    my $runner = App::karr::Foundation::Runner->new(
        foundation => App::karr::Foundation->new( _config_data => {} ),
    );

    is $runner->_classify_exit( _status_from_signal(SIGTERM) ), 128 + SIGTERM,
        'SIGTERM => 143';
    is $runner->_classify_exit( _status_from_signal(SIGKILL) ), 128 + SIGKILL,
        'SIGKILL => 137 (the OOM-killer case)';
    is $runner->_classify_exit( _status_from_signal(SIGSEGV) ), 128 + SIGSEGV,
        'SIGSEGV => 139';
    is $runner->_classify_exit( _status_from_signal(SIGINT)  ), 128 + SIGINT,
        'SIGINT  => 130';
};

# -----------------------------------------------------------------------
# Integration: an agent killed externally
# -----------------------------------------------------------------------

# To kill the runner's agent (not some other fork in the test process)
# we wrap the agent in a tiny Perl wrapper that records its own pid and
# then execs into /bin/sleep. The runner's fork of this wrapper sees
# stdout as a child pid, the wrapper writes the pid to a file the test
# polls, and the test sends SIGKILL to that pid.

sub write_agent_wrapper {
    my ( $scratch, $real_command ) = @_;
    my $wrapper = $scratch->child('agent-wrapper.pl');
    $wrapper->spew_utf8(<<PERL);
use strict;
use warnings;
use Path::Tiny qw(path);
my \$scratch = path("$scratch");
\$scratch->child('agent.pid')->spew_utf8("\$\$\n");
exec '$real_command';
PERL
    return $wrapper;
}

sub write_driver {
    my ( $scratch, $wrapper_path ) = @_;
    my $lib = path('lib')->absolute->stringify;
    my $driver = $scratch->child('driver.pl');
    $driver->spew_utf8(<<PERL);
use strict;
use warnings;
use lib '$lib';
use App::karr::Foundation;
use Path::Tiny qw(path);

my \$scratch = path("$scratch");
my \$repo    = \$scratch->child('repo');

my \$f = App::karr::Foundation->new( _config_data => {} );
\$f->_run_command(\$repo, { max_runtime => 30 }, 'exec $^X $wrapper_path');
exit 0;
PERL
    return $driver;
}

sub reap_wait {
    my ( $pid, $max ) = @_;
    $max //= 10;
    my $end = time + $max;
    while ( time < $end ) {
        my $w = waitpid( $pid, WNOHANG );
        return $w if $w > 0 || $w < 0;
        select undef, undef, undef, 0.05;
    }
    diag "driver $pid did not exit within ${max}s; killing";
    kill 'KILL', $pid;
    waitpid( $pid, 0 );
    return -1;
}

# No agent pid means no agent to kill, and nothing below can be checked --
# but the driver is still running its _run_command, so it is stopped here
# rather than left behind. This used to BAIL_OUT, which ended the whole
# suite and orphaned the driver (k353, the way the k163 shutdown test already did it); the
# second subtest went on with an undefined pid instead, and kill with an
# undefined pid is kill 0 -- this test's own process group.
sub no_agent {
    my ($dpid) = @_;
    diag 'no agent pid recorded -- the runner did not fork, or the driver '
       . 'did not get that far';
    kill 'KILL', $dpid;
    waitpid( $dpid, 0 );
    return;
}

sub wait_for_pid_file {
    my ( $pid_file, $timeout ) = @_;
    my $pid;
    my $end = time + $timeout;
    while ( time < $end && !$pid ) {
        if ( -e $pid_file ) {
            my $content = $pid_file->slurp_utf8;
            chomp $content;
            $pid = $content if $content =~ /^\d+$/;
        }
        select undef, undef, undef, 0.05;
    }
    return $pid;
}

subtest 'agent killed by SIGKILL is reported as 128+SIGKILL, not exit 0' => sub {
    my $scratch = path( tempdir( CLEANUP => 1 ) );
    my $repo    = $scratch->child('repo');
    $repo->mkpath;
    $repo->child('.karr.log')->touch;
    my $pid_file = $scratch->child('agent.pid');

    my $wrapper = write_agent_wrapper( $scratch, '/bin/sleep 20' );
    my $driver  = write_driver( $scratch, $wrapper );

    my $dpid = fork;
    die "fork: $!" unless defined $dpid;
    if ( $dpid == 0 ) {
        exec( $^X, "$driver" ) or die;
    }

    my $agent_pid = wait_for_pid_file( $pid_file, 15 );
    ok $agent_pid, 'agent was forked (pid file populated)'
        or return no_agent($dpid);

    select undef, undef, undef, 0.1;
    ok kill( 0, $agent_pid ), 'agent is alive in /proc before the kill';

    # External SIGKILL -- the OOM-killer shape.
    kill 'KILL', $agent_pid;

    reap_wait($dpid);

    my $log = -e $repo->child('.karr.log') ? $repo->child('.karr.log')->slurp_utf8 : '';
    like $log, qr/END elapsed=\d+s exit=(\d+)/, 'log has END line'
        or diag "log was: $log";

    my ($reported) = $log =~ /END elapsed=\d+s exit=(\d+)/;
    is $reported, 128 + SIGKILL,
        "exit code in log is 128+SIGKILL=137 (was: $reported)"
        or diag "runner reported $reported for a SIGKILLed agent -- bug #164 still present";

    isnt $reported, 0,
        'the SIGKILLed agent is NOT booked as exit 0'
        or diag 'agent was killed by SIGKILL but runner said exit 0';
};
}

# =========================================================================
# 352-foundation-grace-reap.t
# =========================================================================
{
    package K402::T352;
    use Test::More;
    local %ENV = %ENV;

# Ticket k352. Stopping an agent is SIGTERM to its process group, up to two
# seconds of grace, then SIGKILL -- in Runner's timeout path and in
# Foundation's shutdown handler alike. The grace loops asked kill(0, $pid)
# whether the agent was gone. The agent is the stopping process's own child,
# and a child that has exited but is not reaped yet is a zombie, which still
# answers kill 0: so every stop ran the whole grace, even for an agent that
# died the moment it got SIGTERM. Both now share Runner::_stop_agent, which
# reaps with waitpid(WNOHANG) and ends the grace once the group is empty.
#
# The grace is measured from the moment the stop begins, not from the start
# of the run, so a slow fork or a late alarm cannot hide it. The old loop
# waited until time() had passed int(time) + 2 -- never less than one whole
# second -- so the bound below is red against it on any machine; a machine
# that cannot deliver SIGTERM to a sleep and reap it in 0.75 s fails here too,
# which is the limit this file states.

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use POSIX qw( WNOHANG );
use Time::HiRes ();
use Path::Tiny qw( path tempdir );
use lib 't/lib';
use TestProc qw( proc_running );

use App::karr::Foundation;

my $FAST = 0.75;

# Run $command with a one-second max_runtime and return its exit code, the
# repo, and the seconds between the TIMEOUT line (written right before the
# stop) and _run_command's return.
sub timed_out_run {
  my ( $command ) = @_;
  my $f    = App::karr::Foundation->new( _config_data => {} );
  my $repo = tempdir( CLEANUP => 1 );

  my $stop_began;
  my $orig = \&App::karr::Foundation::_append_log;
  no warnings 'redefine';
  local *App::karr::Foundation::_append_log = sub {
    $stop_began = Time::HiRes::time() if $_[2] =~ /\ATIMEOUT /;
    goto &$orig;
  };
  use warnings 'redefine';

  my ( $code, $out ) = $f->_run_command( $repo, { max_runtime => 1 }, $command );
  my $grace = defined $stop_began ? Time::HiRes::time() - $stop_began : undef;
  return ( $code, $repo, $grace, $out );
}

subtest 'Runner timeout: an agent that dies on SIGTERM ends the grace at once' => sub {
  # The silent agent that holds the pipe open (k161, k353): the read loop never
  # sees EOF, and output is not what keeps the deadline alive.
  my ( $code, $repo, $grace, $out ) = timed_out_run('exec sleep 30');
  is $code, 143, 'the run is reported as 128+SIGTERM';
  ok !length $out, 'no output was produced';
  ok defined $grace, 'the run took the timeout path' or return;
  cmp_ok $grace, '<', $FAST,
    sprintf( 'the stop took %.2fs, not the two-second grace', $grace )
    or diag 'the agent was a zombie the grace loop could not tell from a live one';
  is waitpid( -1, WNOHANG ), -1, 'the agent was reaped, nothing is left over';
};

subtest 'Runner timeout: an agent that ignores SIGTERM still gets SIGKILL' => sub {
  # trap '' is inherited across exec: the sleep ignores SIGTERM.
  my ( $code, $repo, $grace ) = timed_out_run(q{trap '' TERM; exec sleep 30});
  is $code, 143, 'the run is reported as 128+SIGTERM';
  ok defined $grace, 'the run took the timeout path' or return;
  cmp_ok $grace, '>=', 1, sprintf( 'it got its grace first (%.2fs)', $grace );
  cmp_ok $grace, '<', 10, 'and was killed after it';
  is waitpid( -1, WNOHANG ), -1, 'the agent was reaped, nothing is left over';
};

subtest 'Runner timeout: a grandchild that outlives the agent is not cut short' => sub {
  # The agent dies on SIGTERM at once; its backgrounded subshell ignores it.
  # Ending the grace with the agent would skip the SIGKILL the grandchild
  # needs -- it has to wait for the whole group.
  my ( $code, $repo, $grace ) = timed_out_run(
    q{( trap '' TERM; exec sleep 30 ) & echo $! > grandchild.pid; exec sleep 30});
  is $code, 143, 'the run is reported as 128+SIGTERM';
  ok defined $grace, 'the run took the timeout path' or return;
  my ($gc) = ( eval { $repo->child('grandchild.pid')->slurp_utf8 } // '' ) =~ /\A([0-9]+)\n\z/;
  ok $gc, 'the grandchild wrote its pid' or return;
  cmp_ok $grace, '>=', 1, sprintf( 'the grace waited for the grandchild (%.2fs)', $grace );
  my $end = time + 3;
  select undef, undef, undef, 0.05 while proc_running($gc) && time < $end;
  ok !proc_running($gc), 'the grandchild got its SIGKILL'
    or do { diag "grandchild $gc survived the stop"; kill 'KILL', $gc };
};

subtest 'shutdown handler: SIGTERM to foundation does not wait out the grace' => sub {
  # _handle_shutdown_signal ends in POSIX::_exit, so it runs in a driver
  # process: the driver starts an agent through _run_command, the agent writes
  # its pid, and this process TERMs the driver.
  #
  # Ticket #163, formerly its own file: Foundation installed no SIGTERM
  # handler, so stopping it mid-drain (systemd TimeoutStopSec, a deploy, an
  # operator's kill) left the agent running under init while .karr.lock named a
  # dead pid, and the next tick started a second agent.
  my $repo = tempdir( CLEANUP => 1 );
  my $lib  = path('lib')->absolute->stringify;
  my $driver = fork // die "fork: $!";
  if ( $driver == 0 ) {
    exec { $^X } $^X, "-I$lib", '-MApp::karr::Foundation', '-MPath::Tiny=path', '-e', <<'PERL', "$repo";
my $repo = path( $ARGV[0] );
my $f = App::karr::Foundation->new( _config_data => {} );
$f->_install_signal_handlers;
$f->_acquire_lock($repo);
$f->_run_command( $repo, { max_runtime => 60 }, 'echo $$ > agent.pid; exec sleep 30' );
exit 0;
PERL
    die "exec: $!";
  }

  my $agent;
  my $end = time + 20;
  while ( !$agent && time < $end ) {
    ($agent) = ( eval { $repo->child('agent.pid')->slurp_utf8 } // '' ) =~ /\A([0-9]+)\n\z/;
    select undef, undef, undef, 0.05 unless $agent;
  }
  ok $agent, 'the driver started its agent';

  my $sent = Time::HiRes::time();
  kill 'TERM', $driver;
  my $w = 0;
  $end = time + 10;
  until ( ( $w = waitpid( $driver, WNOHANG ) ) > 0 || time > $end ) {
    select undef, undef, undef, 0.01;
  }
  my $took = Time::HiRes::time() - $sent;
  unless ( $w > 0 ) {
    kill 'KILL', $driver;
    waitpid( $driver, 0 );
  }
  is $? >> 8, 143, 'the driver exited 128+SIGTERM through the handler';
  cmp_ok $took, '<', $FAST,
    sprintf( 'the handler stopped its agent in %.2fs, not the two-second grace', $took )
    or diag 'the handler waited on a zombie it could already have reaped';
  ok !( $agent && proc_running($agent) ), 'the agent is gone'
    or kill 'KILL', $agent;
  ok !$repo->child('.karr.lock')->exists, 'and the lock was released';
  ok !App::karr::Foundation->new( _config_data => {} )->_lock_held($repo),
    'a fresh tick sees the lock free -- the next drain will run';
};
}

done_testing;
