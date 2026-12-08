package Proc::Spawner::Loop;
# EXPERIMENTAL (W5, post-0.10).  The one event loop of the process: queued calls, timers, reads, writes and ended
# children, with one interface on POSIX and on Windows.  The front end here keeps the queue and the rules; a backend
# waits for the events (Proc::Spawner::Loop::POSIX: select and SIGCHLD; Proc::Spawner::Loop::Win32: an I/O completion
# port).  See the POD at the end.
#
# The rules (decisions R1, D1-D3 of the page "Child Exit Wake-up"): every callback runs from the queue, one at a time,
# never inside a signal or inside another callback (R1); a callback never waits: wait_until called from one dies (D2);
# a backend may take process-wide state only while wait_until runs (D3: SIGCHLD on POSIX).
use strict; use warnings;
use Scalar::Util qw(weaken);
our $VERSION = '0.16';

our $TRACE;          # undef, or a code ref given one line per operation (Proc::Spawner's $TRACE is this one)
our $CAUSE;          # the caller's: a queued call keeps the value current when it was queued, and runs with it
our $REACTING = 0;   # true while a queued call runs
our $DEPTH = 0;      # nesting of wait_until and poll
our $BACKEND = $^O eq 'MSWin32' ? 'Proc::Spawner::Loop::Win32' : 'Proc::Spawner::Loop::POSIX';
sub tr_ { $TRACE->(join '', @_) if $TRACE }

my $LOOP;
sub new {   # the loop (there is one per process: every call gives the same object)
  return $LOOP if $LOOP;
  (my $f = "$BACKEND.pm") =~ s{::}{/}g; require $f;
  $LOOP = bless { q => [], watch => {}, timers => [], id => 0, backend => $BACKEND->new }, shift }

# ------------------------------------------------------------------ what a caller asks for
sub defer { my $l = shift; push @{$l->{q}}, [$CAUSE, @_]; return }
sub read  { my ($l, $fd, $max, $cb) = @_; $l->watch('read', $cb, $fd, $max) }   # (FD: a number or a handle)
sub write { my ($l, $fd, $bytes, $cb, %o) = @_; $l->watch('write', $cb, $fd, $bytes, $o{chunk}) }
sub child { my ($l, $pid, $cb) = @_; $l->watch('child', $cb, $pid) }
sub after {
  my ($l, $s, $cb) = @_; my $w = $l->watch('timer', $cb);
  my $at = now() + $s; my $t = $l->{timers};
  @$t = sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @$t, [$at, $w->id]; $w }
sub pipe { my ($l, %o) = @_; $l->{backend}->pipe(%o) }   # (READ, WRITE); overlapped => 'r', 'w', 'rw' (Windows)
sub fd_of { ref $_[0] ? fileno $_[0] : $_[0] }
sub now { require Time::HiRes; Time::HiRes::time() }

sub watch {   # a new watch: its callback here, the event asked of the backend (not for timers)
  my ($l, $kind, $cb, @a) = @_; my $id = ++$l->{id};
  $l->{watch}{$id} = [$kind, $cb];
  $l->{backend}->$kind($id, @a) unless $kind eq 'timer';
  bless [$l, $id, $kind], 'Proc::Spawner::Loop::Watch' }
sub cancel {
  my ($l, $id) = @_; my $w = delete $l->{watch}{$id} or return 0;
  $w->[0] eq 'timer' ? (@{$l->{timers}} = grep $_->[1] != $id, @{$l->{timers}}) : $l->{backend}->cancel($id); 1 }
sub pending { my $l = shift; @{$l->{q}} + keys %{$l->{watch}} }
sub queued { scalar @{$_[0]{q}} }   # the calls queued, not yet run

