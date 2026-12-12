# NAME

Data::Tools::Process - process control, forking, daemonizing and pid files

# SYNOPSIS

    use Data::Tools::Process qw( :all );  # import all functions
    use Data::Tools::Process;             # the same as :all :)
    use Data::Tools::Process qw( :none ); # do not import anything

    # --------------------------------------------------------------------------

    # fork and exec a command, returns the child pid to the parent
    my $pid = fork_exec_cmd( "/usr/bin/somecmd --with args" );
    waitpid( $pid, 0 );

    # --------------------------------------------------------------------------

    # detach from the controlling terminal and become a daemon
    daemonize();
    daemonize( CHDIR => '/var/lib/myapp', UMASK => 0022 );
    daemonize( STDOUT => '/var/log/myapp.log', STDERR => '/var/log/myapp.err' );
    daemonize( CLOSE_ALL_FDS => 1 );

    # the same, but stay in the current directory
    daemonize_here( STDOUT => 'myapp.log', STDERR => 'myapp.log' );

    # --------------------------------------------------------------------------

    # create a pid file, holding the pid of the current process
    my $res = pidfile_create( '/var/run/myapp.pid' );
    die "already running with pid [$res]" if $res;

    # ...and take over the pid file if the process in it is gone
    my $res = pidfile_create( '/var/run/myapp.pid', STALE_CHECK => 1 );

    # signal the process named in a pid file and remove the file
    pidfile_kill_and_remove( '/var/run/myapp.pid' );          # sends TERM
    pidfile_kill_and_remove( '/var/run/myapp.pid', 15, '5s', 9 );

    # just remove the pid file
    pidfile_remove( '/var/run/myapp.pid' );

    # --------------------------------------------------------------------------

    # check if the current directory was removed under the process
    die "current directory is gone" if cwd_gone();

    # the same for any path
    print "log dir is gone\n" if path_gone( '/var/log/myapp' );

    # --------------------------------------------------------------------------

# FUNCTIONS

## fork\_exec\_cmd( $command )

Forks and exec()s $command in the child process.

Returns:

    * the child process pid in the parent process
    * undef if fork() failed

The child never returns. $command is passed to exec() as a single string,
so it is subject to the usual shell handling of exec().

## daemonize( %options )

Detaches the current process from the controlling terminal and turns it into
a daemon: forks, calls POSIX::setsid(), forks again (SVR4 second fork policy),
changes the current directory, closes STDIN, STDOUT and STDERR (and all other
open file descriptors if CLOSE\_ALL\_FDS is set) and reopens them as file
descriptors 0, 1 and 2. STDIN is always /dev/null, STDOUT and STDERR are
/dev/null unless files are given for them.

Options are:

    CHDIR         => $path   # directory to change to, default is '/'
    UMASK         => $umask  # umask to set, default is 0077
    STDOUT        => $file   # file for STDOUT, default is /dev/null
    STDERR        => $file   # file for STDERR, default is /dev/null
    CLOSE_ALL_FDS => 1       # close all open file descriptors, default is
                             # to close only 0, 1 and 2, see below

STDOUT and STDERR files are opened for append and created if missing, with
permissions limited by UMASK (0600 with the default). Relative file names
are resolved after the change to CHDIR, so with the default CHDIR '/'
use full paths (or daemonize\_here()). STDOUT and STDERR may name the same
file. STDOUT is buffered, set autoflush on it if log lines must show up
immediately.

CLOSE\_ALL\_FDS => 1 closes file descriptors up to the system limit
(sysconf \_SC\_OPEN\_MAX), but not above 1024, since under a high open files
limit (ulimit -n) closing them one by one can take a long time. A value
from 2 to 1024 (e.g. CLOSE\_ALL\_FDS => 2) closes up to the system limit
uncapped. A value above 1024 is used as the cap instead of 1024, e.g.
CLOSE\_ALL\_FDS => 65536 closes up to the system limit, but not above 65536.

Returns 1 in the resulting daemon process. The original process and the
intermediate one leave with POSIX::\_exit(0) and never return, so END blocks
and object destructors are not run in them (they run only in the daemon,
when it exits). Dies on any of the steps failing.

    NOTE: the original process exits (with status 0) before STDOUT/STDERR
          files are opened, and STDERR is already closed when they are, so a
          bad STDOUT or STDERR file name (missing directory, no permissions)
          makes the daemon die() silently: nothing is printed anywhere and
          the caller sees success. check that the files can be opened before
          calling daemonize(), for example open them for append and close
          them, using the same names as they will be resolved after CHDIR.

    NOTE: without CLOSE_ALL_FDS all file descriptors other than 0, 1 and 2 are
          inherited by the daemon, close the ones it must not hold (pipes,
          locks, sockets). with CLOSE_ALL_FDS all open file descriptors are
          closed, including any files, sockets or database handles opened
          before the call, and perl handles to them must not be used anymore.

## daemonize\_here( %options )

