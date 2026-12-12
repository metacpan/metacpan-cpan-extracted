##############################################################################
#
#  Data::Tools::Process::Forks simple fork process control
#  Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
#  http://cade.noxrun.com/
#
#  GPL
#
##############################################################################
package Data::Tools::Process::Forks;
use strict;
use Exporter;
use POSIX qw( WNOHANG );
our $VERSION = '1.64';

our @ISA    = qw( Exporter );
our @EXPORT = qw(

                forks_set_max
                forks_set_start_wait_to

                forks_reset_state
                forks_setup_signals

                forks_start_one
                forks_wait_few
                forks_wait_all
                forks_wait_count

                forks_count
                forks_signal_all
                forks_stop_all
                forks_kill_all

                forks_pids
                forks_names
                forks_exits
                forks_set_exits_max

                );

my %__FORKS         = ();    # maps pid to name (name is '*' for unnamed ones)
my $__SIG_WAIT_TO   =  5;    # seconds the signal handler waits for children after TERM, then KILL
my @__EXITS         = ();    # exited children, oldest first: [ pid, exit code, signal, name ]
my $__START_WAIT_TO =  0;    # forks_start_one() slot wait timeout, 0 is blocking (default)
my $__MAX_FORKS     =  8;    # forks_start_one() max when its $max is undef, see forks_set_max()
my $__EXITS_MAX     = undef; # keep only last N entries in @__EXITS, 0 disables recording, undef unlimited

### FORKS MANAGEMENT #########################################################

sub forks_count
{
  return scalar( keys %__FORKS );
}

sub __forks_wait_one
{
  my $nb = shift;

  $nb = $nb ? WNOHANG : 0;

  my $pid = waitpid( -1, $nb );
  return () if $pid <= 0;

  my $status = $?;
  my $exit   = $status >> 8;       # exit code
  my $xsig   = $status & 127;      # exit signal
  my $name   = $__FORKS{ $pid };   # forked process name

  delete $__FORKS{ $pid };

  # print "    <-- exit ( $pid, $exit, $xsig, $name )\n";

  return wantarray ? ( $pid, $exit, $xsig, $name ) : $pid;
}


sub forks_wait_few
{
  my $nb = shift // 1;

  my $xc = 0; # exit count
  while( my @exit = __forks_wait_one( $nb ) )
    {
    push @__EXITS, \@exit unless defined $__EXITS_MAX and $__EXITS_MAX == 0;
    $xc++;
    $nb = 1; # only the first wait may block, then collect the already exited ones
    }
  __exits_trim();
  return $xc;
}

# drop oldest @__EXITS entries above $__EXITS_MAX if defined
sub __exits_trim
{
  return unless defined $__EXITS_MAX;
  shift @__EXITS while @__EXITS > $__EXITS_MAX;
}

# limit @__EXITS to last $max entries, 0 disables recording (and clears it), undef or negative is unlimited
# if called without any argument, will return current limit or undef if not set
sub forks_set_exits_max
{
  return $__EXITS_MAX unless @_;
  my $max = shift;
  $__EXITS_MAX = defined $max && $max >= 0 ? int( $max ) : undef;
  __exits_trim();
  return $__EXITS_MAX;
}


sub forks_wait_all
{
  my $to  = shift; # timeout in seconds, if undef, 0 or negative wait will be blocking

  return forks_wait_count( 0, $to ); # wait count to reach 0
}


sub forks_wait_count
{
  my $bar = shift; # wait until forks count falls up to or below this bar (count)
  my $to  = shift; # timeout in seconds, if undef, 0 or negative wait will be blocking

  $bar = 0 if $bar < 1;

  my $xc = 0; # exit count

  my $xt = $to > 0 ? time() + $to : undef; # expire/timeout time
  while( forks_count() > $bar ) # should reach $bar or below
    {
    my $wc = forks_wait_few( !! $xt ); # to > 0 -> non-blocking, undef, 0 or negative -> blocking
    $xc += $wc;
    last unless forks_count(); # no more processes to wait for, return
    next if $wc;
    last if ! $xt or time() >= $xt;
    sleep( 1 ); # wait 1 second, $to and $xt are set, wait a bit
    }

  return $xc;
}


