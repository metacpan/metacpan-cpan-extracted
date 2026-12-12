# t/1098-goroutine-stdin-pipe.t
#
# Issue 272 part 1, the native level: the spawn pipe option,
# pinned against the surface as named by the developer before
# implementation:
#
# - spawn(\@argv, \%options) gains stdin_pipe => 1, an
#   alternative to the stdin path option; giving both is a
#   caller error and spawn dies. The return is unchanged: the
#   pid alone. The child's stdin is a pipe created at spawn;
#   the parent keeps the write end, held natively against the
#   pid; the write end is never inherited by any child.
# - write_stdin($pid, $bytes) mirrors syswrite: success is the
#   number of bytes written (a partial write returns less and
#   the caller keeps the rest); would block is undef with
#   $!{EAGAIN}; a dead reader is undef with $!{EPIPE}; no pipe
#   for the pid is undef with $!{EBADF}. It never blocks.
# - close_stdin($pid) returns 1 when it closed an open pipe
#   and 0 when there was none; it never dies, twice is safe,
#   and after it the child sees end of input once it has read
#   what was already written.
#
# Staging note: at the head this file was written the option
# does not exist, so a child spawned with stdin_pipe alone
# would inherit this process's stdin. The test reopens its
# own STDIN from the null device before spawning anything, so
# an inheriting child reads end of input at once and exits
# instead of hanging, and the cells fail as assertions rather
# than as a stuck run.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();
use Errno qw(EAGAIN EPIPE EBADF);

use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process);

$SIG{PIPE} = 'IGNORE';
open STDIN, '<', File::Spec->devnull() or die "cannot reopen stdin: $!";

my $dir = tempdir( CLEANUP => 1 );

sub _write_file {
    my ( $name, $content ) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
    return $path;
}

# An echo helper: copies stdin lines to stdout with a prefix.
my $echo = _write_file( 'echo.pl',
        "use strict;\nuse warnings;\n\$| = 1;\n"
      . "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n"
      . "print \"eof seen\\n\";\n" );
# A helper that never reads stdin.
my $sleeper = _write_file( 'sleeper.pl',
    "use strict;\nuse warnings;\n\$| = 1;\nprint \"sleeping\\n\";\nsleep 60;\n" );

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text // '';
}

sub _wait_until {
    my ( $seconds, $code ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if $code->();
        Time::HiRes::sleep(0.05);
    }
    return $code->() ? 1 : 0;
}

my $HAS_WRITE = Developer::Dashboard::GoRoutine->can('write_stdin') ? 1 : 0;
my $HAS_CLOSE = Developer::Dashboard::GoRoutine->can('close_stdin') ? 1 : 0;
ok( $HAS_WRITE, 'write_stdin is exported by GoRoutine' );
ok( $HAS_CLOSE, 'close_stdin is exported by GoRoutine' );

sub _write_stdin {
    my ( $pid, $bytes ) = @_;
    return undef if !$HAS_WRITE;
    return Developer::Dashboard::GoRoutine::write_stdin( $pid, $bytes );
}

sub _close_stdin {
    my ($pid) = @_;
    return undef if !$HAS_CLOSE;
    return Developer::Dashboard::GoRoutine::close_stdin($pid);
}

# ----------------------------------------------------------------
# Delivery: writes reach the child, a second write still
# arrives, and close delivers end of input after draining.
# ----------------------------------------------------------------
{
    my $out = File::Spec->catfile( $dir, 'echo.out' );
    my $pid = spawn( [ $^X, $echo ], { stdin_pipe => 1, stdout => $out } );
    ok( $pid, 'spawn with stdin_pipe returns a pid' );
    my $n1 = _write_stdin( $pid, "first line\n" );
    ok( defined $n1 && $n1 == length("first line\n"),
        'write_stdin reports the full first write' );
    my $n2 = _write_stdin( $pid, "second line\n" );
    ok( defined $n2 && $n2 == length("second line\n"),
        'a second write_stdin also completes - no end of input between writes' );
    ok( _wait_until( 8, sub { _slurp($out) =~ /echo: second line/ } ),
        'the child echoes both lines' );
    my $closed = _close_stdin($pid);
    ok( defined $closed && $closed == 1, 'close_stdin returns 1 for an open pipe' );
    ok( _wait_until( 8, sub { _slurp($out) =~ /echo: first line.*echo: second line.*eof seen/s } ),
        'after close_stdin the child sees end of input, having drained what was written' );
    ok( _wait_until( 8, sub { process_exited($pid) } ),
        'the child exits after end of input' );
    my $reaped = eval { wait_process($pid); 1 };
    ok( $reaped, 'wait_process collects the child after close' );
    my $closed_again = _close_stdin($pid);
    ok( defined $closed_again && $closed_again == 0,
        'close_stdin again returns 0 - twice is safe' );
}