The same as daemonize() but the CHDIR default is the current working
directory instead of '/', so the daemon stays where it was started and
relative STDOUT/STDERR file names are relative to it. All daemonize()
options are accepted, an explicit CHDIR overrides the default.

## pidfile\_create( $pid\_file\_name, %options )

Creates $pid\_file\_name and writes the pid of the current process in it. The
file is created with O\_EXCL, and the check of an existing pid file, the
removal of a stale one and the creation are done under an exclusive flock()
on "$pid\_file\_name.lock", so two processes racing for the same pid file
cannot both succeed. Missing directories on the way are created.

The "$pid\_file\_name.lock" file is left in place, it must not be removed
while other processes may use the same pid file. The lock works only
among pidfile\_create() callers and only where flock() works (it may not
on some network file systems).

Options are:

    STALE_CHECK => 1  # take over the pid file if its process is not running

Returns:

    * undef on success, the pid file now holds our pid
    * a positive pid if the pid file exists and holds a running process
    * -1 if the pid file cannot be created, or it exists but cannot be read

A pid file which does not hold a valid (positive) pid is always considered
stale and is replaced, regardless of STALE\_CHECK. A pid file which cannot be
read is never replaced, since its process cannot be checked. With
STALE\_CHECK a process which is running but owned by another user (kill()
fails with EPERM) is considered running, its pid file is not taken over.

## pidfile\_kill\_and\_remove( $pid\_file\_name, @signal\_list )

Sends the given signals to the pid found in $pid\_file\_name and then removes
the file. @signal\_list defaults to a single TERM (15).

A list item ending with 's' is not a signal but a sleep time in seconds. All
items are processed in the given order, so:

    pidfile_kill_and_remove( $fname, 15, '5s', 15, '2s', 9 );

sends TERM, waits 5 seconds, sends TERM again, waits 2 seconds, sends KILL.

Returns:

    * undef if $pid_file_name does not exist
    * 1 if the signals have been sent and the pid file removed

## pidfile\_remove( $pid\_file\_name )

Removes $pid\_file\_name. Returns undef.

## path\_gone( $path )

Checks if $path is gone. Returns true if $path cannot be stat()-ed (it does
not exist, or the stat fails with ESTALE or similar on a network file
system), or if its link count is 0 (it was unlinked). Returns false if
$path is still there.

Note that a link count of 0 can only be seen through something still
holding the removed entry, like the current directory ('.') of a process
whose directory was removed. A removed path given by name just fails stat().

## cwd\_gone()

The same as path\_gone( '.' ): returns true if the current working directory
of the process was removed (or is no longer accessible on a network file
system), false otherwise. Useful for long running processes and daemons
started with daemonize\_here(), whose directory may be removed under them.

# REQUIRED MODULES

Data::Tools::Process uses:

    * POSIX
    * Data::Tools

# GITHUB REPOSITORY

    git@github.com:cade-vs/perl-data-tools-process.git

    git clone git://github.com/cade-vs/perl-data-tools-process.git

# AUTHOR

    Vladi Belperchinov-Shabanski "Cade"
          <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
    http://cade.noxrun.com/
# NAME

Data::Tools::Process::Forks - Fork process creation and control

# SYNOPSIS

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

# DESCRIPTION

Data::Tools::Process::Forks provides a simple interface for managing multiple
forked child processes. It handles the common patterns of limiting concurrent
processes, telling which child exited and how (by the name given when it was
started) and graceful shutdown via signals.

The module keeps track of the running children. Each forks\_start\_one() call
gives the maximum count of running forks. When it is reached, starting a new
process waits for a free slot. If a timeout is set with
forks\_set\_start\_wait\_to(), forks\_start\_one() returns `'0E0'` when it is
reached, to give control back to the caller for a while: the job was not
started and must be retried.

Every child reaped by the module (while starting new forks, waiting or in
the signal handler) is recorded in a list of exits, which the caller reads
with forks\_exits().

The module installs no signal handlers by itself. It waits for its children
with waitpid(), so `$SIG{ 'CHLD' }` is expected to be `'DEFAULT'`. `INT`,
`TERM` and `QUIT` are not handled: the caller sets them up and stops the
children if needed, or calls forks\_setup\_signals() for a quick and simple
setup (see Signal Handling).

# FUNCTIONS

All functions are exported by default.

## Signal Handling

### forks\_setup\_signals( $timeout )

Installs signal handlers for `INT` and `TERM` signals and sets `CHLD` to
`'DEFAULT'`. When `INT` or `TERM` is received, the handler will send
`TERM` to all child processes, wait up to $timeout seconds (default 5) for
them to exit, send `KILL` to the ones still running and wait up to $timeout
seconds again, then terminate the parent process with exit code 111. While
the handler runs, further `INT` and `TERM` signals are ignored (e.g.
Ctrl-C pressed again). An undef, zero or negative $timeout keeps the current
value.