sub forks_start_one
{
  my $name = shift || '*';
  my $max  = shift // $__MAX_FORKS; # default from forks_set_max(), 8 initially
  my $sub  = shift;

  $max = __get_max_machine_core_count() if $max == -1;
  return '0E0' if $max < 1;

  forks_wait_count( $max - 1, $__START_WAIT_TO ); # wait count to fall below max, forks_wait_count() waits for count <= bar
  return '0E0' if forks_count() >= $max; # forks_wait_count() timed out (or no children left)


  my $pid = fork();
  return '0E0' unless defined $pid; # error, but will still be in the parent

  if( $pid )
    {
    # print "--> forked [$pid]\n";
    # parent here
    $__FORKS{ $pid } = $name;
    return $pid;
    }
  else
    {
    # print "           [$$] here\n";
    }

  # child here
  forks_reset_state(); # allow forked child's own fork pools

  if( $sub )
    {
    my $ex = eval { $sub->( @_ ) };
    exit 255 if $@;
    exit $ex; # exit with sub's return value as exit code
    }

  return 0;
}

sub forks_pids
{
  return keys %__FORKS;
}

sub forks_names
{
  my %n;
  $n{ $_ }++ for values %__FORKS;
  return \%n;
}

sub forks_exits
{
  return \@__EXITS;
}

### SIGNALLING ###############################################################

sub forks_signal_all
{
  my $sig = shift // return undef;

  kill( $sig, keys %__FORKS );
}

sub forks_stop_all
{
  return forks_signal_all( 'TERM' );
}

sub forks_kill_all
{
  return forks_signal_all( 'KILL' );
}

### HELPERS ##################################################################

sub __sig_handler_term
{
  local $SIG{ 'INT'  } = 'IGNORE';
  local $SIG{ 'TERM' } = 'IGNORE';

  forks_stop_all();
  forks_wait_all( $__SIG_WAIT_TO );
  if( forks_count() > 0 )
    {
    forks_kill_all();
    forks_wait_all( $__SIG_WAIT_TO );
    }
  exit 111;
}

# the module installs no signal handlers by itself: CHLD is expected to be
# DEFAULT (waiting is done here with waitpid()), INT/TERM/QUIT are up to the
# caller (forks_stop_all(), forks_kill_all(), forks_wait_all() if needed).
# this is a quick and simple setup: CHLD to DEFAULT, INT and TERM stop all
# forks (see __sig_handler_term()) and exit 111. QUIT is left alone on purpose:
# Ctrl+\ stays an emergency stop, while Ctrl+C (INT) is handled gracefully
sub forks_setup_signals
{
  my $to = shift;
  $__SIG_WAIT_TO = $to if defined $to and $to > 0;

  $SIG{ 'CHLD' } = 'DEFAULT';
  $SIG{ 'INT'  } = \&__sig_handler_term;
  $SIG{ 'TERM' } = \&__sig_handler_term;
}

# sets timeout to wait when waiting for slot to be freed upon starting new processes
sub forks_set_start_wait_to
{
  my $to = shift;
  $to = 0 if $to < 0;
  $__START_WAIT_TO = $to;
}

# default max for forks_start_one() when its $max is undef, same values as $max:
# -1 is the core count, below 1 does not fork. no argument or undef is -1
sub forks_set_max
{
  my $max = shift // -1;
  $__MAX_FORKS = $max;
  return $__MAX_FORKS;
}

sub forks_reset_state
{
  %__FORKS       = ();
  @__EXITS       = ();
}

my $__max_machine_core_count;
sub __get_max_machine_core_count
{
  return $__max_machine_core_count if defined $__max_machine_core_count;
  # only on Linux
  $__max_machine_core_count = 0;
  open my $fh, '<', '/proc/cpuinfo';
  $__max_machine_core_count += /^processor\s*:/ for <$fh>;
  close $fh;
  $__max_machine_core_count ||= 8;
  return $__max_machine_core_count;
}