# ----------------------------------------------------------------
# Would block: a child that never reads fills the pipe;
# write_stdin returns undef with EAGAIN and never blocks.
# Partial writes return less than given.
# ----------------------------------------------------------------
{
    my $out = File::Spec->catfile( $dir, 'sleeper.out' );
    my $pid = spawn( [ $^X, $sleeper ], { stdin_pipe => 1, stdout => $out } );
    ok( $pid, 'spawn of the non-reading child returns a pid' );
    my $chunk = 'x' x 8192;
    my ( $blocked, $errno, $partial_seen, $total ) = ( 0, undef, 0, 0 );
    for my $try ( 1 .. 200 ) {
        $! = 0;
        my $n = _write_stdin( $pid, $chunk );
        if ( !defined $n ) { $blocked = 1; $errno = $! + 0; last }
        $partial_seen = 1 if $n < length($chunk);
        $total += $n;
    }
    ok( $blocked && $total > 0,
        'writing to a full pipe returns undef instead of blocking, after earlier writes were accepted' );
    ok( defined $errno && $errno == Errno::EAGAIN(),
        'the would-block failure carries EAGAIN' )
      or diag "errno seen: " . ( defined $errno ? $errno : 'undef' ) . ", bytes accepted first: $total, partial seen: $partial_seen";
    _close_stdin($pid);
    kill 'TERM', $pid;
    eval { wait_process($pid) };
}

# ----------------------------------------------------------------
# Dead reader: after the child has exited, a write is undef
# with EPIPE.
# ----------------------------------------------------------------
{
    my $out = File::Spec->catfile( $dir, 'gone.out' );
    my $pid = spawn( [ $^X, '-e', 'exit 0' ], { stdin_pipe => 1, stdout => $out } );
    ok( $pid, 'spawn of the short-lived child returns a pid' );
    ok( _wait_until( 8, sub { process_exited($pid) } ), 'the child exits' );
    $! = 0;
    my $n = _write_stdin( $pid, "too late\n" );
    my $errno = $! + 0;
    ok( !defined $n && $errno == EPIPE,
        'a write to a dead reader returns undef with EPIPE' )
      or diag "wrote: " . ( defined $n ? $n : 'undef' ) . ", errno seen: $errno";
    _close_stdin($pid);
    eval { wait_process($pid) };
}

# ----------------------------------------------------------------
# No pipe for the pid: a child spawned without stdin_pipe, and
# an unknown pid, both give undef with EBADF; close gives 0.
# ----------------------------------------------------------------
{
    my $out = File::Spec->catfile( $dir, 'plain.out' );
    my $pid = spawn( [ $^X, $sleeper ], { stdout => $out } );
    ok( $pid, 'spawn without stdin_pipe returns a pid' );
    $! = 0;
    my $n = _write_stdin( $pid, "nothing\n" );
    my $errno = $! + 0;
    ok( !defined $n && $errno == EBADF,
        'a write for a pid with no pipe is undef with EBADF' )
      or diag "wrote: " . ( defined $n ? $n : 'undef' ) . ", errno: $errno";
    my $closed = _close_stdin($pid);
    ok( defined $closed && $closed == 0, 'close_stdin for a pid with no pipe returns 0' );
    $! = 0;
    my $n2 = _write_stdin( 999999, "nothing\n" );
    my $errno2 = $! + 0;
    ok( !defined $n2 && $errno2 == EBADF,
        'a write for an unknown pid is undef with EBADF' );
    kill 'TERM', $pid;
    eval { wait_process($pid) };
}

# ----------------------------------------------------------------
# Write after close: closing removes the pipe, so a later write
# takes the documented no-pipe shape (undef with EBADF), and the
# child still ends cleanly on the end of input the close
# delivered. A guard for the close/write interplay.
# ----------------------------------------------------------------
{
    my $out = File::Spec->catfile( $dir, 'afterclose.out' );
    my $pid = spawn( [ $^X, $echo ], { stdin_pipe => 1, stdout => $out } );
    ok( $pid, 'write-after-close cell: the echo child spawns with a pipe' );
    my $closed = _close_stdin($pid);
    ok( defined $closed && $closed == 1, 'the close delivers end of input and returns 1' );
    $! = 0;
    my $n = _write_stdin( $pid, "too late\n" );
    my $errno = $! + 0;
    ok( !defined $n && $errno == EBADF,
        'a write after close is undef with EBADF, the no-pipe shape' )
      or diag "wrote: " . ( defined $n ? $n : 'undef' ) . ", errno: $errno";
    ok( _wait_until( 8, sub { process_exited($pid) } ),
        'the child exits on the end of input the close delivered' );
    eval { wait_process($pid) };
}