# ------------------------------------------------------------------ running
sub wait_until {   # true when CODE->() came true; with TIMEOUT (seconds; post-0.12, K5): false if the time ran out first
  my ($l, $done, $timeout) = @_;
  die "Proc::Spawner: wait inside a reaction\n" if $REACTING;   # D2
  $l->{backend}->begin unless $DEPTH;
  my $end = defined $timeout ? now() + $timeout : undef; my $met;
  my $ok = eval { local $DEPTH = $DEPTH + 1;
    until ($met = !!$done->()) { my $left; if (defined $end) { $left = $end - now(); last if $left <= 0 } $l->turn($left) } 1 };
  $l->{backend}->end unless $DEPTH;
  die $@ unless $ok; $met }
sub poll {   # what is ready now, without waiting; nothing inside wait_until or a callback (K3, post-0.04)
  my $l = shift; return if $REACTING || $DEPTH;
  local $DEPTH = $DEPTH + 1;   # (a callback's own wait_until still dies: D2)
  1 while $l->pending && $l->turn(0) }
sub turn {   # one queued call, or one round of waiting (at most TIMEOUT seconds; undef: as long as it takes): false if
  my ($l, $timeout) = @_;      # nothing happened
  if (my $c = shift @{$l->{q}}) { my ($cause, $k, @a) = @$c; local ($CAUSE, $REACTING) = ($cause, 1); $k->(@a); return 1 }
  my $t = $l->{timers};
  if (@$t) {
    my $now = now();
    while (@$t && $t->[0][0] <= $now) { my $id = (shift @$t)->[1]; my $w = delete $l->{watch}{$id}; $l->defer($w->[1]) }
    return 1 if @{$l->{q}};
    $timeout = $t->[0][0] - $now if @$t && (!defined $timeout || $t->[0][0] - $now < $timeout) }
  die "Proc::Spawner: nothing left to wait for\n" unless %{$l->{watch}};
  my $n = 0;
  for my $e ($l->{backend}->wait($timeout)) {   # [ID, ARGS...] per event, the oldest first
    my ($id, @a) = @$e; my $w = delete $l->{watch}{$id} or next;
    $l->defer($w->[1], @a); $n++ }
  $n }

package Proc::Spawner::Loop::Watch;   # [LOOP, ID, KIND]
sub id { $_[0][1] }
sub kind { $_[0][2] }
sub cancel { my $w = shift; $w->[0]->cancel($w->[1]) }
sub active { my $w = shift; exists $w->[0]{watch}{$w->[1]} }

1;

__END__

=head1 NAME

