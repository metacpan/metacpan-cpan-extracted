package Proc::ShellSpawn;
BEGIN { *ProcSS:: = \*Proc::ShellSpawn:: }   # JU3 (post-0.12, the user, 2026-11-15): the alias by which Large and Builtins call this module
# Runs Proc::ShellSubset parse trees with posix_spawn(3), in the simplest scenario:
# this module is the only code that starts child processes, and it owns
# SIGCHLD while it runs.  No fork in Perl: compound commands, pipelines of
# them, subshells, $( ), loops and background chains run in this process as
# continuations driven by one event loop.  This is the shell layer only: the
# loop and the starting of children are Proc::Spawner's, the ends and the
# process nodes (with the continuation each runs when it ends) Proc::Spawner::Graph's.
# Aim: what dash and bash do alike (the parsers reject what they do differently); where the two differ only at
# run time, as dash does (rule A5, doc/large-subset/large-subset-spec.md).  Every program started is a child of this
# Perl process, never a grandchild.
# POSIX.1-2024 marks (D7): [XCU 2.9.1.4] specified, done; [XCU x unspec: RULE], [... impl-def: RULE] open, RULE decides; [not POSIX: who] extension; [≠POSIX x] departs.
# What is known of the conformance, and each setting's POSIX line: README.md, "POSIX conformance"; the POD at the end.
#
# Process-wide state flipped for a while, so bullet-proof only in non-threaded execution: Perl's umask,
# set to the shell's while a redirection's file is opened (open_end); SIGINT, SIGQUIT and SIGPIPE,
# ignored while run() runs (ignoring_int); traps, set in %SIG while run() runs and put back after it
# (Proc::ShellSpawn::Large, b_trap); SIGCHLD between run() calls while background jobs remain (idle, K3);
# and Proc::Spawner's own (umask in start, SIGCHLD in wait_until).
use strict; use warnings; use feature 'current_sub';
use POSIX ();
use File::Glob ();
use Cwd ();
use Proc::Spawner;
use Proc::Spawner::Graph;
use Scalar::Util qw(weaken);

our $VERSION = '0.16';
our $TRACE; *TRACE = \$Proc::Spawner::TRACE;   # undef, or a code ref given one line per fd or process operation
our %PARSE = map +($_ => 1), qw(assign param_ops if while for case read empty);   # options for Proc::ShellSubset and
                                                                                  # Proc::ShellSubset::Large
  # (empty, post4-0.04: a string with no command, or only comments, runs as nothing, status 0, as in both shells; also eval '') [XCU sh EXIT STATUS 0]
