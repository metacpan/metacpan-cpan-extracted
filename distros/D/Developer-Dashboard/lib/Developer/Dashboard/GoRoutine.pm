package Developer::Dashboard::GoRoutine;

use strict;
use warnings;
use Exporter 'import';
use Scalar::Util qw(reftype refaddr blessed);
use Filter::Simple;
use Time::HiRes ();

our $VERSION = '6.58';

# Engine handoff state (see GoRoutineEngine.h): %_ENG_CB_POOL
# carries each go() call's callback into its freshly cloned
# interpreter under that call's own engine key, and _ENG_WORKER
# marks a worker interpreter so pump() and wait_all() stay out of
# its way.
our %_ENG_CB_POOL;
our $_ENG_WORKER = 0;
our $_AUTO_CHAN_ID = 0;

our @EXPORT = qw(
    go
    wait_all
    channel
    choose
    waitgroup
    context
    spawn
    process_running
    process_exited
    wait_process
    write_stdin
    close_stdin
    terminate_process
);

require Developer::Dashboard::HtmlEscape;
die "Developer::Dashboard XS bundle is not loaded; GoRoutine requires its native extension\n"
    if !$Developer::Dashboard::HtmlEscape::XS_LOADED;

# -------------------------------------------------------------------------
# Windows spawn wrappers
# -------------------------------------------------------------------------
#
# On Windows a child process object is destroyed as soon as the last handle
# to it closes, and the native spawn layer closes its own handle immediately
# after CreateProcess, so a child that exits and is only inspected afterwards
# has no exit code left to report: wait_process answers the 255 "unknown"
# sentinel and process_running reports 0 for a completed child that has not
# been reaped yet. POSIX keeps the child as a zombie until it is reaped, so
# the same code reports the real exit status there. To give Windows the same
# shape, spawn keeps one handle open per child until wait_process collects
# it. That handle is what makes a completed child still "exist" until it is
# reaped, matching the documented contract that process_running is process
# existence and process_exited is completion state. A child whose handle
# could not be opened (it already exited, or Win32::Process is unavailable)
# simply falls back to the previous behaviour.
#
# The redesign runs no cloned interpreters, so nothing can close a registry
# handle behind the owner's back: the handle is released only when
# wait_process collects the child, or when the registry itself is destroyed
# at process exit.

my %_SPAWN_CHILDREN;    # pid => Win32::Process object, or 1 when no handle is held

# The platform this process really runs on, captured at load time. Only
# the wait_process reaped guard below keys off it: the guard must not fire
# for a test that localizes $^O to MSWin32 on POSIX, where the registry is
# always empty by design and "not in registry" only means "already reaped"
# on real Windows. The registry keep/check below key off runtime $^O
# instead, so tests can localize $^O to exercise the Windows branches on
# POSIX; on real Windows the two agree.
my $_REAL_OS_IS_WINDOWS = $^O eq 'MSWin32';
my $_XS_SPAWN           = \&spawn;
my $_XS_PROCESS_RUNNING = \&process_running;
my $_XS_PROCESS_EXITED  = \&process_exited;
my $_XS_WAIT_PROCESS    = \&wait_process;

# _keep_spawn_handle($pid)
# Records one spawned child and, on Windows, opens a process handle for it
# so its process object (and exit code) survives until wait_process collects
# it. Input: child process id integer. Output: nothing.
sub _keep_spawn_handle {
    my ($pid) = @_;
    return if !defined $pid || $pid < 1;
    # The registry only exists to keep a Windows process object alive until
    # wait_process collects it (the POSIX branch has zombies for that), so
    # a child spawned anywhere else is never recorded.
    return if $^O ne 'MSWin32';
    my $handle = 1;
    my $opened = eval {
        require Win32::Process;
        # Win32::Process objects must never be cloned into a go()
        # worker interpreter: perl_clone copies the object with the
        # same raw process HANDLE, and the worker's destruction runs
        # DESTROY, which CloseHandle()s the PARENT's handle. The
        # first worker only invalidates the registry handle; the
        # second worker closes whatever handle value the OS has
        # reused for the slot by then, which kills the process
        # silently (this is what killed the t/17 SSL frontend after
        # exactly two handled clients). CLONE_SKIP makes the clone
        # hold undef instead, so no worker ever closes the handle.
        if ( !defined &Win32::Process::CLONE_SKIP ) {
            *Win32::Process::CLONE_SKIP = sub { 1 };
        }
        my $object;
        Win32::Process::Open( $object, $pid, 0 )
          or die "unable to open GoRoutine child process $pid\n";
        $object;
    };
    $handle = $opened if $opened && !$@;
    $_SPAWN_CHILDREN{$pid} = $handle;
    return;
}

# _spawn_wrapper($argv, $options)
# Wraps the native spawn: on Windows the native layer ignores the env
# option (it has no environment-block builder), so the overrides are merged
# into the parent environment for the duration of the spawn, because a
# CreateProcess child inherits a copy of its parent environment at creation
# time. Input: argument array reference and options hash reference.
# Output: child process id integer.
sub _spawn_wrapper ($$) {
    my ( $argv, $options ) = @_;
    my $pid;
    if (   ref($options) eq 'HASH'
        && $options->{stdin_pipe}
        && defined $options->{stdin} )
    {
        die "GoRoutine spawn options 'stdin' and 'stdin_pipe' are alternatives; give only one\n";
    }
    if (   $^O eq 'MSWin32'
        && ref($options) eq 'HASH'
        && ref( $options->{env} ) eq 'HASH'
        && %{ $options->{env} } )
    {
        my $overrides = $options->{env};
        for my $key ( keys %{$overrides} ) {
            die "GoRoutine child environment keys must be non-empty and contain no '=' or NUL\n"
              if $key eq '' || $key =~ /=/ || $key =~ /\0/;
            die "GoRoutine child environment values must be defined scalars\n"
              if !defined $overrides->{$key} || ref $overrides->{$key};
            die "GoRoutine child environment values must not contain NUL\n"
              if $overrides->{$key} =~ /\0/;
        }
        my @keys   = keys %{$overrides};
        my @values = @{ $overrides }{@keys};
        {
            local @ENV{@keys} = @values;
            $pid = $_XS_SPAWN->( $argv, $options );
        }
    }
    else {
        $pid = $_XS_SPAWN->( $argv, $options );
    }
    _keep_spawn_handle($pid);
    return $pid;
}

# _process_running_wrapper($pid)
# Wraps the native liveness check: on Windows a spawned child whose process
# object is held open by the registry still exists until wait_process
# collects it, even after it has exited, so it reports as running. That is
# the POSIX zombie shape, and the contract callers such as
# ActionRunner::_reap_child_process rely on: without it an exited child can
# never be reaped on Windows. Input: child process id integer.
# Output: boolean true when the process still exists.
sub _process_running_wrapper ($) {
    my ($pid) = @_;
    if ( $^O eq 'MSWin32' ) {
        return 1 if defined $pid && exists $_SPAWN_CHILDREN{$pid};
    }
    return $_XS_PROCESS_RUNNING->($pid);
}

# _wait_process_wrapper($pid)
# Wraps the native wait: collects the exit status, then releases the
# registry handle so the process object can finally go away and a second
# wait reports the 255 unknown status, as documented. Input: child process
# id integer. Output: shell-style exit status integer.
sub _wait_process_wrapper ($) {
    my ($pid) = @_;
    # Already waited or reaped (Windows only): the registry handle is
    # gone, so the native wait would croak opening a process object that
    # no longer exists (Windows error 87). This happens when a supervisor
    # reap collects the child first and a later wait asks for it again.
    # Report the documented 255 unknown status instead. On POSIX the
    # registry is always empty (_keep_spawn_handle is a Windows-only
    # no-op there), so this must not fire off Windows, and the check keys
    # off the load-time platform, not runtime $^O, because tests localize
    # $^O to MSWin32 on Linux.
    if ( $_REAL_OS_IS_WINDOWS && defined $pid && !exists $_SPAWN_CHILDREN{$pid} ) {
        # Only a plausible child pid can be an already-reaped child: the
        # native wait croaks "invalid GoRoutine child process identifier"
        # for pid 0 and for pids above the Windows DWORD range (2**32 - 1),
        # and those can never be a valid child, so let them reach the XS
        # instead of masking the error as the 255 unknown status. A
        # positive pid inside the DWORD range keeps the 255 answer, so a
        # second wait on an already-reaped child still reports unknown
        # instead of the native wait croaking (Windows error 87). The
        # bounds match the native wait_process contract exactly.
        return 255 if $pid =~ /^\d+$/ && $pid >= 1 && $pid <= 4294967295;
    }
    my $code = $_XS_WAIT_PROCESS->($pid);
    delete $_SPAWN_CHILDREN{$pid} if defined $pid;
    return $code;
}

# reap_child($pid)
# Reaps one registry-tracked spawned child when it has already exited, so
# waitpid-based helpers can collect GoRoutine children on Windows where
# waitpid cannot see them. Input: child process id integer.
# Output: boolean true when the child was reaped by this call.
sub reap_child {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    return 0 if !exists $_SPAWN_CHILDREN{$pid};
    return 0 if !$_XS_PROCESS_EXITED->($pid);
    $_XS_WAIT_PROCESS->($pid);
    delete $_SPAWN_CHILDREN{$pid};
    return 1;
}

# is_spawn_child($pid)
# Reports whether one pid is a child this process spawned through GoRoutine
# and still holds a registry entry for, so callers that poll the registry
# can skip the poll entirely for a pid it never tracked instead of burning
# the whole bound on a reap that can never succeed (t/122: the poll exists
# only to collect the kept handle, and an unregistered pid has none).
# Input: process id integer.
# Output: boolean true when the pid has a spawn-registry entry.
sub is_spawn_child {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    return exists $_SPAWN_CHILDREN{$pid} ? 1 : 0;
}

# release_child($pid)
# Releases one registry-tracked spawned child's kept handle without
# waiting for it, so a caller that has already confirmed the child's
# exit through the native check can close the child out in a path
# that must never wait: dropping the registry entry drops the last
# reference to the kept process object, and its destruction closes
# the handle, which is what lets a terminated child's process object
# go away on Windows. The exit status is not collected and cannot be
# recovered afterwards; a caller that needs it waits with
# wait_process instead. Input: child process id integer.
# Output: boolean true when a registry entry was released.
sub release_child {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    return 0 if !exists $_SPAWN_CHILDREN{$pid};
    delete $_SPAWN_CHILDREN{$pid};
    return 1;
}

# reap_any_exited()
# Reaps every registry-tracked spawned child that has already exited, so a
# long-lived supervisor can collect direct children on Windows where
# waitpid(-1) has no equivalent. Input: none.
# Output: number of child processes reaped.
sub reap_any_exited {
    my $reaped = 0;
    for my $pid ( keys %_SPAWN_CHILDREN ) {
        $reaped += reap_child($pid);
    }
    return $reaped;
}

# The wrappers replace the native entries in this package so every caller,
# whether it imports the names or calls them fully qualified, sees the same
# behaviour. This runs at load time, before any importer reads the stash.
# The native subs carry prototypes (spawn takes two arguments, the other
# two take one), so the wrappers declare the same prototypes to keep the
# call contract identical; the redefinition warning is silenced because
# replacing the native entries is the whole point of this block.
{
    no warnings 'redefine';
    *spawn           = \&_spawn_wrapper;
    *process_running = \&_process_running_wrapper;
    *wait_process    = \&_wait_process_wrapper;
}

# -------------------------------------------------------------------------
# User syntax
# -------------------------------------------------------------------------
#
# The Perl function go(&;$) is the primitive used for:
#
#     go sub { ... };
#
# A small code-only source filter adds declaration syntax that an ordinary
# Perl prototype cannot express (mixed scalar/array/hash aliases), and the
# named-call shorthand:
#
#     go abc(1, 2);
#
# Filter::Simple gives this transformer only executable Perl code; strings,
# regexes, POD, comments, and heredocs are protected from rewriting.

sub _skip_ws {
    my ($src, $pos) = @_;
    my $len = length $src;
    $pos++ while $pos < $len && substr($src, $pos, 1) =~ /\s/;
    return $pos;
}

sub _matching_delim {
    my ($src, $pos) = @_;
    my %close = ('(' => ')', '[' => ']', '{' => '}');
    my $open = substr($src, $pos, 1);
    return unless exists $close{$open};

    my @stack = ($close{$open});
    my $len = length $src;
    for (my $i = $pos + 1; $i < $len; $i++) {
        my $ch = substr($src, $i, 1);
        if (exists $close{$ch}) {
            push @stack, $close{$ch};
            next;
        }
        if ($ch eq $stack[-1]) {
            pop @stack;
            return $i unless @stack;
        }
    }
    return;
}


sub _rewrite_go_at {
    my ($src, $start) = @_;
    my $p = _skip_ws($src, $start + length('go'));

    # Preserve the original and most common form.
    return if substr($src, $p, 3) eq 'sub'
        && substr($src, $p + 3, 1) !~ /[A-Za-z0-9_]/;

    # named sub call: go abc(...)
    substr($src, $p) =~ /\A((?:[A-Za-z_]\w*)(?:::\w+)*)/
        or return;
    my $name = $1;
    my $q = _skip_ws($src, $p + length($name));
    return unless substr($src, $q, 1) eq '(';
    my $rparen = _matching_delim($src, $q);
    die "unterminated go $name(...) call" unless defined $rparen;

    my $args = substr($src, $q + 1, $rparen - $q - 1);
    my $replacement = 'Developer::Dashboard::GoRoutine::_go_call(\\&'
        . $name;
    $replacement .= ', ' . $args if $args =~ /\S/;
    $replacement .= ')';

    return ($rparen + 1, $replacement);
}


sub _rewrite_user_syntax {
    my ($src) = @_;
    my $out = '';
    my $pos = 0;
    my $len = length $src;

    while ($pos < $len) {
        my $prev = $pos ? substr($src, $pos - 1, 1) : '';
        if ($prev !~ /[A-Za-z0-9_:>\$\@%&]/
            && substr($src, $pos) =~ /\A\b(go)\b/) {
            my @r = _rewrite_go_at($src, $pos);

            if (@r) {
                my ($end, $replacement) = @r;
                $out .= $replacement;
                $pos = $end;
                next;
            }
        }

        $out .= substr($src, $pos, 1);
        $pos++;
    }

    return $out;
}

sub _go_call {
    my ($code, @args) = @_;
    die "go named-call target is not a CODE reference" unless ref($code) eq 'CODE';

    # Arguments are evaluated in the caller before this function is entered,
    # matching normal function-call and Go-style launch semantics.  The
    # closure and its captured argument list are then registered with the engine by the Perl go().
    return go(sub { $code->(@args) });
}

FILTER_ONLY code => sub {
    $_ = Developer::Dashboard::GoRoutine::_rewrite_user_syntax($_);
};

# -------------------------------------------------------------------------
# import: filter registration only while the caller is compiling
# -------------------------------------------------------------------------
#
# FILTER_ONLY replaced this package's import with the import
# Filter::Simple generates. That generated import registers the source
# filter on the caller's source stream on EVERY call (filter_add) and
# only then chains to Exporter's import to copy the requested names.
# Registration is the designed behaviour for a compile-time use: the
# caller's file is still being read, the filter is consumed as the
# source is read, and nothing is left registered.
#
# A runtime import (a require followed by an explicit import call,
# after the caller's file has finished compiling) runs the same
# registration against a source stream nobody will ever read again.
# The filter closure is never consumed and never removed, and it is
# left dangling into interpreter teardown, where the process dies by
# SIGSEGV after all its work has completed (issue 276: a spawn and
# wait cycle taken by runtime import completes, then the interpreter
# segfaults at exit; the same cycle is clean at compile time and when
# called fully qualified, because neither path registers a filter).
# Whether the dangling registration is fatal depends on the layout of
# the process around it - a compile-time load before the runtime
# import, and the inherited environment, both flip it - which is why
# the death is environment-sensitive. The registration is the defect,
# not the layout, so the fix is to not register at runtime.
#
# The wrapper below keeps the generated import for the compile-time
# case and exports directly for the runtime case. A compile-time use
# always reaches import from a BEGIN block (that is how use is
# executed, including a use inside a file that is itself being
# required at runtime, and a use inside an eval string), so the
# presence of a BEGIN frame in the caller stack is exactly the
# "caller is compiling" test. A runtime import has no BEGIN frame
# anywhere in its stack. Developer::Dashboard::import calls this
# import from inside its own import, so the walk covers the whole
# stack, not just the immediate caller: the BEGIN frame of the
# original use is still there underneath it.