`QUIT` is not handled on purpose: it stays an emergency stop. Ctrl-C
(`INT`) stops the forks gracefully through the handler, while Ctrl-\\
(`QUIT`, sent to the whole foreground process group) stops the parent and
the children at once with the default action.

    forks_setup_signals();
    forks_setup_signals( 10 ); # wait up to 10 seconds for children to exit

This is optional and should typically be called early in the parent process
before forking any children.

The module itself does not install any signal handlers:

- `CHLD` is expected to be `'DEFAULT'`, since the module reaps its children
itself with waitpid(). With `'IGNORE'` the system reaps them, they are never
removed from the forks count and their exits are not recorded (see NOTES). A
`CHLD` handler which calls wait() or waitpid() steals the exits the same
way.
- `INT`, `TERM` and `QUIT` are not handled at all. The caller is
responsible for setting them up and, if needed, for stopping the children
with forks\_stop\_all() or forks\_kill\_all() and waiting for them with
forks\_wait\_all(). Otherwise the children keep running after the parent
dies (unless they get the signal too, e.g. Ctrl-C sends `INT` to the whole
foreground process group).

forks\_setup\_signals() is a quick and simple way to handle `INT` and
`TERM`, propagate the stop to all forks and set `CHLD` to `'DEFAULT'`,
leaving `QUIT` (Ctrl-\\) as an emergency stop. For other needs set up own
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
A child which gets `INT` or `TERM` also runs the handler: it exits with
111 (running END blocks) instead of being terminated by the signal, so the
parent sees exit code 111 and no signal. Children which need other
behaviour should set their own handlers (or reset them to `'DEFAULT'`).

## Process Creation and Waiting

### forks\_start\_one( $name, $max, $coderef, @args )

Forks a new child process, optionally to execute the given subroutine.

    my $pid = forks_start_one( 'worker', 4, \&do_work, @work_args );

**Parameters:**

- `$name`

    Optional name for the forked process. It is recorded with the child's exit
    (see forks\_exits()), so the caller can tell which one exited, and counted by
    forks\_names() while the child runs. Defaults to `'*'` if not provided,
    undefined or false (`''` or `'0'`).

- `$max`

    Maximum count of running forks (slots). If the count of active forks equals
    or exceeds it, the function waits for a child to exit before forking, up to
    the timeout set by forks\_set\_start\_wait\_to(). Special values:

        undef  -- the default set by forks_set_max(), 8 initially
        -1     -- machine core count
        < 1    -- (any other value below 1) do not fork, return '0E0' at once

    The core count works only on machines with the /proc file system (i.e.
    Linux). If not Linux, /proc not mounted or on any other error, 8 is used.
    It is read once and cached.

- `$coderef`

    Optional code reference to execute in the child. If provided, the child will
    execute this subroutine and exit with its return value as the exit code.
    Only the low 8 bits are kept (0..255): a return value of 256 exits with 0,
    257 with 1 and so on. A non-numeric or undef return value exits with 0.
    If the subroutine dies, the child exits with 255 (the error is not
    printed), it never returns into the parent's code.
    If not provided, the function returns 0 in the child, allowing inline child
    code (see SYNOPSIS).

- `@args`

    Optional arguments passed to `$coderef` when executed in the child.

**Returns:**

- In the parent: the child's PID on success, or `'0E0'` (true but zero)
when no child was started:

    - the wait for a free slot reached the timeout set by
    forks\_set\_start\_wait\_to() (only when a timeout is set, the default is to
    wait without timeout),
    - the wait for a free slot returned because the process has no children
    left while the slots are still taken by children which were reaped by other
    code (see NOTES),
    - fork failure,
    - $max is below 1.

    `'0E0'` means the job was **not** started and **must be retried** by the
    caller. The timeout exists to return control to the caller for a while (to
    do other work, check for messages, report progress, etc.) instead of
    blocking until a slot is free. Since `'0E0'` is true, the inline pattern
    `forks_start_one( ... ) and next;` takes it as the parent and moves to the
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

- In the child (when no `$coderef` provided): 0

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

**Note:** If the current number of active forks equals or exceeds $max, this
function first waits for children to exit, as forks\_wait\_count( $max - 1,
$timeout ) does, with the timeout set by forks\_set\_start\_wait\_to(). The
children reaped while waiting are recorded in forks\_exits().

### forks\_wait\_few( $non\_blocking )

Reaps the child processes which have already exited, records them in
forks\_exits() and returns their count.

    # collect the ones already exited, do not wait (default)
    my $c = forks_wait_few();

    # block until at least one child exits, then collect the others
    # which already exited too
    my $c = forks_wait_few( 0 );

**Parameters:**

- `$non_blocking`

    If true or omitted (default), returns immediately when no child has exited
    (uses `WNOHANG`). If false (but defined), blocks until one child exits.

Returns 0 when nothing was reaped: no child has exited yet (non-blocking
mode) or the process has no child processes at all.

It uses `waitpid( -1, ... )`, so it reaps any child process of the caller,
not only the ones started by forks\_start\_one(). Such children are recorded
in forks\_exits() with undef name. In blocking mode with no forks of this
module running, it still waits for any other child. See NOTES.