### POD ######################################################################

=pod

=head1 NAME

Data::Tools::Process::Forks - Fork process creation and control

=head1 SYNOPSIS

  use Data::Tools::Process::Forks;

  # set up signal handlers for graceful shutdown (optional)
  forks_setup_signals();

  # case A: start simple worker processes, at most 18 at a time
  for my $task ( @tasks )
    {
    # this is the parent process, fork and continue
    forks_start_one( 'THINKER', 18 ) and next;

    # here is the forked child process, do some work and exit:
    # ...
    exit 111;
    # exit here is mandatory and omitting it would be a problem,
    # since it will start forking more processes from the child one!
    # however it is the most simple use case.
    }

  # parent here, wait for all children to finish
  forks_wait_all();



  # case B: start worker processes with sub reference or closure,
  # at most one per machine core (-1)
  for my $task ( @tasks )
    {
    forks_start_one( 'GOPHER', -1, \&fetch_things, $task );
    forks_start_one( 'PARSER', -1, sub { call_parser(); cleanup(); } );
    forks_start_one( undef,    -1, sub { print "Testing :)\n"; return 222 } );
    }

  # parent here, wait for all children to finish
  forks_wait_all();

  # see which forks exited and how, then clear the list
  my $exits = forks_exits();
  while( @$exits )
    {
    my ( $pid, $exit, $signal, $name ) = @{ shift @$exits };
    print "$name [$pid] exited with $exit\n";
    }

  # $exits is an array reference, which will be populated by forks API
  # the only meaning is for the caller to inspect and clear if needed

=head1 DESCRIPTION

Data::Tools::Process::Forks provides a simple interface for managing multiple
forked child processes. It handles the common patterns of limiting concurrent
processes, telling which child exited and how (by the name given when it was
started) and graceful shutdown via signals.

The module keeps track of the running children. Each forks_start_one() call
gives the maximum count of running forks. When it is reached, starting a new
process waits for a free slot. If a timeout is set with
forks_set_start_wait_to(), forks_start_one() returns C<'0E0'> when it is
reached, to give control back to the caller for a while: the job was not
started and must be retried.

Every child reaped by the module (while starting new forks, waiting or in
the signal handler) is recorded in a list of exits, which the caller reads
with forks_exits().

The module installs no signal handlers by itself. It waits for its children
with waitpid(), so C<$SIG{ 'CHLD' }> is expected to be C<'DEFAULT'>. C<INT>,
C<TERM> and C<QUIT> are not handled: the caller sets them up and stops the
children if needed, or calls forks_setup_signals() for a quick and simple
setup (see Signal Handling).

=head1 FUNCTIONS

All functions are exported by default.

=head2 Signal Handling

=head3 forks_setup_signals( $timeout )

Installs signal handlers for C<INT> and C<TERM> signals and sets C<CHLD> to
C<'DEFAULT'>. When C<INT> or C<TERM> is received, the handler will send
C<TERM> to all child processes, wait up to $timeout seconds (default 5) for
them to exit, send C<KILL> to the ones still running and wait up to $timeout
seconds again, then terminate the parent process with exit code 111. While
the handler runs, further C<INT> and C<TERM> signals are ignored (e.g.
Ctrl-C pressed again). An undef, zero or negative $timeout keeps the current
value.

C<QUIT> is not handled on purpose: it stays an emergency stop. Ctrl-C
(C<INT>) stops the forks gracefully through the handler, while Ctrl-\
(C<QUIT>, sent to the whole foreground process group) stops the parent and
the children at once with the default action.

  forks_setup_signals();
  forks_setup_signals( 10 ); # wait up to 10 seconds for children to exit

This is optional and should typically be called early in the parent process
before forking any children.

The module itself does not install any signal handlers:

=over 4

=item *