# ----------------------------------------------------------------
# Closed-stdin spawn: a parent whose own stdin is closed has
# descriptor 0 free, so the pipe's read end can land on it. The
# spawn's file actions must still deliver that read end to the
# child as its stdin; if the actions close descriptor 0 after
# duplicating it onto itself, the child is left with no stdin
# and the first write meets a pipe with no reader. The case
# runs in a child interpreter (a driver that closes its own
# stdin first), so this file's own stdin is never disturbed.
# The driver loads GoRoutine at compile time on purpose: the
# runtime-import shape is issue 276's subject, not this pin's.
# ----------------------------------------------------------------
my $stdinless = _write_file( 'stdinless.pl',
        "use strict;\nuse warnings;\n"
      . "use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process write_stdin close_stdin);\n"
      . "close STDIN;\n"
      . "my (\$echo, \$out) = \@ARGV;\n"
      . "my \$pid = spawn( [ \$^X, \$echo ], { stdin_pipe => 1, stdout => \$out } );\n"
      . "print 'spawned ', (defined \$pid ? \$pid : 'undef'), \"\\n\";\n"
      . "my \$n = write_stdin( \$pid, \"line from a stdin-less parent\\n\" );\n"
      . "print 'wrote ', (defined \$n ? \$n : 'undef'), \"\\n\";\n"
      . "print 'closed ', close_stdin(\$pid), \"\\n\";\n"
      . "my \$deadline = time() + 8;\n"
      . "while (!process_exited(\$pid) && time() < \$deadline) { select undef, undef, undef, 0.05; }\n"
      . "print 'exited ', (process_exited(\$pid) ? 1 : 0), \"\\n\";\n"
      . "print 'status ', wait_process(\$pid), \"\\n\";\n" );
{
    my $echo_out   = File::Spec->catfile( $dir, 'stdinless-echo.out' );
    my $driver_out = File::Spec->catfile( $dir, 'stdinless-driver.out' );
    my $dpid = spawn(
        [ $^X, '-Ilib', '-Iblib/lib', '-Iblib/arch', $stdinless, $echo, $echo_out ],
        { stdout => $driver_out } );
    ok( $dpid, 'closed-stdin cell: the stdin-less driver spawns' );
    ok( _wait_until( 8, sub { process_exited($dpid) } ), 'the driver finishes' );
    eval { wait_process($dpid) };
    my $report = _slurp($driver_out);
    like( $report, qr/^spawned \d+$/m, 'the driver spawned its echo child' );
    like( $report, qr/^wrote 30$/m,
        'the write from a stdin-less parent is accepted whole' )
      or diag "driver report: $report";
    like( _slurp($echo_out), qr/echo: line from a stdin-less parent.*eof seen/s,
        'the child of a stdin-less parent receives the line, then end of input' )
      or diag "echo output: " . _slurp($echo_out) . "; driver report: $report";
}

# ----------------------------------------------------------------
# Both options given is a caller error: spawn dies.
# ----------------------------------------------------------------
{
    my $out = File::Spec->catfile( $dir, 'both.out' );
    my $pid = eval {
        spawn( [ $^X, $echo ],
            { stdin => File::Spec->devnull(), stdin_pipe => 1, stdout => $out } );
    };
    my $err = $@;
    ok( !$pid && $err, 'spawn with both stdin and stdin_pipe dies' ) or diag "error: $err";
    if ($pid) { _close_stdin($pid); kill 'TERM', $pid; eval { wait_process($pid) } }
}

done_testing();

__END__

=head1 NAME

t/1098-goroutine-stdin-pipe.t - issue 272 part 1: the native spawn stdin pipe

=head1 PURPOSE

Pins the native surface the Windows input change is built
on: spawn's stdin_pipe option, write_stdin's syswrite-shaped
returns, and close_stdin's end-of-input delivery.

=head1 WHY IT EXISTS

Issue 272 part 1. The WebSocket producer's input channel on
the Windows path is a native pipe held against the spawned
pid; these pins hold the option's observable contract on any
platform, exactly as named before implementation.

=head1 WHEN TO USE

Run when the GoRoutine spawn, the native process layer, or
the stdin pipe surface changes.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1098-goroutine-stdin-pipe.t

=head1 WHAT USES IT

Nothing in production code; it is a test.

=head1 EXAMPLES

The delivery cell spawns the fixture echo helper with
stdin_pipe, writes two lines through write_stdin, and closes
with close_stdin to deliver end of input. The closed-stdin
cell runs a driver that closes its own stdin before spawning,
so the pipe's read end can land on descriptor 0.

=head1 EXPECTED STATE

At the head this file was written (master 52ffdbb6) the
surface does not exist: write_stdin and close_stdin are not
exported, spawn ignores the unknown option, and the cells
fail. After the fix every cell passes on this leg; the
Windows native branch underneath the same surface is proven
only by the Windows machine check.

=cut
