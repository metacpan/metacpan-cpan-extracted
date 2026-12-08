package Proc::Spawner;
# EXPERIMENTAL.  Starts child processes with posix_spawn(3), and runs the one event loop that
# reports what happened: a child ended, an fd became readable or writable.  Nothing else: what the
# children are connected to, and what to do when one ends, is the business of the caller
# (Proc::Spawner::Graph, the companion module, keeps that as a graph).
#
# The interface is described in the POD at the end, and only there: start (its arguments, the table of fds, every
# option), spawn (the raw call: file actions, attributes, UNSUPPORTED), actions, reaped, and the loop's functions.  A new
# option or function gets its entry there (t/pod.t checks the options).  Notes for the code only:
#   start      on_exit gets undef for a status that other code collected first (finding C2).  rlimit, sigignore and
#              nice, which posix_spawn has not, are set right around the call, in C, and put back (M1, post-0.08).
#   spawn      meant to have one interface on POSIX and on Windows: it wraps the XSUB __posix_spawn (on Windows:
#              win_spawn.h's posix_spawn on CreateProcessW) and does what that lacks around the call (%MISSING, below).
#   the loop   Proc::Spawner::Loop (W5, post-0.10: one interface on POSIX and on Windows), under its old names on_read,
#              on_write, defer, poll, wait_until; loop() is the loop object.  The rules (decisions R1, D1-D3 of the
#              page "Child Exit Wake-up"): every callback runs from the queue, one at a time, never inside a signal or
#              inside another callback; a callback never waits; SIGCHLD is ours only while wait_until runs.
#              Background: the document perl-signals-findings.md.
#
# Process-wide state flipped for a while, so bullet-proof only in non-threaded execution: the umask,
# around start's call (umask => N); the SIGCHLD action, while wait_until runs (D3).  Between waits a
# caller may move things on with poll(), for example from its own deferred SIGCHLD handler, as
# Proc::ShellSpawn does while background jobs remain (K3, the user's choice B, post-0.04).
use strict; use warnings;
use POSIX (); use File::Spec ();
use Fcntl qw(F_SETFD FD_CLOEXEC F_GETFL F_SETFL O_NONBLOCK);
use Config;
our $VERSION = '0.16';
require XSLoader; XSLoader::load(__PACKAGE__, $VERSION);   # __posix_spawn, fpe_at_exec, chld_to_fd, chld_restore
our %UNSUPPORTED = ('*' => 'fail');   # the defaults for spawn's UNSUPPORTED (EXPERIMENTAL: '*' => 'fail')

# ------------------------------------------------------------------ settings the spawn primitive lacks (EXPERIMENTAL, post-0.06)
# %MISSING: the settings, as its keys, that the primitive (posix_spawn here; CreateProcessW in a Windows port) does not do itself
# (JC3, post-0.12: a hash; until then a bitmap, $MISSING, with the table %BIT and the function missing()):
# what this build's libc lacks, plus $ENV{PROC_SPAWNER_MISSING} (names, for tests: the suite runs "as if").  spawn
# does the missing ones in this process, around the call, and undoes them after (bullet-proof only with one thread):
#   chdir, fchdir            this process changes directory, then comes back
#   dup2, close, open,       this process arranges its own fds as the child should have them (close: close-on-exec),
#   closefrom                then puts them back; where a call asks for one of a missing kind, all four, and chdir and
#                            fchdir too, are done so (the order; X67, post-0.13: per call, no longer for every call).
#                            Where closefrom is the only missing kind (glibc before 2.34, musl), it becomes a close of
#                            each fd from N up that the child has then, and posix_spawn does all of it (post-0.13;
#                            closefrom_as_closes; an fd that another thread opens meanwhile stays open, unlike closefrom's)
#   sigmask                  this process's mask, set around the call (the child inherits it)
#   sigdefault               an ignored signal's action set back to the default around the call
#   pgroup => PGID (> 0)     this process joins the group around the call (the child inherits it)
#   resetids                 the effective ids set to the real ones around the call
#   search                   PATH looked up here; pidfd: pidfd_open right after the call
# Not possible so: setsid (no way back), tcsetpgrp and pgroup => 0 (the child's pid is known only after), sched
# and cgroup (not undone reliably): these are unsupported (drop or fail, as UNSUPPORTED says).  While this
# process's fds or directory are changed, every signal is blocked, so no handler of ours sees them; the child's mask
# is set by the primitive.  If sigmask is missing too, signals cannot be blocked without the child inheriting it: then
# a handler that runs in that moment sees the changed fds.
#
# rlimit, sigignore and nice (M1, post-0.08), which POSIX's posix_spawn has no option for, are done by the XSUB itself
# right around its call, in C (Spawner.xs, around_parse), so they count as native; not on Windows.
#
# No posix_spawn at all (M2, post-0.08; Makefile.PL found none, or PROC_SPAWNER_MISSING has 'posix_spawn'), as Run
# 0.06's spawn_nowait: the primitive is __spawn_nowait, fork and exec with nothing in between; where there is no fork
# either (Windows, OS/2, VMS; on Linux in tests, PROC_SPAWNER_MISSING="posix_spawn fork": $PRIMITIVE 'system1') the
# redirections are delegated to Run (0.07; the user, 2026-11-07), whose start() applies them around Perl's own spawn,
# system { FILE } 1, ARGV (P_NOWAIT; on Unix Run emulates it by fork and exec) and puts our fds back; chdir and fchdir
# are done here.  Everything but rlimit, sigignore and nice (fork only) is then missing, and done around the call as
# above.  On Windows Perl's spawn passes the child fds 0-2 only, as its standard handles, in a new process group (as
# every child Perl does not wait for: system 1, ...); the arguments go to Perl as they are (its command line does not
# quote them as the C runtime parses them back:
# ❰BUG❱ in Perl, drafted in doc/perl-win32-system-bugs.md, not yet filed; the tests of exact argv there are TODO until Perl is fixed).
our @FEATURES = qw(chdir fchdir dup2 close open closefrom tcsetpgrp sigmask sigdefault pgroup setsid resetids sched cgroup pidfd
                   search rlimit sigignore nice);
our %NATIVE = map +($_ => 1), __native();
our %EMULABLE = map +($_ => 1), qw(chdir fchdir dup2 close open closefrom sigmask sigdefault pgroup resetids search pidfd);
my @ASKED = grep length, split /[\s,]+/, $ENV{PROC_SPAWNER_MISSING} // '';
our $FALLBACK = !$NATIVE{posix_spawn} || grep /^(?:posix_spawn|fork)\z/, @ASKED;   # no posix_spawn: __spawn_nowait or system1
my $NOFORK = grep $_ eq 'fork', @ASKED;
our %WINDOWS = (   # Windows only (EXPERIMENTAL, post-0.07): how every child is started (win_spawn.h, WIN_OPT_*)
  new_group => 'auto',     # a process group of its own, where Windows turns Ctrl-C off: 'auto' (post-0.12, the user's
                           # W7): for a child that would have SIGINT ignored (win_new_group); 1 always; 0 never
  kill_with_parent => 0,   # 1: in a job object that Windows ends when this process ends, however it ends (off since
                           # post-0.12, the user's W6: as Perl's own spawn; the POD says what that costs)
  new_console => 1);       # a child with none of fds 0-2 gets a console of its own (as Perl's own spawn does)
our $WIN = $^O eq 'MSWin32';   # EXPERIMENTAL (post-0.07): no SIGCHLD, no fcntl; the loop's Windows backend (W5, post-0.10):
                               # Proc::Spawner::Loop::Win32
our (%SIGNUM, %SIGNAME);   # signal names => numbers, and numbers => names (of several names for one number, the last in
@SIGNUM{split ' ', $Config{sig_name}} = split ' ', $Config{sig_num};    # %Config's list); Proc::ShellSpawn::Large uses
@SIGNAME{split ' ', $Config{sig_num}} = split ' ', $Config{sig_name};   # both (JH3, part e)
our $DOSISH = $^O =~ /^(?:MSWin32|os2|VMS)\z/;
our $PRIMITIVE = !$FALLBACK ? 'posix_spawn' : defined &__spawn_nowait && !$DOSISH && !$NOFORK ? 'fork' : 'system1';
%NATIVE = $PRIMITIVE eq 'fork' ? (map +($_ => 1), grep $NATIVE{$_}, qw(rlimit sigignore nice)) : () if $FALLBACK;
our %MISSING = map +($_ => 1), grep !$NATIVE{$_}, @FEATURES;
for my $s (grep !/^(?:posix_spawn|fork)\z/, @ASKED) {
  grep $_ eq $s, @FEATURES or die "Proc::Spawner: PROC_SPAWNER_MISSING: unknown setting '$s' (known: posix_spawn fork @FEATURES)\n";
  $MISSING{$s} = 1 }

our %WINJOB = (AS => 'ProcessMemoryLimit', DATA => 'ProcessMemoryLimit', CPU => 'PerProcessUserTimeLimit',
               NPROC => 'ActiveProcessLimit');   # W4's mapping of rlimit (approximate: see the POD)
# Windows' priority classes and nice values, both ways, as Cygwin maps them (winsup/cygwin/miscfuncs.cc, winprio_to_nice
# and nice_to_winprio; post-0.12, the user, 2026-11-15): a class's nice value, and the class of the nice values 12..19,
# 4..11, -4..3, -12..-5, -19..-13, -20
our %CLASS_NICE = (idle => 16, below_normal => 8, normal => 0, above_normal => -8, high => -16, realtime => -20);
sub class_of_nice { my $n = shift; $n >= 12 ? 'idle' : $n >= 4 ? 'below_normal' : $n >= -4 ? 'normal' : $n >= -12 ? 'above_normal'
  : $n > -20 ? 'high' : 'realtime' }