my $_GENERATED_IMPORT = \&import;
my $_EXPORTER_IMPORT  = \&Exporter::import;

# _import_caller_is_compiling()
# Walks the caller stack looking for a BEGIN frame, which marks an
# import reached from a use while the caller's source is still being
# compiled. The walk starts at level 2: level 1 is the import
# wrapper frame itself, and the first frame that can carry evidence
# is the one above it. Input: none. Output: boolean.
sub _import_caller_is_compiling {
    for ( my $level = 2; ; $level++ ) {
        my $sub = ( caller($level) )[3];
        return 0 if !defined $sub;
        return 1 if $sub =~ /::BEGIN\z/;
    }
}

{
    no warnings 'redefine';
    *import = sub {
        if ( _import_caller_is_compiling() ) {
            goto &$_GENERATED_IMPORT;
        }
        goto &$_EXPORTER_IMPORT;
    };
}

# -------------------------------------------------------------------------
# Engine: single-threaded event loop (Perl side)
# -------------------------------------------------------------------------
#
# The C engine (GoRoutineEvent.h) only waits: timers, IO readiness, and
# process exits. This side owns the routine registry, dispatches callbacks
# on the main thread, and owns the channel queues. There is one interpreter,
# so a routine record is a plain Perl hashref and a shared value is a plain
# Perl value. Nothing here uses fork, threads.pm, or perl_clone.

my %ROUTINES;
my $NEXT_ROUTINE_ID = 0;

# Nesting depth of pump(): a callback that sends on a channel pumps to
# let the receiver run, and that pump can dispatch another callback
# that sends again. Without a bound that recursion grows until the
# stack overflows; the guard in pump() turns it into a catchable error.
our $_PUMP_DEPTH = 0;

# Id of the routine whose callback is currently being dispatched, or
# undef when no callback is running. receive() uses it to tell a
# blocking wait inside a callback (which would deadlock the pump)
# from a wait on the main thread (which may pump). Declared with our
# (not my) so _dispatch_routine can localize it around the callback.
our $_DISPATCHING_ID;

# Routine ids made ready by a channel send or close: a value arrived
# for a routine that yielded in receive(), or a close woke its
# waiters. These have no C-level trigger, so pump() dispatches them
# before waiting for triggers.
my @READY_ROUTINES;
my $_LOAD_PID = $$; # forked children must not drain the parent's queue

sub _routine_record {
    my ($id) = @_;
    return $ROUTINES{$id};
}

sub _is_finished_state {
    my ($state) = @_;
    return $state eq 'done' || $state eq 'killed' || $state eq 'timed_out'
        || $state eq 'exited' || $state eq 'failed';
}

# _finish_routine($id, $state, $error)
# Marks a routine finished. A repeating routine that completed normally
# goes back to pending instead (its triggers stay registered in the C
# engine); a repeating routine that failed or exited stops repeating.
# Removes the routine's triggers unless it repeats. Drops the record once
# nobody can observe it any more (its handle was destroyed).
sub _finish_routine {
    my ($id, $state, $error) = @_;
    my $rec = $ROUTINES{$id};
    return unless $rec;
    if ($rec->{repeating} && $state eq 'done') {
        $rec->{state} = 'pending';
        return;
    }
    $rec->{state} = $state;
    $rec->{finished_at} = _ev_now();
    $rec->{error} = $error if defined $error;
    _ev_cancel($id);
    delete $ROUTINES{$id} unless $rec->{handle_alive};
    return;
}

# _cancel_routine($id, $kind) -- $kind is 'killed' or 'timed_out', and
# defaults to 'killed' when omitted (R137): without a kind the record's
# state would be undef and _is_finished_state would warn on every pump.
# Pending: cancels at once. Running: sets the cooperative flag, which the
# dispatch honours when the callback returns. Finished: a no-op.
# Returns true when the routine was pending or running.
sub _cancel_routine {
    my ($id, $kind) = @_;
    $kind = 'killed' unless defined $kind;
    my $rec = $ROUTINES{$id};
    return 0 unless $rec;
    return 0 if _is_finished_state($rec->{state});
    if ($rec->{state} eq 'running') {
        $rec->{cancel_requested} = 1;
        $rec->{cancel_kind} = $kind;
        return 1;
    }
    _finish_routine($id, $kind);
    return 1;
}

# _set_routine_timeout($id, $seconds)
# Timeouts are checked in Perl, in pump(), not by an engine timer: the
# engine has no per-kind cancel, so replacing a timeout would mean
# cancelling every trigger for the routine and re-registering the ones
# that have not fired yet. A Perl-side deadline is simpler and fires just
# as promptly, because pump() bounds its wait by the nearest timeout.
# $seconds 0 clears the timeout.
sub _set_routine_timeout {
    my ($id, $seconds) = @_;
    my $rec = $ROUTINES{$id};
    return unless $rec;
    return if _is_finished_state($rec->{state});
    if ($seconds == 0) {
        $rec->{timeout_at} = undef;
    }
    else {
        $rec->{timeout_at} = _ev_now() + $seconds;
    }
    return;
}

# _routine_handle_destroyed($id)
# The handle is gone but the routine continues (its callback is held by
# the record, not by the handle). Drop the record once the routine is
# finished and nobody can observe it any more.
sub _routine_handle_destroyed {
    my ($id) = @_;
    my $rec = $ROUTINES{$id};
    return unless $rec;
    $rec->{handle_alive} = 0;
    delete $ROUTINES{$id} if _is_finished_state($rec->{state});
    return;
}

# go($code, \%opts)
# Schedules a callback on the main thread and returns a routine handle.
# The callback runs when the engine pumps and one of its triggers fires.
# With no trigger it runs at the next pump tick. Options:
#   after => $seconds    one-shot timer
#   every => $seconds    repeating timer (the routine repeats)
#   readable => $fh|$fd  IO readiness (fd on Unix, socket on Windows)
#   writable => $fh|$fd  IO readiness
#   repeat => 1          keep an IO trigger registered after it fires
#   pid => $pid          process exit
# A callback MUST be short and non-blocking: it runs on the main thread,
# so a blocking callback stalls the whole process.
sub go (&;$) {
    my ($code, $opts) = @_;
    die "go() expects a code reference" unless ref($code) eq 'CODE';
    $opts = {} unless defined $opts;
    die "go() options must be a hash reference" unless ref($opts) eq 'HASH';

    # Validate the IO triggers before creating the record (R135): a
    # failed go() must not leave a pending record with no triggers,
    # which would hang every later wait_all().
    for my $dir (qw(readable writable)) {
        next unless defined $opts->{$dir};
        my $given = $opts->{$dir};
        my $fd = ref($given) ? fileno($given) : $given;
        die "go() $dir trigger needs a filehandle or a file descriptor"
            unless defined($fd) && $fd =~ /\A\d+\z/;
    }

    # A plain finite routine (no triggers) runs on the engine: it is
    # dispatched to an engine thread, and go() returns nothing
    # waitable - no handle, no PID, no name (Michael's waiting
    # ruling). Triggered routines (after, every, readable, writable,
    # pid) are services: they keep the main-thread dispatch below,
    # which is also what the product's one go() call site uses.
    if ( !$opts->{repeat}
        && !grep { defined $opts->{$_} } qw(after every readable writable pid) )
    {
        my $rc = _eng_go($code);
        die "go() could not start an engine thread "
            . "(this perl may have been built without interpreter threads)"
            if $rc != 0;
        return;
    }

    my $id = ++$NEXT_ROUTINE_ID;
    my $now = _ev_now();
    my $rec = {
        id               => $id,
        cb               => $code,
        state            => 'pending',
        started_at       => $now,
        finished_at      => undef,
        timeout_at       => undef,
        cancel_requested => 0,
        cancel_kind      => undef,
        repeating        => 0,
        handle_alive     => 1,
        error            => undef,
    };
    $ROUTINES{$id} = $rec;

    my $triggered = 0;
    if (defined $opts->{after}) {
        _ev_add_timer($id, $now + $opts->{after}, 0, 0);
        $triggered = 1;
    }
    if (defined $opts->{every}) {
        _ev_add_timer($id, $now + $opts->{every}, $opts->{every}, 0);
        $rec->{repeating} = 1;
        $triggered = 1;
    }
    for my $dir (qw(readable writable)) {
        next unless defined $opts->{$dir};
        my $given = $opts->{$dir};
        my $fd = ref($given) ? fileno($given) : $given;
        die "go() $dir trigger needs a filehandle or a file descriptor"
            unless defined($fd) && $fd =~ /\A\d+\z/;
        _ev_add_io($id, $fd, $dir eq 'readable' ? 1 : 0,
            $dir eq 'writable' ? 1 : 0, $opts->{repeat} ? 1 : 0);
        $rec->{repeating} = 1 if $opts->{repeat};
        $triggered = 1;
    }
    if (defined $opts->{pid}) {
        _ev_add_pid($id, $opts->{pid});
        $triggered = 1;
    }
    _ev_add_timer($id, $now, 0, 0) unless $triggered;

    return bless { id => $id }, 'Developer::Dashboard::GoRoutine::Routine';
}

# _dispatch_routine($id)
# Runs one pending routine's callback on the main thread. Returns true
# when a callback ran. A due id for a routine that is no longer pending
# (cancelled, timed out, or already finished) is ignored. The callback is
# invoked through _ev_invoke_callback, which scopes exit() to the routine.
sub _dispatch_routine {
    my ($id) = @_;
    my $rec = $ROUTINES{$id};
    return 0 unless $rec && $rec->{state} eq 'pending';
    $rec->{state} = 'running';
    local $_DISPATCHING_ID = $id;
    my $err = _ev_invoke_callback($rec->{cb});
    $rec = $ROUTINES{$id};
    if (!defined $err) {
        if ($rec && $rec->{cancel_requested}) {
            _finish_routine($id, $rec->{cancel_kind} || 'killed');
        }
        elsif ($rec) {
            _finish_routine($id, 'done');
        }
    }
    # The exit token is raised only by the C runops loop's croak, which
    # puts it first in the error. Anchor the match: a user callback that
    # merely mentions the token in its own die message is a failure.
    elsif ($err =~ /\A__GOROUTINE_EXIT__/) {
        _finish_routine($id, 'exited') if $rec;
    }
    # A callback that yielded in receive() waiting for a channel value:
    # leave it pending so it can be re-dispatched when a value arrives
    # (send() queues it) or the channel closes (close() queues it).
    # Do not finish it and do not cancel its triggers. The channel
    # recorded this routine as its waiter before it yielded.
    elsif ($err =~ /\A__GOROUTINE_WOULD_BLOCK__/) {
        if ($rec) {
            $rec->{state} = 'pending';
        }
    }
    else {
        _finish_routine($id, 'failed', $err) if $rec;
    }
    return 1;
}

# pump($timeout_seconds)
# Runs one engine iteration: waits for the next trigger (or at most
# $timeout_seconds; undef waits until the next trigger), then dispatches
# every due routine. Timeouts are checked here, in Perl. Returns how many
# due ids and timeouts were processed; 0 means the engine had nothing
# registered at all.
sub pump {
    my ($timeout) = @_;
    # A worker interpreter never pumps: its %ROUTINES is a clone-time
    # copy, and dispatching from it would run the parent's pending
    # callbacks a second time.
    return 0 if $_ENG_WORKER;
    # Bound the nesting: a callback that pumps re-entrantly without
    # returning (a channel send waiting for a receiver that never runs
    # while new senders keep arriving) would otherwise recurse until
    # the stack overflows. local restores the depth on every exit,
    # including a die, so the count is exact at each level.
    local $_PUMP_DEPTH = $_PUMP_DEPTH + 1;
    die "GoRoutine pump recursion too deep: more than 100 nested pump() calls, a callback is pumping without returning"
        if $_PUMP_DEPTH > 100;
    my $wait_ms;
    if (!defined $timeout) {
        $wait_ms = -1;
    }
    else {
        $wait_ms = int($timeout * 1000);
        $wait_ms = 0 if $wait_ms < 0;
    }

    # Bound the wait by the nearest routine timeout, so a timeout fires
    # promptly even when the next engine trigger is far away.
    # $timeout_bound_at is set only when a routine timeout, and not the
    # caller's own bound, decides how long this pump waits.
    my $timeout_bound_at;
    my $now = _ev_now();
    for my $rec (values %ROUTINES) {
        next if _is_finished_state($rec->{state});
        next unless defined $rec->{timeout_at};
        # Round UP: truncating to whole milliseconds would wait up to 1ms
        # short of the deadline and the check below would miss the timeout.
        my $until = int(($rec->{timeout_at} - $now) * 1000);
        $until = $until < 0 ? 0 : $until + 1;
        if ($wait_ms < 0 || $until < $wait_ms) {
            $wait_ms = $until;
            $timeout_bound_at = $rec->{timeout_at};
        }
    }

    my $progress = 0;
    # Dispatch one due routine at a time: _ev_wait consumes a trigger
    # when it returns its id, so taking a batch up front would leave
    # siblings undispatched while a callback that blocks (a channel
    # send waiting for its receiver) waits inside a nested pump and
    # finds nothing. Re-waiting with a zero bound after each dispatch
    # picks up anything already due without blocking again.
    while (1) {
        # Routines made ready by a channel send or close have no
        # C-level trigger, so dispatch them before waiting for one.
        while (@READY_ROUTINES) {
            my $rid = shift @READY_ROUTINES;
            $progress += _dispatch_routine($rid) ? 1 : 0;
        }
        my @due = _ev_wait($wait_ms);
        if (!@due) {
            # The wait was sized to end at a routine timeout, but the wait
            # is measured in real milliseconds and the engine clock can be
            # coarser: on Windows it moves in steps of about 15.6ms, so it
            # can still read up to one step short of the deadline when the
            # wait returns. Returning now would leave the routine pending
            # with nothing dispatched. Wait out the remainder instead; it is
            # at most one clock step. Where the clock is fine-grained the
            # deadline has always passed here and this never repeats.
            last if $progress || !defined $timeout_bound_at;
            my $short = $timeout_bound_at - _ev_now();
            last if $short <= 0;
            $wait_ms = int($short * 1000) + 1;
            next;
        }
        for my $signed (@due) {
            $progress++;
            if ($signed < 0) {
                # Engine timeout trigger. The Perl side implements timeouts
                # itself (see _set_routine_timeout), but a timeout trigger
                # arriving here is honoured the same way.
                my $id = -$signed;
                my $rec = $ROUTINES{$id};
                next unless $rec;
                if ($rec->{state} eq 'pending') {
                    $rec->{cancel_kind} = 'timed_out';
                    _finish_routine($id, 'timed_out');
                }
                elsif ($rec->{state} eq 'running') {
                    $rec->{cancel_requested} = 1;
                    $rec->{cancel_kind} = 'timed_out';
                }
            }
            else {
                _dispatch_routine($signed);
            }
        }
        $wait_ms = 0;
    }

    # Perl-side timeout check.
    $now = _ev_now();
    for my $rec (values %ROUTINES) {
        next if _is_finished_state($rec->{state});
        next unless defined $rec->{timeout_at};
        next unless $rec->{timeout_at} <= $now;
        $progress++;
        if ($rec->{state} eq 'pending') {
            $rec->{cancel_kind} = 'timed_out';
            _finish_routine($rec->{id}, 'timed_out');
        }
        elsif ($rec->{state} eq 'running') {
            $rec->{cancel_requested} = 1;
            $rec->{cancel_kind} = 'timed_out';
        }
    }

    _dbi_service_pending();

    return $progress;
}