C<CHLD> is expected to be C<'DEFAULT'>, since the module reaps its children
itself with waitpid(). With C<'IGNORE'> the system reaps them, they are never
removed from the forks count and their exits are not recorded (see NOTES). A
C<CHLD> handler which calls wait() or waitpid() steals the exits the same
way.

=item *

C<INT>, C<TERM> and C<QUIT> are not handled at all. The caller is
responsible for setting them up and, if needed, for stopping the children
with forks_stop_all() or forks_kill_all() and waiting for them with
forks_wait_all(). Otherwise the children keep running after the parent
dies (unless they get the signal too, e.g. Ctrl-C sends C<INT> to the whole
foreground process group).

=back

forks_setup_signals() is a quick and simple way to handle C<INT> and
C<TERM>, propagate the stop to all forks and set C<CHLD> to C<'DEFAULT'>,
leaving C<QUIT> (Ctrl-\) as an emergency stop. For other needs set up own
handlers, for example:

  $SIG{ 'CHLD' } = 'DEFAULT';
  $SIG{ 'INT' } = $SIG{ 'TERM' } = sub
    {
    forks_stop_all();
    forks_wait_all( 5 );
    forks_kill_all();
    forks_wait_all( 5 );
    exit 1;
    };

The handlers are inherited by the forked children and are not reset there.
A child which gets C<INT> or C<TERM> also runs the handler: it exits with
111 (running END blocks) instead of being terminated by the signal, so the
parent sees exit code 111 and no signal. Children which need other
behaviour should set their own handlers (or reset them to C<'DEFAULT'>).

=head2 Process Creation and Waiting

=head3 forks_start_one( $name, $max, $coderef, @args )

Forks a new child process, optionally to execute the given subroutine.

  my $pid = forks_start_one( 'worker', 4, \&do_work, @work_args );

B<Parameters:>

=over 4

=item C<$name>

Optional name for the forked process. It is recorded with the child's exit
(see forks_exits()), so the caller can tell which one exited, and counted by
forks_names() while the child runs. Defaults to C<'*'> if not provided,
undefined or false (C<''> or C<'0'>).

=item C<$max>

Maximum count of running forks (slots). If the count of active forks equals
or exceeds it, the function waits for a child to exit before forking, up to
the timeout set by forks_set_start_wait_to(). Special values:

  undef  -- the default set by forks_set_max(), 8 initially
  -1     -- machine core count
  < 1    -- (any other value below 1) do not fork, return '0E0' at once

The core count works only on machines with the /proc file system (i.e.
Linux). If not Linux, /proc not mounted or on any other error, 8 is used.
It is read once and cached.

=item C<$coderef>

Optional code reference to execute in the child. If provided, the child will
execute this subroutine and exit with its return value as the exit code.
Only the low 8 bits are kept (0..255): a return value of 256 exits with 0,
257 with 1 and so on. A non-numeric or undef return value exits with 0.
If the subroutine dies, the child exits with 255 (the error is not
printed), it never returns into the parent's code.
If not provided, the function returns 0 in the child, allowing inline child
code (see SYNOPSIS).

=item C<@args>

Optional arguments passed to C<$coderef> when executed in the child.

=back

B<Returns:>

=over 4

=item *

In the parent: the child's PID on success, or C<'0E0'> (true but zero)
when no child was started:

=over 4

=item *

the wait for a free slot reached the timeout set by
forks_set_start_wait_to() (only when a timeout is set, the default is to
wait without timeout),

=item *

the wait for a free slot returned because the process has no children
left while the slots are still taken by children which were reaped by other
code (see NOTES),

=item *

fork failure,

=item *

$max is below 1.

=back

C<'0E0'> means the job was B<not> started and B<must be retried> by the
caller. The timeout exists to return control to the caller for a while (to
do other work, check for messages, report progress, etc.) instead of
blocking until a slot is free. Since C<'0E0'> is true, the inline pattern
C<forks_start_one( ... ) and next;> takes it as the parent and moves to the
next job, so the current job would be lost. Check for it and retry:

  for my $task ( @tasks )
    {
    my $fr = forks_start_one( 'worker', 4 );
    if( $fr eq '0E0' )
      {
      # timeout reached (or fork error [$!]): not started, retry later
      do_other_work();
      redo; # try the same task again
      }
    next if $fr; # parent, child started

    # forked child here
    exit 1;
    }