sub win_job_for_rlimit {   # W4: rlimit entries as win_job limits (approximate); also the resources with no counterpart
  my (%job, @none);
  for (@{+shift}) {
    my ($res, $soft, $hard) = @$_; (my $k = uc($res // '')) =~ s/^RLIMIT_//;
    my ($lim) = grep defined && $_ ne 'unlimited' && $_ ne 'infinity', $soft, $hard;   # the one that acts first
    my $w = $WINJOB{$k} or do { push @none, $k; next };
    next unless defined $lim;
    $lim *= 10_000_000 if $k eq 'CPU';   # seconds -> 100-ns units
    $job{$w} = defined $job{$w} && $job{$w} < $lim ? $job{$w} : $lim }
  (\%job, @none) }
sub win_class_for_nice {   # W4: a nice increment as a priority class, from ours (approximate; never realtime)
  my $c = class_of_nice(($CLASS_NICE{defined &__win_priority_class ? __win_priority_class() : 'normal'} // 0) + shift);
  $c eq 'realtime' ? 'high' : $c }
sub nice_for_win_class {   # (post-0.12) a priority class elsewhere: the nice increment from ours to the class's value
  my $c = shift; defined $c && exists $CLASS_NICE{$c} or return;
  $CLASS_NICE{$c} - getpriority(0, 0) }

sub spawn {   # the raw call: the primitive (__posix_spawn, or __spawn_nowait), with what it lacks done around it.  In five
  # steps (JH5 b, post-0.12): the arguments checked, Windows' settings mapped, what is not supported refused or dropped, the
  # file actions sorted into those done here and those left to the primitive, then the call with the changes around it
  my ($file, $argv, $envp, $acts, $attr, $uns) = @_;
  if (spawn_args(@_)) {   # X116: in scalar context the pid (the XSUB's list gave its last value there, the pidfd)
    my @r = __posix_spawn(@_); return @r if wantarray;
    POSIX::close($r[1]) if defined $r[1];   # (a pidfd nobody takes: closed, not leaked)
    return $r[0] }
  my %m = %MISSING;   # (a copy: below, an fd action of a missing kind in this call makes the other fd actions missing too)
  my %at = %{$attr // {}}; my @acts = @$acts;
  my $refuse = sub {   # an unsupported setting: true (and $! = ENOTSUP) to fail, false to drop it
    my $n = shift; my $v = ($uns && $uns->{$n}) // $UNSUPPORTED{$n} // $UNSUPPORTED{'*'} // 'fail';
    $v eq 'drop' ? 0 : do { $! = POSIX::ENOTSUP(); 1 } };
  spawn_windows(\%at, $refuse) && spawn_unsupported(\%at, \@acts, \%m, $refuse) or return;
  my ($here, $there) = spawn_sort_actions(\@acts, \%m) or return; my @here = @$here; my @there = @$there;
  my $sigmask = $m{sigmask} ? delete $at{sigmask} : undef;
  my $sigdef = $m{sigdefault} ? delete $at{sigdefault} : undef;
  my $pg = $m{pgroup} && defined $at{pgroup} ? delete $at{pgroup} : undef;
  my $reset = $m{resetids} && delete $at{resetids};
  my $pidfd = $m{pidfd} && delete $at{pidfd};
  my $search = $m{search} && delete $at{search};
  if ($search && $WIN && $PRIMITIVE ne 'system1') {   # X64: posix_spawnp's lookup on Windows, as system1 does it
    $file = win_find($file, 1) // do { $! = -e $file && !-d _ ? POSIX::EACCES() : POSIX::ENOENT(); return } }
  elsif ($search && !$WIN and $file !~ m{/}) {
    my ($p) = grep -x && !-d, map +(length ? $_ : '.') . "/$file", path_split($ENV{PATH});
    defined $p or do { $! = POSIX::ENOENT(); return }; $file = $p }
  my @undo; my $err; my @r;
  my $ok = eval {
    if (!$WIN && !$m{sigmask} && (@here || $sigdef || defined $pg || $reset)) {   # no handler of ours while this process is changed (X64: not on Windows)
      my ($all, $old) = (POSIX::SigSet->new, POSIX::SigSet->new); $all->fillset;
      POSIX::sigprocmask(POSIX::SIG_BLOCK(), $all, $old); unshift @undo, sub { POSIX::sigprocmask(POSIX::SIG_SETMASK(), $old) } }
    if ($sigmask) {
      my ($set, $old) = (POSIX::SigSet->new(signums($sigmask)), POSIX::SigSet->new);
      POSIX::sigprocmask(POSIX::SIG_SETMASK(), $set, $old) or die $!;
      unshift @undo, sub { POSIX::sigprocmask(POSIX::SIG_SETMASK(), $old) } }
    for my $sig ($sigdef ? signums($sigdef) : ()) {
      my $old = POSIX::SigAction->new; POSIX::sigaction($sig, undef, $old);
      next unless ($old->{HANDLER} // '') eq 'IGNORE';   # a caught signal is reset by exec anyway
      POSIX::sigaction($sig, POSIX::SigAction->new('DEFAULT')) or die $!; unshift @undo, sub { POSIX::sigaction($sig, $old) } }
    if (defined $pg) { my $old = getpgrp; POSIX::setpgid(0, $pg) or die $!; unshift @undo, sub { POSIX::setpgid(0, $old) } }
    if ($reset) {
      if ($> != $<) { my $e = $>; $> = $<; $> == $< or die $!; unshift @undo, sub { $> = $e } }
      my ($eg, $rg) = ((split ' ', $))[0], (split ' ', $()[0]);
      if ($eg != $rg) { my $o = $); $) = $rg; unshift @undo, sub { $) = $o } } }
    my $redirs = $PRIMITIVE eq 'system1' ? run_redirs(\@here, \@undo) : do { emulate_actions(\@here, \@undo) if @here; undef };
    @r = $PRIMITIVE eq 'posix_spawn' ? __posix_spawn($file, $argv, $envp, \@there, \%at, $uns)
       : $PRIMITIVE eq 'fork'
         ? __spawn_nowait($file, $argv, $envp, { map +($_ => $at{$_}), grep exists $at{$_}, qw(rlimit sigignore nice) }, $uns)
       : system1($file, $argv, $envp, $search, $redirs);
    $err = $!;
    if (@r && $pidfd) { my $fd = __pidfd_open($r[0]); push @r, $fd >= 0 ? $fd : undef }
    1 };
  my $died = !$ok && $@ !~ /^Proc::Spawner: errno (\d+)/ && $@;   # not ours (Run missing, ...): passed on, after the undo
  $err = $@ =~ /^Proc::Spawner: errno (\d+)/ ? $1 : ($! + 0 || POSIX::EINVAL()) unless $ok;
  $_->() for @undo;
  die $died if $died;
  $! = $err; $ok && @r or return; return @r if wantarray;
  POSIX::close($r[1]) if defined $r[1];   # (X116: scalar context: the pid; a pidfd nobody takes is closed)
  $r[0] }

sub spawn_args {   # spawn, step 1: true where __posix_spawn is to be called as it is (nothing to do around it, or arguments
  # it rejects with its own errors); in the fallback, where there is no __posix_spawn, its errors are raised here
  my (undef, undef, undef, $acts, $attr, $uns) = @_;
  if (!$FALLBACK) {
    my $winonly = !$WIN && ref $attr eq 'HASH' && grep defined $attr->{$_}, qw(win_priority win_job);   # (W4: mapped or refused here)
    return 1 unless (%MISSING || $winonly || $WIN) && (!defined $uns || ref $uns eq 'HASH');   # (its
      # errors; Windows: win_new_group below)
    ref $acts eq 'ARRAY' && (!defined $attr || ref $attr eq 'HASH') or return 1 }   # its errors
  else {   # the same errors as __posix_spawn's
    !defined $uns || ref $uns eq 'HASH' or die "Proc::Spawner::spawn: unsupported must be a hash reference\n";
    ref $acts eq 'ARRAY' or die "Proc::Spawner::spawn: actions must be an array reference\n";
    !defined $attr || ref $attr eq 'HASH' or die "Proc::Spawner::spawn: attr must be a hash reference\n";
    ref eq 'ARRAY' or die "Proc::Spawner::spawn: an action is not an array reference\n" for @$acts }
  0 }

sub spawn_windows {   # spawn, step 2: Windows' settings (%$at changed); false, with $!, to fail
  my ($atr, $refuse) = @_; my %at = %$atr;   # (a copy, put back at the end: the lines below as they were in spawn)
  if ($WIN) {   # W4 (the user, 2026-11-08: "(c) and (b); (c) beats (b) if present"): nice and rlimit mapped to what Windows
    # has per child, approximately; win_priority and win_job, Windows' own settings, exact, win over the mapping
    if ($at{nice}) { $at{win_priority} //= win_class_for_nice($at{nice}) } delete $at{nice};
    if (ref $at{rlimit} eq 'ARRAY' && @{$at{rlimit}}) {
      my ($job, @none) = win_job_for_rlimit($at{rlimit});
      for (@none) { return if $refuse->('rlimit') }   # (no Windows counterpart; drop: the rest still mapped)
      $at{win_job} = { %$job, %{$at{win_job} // {}} } if %$job }
    delete $at{rlimit} }
  elsif (grep defined $at{$_}, qw(win_priority win_job)) {   # Windows' own settings elsewhere: a priority class is mapped
    if (defined(my $c = delete $at{win_priority})) {         # to its nice value where nice is not given (post-0.12, the
      my $inc = nice_for_win_class($c);                      # user, 2026-11-15); nice, the native setting, wins
      defined $inc or return do { $! = POSIX::EINVAL(); undef };
      $at{nice} //= $inc }
    if (defined $at{win_job}) { return if $refuse->('win_job'); delete $at{win_job} } }
  $at{win_new_group} = win_new_group(\%at) if $WIN && $PRIMITIVE ne 'system1';   # (W7; read by the XSUB)
  if ($WIN && ref $at{sigignore} eq 'ARRAY') {   # what a Windows child does anyway (post-0.08): there is no SIGPIPE, and
    # Ctrl-C is off in a new process group (Perl's kill INT, GenerateConsoleCtrlEvent, does not reach it either)
    my $group = $PRIMITIVE eq 'system1' || $at{win_new_group} || defined $at{pgroup} && !$at{pgroup};
    $at{sigignore} = [grep !($_ == $SIGNUM{PIPE} || $group && $_ == $SIGNUM{INT}), @{$at{sigignore}}] }
  %$atr = %at; 1 }

sub spawn_unsupported {   # spawn, step 3: the settings and file actions the primitive lacks, refused or dropped (%$at, @$acts
  # and the copy %$m of %MISSING changed); false, with $!, to fail
  my ($atr, $actsr, $mr, $refuse) = @_; my %at = %$atr; my @acts = @$actsr; my %m = %$mr;   # (copies, put back at the end)
  if ($WIN) {   # Windows, where the primitive lacks a setting (system1, Perl's own spawn; or a posix_spawn doing less than
    # win_spawn.h, X64): what Windows does anyway, and what it cannot; nothing of POSIX's signal calls (Perl has none here)
    my $sys1 = $PRIMITIVE eq 'system1'; my $lacks = sub { $sys1 || $m{$_[0]} };
    delete $at{$_} for grep $lacks->($_), qw(sigdefault resetids);   # nothing is inherited, no set-user-id
    delete $at{sigmask} if $lacks->('sigmask') && ref $at{sigmask} eq 'ARRAY' && !@{$at{sigmask}};
    if ($lacks->('pgroup') && defined $at{pgroup} && !$at{pgroup}) {   # a group of its own: system1 always makes one,
      $at{win_new_group} = 1 unless $sys1; delete $at{pgroup} }       # posix_spawn by the XSUB's win_new_group
    for my $n (grep $lacks->($_), qw(sigmask pgroup pidfd)) { next unless defined $at{$n} && $at{$n}; return if $refuse->($n); delete $at{$n} } }
  if ($PRIMITIVE eq 'system1' && $WIN) {   # Perl's own spawn on Windows: the child sees fds 0-2 only
    my @k;
    for my $x (@acts) {
      my ($op, @a) = @$x;
      if ($op eq 'close' && $a[0] >= 3) { next }
      if ($op eq 'closefrom') { push @k, map [close => $_], $a[0] .. 2; next }
      if ($op eq 'dup2' && $a[1] >= 3 || $op eq 'open' && $a[0] >= 3 || $op eq 'fchdir') { return if $refuse->($op); next }
      push @k, $x }
    @acts = @k }
  if (ref $at{sigignore} eq 'ARRAY' && ref $at{sigdefault} eq 'ARRAY') {   # ignored and set to the default: which?
    my %d = map +($_ => 1), @{$at{sigdefault}}; if (grep $d{$_}, @{$at{sigignore}}) { $! = POSIX::EINVAL(); return } }
  @acts = closefrom_as_closes(@acts)   # closefrom alone is missing (glibc before 2.34, musl): as closes, which posix_spawn
    if !$WIN && $m{closefrom} && !grep $m{$_}, qw(dup2 close open);   # does itself with the other fd actions, in the child
  my %fdop = map +($_ => 1), qw(dup2 close open closefrom);   # an fd action of a missing kind asked for: all of them, and
  if (grep ref eq 'ARRAY' && $fdop{$_->[0] // ''} && $m{$_->[0]}, @acts) {   # chdir and fchdir, done here, in order (X67,
    $m{$_} = 1 for qw(dup2 close open closefrom chdir fchdir) }              # post-0.13: per call; until then per build)
  my %given = (setsid => sub { $at{setsid} }, nice => sub { $at{nice} },
               sigignore => sub { ref $at{sigignore} eq 'ARRAY' && @{$at{sigignore}} });
  for my $n (qw(setsid sched cgroup rlimit sigignore nice)) {
    next unless $m{$n} && ($given{$n} ? $given{$n}->() : defined $at{$n});
    return if $refuse->($n); delete $at{$n} }
  if ($m{pgroup} && defined $at{pgroup} && !$at{pgroup}) { return if $refuse->('pgroup'); delete $at{pgroup} }
  if ($m{tcsetpgrp} && grep ref eq 'ARRAY' && ($_->[0] // '') eq 'tcsetpgrp', @acts) {
    return if $refuse->('tcsetpgrp'); @acts = grep !(ref eq 'ARRAY' && ($_->[0] // '') eq 'tcsetpgrp'), @acts }
  %$atr = %at; @$actsr = @acts; %$mr = %m; 1 }

sub spawn_sort_actions {   # spawn, step 4: the file actions done here (in order) and those left to the primitive, as two
  # array references; empty, with $!, to fail
  my ($actsr, $mr) = @_; my @acts = @$actsr; my %m = %$mr;
  my %kind = (chdir => 'dir', fchdir => 'dir', dup2 => 'fd', close => 'fd', open => 'fd', closefrom => 'fd');
  my (@here, @there);   # actions done here (in order), and those left to the primitive
  for my $x (@acts) { my $k = ref $x eq 'ARRAY' ? $x->[0] // '' : '';
    if ($m{$k} && $kind{$k}) { push @here, $x } else { push @there, $x } }
  if (@here && @there) {   # what is done here happens first: so no action done there may come before one done here
    my %pos; @pos{map 0 + $_, @acts} = 0 .. $#acts;
    my $first_there = (sort { $a <=> $b } map $pos{0 + $_}, @there)[0];
    my $last_here = (sort { $b <=> $a } map $pos{0 + $_}, @here)[0];
    if ($first_there < $last_here) { $! = POSIX::EINVAL(); return } }   # (start() puts chdir first)
  if ($FALLBACK && @there) { $! = POSIX::EINVAL(); return }   # (an action the emulation does not know)
  (\@here, \@there) }

our $PATH_SEP = $Config{path_sep};
sub win_new_group {   # Windows: is the child to be in a process group of its own?  %WINDOWS{new_group}: 1 always, 0 never,
  # 'auto' (the default; post-0.12, the user's W7) when the child would have SIGINT ignored on POSIX: sigignore has it, or
  # ours is ignored and sigdefault does not set it back.  Windows turns Ctrl-C off in a new group, as SIGINT ignored; a
  # child that gets SIGINT at its default stays in our group and gets a Ctrl-C at the console itself, as on POSIX (and as
  # with Perl's own system: a new group only for a child it does not wait for, system 1, ...)
  my $at = shift; my $ng = $WINDOWS{new_group} // 'auto';
  return $ng ? 1 : 0 if $ng ne 'auto';
  my $int = $SIGNUM{INT} // 2; my $has = sub { my $l = $at->{$_[0]}; ref $l eq 'ARRAY' && grep $_ == $int, @$l };
  return 1 if $has->('sigignore');
  ($SIG{INT} // '') eq 'IGNORE' && !$has->('sigdefault') ? 1 : 0 }

sub path_split {   # a PATH value's entries, split at $PATH_SEP (post-0.10: $Config{path_sep}, ';' on Windows).  POSIX: an empty
  # entry is the current directory.  Windows (as Perl's own win32.c reads PATH): a "quoted" part is taken whole, its quotes
  # dropped (an unclosed one runs to the end); empty entries are dropped
  my $p = shift // ''; my $s = quotemeta $PATH_SEP;
  $WIN ? grep(length, map tr/"//dr, $p =~ /((?:"[^"]*(?:"|$)|[^"$s])*)/g) : split /$s/, $p, -1 }

sub win_find {   # posix_spawnp's lookup on Windows, as win_spawn.h's: a name with no directory through PATH (path_split),
  # PATHEXT's extensions before the bare name; a path as it is (relative: to the directory now)
  # (post-0.12, X57: relative to Perl's directory, Cwd::getcwd; rel2abs alone takes the process's, in a pseudo-process
  # another one)
  my ($file, $search) = @_; my $here; require Cwd;
  my @ext = ((grep length, split /;/, $ENV{PATHEXT} // '.COM;.EXE;.BAT;.CMD'), '');   # (PATHEXT: Windows' own, always ';')
  my @dirs = $search && $file !~ m{[/\\:]} ? path_split($ENV{PATH}) : ('');
  for my $d (@dirs) { for my $e (@ext) {
    my $p = length $d ? "$d\\$file$e" : "$file$e"; return File::Spec->rel2abs($p, $here //= Cwd::getcwd()) if -f $p && -x _ } }
  return }

sub system1 {   # the primitive without posix_spawn and fork (M2): Run::start around Perl's own spawn; the pid, or empty with $!
  my ($file, $argv, $envp, $search, $redirs) = @_;
  require Run; Run->VERSION('0.07');   # (Run::start with a program, {fd => M}, {close => 1})
  local $Run::Forkless = 1;
  if ($WIN) {   # posix_spawn's meaning of FILE (with search: PATH and PATHEXT), not Perl's
    $file = win_find($file, $search) // do { $! = -e $file && !-d _ ? POSIX::EACCES() : POSIX::ENOENT(); return } }
  # a name given twice: the first, as getenv finds it and win_spawn.h passes it (post-0.12, X58: %ENV kept the last);
  # on Windows names are the same in any case
  my %seen; local %ENV = map { /^([^=]+)=(.*)\z/s && !$seen{$WIN ? uc $1 : $1}++ ? ($1, $2) : () } @$envp if $envp;
  # X38 (post-0.10): Perl's spawn on Windows passes the child every inheritable handle, and Perl makes its handles
  # inheritable (no close-on-exec by $^F there): our fds from 3 up are made not inheritable for the call, then put back,
  # as POSIX has it.  Not thread-safe: another thread's spawn meanwhile does not pass these fds either.
  my @off = $WIN ? grep(__fd_cloexec($_) == 0, 3 .. __fd_limit() - 1) : (); __set_cloexec($_, 1) for @off;
  my @errs; my $pid = eval { Run::start(1, $argv, $redirs, \@errs, $file) }; my ($died, $err) = ($@, $!);
  __set_cloexec($_, 0) for @off; die $died if $died; $! = $err;
  $pid or return; $pid }

sub dir_change {   # JH5 (a, post-0.12): chdir or fchdir in this process; the first time, this process's directory is kept
  my ($op, $to, $here, $die) = @_;   # in $$here (an fd of it, close-on-exec; Windows: its path), for dir_back
  $$here //= $WIN ? do { require Cwd; Cwd::getcwd() // $die->() }
                  : do { my $h = POSIX::open('.', POSIX::O_RDONLY()); defined $h or $die->(); __set_cloexec($h, 1); $h };
  ($op eq 'chdir' ? chdir $to : __fchdir($to)) or $die->() }
sub dir_back { my $here = shift; return unless defined $here;   # back to the directory dir_change kept
  if ($WIN) { chdir $here } else { __fchdir($here); POSIX::close($here) } }

sub inheritable_from {   # this process's fds from $n up that a child would inherit (open, no close-on-exec flag), in order.
  my $n = shift;         # Where /proc lists the open fds they are read there: the limit on open files, which the other way
  if (opendir my $d, '/proc/self/fd') {   # walks to its end with one fcntl each, may be 1,048,576
    my @fd = grep /^[0-9]+\z/ && $_ >= $n, readdir $d; closedir $d;   # (the directory's own fd is closed by now: not open below)
    return sort { $a <=> $b } grep __fd_cloexec($_) == 0, @fd }
  grep __fd_cloexec($_) == 0, $n .. __fd_limit() - 1 }
sub closefrom_as_closes {   # file actions with each [closefrom => N] replaced by a close of every fd from N up that the child
  my (@r, %given);          # has at that point: ours that it inherits, and the targets of the earlier dup2 and open, less
  for my $x (@_) {          # what the earlier actions closed (%given: 1 given to the child, 0 taken away); as X68 for system1
    my ($op, @a) = ref $x eq 'ARRAY' ? @$x : ('');
    if ($op eq 'closefrom') {
      my %c = map +($_ => 1), inheritable_from($a[0]), grep $given{$_} && $_ >= $a[0], keys %given;
      my @c = sort { $a <=> $b } grep $given{$_} // 1, keys %c;
      push @r, map [close => $_], @c; $given{$_} = 0 for @c; next }
    $given{$a[1]} = 1 if $op eq 'dup2'; $given{$a[0]} = 1 if $op eq 'open'; $given{$a[0]} = 0 if $op eq 'close';
    push @r, $x }
  @r }
sub run_redirs {   # system1 (M2): the fd actions as Run's redirections (Run::start applies them around the call and puts
  # our fds back); chdir and fchdir done here, in order, so that an open's relative path is taken from the directory then;
  # the way back pushed on @$undo
  my ($acts, $undo) = @_;
  my (@r, $here, @opened);
  my %given;   # an fd the actions so far give the child (1: a dup2 or open target) or take away (0: closed)
  my $die = sub { die "Proc::Spawner: errno " . (0 + $!) . "\n" };
  unshift @$undo, sub {
    close $_ for @opened; dir_back($here) };
  for my $x (@$acts) {
    my ($op, @a) = @$x;
    if ($op eq 'chdir' || $op eq 'fchdir') { dir_change($op, $a[0], \$here, $die) }
    elsif ($op eq 'dup2') { push @r, $a[1] => { fd => $a[0] }; $given{$a[1]} = 1 }
    elsif ($op eq 'close') { push @r, $a[0] => { close => 1 }; $given{$a[0]} = 0 }
    elsif ($op eq 'open') {
      sysopen my $fh, $a[1], $a[2], $a[3] // 0666 or $die->(); push @opened, $fh;
      push @r, $a[0] => { filehandle => $fh, pin => 1 }; $given{$a[0]} = 1 }
    elsif ($op eq 'closefrom') {   # every fd from N up the child would have now: ours inheritable, and the earlier actions'
      my %c = map +($_ => 1), inheritable_from($a[0]),                      # targets (X68, post-0.13: these
                              grep $given{$_} && $_ >= $a[0], keys %given;  # were left open), less the closed
      my @c = sort { $a <=> $b } grep $given{$_} // 1, keys %c;
      push @r, map +($_ => { close => 1 }), @c; $given{$_} = 0 for @c }
    else { $! = POSIX::EINVAL(); $die->() } }
  \@r }

sub emulate_actions {   # the file actions, done on this process's own fds in order; the way back pushed on @$undo
  my ($acts, $undo) = @_;
  my $top = 10;   # above every fd the actions name (not an open's flags or mode)
  for my $x (@$acts) { for (@$x[1 .. ($x->[0] eq 'dup2' ? 2 : 1)]) { $top = $_ + 1 if defined && /^[0-9]+\z/ && $_ >= $top } }
  my (%flag, %save, %ours);   # an fd's close-on-exec before (-1: was not open); its contents before (a copy; undef: none)
  my $die = sub { die "Proc::Spawner: errno " . (0 + $!) . "\n" };
  my $flag_touch = sub { my $fd = shift; $flag{$fd} //= __fd_cloexec($fd) };
  my $content_touch = sub { my $fd = shift; return if exists $save{$fd}; $flag_touch->($fd);
    $save{$fd} = $flag{$fd} >= 0 ? do { my $c = __dup_high($fd, $top + 1); $c >= 0 or $die->(); $ours{$c} = 1; $c } : undef };
  my $here;   # this process's directory before
  unshift @$undo, sub {   # contents first, then the flags, then the directory
    for my $fd (keys %save) { my $c = $save{$fd}; defined $c ? (POSIX::dup2($c, $fd), POSIX::close($c)) : POSIX::close($fd) }
    for my $fd (keys %flag) { __set_cloexec($fd, $flag{$fd}) if $flag{$fd} >= 0 }
    dir_back($here) };
  for my $x (@$acts) {
    my ($op, @a) = @$x;
    if ($op eq 'chdir' || $op eq 'fchdir') { dir_change($op, $a[0], \$here, $die); $ours{$here} = 1 unless $WIN }
    elsif ($op eq 'dup2') {
      my ($from, $to) = @a;
      if ($from == $to) { __fd_cloexec($from) >= 0 or do { $! = POSIX::EBADF(); $die->() };
        $flag_touch->($to); __set_cloexec($to, 0) }
      else { __fd_cloexec($from) >= 0 or do { $! = POSIX::EBADF(); $die->() };
        $content_touch->($to); defined POSIX::dup2($from, $to) or $die->() } }
    elsif ($op eq 'close' && $WIN) { $content_touch->($a[0]); POSIX::close($a[0]) if defined $save{$a[0]} }   # (fds 0-2: Perl's
                                                                       # spawn passes the standard handles, inheritable or not)
    elsif ($op eq 'close') { $flag_touch->($a[0]); __set_cloexec($a[0], 1) if __fd_cloexec($a[0]) >= 0 }
    elsif ($op eq 'closefrom') {
      for my $fd (inheritable_from($a[0])) { next if $ours{$fd};   # (one with the flag already is closed in the child anyway)
        $flag_touch->($fd); __set_cloexec($fd, 1) } }
    elsif ($op eq 'open') {
      my ($fd, $path, $fl, $mode) = @a; $content_touch->($fd);
      my $o = POSIX::open($path, $fl, $mode // 0666); defined $o or $die->();
      if ($o == $fd) { __set_cloexec($fd, 0) }
      else { my $r = POSIX::dup2($o, $fd); my $e = $!; POSIX::close($o); defined $r or do { $! = $e; $die->() } } }
    else { $! = POSIX::EINVAL(); $die->() } } }

# The loop is Proc::Spawner::Loop (W5, post-0.10); these are its variables, and the functions below its old names.
use Proc::Spawner::Loop ();
our ($TRACE, $CAUSE, $REACTING, $DEPTH);   # undef or a code ref given one line per operation; the caller's cause (Graph)
*TRACE = \$Proc::Spawner::Loop::TRACE; *CAUSE = \$Proc::Spawner::Loop::CAUSE;
*REACTING = \$Proc::Spawner::Loop::REACTING; *DEPTH = \$Proc::Spawner::Loop::DEPTH;

sub tr_ { $TRACE->(join '', @_) if $TRACE }

# ------------------------------------------------------------------ spawning
sub actions {   # the file actions giving a child exactly %$fds, whatever the parent's own fd numbers
  my $fds = shift; my @t = sort { $a <=> $b } keys %$fds;
  my @src = grep defined && !ref, values %$fds;
  my $top = 9; for (@t, @src) { $top = $_ if $_ > $top }
  my (@a, @open, %via, @scratch);
  for my $f (@src) {   # a source fd the child gets something else on: copy it first
    next if $via{$f} or !exists $fds->{$f} or !ref $fds->{$f} && ($fds->{$f} // -1) == $f;
    push @a, [dup2 => $f, $via{$f} = ++$top]; push @scratch, $top }
  for my $t (@t) {   # dup2 to itself too: it clears close-on-exec
    my $f = $fds->{$t} // next; ref $f ? push @open, [open => $t, @$f] : push @a, [dup2 => $via{$f} // $f, $t] }
  @a, @open, map [close => $_], (grep !defined $fds->{$_}, @t), @scratch }

sub signums { map $SIGNUM{$_} // (/^[0-9]+\z/ ? $_ : die "Proc::Spawner: unknown signal '$_'\n"), @{$_[0] // []} }
my %RLIMIT = defined &__rlimits ? __rlimits() : ();
sub rlimits {   # { NAME => SOFT | [SOFT, HARD] } as spawn's [[RESOURCE, SOFT, HARD], ...]; NAME: NOFILE, RLIMIT_NOFILE or a number
  my $h = shift;
  map { my ($n, $v) = ($_, $h->{$_}); (my $k = uc $n) =~ s/^RLIMIT_//;
        my $r = $WIN ? $k : $RLIMIT{$k} // ($n =~ /^[0-9]+\z/ ? $n : die "Proc::Spawner: unknown resource '$n'\n");   # (Windows:
          # the name, W4)
        [$r, ref $v ? @$v[0, 1] : ($v, undef)] } sort keys %$h }
sub start {
  my ($path, $argv, $envp, $fds, %o) = @_;
  my @a = ((map [$_ => $o{$_}], grep defined $o{$_}, qw(chdir fchdir)), actions($fds),
           defined $o{tcsetpgrp} ? [tcsetpgrp => $o{tcsetpgrp}] : ());
  my %attr = (sigmask => [signums($o{sigmask})], sigdefault => [signums($o{sigdefault})],
              map +($_ => $o{$_}), grep exists $o{$_},
                qw(pgroup setsid resetids sched cgroup search pidfd nice win_priority win_job));
  $attr{sigignore} = [signums($o{sigignore})] if $o{sigignore};
  $attr{rlimit} = [rlimits($o{rlimit})] if $o{rlimit};
  my $um = defined $o{umask} && umask $o{umask};
  my ($pid, $pidfd) = spawn($path, $argv, $envp, \@a, \%attr, $o{unsupported});
  { local $!; umask $um if defined $o{umask} }
  my $how = join ', ', map "$$_[0] " . join('->', @$_[1 .. $#$_]), @a;
  unless ($pid) { my $e = $!; tr_("spawn failed: @$argv: $!"); $! = $e; return }   # (X113: nothing in list context)
  tr_("spawn $pid: $path [@$argv]", @a ? "; $how" : '');
  my $cb = $o{on_exit};   # (Windows: the kept process handle is released once the status is taken, post-0.08)
  loop()->child($pid, sub { reaped($pid); $cb->(@_) if $cb });
  return ($pid, $pidfd) if $o{pidfd} && wantarray;
  POSIX::close($pidfd) if defined $pidfd;   # (X116: asked for in scalar context: closed, not leaked)
  $pid }

# ------------------------------------------------------------------ the loop: Proc::Spawner::Loop under its old names
sub reaped {   # after waiting for a child of spawn: on Windows the kept process handle is released (post-0.08); else nothing.
  # (post-0.12, X59: gone with W5, post-0.10, though documented: a caller who waited itself could not release it)
  __win_spawn_forget($_[0]) if $WIN && defined &__win_spawn_forget }

sub loop { Proc::Spawner::Loop->new }
sub defer { loop()->defer(@_) }
sub wait_until { loop()->wait_until(@_) }
sub poll { loop()->poll }
sub turn { loop()->turn(@_) }
sub on_read { my ($fd, $n, $cb) = @_; loop()->read($fd, $n, $cb) }
sub on_write { my ($fd, $bytes, $cb, $chunk) = @_; loop()->write($fd, $bytes, $cb, chunk => $chunk) }

1;

__END__

=head1 NAME

Proc::Spawner - start child processes with posix_spawn(3) and wait for them in one event loop (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::Spawner;

  # Start "ls -l" in /tmp, its standard output going into a pipe, and wait for it.
  pipe my $r, my $w or die "pipe: $!";
  my $status;
  my $pid = Proc::Spawner::start('/bin/ls', ['ls', '-l'], undef,
                                 { 1 => fileno $w },          # the child's fd 1 is the pipe
                                 chdir => '/tmp',
                                 on_exit => sub { $status = shift })
    // die "ls: $!";
  close $w;
  my $listing = do { local $/; <$r> };
  Proc::Spawner::wait_until(sub { defined $status });
  print "ls ended with exit status ", $status >> 8, "\n";

  # The raw call: the same child, without the loop.
  pipe $r, $w or die "pipe: $!";
  $pid = Proc::Spawner::spawn('ls', ['ls', '-l'], undef,
                              [[chdir => '/tmp'], [dup2 => fileno($w), 1]],
                              { search => 1 })
    // die "ls: $!";
  close $w;
  $listing = do { local $/; <$r> };
  waitpid $pid, 0;
  Proc::Spawner::reaped($pid);

=head1 DESCRIPTION

Proc::Spawner starts programs as child processes without C<fork>.  It calls
posix_spawn(3) and gives access to every setting which that call has: the
child's open files, its directory, its signals, its process group and
session, its scheduling.  It adds a few settings which posix_spawn lacks:
resource limits, ignored signals, the nice value and the umask.  Where the
system's C library lacks a setting, the module makes it another way or says
that it cannot (L</SETTINGS THAT posix_spawn LACKS>).  On Windows the same
interface is built on C<CreateProcessW>.

There are two ways to start a child.  A program may use both; each child is
started by one of them:

=over 4

=item *

L</spawn> is the raw call.  It takes the file actions and the attributes in
the form in which posix_spawn has them, starts the child and returns its
process ID.  Waiting for the child is left to the caller.

=item *

L</start> is the convenient call.  It takes a table of the files that the
child is to have open, takes signals and resources by name, and hands the
child to the event loop, which calls the caller's C<on_exit> when the child
has ended.

=back

The event loop is L<Proc::Spawner::Loop>.  There is one loop per process; it
waits for ended children, reads and writes without blocking, and runs
timers.  The functions under L</The event loop> below are shortcuts to it.
L<Proc::Spawner::Graph> builds on this module: it keeps the pipes and files
that several children share, and closes each when its last user is gone.
L<Proc::ShellSpawn> builds on the graph, and runs shell command strings.

Nothing is exported: call the functions by their full names.  The module is
EXPERIMENTAL: its interface may still change.  A function or variable that
this page does not describe is internal.

The module has a part in C, so building it needs a C compiler; it needs
Perl 5.20 or later.  What it was tested on: L</LIMITATIONS>.

=head1 FUNCTIONS

=head2 start

  my $pid           = Proc::Spawner::start($path, \@argv, \@env, \%fds, %options);
  my ($pid, $pidfd) = Proc::Spawner::start($path, \@argv, \@env, \%fds, pidfd => 1, %options);

Starts the program in the file C<$path> as a child process, and returns the
child's process ID.

If the child cannot be started, C<start> returns C<undef> (in list context
the empty list) and sets C<$!>.  That is the case when the file does not
exist or cannot be executed (the error of C<exec> comes back to the caller),
when a file of C<\%fds> cannot be opened, and when a setting is refused:
C<ENOTSUP> for one that this system cannot make, C<EINVAL> for settings that
contradict each other (a signal both ignored and set to its default).
C<start> dies for an argument of the wrong kind, and for the name of a signal
or of a resource that it does not know.

=over 4

=item C<$path>

The program's file.  It is taken as it is; with the option C<< search => 1 >>
a name without a slash is looked up in C<PATH>.

=item C<\@argv>

The arguments that the program sees, its own name (C<argv[0]>) first.

=item C<\@env>

The child's environment, as a list of C<"NAME=value"> strings; C<undef>
gives the child this process's environment, as C<%ENV> has it at that
moment.

=item C<\%fds>

The files that the child has open.  Each key is a file descriptor number
(fd) of the child; its value says what that fd is:

=over 4

=item a number

This process's fd of that number: the child's fd is a duplicate of it.  It
must be the number, not a handle: C<fileno $handle>.

=item C<[PATH, FLAGS, MODE]>

An array reference: a file that is opened in the child, as open(2) would
open it.  FLAGS are the C<O_...> constants of L<Fcntl>, as in
C<< { 0 => ['/dev/null', O_RDONLY] } >>.  MODE gives the permissions of a file
which the open creates; it may be left out, and is then C<0666>.  A relative
PATH starts at the child's directory (the option C<chdir>).

=item C<undef>

The fd is closed in the child.

=back

A descriptor of this process which the table does not name as a key is
inherited by the child as it is, unless it has the close-on-exec flag.  That
holds for a descriptor that is only the source of another, too: in
C<< { 1 => 7 } >> the child's fd 1 is a duplicate of fd 7, and the child has fd 7
itself only if fd 7 lacks the flag.  Perl sets the flag on every file it
opens above fd 2 (see C<$^F> in L<perlvar>), so by default a child has fds 0,
1 and 2 of this process and what the table names.  An fd named as its own
source (C<< { 5 => 5 } >>) is passed on even if it has the flag.  The table may
exchange descriptors (C<< { 1 => 2, 2 => 1 } >>): C<start> works out the order
of the steps.

=back

The options.  A signal is given by its name without C<SIG> (C<'PIPE'>) or
by its number; a name that Perl does not know makes C<start> die.  An option
whose name is not in this list is ignored, without a message.

=over 4

=item C<< on_exit => CODE >>

C<< CODE->($status) >> is called, once, when the child has ended.  C<$status> is the
child's wait status, as C<$?> after C<waitpid>: the exit code is
C<<< $status >> 8 >>>, and C<$status & 127> is the signal that ended the
child, if one did.  It is C<undef> if other code took the status before the
loop could (a C<wait> elsewhere in the program, or C<$SIG{CHLD}> set to
C<'IGNORE'>); so test it with C<defined> before taking it apart.  The
callback is called by the event loop, so only while
L<wait_until|/The event loop> or L<poll|/The event loop> runs.  The loop asks
for exactly the children it was given; it never waits for "any child", so it
takes no status from the program's other children.

With or without C<on_exit>, the child is handed to the loop, which waits for
it the next time it runs; so no ended child stays behind as a zombie once
the loop has run.  A child that ends before the loop runs is not lost: its
status is taken when the loop next runs.  A program that never runs the loop
gets no callback, and leaves its ended children as zombies until it exits.
To stop a child, send it a signal with Perl's C<kill>; C<on_exit> then
reports its end as any other.

=item C<< chdir => DIR >>, C<< fchdir => FD >>

The child's current directory: a path, or an fd of this process that is
open on a directory.  It is set before the files of C<\%fds> are opened.

=item C<< sigdefault => [SIGNALS] >>

Signals whose action is set back to the default in the child.  (A signal
that this process catches with a handler is set back by C<exec> anyway; this
option is for the signals that this process ignores.)

=item C<< sigignore => [SIGNALS] >>

Signals that the child ignores.

=item C<< sigmask => [SIGNALS] >>

The signals that are blocked in the child.  C<start> always sets the mask:
without this option the child starts with no signal blocked, whatever this
process blocks.

=item C<< pgroup => PGID >>

The child's process group: C<0> puts it into a new group of its own, another
number into the existing group of that ID.

=item C<< setsid => 1 >>

The child starts a new session.

=item C<< tcsetpgrp => FD >>

The child's process group becomes the foreground group of the terminal that
is open on FD.  FD is a descriptor of the child, as C<\%fds> arranges them.

=item C<< resetids => 1 >>

The child's effective user and group IDs are set to its real ones.

=item C<< sched => [POLICY, PRIORITY] >>

The child's scheduling policy and priority, as numbers, as
sched_setscheduler(2) takes them.

=item C<< cgroup => FD >>

The child is put into the cgroup (version 2) whose directory is open on FD.

=item C<< search => 1 >>

A C<$path> without a slash is looked up in this process's C<PATH>
(C<posix_spawnp>).

=item C<< pidfd => 1 >>

In list context C<start> also returns a pidfd of the child (Linux): a
descriptor number, which the caller closes when it is done with it
(C<POSIX::close>).  The loop does not use it.  In scalar context no pidfd is
kept.

=item C<< umask => N >>

The child's file mode creation mask, a number (C<< umask => 022 >>); it also
holds for the files of C<\%fds> that the child creates.  posix_spawn has no
such setting:
C<start> sets this process's mask just before the call and puts it back
right after (see L</LIMITATIONS>).

=item C<< rlimit => { NAME => SOFT, NAME => [SOFT, HARD], ... } >>

The child's resource limits.  NAME is a resource as getrlimit(2) names it,
with or without C<RLIMIT_> (C<'NOFILE'>, C<'RLIMIT_CORE'>), or its number;
C<__rlimits()>, below, lists the names.  A limit is a number, or
C<'unlimited'> (also written C<'infinity'>); C<undef> keeps this process's
value; with a single limit, the soft one, the hard limit stays as it is.  A
name that the system does not have, and a limit that is none of these, make
C<start> die.  A hard limit below this process's own is refused unless the
process has the privilege to raise it again
(L</Settings that posix_spawn has no option for>): the limit is set in this
process for a moment, and must be put back.

=item C<< nice => INCREMENT >>

Added to the nice value that the child inherits from this process, as
nice(1) does.

=item C<< win_priority => CLASS >>, C<< win_job => { LIMIT => VALUE, ... } >>

Windows' own settings; see L</WINDOWS>.

=item C<< unsupported => { SETTING => 'drop' | 'fail', ... } >>

What to do with a setting that this system cannot make; see L</Unsupported
settings: drop or fail>.

=back

How C<rlimit>, C<sigignore> and C<nice> are made, and when they fail:
L</Settings that posix_spawn has no option for>.

=head2 spawn

  my $pid           = Proc::Spawner::spawn($file, \@argv, \@env, \@actions, \%attr, \%unsupported);
  my ($pid, $pidfd) = Proc::Spawner::spawn($file, \@argv, \@env, \@actions, { pidfd => 1 });

One call of posix_spawn.  It returns the child's process ID; with the
attribute C<pidfd>, in list context, also a pidfd (in scalar context no
pidfd is kept).  If the child cannot be
started it returns the empty list (C<undef> in scalar context) and sets
C<$!>.  An argument of the wrong kind (C<\@actions> that is no array
reference, say) makes it die with a message that starts with
C<Proc::Spawner::spawn:>.

C<$file>, C<\@argv> and C<\@env> are as for L</start>.  C<\%unsupported>
may be left out; C<\%attr> must be given (C<{}> for no attribute).

After C<spawn> the caller waits for the child itself (C<waitpid>), and then
calls L</reaped>.

B<File actions.>  C<\@actions> is a list of array references.  The child
carries them out in the order given, before the program starts.  (For a
table of descriptors, L</actions> works out an order that is right.)

=over 4

=item C<< [dup2 => FROM, TO] >>

The child's fd TO becomes a duplicate of its fd FROM.  With FROM equal to TO
the fd stays, and its close-on-exec flag is cleared.

=item C<< [close => FD] >>

The child's fd FD is closed.

=item C<< [open => FD, PATH, FLAGS, MODE] >>

The file PATH is opened as fd FD.  MODE may be left out (C<0666>).

=item C<< [chdir => DIR] >>, C<< [fchdir => FD] >>

The child changes its directory: to the path DIR, or to the directory that
is open on its fd FD.

=item C<< [closefrom => FD] >>

Every fd from FD up is closed.

=item C<< [tcsetpgrp => FD] >>

The child's process group becomes the foreground group of the terminal that
is open on its fd FD.

=back

C<chdir> and C<fchdir> came into the standard with POSIX.1-2024; C<closefrom>
and C<tcsetpgrp> are extensions of the GNU C library.

B<Attributes.>  The keys of C<\%attr>.  They are the options of L</start>
of the same names, with three differences: a signal is given by its number
only (C<%Proc::Spawner::SIGNUM> has the numbers); C<rlimit> has another form;
and without C<sigmask> the child's signal mask is not set.

=over 4

=item C<search>, C<pidfd>, C<setsid>, C<resetids>, C<< pgroup => PGID >>,
C<< sched => [POLICY, PRIORITY] >>, C<< cgroup => FD >>, C<< nice => INCREMENT >>,
C<win_priority>, C<win_job>

As for L</start>.

=item C<< sigdefault => [NUMBERS] >>, C<< sigignore => [NUMBERS] >>

As for L</start>, by signal numbers.  A signal in both lists makes C<spawn>
fail: it returns nothing, with C<$!> set to C<EINVAL>.

=item C<< sigmask => [NUMBERS] >>

The signals blocked in the child; C<[]> for none.  Without this attribute
the child inherits this process's mask.

=item C<< rlimit => [[RESOURCE, SOFT, HARD], ...] >>

RESOURCE is the resource's number (a value of C<__rlimits()>); SOFT and
HARD are numbers, C<'unlimited'>, or C<undef> for this process's value.

=back

=head2 actions

  my @actions = Proc::Spawner::actions(\%fds);

The file actions, for L</spawn>, that give a child the open files which
C<\%fds> describes.  C<\%fds> is the table that L</start> takes; C<start>
calls this function.  The list has a C<dup2> for each descriptor that the
table takes from this process, an C<open> for each file, and a C<close> for
each C<undef>.  A descriptor that is both a source and a target of the table
is first copied to a spare number above all those named, which is closed at
the end.

=head2 reaped

  Proc::Spawner::reaped($pid);

Tells the module that the caller has waited for the child C<$pid> of
L</spawn>.  On Windows this releases the process handle that the module
kept in order to read the exit code; elsewhere it does nothing.  For the
children of L</start> the loop calls it.

=head2 __rlimits

  my %number = Proc::Spawner::__rlimits();   # (NOFILE => 7, CORE => 4, ...)

The resources that this system has, each name (without C<RLIMIT_>) with its
number.  Despite the two underscores of its name, it is part of the
interface.  Where the system has no resource limits the function is not
defined (C<defined &Proc::Spawner::__rlimits> tells).

=head2 The event loop

These functions call the process's one loop, L<Proc::Spawner::Loop>, whose
page describes them in full.

=over 4

=item C<loop()>

The loop object.

=item C<wait_until(CODE)>, C<wait_until(CODE, TIMEOUT)>

Runs the loop until C<< CODE->() >> returns true, and then returns true.  With
TIMEOUT it runs for at most that many seconds, and returns false if the time
ran out first.  C<< CODE->() >> is called before each step of the loop.  This is
where the callbacks run (C<on_exit> and those of the functions below).  It
must not be called from a callback: there it dies.  It also dies when there
is nothing left that could make C<< CODE->() >> true: no callback queued, no
child, read, write or timer waited for.  (Both are Perl exceptions, with
messages that start with C<Proc::Spawner:>.)

=item C<poll()>

Runs the callbacks that are ready now, without waiting.  It does nothing
when it is called from a callback or inside C<wait_until>.

=item C<defer(CODE, ARGS)>

Queues the call C<< CODE->(ARGS) >>: it runs when the loop next runs, after the
calls that were queued before it.

=item C<on_read(FD, MAX, CODE)>

One read of at most MAX bytes from FD (a number or a handle), when there is
something to read: C<< CODE->($bytes) >>; C<< CODE->(undef) >> at end of file;
C<< CODE->(undef, $errno) >> on an error.  To read more, call it again.  It is
the loop's C<read>.

=item C<on_write(FD, BYTES, CODE, CHUNK)>

Writes all of BYTES to FD as the reader takes them, then calls
C<< CODE->() >>; if a write fails (the reader is gone), the rest is dropped and
C<< CODE->($errno) >> is called.  For that the process must ignore or catch
SIGPIPE: with its default action that signal ends the process, as at any
write into a pipe which nobody reads.  A handle given as FD is made
non-blocking, and stays so; a number is left as it is.  It is the loop's
C<write>; CHUNK, which may be left out, is that method's option C<chunk>,
the most bytes for one write.

=back

=head1 SETTINGS THAT posix_spawn LACKS

=head2 Settings that posix_spawn has no option for

C<sigignore>, C<rlimit> and C<nice> are EXPERIMENTAL.  posix_spawn cannot
make them in the child.  The module makes them in this process just before
the call, in C, with every signal blocked, and puts them back right after;
the child inherits them.

One that could not be put back afterwards, or that would harm this process
meanwhile, is not made, and counts as unsupported (next section).  These are:
a hard limit lower than this process's own, unless the process has the
capability C<CAP_SYS_RESOURCE>; a higher nice value, unless C<CAP_SYS_NICE>
or the limit C<RLIMIT_NICE> allows this process to lower it again; a limit
on processor time which this process has used up, or would have within a
second (the process would get the signal for it); and ignoring C<SIGCHLD> (a
child of this process that ended in that moment would leave no status).

If a setting that was made around the call cannot be put back after all,
the module warns: C<Proc::Spawner: a setting changed around the call could
not be put back>.

On Windows C<sigignore> is unsupported, except for two signals that need
nothing done: C<PIPE> (Windows has no SIGPIPE), and C<INT> for a child in a
process group of its own (Windows turns Ctrl-C off there).

=head2 Unsupported settings: drop or fail

Not every system can make every setting.  What happens to one that cannot be
made is the caller's choice, per setting: C<'fail'> makes the call fail with
C<$!> set to C<ENOTSUP>, and C<'drop'> starts the child without the setting.

The choice is looked up in three places, in this order: the hash given to
the call (the sixth argument of L</spawn>, the option C<unsupported> of
L</start>); the hash C<%Proc::Spawner::UNSUPPORTED>; that hash's entry
C<'*'>, which stands for every setting not named.  The module sets only
C<< '*' => 'fail' >>.

A key is the name of an attribute or of a file action; for L</start> these
are the names of its options, and C<open> for a file of its table.  With the
GNU C library this concerns the settings that came with later versions of the
library: C<chdir> and C<fchdir> (2.29), C<closefrom> (2.34), C<tcsetpgrp>
(2.35), C<pidfd> and C<cgroup> (2.39).  Which of them the library has is
found out once, when the module is built: F<Makefile.PL> compiles a call to
each.  A dropped C<pidfd> returns the process ID alone.

=head2 Settings that the C library lacks, made by this process

Where the C library lacks one of the settings in the list below, C<spawn>
makes it in this process around the call and undoes it right after; the
child inherits it.  While this process's own state is changed, every signal
is blocked, so that no signal handler of the program runs in that state.
There are two exceptions, in which a handler may see the changed state: on
Windows; and where C<sigmask> is itself among the missing settings, since
signals cannot then be blocked without the child inheriting that.

=over 4

=item C<chdir>, C<fchdir>

This process changes its directory, then comes back.

=item C<dup2>, C<close>, C<open>, C<closefrom>

This process arranges its own descriptors as the child is to have them
(C<close> by setting the close-on-exec flag), then puts them back.  Where
C<closefrom> is the only one missing (the GNU C library before 2.34, musl),
it is replaced by a C<close> of each descriptor from that number up which
the child would have, and posix_spawn does the rest.  (The descriptors are
found in F</proc/self/fd> where that exists, else by trying each number up
to the limit on open files.)

=item C<sigmask>

This process's signal mask is set around the call.

=item C<sigdefault>

An ignored signal's action is set to the default around the call.

=item C<< pgroup => PGID >> with PGID above 0

This process joins the group around the call.

=item C<resetids>

This process's effective IDs are set to the real ones around the call.

=item C<search>, C<pidfd>

C<PATH> is searched by this module; the pidfd is opened right after the
call.

=back

The other settings cannot be made this way, and are then unsupported:
C<setsid> (there is no way back), C<tcsetpgrp> and C<< pgroup => 0 >> (the
child's process ID is known only afterwards), C<sched> and C<cgroup> (they
cannot be undone reliably).

Two rules follow from doing a part of the work in this process.  If a call
asks for a descriptor action of a kind that is missing, all its descriptor
actions, and its C<chdir> and C<fchdir>, are made by this process, so that
they keep their order.  And what this process makes happens before what
posix_spawn makes in the child: a call in which an action left to
posix_spawn comes before one made here fails with C<EINVAL>.

C<%Proc::Spawner::MISSING> has, as its keys, the settings that the C library
does not make in this build: those of the list above, which this process
makes, and those just named, which are then unsupported.

=head2 Without posix_spawn

Where F<Makefile.PL> found no posix_spawn, C<spawn> uses C<fork> and
C<exec> instead, in C.  That code makes no setting in the child between the
two calls.  So every setting is made around the call as described above, and
C<setsid>, C<< pgroup => 0 >>, C<tcsetpgrp>, C<sched> and C<cgroup> are
unsupported.  (This is a limit of the present code, not of C<fork>: the child
could make them itself.  It is an open item, F1, of F<TODO.md>.)

Where there is no C<fork> either (Windows built without its posix_spawn,
OS/2, VMS), the child is started by Perl's own C<system { FILE } 1, ARGV>,
and the redirections are made around that call by L<Run>, a module from CPAN
by the same author, version 0.07 or later.  It is loaded only in this case,
and must then be installed: without it the first call dies (C<Can't locate
Run.pm>).  Then:

=over 4

=item *

the arguments go to Perl as they are, and on Windows Perl does not quote
them as the child will read them back (a bug of Perl; drafted in
F<doc/perl-win32-system-bugs.md>);

=item *

C<rlimit>, C<sigignore> and C<nice> are unsupported;

=item *

on Windows the child has fds 0, 1 and 2 only;

=item *

on Windows at most 64 children run at once (the size of Perl's own table of
such children); a further start fails with C<EAGAIN>.

=back

C<$Proc::Spawner::PRIMITIVE> says which of the three is in use:
C<'posix_spawn'>, C<'fork'> or C<'system1'>.

=head1 WINDOWS

=head2 The priority class and the job

Windows has two settings of its own; both are exact there.

C<< win_priority => 'idle' | 'below_normal' | 'normal' | 'above_normal' |
'high' | 'realtime' >> is the child's priority class.

C<< win_job => { ProcessMemoryLimit => BYTES, JobMemoryLimit => BYTES,
PerProcessUserTimeLimit => TICKS, PerJobUserTimeLimit => TICKS,
ActiveProcessLimit => N } >> puts the child into a job object of its own
with these limits.  The names and the units are Windows': memory is
committed memory in bytes, time is user time in ticks of 100 nanoseconds.
With the setting C<kill_with_parent> on (described below, with its own job)
this job is nested in that one, which needs Windows 8.

On Windows C<nice> and C<rlimit> are turned into these two, approximately:

=over 4

=item *

C<nice> becomes a priority class, counted from this process's class, by the
table that Cygwin uses.  The nice values 12 and up are C<idle>, 4 to 11
C<below_normal>, -4 to 3 C<normal>, -12 to -5 C<above_normal>, -13 and below
C<high>; C<realtime> is never chosen.  A class counts as the nice value 16,
8, 0, -8, -16 or -20, in the order of the list above.

=item *

Of C<rlimit>, the resources C<AS> and C<DATA> become C<ProcessMemoryLimit>,
C<CPU> becomes C<PerProcessUserTimeLimit>, and C<NPROC> becomes
C<ActiveProcessLimit>.  The soft value is used if it is given and is not
C<'unlimited'>, else the hard one: Windows has one limit, and ends the child
when it is reached.  The
other resources have no counterpart, and are unsupported.

=back

Where C<win_priority> or C<win_job> is given too, it wins over the value
made from C<nice> or C<rlimit>.

On other systems C<win_job> is unsupported, and C<win_priority> is turned
into C<nice>: the increment from this process's nice value to the class's
value in the table above.  So C<< win_priority => 'idle' >> in a process with
the nice value 0 is C<< nice => 16 >>, with the limits of C<nice>.  If C<nice>
is given too, it wins.  An unknown class makes the call fail with C<EINVAL>.

=head2 How every child is started: C<%Proc::Spawner::WINDOWS>

This hash (EXPERIMENTAL) is read at each call, so a C<local> change holds
for one call.  It has three entries, shown here with their defaults; "on" is
a true value, "off" a false one:

=over 4

=item C<< new_group => 'auto' >>

Whether the child is put into a process group of its own.  Windows turns
Ctrl-C off in such a group.

C<'auto'> (the default since version 0.13) does it only for a child that
would have SIGINT ignored on POSIX.  That is the case when C<sigignore> has
C<INT>, or when C<$SIG{INT}> is C<'IGNORE'> in this process and C<sigdefault>
does not have C<INT>.  (L<Proc::ShellSpawn> starts its background jobs so,
and not its foreground commands.)  C<1> does it for every child (the default
up to version 0.12), C<0> for none.  The attribute C<< pgroup => 0 >> gives a
child a group of its own as well.

A child in this process's group gets a Ctrl-C typed at the console, as a
POSIX child in the foreground process group gets SIGINT; it handles it or
dies of it.  A child in a group of its own does not get it, unless it turns
Ctrl-C on again for itself (F<perl.exe> does so, by its source).  Perl's own
C<system> does the same as C<'auto'>: the child of C<system LIST> stays in
Perl's group, and the child of C<system 1, ...> gets a group of its own.

=item C<< kill_with_parent => 0 >>

On: the child is put into a job object whose only handle this process has.
When this process ends, however it ends, Windows ends everything in the job:
the child and whatever the child started.  They are ended by
C<TerminateProcess>, with no chance to clean up.  Off (the default since
version 0.13): no job is made, and a child that is still running when this
process ends goes on running, as on POSIX and as with Perl's own C<system>.

=item C<< new_console => 1 >>

On (the default): a child that has none of fds 0, 1 and 2 gets a console of
its own, as with Perl's own C<system>.  Off: it shares this process's
console, and has no standard handles.

=back

Where the children are started through Perl's own C<system>
(C<$Proc::Spawner::PRIMITIVE> is C<'system1'>), none of the three applies.
Perl's own choices hold: every child is in a group of its own, and there is
no job.

=head2 What the defaults cost

None of this was tried with a real Ctrl-C.  What was checked, under Wine, is
that each child is in the process group it should be in, as Windows records
it, and that a child outlives its parent.

=over 4

=item *

A child that is still running when this process ends goes on running.  This
happens when the process is killed or crashes, when a Ctrl-C ends it (Perl
runs no C<END> blocks then), and when it exits without waiting for its
children.  (L<Proc::ShellSpawn> waits for its background jobs at exit.)  It
is the same on POSIX.  On Windows it has two more effects: a file that such
a child keeps open cannot be deleted, so a temporary directory may stay; and
the child may go on writing to the console and reading keys that are meant
for the next program.

=item *

Ctrl-C reaches only the processes on this console.  A child with a console
of its own (C<new_console>), a program with a window instead of a console,
and a detached one do not get it, and go on after this process has ended.
(On POSIX every child in the foreground process group gets SIGINT.)

=item *

Perl's C<kill> sends C<TERM> and C<BREAK> as a Ctrl-Break event to the
process group whose ID is the given process ID.  So they reach only a child
that is in a group of its own.  C<INT> is a Ctrl-C event, and a child in a
group of its own has that turned off.  So a child in this process's group
can be ended only by C<kill 'KILL'> (C<TerminateProcess>), unless it is
given a group of its own (C<< pgroup => 0 >>, or C<< new_group => 1 >>).  What
Windows does with such an event for a process that leads no group was not
checked.

=item *

Where the children are started through Perl's own C<system>, every child is
in a group of its own: Ctrl-C reaches none of them and none is killed, so
after a Ctrl-C they all go on, also the command that this process was
waiting for.

=back

No setting changes the following: Ctrl-Break at the console reaches every
process on it, also one in a group of its own (Windows turns off only Ctrl-C
there).  So it ends the background jobs too.  (This is by Windows'
documentation; it was not tried.)

=head1 VARIABLES

=over 4

=item C<%Proc::Spawner::UNSUPPORTED>

The defaults for settings that cannot be made; see L</Unsupported settings:
drop or fail>.

=item C<%Proc::Spawner::WINDOWS>

See L</WINDOWS>.

=item C<$Proc::Spawner::PRIMITIVE>

How children are started in this process: C<'posix_spawn'>, C<'fork'> or
C<'system1'>; see L</Without posix_spawn>.  To be read only.

=item C<%Proc::Spawner::MISSING>, C<@Proc::Spawner::FEATURES>

C<@FEATURES> lists the names of all the settings.  C<%MISSING> has, as its
keys, those which the way of starting children does not make itself in this
build.  To be read only.

=item C<%Proc::Spawner::SIGNUM>, C<%Proc::Spawner::SIGNAME>

The signals that Perl knows: names (without C<SIG>) to numbers, and numbers
to names.

=item C<$Proc::Spawner::TRACE>

C<undef>, or a code reference.  It is called with one line of text (without
a newline) for each thing that the module, the loop and the graph do: a
child started, a child ended, a descriptor closed.

=back

=head1 ENVIRONMENT

=over 4

=item C<PROC_SPAWNER_MISSING>

For tests.  A list of settings, separated by blanks or commas, that the
module is to treat as missing from the C library; it then makes them itself
around the call, or counts them as unsupported where that cannot be done
(L</Settings that the C library lacks, made by this process>).  Two more
words choose how children are started: C<posix_spawn>
(no posix_spawn: C<fork> and C<exec>) and C<fork> (no C<fork> either: Perl's
own C<system>; give both words).  The variable is read when the module is
loaded.  An unknown word makes the module die then.

=back

=head1 LIMITATIONS

Some state belongs to the whole process, and the module changes it for a
short while.  So these parts are safe only in a program with one thread:

=over 4

=item *

the umask, around the call of L</start> with the option C<umask>;

=item *

the signal actions and the resource limits (C<sigignore>, C<rlimit>), around
the call; on Linux the nice value and the signal mask belong to the thread;

=item *

the action of SIGCHLD, which the loop takes over while
L<wait_until|/The event loop> runs, and puts back when that returns (the
program's own handler for SIGCHLD is not called in between);

=item *

this process's own descriptors, directory, process group and IDs, where the
C library lacks a setting and the module makes it around the call.

=back

L<Proc::ShellSpawn> calls L<poll|/The event loop> from a SIGCHLD handler of its own between
its runs, while background jobs remain.  While that handler is installed,
the program's own C<sleep> and C<select> return early whenever a child ends.

A memory limit (C<rlimit>) lower than what this process uses makes the GNU C
library's posix_spawn fail with C<ENOMEM>.

Without F</proc> (FreeBSD and the like), this process's own writes (those
of L<on_write|/The event loop>) into a pipe which the caller gave it can
block.  Such a write sends C<PIPE_BUF> bytes once
C<select> says that the pipe can take them; if another writer fills the pipe
in between, Perl waits, and the loop hangs if the reader in turn waits for
Perl.  This is possible but was not observed (known issue X32 in
F<doc/pspawn-known-issues.md>).

Only Linux with the GNU C library 2.39 has been tested, and Windows under
Wine.

=head1 POSIX CONFORMANCE

Not reviewed.  This module, L<Proc::Spawner::Graph> and L<Proc::Spawner::Loop>
have not been read against POSIX.1-2024: neither against its C<posix_spawn()>
nor against the related pages of its volume System Interfaces (XSH).  Their
code cites no section of the standard (unlike the code that runs shell
strings), and nothing is claimed either way.  What they need from the C
library: section 8 of F<doc/pspawn-spawner.md>.  The conformance of the
modules that run shell strings:
L<README.md, "POSIX conformance"|https://metacpan.org/dist/Proc-Spawner/view/README.md#my-posix-conformance>.

=head1 SEE ALSO

L<Proc::Spawner::Loop>, L<Proc::Spawner::Graph>, L<Proc::ShellSpawn>;
L<Proc::Spawner::Docs>, the map of the design notes in F<doc/>, of which
F<doc/pspawn-spawner.md> is this module's.

=head1 AUTHOR

Ilya Zakharevich

=head1 COPYRIGHT AND LICENCE

Copyright (C) 2026 by Ilya Zakharevich

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.22.2 or,
at your option, any later version of Perl 5 you may have available.

=cut