# wait_all()
# Pumps until no finite routine is pending. Repeating routines are
# services, not tasks: they are not waited for, or this would wait
# forever. A routine that is running (this was called from inside a
# callback) is not waited for either, or it would wait for itself.
sub wait_all {
    return if $_ENG_WORKER;
    # Service the dispatch while engine routines are outstanding:
    # an engine routine can be blocked on a channel that only a
    # triggered (timer) routine on this thread will close, so
    # joining first would park the one thread that can release it.
    while ( _eng_active() > 0 ) {
        pump(0.005);
    }
    while (1) {
        _eng_join_all();
        my @pending = grep { $_->{state} eq 'pending' && !$_->{repeating} }
            values %ROUTINES;
        last unless @pending;
        my $progress = pump(undef);
        next if $progress > 0;
        # No work was ready: a routine can still be pending on an IO
        # trigger or a process exit that has not fired yet, so keep
        # waiting instead of abandoning it. A short bounded pump
        # avoids spinning if nothing is registered at all.
        pump(0.05);
    }
    return;
}

# channel($capacity)
# Creates a channel object. With no argument it is unbuffered, matching
# an unbuffered Go channel. channel(N) creates a buffered channel of
# capacity N.
sub channel {
    # Verb form (Michael's named-channel contract, R626/R643):
    # channel(slot => 'name', n), channel(send => 'name', value),
    # my $v = channel(receive => 'name'), channel(close => 'name').
    # The first use of a name, by any verb, creates the channel in
    # the C engine registry; no channel variable is passed around.
    if ( @_ && defined $_[0] && !ref $_[0]
        && $_[0] =~ /\A(?:slot|send|receive|close)\z/ )
    {
        my ( $verb, @rest ) = @_;
        return _channel_slot(@rest)    if $verb eq 'slot';
        return _channel_send(@rest)    if $verb eq 'send';
        return _channel_receive(@rest) if $verb eq 'receive';
        return _channel_close(@rest)   if $verb eq 'close';
    }

    # Object form: channel() or channel(N) returns a handle backed
    # by an automatically named registry entry, so a handle captured
    # in a routine's closure reaches the same channel from any
    # interpreter (the G7 treatment).
    my ($capacity) = @_;
    $capacity = 0 unless defined $capacity;
    die "channel() capacity must be a non-negative integer"
        unless $capacity =~ /\A\d+\z/;
    my $name = 'auto:' . ++$_AUTO_CHAN_ID . ':' . $$ . ':'
        . int( _ev_now() * 1_000_000 );
    _eng_chan_slot( $name, 0 + $capacity ) if $capacity > 0;
    return bless { name => $name },
        'Developer::Dashboard::GoRoutine::Channel';
}


# _channel_slot($name, $n)
# Sets the named channel's dynamic queue size. A negative size is
# refused loudly; the size may be raised or lowered at any time.
sub _channel_slot {
    my ( $name, $n ) = @_;
    die "channel(slot) needs a channel name" unless defined $name;
    die "channel name '$name' is reserved: a name ending in :done "
        . "belongs to a context's done channel"
        if $name =~ /:done\z/;
    die "channel() slot must not be negative"
        if defined $n && $n =~ /\A-\d+\z/;
    die "channel() slot must be a non-negative integer"
        unless defined $n && $n =~ /\A\d+\z/;
    my $rc = _eng_chan_slot( $name, 0 + $n );
    die "channel() slot failed for channel '$name'" if $rc != 0;
    return;
}

# ----------------------------------------------------------------------
# The channel value transport (R647). _channel_send and
# _channel_receive_raw move values as frozen bytes; what a value
# may be is decided here. _transport_pack walks the value graph
# once, memoised on refaddr so shared references and cycles keep
# their identity, and replaces each special leaf with a marker - a
# hashref blessed into the Marker class below, trusted at unpack
# by its class, never by a bare key in user data. Plain containers
# are copied node by node (never mutated in the sender) and keep
# their blessing. _transport_unpack thaws and materialises each
# marker in place. Detection order at each node is ruled: DBI
# first (a database handle is not a glob and must never fall
# through to the handle rule), then CODE, then GLOB/IO, then
# plain recursion.
#
# Kind 'code' is the coderef snapshot (Part A): the marker carries
# the deparsed body and the closed-over lexical values as they
# were at send time, themselves transported. Kind 'handle'
# (Part B) plugs in through _transport_pack_handle and
# _transport_unpack_handle when those functions exist; until they
# do, a handle dies at send with a plain message. Kind 'dbi'
# (Part C) is the owner proxy below: the handle never leaves its
# interpreter, and the receiver's proxy marshals each method call
# back to the owner, which services it while it waits.
# ----------------------------------------------------------------------

sub _transport_marker {
    my ( $kind, %payload ) = @_;
    return bless { kind => $kind, %payload },
        'Developer::Dashboard::GoRoutine::Transport::Marker';
}

sub _transport_is_dbi {
    my ($node) = @_;
    return 0 unless blessed($node);
    return 1 if $node->isa('DBI::db') || $node->isa('DBI::st');
    return 0;
}

# ----------------------------------------------------------------------
# The transport codec.
#
# Every value that crosses an interpreter boundary in this module is
# turned into bytes by _transport_freeze and rebuilt by _transport_thaw: the
# channel payload, the choose receive, the context values and the
# context watcher stop message. The codec is pure Perl and holds no
# state between calls: its working storage is ordinary Perl values
# created fresh in whichever interpreter runs it, which is exactly
# what perl_clone duplicates correctly. The serialiser it replaces
# kept a per-interpreter C context that a cloned worker inherited
# with its storage still owned by the parent interpreter's pool, and
# a worker freezing or thawing through it freed the parent's storage
# under its own context (the wrong-pool family: a worker serialising
# only its own values, with no channel involved, died the same way).
#
# The closed shape set: undef, plain scalars (byte strings, UTF-8
# strings and numbers carried distinctly), array references, hash
# references, scalar references, and any of those blessed (the class
# is carried). Shared and cyclic references keep their identity
# through numbered back-references, as the pack walk can produce
# both. Anything outside the set fails closed: _transport_freeze dies
# naming the type it was handed, and _transport_thaw dies on truncated,
# trailing or unrecognised bytes - never a guess or a silent drop.
# The calling convention matches the serialiser it replaces: a
# reference goes in, bytes come out; bytes go in, the reference
# comes back.
# ----------------------------------------------------------------------

sub _codec_put_str {
    my ($s) = @_;
    use bytes;
    return length($s) . ':' . $s;
}

sub _transport_freeze {
    my ($ref) = @_;
    die "transport codec: freeze needs a reference"
        unless defined $ref && ref $ref;
    my $state = { next_id => 1, ids => {} };
    return _codec_encode( $ref, $state );
}

sub _codec_encode {
    my ( $node, $state ) = @_;
    my $type = reftype($node);
    if ( !defined $type ) {
        return 'U' unless defined $node;
        return 'W' . _codec_put_str($node) if utf8::is_utf8($node);
        require B;
        my $flags = B::svref_2object( \$node )->FLAGS;
        if (   ( $flags & ( B::SVf_IOK() | B::SVf_NOK() ) )
            && !( $flags & B::SVf_POK() ) )
        {
            return 'N' . _codec_put_str("$node");
        }
        return 'S' . _codec_put_str($node);
    }
    my $addr = refaddr($node);
    die "transport codec: a database handle cannot be serialised"
        if _transport_is_dbi($node);
    if ( exists $state->{ids}{$addr} ) {
        return 'B' . $state->{ids}{$addr} . ';';
    }
    my $class = blessed($node);
    my $classpart = _codec_put_str( defined $class ? $class : '' );
    if ( $type eq 'ARRAY' ) {
        my $id = $state->{next_id}++;
        $state->{ids}{$addr} = $id;
        my $out = 'A' . $id . ';' . $classpart . scalar(@$node) . ';';
        $out .= _codec_encode( $_, $state ) for @$node;
        return $out;
    }
    if ( $type eq 'HASH' ) {
        my $id = $state->{next_id}++;
        $state->{ids}{$addr} = $id;
        my @keys = sort keys %$node;
        my $out = 'H' . $id . ';' . $classpart . scalar(@keys) . ';';
        for my $k (@keys) {
            $out .= _codec_put_str($k);
            $out .= _codec_encode( $node->{$k}, $state );
        }
        return $out;
    }
    if ( $type eq 'SCALAR' || $type eq 'REF' ) {
        my $id = $state->{next_id}++;
        $state->{ids}{$addr} = $id;
        return 'R' . $id . ';' . $classpart
            . _codec_encode( $$node, $state );
    }
    die "transport codec: a value of type $type cannot be serialised";
}

sub _transport_thaw {
    my ($bytes) = @_;
    die "transport codec: thaw needs bytes"
        unless defined $bytes && length $bytes;
    my $state = { pos => 0, by_id => {} };
    my $value = _codec_decode( $bytes, $state );
    use bytes;
    die "transport codec: trailing bytes after the value"
        unless $state->{pos} == length $bytes;
    return $value;
}

sub _codec_get_str {
    my ( $bytes, $state ) = @_;
    use bytes;
    my $start = $state->{pos};
    my $colon = index( $bytes, ':', $start );
    die "transport codec: malformed length prefix"
        if $colon < 0;
    my $len = substr( $bytes, $start, $colon - $start );
    die "transport codec: malformed length prefix"
        unless $len =~ /\A[0-9]+\z/;
    my $s = substr( $bytes, $colon + 1, $len );
    die "transport codec: truncated string"
        unless defined $s && length($s) == $len;
    $state->{pos} = $colon + 1 + $len;
    return $s;
}

sub _codec_get_count {
    my ( $bytes, $state ) = @_;
    use bytes;
    my $semi = index( $bytes, ';', $state->{pos} );
    die "transport codec: malformed count"
        if $semi < 0;
    my $n = substr( $bytes, $state->{pos}, $semi - $state->{pos} );
    die "transport codec: malformed count"
        unless $n =~ /\A[0-9]+\z/;
    $state->{pos} = $semi + 1;
    return $n + 0;
}

sub _codec_decode {
    my ( $bytes, $state ) = @_;
    use bytes;
    die "transport codec: truncated data"
        if $state->{pos} >= length $bytes;
    my $tag = substr( $bytes, $state->{pos}, 1 );
    $state->{pos}++;
    return undef if $tag eq 'U';
    if ( $tag eq 'S' ) {
        return _codec_get_str( $bytes, $state );
    }
    if ( $tag eq 'W' ) {
        my $s = _codec_get_str( $bytes, $state );
        die "transport codec: malformed UTF-8 string"
            unless utf8::decode($s);
        return $s;
    }
    if ( $tag eq 'N' ) {
        my $s = _codec_get_str( $bytes, $state );
        die "transport codec: malformed number"
            unless Scalar::Util::looks_like_number($s);
        return $s + 0;
    }
    if ( $tag eq 'B' ) {
        my $id = _codec_get_count( $bytes, $state );
        die "transport codec: unknown back-reference $id"
            unless exists $state->{by_id}{$id};
        return $state->{by_id}{$id};
    }
    if ( $tag eq 'A' || $tag eq 'H' || $tag eq 'R' ) {
        my $id    = _codec_get_count( $bytes, $state );
        my $class = _codec_get_str( $bytes, $state );
        $class = undef if $class eq '';
        if ( $tag eq 'A' ) {
            my $count = _codec_get_count( $bytes, $state );
            my $arr = [];
            bless $arr, $class if defined $class;
            $state->{by_id}{$id} = $arr;
            push @$arr, _codec_decode( $bytes, $state )
                for 1 .. $count;
            return $arr;
        }
        if ( $tag eq 'H' ) {
            my $count = _codec_get_count( $bytes, $state );
            my $hash = {};
            bless $hash, $class if defined $class;
            $state->{by_id}{$id} = $hash;
            for ( 1 .. $count ) {
                my $k = _codec_get_str( $bytes, $state );
                $hash->{$k} = _codec_decode( $bytes, $state );
            }
            return $hash;
        }
        my $holder = \my $inner;
        bless $holder, $class if defined $class;
        $state->{by_id}{$id} = $holder;
        $inner = _codec_decode( $bytes, $state );
        return $holder;
    }
    die "transport codec: unrecognised tag '$tag'";
}

sub _transport_pack {
    my ($value) = @_;
    my $walked = _transport_pack_node( $value, {} );
    return _transport_freeze( \$walked );
}

sub _transport_pack_node {
    my ( $node, $seen ) = @_;
    my $type = reftype($node);
    return $node unless defined $type;
    my $addr = refaddr($node);
    return $seen->{$addr} if exists $seen->{$addr};

    if ( _transport_is_dbi($node) ) {
        my $marker = _dbi_register($node);
        $seen->{$addr} = $marker;
        return $marker;
    }
    if ( $type eq 'CODE' ) {
        my $marker = _transport_pack_code( $node, $seen );
        $seen->{$addr} = $marker;
        return $marker;
    }
    if ( $type eq 'GLOB' || $type eq 'IO' ) {
        die "channel transport: a handle cannot cross in this build"
            unless defined &_transport_pack_handle;
        my $marker = _transport_pack_handle($node);
        die "channel transport: a handle cannot cross in this build"
            unless defined $marker;
        $seen->{$addr} = $marker;
        return $marker;
    }
    if ( $type eq 'ARRAY' ) {
        my $copy = [];
        $seen->{$addr} = $copy;
        push @$copy,
            map { _transport_pack_node( $_, $seen ) } @$node;
        return bless $copy, blessed($node) if blessed($node);
        return $copy;
    }
    if ( $type eq 'HASH' ) {
        my $copy = {};
        $seen->{$addr} = $copy;
        for my $k ( keys %$node ) {
            $copy->{$k} = _transport_pack_node( $node->{$k}, $seen );
        }
        return bless $copy, blessed($node) if blessed($node);
        return $copy;
    }
    if ( $type eq 'SCALAR' || $type eq 'REF' ) {
        my $inner = _transport_pack_node( $$node, $seen );
        my $copy  = \$inner;
        $seen->{$addr} = $copy;
        return bless $copy, blessed($node) if blessed($node);
        return $copy;
    }
    die "channel transport: a value of type $type cannot cross";
}

# _transport_pack_code($coderef, $seen)
# The snapshot record for one coderef: its deparsed body and its
# closed-over lexicals at send time. The pad is read with core B:
# entries in the names array flagged FAKE are the captures from
# the enclosing scope; the sub's own lexicals are not carried.
# Captured values go through the pack walk themselves, so a
# closure over a handle or another coderef carries markers for
# them. A coderef with no Perl body (an XSUB) cannot be
# snapshotted and dies at send saying so.
sub _transport_pack_code {
    my ( $code, $seen ) = @_;
    require B;
    require B::Deparse;
    my $cv = B::svref_2object($code);
    die "channel transport: this code reference cannot be snapshotted"
        unless ref $cv eq 'B::CV';
    my $padlist = $cv->PADLIST;
    die "channel transport: this code reference has no Perl body "
        . "to snapshot (an XSUB cannot cross)"
        unless ref $padlist eq 'B::PADLIST';
    my ( $names_av, $pad_av ) = $padlist->ARRAY;
    my @names = $names_av->ARRAY;
    my @vals  = $pad_av->ARRAY;
    my %pad;
    for my $i ( 0 .. $#names ) {
        my $n = $names[$i];
        next unless ref $n && $n->can('PV');
        my $name = eval { $n->PV };
        next unless defined $name && $name ne '';
        next unless $n->FLAGS & B::SVf_FAKE();
        my $raw = eval { $vals[$i]->object_2svref };
        next unless defined $raw;
        my $sigil = substr( $name, 0, 1 );
        my $value;
        if    ( $sigil eq '@' ) { $value = [@$raw]; }
        elsif ( $sigil eq '%' ) { $value = {%$raw}; }
        else                    { $value = $$raw; }
        $pad{$name} = _transport_pack_node( $value, $seen );
    }
    my $body = eval { B::Deparse->new()->coderef2text($code) };
    die "channel transport: this code reference cannot be deparsed "
        . "for its snapshot"
        unless defined $body;
    my $pkg = 'main';
    my $gv  = eval { $cv->GV };
    if ( $gv && ref $gv eq 'B::GV' ) {
        my $stash = eval { $gv->STASH->NAME };
        $pkg = $stash if defined $stash && $stash ne '';
    }
    return _transport_marker(
        'code',
        body => $body,
        pad  => \%pad,
        pkg  => $pkg,
    );
}