# The parser for run(STRING): run(STRING, parser => CODE), CODE->(TEXT) returning a tree or an error hash.
# Default (EXPERIMENTAL, awaiting approval):
# the largest of Proc::ShellSubset::Large, Proc::ShellSubset, Proc::ShellSubset::Small that the
# caller has loaded; if none is, Proc::ShellSubset is loaded.  The executor itself loads no parser otherwise.
sub default_parser {
  defined &Proc::ShellSubset::Large::parse ? sub { Proc::ShellSubset::Large::parse($_[0], %PARSE, @_[1 .. $#_]) }
  : defined &Proc::ShellSubset::parse ? sub { Proc::ShellSubset::parse($_[0], %PARSE) }
  : defined &Proc::ShellSubset::Small::parse ? \&Proc::ShellSubset::Small::parse
  : do { require Proc::ShellSubset; sub { Proc::ShellSubset::parse($_[0], %PARSE) } } }
our $NAME = 'sh';           # prefix of error messages, as sh's "$0"
# EXPERIMENTAL (item N9): with TRACE=dot, one Graphviz picture per event (a start, an exit, an end
# closed) as trace-001.dot, ... in the directory TRACE_DIR (default: the current one).
our $DOT = ($ENV{TRACE} // '') eq 'dot' ? $ENV{TRACE_DIR} // '.' : undef;

sub tr_ { $TRACE->(join '', @_) if $TRACE }
our $G = Proc::Spawner::Graph->new(dot => $DOT);   # our children and our own reads and writes, now

# ------------------------------------------------------------------ extension points (EXPERIMENTAL, awaiting approval)
# Handlers are named by fully qualified sub names, resolved (and their module loaded) at first use:
#   a command node { ext => NAME, ... }, or one with a key of %KIND:  NAME->(CONTEXT, NODE, TAIL, K)
#   a command name in %CMD (or the shell's own table, for functions):  NAME->(CONTEXT, ARGV, ENV, K, DATA)
#   a Part [ext => NAME, ...] of a Word:                                  NAME->(CONTEXT, PART, K) with K->(TEXT)
# Each calls K exactly once (or ends the shell with leave), maybe later, and never waits (D2).
our %KIND = map +($_ => "Proc::ShellSpawn::Large::x_$_"), qw(func export readonly local exec);
our %CMD = (':' => ['Proc::ShellSpawn::b_colon'], exit => ['Proc::ShellSpawn::b_exit'], read => ['Proc::ShellSpawn::b_read'],
            (map +($_ => ['Proc::ShellSpawn::b_break']), qw(break continue)),   # (JU2, post-0.12: a function each)
            (map +($_ => ["Proc::ShellSpawn::Large::b_$_"]),
              qw(return shift set eval trap wait umask command getopts unset kill pwd)),
            '.' => ['Proc::ShellSpawn::Large::b_dot'], (map +($_ => ['Proc::ShellSpawn::Large::b_test']), '[', 'test'));   # [≠POSIX XCU 2.9.1.4 1.e: pwd, test, [ with IP1, test's < > always: no PATH search; A28]
our $ONBUILTIN;   # undef, or a code ref called (HANDLER, [ARGV], {SETTINGS}) for each command where no program runs: before a
                 # builtin or function runs (cd: x_cd; export, readonly, local: x_NAME, after), a command not found ('not found',
                 # 'denied'), settings alone (x_set, ARGV empty, after)
our %A4;   # builtins left to sh: A4 (status 248) when one is named at run time [XCU 2.9.1.4 1.b unspec: A4]
# B2 of "Shell Corpus Gaps": the tables of command names, searched in order; a module adds its own with
# unshift @Proc::ShellSpawn::CMDS, \%MINE (Proc::ShellSpawn::Builtins does).  %A4 stays last.
our @CMDS = (\%CMD, \%A4);
sub cmd_of { my $n = shift; for (@CMDS) { return $_->{$n} if exists $_->{$n} } undef }
sub a4 { $A4{$_} //= ['Proc::ShellSpawn::Large::b_unsupported'] for keys %Proc::ShellSubset::BI }
our $SIGNALLED;   # after run(): the signal of 'kill ... $$' that ended the string, if any
our %TRAPSAVE;   # signals the trap builtin changed during run(), with their old settings
our %SPECIAL = map +($_ => 1), qw(: break continue . eval exec exit export readonly return set shift times trap unset);   # [XCU 2.15]
BEGIN { *handler = \&Proc::Spawner::Graph::handler }
sub done { my ($k, $st) = @_; sub { $k->($st) } }   # "then finish with status $st": for a call that takes what to do next
sub fail {   # stop this shell with $st, after the message $text if given [XCU 2.8.1]
  my ($c, $st, $text) = @_; defined $text ? msg($c, $text, sub { leave($c, $st) }) : defer(\&leave, $c, $st); return }

# ------------------------------------------------------------------ ends
# The ends (Proc::Spawner::Graph) are what a context maps its fds to; each context holds the ends of
# its map, and the last release closes one.
sub own_fd { $G->parent_end(shift) }
sub is_open { my $d = POSIX::dup($_[0]) // return 0; POSIX::close($d); 1 }   # without touching its flags
sub visible {   # open and not close-on-exec: an fd sh would have inherited (not ours, nor the caller's handles)
  Proc::Spawner::__fd_cloexec(shift) == 0 }   # fcntl F_GETFD (until 0.05: /proc/self/fdinfo, Linux only; RT #182479)
sub new_pipe { $G->new_pipe }

# ------------------------------------------------------------------ paths
# POSIX, and Windows (post-0.10): there a path is absolute with a drive (C:/x, C:\x) or as a UNC name (//server/share);
# /x is the current drive's root; \ separates as / does; PATH is split at $Config{path_sep} (;, Proc::Spawner::path_split)
# and a command is looked up with the extensions of PATHEXT first; /dev/null is NUL.  The shell's own directory keeps
# Perl's form (C:/x/y).
our $WIN = $Proc::Spawner::WIN;
my $SEP = $WIN ? qr{[/\\]+} : qr{/+};
sub is_abs { $WIN ? $_[0] =~ m{^(?:[A-Za-z]:)?[/\\]} : $_[0] =~ m{^/} }
sub has_dir { $WIN ? $_[0] =~ m{[/\\]} : $_[0] =~ m{/} }   # a command name with a directory: no PATH lookup
sub path_in {   # PATH from the shell's directory
  my ($c, $p) = @_;
  return $p if $WIN ? $p =~ m{^[A-Za-z]:[/\\]|^[/\\]{2}} : $p =~ m{^/};
  return ($c->{sh}{cwd} =~ m{^([A-Za-z]:|[/\\]{2}[^/\\]+[/\\][^/\\]+)} ? $1 : '') . $p if $WIN && $p =~ m{^[/\\]};   # (the drive,
    # or the UNC share)
  "$c->{sh}{cwd}/$p" }
sub path_list { Proc::Spawner::path_split(@_) }   # a PATH value's directories (an empty one: the current directory, POSIX) [XBD 8.3 PATH]
sub win_home {   # ~user on Windows (post-0.10, the user's follow-up (b) to WS1): one's own name is %USERPROFILE%; another
  # is its sibling of that name, if that is a directory (profiles are usually siblings; not always: the registry's
  # ProfileList has the real ones, a domain profile may be user.DOMAIN); else undef (~user stays as written)
  my $n = shift; my $up = $ENV{USERPROFILE} // return; return if $n =~ /^\.\.?\z/;
  return $up if lc $n eq lc($ENV{USERNAME} // '');
  my $d = ($up =~ s{[^/\\]+[/\\]*\z}{}r) . $n; -d $d ? $d : undef }
sub os_path { my $p = shift; $WIN && $p eq '/dev/null' ? 'NUL' : $p }   # a redirection's file name, as the system has it
# files_eq(A, B): do the two names mean the same file?  The one place for this question (the user, 2026-11-14, JH3: the
# device and inode numbers are a legacy way to tell, and the uses are not to be tied to it): where the shell starts
# (start_pwd), and test -ef and pwd -L of Proc::ShellSpawn::Programs, which loads this module for it only then.  On the
# legacy systems: the same device and inode numbers.  Where stat gives no usable numbers for one of the two (an inode of
# 0, as Perl on Windows gave before 5.34): paths_eq.  On Windows (post-0.12, the user, 2026-11-16) the way Microsoft
# documents: both opened, and the volume's serial number with the 128-bit file ID compared (the 64-bit file index where
# that is not there; Proc::Spawner::__win_same_file), the names made absolute first (Perl's directory, which a
# pseudo-process does not share with the process); only if that cannot tell, the rest.  False if either does not exist.
sub files_eq {
  my @a = stat $_[0] or return ''; my @b = stat $_[1] or return '';
  if ($WIN && defined &Proc::Spawner::__win_same_file) {
    require File::Spec; my $here = Cwd::getcwd();
    my $r = Proc::Spawner::__win_same_file(map File::Spec->rel2abs($_, $here), @_[0, 1]);
    return $r ? 1 : '' if defined $r }
  $a[1] && $b[1] ? $a[0] == $b[0] && $a[1] == $b[1] : paths_eq(@_) }
sub paths_eq {   # the same path once symbolic links, '.' and '..' are resolved (Windows: without regard to case); two
  my ($x, $y) = map Cwd::realpath($_), @_[0, 1];   # hard links to one file are not found the same this way
  defined $x && defined $y && ($WIN ? lc $x eq lc $y : $x eq $y) }

sub open_end {  # an end on a file, or undef with $!
  my ($c, $name, $op) = @_;
  my $path = path_in($c, os_path($name));
  my $clob = $op eq '>' && $c->{sh}{opt}{C};   # set -C: a regular file there (a link to one too) fails; none: created with O_EXCL,
  return $! = POSIX::EEXIST(), undef if $clob && -f $path;   # so the check and the creation are one step (D7: until then -f,
  my $mode = !$clob ? $Proc::Spawner::Graph::OPEN{$op}       # then created as > does); another file (or one stat did not see,
    : POSIX::O_WRONLY() | (-e _ ? 0 : POSIX::O_CREAT() | POSIX::O_EXCL());   # as NUL may be): opened, not created nor truncated,
  my $um = umask $c->{sh}{umask};                            # and refused if a regular file took its place meanwhile (as dash);
  my $ok = sysopen my $fh, $path, $mode, 0666; my $err = $!;   # a symbolic link to nothing: EEXIST [XCU 2.7.2]
  if (!$ok && $clob && $err == POSIX::EEXIST() && $mode & POSIX::O_CREAT()) { $ok = sysopen $fh, $path, $mode = POSIX::O_WRONLY() }
  umask $um;
  $! = $err, return unless $ok;
  close($fh), $! = POSIX::EEXIST(), return if $clob && !($mode & POSIX::O_CREAT()) && -f $fh;
  $G->file_end($fh, $op, $name) }

# ------------------------------------------------------------------ contexts
# A context: what the commands run in it get.
#   map   => { CHILD_FD => end, or undef for closed }; fds not listed are ours, inherited as they are
#   sh    => the shell state: vars, exp(orted names), cwd, q ($?), bang ($!), qsub
#   loops => [ { brk => K, cont => K, scope => [contexts] }, ... ] of the enclosing loops
#   shell => { exit => K, scope => [contexts] } for exit
#   held  => 1 if this context holds its map's ends; released by release_ctx, once
my %LIVE;   # each shell (context) not ended yet, weakly: a job's shell is released once its last process has started
sub derive {    # a context with its own map, which it holds
  my ($c, $map, %o) = @_;
  my $d = { %$c, map => $map, held => 1, released => 0, root => !!$o{shell}, late => 0 };
  if (my $k = $o{shell}) {   # a new shell: copies of the state; exit and loops start afresh;
    my $sh = $c->{sh};        # leaving it releases every context made in it [XCU 2.13]
    $d->{sh} = { %$sh, main => $sh->{main} // $sh, vars => { %{$sh->{vars}} }, exp => { %{$sh->{exp}} }, args => [@{$sh->{args}}],
                 opt => { %{$sh->{opt}} }, cmd => { %{$sh->{cmd}} }, ro => { %{$sh->{ro}} }, jobl => [], hash => undef,
                 ljobs => $o{jobs} ? [@{$sh->{ljobs} // []}, @{$sh->{jobl}}] : [],   # jobs listed in a pipeline or $( ) (rule E)
                 pend => [], twait => [], tbusy => 0,   # the caught signals belong to the shell whose trap caught them (X19)
                 trap => { map +($_ => ''), grep $sh->{trap}{$_} eq '', keys %{$sh->{trap}} } };   # sh: only ignored traps stay [XCU 2.13; trap]
    $d->{sh}{hash} = path_hash($d->{sh}, $sh->{hash});   # its own remembered paths, as they are now (H)
    my $scope = [];
    $d->{loops} = []; delete @$d{qw(frame cond trapq)};   # (trapq: an exit in it ends no trap action [XCU exit])
    $d->{shell} = { scope => $scope, exit => shell_exit($d, $scope, $k) };
    weaken($LIVE{$d} = $d) }   # (for the wait at exit, K5)
  hold($_) for values %$map;
  push @{ @{$d->{loops}} ? $d->{loops}[-1]{scope} : $d->{shell}{scope} }, $d;
  $d }
sub leave { my ($c, $st) = @_; drop_loops(@{$c->{loops}}); $c->{shell}{exit}->($st) }   # exit
sub drop_loops {   # loops left for good without their end (exit, return, break N or continue N from inside them): their
  # contexts released, and the cycles through their break and continue broken (X102: else each stayed in memory)
  for my $r (@_) { release_all($r->{scope}); delete @$r{qw(brk cont)} } }
sub shell_exit {   # the end of a shell: its EXIT trap first (once; an exit inside the trap ends it there) [XCU exit; new EXIT trap: unspec, as both]
  my ($c, $scope, $k) = @_; my $id = "$c"; weaken($c); my $state = 0;
  sub { my $st = shift;
    return if $state == 2;
    my $a = $state == 0 && $c && delete $c->{sh}{trap}{EXIT};
    if (defined $a && $a ne '' and ref(my $t = $c->{sh}{parse}->($a, nolineno => 1)) eq 'ARRAY') {
      $state = 1; my $tc = { %$c, loops => [], held => 0, cond => undef, frame => undef, trapq => $st };   # (b_exit) [XCU exit]
      return x_list($tc, $t, undef, sub { return if $state == 2; $state = 2; delete $LIVE{$id}; late($c); release_all($scope); $k->($st) }) }
    $state = 2; delete $LIVE{$id}; late($c); release_all($scope); $k->($st) } }
sub late { my $c = shift; release_ctx($c) if $c && $c->{late} }   # the release a trap postponed (the trap is gone by now)
sub release_ctx {
  my $c = shift; return if !$c->{held} or $c->{released};
  return $c->{late} = 1 if $c->{root} && ($c->{sh}{trap}{EXIT} // '') ne '';   # its EXIT trap still needs them (L5) [XCU trap: EXIT's environment]
  $c->{released} = 1; release($_) for values %{$c->{map}} }
sub release_all { for my $s (@_) { release_ctx($_) for @$s; @$s = () } }   # also breaks the cycles through the scopes

# ------------------------------------------------------------------ the loop and the graph
# Proc::Spawner runs the loop; every continuation runs from its queue, one at a time, and never waits.
# Our children and our own reads and writes are nodes of the graph $G (Proc::Spawner::Graph); a
# child's node carries its continuation as on_exit ['Proc::ShellSpawn::resume', K].
BEGIN { *defer = \&Proc::Spawner::defer; *hold = \&Proc::Spawner::Graph::hold; *release = \&Proc::Spawner::Graph::release }
sub loop_until { Proc::Spawner::wait_until(@_) }
sub on_read { my ($e, $n, $cb) = @_; $G->perl_read($e, $n, sub { $cb->($_[1]) }) }   # one read of end $e: $cb->(BYTES),
                                                                                     # or undef at end of file
sub on_write { my ($e, $bytes, $cb) = @_; $G->perl_write($e, $bytes, $cb) }   # Perl writes BYTES to end $e without blocking

sub status_of {   # a wait status as sh's $?
  my $w = shift;
  $w & 127 ? 128 + ($w & 127) : $w >> 8 }   # (by hand: Windows' POSIX has no WIFSIGNALED; Perl's $? is the same there) [XCU 2.8.2 impl-def: as both]

# Background jobs left running when run() returns go on between calls too (idle, below); at exit we finish them.
my %JOBS;
# As Perl's system: SIGINT and SIGQUIT are ignored here while commands run (a foreground child gets
# them back by sigdefault; a background child keeps them ignored, as POSIX asks of an asynchronous list). [XCU 2.12]
sub ignoring_int { local @SIG{qw(INT QUIT PIPE)} = ('IGNORE') x 3; $_[0]->() }   # PIPE: a here-document's reader may go away
sub wait_all { idle(0); ignoring_int(sub { loop_until(sub { !%JOBS }) }) if %JOBS }
# At exit (post-0.12, K5, the user, 2026-11-15: "as shell"): the shells leave their background jobs running.  ShellSpawn
# starts every command of a job itself (no fork: a job's next command is started here when the one before ends), so
# it waits while it has anything left to do for a job: a command still to start, a read or write of its own, a call
# queued; then it exits, leaving the processes running, as the shells do.  PROC_SHELLSPAWN_END, or $END_WAIT at run
# time (a stopgap until such choices are arguments of the API): MODE[:SECONDS], MODE shell (the default), all (wait
# until every job has ended: before post-0.12), none (exit at once: the jobs' commands not yet started never start);
# SECONDS: wait at most that long (then as none).
# POSIX (XCU 2.9.3.1: with no further commands, "the shell shall not wait for the subshell to terminate before exiting"):
# shell departs only in timing (the exit waits until each job's last command has started; the jobs' output is the same);
# all departs (it waits until every job has ended); none, and any MODE once its SECONDS are up, depart (commands of a
# job not yet started never run).
our $END_WAIT = $ENV{PROC_SHELLSPAWN_END} // 'shell';
sub end_wait_mode { my ($m, $s) = ($_[0] // '') =~ /\A(shell|all|none)?(?::(\d+(?:\.\d*)?))?\z/ or return; ($m // 'shell', $s) }
(end_wait_mode($END_WAIT))[0] // do { my $v = $END_WAIT; $END_WAIT = 'shell';   # (so that END does not complain again)
  die "PROC_SHELLSPAWN_END: '$v' is not MODE[:SECONDS], MODE one of shell, all, none\n" };
sub settled { !grep(defined && !$_->{released}, values %LIVE) && !%{$G->{io}} && !Proc::Spawner::loop()->queued }
sub end_wait {
  my ($mode, $secs) = end_wait_mode($END_WAIT);
  $mode //= 'shell', warn "Proc::ShellSpawn: \$END_WAIT '$END_WAIT' is not MODE[:SECONDS]; shell taken\n" unless defined $mode;
  return if !%JOBS or $mode eq 'none';
  idle(0); ignoring_int(sub { Proc::Spawner::wait_until($mode eq 'all' ? sub { !%JOBS } : sub { !%JOBS || settled() }, $secs) }) }
END { local $?; end_wait() }
# Between run() calls (K3, the user's choice B, post-0.04): while background jobs remain, a deferred SIGCHLD
# handler moves them on when a child ends, whatever Perl is doing (a chain's next command starts at once).
# Its cost, documented: the program's own sleep and select return early when a child ends, and the
# program's own $SIG{CHLD} is called by ours (a CODE handler; set afterwards, it replaces ours).
our $RUNNING = 0;   # inside run(): the loop there does it
my ($IDLE_ON, $IDLE_OLD);
sub idle_pass {
  return if $RUNNING || !%JOBS;
  ignoring_int(\&Proc::Spawner::poll);
  idle(0) unless %JOBS }
sub idle {   # 1: install the handler (if jobs remain), 0: put the previous one back
  my $on = shift;
  return if $WIN;   # (no SIGCHLD there: background jobs move on at the next run, wait or poll)
  if ($on && %JOBS && !$IDLE_ON) {
    $IDLE_OLD = POSIX::SigAction->new;
    my $a = POSIX::SigAction->new(sub { local ($?, $!);   # (X55: the program's $? and $! stay as they were)
                                    idle_pass(); my $h = $IDLE_OLD && $IDLE_OLD->{HANDLER}; $h->(@_) if ref $h eq 'CODE' },
                                  POSIX::SigSet->new, POSIX::SA_RESTART());
    $a->safe(1);   # deferred: runs between Perl operations, never inside the signal (S2)
    POSIX::sigaction(POSIX::SIGCHLD(), $a, $IDLE_OLD) and $IDLE_ON = 1 }
  elsif (!$on && $IDLE_ON) { POSIX::sigaction(POSIX::SIGCHLD(), $IDLE_OLD); $IDLE_ON = 0 } }

# ------------------------------------------------------------------ spawning
# Signals ignored when we were loaded stay ignored in children, as sh keeps the ones ignored on entry. [XCU 2.12]
# SIGFPE as Perl's own exec would pass it: Perl may ignore it for itself at startup, and puts back
# the disposition it found then (PERL_FPU_PRE_EXEC, PL_sigfpe_saved; fpe_at_exec() reads it).
my $FPE = Proc::Spawner::fpe_at_exec();
our %IGN0 = map +($_ => 1), grep +($SIG{$_} // '') eq 'IGNORE' && ($_ ne 'FPE' || $FPE == 1), keys %SIG;

sub put {   # Perl writes $t to the context's fd $fd, then $then->(); never waits (L10).  Callers go on only
  # in $then, so nothing started later overtakes the text.
  my ($c, $fd, $t, $then) = @_; $then //= sub {};
  my $e = $c->{map}{$fd};
  $e ? do { hold($e); on_write($e, $t, sub { release($e); $then->() }) } : defer($then); return }
sub msg { my ($c, $text, $then) = @_; put($c, 2, "$NAME: $text\n", $then) }   # an error message, to fd 2 [XCU 2.8.1]
sub write_fd {   # as put, then $k->(ERRNO or undef): EBADF when the fd is closed (and there is something to write).  X89
  # (post-0.14): what the end takes at once is written at once (Proc::Spawner::Graph's perl_write_now), and $k is then
  # called at once; only the rest goes through the loop.  For a caller that runs its steps in loop_async (inproc).
  my ($c, $fd, $t, $k) = @_; my $e = $c->{map}{$fd};
  return $k->(undef) if $t eq ''; return $k->(POSIX::EBADF()) unless $e;
  my $n = $G->perl_write_now($e, $t); return $k->($! + 0) unless defined $n;
  return $k->(undef) if $n == length $t; substr($t, 0, $n, '') if $n;
  hold($e); on_write($e, $t, sub { my $err = $! + 0; release($e); $k->($err || undef) }); return }

# Programs run inside this process (Proc::ShellSpawn::Programs, after coreutils 9.4), by name (X21).  Decision IP1 (the
# user, 2026-11-08: "when a well-debugged builtin is already present, use it.  (By default; Configurable.)"): echo
# printf test [ true false, and since post-0.10 pwd (b_pwd runs it as 'pwd -L', X23), on every platform;
# PROC_SHELLSPAWN_INPROC changes the default (none: the programs; names:
# only these; all), and %INPROC can be changed at run time.  A name with a '/' is always a program.
# POSIX: all departs: XCU 2.9.1.4 1.e runs a built-in only when the PATH search finds the directory it belongs to (else
# the program found, or 127); these run without a search, so PATH=/nowhere; echo hi prints hi, and an echo earlier on
# PATH is passed over (dash and bash too run their own whatever PATH holds); open, TODO A28.  none conforms (the program
# PATH finds), but for test's and ['s s1 < s2 and s1 > s2, which Large's b_test compares here whatever PATH holds.  A
# list: as all for the names listed, as none for the others.  (XCU 1.7 would let them be intrinsic, never looked up in
# PATH, as implementation-defined, though implementations "should not"; they are not: command -v writes PATH's path.)
our @INPROC = qw(echo printf test [ true false pwd);   # [≠POSIX XCU 2.9.1.4 1.e: no PATH search; IP1, A28; R-program]
our %INPROC = map +($_ => 1), map $_ eq 'all' ? @INPROC : $_ eq 'none' ? () : $_,
  split ' ', $ENV{PROC_SHELLSPAWN_INPROC} // 'all';
# Whose echo the in-process echo is (decision EC1, the user, 2026-11-09): coreutils (the default; it heeds POSIXLY_CORRECT),
# dash or bash (their builtins, which do not); $ECHO can be changed at run time.  The program echo (not in %INPROC) is not
# affected. [XCU echo impl-def: R-program, EC1]
# POSIX: coreutils, dash and bash all conform: they differ only where XCU echo makes the results implementation-defined
# (a first operand of '-' and one or more of e, E, n; a backslash in any operand).  None is XSI's echo (escapes always,
# -n written as a string), an option of POSIX that is not claimed here.
our $ECHO = $ENV{PROC_SHELLSPAWN_ECHO} || 'coreutils';
die "PROC_SHELLSPAWN_ECHO: '$ECHO' is none of coreutils, dash, bash\n" unless $ECHO =~ /\A(?:coreutils|dash|bash)\z/;

# sh as Perl with this module (post-0.10, SH1, the user's follow-up (c) to WS1: "Windows has no sh"): a command named sh
# (no directory) runs as $^X -MPARSER -MProc::ShellSpawn=sh -e0 -- ARGS, PARSER the largest parser loaded here (as
# default_parser), with this Perl's @INC; then sh_main below reads ARGS as sh does.  PROC_SHELLSPAWN_SH (or $SH at run
# time): auto (the default: so when the command's PATH has no sh), perl (always), program (never).  The text after -c is
# an argument: through the primitive system1 on Windows, Perl's own spawn drops a " from it,
# and splits it at blanks too if it has one (❰BUG❱ in
# Perl, doc/perl-win32-system-bugs.md, 1); not worked around.
# POSIX: program conforms.  auto departs only where POSIX gives an error: with no sh in @BIN or on PATH, XCU 2.9.1.4
# 1.e.ii says not found, 127, and Perl runs as sh instead (meant for Windows).  perl departs: Perl stands in for sh also
# when PATH has one, and takes only the parser's subset.
our $SH = $ENV{PROC_SHELLSPAWN_SH} || 'auto';
die "PROC_SHELLSPAWN_SH: '$SH' is none of auto, perl, program\n" unless $SH =~ /\A(?:auto|perl|program)\z/;
sub sh_argv {   # the argv of sh as Perl, or undef: run the program sh
  my ($c, $argv, $path) = @_;
  return if $argv->[0] ne 'sh' or $SH eq 'program' or $SH eq 'auto' && defined((find_cmd($c, 'sh', $path))[0]);
  my ($parser) = grep { no strict 'refs'; defined &{"${_}::parse"} }
    qw(Proc::ShellSubset::Large Proc::ShellSubset Proc::ShellSubset::Small);
  [$^X, (map "-I$_", grep !ref, @INC), '-M' . ($parser // 'Proc::ShellSubset'), '-MProc::ShellSpawn=sh', '-e0', '--',
   @$argv[1 .. $#$argv]] }
sub import {   # use Proc::ShellSpawn 'sh': run as sh with @ARGV, then exit (SH1); with no list, nothing
  my ($pkg, @w) = @_; return unless @w;
  die "Proc::ShellSpawn: only 'sh' can be imported\n" unless @w == 1 && $w[0] eq 'sh';
  exit sh_main(@ARGV) }
my %SH_O = (errexit => 'e', nounset => 'u', noglob => 'f', noclobber => 'C', allexport => 'a', notify => 'b',   # sh -o NAME:
  ignoreeof => 'ignoreeof', nolog => 'nolog', vi => '', emacs => '', history => '');   # the names set -o takes (Large's b_set)
sub sh_main {   # sh -c TEXT [NAME [ARGS]], sh FILE [ARGS], sh [-s] [ARGS] (the text from stdin): the exit status
  my @a = @_; my ($opt_c, $opt_s, $text, $name, %opt);
  my $bad = sub { print STDERR "sh: $_[0]\n"; 2 };
  my $a4 = sub { print STDERR "Proc::ShellSubset::Large: '$_[0]' is not supported\n"; 248 };   # A4, as unsupported() [not POSIX: A4]
  # -c, -s; the letters and -o NAME that set takes, and with + (D7): set's options this shell lacks (-h -m -n -v -x, -o
  # monitor, ...), -i, -o without a name: A4; any other: an error, status 2, as dash [XCU sh OPTIONS; 2.15 set]
  while (@a && $a[0] =~ /\A([-+])(.+)\z/s) {
    my ($sg, $f) = ($1, $2); shift @a; last if "$sg$f" eq '--';
    my $on = $sg eq '-';
    for my $l (split //, $f) {
      if ($l eq 'c' || $l eq 's') { $on or return $bad->("+$l: option not supported here (SH1)"); $l eq 'c' ? ($opt_c = 1) : ($opt_s = 1) }
      elsif ($l eq 'o') {
        @a or return $a4->("sh ${sg}o"); my $n = shift @a;
        exists $SH_O{$n} or return $n =~ /\A(?:monitor|noexec|pipefail|verbose|xtrace)\z/ ? $a4->("sh ${sg}o $n") : $bad->("Illegal option ${sg}o $n");
        length $SH_O{$n} and $on ? ($opt{$SH_O{$n}} = 1) : delete $opt{$SH_O{$n}} }
      elsif ($l =~ /\A[eufCab]\z/ || $l eq 'm' && !$on) { $on ? ($opt{$l} = 1) : delete $opt{$l} }
      elsif ($l =~ /\A[hmnvxi]\z/) { return $a4->("sh $sg$l") }
      else { return $bad->("$sg$l: option not supported here (SH1)") } } }
  if ($opt_c) { @a or return $bad->('-c requires an argument'); $text = shift @a; $name = shift @a }
  elsif (!$opt_s && @a) {   # a file not found: 127, as bash (D7; dash: 2); another error: 2, as dash [XCU sh EXIT STATUS 127; 1-125: A5]
    $name = shift @a;
    open my $f, '<', $name or do { my $nf = $!{ENOENT} || $!{ENOTDIR}; $bad->("0: cannot open $name: $!"); return $nf ? 127 : 2 };
    binmode $f; local $/; $text = <$f> // '' }   # (X114: nothing can be read, as from a directory: an empty text, status 0, as
                                                # dash and bash; it gave Perl's warnings for an undefined text)
  else { binmode STDIN; local $/; $text = <STDIN> // '' }
  local $NAME = $name // 'sh';
  my ($st, $err) = run($text, args => \@a, arg0 => $NAME, opt => \%opt);
  defined $st or print(STDERR "$NAME: outside the subset: $err->{error} at $err->{pos}\n"), return 255;   # (as t/try.pl)
  if (my $s = $SIGNALLED) { local $SIG{$s} = 'DEFAULT'; kill $s, $$; sleep 1 }   # die by it, as sh would
  $st }

# TEMPORARY WORKAROUND (post-0.10, BIN1; the user's follow-up (d) to WS1, "Replace them from %ENV (inventing suitable
# fallbacks)", marked temporary by the user, 2026-11-10): where cat, sort, grep and the like come from.  The directories
# in PROC_SHELLSPAWN_BIN (split as PATH; 'none': none, since Windows has no empty variables) are searched before PATH, on
# any platform.  Unset, on Windows: the first of Git for Windows' usr\bin (beside git.exe on PATH, or under
# %ProgramFiles%, %ProgramW6432%, %LOCALAPPDATA%\Programs), MSYS2's (%SystemDrive%\msys64\usr\bin) and Cygwin's
# (%SystemDrive%\cygwin64\bin) that has cat.exe; elsewhere none.  Also on Windows, a program of the system's own (under
# %SystemRoot%) named sort, find, timeout or expand is never taken for the POSIX one: they differ.  @BIN at run time.
# POSIX: unset (but on Windows) and none conform; directories given depart, as they are searched before PATH (XBD 8.3
# PATH; XCU 2.9.1.4 1.e).  Windows, and the fallbacks there: POSIX does not cover them.
our @BIN = !defined $ENV{PROC_SHELLSPAWN_BIN} ? ($WIN ? win_posix_bin() : ())
         : $ENV{PROC_SHELLSPAWN_BIN} eq 'none' ? () : Proc::Spawner::path_split($ENV{PROC_SHELLSPAWN_BIN});
sub win_posix_bin {
  my $sd = $ENV{SystemDrive} // 'C:';
  my $up = sub { $_[0] =~ s{[/\\][^/\\]+\z}{}r };   # the parent directory
  my @git = map { ($up->($_), $up->($up->($_))) } grep -f "$_\\git.exe", Proc::Spawner::path_split($ENV{PATH});   # Git\cmd,
    # Git\mingw64\bin
  for my $d ((map "$_\\usr\\bin", @git), (map "$_\\Git\\usr\\bin", grep defined, map $ENV{$_}, qw(ProgramFiles ProgramW6432)),
             (defined $ENV{LOCALAPPDATA} ? "$ENV{LOCALAPPDATA}\\Programs\\Git\\usr\\bin" : ()),
             "$sd\\msys64\\usr\\bin", "$sd\\cygwin64\\bin") {
    return $d if -f "$d\\cat.exe" } () }
my %WINCLASH = map +($_ => 1), qw(sort find timeout expand);   # Windows' own programs of these names are others (BIN1)
sub win_clash { my ($name, $p) = @_; my $r = $ENV{SystemRoot} // return 0;
  $WINCLASH{lc $name} && lc(substr($p, 0, length $r) =~ tr{/}{\\}r) eq lc($r =~ tr{/}{\\}r) }

sub find_cmd {   # the path to run for $name, or undef and the status 127; Windows: PATHEXT's extensions first.  Then a
  my ($c, $name, $path) = @_;   # third value: a file found but not executable, or undef; a fourth: the error the search met,
                                # as dash keeps it (X72; EACCES for that file), or undef: not found
  my @ext = ($WIN ? (grep length, split /;/, $c->{sh}{vars}{PATHEXT} // '.COM;.EXE;.BAT;.CMD') : (), '');
  if (has_dir($name)) { -f path_in($c, "$name$_") and return "$name$_" for @ext; return $name }   # [XCU 2.9.1.4 2]
  my ($denied, $err);
  for my $d (@BIN, path_list($path)) { for my $e (@ext) {   # (@BIN: BIN1, a temporary workaround) [≠POSIX XBD 8.3 if set: BIN1]
    my $p = ($d eq '' ? '.' : $d) . ($WIN && $d =~ /\\/ && $d !~ m{/} ? '\\' : '/') . "$name$e";   # (Windows: as PATH writes it)
    unless (-f path_in($c, $p)) {   # dash: a name that cannot be looked at (a directory of PATH that may not be searched),
      my $e = $! + 0;               # or is no regular file ($! taken before -e _, which sets it)
      $err = -e _ ? POSIX::EACCES() : $e == POSIX::ENOENT() || $e == POSIX::ENOTDIR() ? $err : $e unless $WIN;
      next }
    next if $WIN && win_clash($name, $p);
    return $p if -x _;   # [XBD 8.3 PATH]
    $denied //= $p } }   # a file not executable: not found (D7), with dash's message (bash: 126) [XCU 2.9.1.4 1.e.ii; XBD 8.3 PATH]
  defined $denied ? (undef, 127, $denied, POSIX::EACCES()) : (undef, 127, undef, $err) }
sub not_found { my $e = shift; $e ? do { local $! = $e; "$!" } : 'not found' }   # X72: the message for find_cmd's fourth value

sub spawn {   # starts @$argv with $map; $k->(STATUS) when it has ended; returns its process node or undef
  my ($c, $map, $argv, $env, $k, $search, $pre) = @_;   # $search: the PATH to look in, if not the command's own (command -p);
                                                        # $pre: 'exec: ' before the message of exec's command that does not start
  if ($INPROC{$argv->[0]}) { tie my %v, 'Proc::ShellSpawn::CmdEnv', $c, $env; return inproc($c, $map, $argv, \%v, $k) }   # (X89) [≠POSIX XCU 2.9.1.4 1.e: no PATH search; IP1, A28]
  my %e = (%{$c->{sh}{vars}}{grep $c->{sh}{exp}{$_} && /^[A-Za-z_][A-Za-z_0-9]*\z/, keys %{$c->{sh}{vars}}}, %$env);   # as dash:
    # names only [XCU 2.9.1.6 1.a unspec: A5]
  my $look = $search // (exists $env->{PATH} ? $env->{PATH} : $c->{sh}{vars}{PATH});   # X73: the shell's PATH, exported or not (or
  if (my $a = sh_argv($c, $argv, $look)) { $argv = $a; undef $search }   # sh as Perl (SH1)       #  the command's own PATH=...) [XCU 2.5.3 PATH]
  my ($path, $st, $what, $serr) = find_cmd($c, $argv->[0], $look);
  $c->{sh}{hash}{$argv->[0]} = $path if defined $path && !defined $search && !exists $env->{PATH} && !has_dir($argv->[0]);   # remembered,
    # as dash (hash, type); not when found with the command's own PATH=..., as dash (H) [XCU 2.9.1.4 1.e.i: may]
  my $no = sub {   # the command does not start: its message and the status, 127 (not found) or 126 ($why); with $log the
    my ($st, $why, $log) = @_;   # measuring hook is told too (no program runs)
    $ONBUILTIN->($st == 127 ? 'not found' : 'denied', $argv, {%$env}) if $log && $ONBUILTIN;
    cmd_msg($c, $map, ($pre // '') . "$argv->[0]: " . ($st == 127 ? not_found($serr) : $why), done($k, $st)) };
  # not found, also by exec, whatever error the search met (D7; dash: exec's 126 when it met one) [XCU 2.9.1.4 1.e.ii; 2.9.1.6 1.b]
  return $no->($st, 'Permission denied', 1) if !defined $path;
  return $no->(126, 'Permission denied', 1)   # Windows runs neither: as sh says it (CreateProcess: not found,
                                              # or "Exec format error")
    if $WIN && -e path_in($c, $path) && (-d _ || !-x _);
  my @envp = map "$_=$e{$_}", sort keys %e;
  my %def = map +($_ => 1), grep !$IGN0{$_} && ($SIG{$_} // '') eq 'IGNORE' && ($c->{sh}{trap}{$_} // 1) ne '',   # trap '' SIG:
    # stays ignored [XCU 2.13]
    keys %SIG, $FPE ? () : 'FPE';
  delete @def{qw(INT QUIT)} if $c->{sh}{job};   # in the background: left ignored [XCU 2.12]
  my @o = (sigdefault => [sort keys %def],
           $WIN ? () : (umask => $c->{sh}{umask}), on_exit => ['Proc::ShellSpawn::resume', $k],   # (Windows: no umask)
           $c->{sh}{cwd} ne Cwd::getcwd() ? (chdir => $c->{sh}{cwd}) : ());
  my $node = $G->start($path, $argv, \@envp, $map, @o);
  if (!$node && !$WIN && $! == POSIX::ENOEXEC()) {   # a script without #!: sh runs it with sh [XCU 2.9.1.6 1.a, 2.a]
    $node = $G->start('/bin/sh', ['sh', $path, @$argv[1 .. $#$argv]], \@envp, $map, @o) }
  return $node if $node;
  my $err = "$!";   # an fd of ours that is not open: the first one the child should have got
  my ($bad) = grep !is_open($_), map $map->{$_} ? $map->{$_}{fd} : (), sort { $a <=> $b } keys %$map;
  $st = $! == POSIX::ENOENT() ? 127 : 126;   # [XCU 2.8.2; 2.9.1.6 2.b]
  return msg($c, "$bad: Bad file descriptor", done($k, $st)) if defined $bad;   # (a redirection failed: the shell's own fd 2)
  $no->($st, $err) }
sub cmd_msg {   # X47: a command that does not start: its message to the command's own fd 2 (2>log, 2>&1 | ...), as both shells [XCU 2.9.1.1: redirections first]
  my ($c, $map, $text, $k) = @_; my @e = grep defined, values %$map; hold($_) for @e;
  msg({ %$c, map => $map }, $text, sub { release($_) for @e; $k->() }) }
sub inproc {   # a program of %INPROC, run here: its output and messages in the program's order, then $k->(STATUS).  A
  # write error on stdout, as coreutils: death by SIGPIPE (EPIPE, unless the shell ignores SIGPIPE for its children), else
  # no more output, the message "NAME: write error: ..." at the end and status 1.  Undef, as spawn for no process started. [XCU 1.6 impl-def: R-program]
  # X89 (post-0.14): no copy of the context, and no holds while the command runs within this call (nothing can close its
  # ends meanwhile): the map's ends are held only when the output goes on after the call, through the loop.
  my ($c, $map, $argv, $env, $k) = @_;
  require Proc::ShellSpawn::Programs;
  my $d = { map => $map };   # (write_fd's: the command's fds)
  $ONBUILTIN->('Proc::ShellSpawn::inproc', $argv, {%$env}) if $ONBUILTIN;   # (measurement: no program runs)
  tr_("in-process: @$argv") if $TRACE;
  my %opt = (cwd => $c->{sh}{cwd}, echo => $ECHO, isatty => sub { my $e = $map->{$_[0]}; $e && POSIX::isatty($e->{fd}) });
  my ($out, $err, $st, $seq) = Proc::ShellSpawn::Programs->can($argv->[0] eq '[' ? 'test' : $argv->[0])->($argv, $env, \%opt);
  my @seq = grep length $_->[1], @{$seq // [[2, $err], [1, $out]]};
  while (@seq) {   # X89: the pieces that their descriptors take at once, written at once; the rest, and an error, below
    my $e = $map->{$seq[0][0]} or last; my $n = $G->perl_write_now($e, $seq[0][1]) or last;
    if ($n < length $seq[0][1]) { substr($seq[0][1], 0, $n, ''); last }
    shift @seq }
  unless (@seq) { $k->($st); return }   # (undef: no process started)
  my $pipe_dfl = !$IGN0{PIPE} && ($c->{sh}{trap}{PIPE} // 1) ne '';   # (Windows: as POSIX, though it has no SIGPIPE)
  my $pipe_dies = $pipe_dfl && !defined $c->{sh}{trap}{PIPE};   # D3: no trap of this shell's own either [XCU 1.6 impl-def: D3]
  my ($werr, $held, $over);   # $held: the ends held (going on after this call); $over: done
  my $end = sub { $over = 1; if ($held) { release($_) for values %$map } };
  loop_async(sub {
    my $next = shift;
    my $p = shift @seq;
    if (!$p) {
      unless ($werr) { $end->(); return $k->($st) }
      local $! = $werr;   # X81: the message first, then the holds go (a 2>/dev/null of this command alone was closed before)
      return write_fd($d, 2, "$argv->[0]: write error" . ($werr > 0 ? ": $!" : '') . "\n", sub { $end->(); $k->(1) }) }
    return $next->() if $p->[0] == 1 && $werr;
    write_fd($d, $p->[0], $p->[1], sub {
      my $e = shift;
      if ($e && $p->[0] == 1) {
        if ($e == POSIX::EPIPE() && $pipe_dfl) { $end->();   # (SIGPIPE: 13)
          return $pipe_dies ? sigpipe($c) : $k->(128 + 13) }
        # the reason only when it failed in the final flush (close_stream: errno 0 after an earlier failure): the last
        # piece for stdout, short enough for one write of the buffer (glibc's: st_blksize, 4096 for a pipe)
        $werr = !grep($_->[0] == 1, @seq) && length $p->[1] <= 4096 ? $e : -1 }
      $next->() }) });
  unless ($over) { hold($_) for values %$map; $held = 1 }   # (the caller releases its holds when spawn returns)
  return }
sub sigpipe {   # D3 (decided 2026-11-22; TODO A17): a command that dash and bash run as a builtin, in their own process, and
  # ShellSpawn here, died of SIGPIPE: the shell running it dies with it, as in dash and bash.  A pipeline element or a
  # subshell ends with status 141 and runs no EXIT trap (a death by a signal); the main shell ends the whole string, as
  # kill -PIPE $$ would (b_kill), and the caller may die by the signal too ($SIGNALLED).  Only where SIGPIPE is neither
  # ignored nor trapped in this shell (inproc's $pipe_dies); otherwise the command fails alone, as the shells' builtin.
  my $c = shift; my $sh = $c->{sh};
  $sh->{trap}{EXIT} = '' if exists $sh->{trap}{EXIT};   # [XCU trap: EXIT may run: D3]
  return leave($c, 128 + 13) if $sh->{main};
  $SIGNALLED = 'PIPE'; $sh->{die}->(128 + 13); return }
our $SIGDEATH = 0;   # the signal that ended the child whose status is being handed on (0: none): set by resume for the time its
# continuation runs, and put back to 0 as soon as another command starts (x_cmd); a background job that ends with this
# status was ended by the signal, which jobs then names [XCU jobs: a job terminated by a signal]
sub resume { my ($g, $node, $w, $k) = @_; local $SIGDEATH = defined $w ? $w & 127 : 0; $k->(defined $w ? status_of($w) : 1) }   # on_exit of our children

# ------------------------------------------------------------------ redirections
# Applies @$redirs to a copy of $c's map: $k->(MAP, [opened ends]), or $k->() after a message.
sub redirect {
  my ($c, $redirs, $k) = @_;
  my %m = %{$c->{map}}; my @opened;
  my $fail = sub { msg({ map => \%m }, shift, sub { release($_) for @opened; $k->() }) };   # through the redirections so far [XCU 2.8.1]
  my $i = 0;
  loop_async(sub { my $next = shift;
    return $k->(\%m, \@opened) if $i > $#$redirs;
    my ($fd, $op, $w) = @{$redirs->[$i++]};   # [XCU 2.7: beginning to end]
    if ($op eq '<<') {   # a here-document: Perl writes the expanded body into a pipe the command reads [XCU 2.7.4 unspec: pipe, A5]
      # X50: expanded with the redirections so far (messages, $( )); an expansion error (set -u, ${x:?}, arithmetic) ends
      # the shell, status 2, as anywhere else (D7; dash and bash fail the redirection alone and go on) [XCU 2.8.1; 2.6.2]
      my $hc = { %$c, map => \%m, held => 0, loops => [],
        shell => { %{$c->{shell}}, exit => sub { release($_) for @opened; leave($c, @_) } } };
      return expand_str($hc, $w, sub { my $body = shift;
        my ($r, $wr) = new_pipe() or return $fail->("pipe: $!");
        push @opened, $m{$fd} = $r; on_write($wr, $body, sub { release($wr) }); $next->() }) }
    if ($op eq '<&' or $op eq '>&') {
      if ($w eq '-') { $m{$fd} = undef }   # [XCU 2.7.5: close]
      elsif (exists $m{$w}) { defined $m{$w} ? ($m{$fd} = $m{$w}) : return $fail->("$w: Bad file descriptor") }
      elsif (visible($w)) { $m{$fd} = own_fd($w) }
      else { return $fail->("$w: Bad file descriptor") }   # [XCU 2.7.5: redirection error]
      return $next->() }
    my $open = sub {
      my $name = shift // return $fail->('ambiguous redirect');   # (X4, below)
      my $e = $name ne '' && open_end($c, $name, $op);
      if (!$e) {   # dash's wording [XCU 2.7]
        my $err = $name eq '' || $!{ENOENT} ? ($op eq '<' ? 'No such file' : 'Directory nonexistent') : "$!";
        return $fail->(($op eq '<' ? 'cannot open' : 'cannot create') . " $name: $err") }
      push @opened, $m{$fd} = $e; $next->() };
    $c->{sh}{redir_strict} && ref $w ? strict_name($c, $w, $open) : expand_str($c, $w, $open) }) }   # [XCU 2.7: no split, no glob]
sub strict_name {   # X4 (Q1, run's option redir_strict): a redirection's file name, $k->(NAME); $k->(undef) when an unquoted
  my ($c, $w, $k) = @_; my ($name, $bad, $unq) = ('', 0, 0);   # expansion in it gives a character of IFS (a blank, by default)
  my $ifs = $c->{sh}{vars}{IFS} // " \t\n";   # or a pattern character, or when it has one and the name comes out empty: where
  each_async($w, sub { my ($p, $more) = @_;   # bash outside POSIX mode says "ambiguous redirect" (but bash takes a pattern that
    return $name .= $p, $more->() unless ref $p;   # matches one file) [≠POSIX XCU 2.7 if redir_strict: bash]
    expand_str($c, [$p], sub { my $v = shift;
      if ($p->[0] =~ /^(?:\$|ext\z)/) { $unq = 1; $bad ||= active($v) || length $ifs && $v =~ /[\Q$ifs\E]/ }
      $name .= $v; $more->() }) },
    sub { $k->($bad || $unq && $name eq '' ? undef : $name) }) }

sub keep_map {   # exec's redirections: the map $m (made by redirect, with the ends @$opened) is the context's own from now on [XCU exec]
  my ($c, $m, $opened) = @_;
  hold($_) for grep defined, values %$m; release($_) for @$opened;
  my $old = $c->{held} && !$c->{released} ? $c->{map} : {};
  $c->{map} = $m; release($_) for grep defined, values %$old;
  push @{$c->{shell}{scope}}, $c unless $c->{held};   # released when the shell ends
  @$c{qw(held released)} = (1, 0) }

# Runs $body->(CONTEXT, K2) with @$redirs applied, then $k->(STATUS); status 2 if they fail. [XCU 2.8.1, 2.9.4]
sub with_redirs {
  my ($c, $redirs, $tail, $k, $body) = @_;
  return $body->($c, $tail, $k) unless $redirs && @$redirs;
  redirect($c, $redirs, sub {
    my ($m, $opened) = @_ or return $k->(2);
    my $d = derive($c, $m); release($_) for @$opened;
    $body->($d, [$d, @{$tail // []}], sub { release_ctx($d); $k->(@_) }) }) }

# ------------------------------------------------------------------ expansion
sub var {   # also $0-$9 ${10}..., $#, $$, $@ and $* (joined by the first character of IFS) [XCU 2.5.2]
  my ($c, $n) = @_; my $sh = $c->{sh};
  return $n ? $sh->{args}[$n - 1] // '' : $sh->{arg0} // 'sh' if $n =~ /^[0-9]+\z/;
  $n eq '?' ? $sh->{q} : $n eq '!' ? ($sh->{bang} // {})->{first} // '' : $n eq '#' ? scalar @{$sh->{args}}   # [≠POSIX XCU 2.5.2 !: empty if no process]
    : $n eq '$' ? $sh->{pid} : $n eq '@' || $n eq '*' ? join(ifs1($c), @{$sh->{args}}) : $sh->{vars}{$n} // '' }
# (a UTF-8 sequence of more than one byte: see "Characters" below)
my $U8MB = qr/[\xc2-\xdf][\x80-\xbf]|\xe0[\xa0-\xbf][\x80-\xbf]|[\xe1-\xec\xee\xef][\x80-\xbf]{2}|\xed[\x80-\x9f][\x80-\xbf]|\xf0[\x90-\xbf][\x80-\xbf]{2}|[\xf1-\xf3][\x80-\xbf]{3}|\xf4[\x80-\x8f][\x80-\xbf]{2}/;
sub ifs1 { my $i = $_[0]{sh}{vars}{IFS}; !defined $i ? ' ' : u8ctype($_[0]) && $i =~ /\A($U8MB)/ ? $1 : substr($i, 0, 1) }   # [XCU 2.5.2 *: "the first character of the IFS"]
sub isset {
  my ($c, $n) = @_; my $sh = $c->{sh};
  $n =~ /^[1-9][0-9]*\z/ ? $n <= @{$sh->{args}} : $n =~ /^[@*]\z/ ? !!@{$sh->{args}}
    : $n eq '!' ? defined $sh->{bang} : $n =~ /^[?#\$0]\z/ || defined $sh->{vars}{$n} }
sub getvar {   # a value for $NAME, or undef after ending the shell (set -u)
  my ($c, $n) = @_;
  return fail($c, 2, "$n: parameter not set") if $c->{sh}{opt}{u} && $n !~ /^[@*]\z/ && !isset($c, $n);   # $! too (D7; dash) [XCU set -u]
  var($c, $n) }

sub active { $_[0] =~ /(?:^|[^\\])(?:\\\\)*[*?\[]/ }   # X52: an expansion's text has a pattern character no backslash escapes
                                                     #   (else no pathname expansion: x\* stays x\*, as both shells)
# Characters (D7, post-0.14) [XCU 2.5.3 LC_CTYPE, LC_COLLATE; 2.6.2 ${#parameter}; 2.14.1; 2.14.3].  The shell's locale for a
# category is what its variables say now: LC_ALL, else the category's variable, else LANG.  When LC_CTYPE's value names
# UTF-8 (by the name, as Proc::ShellSpawn::Programs does: the locale need not be installed), a character is a UTF-8
# sequence, and a byte that belongs to none is a character of its own (as bash): ${#x} counts characters, and in the
# patterns of case, of ${x#p} and its like and of pathname expansion ? and a bracket expression match one character,
# with the classes ([:alpha:], ...) as Unicode has them.  In any other locale all of this goes by bytes, as before (and
# as dash 0.5.12 does in every locale; dash 0.5.13 knows UTF-8): right for the POSIX locale, not for one with another character set (ISO 8859: the
# classes hold their ASCII members only; EUC, Shift-JIS, GB18030: a character of several bytes counts as its bytes)
# [≠POSIX XCU 2.5.3 LC_CTYPE in a locale whose character set is neither UTF-8 nor the POSIX locale's: bytes].
sub shell_locale { my ($c, $cat) = @_; (grep defined && length, map $c->{sh}{vars}{$_}, 'LC_ALL', $cat, 'LANG')[0] // '' }
sub u8ctype { shell_locale($_[0], 'LC_CTYPE') =~ /utf-?8/i }
our %IFS_PARTS;
sub ifs_parts {   # IFS's characters for expressions over bytes: its blanks, quoted, for a bracket expression ('' if none),
  # and one expression that matches any one of the others (undef if none): a bracket expression, or, when a UTF-8 locale
  # makes one of them more than a byte long, an alternation (a UTF-8 sequence found among bytes is that character); $skip:
  # a character to leave out (read without -r: the backslash) [XCU 2.6.5: "each character in the IFS"]
  my ($c, $ifs, $skip) = @_; my $u = u8ctype($c) ? 1 : 0;
  %IFS_PARTS = () if keys %IFS_PARTS > 64;   # (kept for each IFS: field splitting asks at every expansion it splits)
  @{ $IFS_PARTS{$u . ($skip // '') . "\0$ifs"} //= do {
    my @ch = $u ? $ifs =~ /$U8MB|./gs : split //, $ifs;
    @ch = grep $_ ne $skip, @ch if defined $skip;
    my $ws = join '', map quotemeta, grep /\A[ \t\n]\z/, @ch; my @nw = grep !/\A[ \t\n]\z/, @ch;
    [$ws, !@nw ? undef : (grep length > 1, @nw) ? '(?:' . join('|', map quotemeta, @nw) . ')' : '[' . join('', map quotemeta, @nw) . ']'] } } }
sub u8dec {   # bytes as characters: each UTF-8 sequence its character; a byte outside any: U+DC00 + the byte (no real character)
  my $s = shift; return $s unless $s =~ /[\x80-\xff]/; my $o = '';
  while ($s =~ /\G(?:([\x00-\x7f]+)|($U8MB)|(.))/gs) {
    if (defined $1) { $o .= $1 } elsif (defined $2) { my $t = $2; utf8::decode($t); $o .= $t } else { $o .= chr(0xDC00 + ord $3) } }
  $o }
sub u8enc {   # back to bytes
  my $s = shift; return $s unless $s =~ /[^\x00-\x7f]/;
  join '', map { my $n = ord; $n >= 0xDC80 && $n <= 0xDCFF ? chr($n - 0xDC00) : do { my $t = $_; utf8::encode($t); $t } } split //, $s }
sub wide_glob {   # for bsd_glob, which matches bytes: the pattern with each ? and each bracket expression as *, so that it
  my $p = shift; my ($o, $n) = ('', 0);   # finds every name the pattern may match (path_re then chooses); undef: it has neither
  while ($p =~ /\G(?:(\\.)|(\?)|(\[)|(.))/gcs) {
    if (defined $2) { $o .= '*'; $n++; next }
    if (!defined $3) { $o .= $+; next }
    my $s = pos $p;
    if ($p =~ /\G([!^]?)(\]?(?:\\.|\[:[a-z]+:\]|[^\]\\])*)\]/gcs) {
      if ("$1$2" =~ m{/}) { $o .= '\\['; pos($p) = $s } else { $o .= '*'; $n++ } }   # (with a '/': no bracket expression, as slash_brackets)
    else { $o .= '['; pos($p) = $s } }
  $n ? $o : undef }
sub path_re {   # a pattern of pathname expansion as a regex over characters: *, ? and a bracket expression never match '/' [XCU 2.14.3]
  my $p = shift; my $o = '';
  while ($p =~ /\G(?:\\(.)|(\*)|(\?)|(\[)|(.))/gcs) {
    if (!defined $4) { $o .= defined $2 ? '[^/]*' : defined $3 ? '[^/]' : quotemeta($1 // $5); next }
    my $s = pos $p;
    if ($p =~ /\G([!^]?)(\]?(?:\\.|\[:[a-z]+:\]|[^\]\\])*)\]/gcs) { my ($n, $b) = ($1, $2);
      if ("$n$b" =~ m{/}) { $o .= '\\['; pos($p) = $s } else { $o .= '(?!/)' . bracket_re($n, $b) } }
    else { $o .= '\\['; pos($p) = $s } }
  $o }
sub by_collation {   # names in the order of the shell's LC_COLLATE: strcoll, and by bytes where it says equal; by bytes alone
  my $c = shift; my $loc = shell_locale($c, 'LC_COLLATE');   # in the POSIX locale and where the locale is not installed [XCU 2.14.3]
  return sort { $a cmp $b } @_ if $loc =~ /\A(?:C|POSIX)?\z/;
  my $old = POSIX::setlocale(POSIX::LC_COLLATE());
  defined POSIX::setlocale(POSIX::LC_COLLATE(), $loc) or return sort { $a cmp $b } @_;
  my @s = sort { POSIX::strcoll($a, $b) || $a cmp $b } @_;
  POSIX::setlocale(POSIX::LC_COLLATE(), $old) if defined $old;
  @s }
sub dot_match {   # X88: the match $m of the pattern $p has a component . or .. that a pattern matched, not the name written
  my ($p, $m) = @_; my @p = split m{/+}, $p, -1; my @m = split m{/+}, $m, -1;   # (rule E, dotstar: never, as bash)
  return $m =~ m{(?:^|/)\.\.?/*\z} if @p != @m;   # (components not aligned: the last one alone, as before)
  for my $i (0 .. $#m) { next unless $m[$i] eq '.' || $m[$i] eq '..'; (my $w = $p[$i]) =~ s/\\(.)/$1/gs; return 1 if $w ne $m[$i] }
  0 }
sub glob_quote { (my $s = shift) =~ s/([\\*?\[\]{}~!^-])/\\$1/g; $s }   # also ! ^ -: literal inside [...]
sub slash_brackets {   # for bsd_glob: a bracket expression with a '/' is none, its '[' literal (both shells); [^...] as [!...] [XCU 2.14.3]
  my $p = shift; my $o = '';
  while ($p =~ /\G(?:(\\.)|(\[)|(.))/gcs) {
    if (!defined $2) { $o .= $+; next }
    my $s = pos $p;
    if ($p =~ /\G([!^]?)(\]?(?:\\.|\[:[a-z]+:\]|[^\]\\])*)\]/gcs) { my ($n, $b) = ($1, $2);
      if ("$n$b" =~ m{/}) { $o .= '\\['; pos($p) = $s }
      else { $b =~ s/\[:([a-z]+):\]/class_chars($1)/ge; $o .= ($n ? '[!' : '[') . "$b]" } }   # [^...]: [!...] (rule E) [XCU 2.14.1 unspec: rule E]
    else { $o .= '['; pos($p) = $s } }
  $o }
my %CLASS = (   # X40: the classes in the C locale, as ranges [FROM, TO] and single characters
  alpha => [['a', 'z'], ['A', 'Z']], upper => [['A', 'Z']], lower => [['a', 'z']], digit => [['0', '9']],
  alnum => [['a', 'z'], ['A', 'Z'], ['0', '9']], xdigit => [['0', '9'], ['A', 'F'], ['a', 'f']],
  space => [" ", "\t", "\n", "\r", "\f", "\013"], blank => [" ", "\t"], cntrl => [["\x01", "\x1f"], "\x7f"],
  print => [["\x20", "\x7e"]], graph => [["\x21", "\x7e"]],
  punct => [grep $_ ne "/" && /[[:punct:]]/, map chr, 33 .. 126]);   # (no / in a name)
sub class_chars {   # X40: bsd_glob has no character classes: [:digit:] as its characters, in the C locale (as dash there;
  my $n = shift; my $m = $CLASS{$n} or return "[:$n:]";   # in a UTF-8 locale path_re matches instead, with Unicode's classes) [XCU 2.5.3 LC_CTYPE]
  join '', map { ref $_ ? quote_bracket($_->[0]) . '-' . quote_bracket($_->[1]) : quote_bracket($_) } @$m }
sub quote_bracket { my $c = shift; $c =~ /[A-Za-z0-9]/ ? $c : "\\$c" }   # a member of a bracket expression, for bsd_glob

# A Word into fields: $k->([FIELD, ...]).  $how: 'argv' splits and globs; 'str' gives one string.
# A field under construction is a hash (JU1, post-0.12; before, an array by number): text, the field's text; pat, the
# same as a glob pattern (quoted characters escaped); keep, true to keep the field even if it is empty (something quoted
# was in it); glob, true if it has an active glob character; gone, true when "$@" stood for no parameters (L1); qnull, true
# when a quoted part outside the double-quotes of a "$@" was in it (D7: it is kept even if gone).
sub fresh_field { +{ text => '', pat => '', keep => 0, glob => 0, gone => 0, qnull => 0 } }
sub brace_seq {   # {FROM..TO} (the parser's option brace): integers, zero-padded to the longer one if either starts with 0, or
  my ($f, $t) = @_;   # single characters, in their order or backwards, as bash
  my @r = $f =~ /[0-9]/ ? ($f <= $t ? $f .. $t : reverse $t .. $f)
        : map chr, ord $f <= ord $t ? ord $f .. ord $t : reverse ord $t .. ord $f;
  return @r unless grep /^-?0[0-9]/, $f, $t;
  my $w = length $f > length $t ? length $f : length $t; map sprintf('%0*d', $w, $_), @r }
sub brace_words {   # X3: the words that brace expansion makes of a word, in bash's order (the last brace varies fastest)
  my @w = ([]);
  for my $p (@{$_[0]}) {
    my @alt = !ref $p ? [$p] : $p->[0] eq '{..' ? map([$_ eq '\\' ? ["'", ''] : $_], brace_seq(@$p[1, 2]))   # (bash: the word that
              # is a lone backslash, as in {X..b}, comes out empty)
            : $p->[0] eq '{' ? map([ref $_ ? @$_ : length $_ ? $_ : ()], @$p[1 .. $#$p]) : [$p];   # (an empty alternative adds
    @w = map { my $pre = $_; map [@$pre, @$_], @alt } @w }                                        #  nothing, as in f{,.bak})
  @w }
# X89 (post-0.14): a word of literal text and parameters as the parser gives them ($name, ${name}, "$name": no operator,
# not $@ or $*), or of literal text and one $(( )) of a plain expression, expanded at once and as the general path in
# expand gives it: the fields ([TEXT]: one); undef, when it is no such word and nothing has been done: the general path;
# 0: the shell is ending (an arithmetic error).  With 'argv', an unquoted value that is empty, or that field splitting or
# pathname expansion would change (a character of IFS, a pattern character), and an unquoted $(( )) when IFS has a digit
# or '-', go to the general path; so does an unset name under set -u, for its message. [XCU 2.6: as the general path]
sub expand_now {
  my ($c, $word, $how) = @_; my $sh = $c->{sh}; my $t = ''; my $argv = $how eq 'argv'; my $ifs;
  @$word or return;   # (an empty word, as brace expansion makes: no field)
  for my $p (@$word) {
    if (!ref $p) { $t .= $p; next }   # literal text, quoted or not
    my ($kind, $n) = @$p;
    if ($kind eq '$' || $kind eq '"$') {
      return if $n eq '@' || $n eq '*' or $sh->{opt}{u} && !isset($c, $n);
      my $v = var($c, $n);
      if ($argv && $kind eq '$') {   # unquoted: as it is only where splitting and pathname expansion leave it [XCU 2.6.5, 2.6.6]
        return if $v eq '' || $v =~ /[*?\[]/;
        $ifs //= $sh->{vars}{IFS} // " \t\n"; return if $ifs ne '' && $v =~ /[\Q$ifs\E]/ }
      $t .= $v; next }
    return unless ($kind eq '$((' || $kind eq '"$((') && !ref $n && 1 == grep ref, @$word;   # (its side effects: once)
    return if $argv && $kind eq '$((' && ($ifs //= $sh->{vars}{IFS} // " \t\n") =~ /[-0-9]/;   # (a number: digits, a '-')
    my $v = arith($c, $n); return 0 unless defined $v; $t .= $v }
  [$t] }
sub expand {
  my ($c, $word, $how, $k) = @_;
  return $k->([$word]) unless ref $word;
  if (defined(my $f = expand_now($c, $word, $how))) { return $f && $k->($f) }   # (X89)
  if (grep ref && $_->[0] =~ /^\{/, @$word) {   # X3: brace expansion comes first; each word it makes is then expanded as usual [XCU 2.6 impl-def: bash]
    my @all;
    return each_async([brace_words($word)],
      sub { my ($w, $more) = @_; expand($c, $w, $how, sub { push @all, @{$_[0]}; $more->() }) },
      sub { $k->($how eq 'argv' ? \@all : [join ' ', @all]) }) }
  my @f; my $cur = fresh_field();
  my $add = sub {   # text; $pat: its glob characters are active; $split: an unquoted expansion
    my ($t, $pat, $split) = @_;
    my $ifs = $c->{sh}{vars}{IFS} // " \t\n";
    if ($split && $how eq 'argv' && $ifs ne '') {   # split at IFS characters (L2); the pieces may glob [XCU 2.6.5]
      my ($ws, $nw) = ifs_parts($c, $ifs);   # [XCU 2.6.5 impl-def: as both]
      my $d = !defined $nw ? qr/[$ws]+/ : $ws eq '' ? qr/$nw/ : qr/[$ws]*${nw}[$ws]*|[$ws]+/;
      my @p = split /($d)/, $t, -1;
      for my $j (0 .. $#p) {
        if ($j % 2) {   # a delimiter: one with a non-blank IFS character ends a field even if it is empty
          push @f, $cur if length $cur->{text} or $cur->{keep} or defined $nw && $p[$j] =~ $nw; $cur = fresh_field(); next }
        $cur->{text} .= $p[$j]; $cur->{pat} .= $p[$j]; $cur->{glob} ||= active($p[$j]) } }
    elsif ($split && $how eq 'argv') { $cur->{text} .= $t; $cur->{pat} .= $t; $cur->{glob} ||= active($t) }   # IFS empty: no splitting [XCU 2.6.5]
    else { $cur->{text} .= $t; $cur->{pat} .= $pat ? $t : glob_quote($t); $cur->{glob} ||= $pat && $t =~ /[*?\[]/;
           $cur->{keep} = 1 unless $pat } };
  my $params = sub {   # "$@" and "${@#p}": one field per parameter; none: the field goes (L1), unless a part of the word outside
    $cur->{gone} = 1 unless @_;   # its double-quotes gives a quoted null (qnull, below) [XCU 2.5.2 @]
    for my $j (0 .. $#_) { if ($j) { push @f, $cur; $cur = fresh_field() } $add->($_[$j], 0) } };
  my @parts = @$word; my $i = 0;
  # The parser keeps a string part where each quoted piece starts ('' when the piece starts with an expansion, or is empty),
  # merged with literal text next to it: a part belongs to the double-quotes of the string part before it; in a word with
  # "$@" an empty quoted piece is a part ["'", ''] of its own, which also starts a piece.  A quoted part ('' or a quoted
  # expansion) in a piece without "$@" is a quoted null when it expands to nothing; one in the piece of the "$@" leaves the
  # field to L1 (unspecified) [XCU 2.5.2 @: other parts that expand to a quoted null; same double-quotes: unspec]
  my (@seg, %atq); { my $s = 0; for my $j (0 .. $#parts) { my $p = $parts[$j]; $s++ unless ref $p && $p->[0] ne "'"; $seg[$j] = $s;
    $atq{$s} = 1 if ref $p && $p->[0] =~ /^"\$\{?\z/ && ($p->[1] // '') eq '@' } }
  loop_async(sub { my $next = shift;
    if ($i > $#parts) {
      push @f, $cur if length $cur->{text} or $cur->{keep} && (!$cur->{gone} || $cur->{qnull}) or $how ne 'argv';
      return $k->([map $_->{text}, @f]) if $how ne 'argv';
      return $k->([map {   # a pattern that matches nothing stays as it is [XCU 2.14.3]
        my ($t, $p, $g) = @$_{qw(text pat glob)};
        my $base = !$g || is_abs($p) || $c->{sh}{cwd} eq Cwd::getcwd() ? '' : glob_quote($c->{sh}{cwd}) . '/';
        $g &&= !$c->{sh}{opt}{f};   # [XCU 2.6.6; set -f]
        # a UTF-8 locale and a ? or a bracket expression: bsd_glob lists what the wider pattern finds, and the pattern, as a
        # regex over characters, chooses among them (a pattern Perl cannot compile: by bytes, as elsewhere) [XCU 2.14.1; 2.14.3]
        my $w = $g && u8ctype($c) ? wide_glob($p) : undef;
        my $re = defined $w ? eval { my $r = path_re(u8dec($p)); qr/\A$r\z/su } : undef;
        my @m = $g ? File::Glob::bsd_glob($base . ($re ? $w : slash_brackets($p)), File::Glob::GLOB_QUOTE()) : ();
        s{^\Q$c->{sh}{cwd}\E/}{} for $base ? @m : ();
        @m = grep u8dec($_) =~ $re, @m if $re;
        @m = grep !dot_match($p, $_), @m;   # never . or .., in any component (rule E, as bash; X88) [XCU 2.14.3; . ..: may]
        @m = by_collation($c, @m) if @m > 1;   # the order: LC_COLLATE's [XCU 2.14.3]
        @m ? @m : $t } @f]) }
    my $x = $parts[$i++];
    $cur->{qnull} = 1 if !$atq{$seg[$i - 1]} && (ref $x ? $x->[0] =~ /^["']/ : $x eq '');   # (a quoted part makes no new field)
    return $add->($x, 0), $next->() unless ref $x;
    my ($kind, @a) = @$x; (my $q = $kind) =~ s/^"//; my $split = $kind !~ /^"/;
    if    ($kind eq '*')   { $add->($a[0], 1) }
    elsif ($kind eq '~')   { $add->($a[0] ne '' ? ($WIN ? win_home($a[0]) : (getpwnam $a[0])[7]) // "~$a[0]"   # ~ without HOME:
                                    #   from the password
                                    : exists $c->{sh}{vars}{HOME} ? var($c, 'HOME')   #   file (G16); Windows: no user database,
                                    : ($WIN ? $ENV{USERPROFILE} : (getpwuid $<)[7]) // '~', 0) }   #   USERPROFILE [XCU 2.6.1; HOME unset: unspec, G16]
    elsif ($kind eq '"$' && $a[0] eq '@' && $how eq 'argv') { $params->(@{$c->{sh}{args}}) }   # "$@"
    elsif ($q eq '$')      { my $v = getvar($c, $a[0]) // return; $add->($v, 0, $split) }
    elsif ($q eq '${#')    { my $v = getvar($c, $a[0]) // return; $add->(length(u8ctype($c) ? u8dec($v) : $v), 0, $split) }   # [XCU 2.6.2: "the length in characters"]
    elsif ($q eq '${')     {   # the word is expanded only if it is used, as in sh [XCU 2.6.2]
      my ($n, $op, $w) = @a; my $v = var($c, $n);
      my $set = isset($c, $n) && ($op !~ /:/ || $v ne '');
      if ($op =~ /^[%#]/) {   # remove the smallest or largest matching suffix or prefix
        getvar($c, $n) // return;   # set -u (L4)
        return pattern_re($c, $w, sub { my ($re, $u) = @_;   # ($u: a UTF-8 locale: the pattern is over characters)
          my $trim = sub { my $v = shift; $v = u8dec($v) if $u; my @i = 0 .. length $v; @i = reverse @i if $op =~ /^(?:%|##)\z/;
            for my $i (@i) { my ($cut, $keep) = $op =~ /%/ ? (substr($v, $i), substr($v, 0, $i))
                               : (substr($v, 0, $i), substr($v, $i));
                             return $u ? u8enc($keep) : $keep if $cut =~ $re }
            $u ? u8enc($v) : $v };
          if ($n eq '@' || $n eq '*') {   # G4 (rule E, as bash): from each parameter, then as $@ or $* would be [XCU 2.6.2 unspec: rule E]
            my @t = map $trim->($_), @{$c->{sh}{args}};
            if ($kind eq '"${' && $n eq '@' && $how eq 'argv') { $params->(@t) }   # "${@#p}": as "$@"
            else { $add->(join(ifs1($c), @t), 0, $split) } }
          else { $add->($trim->($v), 0, $split) }
          $next->() }) }
      my $word = $op =~ /[-=?]/ ? !$set : $set;
      unless ($word) { $add->($op =~ /[-=?]/ ? $v : '', 0, $split); return $next->() }
      return expand($c, $w, 'str', sub { my $t = $_[0][0];
        return fail($c, 2, "$n: " . ($t ne '' ? $t : $op =~ /:/ ? 'parameter not set or null' : 'parameter not set'))
          if $op =~ /\?/;   # [XCU 2.6.2 ?: the shell exits]
        if ($op =~ /=/) { setvar($c, $n, $t) or return }
        $add->($t, 0, $split); $next->() }) if !$split || $op =~ /[=?]/;
      return each_async(ref $w ? $w : [$w], sub { my ($p, $more) = @_;   # unquoted: strings are split, ["'", text] is not
        return $add->($p, 0, 1), $more->() unless ref $p;
        return $add->($p->[1], 0), $more->() if $p->[0] eq "'";
        expand($c, [$p], 'str', sub { $add->($_[0][0], 0, $p->[0] !~ /^"/); $more->() }) }, $next) }
    elsif ($kind eq "'")   { $add->($a[0], 0) }
    elsif ($kind eq 'ext') { return handler($a[0])->($c, $x, sub { $add->(shift, 0, $split); $next->() }) }
    elsif ($q eq '$((' && ref $a[0]) {   # with $( ), `...` or ${#NAME} inside (parser item P2): those first, then the text
      return expand_str($c, $a[0], sub { my $v = arith($c, shift); return unless defined $v; $add->($v, 0, $split); $next->() }) }
    elsif ($q eq '$((')    { my $v = arith($c, $a[0]); return unless defined $v; $add->($v, 0, $split) }
    elsif ($q eq '$(')     { return subst($c, $a[0], sub { $add->(shift, 0, $split); $next->() }) }
    else { die "Proc::ShellSpawn: unknown part '$kind'" }
    $next->() }) }
sub loop_async {   # JH1 (post-0.12, X60): $body->(NEXT) again each time it calls NEXT; it stops by not calling it.  A
  my $body = shift;   # NEXT called at once continues a plain loop (no recursion, however many steps finish at once); a
  my ($in, $again);   # NEXT called later (a program, a $( ) to wait for) resumes it from the event loop.  X89 (post-0.14):
  sub { return $again = 1 if $in;   # one NEXT for every step ($in: inside the body's call; $again: NEXT called there)
    my $next = __SUB__; do { ($in, $again) = (1, 0); $body->($next); $in = 0 } while $again; return }->(); return }
sub each_async {   # $body->(ITEM, NEXT) for each item in turn (each may finish later), then $done->()
  my ($items, $body, $done) = @_; my $i = 0;
  loop_async(sub { my $next = shift; return $done->() if $i > $#$items; $body->($items->[$i++], $next) }) }
sub expand_str  { my ($c, $w, $k) = @_; expand($c, $w, 'str', sub { $k->($_[0][0]) }) }
sub expand_list {   # several words, one after another (each may see the effect of the one before); X89: those that
  my ($c, $ws, $how, $k) = @_; my @out; my $i = 0;   # expand_now takes, at once
  for (; $i <= $#$ws; $i++) { my $w = $ws->[$i]; my $f = ref $w ? expand_now($c, $w, $how) : [$w]; defined $f or last; $f or return;
                              push @out, @$f }
  return $k->(\@out) if $i > $#$ws;
  each_async([@$ws[$i .. $#$ws]], sub { my ($w, $next) = @_; expand($c, $w, $how, sub { push @out, @{$_[0]}; $next->() }) },
             sub { $k->(\@out) }) }

sub subst {   # $( list ): $k->(OUTPUT without trailing newlines) [XCU 2.6.3]
  my ($c, $list, $k) = @_;
  my ($r, $w) = new_pipe() or return msg($c, "pipe: $!", sub { $k->('') });
  my ($out, $st, $eof) = ('');
  my $done = sub { return unless $eof && defined $st; $c->{sh}{qsub} = $st; $k->($out =~ tr/\0//dr =~ s/\n+\z//r) };   # [XCU 2.6.3 NUL: unspec, as both; 2.9.1.3]
  my $d = derive($c, { %{$c->{map}}, 1 => $w }, jobs => 1, shell => sub { $st = shift; $done->() }); release($w);
  on_read($r, 65536, sub {
    return $eof = 1, release($r), $done->() unless defined $_[0];
    $out .= $_[0]; on_read($r, 65536, __SUB__) });
  x_list($d, $list, [$d], $d->{shell}{exit}) }

# $(( )): sh's integer arithmetic.  undef (after a message, and leaving the shell) on error. [XCU 2.6.4, 2.8.1]
sub arith {
  my ($c, $e) = @_; my $src = $e;
  my $unset; $e =~ s/\$\{?([A-Za-z_][A-Za-z_0-9]*|[0-9]+|[?!#\$])\}?/getvar($c, $1) \/\/ ($unset = '0')/ge;   # [XCU 2.6.4: parameters first]
  return if defined $unset;   # (set -u: the shell is ending; until D7 the expansion went on, as $unset is '0')
  if (defined(my $v = arith_now($c, $e))) { return $v }   # (X89)
  my @t = $e =~
    /\G\s*(0[xX][0-9a-fA-F]+|[0-9]+|[A-Za-z_][A-Za-z_0-9]*|<<=|>>=|<<|>>|<=|>=|==|!=|&&|\|\||[-+*\/%&^|]=|[-+*\/%<>&^|!~?:()=])/gc;
  my $err = sub { fail($c, 2, "arithmetic expression: $_[0]: \"$src\""); undef };
  return $err->('syntax error') if $e !~ /\G\s*\z/gc;
  # JU4 (post-0.12): the two parsers are named functions over these variables, set with local for this call, as test's
  # parser is written (before: two closures calling each other, kept from a cycle by weak references, E21).  Each
  # thread has its own interpreter, so its own copies of them.
  local our ($AC, @AT, $AP, $ABAD, $ADEAD, $ASKIP) = ($c, @t); $AP = 0; $ASKIP = 0;   # $ASKIP: inside the side of && || ?:
  my $v = arith_expr(0); $ABAD //= 'syntax error' if $AP <= $#AT;                       # that is not taken
  return if $ADEAD;   # a readonly variable: the shell is already ending
  if (ref $ABAD) { fail($c, 2, $$ABAD); return }   # set -u: an unset name (a message of its own) [XCU set -u]
  defined $ABAD ? $err->($ABAD) : $v }
{ use integer;
  my %bin = ('*' => 9, '/' => 9, '%' => 9, '+' => 8, '-' => 8, '<<' => 7, '>>' => 7, '<' => 6, '<=' => 6,
             '>' => 6, '>=' => 6, '==' => 5, '!=' => 5, '&' => 4, '^' => 3, '|' => 2, '&&' => 1, '||' => 0);
  # X89 (post-0.14): the binary operators as functions (until then each through a string eval: a third of the time of a
  # $(( )) with one operator); ~ & ^ | on the numbers, not on the digits as strings (X101) [XCU 2.6.4: C's operators]
  my %op = ('*' => sub { $_[0] * $_[1] }, '/' => sub { $_[0] / $_[1] }, '%' => sub { $_[0] % $_[1] },
    '+' => sub { $_[0] + $_[1] }, '-' => sub { $_[0] - $_[1] }, '<<' => sub { $_[0] << $_[1] }, '>>' => sub { $_[0] >> $_[1] },
    '&' => sub { (0 + $_[0]) & (0 + $_[1]) }, '^' => sub { (0 + $_[0]) ^ (0 + $_[1]) }, '|' => sub { (0 + $_[0]) | (0 + $_[1]) },
    '<' => sub { $_[0] < $_[1] ? 1 : 0 }, '<=' => sub { $_[0] <= $_[1] ? 1 : 0 }, '>' => sub { $_[0] > $_[1] ? 1 : 0 },
    '>=' => sub { $_[0] >= $_[1] ? 1 : 0 }, '==' => sub { $_[0] == $_[1] ? 1 : 0 }, '!=' => sub { $_[0] != $_[1] ? 1 : 0 });
  our ($AC, @AT, $AP, $ABAD, $ADEAD, $ASKIP);
  sub arith_unary {
    my $x = $AT[$AP++] // return +($ABAD //= 'syntax error') && 0;
    return -arith_unary() if $x eq '-'; return +arith_unary() if $x eq '+';
    return !arith_unary() ? 1 : 0 if $x eq '!'; return ~(0 + arith_unary()) if $x eq '~';   # (X101: a number's bits) [XCU 2.6.4]
    if ($x eq '(') { my $v = arith_expr(0); ($AT[$AP++] // '') eq ')' or $ABAD //= 'syntax error'; return $v }
    if ($x =~ /^[0-9]/) {   # a constant: decimal, octal, hexadecimal; 08 is none (until D7: 0, with a Perl warning) [XCU 2.6.4]
      return arith_const($x) if $x =~ /^(?:0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)\z/;
      $ABAD //= 'syntax error'; return 0 }
    return arith_var($x) if $x =~ /^[A-Za-z_]/;
    $ABAD //= 'syntax error'; 0 }
  sub arith_now {   # X89 (post-0.14): NAME or a decimal constant, + - or *, NAME or a decimal constant, each value a decimal
    # of at most 18 digits without leading zeros (a NAME's maybe after '-', or empty or unset: 0): at once, as below; else
    # undef, with nothing done (a NAME unset under set -u, another value: as below, for the message)
    my ($c, $e) = @_;
    $e =~ /^\s*([A-Za-z_][A-Za-z_0-9]*|0|[1-9][0-9]{0,17})\s*([-+*])\s*([A-Za-z_][A-Za-z_0-9]*|0|[1-9][0-9]{0,17})\s*\z/ or return;
    my ($o, @v) = ($2, $1, $3);
    for (@v) { next if /^[0-9]/; return if $c->{sh}{opt}{u} && !isset($c, $_);
               my $v = var($c, $_); $v =~ /^-?(?:0|[1-9][0-9]{0,17})\z/ ? ($_ = $v) : $v eq '' ? ($_ = 0) : return }
    $op{$o}->(@v) }
  sub arith_const { my $x = shift; no warnings 'portable'; $x =~ /^0[xX]/ ? hex $x : $x =~ /^0/ ? oct $x : $x }   # 64-bit, as dash
  sub arith_var {   # a variable's value in $(( )): what the expression would make of its text, a constant with a sign (D7;
    # x=0x10, x=010: until D7 "not a number"), so $((x)) and $(($x)) agree [XCU 2.6.4]
    my $n = shift;
    if ($AC->{sh}{opt}{u} && !isset($AC, $n)) { $ABAD //= \"$n: parameter not set" unless $ASKIP; return 0 }   # (D7; dash: 0) [XCU set -u]
    my $v = var($AC, $n); return 0 if $v =~ /^\s*\z/;   # unset or empty: 0, as both shells [XCU 2.6.4 unspec: as both]
    if ($v =~ /^\s*([-+]?)(0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)\s*\z/) { my $a = arith_const($2); return $1 eq '-' ? -$a : $a }
    $ABAD //= "$n: not a number" unless $ASKIP; 0 }   # (X42: no Perl warning) [XCU 2.6.4: not recognized: the expansion fails]
  sub arith_expr {
    my $min = shift;
    if (!$min && ($AT[$AP] // '') =~ /^[A-Za-z_]/ && ($AT[$AP + 1] // '') =~ /^(?:<<|>>|[-+*\/%&^|])?=\z/) {   # NAME op= EXPR,
      # right to left
      my ($n, $op) = @AT[$AP, $AP + 1]; $AP += 2; my $r = arith_expr(0); $op =~ s/=\z//;
      my $o = $op ne '' ? arith_var($n) : 0;   # (x op= reads x: set -u, a constant as above; until D7 the text as it was)
      $r = $op =~ m{^[/%]\z} && !$r ? do { $ABAD //= 'division by zero'; undef } : $op{$op}->($o, $r) if $op ne '';
      $ASKIP or $ADEAD or setvar($AC, $n, $r) or $ADEAD = 1; return $r }
    my $l = arith_unary();
    while (defined(my $op = $AT[$AP])) {
      if ($op eq '?' && $min <= 0) {
        $AP++; my $a = do { local $ASKIP = $ASKIP || !$l; arith_expr(0) };
        ($AT[$AP++] // '') eq ':' or $ABAD //= 'syntax error';
        my $b = do { local $ASKIP = $ASKIP || $l; arith_expr(0) }; $l = $l ? $a : $b; next }
      my $pr = $bin{$op}; last unless defined $pr && $pr >= $min; $AP++;
      my $r = do { local $ASKIP = $ASKIP || ($op eq '&&' ? !$l : $op eq '||' ? $l : 0); arith_expr($pr + 1) };
      if    ($op eq '&&') { $l = $l && $r ? 1 : 0 } elsif ($op eq '||') { $l = $l || $r ? 1 : 0 }
      elsif ($op =~ m{^[/%]\z} && !$r) { $ABAD //= 'division by zero' unless $ASKIP; $l = 0 }
      else { $l = $op{$op}->($l, $r) } }
    $l } }

# ------------------------------------------------------------------ the tree
# x_*($c, NODE, $tail, $k): run NODE in context $c, then $k->(STATUS).  $tail: the contexts to
# release as soon as the last process NODE can start has started (undef: something may follow).
sub after_start { release_ctx($_) for @{$_[0] // []} }

# X89 (post-0.14): a step that ended at once calls its continuation at once (until then each ended with a turn of the
# event loop, defer); the steps of a list, an and-or list, a case's items go on in a plain loop (loop_async), so the
# Perl stack stays as deep as the text is nested, however long a list.  Turns are kept where they are needed: a loop's
# next round (sub loop: the stack stays bounded however many rounds, and the other parts of a pipeline that run in
# this process get theirs), break and continue, a function's or dot script's return, the end of a pipeline's element.
sub x_list {   # ($i, $st: where to go on, and the status so far: for the shortcut of a list of one and-or list)
  my ($c, $l, $tail, $k, $i, $st) = @_; $i //= 0; $st //= 0;
  if (@$l == 1 && !$i) {   # one and-or list, no signal's action pending: no loop (X89)
    my $p = $c->{sh}{pend};
    return x_andor($c, $l->[0], $tail, sub { my $st = shift; my $p = $c->{sh}{pend};
      !$c->{intrap} && ($p && @$p || $c->{sh}{tbusy}) ? x_list($c, $l, $tail, $k, 1, $st) : $k->($st) })
      unless !$c->{intrap} && ($p && @$p || $c->{sh}{tbusy}) }
  loop_async(sub { my $next = shift; my $p = $c->{sh}{pend}; my $ign = $c->{sh}{eign};   # (and set -e's mark, x_andor)
    return Proc::ShellSpawn::Large::run_pending($c, sub { @{$c->{sh}}{qw(q eign)} = ($st, $ign); $next->() })
      if !$c->{intrap} && ($p && @$p || $c->{sh}{tbusy});   # X19 [XCU 2.12; trap: $? kept]
    return $k->($st) if $i > $#$l;
    x_andor($c, $l->[$i++], $i > $#$l ? $tail : undef, sub { $st = shift; $next->() }) }) }

sub x_andor {
  my ($c, $ao, $tail, $k) = @_;
  return x_bg($c, [@$ao[0 .. $#$ao - 1]], $k) if $ao->[-1] eq '&';
  if (@$ao == 1) {   # one pipeline: no loop (X89); the end as below
    $c->{sh}{eign} = 0;
    return x_pipeline($c, $ao->[0], $tail, sub { my $st = shift;
      my $ign = $st && (!ref $ao->[0][0] || compound($ao->[0]) && $c->{sh}{eign}); $c->{sh}{eign} = $ign ? 1 : 0;
      return leave($c, $st) if $st && $c->{sh}{opt}{e} && !$c->{cond} && !$ign;
      $k->($st) }) }
  my ($i, $ran, $st, $cc) = (0, -1, 0);   # ($cc: the condition's context, made when there is one, X89)
  loop_async(sub { my $next = shift;
    $i += 2 while $i > 0 && $i <= $#$ao && ($ao->[$i - 1] eq '&&') != ($st == 0);   # [XCU 2.9.3]
    if ($i > $#$ao) {   # set -e: the last pipeline failed, not negated, not in a condition, and not a compound command
      # (but a subshell) whose status came from a failure while -e was ignored; $c->{sh}{eign} marks such a status [XCU set -e]
      my $ign = $st && ($ran != $#$ao || !ref $ao->[-1][0] || compound($ao->[-1]) && $c->{sh}{eign});
      $c->{sh}{eign} = $ign ? 1 : 0;
      return leave($c, $st) if $st && $c->{sh}{opt}{e} && !$c->{cond} && !$ign;
      return $k->($st) }
    if ($ran >= 0 && !$c->{intrap}) {   # X110: a signal caught while a pipeline ran: its action runs when that pipeline has
      my $p = $c->{sh}{pend};           # ended, before the list's next one (until then: after the whole and-or list) [XCU 2.12; trap: $? kept]
      if ($p && @$p || $c->{sh}{tbusy}) { my $ign = $c->{sh}{eign};
        return Proc::ShellSpawn::Large::run_pending($c, sub { @{$c->{sh}}{qw(q eign)} = ($st, $ign); $next->() }) } }
    my $p = $ao->[$ran = $i]; $i += 2;
    $c->{sh}{eign} = 0 if $i > $#$ao;   # (set again by the last and-or list a compound command runs; a failed redirection: not)
    x_pipeline($i > $#$ao ? $c : ($cc //= cond($c)), $p, $i > $#$ao ? $tail : undef, sub { $st = shift; $next->() }) }) }
sub cond { +{ %{$_[0]}, cond => 1, held => 0 } }   # a context whose commands do not trigger set -e [XCU set -e]
sub compound {   # the pipeline is one compound command other than a subshell [XCU set -e; 2.9.4]
  my $p = shift; @$p == 1 && ref $p->[0] && !$p->[0]{argv} && grep exists $p->[0]{$_}, qw(group if while until for case) }

sub x_bg {   # chain & : its own shell and job, fd 0 from /dev/null [XCU 2.9.3.1]
  my ($c, $ao, $k) = @_;
  my $null = open_end($c, '/dev/null', '<') or return msg($c, "/dev/null: $!", done($k, 2));
  my $job = { pids => [] }; $JOBS{$job} = $job; push @{$c->{sh}{jobl}}, $job;
  $job->{id} = ++$c->{sh}{jobs};
  my $d = derive($c, { %{$c->{map}}, 0 => $null }, shell => sub {
    tr_("background job $job->{id}: done, status $_[0]"); delete $JOBS{$job};
    $job->{sig} = $SIGDEATH if $SIGDEATH && $_[0] == 128 + $SIGDEATH;   # its last command's process was ended by a signal
    $job->{st} = shift; $_->() for splice @{$job->{waiters} // []} });   # for the wait builtin
  release($null);
  $d->{sh}{job} = $job;         # shared by the job's shells: its first process becomes $!
  x_andor($d, $ao, [$d], $d->{shell}{exit});
  $c->{sh}{bang} = $job;   # [XCU 2.5.2 !: pipeline's first; both: last]
  $c->{sh}{q} = 0; $k->(0) }   # [XCU 2.9.3.1]

sub x_pipeline {
  my ($c, $p, $tail, $k) = @_;
  my @cmd = @$p; my $neg = !ref $cmd[0] && shift @cmd; $c = cond($c) if $neg;
  my $kk = sub { my $st = $neg ? ($_[0] ? 0 : 1) : $_[0]; $c->{sh}{q} = $st; $k->($st) };   # [XCU 2.9.2 (pipefail: parser refuses)]
  return x_cmd($c, $cmd[0], $tail, $kk) if @cmd == 1;
  my (@ends, @d, @st); my $left = @cmd;
  for (1 .. $#cmd) { push @ends, [new_pipe()]; @{$ends[-1]} or return msg($c, "pipe: $!", sub { $kk->(2) }) }
  for my $j (0 .. $#cmd) {   # each element: a shell of its own, fds 0 and 1 on the pipes [XCU 2.13; 2.9.2]
    my %m = %{$c->{map}};
    $m{0} = $ends[$j - 1][0] if $j; $m{1} = $ends[$j][1] if $j < $#cmd;
    my $done = sub { $st[$j] = shift; defer($kk, $st[-1]) unless --$left };   # [XCU 2.9.2: may wait for all]
    $d[$j] = derive($c, \%m, jobs => 1, shell => $done) }
  release($_) for map @$_, @ends;           # the creator's holds: only the elements' remain
  x_cmd($d[$_], $cmd[$_], [$d[$_]], $d[$_]{shell}{exit}) for 0 .. $#cmd;
  after_start($tail) }

sub x_cmd {
  my ($c, $x, $tail, $k) = @_;
  $SIGDEATH = 0;   # (a status from here on is this command's, not that of the child a signal ended)
  $c->{sh}{vars}{LINENO} = $x->{line} if $x->{line};   # G8 (rule E, as bash): the line where the command starts [XCU 2.5.3 LINENO unspec: G8]
  return x_simple($c, $x, $tail, $k) if $x->{argv};
  return with_redirs($c, $x->{redir}, undef, $k, sub { x_cd($_[0], $x, $_[2]) }) if exists $x->{cd};   # cd with redirections
    # (post4-0.03)
  return $x->{redir} ? with_redirs($c, $x->{redir}, undef, $k, sub { x_set($_[0], $x, $_[2]) }) : x_set($c, $x, $k) if $x->{set};   # (D2: as dash, redirect
    # first; failed: no setting, status 2; the values are expanded with the redirections in force; JH2, post-0.12) [XCU 2.9.1.1: may swap 3, 4]
  return handler('Proc::ShellSpawn::Large::x_rest')->($c, $x, $tail, $k) if exists $x->{rest};   # P1
  if (my ($h) = $x->{ext} // map $KIND{$_}, grep exists $x->{$_}, sort keys %KIND) { return handler($h)->($c, $x, $tail, $k) }
  with_redirs($c, $x->{redir}, $tail, $k, sub {
    my ($c, $tail, $k) = @_;
    if (my $l = $x->{group}) { return x_list($c, $l, $tail, $k) }
    if (my $l = $x->{sub}) {   # [XCU 2.9.4.1]
      my $d = derive($c, { %{$c->{map}} }, shell => $k);
      return x_list($d, $l, [$d, @{$tail // []}], $d->{shell}{exit}) }
    return x_if($c, $x->{if}, $tail, $k) if $x->{if};
    return x_while($c, $x, $k) if $x->{while} || $x->{until};
    return x_for($c, $x, $k) if exists $x->{for};
    return x_case($c, $x, $tail, $k) if exists $x->{case};
    die "Proc::ShellSpawn: unknown command node" }) }

sub x_if {
  my ($c, $arms, $tail, $k) = @_; my $i = 0;
  loop_async(sub { my $next = shift;
    return $k->(0) if $i > $#$arms;   # [XCU 2.9.4.4]
    return x_list($c, $arms->[$i], $tail, $k) if $i == $#$arms;       # else
    my $then = $arms->[$i + 1]; $i += 2;
    x_list(cond($c), $arms->[$i - 2], undef, sub { $_[0] ? $next->() : x_list($c, $then, $tail, $k) }) }) }

sub loop {   # runs $iter->(CONTEXT, NEXT, END) per iteration, with break and continue; each next round from the event
  # loop's queue (defer, X89) [XCU 2.9.4.5]
  my ($c, $k, $iter) = @_; my ($st, $ign) = (0, 0);   # $ign: set -e's mark of $st, kept past the condition (x_andor)
  my $rec = { scope => [] };
  my $lc = { %$c, loops => [@{$c->{loops}}, $rec] };
  my $end = sub { release_all($rec->{scope}); delete @$rec{qw(brk cont)}; $c->{sh}{eign} = $ign unless @_; $k->(@_ ? shift : $st) };
  $rec->{brk} = sub { $end->(0) };
  sub { my $next = __SUB__; release_all($rec->{scope}); $rec->{scope} = [];
        $rec->{cont} = sub { $st = 0; $next->() }; $iter->($lc, sub { ($st, $ign) = (shift, $c->{sh}{eign}); defer($next) }, $end) }->() }

sub x_while {   # [XCU 2.9.4.5, 2.9.4.6]
  my ($c, $x, $k) = @_; my $until = exists $x->{until};
  loop($c, $k, sub { my ($c, $next, $end) = @_;
    x_list(cond($c), $x->{while} // $x->{until}, undef, sub {
      ($_[0] == 0) != $until ? x_list($c, $x->{do}, undef, $next) : $end->() }) }) }

sub x_for {
  my ($c, $x, $k) = @_;
  expand_list($c, $x->{in} // [[['"$', '@']]], 'argv', sub {   # [XCU 2.9.4.2]
    my @w = @{$_[0]};
    loop($c, $k, sub { my ($c, $next, $end) = @_;
      return $end->() unless @w;
      setvar($c, $x->{for}, shift @w) or return; x_list($c, $x->{do}, undef, $next) }) }) }

sub x_case {   # fall => [N, ...]: the items ending in ';&' (P24): the next item's list runs too [XCU 2.9.4.3]
  my ($c, $x, $tail, $k) = @_; my @in = @{$x->{in}}; my %fall = map +($_ => 1), @{$x->{fall} // []}; my $n = -1;
  expand_str($c, $x->{case}, sub { my $s = shift;
    loop_async(sub { my $next = shift; return $k->(0) unless @in;   # [XCU 2.9.4.3]
      my ($pats, $l) = splice @in, 0, 2; $n++; my @p = @$pats;
      loop_async(sub { my $again = shift; return $next->() unless @p;
        pattern_re($c, shift @p, sub { return $again->() unless ($_[1] ? u8dec($s) : $s) =~ $_[0];
          my @l = $l; while ($fall{$n} && @in) { push @l, (splice @in, 0, 2)[1]; $n++ }
          loop_async(sub { my $more = shift; x_list($c, shift @l, @l ? (undef, $more) : ($tail, $k)) }) }) }) }) }) }

sub pattern_re {   # a case (or ${N%p}) pattern as a regex anchored at both ends: quoted parts literal.  The whole
  my ($c, $w, $k) = @_;   # pattern is put together first, quoted text escaped, so that a bracket expression may span Parts [XCU 2.14.1]
  my @parts = ref $w ? @$w : ($w); my $g = ''; my $i = 0;
  loop_async(sub { my $next = shift;
    if ($i > $#parts) {   # (a UTF-8 locale: over characters, and the caller decodes what it matches; $k's second argument says so)
      my $u = u8ctype($c); $g = u8dec($g) if $u;
      return $k->(eval { my $re = glob_re($g); $u ? qr/\A$re\z/su : qr/\A$re\z/s } // do { (my $t = $g) =~ s/\\(.)/$1/gs; qr/\A\Q$t\E\z/s }, $u) }
    my $x = $parts[$i++];
    return $g .= glob_quote($x), $next->() unless ref $x;
    if ($x->[0] eq '*') { $g .= $x->[1]; return $next->() }
    expand($c, [$x], 'str', sub { $g .= $x->[0] =~ /^"/ ? glob_quote($_[0][0]) : $_[0][0]; $next->() }) }) }
sub glob_re {   # a glob pattern (quoted characters escaped with '\') as a regex (? is what the regex's . is: a byte, or, for a pattern decoded in a UTF-8 locale, a character) [XCU 2.14.1]
  my $g = shift; my $re = '';
  while ($g =~ /\G(?:(\*)|(\?)|\[([!^]?)(\]?(?:\\.|\[:[a-z]+:\]|[^\]\\])*)\]|\\(.)|(.))/gcs) {
    $re .= defined $1 ? '.*' : defined $2 ? '.' : defined $4 ? bracket_re($3, $4) : quotemeta($5 // $6) }
  $re }
sub bracket_re {   # the members of a bracket expression: classes and ranges kept, every other character literal [XCU 2.14.1; \ inside: unspec, as both]
  my ($neg, $b) = @_; my $o = '';
  while ($b =~ /\G(?:(\[:[a-z]+:\])|\\(.)|(-)|(.))/gcs) { $o .= defined $1 ? $1 : defined $3 ? '-' : quotemeta($2 // $4) }
  '[' . ($neg ? '^' : '') . $o . ']' }

sub setvar {   # 1, or 0 after ending the shell (a readonly variable, as dash) [XCU 2.8.1]
  my ($c, $n, $v) = @_; my $sh = $c->{sh};
  return do { fail($c, 2, "$n: is read only"); 0 } if $sh->{ro}{$n};
  %{$sh->{hash}} = () if $n eq 'PATH' && $sh->{hash};   # every assignment to PATH clears the remembered paths, as dash (H) [XCU hash; 2.9.1.4 1.e.i]
  $sh->{exp}{$n} = 1 if $sh->{opt}{a}; $sh->{vars}{$n} = $v; 1 }   # [XCU set -a]

sub x_set {   # NAME=value ... alone (with redirections: through with_redirs, in x_cmd; rule E: category effect) [XCU 2.9.1.2]
  my ($c, $x, $k) = @_; my @s = @{$x->{set}};
  delete $c->{sh}{qsub}; my %log;   # the settings as made, for $ONBUILTIN (measurement)
  my $now = sub {   # X89: the values expand_now takes, at once; true when all are set
    while (@s) { my $f = ref $s[1] ? expand_now($c, $s[1], 'str') : [$s[1]]; defined $f or return 0; $f or return;
                 my $n = shift @s; shift @s; setvar($c, $n, $log{$n} = $f->[0]) or return }
    $ONBUILTIN->('x_set', [], {%log}) if $ONBUILTIN; 1 };
  my $all = $now->() // return; return $k->($c->{sh}{qsub} // 0) if $all;   # [XCU 2.9.1.3]
  loop_async(sub { my $next = shift;
        my $all = $now->() // return; return $k->($c->{sh}{qsub} // 0) if $all;
        my ($n, $w) = splice @s, 0, 2;
        expand_str($c, $w, sub { $log{$n} = $_[0]; setvar($c, $n, shift) or return; $next->() }) }) }

# cd with more than one operand (R3, 2026-12-03; rule E's row cdargs): POSIX leaves it to the application (XBD 12.1: cd's
# synopsis allows one operand).  PROC_SHELLSPAWN_CD_EXTRA_OPERANDS, or $CD_EXTRA_OPERANDS at run time: error (the default:
# "cd: too many arguments", status 1, as bash) or ignore (cd takes the first operand and ignores the others, as dash; so
# cd - x is cd -); either way whether the operands are written in the text or made by an expansion (X54, X80). [XBD 12.1: unspec; rule E, R3]
# POSIX: error and ignore both conform: a conforming application gives cd one operand at most (XBD 12.1: "the
# relationships between arguments depicted in the SYNOPSIS sections are mandatory requirements placed on conforming
# applications"; cd [-L] [directory], cd -P [-e] [directory]).
our $CD_EXTRA_OPERANDS = $ENV{PROC_SHELLSPAWN_CD_EXTRA_OPERANDS} || 'error';
die "PROC_SHELLSPAWN_CD_EXTRA_OPERANDS: '$CD_EXTRA_OPERANDS' is neither error nor ignore\n"
  unless $CD_EXTRA_OPERANDS =~ /\A(?:error|ignore)\z/;
sub x_cd {   # [XCU cd; CDPATH set: parser refuses]
  my ($c, $x, $k) = @_;
  my $go = sub {
    my @f = @_; $ONBUILTIN->('x_cd', ['cd', ($x->{cd_p} ? '-P' : ()), @f], {}) if $ONBUILTIN;   # (measurement)
    my $phys = $x->{cd_p};
    unless ($x->{cd_dd}) {   # X80: options made by an expansion are read from the fields, as both shells read them: -L, -P
      while (@f && $f[0] =~ /^-./) {   # (the last counts), -e (D7; dash refuses it), --; any other is an error, status 2, as both (bash's own -@: as dash, A5) [XCU cd OPTIONS; 12.2]
        my $o = shift @f; last if $o eq '--';
        return msg($c, "cd: Illegal option -$1", done($k, 2)) if $o =~ /^-[LPe]*([^LPe])/;
        $phys = $_ eq 'P' for $o =~ /[LP]/g } }   # (-e: cd -P here fails when it cannot tell the path, so -e changes nothing) [XCU cd OPTIONS -e]
    my $extra = $CD_EXTRA_OPERANDS // '';   # (R3; read at run time)
    die "Proc::ShellSpawn: \$CD_EXTRA_OPERANDS '$extra' is neither error nor ignore\n" unless $extra =~ /\A(?:error|ignore)\z/;
    splice @f, 1 if $extra eq 'ignore';   # the first operand alone, as dash; then everything as with one operand [XBD 12.1: R3]
    my $d = @f ? $f[0] : var($c, 'HOME');   # [XCU cd 2]
    my $dash = @f == 1 && $d eq '-' and $d = var($c, 'OLDPWD');   # cd -: back, and print where [XCU cd OPERANDS -]
    $d = '.' if $dash && $d eq '';   # X74: cd - with OLDPWD empty or unset is cd ., so OLDPWD becomes this directory, and it
      # prints the directory, as dash (A5; bash: "OLDPWD not set", status 1) [XCU cd OPERANDS - unspec (OLDPWD not absolute): A5]
    return msg($c, "cd: too many arguments", done($k, 1)) if @f > 1;   # as bash (rule E; R3: the default), also when an expansion
      # gives the extra fields at run time (X54); counted after the expansion of every operand word and the options (X80) [XCU cd unspec: rule E]
    return msg($c, "cd: null directory", done($k, 1)) if @f && $d eq '';   # an empty operand (D7; both shells take it as .,
      # X74); status 1, as the other errors of cd's operands here [XCU cd OPERANDS: '']
    return msg($c, "cd: HOME not set", done($k, 1)) if !@f && !isset($c, 'HOME');   # as bash (rule E; N4) [XCU cd 1 impl-def: rule E]
    $d = '.' if !@f && $d eq '';   # HOME empty: stays, as both shells (X45), and OLDPWD becomes this directory (X74) [XCU cd 1 impl-def: as both]
    my $new = path_in($c, $d);   # (an operand starting with - is a directory's name here: after --, as both shells) [XCU cd 3, 6, 7]
    if ($phys) { $new = -d $new && Cwd::realpath($new) }   # cd -P: symbolic links resolved, '..' physical (P6) [XCU cd 10]
    else {   # (Windows: the drive or the //server/share stays in front)
      my ($pre, $rest) = $WIN && $new =~ m{^([A-Za-z]:|[/\\]{2}[^/\\]+[/\\][^/\\]+)(.*)}s ? ($1 =~ tr{\\}{/}r, $2) : ('', $new);
      my @p; for (split $SEP, $rest) { next if $_ eq '' or $_ eq '.';   # dot-dot: the component before it must be a directory
        if ($_ ne '..') { push @p, $_; next }                              # (D7; dash: no check; bash --posix: 1) [XCU cd 8.b.i]
        @p or next; -d($pre . '/' . join('/', @p)) or return msg($c, "cd: can't cd to $d", done($k, 2)); pop @p }
      $new = $pre . '/' . join '/', @p }
    $new && -d $new && ($WIN || -x _) or return msg($c, "cd: can't cd to $d", done($k, 2));   # X44: and searchable, as both shells [XCU cd 10]
    # readonly OLDPWD or PWD: cd fails, a regular builtin's error (the shell goes on): as dash, OLDPWD readonly changes nothing,
    # PWD readonly changes the directory and OLDPWD, not PWD (A5) [XBD 8.1 readonly: cd fails; XCU 2.15: no abort]
    return msg($c, "cd: OLDPWD: is read only", done($k, 2)) if $c->{sh}{ro}{OLDPWD};
    setvar($c, OLDPWD => $c->{sh}{cwd}) or return; $c->{sh}{cwd} = $new;
    return msg($c, "cd: PWD: is read only", done($k, 2)) if $c->{sh}{ro}{PWD};
    setvar($c, PWD => $new) or return;   # [XCU cd 9, 11]
    $dash ? put($c, 1, "$new\n", done($k, 0)) : $k->(0) };   # [XCU cd STDOUT]
  defined $x->{cd} ? expand_list($c, [$x->{cd}, @{$x->{cd_more} // []}], 'argv', sub { $go->(@{$_[0]}) }) : $go->() }   # X80

sub x_simple {
  my ($c, $x, $tail, $k) = @_;
  delete $c->{sh}{qsub};
  # X89 (post-0.14): no settings, no redirections, not exec: the words (at once where expand_now takes them), then the
  # command in the context's own map, without the steps below [XCU 2.9.1.1]
  return expand_list($c, $x->{argv}, 'argv', sub { simple_run($c, $x, $tail, $k, $k, {}, [], $_[0], $c->{map}, []) })
    unless $x->{env} || $x->{redir} || $x->{exec};
  my $k0 = $k; $k = sub { leave($c, shift) } if $x->{exec};   # exec cmd: then the shell ends [XCU exec]
  my @env = @{$x->{env} // []}; my %env; my @names = @env[grep !($_ % 2), 0 .. $#env];
  my $settings = sub {   # NAME=value before the command, left to right, each seeing the ones before [XCU 2.9.1.2 unspec: as both]
    my ($next, $m, $opened) = @_;   # after the redirections: expanded with them in force (as dash), and their ends $opened
    my $base = !$m ? $c : { %$c, map => $m,   # released if an expansion ends the shell [XCU 2.8.1]
      shell => { %{$c->{shell}}, exit => sub { release($_) for @$opened; $c->{shell}{exit}->(@_) } } };
    loop_async(sub { my $again = shift; return $next->() unless @env;
          my ($n, $w) = splice @env, 0, 2;
          my $v = { %$base, sh => { %{$c->{sh}}, vars => { %{$c->{sh}{vars}}, %env } } };
          expand_str($v, $w, sub { $env{$n} = shift;
            $c->{sh}{qsub} = $v->{sh}{qsub} if exists $v->{sh}{qsub}; $again->() }) }) };
  my $run = sub { simple_run($c, $x, $tail, $k, $k0, \%env, \@names, @_) };
  expand_list($c, $x->{argv}, 'argv', sub {   # the words first [XCU 2.9.1.1 step 2]
    my $argv = shift; my $redirs = $x->{redir} // [];   # (JH2: every word expanded to nothing, the redirections are still done)
    # no command name, or a special builtin (exec too): the settings expanded before the redirections, as before D7; else after
    # them, as dash always does [XCU 2.9.1.1: steps 3, 4; may be reversed here]
    return $settings->(sub { redirect($c, $redirs, sub { $run->($argv, @_) }) }) if !@$argv || $x->{exec} || $SPECIAL{$argv->[0]};
    redirect($c, $redirs, sub { my ($m, $opened) = @_;
      $m ? $settings->(sub { $run->($argv, $m, $opened) }, $m, $opened) : $run->($argv) }) }) }

our %SAMECTX = map +($_ => 1),   # X89: builtins that neither change nor release their context, nor keep it (simple_run)
  qw(Proc::ShellSpawn::b_colon Proc::ShellSpawn::b_break Proc::ShellSpawn::b_read Proc::ShellSpawn::Large::b_test);
sub simple_run {   # the command, once its words, redirections and settings are expanded (x_simple)
  my ($c, $x, $tail, $k, $k0, $env, $names, $argv, $m, $opened) = @_; my @argv = @$argv; my %env = %$env; my @names = @$names;
  if (!$m) { return @argv && $SPECIAL{$argv[0]} ? leave($c, 2) : $k->(2) }   # [XCU 2.8.1]
  if (my ($n) = grep $c->{sh}{ro}{$_}, @names) {   # a setting of a readonly variable, for any command: the shell ends, as dash
    # (bash --posix: status 1); the message through the command's redirections, as dash [XCU 2.9.1.2; 2.8.1: variable assignment error]
    return msg({ %$c, map => $m }, "$n: is read only", sub { release($_) for @$opened; leave($c, 2) }) }
  %{$c->{sh}{hash}} = () if exists $env{PATH};   # PATH=... before a command: the remembered paths go too, as dash (H) [XCU 2.9.1.4 1.e.i]
  if ($x->{exec} && !@argv) {   # X75: exec, and its words expanded to nothing: as exec alone; the redirections and
    setvar($c, $_, $env{$_}) or return for sort keys %env;   # the settings stay, the shell goes on (both shells) [XCU exec]
    keep_map($c, $m, $opened); return $k0->(0) }
  unless (@argv) {   # no command name: the settings are made in this shell, as both shells (they were lost) [XCU 2.9.1.2, 2.9.1.3]
    setvar($c, $_, $env{$_}) or return for @names;
    release($_) for @$opened; return $k->($c->{sh}{qsub} // 0) }
  if (my $e = !$x->{exec} && ($c->{sh}{cmd}{$argv[0]}   # a function or a builtin, in this process; not after exec, which
                              // ($x->{fn} ? ['Proc::ShellSpawn::Large::b_late'] : cmd_of($argv[0])))) {   # runs only a
    # program, as both shells (X56) [XCU 2.9.1.4 1.c, 1.d; exec]
    # a context holds its fds until it is done; in the context's own map (X89, x_simple's shortcut) a copy that holds
    # nothing: the context's holds outlast the command; the context itself for the builtins of %SAMECTX
    my $own = $m == $c->{map}; my $d = !$own ? derive($c, $m) : $SAMECTX{$e->[0]} ? $c : { %$c, held => 0 };
    release($_) for @$opened;
    $ONBUILTIN->($e->[0], \@argv, {%env}) if $ONBUILTIN;   # (measurement: doc/large-subset/tools/large-subset-builtins.pl)
    if ($SPECIAL{$argv[0]}) { setvar($c, $_, $env{$_}) or return for sort keys %env; %env = () }   # these settings stay [XCU 2.9.1.2]
    return handler($e->[0])->($d, \@argv, \%env, $own ? $k : sub { release_ctx($d); $k->(@_) }, $e->[1]) }
  @argv = printf_zero(@argv) if $argv[0] eq 'printf';
  my $node = spawn($c, $m, \@argv, \%env, $k, undef, $x->{exec} && 'exec: ');
  $c->{sh}{job}{first} //= $node->{pid} if $node && $c->{sh}{job};
  release($_) for @$opened; after_start($tail) }
sub printf_zero {   # the 0 flag of %s, %c, %b dropped from printf's format, as both shells (glibc's printf(3) ignores it; the
  my @a = @_;       # flag is undefined for them in C and POSIX); the program printf (coreutils) refuses it
                    # (decision Z0, 2026-11-05) [XCU printf: XBD 5, not at hand: Z0]
  my $i = ($a[1] // '') eq '--' ? 2 : 1;
  return @a unless defined $a[$i] && $a[$i] !~ /^-/;   # printf -v ...: the program's, as decided (Q2)
  $a[$i] =~ s{%(%|([-+ #0']*)(\*|[0-9]*)((?:\.(?:\*|[0-9]*))?)([a-zA-Z]))}{
    my ($all, $fl, $w, $p, $cv) = ($1, $2, $3, $4, $5);
    defined $cv && $cv =~ /^[scb]\z/ ? '%' . ($fl =~ tr/0//dr) . $w . $p . $cv : "%$all" }ge;
  @a }
sub ok_num {   # NV1 (the user, 2026-11-10; X42): an operand of exit, return, break, continue known only at run time is a
  # number as dash takes it: digits, maybe after +, at most 2^31-1, at least $min; else an error, status 2, as the shells [XCU exit, break: unspec: NV1]
  my ($v, $min) = @_; defined $v && $v =~ /^\+?[0-9]+\z/ && $v <= 2147483647 && $v >= $min }
sub b_colon { my ($c, $argv, $env, $k) = @_; $k->(0) }   # : [XCU colon]
sub sfail { handler('Proc::ShellSpawn::Large::sfail')->(@_) }   # a special builtin's error: ends the shell, unless run by command
sub b_exit {
  my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv;
  return leave($c, $c->{trapq} // $c->{sh}{q}) unless @a;   # ending a trap action: $? before the action (D7; trapq: run_trap,
    # shell_exit) [XCU exit]
  return sfail($c, 2, "exit: Illegal number: $a[0]") unless ok_num($a[0], 0);   # NV1 (X42): known only at run time, as the shells;
    # through command: the message and status 2, the shell goes on (sfail; D7) [XCU 2.8.1, note 1]
  leave($c, $a[0] % 256) }   # exit 1000: 232, as both shells (parser item P4) [XCU exit unspec: as both]
sub b_break {   # break and continue
  my ($c, $argv, $env, $k) = @_; my ($n, @a) = @$argv;
  my $l = $c->{loops}; my $j = @a ? $a[0] : 1;
  return sfail($c, 2, "$n: Illegal number: $j") unless ok_num($j, 1);   # NV1: 0, -1, x1 (bash goes on after 0: dash's way); through
    # command: the shell goes on (sfail; D7) [XCU 2.8.1, note 1; A5]
  $j += 0;
  return leave($c, 0) unless @$l;   # the loop is outside this subshell: it ends the subshell, as dash (rule E, post-0.04) [XCU break unspec: rule E]
  $j = @$l if $j > @$l;   # more than the loops: the outermost (D7; before: it ended the shell, X99) [XCU break, continue]
  drop_loops(@$l[$#$l - $j + 2 .. $#$l]); release_all($l->[-$j]{scope});   # (the loops inside the one it ends or goes on with: X102)
  defer($l->[-$j]{$n eq 'break' ? 'brk' : 'cont'}) }
sub b_read { my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv; read_line($c, $c->{map}, $env, \@a, $k) }

# read [-r] [-d DELIM] [-p PROMPT] NAME...: one line from fd 0, one byte at a time (later commands get the rest; from a
# regular file a block at a time, the file's position then put back to just after the line, as bash does: X89), split
# as sh does: IFS blanks around fields are dropped, one other IFS character ends a field, the last
# NAME gets the rest of the line; without -r a backslash protects the next character, and a
# backslash before the newline continues the line.  Status 1 at end of file.  The prompt of -p goes to fd 2,
# and only when fd 0 is a terminal, as in both shells (P6). [-p: not POSIX: as both]
our %READ_RE;   # read's expressions for an IFS and -r or not (below)
sub read_line {
  my ($c, $m, $env, $names, $k) = @_; my @a = @$names; my ($raw, $prompt, $delim) = (0, undef, "\n");
  # Options (the parser takes -r and -p PROMPT; the rest come from expansions): grouped, an option-argument in the same
  # word or the next one, -- ends them; -d DELIM (D7; dash has no -d): the line ends at DELIM's byte, at NUL if DELIM is
  # empty; a DELIM of more than one byte: A4.  Errors with dash's messages, status 2 (A5) [XCU read OPTIONS; XBD 12.2; -d unspec: A4]
  while (@a && $a[0] =~ /^-(.+)\z/s) {
    my $o = $1; shift @a; last if $o eq '-';
    while (length $o) { my $l = substr $o, 0, 1, '';
      if ($l eq 'r') { $raw = 1; next }
      return msg($c, "read: Illegal option -$l", done($k, 2)) unless $l eq 'p' || $l eq 'd';
      my $v = length $o ? $o : shift @a; $o = '';
      return msg($c, "read: No arg for -$l option", done($k, 2)) unless defined $v;
      if ($l eq 'p') { $prompt = $v; next }
      return handler("Proc::ShellSpawn::Large::unsupported")->($c, "'read -d' with a delimiter of more than one byte")
        if length $v > 1;
      $delim = length $v ? $v : "\0" } }
  # names may come from expansions (post-0.04): checked here, with dash's messages and status 2 (A5).  X103: only the
  # large grammar lets a name come from an expansion, and only it defines settable; with another parser (Proc::ShellSubset,
  # the default when ::Large is not loaded) the names are literal and its parser checked them already
  return msg($c, "read: arg count", done($k, 2)) unless @a;
  for (@a) { return msg($c, "read: $_: bad variable name", done($k, 2)) unless /^[A-Za-z_][A-Za-z0-9_]*\z/;
             return handler("Proc::ShellSpawn::Large::unsupported")->($c, "the name '$_' in 'read'")
               if defined &Proc::ShellSubset::settable && !Proc::ShellSubset::settable($_) }
  my $set = sub {   # a readonly name: the line is read, the names before it are set, then the error; status 2, the names
    my ($n, $v) = @_;   # after it are left as they were, as dash [XCU read: earlier names set; later: unspec, A5]
    return setvar($c, $n, $v) unless $c->{sh}{ro}{$n};
    msg($c, "read: $n: is read only", done($k, 2)); 0 };
  my $e = $m->{0} or return $k->(1);   # [XCU 2.9.1.5: fd 0 closed]
  my $ifs = $env->{IFS} // $c->{sh}{vars}{IFS} // " \t\n";   # [XCU read; 2.5.3 IFS]
  # JC1 (post-0.12): the line is split by regular expressions (before: a character array walked by an index).  $ws: the
  # IFS blanks, for a bracket expression, $nws: an expression for any one of the other IFS characters (without -r never a
  # backslash: none is left unprotected), and either may be missing, so each expression is built for the case (a class that cannot match, under
  # '*+', makes Perl 5.38 panic); a unit: one character, or (without -r) a backslash with the character it protects
  # (X89, post-0.14: the five expressions are kept for each IFS, with and without -r: compiling them took most of read's time)
  %READ_RE = () if keys %READ_RE > 64;
  my $u = u8ctype($c) ? 1 : 0;   # (in a UTF-8 locale an IFS character may be more than a byte long: ifs_parts)
  my ($W, $sep, $end, $unit, $field) = @{ $READ_RE{"$raw$u$ifs"} //= do {
    my ($ws, $nws) = ifs_parts($c, $ifs, $raw ? undef : '\\');
    my $any = join '|', (length $ws ? "[$ws]" : ()), $nws // ();   # any IFS character
    my $W = length $ws ? qr/[$ws]*+/ : qr//;                # IFS blanks, as many as there are
    my $sep = defined $nws ? qr/$W(?:$nws$W)?/ : $W;        # after a field: blanks, at most one other IFS character, blanks
    my $end = defined $nws ? qr/$W(?:$nws$W)?\z/ : qr/$W\z/;   # after the only field left: blanks, at most one such character, blanks (X61)
    my $unit = $raw ? qr/./s : qr/\\.|[^\\]/s;
    my $field = length $any ? qr/(?:(?!$any)$unit)*+/ : qr/(?:$unit)*+/;   # units up to an unprotected IFS character
    [$W, $sep, $end, $unit, $field] } };
  my $val = sub { my $s = shift; $raw ? $s : $s =~ s/\\(.)/$1/gsr };   # a field's text: the protecting backslashes go
  my $line = '';
  my $got = sub {
    my $eof = shift;
    $line =~ s/(?<!\\)((?:\\\\)*)\\\z/$1/ unless $raw;   # a lone backslash at the end of the input goes
    $line =~ s/^$W//;
    for my $name (@a[0 .. $#a - 1]) { $line =~ s/^($field)$sep//; $set->($name, $val->($1)) or return }
    # the last name: the rest without its final blanks; a single trailing delimiter after the only field is dropped, as in dash [≠POSIX XCU read: A5]
    $line =~ /^($field)$end/ or $line =~ /^((?:$unit)*?)$W\z/;
    $set->($a[-1], $val->($1)) or return;
    $k->($eof ? 1 : 0) };   # [XCU read EXIT STATUS]
  my $byte = sub {   # one byte (undef: the end): true while the line goes on
    my $b = shift;
    do { $got->(1); return 0 } unless defined $b;
    my $esc = !$raw && ($line =~ /(\\*)\z/)[0] =~ tr/\\// % 2;   # after an odd number of backslashes
    if ($b eq "\n" && $esc) { chop $line; return 1 }   # continued [XCU read]
    do { $got->(0); return 0 } if $b eq $delim && !$esc;   # (-d: a protected DELIM stays in the line, as bash) [XCU read unspec: newline or DELIM]
    $line .= $b; 1 };
  my $stop = $delim eq "\n" ? qr/\n/ : qr/[\n\Q$delim\E]/;   # the bytes that $byte must see: the others only join the line
  my $go = sub { my $more = __SUB__;   # X89 (post-0.14): the bytes there now, read at once; then one through the loop
    if (defined(my $at = $G->perl_file_pos($e))) {   # a regular file: a block at once.  The position is put just after
      # each byte that may end the line before $byte sees it: when the line ends there, $byte runs what follows (the next
      # commands, which may read this file) before it returns, and nothing may be done here after that
      while (my @b = $G->perl_read_now($e, 4096)) {
        defined $b[0] or do { $byte->(undef); return };
        my ($p, $moved) = (0, 0);
        while ($b[0] =~ /$stop/g) { my $i = $-[0];
          $line .= substr $b[0], $p, $i - $p; $p = $i + 1;
          POSIX::lseek($e->{fd}, $at + $p, 0); $moved = 1;
          $byte->(substr $b[0], $i, 1) or return }
        $line .= substr $b[0], $p; $at += length $b[0];
        POSIX::lseek($e->{fd}, $at, 0) if $moved } }
    while (my @b = $G->perl_read_now($e, 1)) { $byte->($b[0]) or return }
    on_read($e, 1, sub { $byte->($_[0]) and $more->() }) };
  defined $prompt && $e->{fh} && -t $e->{fh} ? put($c, 2, $prompt, $go) : $go->() }

# ------------------------------------------------------------------ entry points
sub start_pwd {
  my $phys = Cwd::getcwd();
  my $p = $ENV{PWD};
  return $p if defined $p && is_abs($p) && !grep($_ eq '.' || $_ eq '..', split $SEP, $p) && files_eq($p, '.');   # PWD from
    # the environment, if it names where we are, without . or .. (D7; dash takes them, bash removes them) [XCU 2.5.3 PWD]
  $phys }

# run(STRING or TREE, %options): its arguments, options and results are described in the POD at the end, and only there
# (FUNCTIONS, run); a new option gets its entry there (t/pod.t checks it).  For the code: the parser also reads the text
# of eval, . and trap actions, as parser->(TEXT, aliases => {NAME => VALUE}); interactive is B2's choice (nop: the default;
# dash); redir_strict is X4 (Q1).
require Proc::ShellSpawn::Builtins;
# The variables a shell starts with: %ENV's.  On Windows Perl gives %ENV's names in upper case, so a shell started there
# would see only Z for an inherited z (X65).  The names there (post-0.12, the user, 2026-11-15, A22 (a)): as the process's
# environment block spells them, but PATH (Windows spells it Path; the shell needs PATH, as Cygwin makes it); the values
# from %ENV.  PROC_SHELLSPAWN_ENVNAMES (or $Proc::ShellSpawn::ENV_NAMES before run): 'block', the default, or 'upper',
# the names as %ENV gives them (A22 (b)), so that on Windows only an upper-case name reaches a shell of ours.
# POSIX: the two are the same outside Windows (%ENV's names as they are); POSIX does not cover Windows.
our $ENV_NAMES = $ENV{PROC_SHELLSPAWN_ENVNAMES} // 'block';
die "PROC_SHELLSPAWN_ENVNAMES: '$ENV_NAMES' is neither block nor upper\n" unless $ENV_NAMES =~ /\A(?:block|upper)\z/;
sub env_vars {
  return %ENV unless $WIN && $ENV_NAMES eq 'block' && defined &Proc::Spawner::__win_env_names;
  my %name = map +(uc($_) => $_), Proc::Spawner::__win_env_names(); $name{PATH} = 'PATH';
  map +(($name{uc $_} // $_) => $ENV{$_}), keys %ENV }
our $PATH0 = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';   # X6: the shell's PATH when the environment has
                           # none: dash's own default (bash's as Debian and Ubuntu build it).  $PATH itself is then outside the subset (V8) [XBD 8.3 impl-def: as both]
sub run {
  my ($s, %o) = @_; my $parse = $o{parser} // default_parser(); a4();
  $SIGNALLED = undef;   # (X115: also when the string is refused; it kept an earlier run's signal then)
  my $tree = ref $s ? $s : $parse->($s);
  return wantarray ? (undef, $tree) : undef if ref $tree eq 'HASH';   # (X112: in scalar context undef, not the hash)
  my $cwd = start_pwd();
  # dash sets OPTIND and IFS when it starts (L3) [XCU 2.5.3 IFS; getopts]
  my %env = env_vars();
  my $sh = { vars => { %env, PWD => $cwd, OPTIND => 1, IFS => " \t\n",
                       PPID => $Proc::Spawner::WIN ? Proc::Spawner::__win_ppid() : getppid() },   # [XCU 2.5.3 PPID]
             exp => { map +($_ => 1), keys %env, 'PWD' }, cwd => $cwd, q => 0,   # [XCU 2.5.3; 2.5.2 ?]
             parse => $parse, args => [@{$o{args} // []}], arg0 => $o{arg0}, pid => $$, opt => {%{$o{opt} // {}}},
             cmd => {}, ro => {}, trap => {}, jobl => [], umask => umask,
             alias => {}, intext => 0, interactive => $o{interactive} // 'nop', redir_strict => $o{redir_strict} };
  my $st;
  $sh->{vars}{PATH} = $PATH0 unless $WIN || exists $env{PATH};   # X6: not exported, as in both shells
  $sh->{hash} = path_hash($sh);   # [XCU hash]
  my $c = { sh => $sh, loops => [], map => { map +($_ => is_open($_) ? own_fd($_) : undef), 0 .. 2 } };
  my $scope = []; $c->{shell} = { scope => $scope, exit => shell_exit($c, $scope, sub { $st //= shift }) };
  $sh->{die} = sub { $st //= shift };   # kill ... $$ (Proc::ShellSpawn::Large::b_kill): the whole string ends
  local %TRAPSAVE = (); $SIGNALLED = undef;   # signals the trap builtin changed: put back afterwards
  { local $RUNNING = 1;
    ignoring_int(sub { x_list($c, $tree, undef, $c->{shell}{exit}); loop_until(sub { defined $st }) }) }
  $SIG{$_} = $TRAPSAVE{$_} for keys %TRAPSAVE;
  %$c = ();
  idle(1); idle_pass();   # K3 (B): background jobs move on between calls too
  $st }

sub path_hash {   # H (D7): the remembered paths of the commands found (hash, type): a hash that empties itself whenever the shell's
  my ($sh, $from) = @_;   # PATH differs from what it was when it was last emptied (set, unset, restored after local; setvar
  tie my %h, 'Proc::ShellSpawn::PathHash', $sh;   # also empties it on any assignment to PATH); $from: the entries to start with
  %h = %$from if $from; \%h }   # [XCU hash: cleared when PATH changes]

package Proc::ShellSpawn::PathHash;   # (path_hash)
sub TIEHASH { my ($cl, $sh) = @_; my $s = bless { h => {}, sh => $sh }, $cl; Scalar::Util::weaken($s->{sh}); $s->{p} = $s->path; $s }
sub path { my $v = $_[0]{sh} ? $_[0]{sh}{vars} : {}; exists $v->{PATH} ? "=" . ($v->{PATH} // '') : '' }
sub now { my $s = shift; my $p = $s->path; if ($p ne $s->{p}) { %{$s->{h}} = (); $s->{p} = $p } $s->{h} }   # (emptied if PATH changed)
sub FETCH { $_[0]->now->{$_[1]} }
sub STORE { $_[0]->now->{$_[1]} = $_[2] }
sub EXISTS { exists $_[0]->now->{$_[1]} }
sub DELETE { delete $_[0]->now->{$_[1]} }
sub CLEAR { my $s = shift; %{$s->{h}} = (); $s->{p} = $s->path }
sub FIRSTKEY { my $h = $_[0]->now; my $n = keys %$h; each %$h }
sub NEXTKEY { each %{$_[0]{h}} }
sub SCALAR { scalar %{$_[0]->now} }

package Proc::ShellSpawn::CmdEnv;   # X89: the environment of a command that ShellSpawn runs inside Perl, as spawn builds it
# for a program (the exported shell variables with a name, then the command's own assignments), each name looked up when it
# is read, from the shell's variables as they are then; the whole only when it is listed or changed.  A builtin reads a few
# names (POSIXLY_CORRECT, the locale's, PWD); building every one for each call was a quarter of a loop's time.
sub TIEHASH { my ($cl, $c, $env) = @_; bless { c => $c, env => $env }, $cl }
sub name_ok { my ($s, $n) = @_; my $sh = $s->{c}{sh}; $sh->{exp}{$n} && $n =~ /^[A-Za-z_][A-Za-z_0-9]*\z/ && exists $sh->{vars}{$n} }
sub full { my $s = shift; $s->{full} //= do { my $sh = $s->{c}{sh};
  +{ %{$sh->{vars}}{grep $sh->{exp}{$_} && /^[A-Za-z_][A-Za-z_0-9]*\z/, keys %{$sh->{vars}}}, %{$s->{env}} } } }
sub FETCH { my ($s, $n) = @_; return $s->{full}{$n} if $s->{full}; return $s->{env}{$n} if exists $s->{env}{$n};
  $s->name_ok($n) ? $s->{c}{sh}{vars}{$n} : undef }
sub EXISTS { my ($s, $n) = @_; return exists $s->{full}{$n} if $s->{full}; exists $s->{env}{$n} || $s->name_ok($n) ? 1 : '' }
sub FIRSTKEY { my $h = $_[0]->full; my $n = keys %$h; each %$h }
sub NEXTKEY { each %{$_[0]->full} }
sub SCALAR { scalar %{$_[0]->full} }
sub STORE { $_[0]->full->{$_[1]} = $_[2] }
sub DELETE { delete $_[0]->full->{$_[1]} }
sub CLEAR { %{$_[0]->full} = () }

1;
__END__

=encoding utf8

=head1 NAME

Proc::ShellSpawn - run shell command strings from Perl, without /bin/sh and without fork (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::ShellSubset::Large;   # the parser; run() uses the largest one that is loaded
  use Proc::ShellSpawn;

  $| = 1;                         # see "The Perl program's own output" below
  my $string = 'printf "%s\n" a b | wc -l; echo "$1"';
  my ($status, $error) = Proc::ShellSpawn::run($string, args => ['x']);
  if (defined $status) { print "exit status $status\n" }
  else {                          # the string is outside what the parser takes: nothing has run
    warn "not run here: $error->{error} at character $error->{pos}\n";
    system '/bin/sh', '-c', $string, 'sh', 'x' }

=head1 DESCRIPTION

C<run(STRING)> runs a shell command string as C<sh -c STRING> would, and
returns its exit status.  No shell is started for it.  The string is parsed
in Perl, and what it asks for is done by this Perl process: loops, C<if>,
functions, pipelines, subshells, command substitution and the shell's
built-in commands run inside Perl.  Every program that the string names is
started as a child of this process, by L<Proc::Spawner>, which uses
posix_spawn(3) where the system has it.  Neither Perl nor a child calls
C<fork>.  It is meant for systems that have no F</bin/sh> or no C<fork>
(Windows), and for programs that want to do without the shell's process.

So what a shell would run in a process of its own (a subshell, an element of
a pipeline, a command substitution, a background job) is here not a process:
this process does the work of each, a step at a time, and reads and writes
their pipes itself without blocking, through the event loop of
L<Proc::Spawner>.

The module does not take every string.  A I<parser> reads the string
first; each parser takes a part of the shell language, its I<subset>
(L</THE LANGUAGE>).  A string outside the subset is refused before anything
has run, and C<run> says why; the caller can then give the string to
F</bin/sh>.  The subsets are chosen so that an accepted string does the same
in dash and in bash, and the module does that too.  There are exceptions:
where POSIX.1-2024 specifies the behaviour, the module follows POSIX, in the
few cases too where dash or bash does not (L</POSIX CONFORMANCE>).

Nothing is exported: call the functions by their full names.  (The word
C<sh> after C<use Proc::ShellSpawn> imports nothing either: it makes the
program behave as sh, L</sh_main, and the module as sh>.)  The module is
EXPERIMENTAL: its interface may still change.  A function or variable that
this page does not describe is internal.  The module is part of the
distribution Proc-Spawner, and needs Perl 5.20 or later.

=head1 FUNCTIONS

=head2 run

  my ($status, $error) = Proc::ShellSpawn::run($string, %options);
  my ($status, $error) = Proc::ShellSpawn::run($tree,   %options);

Runs a command string, or a parse tree that one of the parsers returned (an
array reference, L<Proc::ShellSubset/THE TREE>; a first argument that is a
reference is taken for a tree).

For a string that it runs, it returns one value, the exit status that
C<sh -c> would end with: a number from 0 to 255.  As in a shell, a command
that a signal ended counts as 128
plus the signal's number, 127 means that a command was not found, and 126
that its file could not be run.  One status is the module's own: 248, for
something outside the subset that shows up only while the string runs
(L</THE LANGUAGE>).  A command that fails, and one that cannot be started,
is reported as a shell reports it, by a message on the standard error and
by the status; C<run> does not die for it.

If the string is outside the parser's subset, nothing runs.  C<run> then
returns the list C<(undef, $error)>; in scalar context it returns C<undef>
alone, so call it in list context to learn the reason.  C<$error>
is the parser's error hash: C<< $error->{error} >> is the reason, in words, and
C<< $error->{pos} >> the character position in the string where parsing failed.
The other keys are described in L<Proc::ShellSubset/parse>.

C<run> cannot be called while another C<run> is going on, that is, from a
routine that the module itself calls during a run (C<$TRACE>, C<$ONBUILTIN>,
a parser): it dies there.

The options:

=over 4

=item C<< args => [STRINGS] >>

The positional parameters C<$1>, C<$2>, ...: what follows the name in
C<sh -c STRING NAME ARGS>.  Default: none.

=item C<< arg0 => STRING >>

The parameter C<$0>.  Default: C<sh>.  (The word that starts the shell's own
error messages is another thing: C<$Proc::ShellSpawn::NAME>.)

=item C<< opt => { LETTER => 1, ... } >>

Shell options that are on at the start, by the letters of C<set>, with the
meaning they have in sh: C<e> (stop when a command fails, with sh's
exceptions), C<u> (an unset variable is an error), C<f> (no file name
patterns), C<C> (C<< > >> does not overwrite a file), C<a> (every variable is
exported).  So C<< opt => { e => 1 } >> is C<sh -e -c STRING>.  Other letters
are not checked, and do nothing.

=item C<< parser => CODE >>

The parser to use: C<< CODE->($text) >> returns a parse tree, or an error hash
for a string outside its subset.  It is also called for the text of C<eval>,
of C<.> and of a trap's action, and for text that was left unparsed after an
alias.  Then options may follow the text, as L<Proc::ShellSubset::Large/parse>
takes them: C<< aliases => { NAME => VALUE, ... } >> (the aliases defined so
far), C<< nolineno => 1 >> and C<< lineoff => N >>.  Default: see L</The parser
that run uses>.

=item C<< interactive => 'nop' | 'dash' >>

What the commands do that make sense only in an interactive shell
(C<history>, C<fc>, C<bind>, C<help>, C<compopt>, C<logout>, and
C<set -o history>): C<nop> (the default), nothing, with status 0, as bash
mostly does; C<dash>, what dash does.  dash has none of these commands, so
each is looked for as a program: it runs if C<PATH> has a program of that
name, and otherwise the result is "not found", status 127.  (The parser
L<Proc::ShellSubset::Large> has an option of the same name; its third value,
C<reject>, refuses a string that has one of these commands.)

=item C<< redir_strict => 1 >>

A redirection whose file name comes from an unquoted expansion (C<< >$f >>)
fails with the message "ambiguous redirect" and status 2 when the
expansion's value is empty or has a blank or a pattern character in it.
bash does so; without the option the value is used as the name as it is, as
dash does and as POSIX specifies.

=back

B<What the string sees.>  Its variables start as those of C<%ENV>, with
what a shell sets when it starts: C<IFS> (blank, tab, newline), C<OPTIND>
(1), C<PWD> and C<PPID>, and a default C<PATH> if C<%ENV> has none.  Its
directory is the Perl process's, its standard input, output and error are
the process's descriptors 0, 1 and 2, and C<$$> is the Perl process's ID.
The programs it starts also inherit every other descriptor of the Perl
process that lacks the close-on-exec flag; Perl sets that flag on the files
it opens above descriptor 2.

B<What the string leaves behind.>  Nothing in the Perl program: C<cd>,
assignments, C<export>, C<umask> and C<trap> in the string change the
shell's own state, which ends with C<run>.  C<%ENV>, the directory and the
umask of the Perl process are as before, and each C<run> starts afresh.

Three commands that would end or replace a shell's process do not touch the
Perl process.  C<exit> ends the string.  C<exec PROGRAM> starts the program
as a child, and the string ends with the program's status.  A C<kill> of
C<$$> ends the string as if the signal had ended the shell: C<run> returns
128 plus the signal's number, and C<$Proc::ShellSpawn::SIGNALLED> has the
signal's name without C<SIG> (C<TERM>).  The same happens with SIGPIPE when
a command that runs inside Perl (C<echo>, say) writes to the string's own
output and nobody reads it: the string ends, C<run> returns 141, and
C<$SIGNALLED> is C<PIPE>.

B<The Perl program's own output.>  The string's output goes to descriptor 1
directly.  What the Perl program printed before and Perl still keeps in its
buffer would come out after it: set C<$| = 1>, or flush, before C<run>.
C<run> has no option that catches the output.  To get it, redirect in the
string (C<< cmd > file >>), or give the Perl process another descriptor 1 for
the time of the call.

B<Signals.>  While C<run> runs, SIGINT, SIGQUIT and SIGPIPE are ignored in
the Perl process, as Perl's C<system> ignores the first two.  A command in
the foreground gets their default actions back; a background job keeps
SIGINT and SIGQUIT ignored, as POSIX asks.  A C<trap> in the string is set
in C<%SIG> for the time of the C<run>; what the program had there is put
back afterwards.

B<Background jobs.>  A job started with C<&> goes on after C<run> has
returned; as in sh, its standard input is F</dev/null>, and starting it gives
the status 0.  If the job has further commands to start
(C<sleep 1 && echo x &>),
they are started from a SIGCHLD handler that the module installs between
runs while jobs remain.  As long as it is installed, the program's own
C<sleep> and C<select> return early whenever a child ends; a Perl handler
for SIGCHLD that the program had before is still called.  The handler is
removed when no job remains.  (On Windows, which has no SIGCHLD, the jobs
move on at the next C<run> or L</wait_all>.)

A later C<run> does not know the jobs of an earlier one: its C<jobs> and
C<wait> do not see them.  The Perl program waits for them with L</wait_all>.
What happens to jobs that still run when the Perl program exits:
C<PROC_SHELLSPAWN_END> under L</ENVIRONMENT>.

=head2 wait_all

  Proc::ShellSpawn::wait_all();

Waits until every background job of the earlier runs has ended; it returns
at once if there is none.  It returns nothing: a job's status is known only
to the string that started it (C<wait>).

=head2 The parser that run uses

C<run> does not load a parser if one is there.  It uses the largest that
the program has loaded: L<Proc::ShellSubset::Large>, else
L<Proc::ShellSubset>, else L<Proc::ShellSubset::Small>.  If none is loaded,
it loads L<Proc::ShellSubset>.  It calls the first two with the options
C<assign>, C<param_ops>, C<if>, C<while>, C<for>, C<case>, C<read> and
C<empty> on (what each does: L<Proc::ShellSubset/parse>); the third has no
options.  To parse with other options, parse the string yourself and give
C<run> the tree, or give it the option C<parser>.

=head2 sh_main, and the module as sh

  perl -MProc::ShellSubset::Large -MProc::ShellSpawn=sh -e0 -- -c 'echo "$1"' name arg

  my $status = Proc::ShellSpawn::sh_main('-c', 'echo "$1"', 'name', 'arg');

C<use Proc::ShellSpawn 'sh'> makes the Perl program behave as the program
C<sh>: it reads C<@ARGV> as sh reads its arguments, runs the text, and
exits with its status.  All of that happens at the C<use>, while the module
is loaded; so in the command above C<-e0> only gives Perl an empty program,
and C<--> ends Perl's own options.  C<sh_main(ARGUMENTS)> does the same
without exiting, and returns the status.  In one case it does not return:
if a signal to its own shell ended the text (C<$SIGNALLED> under
L</VARIABLES>), C<sh_main> sends that signal to the Perl process, which dies
of it as sh would.

The arguments are C<-c TEXT [NAME [ARGS]]>; or C<FILE [ARGS]>, where the
text is read from the file; or C<-s [ARGS]>, or nothing, where the text is
read from the standard input.  Before them may come the options of C<set>
that C<opt> above lists, as letters (C<-e>, C<+e>) or by name
(C<-o errexit>, C<nounset>, C<noglob>, C<noclobber>, C<allexport>).

A text outside the subset gives the message C<NAME: outside the subset:
REASON at POSITION> on the standard error, and the status 255.  A file that
does not exist gives 127, another failure to open it 2, and an unknown
option 2.  A file from which nothing can be read (a directory) counts as an
empty text, status 0, as in dash and bash.  An option which sh has and this
module lacks gives 248: C<-x>, C<-v>, C<-n>, C<-h>, C<-i>, C<-m>, the same
by their names after C<-o>, C<-o pipefail>, and C<-o> without a name.

A command C<sh> inside a string can be run this way instead of as a program:
C<PROC_SHELLSPAWN_SH> under L</ENVIRONMENT>.

=head1 THE LANGUAGE

What a string may hold depends on the parser.  The three parsers are nested:
each takes what the one before takes, and more.  The full rules are in two
files of the distribution, named at the end of this section; this is the
outline.

B<With L<Proc::ShellSubset::Small>:>

=over 4

=item *

commands with arguments, with settings in front (C<A=1 cmd>) and with the
redirections C<< < >>, C<< > >>, C<<< >> >>>, C<< <> >>, C<< >| >>, C<< <& >> and C<< >& >>,
also with a descriptor's number in front (C<< 2>&1 >>);

=item *

pipelines (C<|>), also negated (C<!>); lists with C<&&>, C<||>, C<;>, C<&>
and newlines; subshells C<( )> and groups C<{ }>; comments;

=item *

quoting with C<'>, C<"> and C<\>;

=item *

C<$NAME>, C<${NAME}>, C<$?> and C<$!>; arithmetic C<$(( ))> without
assignments; command substitution C<$( )> and with backquotes; C<~> and
C<~user>; the file name patterns C<*>, C<?> and C<[...]>;

=item *

the built-in commands C<cd> with one directory, C<:>, C<exit> with a number,
and C<exec PROGRAM> as the last command, where no command of the string
could run after it.

=back

B<With L<Proc::ShellSubset>,> as C<run> calls it, also:

=over 4

=item *

C<if>, C<while>, C<until>, C<for NAME in WORDS> and C<case>, with C<break>
and C<continue>;

=item *

assignments (C<x=1> alone), and C<read [-r] NAME...>;

=item *

C<${NAME:-word}>, C<${NAME-word}>, C<${NAME:+word}>, C<${NAME+word}> and
C<${#NAME}>.

=back

B<With L<Proc::ShellSubset::Large>,> also:

=over 4

=item *

functions, with C<local> and C<return>;

=item *

the positional parameters and C<$#>, C<$@>, C<$*>, C<$$>, C<$0>, with
C<shift> and C<set>;

=item *

every parameter form of POSIX: C<${x:=w}>, C<${x:?w}>, C<${x%p}>, C<${x%%p}>,
C<${x#p}>, C<${x##p}>;

=item *

here-documents (C<<< << >>> and C<<< <<- >>>);

=item *

assignments in arithmetic (C<$((x += 1))>);

=item *

redirections without a command (C<< >file >>), and C<exec> with redirections
only;

=item *

a command name that comes from an expansion (C<$cmd args>);

=item *

aliases;

=item *

C<$'...'>, and C<;&> in C<case>;

=item *

the other built-in commands of L</THE BUILT-IN COMMANDS>.

=back

B<Refused by all three,> so that the caller gives the string to F</bin/sh>:

=over 4

=item *

what only bash has: C<[[ ]]>, C<(( ))> as a command, arrays, C<< <( ) >>,
C<<<< <<< >>>>, C<< &> >>, C<|&>, C<;;&>, C<function f>, C<select>, C<coproc>,
C<${x/a/b}>, C<${x:1:2}>, C<${!x}>, C<$"...">, C<$[ ]>, and brace expansion
(C<{a,b}>; L<Proc::ShellSubset/parse> has an option for it);

=item *

C<++> and C<--> in arithmetic;

=item *

the built-in commands listed last in the next section;

=item *

C<set -x>, C<-v>, C<-n>, C<-m> and C<-o pipefail>; C<wait %1>; C<ulimit>
that sets a limit; C<trap> for a signal other than EXIT, HUP, INT, QUIT,
ABRT, FPE, PIPE, ALRM, TERM, USR1, USR2, KILL and STOP (each by its name or
by its number);

=item *

a construct that dash and bash run differently, unless one of the two ways
is plainly the logical one or POSIX.1-2024 decides.

=back

To learn whether a string is taken, without running it, call the parser:
C<Proc::ShellSubset::Large::parse($string)> returns a tree, or the error
hash with the reason.

Whether a string is taken also depends on the environment of the Perl
process at that moment.  C<cd> is refused while C<CDPATH> is set.  C<$PATH>,
C<$SHELL>, C<$TERM> and C<$HOSTNAME> are refused when the variable is not in
the environment: each shell then gives it a default of its own.  With the
two smaller parsers C<~>, and C<cd> without a directory, are refused when
C<HOME> is not set.

Some things can be seen only when the string runs: the text given to
C<eval>, or a command name made by an expansion.  If such a thing turns out
to be outside the subset, the shell stops at that point with the status 248
and the message C<Proc::ShellSubset::Large: ... is not supported> on the
standard error.  The commands before it have run, so such a string cannot
simply be given to F</bin/sh> afterwards.  The status alone does not tell
this case from a command that itself ended with 248; the message does.

The full rules: F<doc/parsers/shell-subset-spec.md> for the first two
parsers, F<doc/large-subset/large-subset-spec.md> for the third.  How many
of the command strings found in real programs each parser takes, and how
often the result equals that of dash and bash: F<README.md>.

=head1 THE BUILT-IN COMMANDS

These commands run inside the Perl process.  The first group and the
programs of the fourth work with every parser; the others need the parser
L<Proc::ShellSubset::Large>, and the smaller parsers refuse a string that
names one of them.

=over 4

=item With every parser

C<:>, C<cd>, C<exit>, C<exec>, in the forms that L</THE LANGUAGE> gives for
the parser; with L<Proc::ShellSubset> also C<break>, C<continue> and
C<read>.

=item The special built-in commands of POSIX

C<.>, C<:>, C<break>, C<continue>, C<eval>, C<exec>, C<exit>, C<export>,
C<readonly>, C<return>, C<set>, C<shift>, C<times>, C<trap>, C<unset>.

=item The other built-in commands

C<alias>, C<bg>, C<cd>, C<command>, C<fg>, C<getopts>, C<hash>, C<jobs>,
C<local>, C<read>, C<type>, C<ulimit> (it reports a limit; it cannot set
one), C<umask>, C<unalias>, C<wait>; and C<kill>, but only where it names
C<$$>, the shell itself.  Every other C<kill> runs the program C<kill>.  That
serves for a background job by its process ID (C<kill $!>), the job being an
ordinary process; the program does not know job numbers (C<kill %1>).

=item Programs whose work is done inside Perl

By default C<echo>, C<printf>, C<test>, C<[>, C<true>, C<false> and C<pwd>
do what the programs of GNU coreutils 9.4 do, without a process being
started (L<Proc::ShellSpawn::Programs>).  Under L</ENVIRONMENT>,
C<PROC_SHELLSPAWN_INPROC> turns this off, for all or for some, and
C<PROC_SHELLSPAWN_ECHO> chooses another C<echo>.

=item Commands of an interactive shell

C<history>, C<fc>, C<bind>, C<help>, C<compopt>, C<logout>: see the option
C<interactive> of L</run>.

=item Left to sh

C<builtin>, C<caller>, C<chdir>, C<compgen>, C<complete>, C<declare>,
C<dirs>, C<disown>, C<enable>, C<let>, C<mapfile>, C<popd>, C<pushd>,
C<readarray>, C<shopt>, C<source>, C<suspend>, C<typeset>.  A string that
names one of them is refused; one that is named only when the string runs
(C<$cmd> with the value C<let>) stops the shell with the status 248.

=back

Which forms of each command are taken (which options, how many arguments)
is in the table "Builtins" of F<doc/large-subset/large-subset-spec.md>.
What the commands of L<Proc::ShellSpawn::Builtins> do is on that page.

=head1 VARIABLES

All are variables of the package C<Proc::ShellSpawn>.  Those that are
settings (C<$END_WAIT>, C<$ECHO>, C<$SH>, C<@BIN>, C<%INPROC>,
C<$CD_EXTRA_OPERANDS>, C<$ENV_NAMES>) are described with their environment
variables, under L</ENVIRONMENT>.

=over 4

=item C<$Proc::ShellSpawn::SIGNALLED>

After C<run>: the name, without C<SIG>, of the signal that ended the
string's own shell, or C<undef> if none did.  The string sent it itself
(C<kill -TERM $$>), or it is C<PIPE> (L</run>, "What the string leaves
behind").  Each C<run> sets it anew.

=item C<$Proc::ShellSpawn::NAME>

The word that starts the shell's own error messages, as in C<sh: nosuch: not
found>.  Default: C<sh>.

=item C<$Proc::ShellSpawn::TRACE>

C<undef>, or a code reference that is called with one line of text for each
pipe made, descriptor closed, child started and child ended.  It is the same
variable as C<$Proc::Spawner::TRACE>.  Set it by assignment, and set it back
by assignment.  A C<local> on C<$Proc::ShellSpawn::TRACE> would be seen by
this module's code only, and not by L<Proc::Spawner>'s, which writes most of
the lines.

=item C<$Proc::ShellSpawn::ONBUILTIN>

C<undef>, or a code reference, for measurements: it is called as
C<< CODE->($what, \@argv, \%settings) >> for each command for which no program
is started.  C<$what> is the name of the function that does the command's
work; or C<not found>, for a command that could not be found; on Windows
also C<denied>, for a file that may not be run.  C<\@argv> has the command's
words, and C<\%settings> the variable settings written in front of it.

=item C<@Proc::ShellSpawn::CMDS>

EXPERIMENTAL.  The tables in which the built-in commands are looked up, in
order; each is a hash from a command's name to C<[FUNCTION_NAME]>.  A module
adds commands by putting its own table in front, as
L<Proc::ShellSpawn::Builtins> does.  How such a function is called is in
F<doc/pspawn-extensions.md>.

=back

=head1 ENVIRONMENT

Each variable is read when the module is loaded; so a program that wants to
set one itself does it before the C<use> (in a C<BEGIN> block), or changes
the Perl variable instead.  Each has a Perl variable of the module, named in
parentheses, which a program may change later: a word for the scalars, the
list of directories for C<@BIN>, and the names as keys with true values for
C<%INPROC>.  (This
is a stopgap: such choices are to become arguments of C<run>.)  A program
that gives C<$ECHO> or C<$CD_EXTRA_OPERANDS> a value which the setting does
not know makes C<run> die when the setting is next used.  A value that
a variable does not know makes the module die when it is loaded, except for
C<PROC_SHELLSPAWN_INPROC> and C<PROC_SHELLSPAWN_BIN>, which take any words (a
name that is none of the seven has no effect; a directory that does not exist
finds nothing).  The lines "POSIX:" say
what each value means for conformance to POSIX.1-2024 (L</POSIX CONFORMANCE>);
XCU and XBD are the volumes of the standard, Shell & Utilities and Base
Definitions.

=over 4

=item C<PROC_SHELLSPAWN_INPROC> (C<%Proc::ShellSpawn::INPROC>)

Which of C<echo>, C<printf>, C<test>, C<[>, C<true>, C<false> and C<pwd> run
inside Perl, doing what the GNU coreutils programs of those names do
(L<Proc::ShellSpawn::Programs>), instead of as programs: C<all> (the
default), C<none>, or names separated by blanks.  One thing stays inside Perl
with any value: C<test> and C<[> comparing two strings with C<< < >> or
C<< > >>, which the programs do not know.

POSIX: C<all> departs.  By XCU 2.9.1.4 a shell that has such a command built
in still searches C<PATH> for it: it runs its own version only if the search
finds the command where the shell expects it, runs another program of that
name if the search finds that, and fails with status 127 if the search finds
nothing.  Here the seven run whatever C<PATH> holds.  (Whether this stays so
is an open decision: item A28 of F<TODO.md>.)  C<none> conforms, except for
the comparisons just named.  A list: as C<all> for the names listed, as
C<none> for the others.

=item C<PROC_SHELLSPAWN_END> (C<$Proc::ShellSpawn::END_WAIT>)

What the Perl program does when it exits while background jobs of a string
remain (the module does it in an C<END> block): C<MODE> or C<MODE:SECONDS>.
MODE is C<shell> (the default: wait while a job has a command still to
start, then exit; the processes that still run go on running, as a shell
leaves them), C<all> (wait until every job has ended) or C<none> (exit at
once).  C<:SECONDS> limits the wait; after that the program exits as with
C<none>.

POSIX (XCU 2.9.3.1: the shell "shall not wait" for its background jobs
before exiting): C<shell> departs only in timing (the exit comes once the
last command of each job has started; the output is the same).  C<all>
departs.  C<none>, and any MODE once its SECONDS are up, depart: commands of
a job that were not yet started never run.

=item C<PROC_SHELLSPAWN_ECHO> (C<$Proc::ShellSpawn::ECHO>)

Whose C<echo> the one inside Perl is: C<coreutils> (the default; it heeds
C<POSIXLY_CORRECT>), C<dash> or C<bash> (their built-in commands).

POSIX: all three conform.  They differ only where XCU echo makes the results
implementation-defined: a first operand C<-n>, C<-e>, C<-E> or a combination
of these letters, and a backslash in any operand.  None is the echo of XSI,
an option of POSIX that is not claimed here.

=item C<PROC_SHELLSPAWN_SH> (C<$Proc::ShellSpawn::SH>)

When a command C<sh> (named with no directory) runs Perl with this module
(L</sh_main, and the module as sh>) instead of a program: C<auto> (the
default: when neither the directories of C<PROC_SHELLSPAWN_BIN> nor C<PATH>
has a C<sh>; so on a system that has C<sh> it is the same as C<program>),
C<perl> (always) or C<program> (never).

POSIX: C<program> conforms.  C<auto> departs only where POSIX gives an error
(no C<sh> found: "not found", status 127); it is meant for Windows.  C<perl>
departs: Perl stands in for C<sh> even when C<PATH> has one, and takes only
the parser's subset.

=item C<PROC_SHELLSPAWN_BIN> (C<@Proc::ShellSpawn::BIN>)

A temporary workaround, for Windows, which has no C<cat>, C<sort> or C<grep>
of its own: directories, written as in C<PATH>, that are searched before
C<PATH> for every command; C<none> for none.  Unset: none, except on Windows,
where it is the first of the program directories of Git for Windows, MSYS2
and Cygwin that has C<cat.exe>.

POSIX: unset (except on Windows) and C<none> conform.  Directories given
depart, as they are searched before C<PATH> (XBD 8.3; XCU 2.9.1.4).  POSIX
does not cover Windows.

=item C<PROC_SHELLSPAWN_CD_EXTRA_OPERANDS> (C<$Proc::ShellSpawn::CD_EXTRA_OPERANDS>)

What C<cd> does when it gets more than one operand: C<error> (the default:
"cd: too many arguments", status 1, as bash) or C<ignore> (it takes the first
and ignores the others, as dash).

POSIX: both conform.  POSIX's C<cd> takes one operand at most, and a
utility's synopsis binds the application (XBD 12.1), so C<cd a b> is outside
POSIX.

=item C<PROC_SHELLSPAWN_ENVNAMES> (C<$Proc::ShellSpawn::ENV_NAMES>, to be set before C<run>)

On Windows, how a string sees the names of the variables it inherits:
C<block> (the default: as the process's environment block spells them,
except that the search path is always named C<PATH>, which Windows spells
C<Path>) or C<upper> (as C<%ENV> gives them, in upper case).

POSIX: no effect elsewhere; POSIX does not cover Windows.

=item C<TRACE=dot>, C<TRACE_DIR>

EXPERIMENTAL: with the environment variable C<TRACE> set to C<dot> when the
module is loaded, a picture of the running processes and their pipes is
written at each event, in the language of Graphviz, as F<trace-001.dot>, ...
in the directory that the variable C<TRACE_DIR> names (default: the current
one); see L<Proc::Spawner::Graph/new>.  It changes nothing that the string
does.

=item C<PROC_SPAWNER_MISSING>

Not a setting of the shell: L<Proc::Spawner> reads it, for tests, to start
children in a less capable way.

=back

=head1 LIMITATIONS

Some state belongs to the whole process, and the module changes it for a
short while.  So it is safe only in a program with one thread:

=over 4

=item *

Perl's umask is set to the shell's while a redirection's file is opened;

=item *

SIGINT, SIGQUIT and SIGPIPE are ignored while C<run> runs, and the string's
traps are in C<%SIG> for that time;

=item *

SIGCHLD has a handler of the module's between runs while background jobs
remain;

=item *

and what L<Proc::Spawner/LIMITATIONS> lists.

=back

While background jobs of a string remain, the program must not wait for
"any child" (C<wait>, or C<waitpid> with C<-1>): that would take the statuses
of the jobs' processes.  Waiting for a process of its own by its process ID,
as C<system> and backticks do, is safe.

Only Linux has been tested, and Windows under Wine
(F<doc/pspawn-shell-windows.md>).  The known faults:
F<doc/pspawn-known-issues.md>.

=head1 POSIX CONFORMANCE

Where POSIX.1-2024 specifies what the shell or a utility does, this module
does that, even where dash and bash both do otherwise.  Where POSIX leaves
the behaviour unspecified or implementation-defined, the author's rulings
decide (mostly: as dash).  Strings outside the parsers' subset are refused
before anything runs, so that the caller can give them to F</bin/sh>; a
refusal is not counted as a departure.

With the default settings, the module departs from POSIX in these known
ways:

=over 4

=item *

C<echo>, C<printf>, C<test>, C<[>, C<true>, C<false> and C<pwd> run inside
Perl whatever C<PATH> holds (C<PROC_SHELLSPAWN_INPROC>, above);

=item *

at exit the program waits until the last command of each background job has
started (C<PROC_SHELLSPAWN_END>, above);

=item *

the shell's C<$!> (the process ID of the last background job) is empty
after a job that has started no process by then (C<: & echo $!>);

=item *

characters are taken as bytes in a locale whose character set is neither
UTF-8 nor that of the POSIX locale (next paragraph);

=item *

C<read> drops a delimiter at the end of the line, which POSIX keeps, when
only one field is left for its last variable (C<echo a: | { IFS=: read x; }>
sets C<x> to C<a>, where POSIX gives C<a:>);

=item *

C<jobs> prints each job's number and state, and leaves out its command.

=back

The settings that depart: those under L</ENVIRONMENT> whose "POSIX:" line
says so, the option C<redir_strict> of C<run>, and the option C<tilde_args>
of L<Proc::ShellSubset/parse>.

Characters: where the shell's C<LC_ALL>, else its C<LC_CTYPE>, else its
C<LANG> names UTF-8 (the name decides; the locale need not be installed),
C<${#x}>, the patterns (C<?>, a bracket expression, the classes such as
C<[:alpha:]>) and the characters of C<IFS> go by characters, and a byte that
belongs to no UTF-8 sequence is a character of its own.  In every other
locale they go by bytes, and the classes hold their ASCII members only; this
is right for the POSIX locale, and a departure in a locale of ISO 8859, EUC
and the like.  The names that a pattern matches come in the order of
C<LC_COLLATE> where that locale is installed, and in the order of their
bytes otherwise.

The comments in the code cite the standard at each choice.  C<[XCU 2.9.1.4]>
marks what is done as that section specifies.  C<[XCU echo impl-def: NAME]>
and C<[... unspec: NAME]> mark what the standard leaves open; NAME is the
project's name for the ruling that decided it.  C<[not POSIX: who]> marks an
extension, and C<[≠POSIX ...]> a departure.  The departures that a review
against POSIX.1-2024 found, those that were fixed and those that are left,
are listed under the number X98 in F<doc/pspawn-known-issues.md>.  The whole
account:
L<README.md, "POSIX conformance"|https://metacpan.org/dist/Proc-Spawner/view/README.md#my-posix-conformance>.

=head1 SEE ALSO

L<Proc::ShellSubset>, L<Proc::ShellSubset::Small>,
L<Proc::ShellSubset::Large>: the parsers.  L<Proc::ShellSpawn::Large>,
L<Proc::ShellSpawn::Builtins>, L<Proc::ShellSpawn::Programs>: parts of this
module.  L<Proc::Spawner>, L<Proc::Spawner::Graph>: what starts the
children.

F<README.md>: what the distribution is, and how close it comes to dash and
bash.  F<doc/pspawn-design.md>: the design; its section 6, background jobs
and the exit.  F<doc/pspawn-shell-windows.md>: Windows.  L<Proc::Spawner::Docs>:
the map of all the documents.

=cut