### forks\_wait\_count( $count, $timeout )

Waits until the count of active forks is $count or less, and returns the
count of reaped processes. Values of $count below 1 are taken as 0.

    # wait until at most 2 forks are running
    forks_wait_count( 2 );

    # same, but give up after 10 seconds
    forks_wait_count( 2, 10 );

**Parameters:**

- `$count`

    The count of active forks to wait for (or less).

- `$timeout`

    Optional timeout in seconds. Undef, 0 or negative (default) blocks until
    enough children have exited (waits in `waitpid()`, no polling). A positive
    timeout checks once per second and returns when it expires, so it may wait
    up to 1 second longer than the actual exit.

All reaped children are recorded in forks\_exits(). It also returns when the
process has no child processes left, even if the count of active forks is
still above $count (see NOTES).

### forks\_wait\_all( $timeout )

Waits until all active child processes have exited and returns the count of
reaped processes. Same as forks\_wait\_count( 0, $timeout ).

    # block until all forks finished
    forks_wait_all();

    # or

    # wait up to 4 seconds for forks to finish and return the reaped count
    my $c = forks_wait_all( 4 );

The returned count includes any other reaped child, see forks\_wait\_few().
The names and exit codes of the reaped children are recorded in
forks\_exits().

## Process Signalling

### forks\_signal\_all( $signal )

Sends the specified signal to all active child processes.

    forks_signal_all( 'HUP' );
    forks_signal_all( 15 );      # SIGTERM by number

If the signal is undef or not given, it does nothing and returns undef.

**Parameters:**

- `$signal`

    The signal name or number to send.

**Returns:** `undef` if no signal specified, otherwise the result of `kill()`.

### forks\_stop\_all()

Sends `TERM` signal to all active child processes.

    forks_stop_all();

Equivalent to `forks_signal_all( 'TERM' )`.

### forks\_kill\_all()

Sends `KILL` signal to all active child processes.

    forks_kill_all();

Equivalent to `forks_signal_all( 'KILL' )`. Use this for forceful termination
when children do not respond to `TERM`.

## Configuration

### forks\_set\_max( $max )

Sets the default maximum count of running forks, used by forks\_start\_one()
when its $max is undef. The initial default is 8. Returns the new default.

    forks_set_max( 16 ); # forks_start_one( $name, undef, ... ) runs up to 16
    forks_set_max();     # machine core count

**Parameters:**

- `$max`

    Same values as $max of forks\_start\_one(): -1 means the machine core count,
    values below 1 mean forks\_start\_one() does not fork and returns `'0E0'`.
    No argument or undef is the same as -1 (machine core count).

### forks\_set\_start\_wait\_to( $timeout )

Sets the timeout (seconds) for waiting for a free slot when starting a new
fork while the maximum count ($max of forks\_start\_one()) is reached. 0 or
undef (the default) means blocking: forks\_start\_one() waits until a slot is
free. Negative values are taken as 0.

When the timeout is reached, forks\_start\_one() returns `'0E0'` (zero but
true) without starting the job. The meaning of the timeout is to return
control to the caller for a while, the job must be retried (see
forks\_start\_one()).

    forks_set_start_wait_to( 0 );  # wait for a free slot without timeout (default)
    forks_set_start_wait_to( 30 ); # return '0E0' after 30 seconds without a free slot

A positive timeout checks for exited children once per second, so a freed
slot may be used up to 1 second late. With 0 the wait returns as soon as a
child exits.

### forks\_set\_exits\_max( $max )

Limits the list of exits (see forks\_exits()) to the last $max entries,
older entries are dropped. Returns the new limit.

    forks_set_exits_max( 100 );   # keep the last 100 exits
    forks_set_exits_max( 0 );     # do not record exits (clears the list)
    forks_set_exits_max( undef ); # unlimited (default)
    my $max = forks_set_exits_max(); # no argument: return the current limit

**Parameters:**

- `$max`

    Count of entries to keep. 0 disables recording and clears the list. Undef or
    negative means unlimited (the default). Fractions are truncated.

### forks\_reset\_state()

Resets the module state: forgets all tracked forks (does not signal or wait
for them) and clears the list of exits. The settings (default maximum,
start wait timeout, exits limit, signal handler timeout) are kept. forks\_start\_one() calls it
in each forked child, so the child starts with no forks of its own and can
use this module for its own children, with the settings of its parent.

    forks_reset_state();

## Inspection

### forks\_count()

Returns the number of currently active child processes.

    my $active = forks_count();
    print "Running $active workers\n";

### forks\_pids()

Returns a list of PIDs for all active child processes.

    my @pids = forks_pids();

### forks\_names()

Returns a hash reference with the names of the active child processes as
keys and the count of running children with each name as values.

    my $names = forks_names();
    print "$_: $names->{ $_ } running\n" for sort keys %$names;

### forks\_exits()

Returns a reference to the list of exited children, oldest first. Each entry
is an array reference:

    [ $pid, $exit_code, $signal, $name ]