sub _transport_unpack {
    my ($bytes) = @_;
    my $ref = _transport_thaw($bytes);
    return _transport_unpack_node($$ref);
}

sub _transport_unpack_node {
    my ($node) = @_;
    if ( blessed($node)
        && blessed($node) eq
        'Developer::Dashboard::GoRoutine::Transport::Marker' )
    {
        my $kind = $node->{kind};
        return _transport_unpack_code($node) if $kind eq 'code';
        return _dbi_materialise($node)        if $kind eq 'dbi';
        if ( $kind eq 'handle' ) {
            die "channel transport: a crossed handle cannot be "
                . "materialised in this build"
                unless defined &_transport_unpack_handle;
            return _transport_unpack_handle($node);
        }
        die "channel transport: a crossed value of kind '$kind' "
            . "cannot be materialised";
    }
    my $type = reftype($node);
    return $node unless defined $type;
    if ( $type eq 'ARRAY' ) {
        $_ = _transport_unpack_node($_) for @$node;
        return $node;
    }
    if ( $type eq 'HASH' ) {
        for my $k ( keys %$node ) {
            $node->{$k} = _transport_unpack_node( $node->{$k} );
        }
        return $node;
    }
    if ( $type eq 'SCALAR' || $type eq 'REF' ) {
        $$node = _transport_unpack_node($$node);
        return $node;
    }
    return $node;
}