Proc::Spawner::Loop - the one event loop of Proc::Spawner, the same on POSIX and on Windows (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::Spawner::Loop;
  my $loop = Proc::Spawner::Loop->new;          # the process's one loop
  my ($out, $done) = ('', 0);
  $loop->read($fh, 65536, sub { my ($bytes, $errno) = @_; $out .= $bytes if defined $bytes; ... });
  $loop->write($fh2, "text\n", sub { my $errno = shift; ... });
  $loop->child($pid, sub { my $status = shift; $done = 1 });   # $status: as $? after waitpid
  my $timer = $loop->after(2.5, sub { ... });  $timer->cancel;
  $loop->defer(sub { ... }, @args);
  $loop->wait_until(sub { $done });

=head1 DESCRIPTION

An event loop waits for several things at once and calls the caller's code,
a I<callback>, when one of them happens: a file descriptor can be read or
written, a child process has ended, a time has passed.

There is one loop per process: C<new> always returns the same object.  The
loop works only while C<wait_until> or C<poll> runs.  Its rules:

=over 4

=item *

Every callback is first put on a queue, and the queue is run one callback at
a time.  So a callback never runs inside another callback, and the loop
never runs one inside a signal handler of its own.  (A program that calls
C<poll> from a Perl signal handler, as L<Proc::ShellSpawn> does between its
runs, has the callbacks run there.)

=item *

A callback must not wait: C<wait_until> called from a callback dies.

=item *

The loop changes state that belongs to the whole process (the action of
SIGCHLD on POSIX, the console control handler on Windows) only while
C<wait_until> runs, and puts it back when C<wait_until> returns.  A handler
for SIGCHLD that the program has is not called in between: if a child of the
program's own ends in that time, its status stays to be taken, but the
program's handler is not told.  C<poll> changes no such state: it asks, for
each child that is watched, whether it has ended.

=back

L<Proc::Spawner> has shortcuts for the most used methods: its functions
C<wait_until>, C<poll>, C<defer>, C<on_read> (for C<read>), C<on_write>
(for C<write>) and C<loop> (for C<new>).  The module is EXPERIMENTAL: its
interface may still change.

=head1 METHODS

C<read>, C<write>, C<child> and C<after> each return a I<watch>, described
under L</Watches>.

=over 4

=item C<new>

  my $loop = Proc::Spawner::Loop->new;

The loop.  The first call makes it, and loads the back end for the system.

=item C<read(FD_OR_HANDLE, MAX, CODE)>

One read of at most MAX bytes, when there is something to read.  Then the
callback is called: C<< CODE->($bytes) >> with what was read;
C<< CODE->(undef) >> at the end of the file; C<< CODE->(undef, $errno) >> on an
error.  To read more, call C<read> again.  The descriptor may be a blocking
one: the one read is made when the system has reported that there is
something to read.

=item C<write(FD_OR_HANDLE, BYTES, CODE, chunk =E<gt> N)>

Writes all of BYTES, as fast as the reader takes them, then calls
C<< CODE->() >>.  When a write fails (the reader is gone: C<EPIPE>), the rest
is dropped and C<< CODE->($errno) >> is called.  For that the process must
ignore or catch SIGPIPE: with its default action that signal ends the
process, as at any write into a pipe which nobody reads.

On POSIX a handle is made non-blocking, and stays so; a descriptor given as
a number is left as it is.  The option C<chunk>, which may be left out,
limits one write to N bytes; without it a write is given all the bytes that
are left.  A write to a descriptor that blocks can then stop the whole
loop until the reader has taken the bytes.  With
C<< chunk => POSIX::PIPE_BUF() >> a write to a blocking pipe which C<select>
reports as writable does not block.

=item C<child(PID, CODE)>

C<< CODE->($status) >> when the child process PID has ended.  C<$status> is its
wait status, as C<$?> after C<waitpid>; it is C<undef> if other code took the
status first, and also if PID is no child of this process.  A child that has
ended before this call is not lost: its status is still there to take.  The
loop waits for exactly the children it was given, never for "any child".

=item C<after(SECONDS, CODE)>

C<< CODE->() >> once SECONDS have passed (a fraction is allowed).

=item C<defer(CODE, ARGS)>

Puts the call C<< CODE->(ARGS) >> on the queue.  It runs when the loop next
runs, after the calls queued before it; called from a callback, that is
still within the same C<wait_until> or C<poll>.

=item C<wait_until(CODE)>, C<wait_until(CODE, TIMEOUT)>

Runs the queue and waits for events, until C<< CODE->() >> returns true; then
it returns true.  C<< CODE->() >> is called before each queued call and before
each wait.  With TIMEOUT (seconds) it gives up after that time, and returns
false.

It dies with C<Proc::Spawner: nothing left to wait for> when C<< CODE->() >> is
false, the queue is empty and nothing is being watched (no read, write,
child or timer), with or without a TIMEOUT: without one it would wait for
ever.  It dies with C<Proc::Spawner: wait inside a reaction> when it is
called from a callback (a running callback is what the message calls a
reaction).  An exception that a callback throws passes through C<wait_until>
to its caller.

=item C<poll()>

Runs what is ready now (the queue, and the events that have already
happened), without waiting.  It does nothing when called inside
C<wait_until> or from a callback.

=item C<pending()>

How many calls are on the queue plus how many watches are active: C<0> when
the loop has nothing to do and nothing to wait for.

=item C<queued()>

How many calls are on the queue.

=item C<pipe(overlapped =E<gt> 'r' | 'w' | 'rw')>

Makes a pipe and returns C<($read_handle, $write_handle)>, two Perl file
handles; on failure nothing, with C<$!> set.  On Windows the ends that
C<overlapped> names are
opened for overlapped I/O (the pipe is then a named pipe of its own), and the
loop reads and writes such an end without a helper thread.  Give such an end
to no child: a child would do synchronous I/O on it.  On other systems this
is C<pipe(2)>, and the option is ignored.

=item C<cancel(ID)>

Stops the watch with that number (see below); true if there was one.

=back

=head2 Watches

A watch stands for one thing that the loop is waiting for.  Its methods:

=over 4

=item C<< $watch->cancel >>

Stops it: its callback will not be called.  True if it was still active.

=item C<< $watch->active >>

True while the loop is still waiting for it.

=item C<< $watch->id >>, C<< $watch->kind >>

Its number in the loop, and what it is: C<read>, C<write>, C<child> or
C<timer>.

=back

=head1 VARIABLES

=over 4

=item C<$Proc::Spawner::Loop::TRACE>

C<undef>, or a code reference that is called with one line of text, without
a newline, for each child the loop has waited for (C<reaped 593: wait status
0>).  C<$Proc::Spawner::TRACE> is the same variable.

=item C<$Proc::Spawner::Loop::BACKEND>

The name of the module that waits for the events on this system:
C<Proc::Spawner::Loop::POSIX> or C<Proc::Spawner::Loop::Win32>.  Another
back end can be set before the first call of C<new>.

=item C<$Proc::Spawner::Loop::REACTING>, C<$Proc::Spawner::Loop::DEPTH>

True while a callback runs, and how deeply C<wait_until> and C<poll> are
nested.  To be read only.

=item C<$Proc::Spawner::Loop::CAUSE>

A value of the caller's.  Each queued call remembers the value that this
variable had when the call was queued, and runs with that value in it
again.  L<Proc::Spawner::Graph> uses it to record which process's end led
to the start of another.

=back

=head1 BACK ENDS

B<POSIX> (L<Proc::Spawner::Loop::POSIX>).  It waits with C<select> on the
descriptors.  While C<wait_until> runs it catches SIGCHLD with a handler
written in C, a part of the module, which only writes a byte into a pipe
that the C<select> watches; so no Perl code runs inside the signal, and no
signal is missed.
After that it calls C<waitpid(PID, WNOHANG)> for each child it watches.

B<Windows> (L<Proc::Spawner::Loop::Win32>).  It waits on one I/O completion
port.  (All of this was tried under Wine only, not on Windows itself.)

=over 4

=item *

A handle that was opened for overlapped I/O is read and written that way.
A synchronous handle (an anonymous pipe, a pipe end shared with children, a
console) is read and written by a helper thread, which posts its result to
the port.

=item *

A child's end is posted to the port by C<RegisterWaitForSingleObject> on
the child's process handle; the status then comes from C<waitpid>.

=item *

While C<wait_until> runs, a console control handler of the loop's posts
Ctrl-C, Ctrl-Break, the closing of the console and the shutdown to the port.
Windows calls this handler before Perl's own.  The wait then gives Perl's
handler a moment (200 ms at most) to note the signal, and Perl runs the
program's C<%SIG> handler as soon as the wait returns.  Setting
C<$Proc::Spawner::Loop::Win32::CTRL> to C<0> leaves this handler out.

=item *

While an C<alarm> is set, the wait goes in slices of 50 ms, each followed by
Perl's check of its messages (on Windows Perl's alarm is a timer message).

=back

=head1 POSIX CONFORMANCE

Not reviewed: the loop (on POSIX, C<select> and SIGCHLD) has not been read
against POSIX.1-2024, and its code cites no section of the standard; nothing
is claimed either way.  The same holds for L<Proc::Spawner> and its graph:
see L<Proc::Spawner/"POSIX CONFORMANCE">.

=head1 SEE ALSO

L<Proc::Spawner>; F<doc/pspawn-loop.md>: how the loop works on each system,
and what was checked; F<doc/perl-signals-findings.md>: why SIGCHLD is caught
in C.

=cut