- `$pid`

    The process ID of the exited child.

- `$exit_code`

    The exit code returned by the child (high 8 bits of `$?`).

- `$signal`

    The signal that terminated the child, if any (low 7 bits of `$?`).

- `$name`

    The name given to forks\_start\_one() when the child was forked, undef for a
    child which was not started by forks\_start\_one().

The list belongs to the caller: the module only appends to it, drops the
oldest entries above the limit set by forks\_set\_exits\_max() and clears it
in forks\_reset\_state() (also called in each forked child). The caller reads,
clears or changes it as needed, it grows until then:

    my $exits = forks_exits();
    while( my $x = shift @$exits )
      {
      my ( $pid, $exit, $signal, $name ) = @$x;
      ...
      }

# EXAMPLES

## Parallel Task Processing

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

## Worker Pool with Status Monitoring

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

## Graceful Shutdown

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

# NOTES

- The module uses package-level variables to track state. Only one fork pool
can be managed per process. Fork names are only labels which tell which
fork exited (see forks\_exits()): the maximum, counting, waiting and
signalling are for all forks together.

    This is really a design choice. This module was meant to be simple with
    minimum dependencies (only Perl core Exporter and POSIX).

    For, possibly, more complex things you may check **Parallel::ForkManager**
    on **CPAN**.