# _transport_unpack_code($marker)
# Rebuilds a live coderef from a snapshot: the captured values
# are materialised first, then bound as lexicals of the recorded
# names over the deparsed body, evaluated in the package the
# coderef was defined in. The result is a snapshot in the ruled
# sense - it runs with the send-time values whatever the sender
# did with its variables afterwards.
sub _transport_unpack_code {
    my ($marker) = @_;
    my %vals;
    for my $name ( keys %{ $marker->{pad} } ) {
        $vals{$name} = _transport_unpack_node( $marker->{pad}{$name} );
    }
    my $prelude = '';
    for my $name ( sort keys %vals ) {
        my $sigil = substr( $name, 0, 1 );
        if    ( $sigil eq '$' ) { $prelude .= "my $name = \$vals->{'$name'}; " }
        elsif ( $sigil eq '@' ) { $prelude .= "my $name = \@{ \$vals->{'$name'} }; " }
        elsif ( $sigil eq '%' ) { $prelude .= "my $name = \%{ \$vals->{'$name'} }; " }
    }
    my $body = $marker->{body};
    die "channel transport: a crossed code snapshot is malformed"
        unless $body =~ s/\A\{/{$prelude/;
    my $pkg   = $marker->{pkg} || 'main';
    my $maker = eval "package $pkg; sub { my \$vals = shift; return sub $body }";
    die "channel transport: a crossed code snapshot does not rebuild: $@"
        if $@ || !defined $maker;
    return $maker->( \%vals );
}

# ----------------------------------------------------------------------
# Kind 'handle' (R647 Part B, Owen). The stream itself crosses,
# never a copy of it: _transport_pack_handle registers the
# handle's descriptor in the engine's process handle registry
# (the _eng_handle_ XSUBs in GoRoutineEngine.h), which duplicates
# the descriptor at register time and holds that duplicate under
# a token, so the open file description stays alive and its
# descriptor number cannot be reused if the sender closes its
# handle while the value is queued. The sender's own handle is
# never closed, moved or touched. _transport_unpack_handle
# consumes the token: the registry duplicates its held descriptor
# for the receiver, and that duplicate shares the open file
# description, so position and connection are shared with the
# sender. The mode comes back from the registry: derived from the
# held descriptor's flags at materialise time on POSIX, and the
# register-time hint on Windows, whose CRT has no descriptor
# access-mode query - which is why pack passes the hint it reads
# from the handle's own flags. The received handle is blessed
# back into the sender's class where there was one, so an
# IO::Socket crosses as the same connection in its own class.
# File::Temp is the one exception: it is an ownership object
# whose destructor unlinks the file, so its stream crosses but
# its class does not - a second File::Temp owner would unlink
# the sender's file when it died.
# ----------------------------------------------------------------------

# _transport_pack_handle($node)
# Called by the pack walk for a GLOB or IO node, after the DBI
# and CODE checks. Registers the stream and returns the marker,
# or undef when this node has no descriptor to register.
sub _transport_pack_handle {
    my ($node) = @_;
    my $fd = fileno($node);
    return undef unless defined $fd;
    # PerlIO buffers sit between the handle's logical position
    # and the descriptor's raw position: a sender that read one
    # line may hold the next line in its buffer, where a raw
    # descriptor duplicate cannot see it, and unflushed output
    # has not reached the descriptor at all. Seeking the handle
    # to its own logical position flushes both buffers and puts
    # the descriptor exactly where the handle says it is, without
    # moving the handle's logical position or touching its
    # usability. Unseekable streams (sockets, pipes) are
    # registered as they stand: tell can report 0 for a socket,
    # so seekability is proven by the seek itself, and an ESPIPE
    # failure means the stream was never seekable.
    my $pos = tell($node);
    if ( defined $pos && $pos >= 0 ) {
        require Errno;
        if ( !seek( $node, $pos, 0 ) ) {
            die "channel transport: cannot synchronise a handle "
                . "with its descriptor: $!"
                unless $!{ESPIPE};
        }
    }
    my $class = blessed($node) || '';
    $class = '' if $class eq 'File::Temp';
    my $hint  = _transport_handle_hint($node);
    my $token = _eng_handle_register( $fd, $class, $hint );
    die "channel transport: handle registration failed for descriptor $fd"
        if $token < 0;
    return _transport_marker( 'handle', token => $token );
}

# _transport_handle_hint($node)
# The access mode the registry token carries for a handle:
# 'r', 'w' or 'rw' where the platform can say, or 'any' where
# it cannot. fcntl F_GETFL is the portable read, but some
# platforms' Fcntl does not define that constant at all
# (Windows is the standing case), and dying at the flag read
# kills every handle crossing on that platform. 'any' defers
# the decision to materialise, which holds the receiver's own
# duplicated descriptor and can try the modes in turn.
sub _transport_handle_hint {
    my ($node) = @_;
    require Fcntl;
    my $getfl = eval { Fcntl::F_GETFL() };
    return 'any' unless defined $getfl;
    my $flags = fcntl( $node, $getfl, 0 );
    die "channel transport: cannot read a handle's flags: $!"
        unless defined $flags;
    my $acc = $flags & Fcntl::O_ACCMODE();
    return $acc == Fcntl::O_RDWR()   ? 'rw'
        : $acc == Fcntl::O_WRONLY() ? 'w'
        :                             'r';
}

# _transport_unpack_handle($marker)
# Materialises a crossed handle from its registry token and
# returns it. The token is consumed by the registry call, so a
# marker materialises exactly once.
sub _transport_unpack_handle {
    my ($marker) = @_;
    my ( $rc, $fd, $class, $mode ) = _eng_handle_materialise( $marker->{token} );
    die "channel transport: a crossed handle cannot be materialised "
        . "(registry code $rc)"
        if $rc != 0 || !defined $fd || $fd < 0;
    my $fh;
    if ( defined $mode && $mode ne 'any' ) {
        my $op = $mode eq 'rw' ? '+<&=' : $mode eq 'w' ? '>&=' : '<&=';
        open $fh, $op, $fd
            or die "channel transport: cannot open a crossed handle: $!";
    }
    else {
        # The sender's platform could not name the mode. The
        # descriptor materialised here is this interpreter's own
        # duplicate, and a failed open does not consume it, so
        # the modes are tried in turn; exactly one matches the
        # descriptor's own access, and if none opens the value
        # dies by name rather than arriving in a wrong mode.
        for my $op ( '+<&=', '<&=', '>&=' ) {
            last if open $fh, $op, $fd;
        }
        die "channel transport: cannot open a crossed handle in any mode"
            unless $fh;
    }
    # The re-open above is a fresh handle on this platform: on
    # Windows a fresh handle carries the CRLF translation layer,
    # so bytes written through the crossed handle would land
    # translated - bytes in the file the writer never wrote.
    # The crossed handle carries the binary layer instead, so
    # the bytes written are the bytes received.
    binmode $fh
        or die "channel transport: cannot set a crossed handle binary: $!";
    if ( $class ) { bless $fh, $class; }
    return $fh;
}

# ----------------------------------------------------------------------
# The DBI owner proxy (R647 Part C). A database handle's state
# lives in the interpreter that opened it, so the handle itself
# never crosses: _dbi_register keeps the live handle in this
# interpreter's %DBI_OWNED under a token that names its owner,
# and the receiver materialises a proxy object. A method call on
# the proxy is marshalled as a request on the token's request
# channel; the owner executes it against the live handle and
# answers on the response channel, arguments and results riding
# the same transport as any channel value (so a prepare through
# the proxy yields a statement-handle proxy in return). The owner
# services requests from pump - every main-thread wait pumps
# after the wait-composition fix - and from its own proxy
# response waits, which is what lets a routine call back into a
# handle whose owner is itself blocked waiting for that routine.
# A call whose owner is already blocked upstream in the same
# call chain dies loudly as a deadlock instead of hanging: the
# chain of blocked interpreter ids travels with each request.
# A handle received back by its own interpreter collapses to the
# live handle itself. Registrations live for the process; a
# worker-owned handle is serviced when its owner next waits or
# proxy-waits, which is the stated limit of this part.
# ----------------------------------------------------------------------

our %DBI_OWNED;
our $_DBI_NEXT_TOKEN = 0;
our $_DBI_CHAIN;

sub _dbi_interp_id {
    return refaddr( \%DBI_OWNED );
}

sub _dbi_register {
    my ($handle) = @_;
    my $kind  = $handle->isa('DBI::st') ? 'st' : 'db';
    my $token = _dbi_interp_id() . ':' . ++$_DBI_NEXT_TOKEN;
    $DBI_OWNED{$token} = { handle => $handle, kind => $kind };
    channel( slot => "dbi-req-$token", 16 );
    channel( slot => "dbi-rsp-$token", 16 );
    return _transport_marker( 'dbi', token => $token, dbkind => $kind );
}

sub _dbi_materialise {
    my ($marker) = @_;
    my $token = $marker->{token};
    if ( $DBI_OWNED{$token} ) {
        return $DBI_OWNED{$token}{handle};
    }
    return bless { token => $token, kind => $marker->{dbkind} },
        'Developer::Dashboard::GoRoutine::Transport::DBIProxy';
}

sub _dbi_service_pending {
    return unless %DBI_OWNED;
    for my $token ( keys %DBI_OWNED ) {
        while (1) {
            my ( $rc, $bytes ) = _eng_chan_try_receive("dbi-req-$token");
            last if $rc != 0 || !defined $bytes;
            my $req = _transport_unpack($bytes);
            _dbi_serve_one( $token, $req );
        }
    }
    return;
}

sub _dbi_serve_one {
    my ( $token, $req ) = @_;
    my $entry  = $DBI_OWNED{$token} or return;
    my $handle = $entry->{handle};
    my $method = $req->{method};
    my @args   = @{ $req->{args} || [] };
    local $_DBI_CHAIN = $req->{chain};
    my @ret;
    my $err;
    if ( $req->{wantarray} ) {
        @ret = eval { $handle->$method(@args) };
        $err = $@;
    }
    elsif ( defined $req->{wantarray} ) {
        $ret[0] = eval { $handle->$method(@args) };
        $err = $@;
    }
    else {
        eval { $handle->$method(@args) };
        $err = $@;
    }
    my $rsp = $err
        ? { ok => 0, err => "$err" }
        : { ok => 1, ret => \@ret };
    channel( send => "dbi-rsp-$token", $rsp );
    return;
}

sub _dbi_call {
    my ( $token, $method, $wantarray, @args ) = @_;
    my @chain = $_DBI_CHAIN ? @$_DBI_CHAIN : ( _dbi_interp_id() );
    my ($owner) = split /:/, $token;
    if ( grep { $_ eq $owner } @chain ) {
        die "channel transport: DBI proxy deadlock - $method on "
            . "handle $token would wait on an interpreter already "
            . "blocked in this call chain";
    }
    channel( send => "dbi-req-$token",
        { method => $method, wantarray => $wantarray,
          args => \@args, chain => \@chain } );
    while (1) {
        my ( $rc, $bytes ) = _eng_chan_try_receive("dbi-rsp-$token");
        if ( $rc == 0 && defined $bytes ) {
            my $rsp = _transport_unpack($bytes);
            die $rsp->{err} if !$rsp->{ok};
            return $wantarray ? @{ $rsp->{ret} } : $rsp->{ret}[0];
        }
        _dbi_service_pending();
        if ($_ENG_WORKER) {
            Time::HiRes::sleep(0.005);
        }
        else {
            pump(0.005);
        }
    }
}

# _channel_send($name, $value)
# Freezes the value and queues the bytes on the named channel,
# waiting while the queue is at the slot bound. A send on a closed
# channel dies.
sub _channel_send {
    my ( $name, $value ) = @_;
    die "channel(send) needs a channel name" unless defined $name;
    die "channel name '$name' is reserved: a name ending in :done "
        . "belongs to a context's done channel"
        if $name =~ /:done\z/;
    my $bytes = _transport_pack($value);
    if ($_ENG_WORKER) {
        my $rc = _eng_chan_send( $name, $bytes );
        die "send on closed channel" if $rc == -1;
        die "channel() send failed for channel '$name'" if $rc != 0;
        return;
    }
    # On the main interpreter a blocking wait must service the
    # dispatch while it waits (the wait-composition contract): the
    # receiver that frees a slot, or the close that ends the wait,
    # can belong to a triggered routine only this thread can run.
    while (1) {
        my $rc = _eng_chan_try_send( $name, $bytes );
        return if $rc == 0;
        die "send on closed channel" if $rc == -1;
        die "channel() send failed for channel '$name'" if $rc != -4;
        pump(0.005);
    }
}

# _channel_receive_raw($name)
# Takes the head value of the named channel, waiting while it is
# empty and open. Returns (1, $value) for a delivered value and
# (0, undef) for a closed, drained channel.
sub _channel_receive_raw {
    my ($name) = @_;
    die "channel(receive) needs a channel name" unless defined $name;
    if ($_ENG_WORKER) {
        my ( $rc, $bytes ) = _eng_chan_receive($name);
        die "channel() receive failed for channel '$name'" if $rc != 0;
        return ( 0, undef ) unless defined $bytes;
        return ( 1, _transport_unpack($bytes) );
    }
    # Main interpreter: the wait-composition loop, as in send.
    # The receive stands as a waiting receiver while it waits, so
    # a rendezvous sender can hand its value into the queue (the
    # blocking form's registration, which the try form omits).
    _eng_chan_recv_waiter( $name, 1 );
    my $result;
    my $ok = eval {
        while (1) {
            my ( $rc, $bytes ) = _eng_chan_try_receive($name);
            die "channel() receive failed for channel '$name'"
                if $rc != 0 && $rc != -4;
            if ( $rc == 0 ) {
                if ( defined $bytes ) {
                    $result = [ 1, _transport_unpack($bytes) ];
                }
                else {
                    $result = [ 0, undef ];
                }
                last;
            }
            pump(0.005);
        }
        1;
    };
    my $err = $@;
    _eng_chan_recv_waiter( $name, -1 );
    die $err if !$ok;
    return @$result;
}

# _channel_receive($name)
# The verb form: returns the value, or undef on a closed, drained
# channel.
sub _channel_receive {
    my ($name) = @_;
    my ( $has, $value ) = _channel_receive_raw($name);
    return $value;
}

# _channel_close($name)
# Closes the named channel (Go shape): receivers drain the queue
# and then receive undef; closing an already-closed channel dies.
sub _channel_close {
    my ($name) = @_;
    die "channel(close) needs a channel name" unless defined $name;
    die "channel name '$name' is reserved: a name ending in :done "
        . "belongs to a context's done channel"
        if $name =~ /:done\z/;
    my $rc = _eng_chan_close($name);
    die "close of closed channel" if $rc == -2;
    die "channel() close failed for channel '$name'" if $rc != 0;
    return 1;
}

# choose(@cases)
# Go's select in the family shape (Michael's ruling: the function
# is named choose). Each case is a descriptor: { receive => 'name',
# into => \$v } or { send => ['name', $value] }, plus at most one
# { default => 1 }. Blocks until one case can proceed, fires it,
# and returns its index in the argument list. With a default case
# and nothing ready, returns -1 at once. When several cases are
# ready together the choice among them is random, as in Go - no
# fixed bias. Readiness is read from the registry snapshots and
# the firing itself uses the engine's non-blocking operations, so
# a case raced by another receiver or sender simply re-enters the
# wait instead of blocking the choose.
sub choose {
    my @cases = @_;
    my @work;
    my $has_default = 0;
    for my $i ( 0 .. $#cases ) {
        my $case = $cases[$i];
        die "choose() cases must be hash references"
            unless ref $case eq 'HASH';
        if ( $case->{default} ) {
            $has_default = 1;
            next;
        }
        if ( defined $case->{receive} ) {
            die "choose() receive case needs an into scalar reference"
                unless ref $case->{into} eq 'SCALAR';
            push @work,
                { kind => 'receive', name => $case->{receive},
                  into => $case->{into}, index => $i };
        }
        elsif ( defined $case->{send} ) {
            die "choose() send case must be [name, value]"
                unless ref $case->{send} eq 'ARRAY'
                && @{ $case->{send} } == 2;
            push @work,
                { kind => 'send', name => $case->{send}[0],
                  value => $case->{send}[1], index => $i };
        }
        else {
            die "choose() case needs a receive, send or default key";
        }
    }
    return -1 if !@work && $has_default;
    die "choose() needs at least one case" unless @work;

    my $stood = 0;
    my $result;
    my $ok = eval {
        while (1) {
            # Read the registry-wide change counter BEFORE the
            # readiness scan: the wait below sleeps only while
            # the counter still equals this value, so a change
            # that lands during the scan is never slept through.
            my $any_gen = _eng_any_gen();
            my @ready;
            for my $case (@work) {
                my ( $qlen, $closed, $gen, $wr, undef, $slot )
                    = _eng_chan_snapshot( $case->{name} );
                $case->{gen} = $gen;
                if ( $case->{kind} eq 'receive' ) {
                    push @ready, $case if $qlen > 0 || $closed;
                }
                else {
                    push @ready, $case
                        if $closed || $qlen < $slot
                        || ( $qlen == 0 && $wr > 0 );
                }
            }
            if (@ready) {
                my $case = $ready[ int( rand( scalar @ready ) ) ];
                if ( $case->{kind} eq 'receive' ) {
                    my ( $rc, $bytes )
                        = _eng_chan_try_receive( $case->{name} );
                    if ( $rc == 0 ) {
                        ${ $case->{into} }
                            = defined $bytes
                            ? ${ _transport_thaw($bytes) }
                            : undef;
                        $result = $case->{index};
                        last;
                    }
                }
                else {
                    my $bytes = _transport_pack( $case->{value} );
                    my $rc = _eng_chan_try_send( $case->{name}, $bytes );
                    if ( $rc == 0 ) {
                        $result = $case->{index};
                        last;
                    }
                    die "send on closed channel" if $rc == -1;
                }
                next;
            }
            if ($has_default) { $result = -1; last; }
            # Nothing ready and no default: stand as a waiting
            # receiver on every receive-case channel, so a
            # rendezvous sender can hand its value into the queue
            # and wake this choose, then sleep on the
            # registry-wide change counter. Sleeping on ONE
            # channel's generation in rotation was the R664 K13
            # defect: a value delivered on another case did not
            # wake this choose, so a later change (a cancel
            # closing the done channel) competed with the value
            # already delivered, and a stopped context(after)
            # callback could still fire.
            if ( !$stood ) {
                for my $case (@work) {
                    next unless $case->{kind} eq 'receive';
                    _eng_chan_recv_waiter( $case->{name}, 1 );
                }
                $stood = 1;
                next;
            }
            _eng_any_wait( $any_gen, 5 );
            # Service the dispatch while choosing (a no-op in a
            # worker interpreter): the case that wakes this choose
            # can belong to a triggered routine on this thread.
            pump(0);
        }
        1;
    };
    my $err = $@;
    if ($stood) {
        for my $case (@work) {
            next unless $case->{kind} eq 'receive';
            _eng_chan_recv_waiter( $case->{name}, -1 );
        }
    }
    die $err if !$ok;
    return $result;
}

# context(verb => 'name', ...)
# Go's context specification in the family shape (section 5D):
# named contexts carrying cancellation, deadlines and values down
# a derivation chain. The state lives in the C registry, so a
# routine on an engine thread reads its context from its own
# interpreter. Cancellation is cooperative, exactly as in Go: a
# routine watches its context (through err, or by receiving on
# the done channel) and stops itself; a routine that never looks
# is never forced. The done channel of the context named N is the
# channel named 'N:done'; the C sweeper closes it when the
# context's computed state turns done - by its own cancel, by a
# parent's cancel cascading down, or by a deadline passing.
sub context {
    my ( $verb, @rest ) = @_;
    die "context() needs a verb" unless defined $verb;

    if ( $verb eq 'background' || $verb eq 'todo' ) {
        my ($name) = @rest;
        die "context($verb) needs a name" unless defined $name;
        my $rc = _eng_ctx_create( $name, undef, 0, 0 );
        die "context($verb) failed for '$name'" if $rc != 0;
        return $name;
    }

    if (   $verb eq 'with_cancel'
        || $verb eq 'with_cancel_cause'
        || $verb eq 'with_timeout'
        || $verb eq 'with_deadline'
        || $verb eq 'without_cancel' )
    {
        my ( $name, %opts ) = @rest;
        die "context($verb) needs a name" unless defined $name;
        my $deadline = 0;
        if ( $verb eq 'with_timeout' ) {
            die "context(with_timeout) needs seconds"
                unless defined $opts{seconds};
            $deadline = Time::HiRes::time() + $opts{seconds};
        }
        elsif ( $verb eq 'with_deadline' ) {
            die "context(with_deadline) needs at"
                unless defined $opts{at};
            $deadline = 0 + $opts{at};
        }
        my $rc = _eng_ctx_create( $name, $opts{parent},
            $verb eq 'without_cancel' ? 1 : 0, $deadline );
        die "context($verb) failed for '$name'" if $rc != 0;
        return $name;
    }

    if ( $verb eq 'cancel' ) {
        my ( $name, %opts ) = @rest;
        die "context(cancel) needs a name" unless defined $name;
        my $cause = defined $opts{cause} ? $opts{cause} : 'context cancelled';
        my $rc = _eng_ctx_cancel( $name, $cause );
        die "context(cancel) failed for '$name'" if $rc != 0;
        # Close this context's own done channel at once; the
        # sweeper closes the descendants' channels as their
        # computed states turn done.
        _eng_chan_close("$name:done");
        return;
    }

    if ( $verb eq 'err' ) {
        my ($name) = @rest;
        die "context(err) needs a name" unless defined $name;
        my ($state) = _eng_ctx_err($name);
        return undef if $state == 0;
        return $state == 1 ? 'cancelled' : 'deadline';
    }

    if ( $verb eq 'cause' ) {
        my ($name) = @rest;
        die "context(cause) needs a name" unless defined $name;
        my ( $state, $cause ) = _eng_ctx_err($name);
        return undef if $state == 0;
        return $cause;
    }

    if ( $verb eq 'deadline' ) {
        my ($name) = @rest;
        die "context(deadline) needs a name" unless defined $name;
        my ( undef, undef, $deadline, $has ) = _eng_ctx_err($name);
        return ( $has ? $deadline : undef, $has ? 1 : 0 );
    }

    if ( $verb eq 'set' ) {
        my ( $name, %pairs ) = @rest;
        die "context(set) needs a name" unless defined $name;
        for my $key ( keys %pairs ) {
            my $bytes = _transport_freeze( \$pairs{$key} );
            my $rc = _eng_ctx_set( $name, $key, $bytes );
            die "context(set) failed for '$name'" if $rc != 0;
        }
        return;
    }

    if ( $verb eq 'get' ) {
        my ( $name, $key ) = @rest;
        die "context(get) needs a name and a key"
            unless defined $name && defined $key;
        my ( $found, $bytes ) = _eng_ctx_get( $name, $key );
        return undef unless $found;
        my $ref = _transport_thaw($bytes);
        return $$ref;
    }

    if ( $verb eq 'after' ) {
        my ( $name, $code ) = @rest;
        die "context(after) needs a name and a code reference"
            unless defined $name && ref $code eq 'CODE';
        my $stopname = 'afterstop:' . ++$_AUTO_CHAN_ID . ':' . $$ . ':'
            . int( _ev_now() * 1_000_000 );
        my $watcher = sub {
            my ( $done_value, $stop_value );
            my $fired = choose(
                { receive => "$name:done", into => \$done_value },
                { receive => $stopname,   into => \$stop_value },
            );
            if ( $fired == 0 ) {
                # A stop whose send completed before this
                # watcher commits must win over the done branch:
                # its value was already queued when the done
                # channel closed, but choose can wake on the
                # close and pick done with both cases ready.
                # Re-check the stop channel before firing. A
                # stop still racing (its send not yet complete)
                # loses, as in Go.
                my ( $rc, $bytes ) = _eng_chan_try_receive($stopname);
                $fired = 1 if $rc == 0;
            }
            $code->() if $fired == 0;
            exit;
        };
        my $rc = _eng_go($watcher);
        die "context(after) could not start its watcher" if $rc != 0;
        return sub {
            # The watcher needs a moment to start standing on the
            # stop channel, so the stop send retries briefly; if
            # the done channel closes first, the watcher has fired
            # (or is firing) and the stop has lost, as in Go.
            my $bytes    = _transport_freeze( \'stop' );
            my $deadline = Time::HiRes::time() + 15;
            while (1) {
                my $sent = _eng_chan_try_send( $stopname, $bytes );
                return 1 if $sent == 0;
                my ( undef, $closed )
                    = _eng_chan_snapshot("$name:done");
                return 0 if $closed;
                return 0 if Time::HiRes::time() > $deadline;
                Time::HiRes::sleep(0.005);
            }
        };
    }

    die "context() unknown verb '$verb'";
}

# waitgroup(verb => 'name', ...)
# The WaitGroup shape (section 5C): waitgroup(add => 'name')
# adds one (or waitgroup(add => 'name', $n) adds n),
# waitgroup(done => 'name') marks one done, and
# waitgroup(wait => 'name') blocks while the counter is above
# zero, returning at once at zero. First use of a name creates
# the counter, in the C registry like the channels, so routines
# on engine threads mark done from their own interpreters. A
# counter driven below zero dies loudly at the call site.
sub waitgroup {
    my ( $verb, $name, $n ) = @_;
    die "waitgroup() needs a verb (add, done or wait)"
        unless defined $verb;
    die "waitgroup() needs a counter name" unless defined $name;
    if ( $verb eq 'add' ) {
        $n = 1 unless defined $n;
        die "waitgroup(add) count must be an integer"
            unless $n =~ /\A-?\d+\z/;
        my ( $rc, $count ) = _eng_wg_add( $name, 0 + $n );
        die "waitgroup counter '$name' went below zero" if $rc == -5;
        die "waitgroup(add) failed for counter '$name'" if $rc != 0;
        return $count;
    }
    if ( $verb eq 'done' ) {
        my ( $rc, $count ) = _eng_wg_add( $name, -1 );
        die "waitgroup counter '$name' went below zero" if $rc == -5;
        die "waitgroup(done) failed for counter '$name'" if $rc != 0;
        return $count;
    }
    if ( $verb eq 'wait' ) {
        if ($_ENG_WORKER) {
            my $rc = _eng_wg_wait($name);
            die "waitgroup(wait) failed for counter '$name'" if $rc != 0;
            return;
        }
        # Main interpreter: the wait-composition loop - the last
        # done can belong to a triggered routine on this thread.
        while (1) {
            my ( $rc, $count ) = _eng_wg_add( $name, 0 );
            die "waitgroup(wait) failed for counter '$name'" if $rc != 0;
            return if $count <= 0;
            pump(0.005);
        }
    }
    die "waitgroup() unknown verb '$verb'";
}

# Shutdown drain. The C atexit drain ran after global destruction, when
# calling Perl code is unsafe; an END block runs while the interpreter can
# still execute code, on the main thread. Repeating (service) routines are
# cancelled first, because they never finish on their own. Finite routines
# are then drained with a 30 second bound, so a stuck routine cannot hang
# process exit; after the bound the process exits as it used to, leaving
# still-running routines behind. Forked children do not drain the
# parent's queue. POSIX::_exit still skips END blocks, as before.
END {
    return if $$ != $_LOAD_PID;
    for my $id (keys %ROUTINES) {
        my $rec = $ROUTINES{$id};
        next unless $rec && $rec->{repeating};
        next if _is_finished_state($rec->{state});
        _cancel_routine($id, 'killed');
    }
    # The drain reads the clock (_ev_now) and pumps, and the clock can
    # croak if clock_gettime fails. At shutdown that must end the drain,
    # not abort it, so the clock-touching drain runs inside an eval.
    eval {
        my $deadline = _ev_now() + 30;
        while (1) {
            my @pending = grep { $_->{state} eq 'pending' } values %ROUTINES;
            last unless @pending;
            # A callback dispatched during the drain can register a new
            # repeating routine; cancel it too, or the drain would pump
            # for its timer until the deadline instead of finishing.
            for my $rec (@pending) {
                next unless $rec->{repeating};
                _cancel_routine($rec->{id}, 'killed');
            }
            @pending = grep { $_->{state} eq 'pending' } values %ROUTINES;
            last unless @pending;
            my $remaining = $deadline - _ev_now();
            last if $remaining <= 0;
            pump($remaining);
        }
        1;
    };
}

package Developer::Dashboard::GoRoutine::Channel;

use strict;
use warnings;

# A channel handle backed by a named entry in the C engine
# registry (see GoRoutine.pm's channel()): the handle carries only
# the entry's name, so a handle captured in a routine's closure
# reaches the same channel from any interpreter. Every operation
# drops into the engine registry; values cross as frozen bytes.

sub _check {
    my ($self) = @_;
    die "invalid channel handle" unless ref($self) && exists $self->{name};
    return $self;
}

# send($value)
# Queues a value on the channel, waiting while the queue is at
# its slot bound (or, with no slots, until a receiver takes it).
# Sending on a closed channel throws an exception.
sub send {
    my ( $self, $value ) = @_;
    $self->_check;
    Developer::Dashboard::GoRoutine::_channel_send( $self->{name}, $value );
    return $self;
}

# receive()
# Takes the head value, waiting while the channel is empty and
# open. A closed, drained channel returns undef in scalar context
# or (undef, 0) in list context; a successful list-context
# receive returns ($value, 1).
sub receive {
    my ($self) = @_;
    $self->_check;
    my ( $has, $value ) =
        Developer::Dashboard::GoRoutine::_channel_receive_raw( $self->{name} );
    return wantarray ? ( $has ? ( $value, 1 ) : ( undef, 0 ) ) : $value;
}

# close()
# Closes the channel (Go shape): receivers drain the queue and
# then receive undef; closing an already-closed channel dies.
sub close {
    my ($self) = @_;
    $self->_check;
    Developer::Dashboard::GoRoutine::_channel_close( $self->{name} );
    return $self;
}

sub is_closed {
    my ($self) = @_;
    $self->_check;
    my ( undef, $closed ) =
        Developer::Dashboard::GoRoutine::_eng_chan_snapshot( $self->{name} );
    return $closed ? 1 : 0;
}

# size()
# Number of values a receive() would return at once: the queued
# values plus the values offered by senders currently waiting to
# hand over (the rendezvous case), matching what the count meant
# when the queue lived in Perl.
sub size {
    my ($self) = @_;
    $self->_check;
    my ( $qlen, undef, undef, undef, $ws ) =
        Developer::Dashboard::GoRoutine::_eng_chan_snapshot( $self->{name} );
    return 0 + $qlen + $ws;
}

# capacity()
# The channel's current slot: its dynamic queue size.
sub capacity {
    my ($self) = @_;
    $self->_check;
    my ( undef, undef, undef, undef, undef, $slot ) =
        Developer::Dashboard::GoRoutine::_eng_chan_snapshot( $self->{name} );
    return 0 + $slot;
}

package Developer::Dashboard::GoRoutine::Routine;

use strict;
use warnings;

sub _rec {
    my ($self) = @_;
    die "invalid go routine handle" unless ref($self) && exists $self->{id};
    my $rec = Developer::Dashboard::GoRoutine::_routine_record($self->{id});
    die "invalid go routine handle" unless $rec;
    return $rec;
}

sub is_running {
    my ($self) = @_;
    return $self->_rec->{state} eq 'running' ? 1 : 0;
}

sub age {
    my ($self) = @_;
    my $rec = $self->_rec;
    my $end = $rec->{finished_at} // Developer::Dashboard::GoRoutine::_ev_now();
    return 0 + ($end - $rec->{started_at});
}

sub kill {
    my ($self) = @_;
    my $rec = $self->_rec;
    return Developer::Dashboard::GoRoutine::_cancel_routine($rec->{id}, 'killed') ? 1 : 0;
}

sub timeout {
    my ($self, $seconds) = @_;
    die "timeout() requires a non-negative number of seconds"
        unless defined($seconds)
            && $seconds =~ /\A(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\z/
            && 0 + $seconds == 0 + $seconds
            && abs(0 + $seconds) < 1e308;

    my $rec = $self->_rec;
    Developer::Dashboard::GoRoutine::_set_routine_timeout($rec->{id}, 0 + $seconds);
    return $self;
}

sub status {
    my ($self) = @_;
    return $self->_rec->{state};
}

# error()
# The error a failed routine died with, or undef when it did not fail.
# A routine that dies with a false value ("" or 0) still records it:
# the error is defined, even though it is false.
sub error {
    my ($self) = @_;
    return $self->_rec->{error};
}

sub is_killed {
    my ($self) = @_;
    my $status = $self->status;
    return ($status eq 'killed' || $status eq 'timed_out') ? 1 : 0;
}

# cancel_requested()
# True when kill or a timeout has asked this routine to stop while it was
# running. A callback that yields (pumps, or returns) should check this
# and wind down; the engine cannot interrupt code that never yields.
sub cancel_requested {
    my ($self) = @_;
    return $self->_rec->{cancel_requested} ? 1 : 0;
}

# Releasing the handle does not stop the routine: the record (and its
# callback) is held by the registry, not by the handle, so the routine
# keeps running until it finishes or is cancelled.
sub DESTROY {
    my ($self) = @_;
    return unless ref($self) && exists $self->{id};
    Developer::Dashboard::GoRoutine::_routine_handle_destroyed($self->{id});
    return;
}

package Developer::Dashboard::GoRoutine;

1;

# ----------------------------------------------------------------------
# The receiver-side DBI proxy object. Every method call is
# marshalled to the owning interpreter by _dbi_call; the object
# itself holds nothing but the token and the handle kind.
# DESTROY is local on purpose: destroying a proxy never touches
# the owner's live handle.
# ----------------------------------------------------------------------

package Developer::Dashboard::GoRoutine::Transport::DBIProxy;

use strict;
use warnings;

our $AUTOLOAD;

sub AUTOLOAD {
    my $self   = shift;
    my $method = $AUTOLOAD;
    $method =~ s/.*:://;
    return if $method eq 'DESTROY';
    return Developer::Dashboard::GoRoutine::_dbi_call(
        $self->{token}, $method, wantarray, @_ );
}

sub DESTROY { return; }

1;

__END__

=head1 NAME

Developer::Dashboard::GoRoutine - go-style routines that run genuinely in parallel, with named channels, waitgroups and contexts

=head1 PURPOSE

This module provides the Developer Dashboard concurrency API: Perl
goroutines that run genuinely in parallel on a C engine, named channels,
waitgroups and contexts in Go's shape, and native operating system
process management. It keeps those facilities under the existing
C<Developer::Dashboard::*> namespace while loading their implementation
from the distribution's XS bundle.

=head1 WHY IT EXISTS

Dashboard collectors, services, and tools need concurrent work and managed
subprocesses across supported operating systems. Perl's direct C<fork()> is
not portable to Windows, and Perl's own threads machinery is heavy and
complicated. This module supplies a C engine under a plain Perl API, so
routines run in parallel the same way on every supported platform, alongside
explicit APIs for independent child processes, with errors surfaced to the
caller.

=head1 WHEN TO USE

Use C<go> for a Perl callback that should run in parallel with the rest of
the program, C<channel> and C<choose> when routines need to exchange values
or wait on each other, and C<context> when work needs cancellation, a
deadline, or request-scoped values. Use C<waitgroup> to wait for one set of
routines, or C<wait_all> before program exit whenever outstanding routines
must finish. Choose C<spawn> instead of C<go> when the work must run as a
separate process rather than inside this one.

=head1 HOW TO USE

Import C<go>, C<channel>, C<choose>, C<waitgroup>, C<wait_all> and
C<context> from this module, or call their fully-qualified names; importing
C<Developer::Dashboard> makes them available with no import list. Channels
are named: send and receive act on the name, and a channel can be closed to
wake its waiters. A plain C<go> returns nothing: wait for plain routines
through channels and waitgroups, and cancel them through a context. A
C<go> with triggers returns a routine handle, for the service routines
that need inspecting, timing out or cancelling directly. For
subprocesses, pass an argument array and an optional hash of
working-directory, environment, stream-redirection, or process-group options
to C<spawn>, then inspect, wait for, or terminate the returned process id.

=head1 WHAT USES IT

RuntimeManager uses the process API for collector and web-service supervision.
Collector workers are launched and managed through that same process API.
The web frontend uses one repeating C<go> routine for its SSL stepping.
Other Dashboard Perl code can import this module directly when it needs
parallel routines, channels, or subprocess lifecycle control.

=head1 SYNOPSIS

    use Developer::Dashboard::GoRoutine;

    go sub {
        channel(send => 'jobs', { id => 1, status => 'done' });
    };

    wait_all();

    my $job = channel(receive => 'jobs');
    print $job->{status};

    go sub {
        my $value = channel(receive => 'numbers');
        print $value;
    };

    channel(send => 'numbers', 123);
    wait_all();

=head1 DESCRIPTION

C<go> starts a Perl callback as a routine, and routines run genuinely
in parallel. The engine is written in C and reached through the XS
bundle: each plain routine runs on its own engine thread, carrying an
interpreter the engine owns, so ten routines that each sleep for up to
two seconds finish in about the longest single sleep, not the sum of
the sleeps, and a routine that blocks stalls nothing but itself. No
Perl code ever sees a thread: there is no C<fork()>, which does not
work on Windows, and no Perl C<threads> module; the threading is the C
engine's own machinery under the Perl API, and the exported functions
are the whole surface.

C<go(sub { ... }, \%opts)> adds a trigger: C<after> for a one-shot
timer, C<every> for a repeating timer, C<readable> / C<writable> for
IO readiness, C<pid> for process exit. A call with triggers is a
service routine and keeps its main-thread dispatch; only a plain
call, with no triggers, is dispatched to the parallel engine.

A plain C<go> returns nothing. There is no handle, no process id
and no name to wait on, by design: waiting for one routine is
receiving on a channel it sends on when it finishes, waiting for a
set is a C<waitgroup>, and waiting for everything is C<wait_all>.
See L</waitgroup> and L</wait_all>. A plain routine that dies has
its error caught by the engine and simply ends: there is no handle
to read the error from, which is the Go shape too.

A C<go> with triggers is a service routine: it keeps the
main-thread dispatch and returns a routine handle, the preserved
shape, with C<status>, C<error>, C<timeout> and C<kill> working as
they always have. See L</ROUTINE HANDLE METHODS>.

A callback may block: a blocked routine stalls only itself, never the
engine or the other routines. One consequence of genuine parallelism
is worth knowing: output printed by routines running at the same time
interleaves, so routines that must present output in order should
pass it through a channel to one place that prints it.

Cancellation is cooperative, and it travels through a C<context>: a
routine watches its context and stops itself when the context is
done, and a routine that never looks is never forced. An opaque XS/C
call that never returns cannot be forcibly torn down safely. See
L</context>.

Inside a go routine, Perl C<exit> is scoped to that routine: it unwinds
the routine instead of terminating the whole process.  C<exit> in the
main interpreter keeps normal Perl semantics.

There is no shared state between routines. An earlier form of
this engine offered C<share> for that; the parallel engine follows
Go, which has no equivalent, because shared state is how routines
interfere with each other. Routines exchange values through named
channels instead; see L</channel>.

C<channel> works with a named channel: the name is the channel,
and the first use of a name creates it. C<channel(send> puts a
value on the channel and C<channel(receive> takes the next one
off it, each waiting as the channel's queue requires: with no
C<slot> set, a send waits until a receiver takes the value hand
to hand. C<channel(slot> sets the queue size, and it can be
changed at any time. C<channel(close> closes a channel: receivers
drain what is queued and then receive an undefined value, and a
send on a closed channel throws an exception. A routine waiting
on a channel stalls nothing but itself.

What a channel carries is decided by the value's kind. Plain
data crosses by value, a code reference crosses as a snapshot
taken at send time, a handle crosses as the same open stream,
and a database handle crosses as a proxy on the handle that
stayed in its owning interpreter. Each kind has its limits;
they are set out in full under L</channel>.

C<wait_all()> is the explicit barrier: call it whenever outstanding routines
must finish before the program continues or exits.  It waits until no finite
routine is still running.  Repeating routines (a repeating timer, the accept loop)
are services, not tasks, and are not waited for.  At normal process exit an
END block drains outstanding finite routines first (repeating routines are
cancelled), with a 30 second bound, so a routine that was scheduled but never
waited for still runs before the process ends.  C<POSIX::_exit> skips the
drain, as before.

=head1 NATIVE PROCESSES

C<spawn(\@argv, \%options)> starts an independent operating-system process
through the Dashboard XS bundle. It accepts literal argument strings and
supports C<cwd>, C<env>, C<stdin>, C<stdin_pipe>, C<stdout>, C<stderr>, and C<process_group>
options. The returned positive process id identifies the child independently
of the Perl interpreter. This API is separate from C<go>: a go routine runs a
Perl callback inside this process, on the engine, while C<spawn> starts a
process that can outlive its caller.

C<process_running($pid)> reports whether the process appears live.
C<process_exited($pid)> checks completion without reaping a POSIX child, which
allows a supervisor to poll safely before collecting its exit result.
C<wait_process($pid)> waits for and returns the shell-style exit status.
Waiting for a child that has already exited and been reaped - by another
waiter, or by the kernel under a SIGCHLD disposition that reaps children
automatically - returns 255 because no exit code survives to report. The Windows spawn
wrapper keeps one handle open per child until C<wait_process> collects it,
so a completed child still reports as running and its real exit code
survives; it also merges the C<env> overrides into the parent environment
for the duration of the spawn, because the native layer has no
environment-block builder and the child inherits its parent environment.
C<reap_child($pid)> reaps one spawned child that has already exited and
reports whether it did; C<reap_any_exited()> reaps every spawned child that
has already exited and returns how many it collected, which is how a
supervisor collects direct children on Windows, where waitpid(-1) has no
equivalent. C<is_spawn_child($pid)> reports whether the pid is a
GoRoutine-spawned child the registry still tracks, so a caller can tell a
child with a handle to collect from one it never spawned.
C<terminate_process($pid, $signal)> sends C<TERM>, C<KILL>, C<HUP>, or C<INT>
on POSIX. Windows supports C<TERM> and C<KILL>, mapped to native process
termination because POSIX signal handlers are unavailable there. Unsupported
signals, invalid identifiers and operating-system errors are reported as
exceptions; callers must not treat an inspection failure as a stopped process.

  my $pid = Developer::Dashboard::GoRoutine::spawn(
      [ $^X, '-e', 'sleep 1' ],
      { cwd => $workspace, process_group => 1 },
  );
  while (!Developer::Dashboard::GoRoutine::process_exited($pid)) {
      select undef, undef, undef, 0.02;
  }
  my $exit = Developer::Dashboard::GoRoutine::wait_process($pid);

=head1 FUNCTIONS

This section is the reference for every public function in the package.
A function marked as exported can be imported into the caller's package
by name, as the SYNOPSIS shows. A function that is not exported is
called by its fully qualified name. The module also installs a small
source filter, so the named-call form of C<go> is rewritten into a
plain call while the importing file compiles.

The names can also be taken at runtime, by requiring the module and
calling its import after the caller's file has compiled. A runtime
import exports the names without registering the source filter -
there is no source left for the filter to rewrite - so every
function works under its imported name, and a program that loads
the module this way, runs a spawn and wait cycle and finishes,
exits clean. A compile-time use is unchanged, the filter and the
prototypes exactly as before, including a use inside a file that
is itself required at runtime, and a use inside an eval string.

=head2 go

Exported. Starts a routine: a Perl callback on the C engine. A
plain call's routine runs genuinely in parallel with the rest of
the program; a call with triggers is a service routine, keeps its
main-thread dispatch, and returns a handle (see L</go triggers and
call forms> and L</ROUTINE HANDLE METHODS>).

Takes: a code reference, and an optional hash reference of trigger
options (see L</go triggers and call forms>). The plain form is
C<go sub { ... }>; the trigger form is C<go sub { ... }, \%opts>; the
named-call form C<go name(ARGS)> runs a named subroutine as the
callback, with its arguments evaluated in the caller first.

Returns: nothing, for a plain call: no handle, no process id and
no name to wait on. Waiting is done with channels, C<waitgroup>
and C<wait_all>, and cancellation with a C<context>. A call with
triggers returns a routine handle instead, an object of
C<Developer::Dashboard::GoRoutine::Routine>; see
L</ROUTINE HANDLE METHODS>.

Throws: C<go() expects a code reference> when the first argument is
not a code reference; C<go() options must be a hash reference> when
the options are not a hash reference; C<go() readable trigger needs a
filehandle or a file descriptor> (and the C<writable> form of the same
message) when an IO trigger names neither; C<go named-call target is
not a CODE reference> when the named-call form resolves to something
that is not a subroutine.

Inside a routine, Perl C<exit> is scoped to that routine: it unwinds
the routine instead of ending the process. C<exit> in the main
interpreter keeps its normal meaning.

What a routine captures crosses with it, on the same terms as
anything sent. Plain values cross as copies, in the transport
codec's closed set, and a capture is a copy, not the variable
itself: what the routine changes stays inside the routine, and
results come back through a channel. A captured handle crosses under
the handle contract, by the same path a sent handle travels: it
arrives in its true mode, its position synchronised at the crossing,
and a handle that cannot cross in its true mode is refused by name
when the captured handle is used to cross, with nothing crossing in
its place.

=head2 go triggers and call forms

Both call forms take the same trigger options. The options are keys
of the hash reference passed as the second argument:

C<after> is a one-shot timer in seconds: the callback runs once, that
long after the C<go> call.

C<every> is a repeating timer in seconds: the callback runs each time
the interval passes. The routine is a service, not a task: C<wait_all>
does not wait for it, and it keeps firing until it is killed through
its handle, it fails, or the process exits; a routine can also stop
itself, for example by watching a C<context>.

C<readable> and C<writable> fire when a filehandle or file descriptor
is ready to read or write. The value is a filehandle or a numeric file
descriptor; on Windows an IO trigger is for sockets. With C<repeat>
set to a true value the trigger stays registered after it fires, so
the routine repeats; without it the trigger fires once.

C<pid> fires when the named process exits.

Triggers can be combined in one options hash: the callback runs when
any of them fires. With no trigger at all, the callback runs at once,
in parallel. A call with any trigger is a service routine: it stays
on the main-thread dispatch and C<go> returns its routine handle.
Only a plain call, with no triggers, goes to the parallel engine. The two call forms are the anonymous form,
C<go sub { ... }>, with or without an options hash, and the named-call
form, C<go name(ARGS)>, which the source filter rewrites into a call
that registers the named subroutine with the arguments captured at
the call site.

=head2 share

Retired. Earlier versions of this engine offered C<share>, which
marked a variable as shared between routines. The parallel
engine has no C<share>, and neither does Go, whose shape this
family follows: shared state is how routines interfere with each
other, so nothing is shared user-side at all. Routines exchange
values through named channels instead; a set of routines is
waited on with a C<waitgroup>, and cancellation and deadlines
travel through a C<context>. See L</channel>, L</waitgroup> and
L</context>.

=head2 channel

Exported. Works with a named channel: a queue that routines use to
pass values to each other, in the shape of a Go channel. A channel
is identified by its name alone. No channel variable is captured in
a closure or passed from routine to routine, because the name is
the channel. The first use of a name, by any verb, creates the
channel, so there is no separate step that makes one, and no name
is ever wrong: an unused name is simply a new, empty channel. Take
care with spelling for that reason: a misspelt name creates a
second channel, and a receive on it waits for a send that uses the
same misspelling.

The verbs are:

  channel(send => 'name', $value)
  my $value = channel(receive => 'name')
  channel(slot => 'name', 10)
  channel(close => 'name')

C<channel(send =E<gt> 'name', $value)> sends one value on the named
channel. The value a receiver gets is the value that was sent.
While the channel's queue is full the send waits, and the waiting
routine stalls nothing but itself: the other routines keep
running.

C<channel(receive =E<gt> 'name')> returns the next value sent to
the named channel, waiting until one arrives. Values are received
in the order they were sent.

C<channel(slot =E<gt> 'name', $n)> sets how many values the
channel's queue holds. The size is dynamic: it can be set at any
time, even while sends and receives are under way, and raised or
lowered afterwards. The one rule is that it is never negative.
Lowering it below the number already queued keeps the queued
values; the new number governs new sends. If C<slot> is never
called for a name, the channel has zero slots: a hand-to-hand
channel where a send waits until a receiver takes the value, which
is Go's unbuffered channel.

C<channel(close =E<gt> 'name')> closes the named channel, in Go's
shape. Receivers drain the values still queued, in order, and then
receive an undefined value; a receive on a closed channel that has
been drained returns an undefined value at once and never waits.
Closing wakes every routine waiting on the channel.

A send or receive that waits on the main thread services the
dispatch while it waits: the wait loops, and each loop
dispatches any main-thread routine that is due, so a timer
routine on the main thread still fires - including the send
or the close this very wait is waiting for. Inside a C<go>
routine the same wait is a plain block, and the routine
stalls nothing but itself.

What a channel carries is decided by the value's kind. Every
value sent on a channel crosses by the transport described
here; the kinds are told apart in a fixed order, so a database
handle is never mistaken for a plain handle.

Plain data - scalars, references, nested structures, and
objects built from them - crosses by value. The transport
copies the value node by node, never changing the sender's
copy, and keeps the value's blessing; shared references and
cycles keep their identity, so two places that held the same
reference still hold one shared reference at the receiver.
Later changes on either side do not cross. A value of a type
the transport does not carry dies at the send.

A code reference crosses as a snapshot. It is rebuilt at the
receiver from its deparsed body, with the values its
closed-over variables held at send time bound in: it runs
with those values whatever the sender did with the variables
afterwards. The captured values cross by the same transport,
so a closure over a handle carries the handle by the handle
rule below. The sub's own lexicals are not carried. A
snapshot is exact for ordinary closures, and its limits are
these: a code reference with no Perl body (an XSUB) cannot
cross and dies at the send; a code reference that cannot be
deparsed dies at the send; and the snapshot machinery reads
the closure pad through core C<B>, whose layout is specific
to the Perl version in use, so a snapshot is a same-version
affair. A snapshot that cannot be rebuilt dies at the
receive.

A handle - a filehandle, a glob, a socket - crosses as the
same open stream, never a copy of it. The stream's descriptor
is duplicated into the engine's registry at the send, so the
stream stays alive even if the sender closes its own handle
while the value is still queued; the sender's handle itself
is never closed, moved or touched. Any data the sender has
buffered is flushed to the descriptor at the send, so the
receiver sees the stream at the position the sender's handle
reports; an unseekable stream, such as a socket or a pipe,
crosses as it stands. The receiver's handle shares the
stream's position and connection, and carries the sender's
class where there was one, so a socket crosses as the same
connection in its own class. A C<File::Temp> is the one
exception: its stream crosses but its ownership class does
not, because a second owner would unlink the sender's file
when it died, so receiving one never unlinks anything. A
crossed handle materialises exactly once: the registry token
is consumed by the receive, and a second materialisation of
the same sent value dies. A handle with no descriptor to
register cannot cross and dies at the send.

A handle that crosses arrives in its true mode: where the sender's
platform can read the mode from the descriptor, that mode crosses
with it; where it cannot, the receiver settles the mode against the
descriptor itself, and a handle no mode opens is refused by name at
the crossing. Its position is synchronised with the sender's at the
crossing.

A database handle never crosses itself. It stays in the
interpreter that opened it, under a registration that lives
for the rest of the process, and the receiver gets a proxy.
A method call on the proxy is marshalled back to the owner
and executed against the live handle, so the receiver works
on the sender's connection itself; the call's arguments and
results ride the same transport as any channel value, so a
C<prepare> through the proxy returns a statement-handle proxy
in its turn. A database handle received back by its own
interpreter is the live handle itself, not a proxy. Only
method calls cross: attribute access does not. The owner
services calls while it waits, and a call on a handle owned
by a worker routine is serviced when that routine next waits;
that wait is the limit of the arrangement. A call chain that
would wait on an interpreter already blocked in the same
chain dies as a deadlock instead of hanging.

Throws: a send on a closed channel dies at the call site, as does
a second close of the same channel, and a negative C<slot> is
refused. The transport adds its own deaths: a send of a value
the transport cannot carry - an XSUB code reference, a code
reference that cannot be deparsed, a handle with no descriptor,
or a value of an unsupported type - dies at the call site, and a
crossed handle or code snapshot that cannot be materialised or
rebuilt dies at the receive.

Every value that crosses between interpreters - a channel payload, a
choose delivery, a context value - is turned into bytes and back by
the module's own transport codec, a pure-Perl encoding that keeps no
state of its own, so a cloned worker encodes and decodes entirely
inside its own interpreter. The codec carries a closed set of
shapes: undefined values; plain scalars, with byte strings, UTF-8
strings and numbers kept distinct; array references, hash references
and scalar references; and any of those blessed, with the class
carried. Shared and cyclic references keep their identity across the
encoding. Anything outside the set is refused at the point it is
offered, and the refusal names what it was handed: a value of an
unsupported type is refused by its type, and a database handle is
refused as a database handle. Damaged bytes are refused at the
receiving end the same way - truncated, trailing or unrecognised
data dies rather than being guessed at.

Every allocation the transport makes - for a channel, for the
registry, for the data a send carries - and every free that follows
is made under the engine owner's recorded context: the engine
switches to its owner's interpreter for the single allocation or
free, and back, and the switched region holds that call and nothing
else. An allocation and its free therefore always meet in the same
pool, whichever worker's interpreter performs them, and a cloned
worker serialising through the transport never leaves memory in a
pool its free cannot reach.

=head2 choose

Exported, automatically, like C<go> and C<channel>: after
C<use Developer::Dashboard> it is simply there to use. C<choose>
waits on several channel operations at once and proceeds with the
first one that becomes ready. It is Go's select statement in this
family's shape, under a plain English name that clashes with
nothing.

Takes: a list of case descriptors, one per case, and returns the
index of the case that fired, counting from zero in the order the
cases were given.

A receive case names its channel and gives a reference the
received value is delivered through, as part of the choose itself:

  { receive => 'name', into => \$value }

A send case names its channel and the value to send, as a pair:

  { send => [ 'name', $value ] }

A default case makes the choose non-blocking:

  { default => 1 }

With a default case present, if no other case is ready the choose
returns at once instead of waiting, and the result is not a case
index, so the caller can tell that the default is what fired and
that nothing was sent or received.

While it waits, the waiting routine stalls nothing but itself.
On the main thread the wait services the dispatch while it
stands, as a channel wait does; see L</channel>. The wait wakes
on a change to any of the channels its cases name, not on one
channel in turn: a value delivered on any case wakes the
choose, so a value already delivered cannot be overtaken by a
later change, such as a cancellation closing another case's
channel. When several
cases are ready at the same moment there is no fixed
bias between them: over repeated calls each ready case fires its
fair share, as in Go. A receive case on a closed channel that has
been drained is always ready, and it delivers an undefined value
through its C<into> reference, matching the channel contract.

=head2 waitgroup

Exported. A named counter for waiting on one set of routines, in
the shape of Go's WaitGroup. Where C<wait_all> waits for
everything, a waitgroup waits for its own named set and nothing
else.

  waitgroup(add => 'name')
  waitgroup(done => 'name')
  waitgroup(wait => 'name')

C<waitgroup(add =E<gt> 'name')> adds one to the named counter.
Add one per routine in the set, before the routine starts.
C<waitgroup(done =E<gt> 'name')> marks one routine in the set
done, taking one off the counter; each routine in the set calls
it as it finishes. C<waitgroup(wait =E<gt> 'name')> waits until
the named counter reaches zero, and the waiting routine stalls
nothing but itself while it waits.

The first use of a name creates the counter, exactly as the first
use of a channel name creates the channel. A wait on a counter
already at zero returns at once. A counter driven below zero dies
loudly at the call site, as a negative WaitGroup counter does in
Go.

Waiting for one routine needs no counter: C<go> returns nothing
you can wait on, by design, and Go's answer is a channel. The
routine sends on a named channel when it finishes, and the waiter
receives on that channel:

  go sub { ...; channel(send => 'job-done', 'finished') };
  my $value = channel(receive => 'job-done');

=head2 wait_all

Exported. The wait-for-everything barrier: it waits until every
finite routine started before the call has finished, so call it
whenever outstanding routines must finish before the program
continues or exits. It waits for the slowest of them, and it
imposes no order: routines finish in whatever order their work
takes, and C<wait_all> collects them all.

Takes: nothing. Returns: nothing.

Repeating routines are services, not tasks, and are not waited
for, or the call would wait forever. A routine that is currently
running, which is the case when C<wait_all> is called from inside
a callback, is not waited for either, or it would wait for itself.
At normal process exit an END block drains outstanding finite
routines first, with a 30 second bound, so a routine that was
started but never waited for still runs before the process ends;
see DESCRIPTION. For waiting on one named set of routines rather
than everything, see C<waitgroup>.

=head2 context

Exported. A named context, in the shape of Go's context package.
A context carries three things down a chain of routines:
cancellation, deadlines, and request-scoped values. A routine
watches its context and stops itself when the context is done.
Cancellation is cooperative, exactly as in Go: a routine that
never looks at its context is never forced, and runs on to
completion.

A context is identified by its name alone, like a channel, and
contexts form a chain: each derived context names its parent,
and what a parent carries flows down to its children.

The root forms are:

  context(background => 'root')
  context(todo => 'root')

C<background> is a root context: never cancelled, no deadline, no
values. C<todo> is Go's placeholder for code that does not yet
know which context it should carry; it behaves exactly as
C<background>.

Cancellation:

  context(with_cancel => 'job', parent => 'root')
  context(cancel => 'job')

C<with_cancel> derives a context that can be cancelled.
C<cancel> cancels it: cancelling is idempotent, so a second
cancel changes nothing, and it is safe from several routines at
once. Cancelling a parent cancels every context derived from
it, down the whole chain; the cascade never runs up, so the
parent of a cancelled context is unaffected.

A cancellation can carry a reason:

  context(with_cancel_cause => 'job', parent => 'root')
  context(cancel => 'job', cause => $why)
  my $why = context(cause => 'job')

With C<with_cancel_cause>, the C<cause> given to C<cancel> is
kept, and C<context(cause =E<gt> 'job')> returns it. A plain
cancellation carries the plain cancellation reason as its cause.

Deadlines:

  context(with_timeout => 'job', parent => 'root', seconds => 5)
  context(with_deadline => 'job', parent => 'root', at => $time)
  my ($deadline, $has_deadline) = context(deadline => 'job')

C<with_timeout> derives a context that is done after the given
number of seconds; C<with_deadline> derives one that is done at
the given time. A derived context's deadline is the earlier of
its parent's deadline and its own. A deadline already in the
past cancels the context at once. C<context(deadline =E<gt>
'job')> reports the deadline and whether one is set.

One derivation opts out of cancellation:

  context(without_cancel => 'job', parent => 'root')

A C<without_cancel> context is never done when its parent is
cancelled. It keeps the parent's values and carries no deadline.

The done signal:

  my $err = context(err => 'job')

Every context has a done channel in the named channel registry:
the done channel of the context named N is the channel named
C<N:done>. Cancellation closes it. The C<:done> suffix is
reserved: an ordinary channel name ending in C<:done> is refused
at first use, so a done channel can never collide with, or be
forged by, an ordinary channel. A routine can therefore watch
for cancellation with the machinery it already has:
C<channel(receive =E<gt> 'job:done')> returns an undefined value
when the context is done, and a C<choose> receive case can name
C<'job:done'> the same way.

C<context(err =E<gt> 'job')> says why the context is done, in
plain words: C<'cancelled'> or C<'deadline'>, and an undefined
value while the context is not done. The error is only ever set
once the done channel has closed, exactly as Go specifies.

Code that runs when a context is done:

  my $stop = context(after => 'job', sub { ... })

C<after> is Go's AfterFunc: the code runs, in its own routine,
when the context is done. The call returns a stop function;
calling it before the context is done prevents the run. The
boundary is exact: a stop that has completed before the
watcher commits to firing always wins, and the code never
runs; a stop that is still racing the firing can lose, as in
Go, and the code runs.

Values:

  context(set => 'job', key => $value)
  my $value = context(get => 'job', 'key')

C<set> attaches a request-scoped value to a context. C<get>
reads it back, looking up the derivation chain: a child sees its
parent's values unless it sets the same key itself, and a set on
a child leaves the parent's value untouched. Values are
read-only by convention, as in Go: set is for the routine that
creates the scope, before the routines that read it start.

A context value crosses between interpreters encoded by the module's
transport codec, and must be plain data the codec carries:
undefined, a plain scalar, or a reference - to an array, a hash or a
scalar, or a blessed reference, whose class is carried - nested as
deeply as needed; a value outside that set is refused by name when
it is set.

A context and the values it holds live under the same discipline:
the context's entry, its name and the buffer that holds a value are
allocated and freed under the engine owner's recorded context, like
every other transport allocation, so a value set in one routine is
held in the owner's pool and read back whole in another.

=head2 pump

Not exported: call it as C<Developer::Dashboard::GoRoutine::pump>.
Runs one engine iteration on the main thread: waits for the next
trigger, then dispatches every main-thread routine that is due.
Timer work for the main-thread routines is applied here, including
their timeouts. Context deadlines are not pump timers: a context
past its deadline reads as done from the registry at once, and its
done channel is closed by the engine itself, whether or not pump
runs. Most code never calls C<pump> directly, because
C<wait_all> and the engine's own waiting cover the ordinary cases;
it is public for event-loop style code and for supervisors that
interleave routine work with other polling.

Takes: an optional timeout in seconds. With no argument, or an
undefined one, it waits until the next trigger fires. The wait is
also bounded by the nearest pending timer, so a routine timeout
fires promptly even when the next trigger is far away.

Returns: how many due routines and timers were processed. Zero
means the engine had nothing registered at all.

Throws: C<GoRoutine pump recursion too deep> when pumps nest more
than 100 deep, which means a callback is pumping without returning.

=head2 spawn

Exported. Starts an independent operating system process through the
Dashboard XS bundle. The child is a real process, separate from the
C<go> engine: it can outlive its caller and is identified by its
process id alone.

Takes: an array reference of literal argument strings, run without a
shell, and an options hash reference. The options are C<cwd> (the
child's working directory), C<env> (a hash reference of environment
overrides), C<stdin>, C<stdout> and C<stderr> (stream redirection),
C<stdin_pipe> (a true value gives the child a pipe for its stdin
instead of a C<stdin> path; the two are alternatives and giving
both is an error), and C<process_group> (a true value puts the
child in its own process group).

With C<stdin_pipe>, the parent keeps the pipe's write end, held
against the child's process id: L</write_stdin> writes to it and
L</close_stdin> closes it to deliver end of input. The write end
is never inherited by any child.

Returns: the child's positive process id.

Throws: on Windows the environment overrides are validated before
the child starts, because the native layer merges them into the
parent environment for the duration of the spawn: C<GoRoutine child
environment keys must be non-empty and contain no '=' or NUL>,
C<GoRoutine child environment values must be defined scalars>, and
C<GoRoutine child environment values must not contain NUL>. Invalid
identifiers and operating system errors from the native layer are
also reported as exceptions.

On Windows, one handle per child is kept open until C<wait_process>
or a reap collects the child, so a child that has exited still
reports as existing, and its real exit code survives, until it is
collected. That is the POSIX zombie shape; see L</NATIVE PROCESSES>.

=head2 process_running

Exported. Reports whether a process still exists.

Takes: a process id. Returns: true when the process exists, false
when it does not. On Windows a spawned child counts as existing until
C<wait_process> or a reap collects it, even after it has exited,
matching the POSIX zombie shape that callers rely on when they reap
children.

Throws: an inspection failure is reported as an exception. Callers
must not treat an exception as a stopped process.

=head2 process_exited

Exported. Reports whether a process has finished, without collecting
it.

Takes: a process id. Returns: true when the process has exited. On
POSIX the check does not reap the child, so a supervisor can poll
safely and still collect the real exit status afterwards with
C<wait_process>.

Throws: an inspection failure is reported as an exception, as with
C<process_running>.

=head2 wait_process

Exported. Waits for a child process to finish and collects its exit
status.

Takes: a process id. Returns: the shell-style exit status. On
Windows, collecting the child releases the handle kept for it;
waiting again afterwards, or waiting for a child that a reap already
collected, returns 255, the unknown sentinel, because no exit code
survives to report.

Throws: an invalid identifier is an exception: on Windows a process
id of 0, or one above the Windows range, reaches the native layer,
which reports C<invalid GoRoutine child process identifier>.
Operating system errors are also reported as exceptions.

=head2 write_stdin

Exported. Writes bytes to the stdin pipe of a child spawned with
the C<stdin_pipe> option (see L</spawn>). The return shape mirrors
C<syswrite>, so a caller drains a queue through it exactly as it
would through a nonblocking filehandle.

Takes: a process id and a byte string. Returns: the number of
bytes written, which may be less than the length given on a
partial write (the caller keeps the rest). Returns C<undef> when
nothing could be written: with C<$!{EAGAIN}> when the pipe is
full and the child is not reading (the call never blocks), with
C<$!{EPIPE}> when the child has exited or closed its stdin, and
with C<$!{EBADF}> when the pid has no open stdin pipe (never
spawned with C<stdin_pipe>, unknown, or already closed).

=head2 close_stdin

Exported. Closes the parent's write end of a child's stdin pipe,
so the child sees end of input once it has read what was already
written.

Takes: a process id. Returns: 1 when this call closed an open
pipe, and 0 when the pid had no open stdin pipe. Throws: nothing;
calling it twice is safe.

=head2 reap_child

Not exported: call it as
C<Developer::Dashboard::GoRoutine::reap_child>. Reaps one child that
this process spawned through C<spawn> and that has already exited,
collecting it without returning its exit status.

Takes: a process id. Returns: 1 when this call reaped the child, and
0 when the id is invalid, when the child is not tracked, or when it
has not exited yet. Throws: nothing; bad input returns 0.

The spawn registry tracks children on Windows, where it keeps each
child's process object alive; on POSIX the registry stays empty and
children are collected with C<waitpid> as usual, so this function
returns 0 there. It exists so C<waitpid>-based helpers can collect
GoRoutine children on Windows, where C<waitpid> cannot see them.

=head2 reap_any_exited

Not exported: call it as
C<Developer::Dashboard::GoRoutine::reap_any_exited>. Reaps every
spawned child that has already exited, in one call.

Takes: nothing. Returns: how many children it reaped. Throws:
nothing.

This is how a long-lived supervisor collects its direct children on
Windows, where C<waitpid(-1)> has no equivalent. On POSIX the
registry is empty, as described under L</reap_child>, and the call
returns 0.

=head2 is_spawn_child

Not exported: call it as
C<Developer::Dashboard::GoRoutine::is_spawn_child>. Reports whether
a process id belongs to a child this process spawned through
C<spawn> and still tracks, so a caller can tell a child with a handle
to collect from one it never spawned, and can skip polling for a pid
that was never tracked.

Takes: a process id. Returns: 1 when the registry holds an entry for
the id, and 0 otherwise, including for invalid ids. Throws: nothing.

On POSIX the registry stays empty, so the answer is always 0 there.

=head2 release_child

Not exported: call it as
C<Developer::Dashboard::GoRoutine::release_child>. Releases one
tracked child's kept handle without waiting for it, for a caller
that has already confirmed the child's exit through the native
check and is running in a path that must never wait: dropping the
registry entry drops the last reference to the kept process
object, and its destruction closes the handle, which is what lets
a terminated child's process object go away on Windows.

Takes: a process id. Returns: 1 when a registry entry was
released, and 0 when the id is invalid or not tracked. Throws:
nothing.

The exit status is not collected and cannot be recovered
afterwards; a caller that needs it waits with C<wait_process>
instead. On POSIX the registry stays empty, as described under
L</reap_child>, and the call returns 0.

=head2 terminate_process

Exported. Sends a signal to a process, to stop it.

Takes: a process id and a signal name. On POSIX the signal is one of
C<TERM>, C<KILL>, C<HUP> or C<INT>. Windows supports C<TERM> and
C<KILL> only, mapped to native process termination, because POSIX
signal handlers are unavailable there.

Returns: no useful value. Success is reported by returning normally;
every failure is an exception.

Throws: unsupported signals, invalid identifiers and operating
system errors are all reported as exceptions.

=head1 ROUTINE HANDLE METHODS

A C<go> call with triggers returns a handle object of
C<Developer::Dashboard::GoRoutine::Routine>. A plain C<go> call
returns nothing, and there is no handle for a plain routine: these
methods are the triggered form's alone. They inspect and control
that one service routine. Every method in this section throws
C<invalid go routine handle> when the handle does not name a live
routine record. Releasing the handle does not stop the routine: the
registry holds the callback, not the handle, so the routine keeps
running until it finishes or is cancelled.

=head2 status

Takes: nothing. Returns: the routine's state, one of C<pending>
(scheduled, not yet dispatched), C<running> (its callback is running
now), C<done> (the callback returned), C<failed> (the callback
died), C<exited> (the callback called C<exit>), C<killed> (cancelled
by C<kill>) or C<timed_out> (cancelled by its timeout).

=head2 is_running

Takes: nothing. Returns: 1 while the routine's state is C<running>,
and 0 at every other time.

=head2 age

Takes: nothing. Returns: the routine's age in seconds: the time from
when C<go> scheduled it to when it finished, or to now while it is
unfinished.

=head2 error

Takes: nothing. Returns: the error a failed routine died with, or an
undefined value when it did not fail. A routine that dies with a
false value, an empty string or 0, still records it: the error is
defined, even though it is false.

=head2 kill

Takes: nothing. Cancels the routine. A pending routine is cancelled
at once; a running routine cannot be interrupted safely, so the
cancellation is recorded as a request the callback can observe with
C<cancel_requested>, and the routine finishes as C<killed> when its
callback returns. Returns: 1 when the routine was pending or running,
and 0 when it had already finished.

=head2 cancel_requested

Takes: nothing. Returns: 1 when C<kill> or a timeout has asked this
routine to stop while it was running, and 0 otherwise. A callback
that yields, by pumping or by returning and being redispatched,
should check this and wind down: the engine cannot interrupt code
that never yields.

=head2 is_killed

Takes: nothing. Returns: 1 when the routine's status is C<killed> or
C<timed_out>, and 0 otherwise.

=head2 timeout

Takes: a non-negative number of seconds. Sets the routine's deadline:
when it passes, a pending routine finishes as C<timed_out> and a
running routine gets a cancellation request of the same kind.
Timeouts are checked whenever the engine pumps. Zero clears an
existing timeout. Returns: the handle, so calls can be chained.

Throws: C<timeout() requires a non-negative number of seconds> when
the value is missing, is not a number, or is out of range, in
addition to the shared handle error above.

=head1 EXAMPLES

Run ten routines at the same time. Each sleeps for a random time
up to two seconds; because they run in parallel, the whole program
takes about as long as the longest single sleep, not the sum of
all ten. Lines printed by parallel routines may arrive in any
order:

  use Developer::Dashboard;
  foreach my $i (1 .. 10) {
      go sub { sleep rand 2; print "done $i\n" };
  }
  wait_all();

Pass values from a producer routine to a consumer through a named
channel. The slot lets the producer run ahead; the close tells the
consumer the stream is finished, because a receive on a drained,
closed channel returns an undefined value:

  use Developer::Dashboard;
  channel(slot => 'lines', 2);
  go sub {
      channel(send => 'lines', $_) foreach qw(one two three);
      channel(close => 'lines');
  };
  while (defined(my $line = channel(receive => 'lines'))) {
      print "$line\n";
  }

Send work itself on a channel. A code reference crosses as a
snapshot with the values it closed over at send time, so what
the sender does with its variables afterwards changes nothing
for the receiver:

  use Developer::Dashboard;
  my $word = 'first';
  my $job  = sub { return "the word was $word" };
  go sub {
      my $work = channel(receive => 'jobs');
      print $work->(), "\n";    # the word was first
  };
  channel(send => 'jobs', $job);
  $word = 'second';
  wait_all();

Wait on whichever of two channels is ready first, with C<choose>.
The fired case delivers its value through its C<into> reference,
and C<choose> returns the index of the case that fired:

  use Developer::Dashboard;
  go sub { sleep 1; channel(send => 'slow', 'tock') };
  my ($fast, $slow);
  my $fired = choose(
      { receive => 'fast', into => \$fast },
      { receive => 'slow', into => \$slow },
  );
  print "case $fired fired\n";    # case 1, after about a second

Wait for one set of routines with a C<waitgroup>. Each routine in
the set marks itself done as it finishes, and the wait returns
when every one of them has:

  use Developer::Dashboard;
  waitgroup(add => 'jobs');
  waitgroup(add => 'jobs');
  go sub { sleep 1; waitgroup(done => 'jobs') };
  go sub { sleep 2; waitgroup(done => 'jobs') };
  waitgroup(wait => 'jobs');
  print "both finished\n";

Give a routine a context and cancel it. The routine checks its
context as it works and stops itself when the cancellation lands;
a routine that never looked would never be forced:

  use Developer::Dashboard;
  context(background => 'root');
  context(with_cancel => 'job', parent => 'root');
  go sub {
      while (1) {
          sleep 1;
          last if defined context(err => 'job');
      }
      print "stopped\n";
  };
  sleep 3;
  context(cancel => 'job');
  wait_all();

Start and collect a child process using literal arguments, without a shell:

  use Developer::Dashboard::GoRoutine qw(spawn wait_process);
  my $pid = spawn([ $^X, '-e', 'print "ready\\n"' ], {});
  my $exit = wait_process($pid);
  die "child failed with status $exit" if $exit != 0;

Run a routine when a timer fires. The C<after> trigger runs the
callback once; a C<every> routine is a service and keeps firing
until it is killed:

  use Developer::Dashboard::GoRoutine qw(go wait_all);
  go sub { print "alarm\n" }, { after => 2 };
  wait_all();    # returns once the alarm has fired

  my $ticker = go sub { print "tick\n" }, { every => 1 };
  Developer::Dashboard::GoRoutine::pump(1.5);   # lets the ticker fire
  $ticker->kill;    # a service runs until it is killed

Give a routine a timeout. The routine below would fire after a
minute, but its timeout ends it after a fifth of a second:

  use Developer::Dashboard::GoRoutine qw(go wait_all);
  my $late = go sub { print "too late\n" }, { after => 60 };
  $late->timeout(0.2);
  wait_all();
  print $late->status;    # timed_out

Cancel a repeating routine cooperatively. The callback checks its
own handle and winds down when a cancellation is requested:

  use Developer::Dashboard::GoRoutine qw(go);
  my $worker;
  $worker = go sub {
      return if $worker->cancel_requested;
      print "still working\n";
  }, { every => 0.1 };
  Developer::Dashboard::GoRoutine::pump(0.35);
  $worker->kill;
  print $worker->status;    # killed

Start a child process in a chosen working directory, with an
environment override, and collect its exit status:

  use Developer::Dashboard::GoRoutine qw(spawn wait_process);
  my $pid = spawn(
      [ $^X, '-e', 'print $ENV{GREETING}' ],
      { cwd => $workspace, env => { GREETING => 'hello' } },
  );
  my $exit = wait_process($pid);
  die "child failed with status $exit" if $exit != 0;

Collect spawned children with a supervisor loop. On Windows, where
C<waitpid(-1)> has no equivalent, C<reap_any_exited> is how a
supervisor collects its direct children:

  use Developer::Dashboard::GoRoutine qw(spawn);
  my @pids = map { spawn([ $^X, '-e', 'sleep 1' ], {}) } 1 .. 3;
  my $left = @pids;
  while ($left) {
      $left -= Developer::Dashboard::GoRoutine::reap_any_exited();
      select undef, undef, undef, 0.05 if $left;
  }

=cut