=item *

In the child (when no C<$coderef> provided): 0

To be sure code runs in the forked child process, return value must be checked
like this:

  if( ! forks_start_one( 'worker', 4 ) )
    {
    # child here
    # must finish with exit!
    exit 2;
    }

WARNING: return value should never be compared to 0, otherwise on fork errors,
child code will be executed in the parent process!

  if( forks_start_one( 'worker', 4 ) == 0 )
    {
    # WRONG! this will execute in the parent
    # must finish with exit!
    exit 2;
    }


=back

B<Note:> If the current number of active forks equals or exceeds $max, this
function first waits for children to exit, as forks_wait_count( $max - 1,
$timeout ) does, with the timeout set by forks_set_start_wait_to(). The
children reaped while waiting are recorded in forks_exits().

=head3 forks_wait_few( $non_blocking )

Reaps the child processes which have already exited, records them in
forks_exits() and returns their count.

  # collect the ones already exited, do not wait (default)
  my $c = forks_wait_few();

  # block until at least one child exits, then collect the others
  # which already exited too
  my $c = forks_wait_few( 0 );

B<Parameters:>

=over 4

=item C<$non_blocking>

If true or omitted (default), returns immediately when no child has exited
(uses C<WNOHANG>). If false (but defined), blocks until one child exits.

=back

Returns 0 when nothing was reaped: no child has exited yet (non-blocking
mode) or the process has no child processes at all.

It uses C<waitpid( -1, ... )>, so it reaps any child process of the caller,
not only the ones started by forks_start_one(). Such children are recorded
in forks_exits() with undef name. In blocking mode with no forks of this
module running, it still waits for any other child. See NOTES.

=head3 forks_wait_count( $count, $timeout )

Waits until the count of active forks is $count or less, and returns the
count of reaped processes. Values of $count below 1 are taken as 0.

  # wait until at most 2 forks are running
  forks_wait_count( 2 );

  # same, but give up after 10 seconds
  forks_wait_count( 2, 10 );

B<Parameters:>

=over 4

=item C<$count>

The count of active forks to wait for (or less).

=item C<$timeout>

Optional timeout in seconds. Undef, 0 or negative (default) blocks until
enough children have exited (waits in C<waitpid()>, no polling). A positive
timeout checks once per second and returns when it expires, so it may wait
up to 1 second longer than the actual exit.

=back

All reaped children are recorded in forks_exits(). It also returns when the
process has no child processes left, even if the count of active forks is
still above $count (see NOTES).

=head3 forks_wait_all( $timeout )

Waits until all active child processes have exited and returns the count of
reaped processes. Same as forks_wait_count( 0, $timeout ).

  # block until all forks finished
  forks_wait_all();

  # or

  # wait up to 4 seconds for forks to finish and return the reaped count
  my $c = forks_wait_all( 4 );

The returned count includes any other reaped child, see forks_wait_few().
The names and exit codes of the reaped children are recorded in
forks_exits().

=head2 Process Signalling

=head3 forks_signal_all( $signal )

Sends the specified signal to all active child processes.

  forks_signal_all( 'HUP' );
  forks_signal_all( 15 );      # SIGTERM by number

If the signal is undef or not given, it does nothing and returns undef.

B<Parameters:>

=over 4

=item C<$signal>

The signal name or number to send.

=back

B<Returns:> C<undef> if no signal specified, otherwise the result of C<kill()>.

=head3 forks_stop_all()

Sends C<TERM> signal to all active child processes.

  forks_stop_all();

Equivalent to C<forks_signal_all( 'TERM' )>.

=head3 forks_kill_all()

Sends C<KILL> signal to all active child processes.

  forks_kill_all();