- `$SIG{ 'CHLD' }` must stay `'DEFAULT'` (no `'IGNORE'`, no handler which
waits for children), since the module waits for its children itself. `INT`,
`TERM` and `QUIT` are left to the caller, forks\_setup\_signals() handles
`INT` and `TERM` and leaves `QUIT` (Ctrl-\\) as an emergency stop (see
Signal Handling).
- Child processes reset the parent fork pool state so they can have own
fork process pool and use this module themselves. The settings are
inherited from the parent.
- forks\_wait\_few() (and so forks\_wait\_count(), forks\_wait\_all() and
forks\_start\_one()) reaps any child process with `waitpid( -1, ... )`, so
this module should not be mixed with other code which forks and waits for
its own children (bare fork(), [Data::Tools::Process::ForkPool](https://metacpan.org/pod/Data%3A%3ATools%3A%3AProcess%3A%3AForkPool)): it may
reap their children. If a child started by this module is reaped by other
code (or `$SIG{ 'CHLD' }` is 'IGNORE'), it is never removed from the forks
count: waiting returns only on timeout or when the process has no children
left, and forks\_start\_one() keeps returning '0E0' once such entries fill
$max. forks\_reset\_state() forgets them. system(), qx// and piped open() are
safe, they wait only for their own child.
- By default forks\_start\_one() waits for a free slot without timeout, so it
may block for long if the child processes do not exit. To get control back
for a while, set a timeout with forks\_set\_start\_wait\_to(). Then
forks\_start\_one() returns `'0E0'` when the timeout is reached and the job
must be retried:

        forks_set_start_wait_to( 4 );
        while( 1 )
          {
          my $fr = forks_start_one( 'worker', 4, \&do_work );
          last if $fr ne '0E0'; # started
          # timeout reached (or fork error occurred), job not started
          do_other_work();
          }

# SEE ALSO

[Parallel::ForkManager](https://metacpan.org/pod/Parallel%3A%3AForkManager), [fork(2)](http://man.he.net/man2/fork), [waitpid(2)](http://man.he.net/man2/waitpid), [POSIX](https://metacpan.org/pod/POSIX)

# AUTHOR

    Vladi Belperchinov-Shabanski "Cade"
          <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
    http://cade.noxrun.com/

# COPYRIGHT AND LICENSE

Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"

This program is free software; you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the
Free Software Foundation; either version 2 of the License, or (at your
option) any later version.
# NAME

Data::Tools::Process::ForkPool - pools of forked processes with messaging

# SYNOPSIS

    use Data::Tools::Process::ForkPool;
    use Net::Tools::Socket::Err; # $SOCK_ERR, SOCK_E_* in the worker
    use Time::HiRes qw( sleep );

    # keep 2..16 workers, grow by 2 when all busy, wait up to 1 second
    fpool_set_policy( 'WORKERS', MIN => 2, MAX => 16, STEP => 2, WAIT => 1 );

    # supervisor main loop
    while( ! $STOP )
      {
      # read states and messages (waits up to 1 second for one),
      # reap exited, fork new ones, @worker_args are passed to worker()
      my $cc = fpool_manage( 'WORKERS', \&worker, @worker_args );
      # $cc is changes count, messages + exits + new forks

      for my $pid ( @pids_of_interest )
        {
        while( defined( my $msg = fpool_recv_from( 'WORKERS', $pid ) ) )
          {
          # one message from $pid in $msg, may be "0", check defined
          }
        # undef: no more messages, or $pid is gone if ! fpool_pid( 'WORKERS', $pid )
        }
      }
    fpool_stop_all( 'WORKERS' );
    fpool_wait_all( 'WORKERS', 5 ); # wait up to 5 seconds for all to exit

    # forked worker
    sub worker
    {
      $SIG{ 'TERM' } = 'DEFAULT';
      fpool_iam_idle();
      while( 1 )
        {
        my $job = fpool_recv_super();
        if( ! defined $job )
          {
          return 0 if $SOCK_ERR == SOCK_E_EOF; # supervisor gone
          sleep( 0.1 ); # nothing yet
          next;
          }
        fpool_iam_busy();
        fpool_send_super( "done: $job" );
        fpool_iam_idle();
        }
    }

# DESCRIPTION

A fork pool is a named set of forked processes running the same sub. The
supervisor keeps the pool between a minimum and a maximum count and grows
it when all forked processes report busy. Each forked process is connected
to the supervisor by its own [Net::Tools::Socket::Pair](https://metacpan.org/pod/Net%3A%3ATools%3A%3ASocket%3A%3APair) socket, used for
messages both ways and for the busy/idle state.

Pool names are case insensitive (upper cased). There may be many pools in
one supervisor, and a forked process may run its own (nested) pools.

All forked processes of a pool are placed in the pool's own process group,
which is used to reap and signal them. See the NOTES below and at the top
of the module source for the rules this implies (no setpgrp() or setsid()
in forked processes, no other fork()/wait() code in the supervisor, no
$SIG{ 'CHLD' } = 'IGNORE', signals are not propagated, etc.).

All functions are exported by default. Functions return undef on errors
like an unknown pool or pid. They do not set or clear `$SOCK_ERR`; it is
set only by the [Net::Tools::Socket::Pair](https://metacpan.org/pod/Net%3A%3ATools%3A%3ASocket%3A%3APair) calls they make, so check it
only after a socket call result (0 or undef from send/recv).

# MESSAGES

Messages are byte strings up to `$Net::Tools::Socket::Pair::MSG_MAX`
(128 KiB) long, sent and received whole. Data structures must be
serialized first. The messages "STATE:\*" and "STATE:-" are reserved for
fpool\_iam\_busy() and fpool\_iam\_idle().

Messages from forked processes are read by fpool\_update\_state() (called by
fpool\_manage()) into a per-process queue, from which fpool\_recv\_from()
returns them. Messages to forked processes are read directly by
fpool\_recv\_super().

$Data::Tools::Process::ForkPool::MSG\_QUEUE\_MAX limits each queue, 0 (the
default) means no limit. When a queue is full, its oldest messages are
discarded.

$Data::Tools::Process::ForkPool::MSG\_SINGLE\_LOOP\_MAX (default 32) is the
most messages fpool\_update\_state() reads from one forked process per call,
the rest are read on the next calls. It keeps a single forked process which
sends many messages from holding up the whole pool. It must be 1 or more,
with 0 no messages are read at all.

# SUPERVISOR FUNCTIONS

## fpool\_set\_policy( $pool, NAME => $value, ... )

## fpool\_set\_policy( $pool, \[ $min, $max, $step, $wait \] )

Sets how fpool\_manage() keeps the pool, creates the pool if needed. Must be
called before fpool\_manage(), it may be called again any time to change
the policy. Takes either named values (names are case insensitive, missing
ones get their defaults) or an array reference with the values in this
order (missing or undef ones get their defaults):

    MIN   processes to keep, default 0 (also when negative)
    MAX   processes to grow up to, default MIN (also when less than MIN)
    STEP  processes to fork at once, default int( MAX / 10 ) + 1 (also
          when less than 1)
    WAIT  seconds fpool_manage() waits for messages, or for exits when no
          socket is left to poll, fractions allowed, 0 does not wait,
          default 1 (also when negative)

    fpool_set_policy( 'WORKERS', MIN => 4, MAX => 64, STEP => 4, WAIT => 4 );
    fpool_set_policy( 'WORKERS', [ 4, 64, 4, 4 ] );

Returns 1, or undef (the policy is not changed) for an odd count of named
values, an unknown name or anything after the array reference. Unknown
names are errors, so a plain list given instead of an array reference is
not taken as names. Array elements after the 4th are ignored.

The pool policy is removed with the pool (fpool\_discard()).

## fpool\_manage( $pool, \\&sub, @args )

Reads states and messages (fpool\_update\_state()), waiting up to the policy
WAIT seconds for one, reaps exited processes (fpool\_wait\_all()) and then
forks new processes running `\&sub->( @args )`:

    * up to MIN, at least STEP at a time
    * STEP more, if all processes are busy and the count is below MAX

The count may overshoot MAX by up to STEP - 1.

Should be called repeatedly from the supervisor's main loop. While any
process socket is still polled, it waits up to WAIT for a message: any
message, busy/idle state change or closed socket (a process exiting) ends
the wait at once. Then already exited processes are reaped without
waiting. When no socket is left to poll (all processes closed their
sockets), it does not poll but waits up to WAIT for processes to exit
(fpool\_wait\_all() with a negative timeout), returning after the first
reap, which is checked once per second. So with processes in the pool the
main loop needs no extra sleep. With WAIT 0 it does not wait and the main
loop must pace itself: sleep when it returns 0 (no messages, no exits and
no new processes).

A process may close its socket a moment before it can be reaped (END
blocks, destructors). While other sockets are still polled, such a process
is reaped and replaced on a later call, after up to WAIT. It is counted
busy until reaped.

When the pool has no processes (MAX 0 or failed forks) it does not wait at
all, the main loop must pace itself then.

Returns the count of changes: received messages, reaped processes and new
processes together, or undef if \\&sub is not a code reference or the pool
has no policy (see fpool\_set\_policy()).

Not compatible with 1.63 and earlier, which took $min, $max and $step as
arguments after \\&sub and did not wait.

## fpool\_fork\_one( $pool, \\&sub, @args )

Forks one process in the pool, creates the pool if needed. Returns the new
pid in the supervisor, undef on error. Use it instead of fpool\_manage() for
an own growing policy (no fpool\_set\_policy() needed), with fpool\_wait\_one(),
fpool\_update\_state(), fpool\_count() and fpool\_busy\_count().

The forked process never returns from it: it runs `\&sub->( @args )`
and exits with its return value. If \\&sub dies, the error is printed to
STDERR and it exits with 255. exit() runs END blocks and destructors in the
forked process too.

## fpool\_wait\_all( $pool, $timeout )

Reaps all already exited processes of the pool. Without $timeout (or with
0) it does not block. With positive $timeout (seconds) it also waits for
the rest to exit, checking once per second, and returns as soon as the pool
is empty or the timeout expires. With negative $timeout it waits up to
abs( $timeout ) seconds for any process to exit, checking once per second,
and returns after the first check which reaped one or more processes (all
already exited ones are reaped then). Returns the count of reaped
processes, undef if none were reaped or there is no such pool. Unread
messages of a reaped process are discarded.

## fpool\_wait\_one( $pool )

Reaps one already exited process of the pool, does not block. Returns its
pid, or in list context ( $pid, $exit\_code, $signal, $status ), where
$status is the raw wait status ($?, with the core dump flag). Returns undef
(empty list) if none exited or there is no such pool.

## fpool\_discard( $pool, $immediate )

Removes the pool and releases its resources (sockets, poll set). It does
not stop the pool's processes, stop them first (fpool\_stop\_all()). Without
$immediate (or with 0) it first waits for all pool processes to exit and
reaps them, checking once per second, it blocks until the pool is empty.
With non-zero $immediate the pool is removed at once: processes still in
it are never reaped by the pool (they stay zombies after they exit) and
their sockets are closed. Returns 1, or undef if there is no such pool.

## fpool\_update\_state( $pool, $timeout )

Waits up to $timeout seconds (fractions allowed, 0 or missing does not
wait) until a forked process sends a message or closes its socket (exits),
then reads pending messages, up to $MSG\_SINGLE\_LOOP\_MAX (32) per process per
call, the rest are read on the next calls. A closed socket is no longer
polled, it is closed when the process is reaped. A process which closed its
socket is counted busy until it is reaped: its state is unknown, and it is
expected to be working on something rather than idle. "STATE:\*" and "STATE:-"
update the busy state of the process and its last state time (see
fpool\_stats()), other messages are queued for fpool\_recv\_from(). A negative
$timeout waits without limit. Returns the count of messages received from
all forked processes of the pool, state ones included: 0 or more (0 when
none was received or the pool has not forked yet), or undef if there is no
such pool or on any error. Use fpool\_busy\_count() for the busy count.

## fpool\_count( $pool ) / fpool\_busy\_count( $pool )

fpool\_count() returns the count of processes in the pool, as of the last
fork or reap. fpool\_busy\_count() returns how many of them are busy, as of
the last fpool\_update\_state() (a reaped busy process is subtracted at
once). Both return 0 for a pool without processes, undef if there is no
such pool.

## fpool\_pids( $pool )

Returns the list of pids of the processes in the pool, in no particular
order (it may differ between calls). In scalar context returns their count.
Returns an empty list (undef in scalar context) if there is no such pool.

The list is as of the last reap (fpool\_wait\_one(), fpool\_wait\_all() or
fpool\_manage()): it also holds processes which have already exited (or
closed their socket) but are not reaped yet.

## fpool\_pid( $pool, $pid )

Returns the fork time (time(), seconds) of the process $pid in the pool, or
undef if the pool does not have it (unknown pid or pool). A process stays
in the pool until it is reaped (fpool\_wait\_one(), fpool\_wait\_all() or
fpool\_manage()), so an exited but not yet reaped pid is still found. A
forked process which needs its own start time should save it as the first
thing in its sub.

## fpool\_stats( $pool )

Returns a text report: pool name, busy and process counts and the busy
state ('\*' busy, '-' idle) of each pid, with the local time of its last
state message (repeated states included) and how many seconds ago it was,
"never" if none came yet. undef if there is no such pool.

## fpool\_signal\_all( $pool, $signal )

Sends $signal ('TERM', 'HUP', 9, etc.) to all processes of the pool (its
process group). Returns the result of kill(), undef if there is no such
pool or it has no processes.

fpool\_stop\_all( $pool ) sends TERM, fpool\_kill\_all( $pool ) sends KILL.

## fpool\_send\_to( $pool, $pid, $data )

Sends message $data to the forked process $pid. Returns the
socketpair\_send() result: 1 sent, 0 not sent (queue full, etc.), undef
if the process closed its socket, or undef if there is no such pool or pid.

## fpool\_recv\_from( $pool, $pid )

Returns the next queued message from the forked process $pid, or undef if
the queue is empty or there is no such pool or pid. A message may be "0"
(empty messages cannot be sent), so check the result with defined().
Messages are queued only by fpool\_update\_state() (and fpool\_manage()). Not
compatible with 1.63 and earlier, which took a scalar reference as 3rd
argument and returned 1 or 0.

undef does not tell an empty queue from a process which is gone: the
queue of a reaped process is discarded with it. Use fpool\_pid( $pool, $pid )
to tell them apart, it returns undef once $pid is no longer in the pool.

# FORKED PROCESS FUNCTIONS

These work only in a process forked by fpool\_fork\_one() or fpool\_manage(),
elsewhere they return undef (fpool\_recv\_super() then sets $SOCK\_ERR to
SOCK\_E\_INVAL).

## fpool\_send\_super( $data )

Sends message $data to the supervisor. Returns the socketpair\_send()
result: 1 sent, 0 not sent, undef if the supervisor is gone. A supervisor
waiting in fpool\_manage() (or fpool\_update\_state() with a timeout) is woken
at once by any message, no signal is needed.

## $data = fpool\_recv\_super()

Returns the next message from the supervisor, or undef if there is none or
on any error. It does not block. A message may be "0", so check the result
with defined(). On undef, `$SOCK_ERR` ([Net::Tools::Socket::Err](https://metacpan.org/pod/Net%3A%3ATools%3A%3ASocket%3A%3AErr)) tells
why: SOCK\_E\_AGAIN nothing is waiting, SOCK\_E\_EOF the supervisor is gone,
SOCK\_E\_TOOBIG an oversized message was discarded, SOCK\_E\_INVAL not called
in a forked process. Not compatible with 1.63 and earlier, which took a
scalar reference and returned 1, 0 or undef.

## fpool\_iam\_busy() / fpool\_iam\_idle()

Report the busy or idle state to the supervisor, as seen by
fpool\_busy\_count() and used by fpool\_manage() to grow the pool.

Return the fpool\_send\_super() result: 1 sent, 0 not sent, undef if the
supervisor is gone. On 0 (the socket queue to the supervisor is full) the
state change is lost and the supervisor keeps the last state it read, so
the call should be repeated later, until it returns 1.

# NOTES

- Forked processes must not change their process group (setpgrp(), setsid(),
daemonizing), otherwise the pool never reaps or signals them.
- The pools should be the only means of forking in the supervisor. Other code
which calls wait() or waitpid( -1, ... ), and $SIG{ 'CHLD' } = 'IGNORE',
may reap the pool's processes behind its back. system(), qx// and piped
open() are safe.
- Signals are not propagated to the pools. The supervisor must catch the
signals it cares about and call fpool\_signal\_all(), fpool\_stop\_all() or
fpool\_kill\_all() for each pool. Forked processes inherit the supervisor's
%SIG and should set their own handlers first.
- If the supervisor dies without stopping the pools, forked processes keep
running. They see it as undef from fpool\_recv\_super() with `$SOCK_ERR`
SOCK\_E\_EOF or as a getppid() change.
- Messages sent by a forked process right before it exits may be lost when
it is reaped. A process which must deliver a result should wait for an
acknowledge from the supervisor before it returns.
- Inherited DBI handles should have AutoInactiveDestroy set, END blocks meant
for the supervisor only should check $$.
- Works on Linux only, see [Net::Tools::Socket::Pair](https://metacpan.org/pod/Net%3A%3ATools%3A%3ASocket%3A%3APair).

# SEE ALSO

[Net::Tools::Socket::Pair](https://metacpan.org/pod/Net%3A%3ATools%3A%3ASocket%3A%3APair), [Net::Tools::Socket::Err](https://metacpan.org/pod/Net%3A%3ATools%3A%3ASocket%3A%3AErr),
[Data::Tools::Process::Forks](https://metacpan.org/pod/Data%3A%3ATools%3A%3AProcess%3A%3AForks)

# AUTHOR

    Vladi Belperchinov-Shabanski "Cade"
          <cade@noxrun.com>
    http://cade.noxrun.com/

# COPYRIGHT AND LICENSE

Copyright (c) 2026 Vladi Belperchinov-Shabanski "Cade"

This program is free software; you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the
Free Software Foundation; either version 2 of the License, or (at your
option) any later version.