Equivalent to C<forks_signal_all( 'KILL' )>. Use this for forceful termination
when children do not respond to C<TERM>.

=head2 Configuration

=head3 forks_set_max( $max )

Sets the default maximum count of running forks, used by forks_start_one()
when its $max is undef. The initial default is 8. Returns the new default.

  forks_set_max( 16 ); # forks_start_one( $name, undef, ... ) runs up to 16
  forks_set_max();     # machine core count

B<Parameters:>

=over 4

=item C<$max>

Same values as $max of forks_start_one(): -1 means the machine core count,
values below 1 mean forks_start_one() does not fork and returns C<'0E0'>.
No argument or undef is the same as -1 (machine core count).

=back

=head3 forks_set_start_wait_to( $timeout )

Sets the timeout (seconds) for waiting for a free slot when starting a new
fork while the maximum count ($max of forks_start_one()) is reached. 0 or
undef (the default) means blocking: forks_start_one() waits until a slot is
free. Negative values are taken as 0.

When the timeout is reached, forks_start_one() returns C<'0E0'> (zero but
true) without starting the job. The meaning of the timeout is to return
control to the caller for a while, the job must be retried (see
forks_start_one()).

  forks_set_start_wait_to( 0 );  # wait for a free slot without timeout (default)
  forks_set_start_wait_to( 30 ); # return '0E0' after 30 seconds without a free slot

A positive timeout checks for exited children once per second, so a freed
slot may be used up to 1 second late. With 0 the wait returns as soon as a
child exits.

=head3 forks_set_exits_max( $max )

Limits the list of exits (see forks_exits()) to the last $max entries,
older entries are dropped. Returns the new limit.

  forks_set_exits_max( 100 );   # keep the last 100 exits
  forks_set_exits_max( 0 );     # do not record exits (clears the list)
  forks_set_exits_max( undef ); # unlimited (default)
  my $max = forks_set_exits_max(); # no argument: return the current limit

B<Parameters:>

=over 4

=item C<$max>

Count of entries to keep. 0 disables recording and clears the list. Undef or
negative means unlimited (the default). Fractions are truncated.

=back

=head3 forks_reset_state()

Resets the module state: forgets all tracked forks (does not signal or wait
for them) and clears the list of exits. The settings (default maximum,
start wait timeout, exits limit, signal handler timeout) are kept. forks_start_one() calls it
in each forked child, so the child starts with no forks of its own and can
use this module for its own children, with the settings of its parent.

  forks_reset_state();

=head2 Inspection

=head3 forks_count()

Returns the number of currently active child processes.

  my $active = forks_count();
  print "Running $active workers\n";

=head3 forks_pids()

Returns a list of PIDs for all active child processes.

  my @pids = forks_pids();

=head3 forks_names()

Returns a hash reference with the names of the active child processes as
keys and the count of running children with each name as values.

  my $names = forks_names();
  print "$_: $names->{ $_ } running\n" for sort keys %$names;

=head3 forks_exits()

Returns a reference to the list of exited children, oldest first. Each entry
is an array reference:

  [ $pid, $exit_code, $signal, $name ]

=over 4

=item C<$pid>

The process ID of the exited child.

=item C<$exit_code>

The exit code returned by the child (high 8 bits of C<$?>).

=item C<$signal>

The signal that terminated the child, if any (low 7 bits of C<$?>).

=item C<$name>

The name given to forks_start_one() when the child was forked, undef for a
child which was not started by forks_start_one().

=back

The list belongs to the caller: the module only appends to it, drops the
oldest entries above the limit set by forks_set_exits_max() and clears it
in forks_reset_state() (also called in each forked child). The caller reads,
clears or changes it as needed, it grows until then:

  my $exits = forks_exits();
  while( my $x = shift @$exits )
    {
    my ( $pid, $exit, $signal, $name ) = @$x;
    ...
    }

=head1 EXAMPLES

=head2 Parallel Task Processing

  use Data::Tools::Process::Forks;

  forks_setup_signals();

  my @files = glob( '*.dat' );

  for my $file ( @files )
    {
    forks_start_one(
                     'processor',
                     6,
                     sub
                        {
                        process_file( $file );
                        return 0;
                        }
                   );
    }

  forks_wait_all();
  print "All files processed\n";

=head2 Worker Pool with Status Monitoring

  use Data::Tools::Process::Forks;

  forks_setup_signals();

  # Start workers, at most 11 at a time
  for my $id ( 1 .. 20 )
    {
    forks_start_one( "worker-$id", 11, \&worker_task, $id );
    report();
    }

  forks_wait_all();
  report();

  # report exited workers
  sub report
    {
    my $exits = forks_exits();
    while( my $x = shift @$exits )
      {
      my ( $pid, $exit, $sig, $name ) = @$x;
      if( $exit == 0 )
        {
        print "$name completed successfully\n";
        }
      else
        {
        print "$name failed with exit code $exit\n";
        }
      }
    }

=head2 Graceful Shutdown

  use Data::Tools::Process::Forks;

  forks_setup_signals();  # Handles INT/TERM automatically

  # Or manual shutdown:
  END
    {
    if( forks_count() > 0 )
      {
      print "Shutting down workers...\n";
      forks_stop_all();
      forks_wait_all( 5 );
      forks_kill_all();
      forks_wait_all();
      }
    }

=head1 NOTES

=over 4

=item *

The module uses package-level variables to track state. Only one fork pool
can be managed per process. Fork names are only labels which tell which
fork exited (see forks_exits()): the maximum, counting, waiting and
signalling are for all forks together.

This is really a design choice. This module was meant to be simple with
minimum dependencies (only Perl core Exporter and POSIX).

For, possibly, more complex things you may check B<Parallel::ForkManager>
on B<CPAN>.

=item *

C<$SIG{ 'CHLD' }> must stay C<'DEFAULT'> (no C<'IGNORE'>, no handler which
waits for children), since the module waits for its children itself. C<INT>,
C<TERM> and C<QUIT> are left to the caller, forks_setup_signals() handles
C<INT> and C<TERM> and leaves C<QUIT> (Ctrl-\) as an emergency stop (see
Signal Handling).

=item *

Child processes reset the parent fork pool state so they can have own
fork process pool and use this module themselves. The settings are
inherited from the parent.

=item *

forks_wait_few() (and so forks_wait_count(), forks_wait_all() and
forks_start_one()) reaps any child process with C<waitpid( -1, ... )>, so
this module should not be mixed with other code which forks and waits for
its own children (bare fork(), L<Data::Tools::Process::ForkPool>): it may
reap their children. If a child started by this module is reaped by other
code (or C<$SIG{ 'CHLD' }> is 'IGNORE'), it is never removed from the forks
count: waiting returns only on timeout or when the process has no children
left, and forks_start_one() keeps returning '0E0' once such entries fill
$max. forks_reset_state() forgets them. system(), qx// and piped open() are
safe, they wait only for their own child.

=item *

By default forks_start_one() waits for a free slot without timeout, so it
may block for long if the child processes do not exit. To get control back
for a while, set a timeout with forks_set_start_wait_to(). Then
forks_start_one() returns C<'0E0'> when the timeout is reached and the job
must be retried:

    forks_set_start_wait_to( 4 );
    while( 1 )
      {
      my $fr = forks_start_one( 'worker', 4, \&do_work );
      last if $fr ne '0E0'; # started
      # timeout reached (or fork error occurred), job not started
      do_other_work();
      }

=back

=head1 SEE ALSO

L<Parallel::ForkManager>, L<fork(2)>, L<waitpid(2)>, L<POSIX>

=head1 AUTHOR

  Vladi Belperchinov-Shabanski "Cade"
        <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
  http://cade.noxrun.com/

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"

This program is free software; you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the
Free Software Foundation; either version 2 of the License, or (at your
option) any later version.

=cut

### EOF ######################################################################
1;
