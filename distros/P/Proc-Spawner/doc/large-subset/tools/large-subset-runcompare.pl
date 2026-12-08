#!/usr/bin/perl
# large-subset-runcompare.pl (post4-0.04, 2026-11-05; -env, -base, post-0.09): run every corpus sample the large parser
# accepts in dash, bash --posix and Proc::ShellSpawn, and record what each did, for large-subset-runreport.pl to compare.
#
# Usage (as root, from the distribution's directory, after make):
#   perl doc/large-subset/tools/large-subset-runcompare.pl [-j 4] [-n MAX] [-only ID,...|@FILE] [-env V,...] [-base DIR]
#        samples.jsonl samples.tsv OUTDIR
# samples.tsv is large-subset-yardsticks.pl -o's output (its column 'large' says which samples the parser accepts).
# OUTDIR gets run-K.jsonl per worker (one line per sample); a rerun skips the samples already there, so it can be
# stopped and started again.  -only @FILE: the IDs one per line (the first field of a line; '#' lines skipped); none:
# nothing runs.
#
# Isolation (no sample can harm the machine or another sample, or take back what its run's record holds):
# - each worker K runs as its own unprivileged user rcK (made if missing), with no network (unshare -n), CPU,
#   file-size and process limits (prlimit), a 5-second timeout, and every process of rcK killed after each run;
#   rcK has no capabilities (setpriv), so every command of a sample, kill and rm among them, reaches only what rcK
#   owns or may write: its run directory BASE/wK and its own files in the sticky directories /var/tmp, /dev/shm and
#   the run's own /tmp;
# - the run's record is kept in BASE/wK.rec, a directory of root's (X79, post-0.14).  The recorders' log (log; with -q
#   also blog, the log of builtin calls) is a FIFO there that rcK may write to and nothing more: a process of root's
#   (collector, below) reads it into a file under p/, a directory only root enters.  So a sample can add lines to the
#   log, as its recorders do, but cannot read, change or remove what is there.  The shell's standard output and errors
#   are files of rcK's in p/, opened by root before the run: the shell and what it starts write them, and may open
#   them again through /dev/stdout and /dev/stderr (and so empty or rewrite their own output, as with any file a
#   program is given as its output), but cannot name, remove or replace them.  A setup's standard input (stdin) is a
#   file of root's there, read-only; t/ is rcK's, for the recorders' temporary files;
# - every run has a mount namespace of its own in which /home, /root and /tmp are empty (X86, post-0.14: a tmpfs
#   each, with the modes 0755, 0700 and 1777), so that a sample that lists the file system (find /, ls -R /,
#   echo /*/*) does not put the names of the machine's own files into the record, and nothing that one run leaves in
#   /tmp meets the next.  Not hidden: /var/tmp and /dev/shm (-env tmp), the rest of the machine, and under BASE the
#   other workers' directories;
# - each run starts in a fresh copy of the same small directory (FIXTURE below), with HOME inside it;
# - PATH is the programs of %QUIET (run, not logged), then one directory of recorders: one for every program name on the system's PATH.  A recorder appends
#   its name and arguments to the run's log; for the names in %REAL (the programs we run in place of builtins,
#   and tools that only read or print) it then runs the real program, otherwise it exits 0 with no output, after
#   reading what the sample feeds it (to the end or to 64 KB; its size and SHA-256 join the log line after \036; not
#   the run's own standard input: IN1, post-0.12, the recorder below), unless the program never reads its standard
#   input (A24 (b): it would take what the program only inherits and another command reads, as in a while-read loop
#   around mv; the list, and rm, mv, cp, ln with -i, which do read: the recorder).
# So the three shells see the same files, the same environment and the same "programs", and only the shells differ.
# ShellSpawn runs from a copy of lib/, blib/ and t/try.pl made at the start (BASE/dist), so lib/ may be edited during a run.
#
# -env V,...: the run's environment changed for every run of the three shells (known issue X27: tries the other case of
# an assumption, or fixes what the runs would otherwise share; large-subset-environment.md, section 9).  The variants
# (%ENVV below) that mount do so as root in the run's mount namespace, before dropping to rcK, so nothing
# outside the run sees them.  BASE (-base, default /var/tmp/runcompare) holds the recorders, the copy and the runs'
# directories: it must not lie under /home, /root or /tmp, which every run hides, nor under what a variant hides (with
# tmp or private, use for instance -base /runcompare).
# The stand-in variants take their answer from this script's own environment, with a default: fail STANDIN_STATUS
# (default 1), output STANDIN_OUTPUT (default "one  two\n*\n\nlast"), mtime FIXTURE_MTIME (seconds since 1970, default
# 1577836800, 2020-01-01 00:00:00 UTC).  So  STANDIN_STATUS=2 perl large-subset-runcompare.pl -env fail ...  tries
# status 2.  The values used are written to OUTDIR/env.txt.
# -run DIR (post-0.09): ShellSpawn goes through Run (DIR: Run's blib/lib, or the directory of Run.pm), as where there is neither
# posix_spawn nor fork (M2, Proc::Spawner's primitive 'system1'): PROC_SPAWNER_MISSING="posix_spawn fork", which t/try.pl
# takes out of the environment once the modules are loaded (TRY_HIDE), so that the samples do not see it.
# -shells LIST (post-0.10): run only these of dash, bash, ours (for instance ShellSpawn alone, after a change of ours, to be
# joined with an earlier run's dash and bash; unlike -q, nothing more is logged).
# -setup FILE (X27, step 2; 2026-11-10): one example setup per sample, from large-subset-setups.pl (PREFIX-K.jsonl):
# before each run of the three shells, the files it names are made (a file with its text and mode, a directory) or
# removed in the run's copy of the fixture, its variables are added to the environment, and its standard input
# replaces /dev/null.  Only the samples the file names run (with -only: those of both).  OUTDIR/setup.txt names FILE.
# -standin LIST (X27, step 3; 2026-11-12): these programs of %REAL (below) are stand-ins too: logged, answering as the
# others (nothing, or -env output's STANDIN_OUTPUT; a setup's STANDIN_OUTPUT, STANDIN_STATUS).  A setup's own "standin"
# list does the same for its sample alone.  -env cowroot: every run gets a root of its own, a copy-on-write overlay of
# /, so that a setup can make or remove a file anywhere (its files with absolute names) and nothing a run writes stays
# (/tmp too); /dev, /proc and /sys are the real ones, the run's directory is bound in.
# -after SECONDS (post-0.11, 2026-11-12; the user, A18: the runner waits for every process of the run, with a reasonable
# timeout): after the shell ends, its background jobs still running get up to SECONDS (default 5, as the shell's own
# timeout) to end, so that their effects count whichever shell started them; then the rest is killed and the run
# records "after": "killed".  -after 0: killed at once, as before (the shells' jobs then often died before they did
# anything, while ShellSpawn finishes its jobs before it ends).  With -env pidns, process 1 of the namespace waits for all.
# -end MODE (post-0.12, K5): ShellSpawn's wait at exit for its background jobs, PROC_SHELLSPAWN_END (shell, the default; all;
# none; each with :SECONDS), hidden from the samples as -run's setting is (TRY_HIDE); OUTDIR/end.txt names it.
# -programs FILE|system (post-0.12, A23 (b), the user, 2026-11-15): the program names that get recorders, one a line
# ('#' lines skipped): by default large-subset-programs.txt beside this script, every name there whether installed or not
# and no other, so that what the samples meet is the same in every container; 'system': every name on the system's
# PATH (as before).  OUTDIR/programs.txt names the list and its SHA-256.
# -calls FILE (post-0.13, X84): large-subset-provenance.tsv, whose column CALLS names the commands each sample's text
# calls (large-subset-blocks.pl -e; names that a run marked with =, an expansion's ? and the marks themselves are not
# taken).  Each name there, and each of a setup's "standin", that has no recorder (not on the list of -programs) and is
# no builtin of dash, bash --posix or ShellSpawn (asked once, at the start; a keyword is no builtin: time), gets a stand-in for the runs of
# that sample alone: made in BASE/wK.standin before them, removed after them; each run sees it in the recorders'
# directory, by a read-only overlay in a mount namespace of the run's own (with -env cowroot: written into the run's
# root), so that PATH stays the same and the runs of other workers do not see it.  The sample's record names them
# ("standin_added").  Without -calls only a setup's "standin" names are taken.  OUTDIR/calls.txt names FILE.
# -workers-from DIR (post-0.10): each sample runs in the worker K (directory BASE/wK, user rcK) that ran it in the earlier
# run DIR (its run-K.jsonl), so that paths, $PWD and $USER are those of that run; samples not there are spread as usual.
# Spread as usual (post-0.14): the samples of the selection (accepted, within -only and -setup) are numbered in the order of
# samples.jsonl, done or not, and the sample numbered N runs in the worker N mod -j: a restart, or a part, runs each
# sample where the whole run would.
# -part FILE (post-0.14; repeatable: the samples every FILE names): of the selection, only the samples FILE names (one id
# a line, as -only); each in the worker the whole selection gives it (so -only can name a larger selection than is run:
# corpus.mk runs each variant of corpus-env-variants with its base run's -only and the variant's samples as -part).  So the corpus can be run in parts, on several machines or several at once on one, and the
# parts' run-K.jsonl joined line by line give the records of the whole run.  A part that holds none of the selection
# leaves empty run-K.jsonl files, as does an empty -only list (which never means every sample).
# Several runners at once on one machine (post-0.14): each in namespaces of its own (large-subset-isolated.sh: its own
# BASE, /var/tmp, /dev/shm and process ids, so that its pkill -u rcK reaches only its own runs); and a run waits for one
# of CORPUS_SLOTS (default: the processors) CPU slots, flock'ed files in /run/lock/corpus-slots that every runner of the
# machine shares, so that the runs at once are never more than the processors (the samples' 5-second limits).
use strict; use warnings; use JSON::PP; use File::Path qw(make_path remove_tree); use Cwd 'abs_path'; use Getopt::Long;
use POSIX ();
my ($J, $MAX, $ONLY, $Q, $ENVL, $BASE, $RUNLIB, $SHELLS, $WFROM, $SETUPF, $STANDIN, $AFTER, $ENDW) = (4, 0, '', 0, '', '/var/tmp/runcompare', '', 'dash,bash,shellspawn', '', '', '', 5, '');
my $CALLSF = '';   # -calls
my @PARTF;         # -part (repeatable)
my $PROGS = do { (my $d = abs_path($0)) =~ s{/[^/]*\z}{}; "$d/large-subset-programs.txt" };   # -q: run ShellSpawn only, and log the programs of %QUIET too, each line headed by its caller's name and \035 (for large-subset-threeway.pl),
#     and every builtin call (t/try.pl, RECBUILTIN; for large-subset-builtins.pl)
GetOptions('j=i' => \$J, 'n=i' => \$MAX, 'only=s' => \$ONLY, 'q' => \$Q, 'env=s' => \$ENVL, 'base=s' => \$BASE, 'run=s' => \$RUNLIB, 'shells=s' => \$SHELLS, 'workers-from=s' => \$WFROM, 'standin=s' => \$STANDIN, 'setup=s' => \$SETUPF, 'after=f' => \$AFTER, 'end=s' => \$ENDW, 'programs=s' => \$PROGS, 'calls=s' => \$CALLSF, 'part=s' => \@PARTF) && @ARGV == 3
  or die "usage: $0 [-j N] [-n MAX] [-only IDS|\@FILE] [-q] [-env V,...] [-base DIR] [-run RUNLIB] [-shells LIST] [-workers-from DIR] [-standin LIST] [-setup FILE] [-after SECONDS] [-end MODE] [-programs FILE|system] [-calls FILE] [-part FILE] samples.jsonl samples.tsv OUTDIR\n";
my %SETUP;   # -setup: sample id => its setup
if (length $SETUPF) { open my $in, '<', $SETUPF or die "$SETUPF: $!"; while (<$in>) { my $s = decode_json($_); $SETUP{$s->{id}} = $s }
  %SETUP or die "-setup $SETUPF: no setups\n" }
our $CURSETUP;   # the setup of the sample being run
our $ARG0;       # its $0 when the setup gives arguments
our $CUREXTRA;   # X84: the stand-ins added for it (-calls, its setup's standin), or undef
!length $RUNLIB or -e "$RUNLIB/Run.pm" or die "-run $RUNLIB: no Run.pm there\n";
my %SH = map +(($_ eq 'ours' ? 'shellspawn' : $_) => 1), split /,/, $SHELLS;   # ours: ShellSpawn's name before post-0.13's rename
/^(?:dash|bash|shellspawn)\z/ or die "-shells: dash, bash, shellspawn\n" for keys %SH;
%SH or die "-shells: none\n"; %SH = (shellspawn => 1) if $Q;
# The variants of -env: what each does, and the code of large-subset-provenance.tsv it is for.
my %ENVV = (
  posix   => 'POSIXLY_CORRECT=1 in the environment (code echo: the other case)',
  utf8    => 'LANG and LC_ALL C.UTF-8 in place of C (code locale: the other case)',
  sigpipe => 'SIGPIPE ignored, as inherited by the shells (code pipeline: the other case)',
  noproc  => 'an empty tmpfs over /proc (code devfd: the other case; as on a system without /proc)',
  tmp     => 'a fresh tmpfs on /tmp, /var/tmp and /dev/shm (code path-tmp: the runs no longer meet there)',
  random  => 'one fixed file of 1 MiB over /dev/urandom and /dev/random (code path-random: the same bytes in every run)',
  private => 'an empty tmpfs over /home, /root, /mnt, /media, /srv and /var (codes path-home, path-mnt, path-var)',
  dev     => 'a private /dev: only null, zero, full, tty, random, urandom, ptmx, pts, shm and the links fd, stdin, stdout, stderr (code path-dev)',
  fail    => 'every program the run only logs (not %REAL) exits with STANDIN_STATUS in place of 0 (code prog-status: another answer)',
  output  => 'every program the run only logs (not %REAL) prints STANDIN_OUTPUT in place of nothing (code prog-output: another answer)',
  mtime   => 'every file and directory of the run\'s copy of the fixture gets the times FIXTURE_MTIME (code time: ls -l, stat)',
  cowroot => 'a root of its own for every run: a copy-on-write overlay of / (absolute names in setups; nothing a run writes stays)',
  samearg0 => 'the three shells get the same $0, sh (code start: $0; the messages then start with sh: in all three)',
  pidns   => 'every run in a PID namespace of its own: the shell is process 2, its parent 1, in every run (code pid: $$, $PPID)',
  clock   => 'a clock that stands at FIXTURE_MTIME for the shell and what it starts (libfaketime; code time: $SECONDS, date); not to be used: libfaketime 0.9.10 opens its shared memory as descriptors 3 and 4 in every process (>&3 then succeeds)');
# The stand-ins' answers and the fixture's time (see above): from this script's environment, else the defaults.
my %STANDIN = (STANDIN_STATUS => $ENV{STANDIN_STATUS} // 1, STANDIN_OUTPUT => $ENV{STANDIN_OUTPUT} // "one  two\n*\n\nlast",
               FIXTURE_MTIME => $ENV{FIXTURE_MTIME} // 1577836800);
$STANDIN{STANDIN_STATUS} =~ /^(?:[0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\z/ or die "STANDIN_STATUS: 0 to 255\n";
$STANDIN{FIXTURE_MTIME} =~ /^[0-9]+\z/ or die "FIXTURE_MTIME: seconds since 1970\n";
my %ENV_ON = map +($_ => 1), grep length, split /,/, $ENVL;
for (sort keys %ENV_ON) { $ENVV{$_} or die "-env $_: unknown; known: ", join(', ', sort keys %ENVV), "\n" }
die "-q needs /proc (its recorder reads its caller's name there): not with -env noproc\n" if $Q && $ENV_ON{noproc};
my $FAKETIME = '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1';
$ENV_ON{clock} && !-e $FAKETIME and die "-env clock needs libfaketime ($FAKETIME; apt-get install libfaketime)\n";
my ($SJ, $ST, $OUT) = @ARGV; make_path($OUT); $OUT = abs_path($OUT);
$> == 0 or die "run as root (it makes the users rcK and drops to them)\n";
my $DIST = abs_path('.'); -e "$DIST/blib/arch/auto/Proc/Spawner/Spawner.so" or die "run make first\n";
$BASE =~ m{^/} or die "-base: an absolute path\n";
"$BASE/" =~ m{^\Q$_\E/} and die "-base $BASE lies under $_, which every run hides (X86): choose another (-base /runcompare)\n" for qw(/home /root /tmp);
require Config; $Config::Config{archname} =~ /^x86_64-linux/ or die "x86_64 Linux only: the numbers of the system calls unshare and mount\n";
for my $m (($ENV_ON{tmp} || $ENV_ON{private} ? qw(/tmp /var/tmp /dev/shm) : ()), ($ENV_ON{private} ? qw(/home /root /mnt /media /srv /var) : ()),
           ($ENV_ON{dev} ? '/dev' : ()), ($ENV_ON{noproc} ? '/proc' : ())) {
  "$BASE/" =~ m{^\Q$m\E/} and die "-base $BASE lies under $m, which -env $ENVL hides: choose another (-base /runcompare)\n" }
make_path($BASE); chmod 0755, $BASE;
my $COPY = "$BASE/dist"; remove_tree($COPY); make_path("$COPY/t");   # ShellSpawn runs from this copy
system('cp', '-a', "$DIST/lib", "$DIST/blib", $COPY) == 0 && system('cp', '-a', "$DIST/t/try.pl", "$COPY/t/") == 0 or die "copy to $COPY failed\n";
if (length $RUNLIB) { make_path("$COPY/run"); system('cp', '-a', "$RUNLIB/Run.pm", "$COPY/run/") == 0 or die "copy of Run.pm failed\n" }
system('chmod', '-R', 'a+rX', $COPY) == 0 or die;
my $RANDOM = "$BASE/random";   # -env random: 1 MiB, the same everywhere (SHA-256 of "x27-random-N", N = 0, 1, ...)
if ($ENV_ON{random}) { require Digest::SHA; open my $o, '>:raw', $RANDOM or die "$RANDOM: $!";
  print $o Digest::SHA::sha256("x27-random-$_") for 0 .. 32767; close $o; chmod 0444, $RANDOM }
my $LIMIT = 4000;   # characters of each output kept

# %QUIET: the programs Proc::ShellSpawn runs in place of the shells' builtins (R-program): run, not logged, since the
# shells' builtins leave no log either.  %REAL: logged, then run (they only read, print or make files).  rm, mv, cp,
# ln are only logged: a choice for the measurement, not for safety, since run as rcK they could reach no more than
# the shells' own redirections already can (the isolation above).
my %QUIET = map +($_ => 1), qw(echo printf test [ true false pwd kill);
my %REAL = (%QUIET, map +($_ => 1), qw(cat grep egrep fgrep sed awk sort head tail wc tr cut uniq seq expr basename
  dirname printenv env xargs tee ls mkdir touch cmp diff od rev nl paste join fold comm tac realpath readlink stat
  sha256sum md5sum base64 yes));
delete $REAL{$_} for grep !$QUIET{$_}, split /,/, $STANDIN;   # -standin: stand-ins too
# The recorders, made once: one per program name of the list (-programs), or found on the system's PATH (-programs system).
my $REC = "$BASE/bin"; remove_tree($REC); make_path($REC);
open my $r, '>', "$BASE/rec" or die; print $r <<'SH'; close $r; chmod 0755, "$BASE/rec";
#!/bin/sh
n=${0##*/}
l=$n; for a in "$@"; do l="$l$(printf '\037')$a"; done
if [ -n "$RECPARENT" ]; then read p < /proc/$PPID/comm; l="$p$(printf '\035')$l"; fi   # -q: who called it (perl, xargs, env, ...)
case " $REALNAMES " in *" $n "*) printf '%s\n' "$l" >> "$RECLOG"; exec "$REALDIR/$n" "$@";; esac   # %REAL: its input is its own
# A stand-in (IN1, post-0.12): what the sample feeds it (a pipe, a file given by <, a here-document) is read, to the end
# or to 64 KB, and its size and SHA-256 join the log line: \036 then "BYTES SHA256" ("65536+ ..." when it stopped at the
# cap).  The run's own standard input (/dev/null, or a setup's file, BASE/wK.rec/stdin beside RECLOG) is not read: a later
# read of the sample's would lose it.  Told apart by what descriptor 0 is: the same file (device and inode) as the run's
# input (inherited, or <&0, or < /dev/stdin: nothing to log), or another (read).  test -ef through /dev/stdin, which is
# /proc/self/fd/0; without /proc (-env noproc) stat's fstat of "-".  "\036closed": no descriptor 0; "\036unreadable":
# reading it failed (a directory).
# A24 (b) (the user, 2026-11-17): programs that never read their standard input are not read for either, since they
# would only take what they inherit and another command reads (a while-read loop around mv, sed's e command): their
# line is as before IN1.  rm, mv, cp, ln still are when asked to prompt (-i, -I, --interactive): they read the answer.
noin=
case $n in rm|rmdir|mv|cp|ln|mkdir|touch|chmod|chown|chgrp|mkfifo|mknod|unlink|link|truncate|sleep|ls|basename|dirname|seq|expr|readlink|realpath|stat|yes) noin=1
  case $n in rm|mv|cp|ln) for a in "$@"; do case $a in --) break;; --interactive*) noin=;; --*) ;; -*[iI]*) noin=;; esac; done;; esac;;
zcat) o=; d=; noin=1   # (the user, 2026-11-17) zcat reads its input only when it names no file (options alone), or names -
  for a in "$@"; do if [ -z "$d" ]; then case $a in --) d=1; continue;; -) noin=; break;; -?*) continue;; esac; fi
    [ "$a" = - ] && { noin=; break; }; o=1; done
  [ -n "$o" ] || noin=;; esac
if [ -n "$RECLOG" ] && [ -z "$noin" ]; then
  own=${RECLOG%/*}/stdin; [ -e "$own" ] || own=/dev/null
  if [ -e /dev/stdin ]; then [ /dev/stdin -ef "$own" ]; s=$?   # 0: the run's own, 1: another
  elif i=$(/usr/bin/stat -L -c %d:%i - 2>/dev/null); then [ "$i" = "$(/usr/bin/stat -L -c %d:%i "$own")" ]; s=$?
  else s=2; fi
  if [ $s = 1 ]; then t=${RECLOG%/*}; [ -d "$t/t" ] && t=$t/t; t=$t/in$$   # (BASE/wK.rec/t: RECLOG's own directory is root's)
    if /usr/bin/head -c 65537 > "$t" 2>/dev/null; then c=$(/usr/bin/wc -c < "$t")
      if [ "$c" -gt 65536 ]; then c=65536+; h=$(/usr/bin/head -c 65536 "$t" | /usr/bin/sha256sum); else h=$(/usr/bin/sha256sum < "$t"); fi
      l="$l$(printf '\036')$c ${h%% *}"
    else l="$l$(printf '\036')unreadable"; fi
    /usr/bin/rm -f "$t"
  elif [ $s = 2 ]; then l="$l$(printf '\036')closed"; fi
fi
printf '%s\n' "$l" >> "$RECLOG"   # one write, so that pipeline elements do not mix their lines
printf '%s' "${STANDIN_OUTPUT-}"   # -env output: the stand-in's answer (else nothing)
exit "${STANDIN_STATUS:-0}"        # -env fail
SH
my %seen;
if ($PROGS eq 'system') {
  for my $d (qw(/usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin)) {
    opendir my $dh, $d or next;
    for my $n (readdir $dh) { next if $n =~ /^\./ || $seen{$n}++ || !-x "$d/$n" || -d "$d/$n"; symlink "$BASE/rec", "$REC/$n" or die "$REC/$n: $!" } } }
else {
  open my $pl, '<', $PROGS or die "-programs $PROGS: $!";
  while (<$pl>) { chomp; next if /^#/ || !length || $seen{$_}++; m{/} and die "-programs: '$_' is not a name\n"; symlink "$BASE/rec", "$REC/$_" or die "$REC/$_: $!" } }
my $REALDIR = "$BASE/real"; remove_tree($REALDIR); make_path($REALDIR);   # the real programs, by absolute path
for my $n (keys %REAL) { for my $d (qw(/usr/bin /bin)) { if (-x "$d/$n") { symlink "$d/$n", "$REALDIR/$n"; last } } }
my $QDIR = "$BASE/quiet"; remove_tree($QDIR); make_path($QDIR);   # first in PATH: run under their own names, not logged
for my $n (keys %QUIET) { symlink "$REALDIR/$n", "$QDIR/$n" if -e "$REALDIR/$n" }

# The fixture: the same files in every run's directory.
my %FIXTURE = ('a.txt' => "alpha\nbeta\n", 'b.txt' => "one two\n", 'file.txt' => "hello world\n", 'c.log' => "x\n",
  '.hidden' => "h\n", 'dir/x.txt' => "in dir\n", 'dir/sub/y.sh' => "echo y\n", 'home/.profile' => '', 'empty' => '');

my %done;   # restart: samples already in a run-K.jsonl
for my $f (glob "$OUT/run-*.jsonl") { open my $in, '<', $f or die; while (<$in>) { my $r = eval { decode_json($_) } or next; $done{$r->{id}} = 1 } }   # (post-0.10: the keys are sorted, "id" is not first)
my %acc; { open my $in, '<', $ST or die "$ST: $!"; my $h = <$in>; chomp $h; my @h = split /\t/, $h; my %c; @c{@h} = 0 .. $#h;
  while (<$in>) { chomp; my @f = split /\t/, $_, -1; $acc{$f[$c{id}]} = [$f[$c{verdict}], $f[$c{features}]] if $f[$c{large}] } }
my %only = map +($_ => 1), grep length, $ONLY =~ /^\@(.*)/s ? do { open my $in, '<', $1 or die "$1: $!"; map { /^([^#\t\n][^\t\n]*)/ ? $1 : () } <$in> }
                                                         : split /,/, $ONLY;
my $NONE = length $ONLY && !%only;   # (post-0.14: an empty list selects nothing; it was an error, lest it mean every sample:
print STDERR "-only $ONLY: no snippet IDs: nothing to run\n" if $NONE;   #  a part's list of samples to run again may be empty)
my %part;   # -part FILE ...: the samples every FILE names (an empty FILE: none)
for my $i (0 .. $#PARTF) { open my $in, '<', $PARTF[$i] or die "-part $PARTF[$i]: $!\n";
  my %f = map +($_ => 1), grep length, map { /^([^#\t\n][^\t\n]*)/ ? $1 : () } <$in>;
  %part = $i ? map +($_ => 1), grep $f{$_}, keys %part : %f }
my (@todo, %IDX);   # %IDX: a sample's number in the whole selection, done or not, in or out of -part: its worker is that mod -j
{ open my $in, '<', $SJ or die "$SJ: $!"; my $n = 0;
  while (<$in>) { my ($id) = /^\{"id":"([^"\\]*)"/; $id //= decode_json($_)->{id};   # (the line decoded only for a sample run: 2 s for all)
    next unless !$NONE && $acc{$id} && (!%only || $only{$id}) && (!%SETUP || $SETUP{$id});
    $IDX{$id} = $n++; next if $done{$id} || @PARTF && !$part{$id};
    push @todo, decode_json($_); last if $MAX && @todo >= $MAX } }
print STDERR scalar(@todo), " samples to run, ", scalar(keys %done), " done before", (@PARTF ? ", -part " . scalar(keys %part) : ''), (%ENV_ON ? ", -env " . join(',', sort keys %ENV_ON) : ''), "\n";
if (length $RUNLIB) { require Digest::SHA; open my $e, '>', "$OUT/run.txt" or die;
  print $e "ShellSpawn through Run: PROC_SPAWNER_MISSING=\"posix_spawn fork\"; Run.pm sha256 ", Digest::SHA->new(256)->addfile("$COPY/run/Run.pm")->hexdigest, "\n"; close $e }
if (length $ENDW) { open my $e, '>', "$OUT/end.txt" or die; print $e "ShellSpawn at exit: PROC_SHELLSPAWN_END=$ENDW\n"; close $e }
{ open my $e, '>', "$OUT/programs.txt" or die; require Digest::SHA;   # (A23: which program names the run saw)
  print $e $PROGS eq 'system' ? "programs: every name on the system's PATH\n"
    : "programs: $PROGS, SHA-256 " . Digest::SHA->new(256)->addfile($PROGS)->hexdigest . "\n"; close $e }

my %EXTRA;   # X84: sample id => [the programs it calls, or its setup stands in, that get a stand-in for its runs alone]
{ my %calls;   # -calls: id => [the names its text calls, as the classifier wrote them]
  if (length $CALLSF) { open my $in, '<', $CALLSF or die "-calls $CALLSF: $!";
    while (<$in>) { next if /^#/; chomp; my ($id, undef, $c) = split /\t/; next unless defined $c;
      $calls{$id} = [map { s/:[p!-]{3}\z//r =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ger } grep !/^=/ && $_ ne '?', split / /, $c] }
    %calls or die "-calls $CALLSF: no column CALLS\n";
    open my $e, '>', "$OUT/calls.txt" or die; require Digest::SHA;
    print $e "stand-ins for the programs each sample calls (X84): ", abs_path($CALLSF), ", SHA-256 ", Digest::SHA->new(256)->addfile($CALLSF)->hexdigest, "\n"; close $e }
  my %want;
  for my $s (@todo) { my $id = $s->{id};
    $want{$id} = [grep { length && !m{[/\x00-\x1f]} && !/^\.\.?\z/ && !$QUIET{$_} && !-e "$REC/$_" && !-l "$REC/$_" }
                  do { my %u; grep !$u{$_}++, @{$calls{$id} // []}, map @{$_->{standin} // []}, grep defined, $SETUP{$id} }] }
  my %cand = map +($_ => 1), map @$_, values %want;
  if (%cand) {   # a builtin of any of the three shells keeps no stand-in (bind, fc, help, ...: bash's and ShellSpawn's, which dash
    # does not have, are not programs); a keyword does (time: a utility, which \time and command time call in bash too)
    my %bi; my $E = "$BASE/empty"; remove_tree($E); make_path($E);
    for my $sh (['/usr/bin/dash', 'case $(command -V -- "$n" 2> /dev/null) in *" is a shell builtin"|*" is a special shell builtin")'],
                ['/usr/bin/bash', '--posix', 'case $(type -t -- "$n") in builtin)']) { my $case = pop @$sh;
      open my $p, '-|', '/usr/bin/env', '-i', "PATH=$E", @$sh, '-c', "for n; do $case printf '%s\\n' \"\$n\";; esac; done", 'sh', sort keys %cand
        or die "$sh->[0]: $!"; while (<$p>) { chomp; $bi{$_} = 1 } close $p }
    open my $p, '-|', $^X, "-I$COPY/blib/lib", "-I$COPY/blib/arch", '-MProc::ShellSpawn', '-e',
      'Proc::ShellSpawn::a4(); print map "$_\n", map keys %$_, @Proc::ShellSpawn::CMDS' or die "ShellSpawn's builtins: $!";
    while (<$p>) { chomp; $bi{$_} = 1 } close $p or die "ShellSpawn's builtins: failed\n";
    for my $id (keys %want) { my @n = grep !$bi{$_}, @{$want{$id}}; $EXTRA{$id} = \@n if @n } }
  printf STDERR "stand-ins added (X84): %d samples, %d names\n", scalar(keys %EXTRA), scalar(do { my %u = map +($_ => 1), map @$_, values %EXTRA; keys %u }) if %EXTRA }

my %SSENV = ((length $RUNLIB ? (PROC_SPAWNER_MISSING => 'posix_spawn fork') : ()), (length $ENDW ? (PROC_SHELLSPAWN_END => $ENDW) : ()));
$SSENV{TRY_HIDE} = join ' ', sort keys %SSENV if %SSENV;
if (%SETUP) { open my $e, '>', "$OUT/setup.txt" or die; print $e "setups from ", abs_path($SETUPF), "\n"; close $e }
if (%ENV_ON) { open my $e, '>', "$OUT/env.txt" or die; print $e map "$_: $ENVV{$_}\n", sort keys %ENV_ON;
  my %used = (fail => 'STANDIN_STATUS', output => 'STANDIN_OUTPUT', mtime => 'FIXTURE_MTIME');
  print $e map { my $v = $used{$_}; $v ? "$v=" . JSON::PP->new->allow_nonref->encode("$STANDIN{$v}") . "\n" : () } sort keys %ENV_ON; close $e }

my %WK;   # -workers-from: sample id => its worker in that run
if (length $WFROM) { for my $f (glob "$WFROM/run-*.jsonl") { my ($k) = $f =~ /run-(\d+)\.jsonl\z/ or next;
    $k < $J or die "-workers-from $WFROM: it has run-$k.jsonl, more workers than -j $J\n";
    open my $in, '<', $f or die; while (<$in>) { my $r = eval { decode_json($_) } or next; $WK{$r->{id}} = $k } }
  %WK or die "-workers-from $WFROM: no run-K.jsonl there\n" }
my @kids;
for my $k (0 .. $J - 1) {
  my $u = "rc$k"; system("id $u >/dev/null 2>&1 || useradd -M -s /usr/sbin/nologin -d /nonexistent $u") == 0 or die "useradd $u\n";
  my $pid = fork // die; if ($pid) { push @kids, $pid; next }
  worker($k, $u, [grep { defined $WK{$_->{id}} ? $WK{$_->{id}} == $k : $IDX{$_->{id}} % $J == $k } @todo]); exit 0 }
waitpid $_, 0 for @kids;
print STDERR "finished\n";

sub worker {
  my ($k, $u, $list) = @_; my $W = "$BASE/w$k"; my $j = JSON::PP->new->utf8->canonical; my $n = 0;
  open my $out, '>>', "$OUT/run-$k.jsonl" or die; select((select($out), $| = 1)[0]);
  for my $s (@$list) {
    my $slot = slot($k);   # a CPU slot for this sample's three runs (released when $slot goes)
    my %rec = (id => $s->{id}, src => $s->{src}, text => $s->{text}, verdict => $acc{$s->{id}}[0], features => $acc{$s->{id}}[1]);
    local $CURSETUP = $SETUP{$s->{id}} && { %{$SETUP{$s->{id}}}, failed => [] }; $rec{setup} = $CURSETUP->{k} if $CURSETUP;
    local $CUREXTRA = $EXTRA{$s->{id}}; remove_tree("$W.standin");   # X84: its stand-ins, for its runs alone
    if ($CUREXTRA) { make_path("$W.standin"); chmod 0755, "$W.standin"; symlink "$BASE/rec", "$W.standin/$_" or die "$W.standin/$_: $!" for @$CUREXTRA;
      $rec{standin_added} = [sort @$CUREXTRA] }
    for my $sh (($Q ? () : ([dash => {}, '/usr/bin/dash', '-c'], [bash => {}, '/usr/bin/bash', '--posix', '-c'])),
                [shellspawn => {%SSENV},
                 $^X, "-I$COPY/blib/lib", "-I$COPY/blib/arch", (length $RUNLIB ? "-I$COPY/run" : ()), "$COPY/t/try.pl"]) {
      my ($name, $xenv, @cmd) = @$sh; next unless $SH{$name};
      local $ARG0 = $name eq 'shellspawn' ? 'sh' : $cmd[0];   # -setup with arguments: $0 as each shell has it without (so its messages' prefix)
      $rec{$name} = run1($W, $u, $s->{text}, $xenv, @cmd) }
    $rec{setup_failed} = [do { my %u; grep !$u{$_}++, @{$CURSETUP->{failed}} }] if $CURSETUP && @{$CURSETUP->{failed}};
    remove_tree("$W.standin");
    print $out $j->encode(\%rec), "\n"; $n++ }
  close $out }

sub slot {   # one of CORPUS_SLOTS CPU slots, shared by every runner of the machine (see the head): a flock'ed file, freed when its handle
  my ($k) = @_;   # goes or the process ends; the slot k mod N first, then any free one, else wait for k mod N
  require Fcntl; my $d = '/run/lock/corpus-slots'; mkdir $d, 0755 unless -d $d;
  our $NSLOT //= $ENV{CORPUS_SLOTS} || ((`nproc 2> /dev/null` // '') =~ /(\d+)/ ? $1 : 4);
  for my $i (map { ($k + $_) % $NSLOT } 0 .. $NSLOT - 1) { open my $f, '>', "$d/$i" or die "$d/$i: $!\n"; return $f if flock $f, Fcntl::LOCK_EX() | Fcntl::LOCK_NB() }
  open my $f, '>', "$d/" . ($k % $NSLOT) or die "$d: $!\n"; flock $f, Fcntl::LOCK_EX() or die "flock: $!\n"; $f }

sub run1 {   # one shell, one sample, in a fresh copy of the fixture
  my ($W, $u, $text, $xenv, @cmd) = @_;   # $xenv: variables for this shell alone (-run)
  my $R = "$W.rec";   # the run's record, where the run's user cannot change it (X79; the layout: the head of this file)
  system('pkill', '-9', '-u', $u); remove_tree($W, $R); make_path("$W/run", "$R/p", "$R/t"); chmod 0755, $R; chmod 0700, "$R/p", "$R/t";
  for my $f (sort keys %FIXTURE) { my ($d) = $f =~ m{^(.*)/}; make_path("$W/run/$d") if $d;
    open my $o, '>', "$W/run/$f" or die; print $o $FIXTURE{$f}; close $o }
  if ($CURSETUP) { for my $f (sort grep !m{^/}, keys %{$CURSETUP->{files} // {}}) {   # -setup: the sample's files, then (below) its variables and input
      my ($what, $text, $mode) = @{$CURSETUP->{files}{$f}}; my $p = "$W/run/$f"; remove_tree($p) if -e $p || -l $p;
      next if $what eq 'absent';
      eval { my ($d) = $p =~ m{^(.*)/}; make_path($d);   # (a setup that cannot be made, e.g. a file where it needs a directory:
        if ($what eq 'dir') { make_path($p) } else { open my $o, '>', $p or die "$p: $!\n"; print $o $text; close $o }   #  noted)
        chmod $mode, $p if defined $mode; 1 } or push @{$CURSETUP->{failed}}, "$f: $@" }
    if (defined $CURSETUP->{stdin}) { open my $o, '>', "$R/stdin" or die; print $o $CURSETUP->{stdin}; close $o; chmod 0444, "$R/stdin" } }
  system('chown', '-R', "$u:$u", $W, "$R/t"); chmod 0755, $W;
  if ($ENV_ON{mtime}) { my $t = $STANDIN{FIXTURE_MTIME}; my @all = ("$W/run");   # after chown, which changes only ctime
    for (my $i = 0; $i < @all; $i++) { next if -l $all[$i] || !-d _; opendir my $dh, $all[$i] or die; push @all, map "$all[$i]/$_", grep !/^\.\.?\z/, readdir $dh }
    utime $t, $t, @all or die "utime: $!" }
  { my (undef, undef, $uid, $gid) = getpwnam $u or die "no user $u\n";   # out, err: the run's own files, so that /dev/stdout and /dev/stderr, which Linux opens
    for my $lf ("$R/p/out", "$R/p/err") { open my $l, '>', $lf or die "$lf: $!\n"; close $l; chown $uid, $gid, $lf or die "chown $lf: $!\n"; chmod 0600, $lf } }   # anew by the file itself, are writable; in root's p/, so that no name leads to them
  my ($coll, $collw) = collector($R, 'log', $Q ? 'blog' : ());
  utime $STANDIN{FIXTURE_MTIME}, $STANDIN{FIXTURE_MTIME}, $W if $ENV_ON{mtime};   # also the worker's directory, the run's ".." (post-0.10: ls -la showed the day of the run)
  my %env = (($Q ? (RECPARENT => 1, RECBUILTIN => "$R/blog") : ()), PATH => $Q ? $REC : "$QDIR:$REC", HOME => "$W/run/home", LANG => 'C', LC_ALL => 'C', USER => $u, LOGNAME => $u, TERM => 'dumb',
             SHELL => '/bin/sh', RECLOG => "$R/log", REALDIR => $REALDIR, TMPDIR => "$W/run",
             REALNAMES => join(' ', sort grep { my $n = $_; !$CURSETUP || !grep $_ eq $n, @{$CURSETUP->{standin} // []} } keys %REAL),
             ($ENV_ON{posix} ? (POSIXLY_CORRECT => 1) : ()), ($ENV_ON{utf8} ? (LANG => 'C.UTF-8', LC_ALL => 'C.UTF-8') : ()),
             ($ENV_ON{fail} ? (STANDIN_STATUS => $STANDIN{STANDIN_STATUS}) : ()), ($ENV_ON{output} ? (STANDIN_OUTPUT => $STANDIN{STANDIN_OUTPUT}) : ()),
             ($CURSETUP ? %{$CURSETUP->{env} // {}} : ()), %$xenv);
  delete $env{$_} for grep !defined $env{$_}, keys %env;   # -setup: a variable given as null is unset
  my $pid = fork // die;
  unless ($pid) { close $collw;
    if (!eval { environment($W, $u); standins($W) if $CUREXTRA; 1 }) { open my $f, '>', "$R/p/envfail"; print $f $@; close $f; POSIX::_exit(125) }
    chdir "$W/run" or die; %ENV = %env;
    $SIG{PIPE} = 'IGNORE' if $ENV_ON{sigpipe};   # inherited through exec by prlimit, setpriv, timeout and the shell
    open STDIN, '<', $CURSETUP && defined $CURSETUP->{stdin} ? "$R/stdin" : '/dev/null'; open STDOUT, '>', "$R/p/out" or POSIX::_exit(126); open STDERR, '>', "$R/p/err" or POSIX::_exit(126);
    exec '/usr/bin/prlimit', '--cpu=10', '--fsize=20000000', '--nproc=400', '--',
         '/usr/bin/setpriv', "--reuid=$u", "--regid=$u", '--clear-groups', '--inh-caps=-all', '--',
         '/usr/bin/timeout', '-k', '1', '5',
         ($ENV_ON{clock} ? ('/usr/bin/env', "LD_PRELOAD=$FAKETIME", 'FAKETIME=' . POSIX::strftime('%Y-%m-%d %H:%M:%S', gmtime $STANDIN{FIXTURE_MTIME}),
           'TZ=UTC0', 'FAKETIME_DONT_FAKE_MONOTONIC=1') : ()),   # -env clock: the shell's (timeout keeps the real one)
         @cmd, $text, ($ENV_ON{samearg0} ? ('sh', @{$CURSETUP && $CURSETUP->{args} || []})
           : $CURSETUP && $CURSETUP->{args} ? ($ARG0, @{$CURSETUP->{args}}) : ());   # -setup: $0, $1 ...
    exit 127 }
  my $hung;   # X85 (post-0.13): a sample that stops its own process group (bash's suspend -f) stops timeout with it, which
  { local $SIG{ALRM} = sub { $hung = 1; system('pkill', '-KILL', '-u', $u) };   # then never ends the run: after 15 s every
    alarm 15; waitpid $pid, 0; alarm 0 }                                        # process of the run is killed (status 124)
  if (-e "$R/p/envfail") {   # (a setup that cannot be made there: recorded, the run goes on)
    die "the run's environment could not be made in the run's child: ", slurp("$R/p/envfail") unless $CURSETUP; push @{$CURSETUP->{failed}}, 'env: ' . slurp("$R/p/envfail") }
  my $st = $? >> 8; $st = 'signal ' . ($? & 127) if $? & 127; $st = 124 if $hung;   # (as timeout reports its own end)
  my $after;   # -after: the run's processes still there when the shell ended get up to $AFTER seconds (A18)
  if ($ENV_ON{pidns}) { $after = 'killed' if unlink "$R/p/killed" }   # (process 1 of the namespace waited, and says so)
  elsif ($AFTER > 0) { require Time::HiRes; my $end = Time::HiRes::time() + $AFTER;
    while (system("pgrep -u $u > /dev/null") == 0) { if (Time::HiRes::time() >= $end) { $after = 'killed'; last } Time::HiRes::sleep(0.05) } }
  system('pkill', '-9', '-u', $u);
  close $collw; waitpid $coll, 0; $? == 0 or die "the collector of $R failed (status $?)\n";   # no writer is left: it takes what the FIFOs still hold, and ends
  my %r = (status => $st, out => slurp("$R/p/out"), err => slurp("$R/p/err"), rec => slurp("$R/p/log"), $Q ? (builtins => slurp("$R/p/blog")) : (),
           $after ? (after => $after) : (), $hung ? (hung => 'killed after 15 s') : ());
  my (@files, @nomsg); my $walk; $walk = sub { no warnings "recursion"; my ($d, $p) = @_; opendir my $dh, $d or return;
    for my $n (sort grep !/^\.\.?\z/, readdir $dh) { my $f = "$d/$n";
      if (-l $f) { push @files, "$p$n -> " . readlink $f; push @nomsg, $files[-1] }
      elsif (-d $f) { push @files, "$p$n/"; push @nomsg, $files[-1]; $walk->($f, "$p$n/") }
      else { push @files, "$p$n " . (-s $f // '?') . ' ' . substr(Digest_sha($f), 0, 12);
        push @nomsg, "$p$n " . substr(Digest_sha_nomsg($f), 0, 12) } } };   # post-0.11: also without the shells' messages
  $walk->("$W/run", ''); $r{files} = join "\n", @files; $r{files_nomsg} = join "\n", @nomsg;
  \%r }

sub standins {   # X84, in the run's child, as root, after environment(): the sample's stand-ins join the recorders' directory
  my ($W) = @_;
  if ($ENV_ON{cowroot}) { symlink "$BASE/rec", "$REC/$_" or die "$REC/$_: $!\n" for @$CUREXTRA; return }   # (the run's own root)
  system('mount', '-t', 'overlay', '-o', "lowerdir=$W.standin:$REC", 'overlay', $REC) == 0 or die "overlay on $REC: failed\n" }

sub sys_mount {   # mount(2) itself, for the mounts every run makes (the mount command would cost each run an exec apiece); x86_64 Linux: SYS_mount
  my ($src, $dir, $type, $flags, $data) = @_;   # (copies: syscall takes no read-only string)
  syscall(165, $src, $dir, defined $type ? $type : 0, $flags + 0, defined $data ? $data : 0) == 0 or die "mount " . ($type // 'flags') . " on $dir: $!\n" }

sub environment {   # in the run's child, as root: a mount namespace of its own (every run: X86), then -env's mounts
  my ($W, $u) = @_; my $R = "$W.rec";
  syscall(272, 0x00020000) == 0 or die "unshare(CLONE_NEWNS): $!\n";   # x86_64 Linux: SYS_unshare, CLONE_NEWNS
  my $mt = sub { system('mount', @_) == 0 or die "mount @_: failed\n" };
  sys_mount('none', '/', undef, 0x4000 | 0x40000);   # MS_REC | MS_PRIVATE: mount --make-rprivate /
  if ($ENV_ON{cowroot}) {   # first: the other variants mount inside the new root
    my $c = "$W.cow"; make_path($c); $mt->('-t', 'tmpfs', '-o', 'mode=0755', 'none', $c); make_path("$c/u", "$c/w", "$c/r");
    $mt->('-t', 'overlay', '-o', "lowerdir=/,upperdir=$c/u,workdir=$c/w", 'overlay', "$c/r");
    $mt->('--rbind', '/dev', "$c/r/dev"); $mt->('-t', 'proc', 'proc', "$c/r/proc"); $mt->('--rbind', '/sys', "$c/r/sys");
    make_path("$c/bu", "$c/bw");   # BASE too, copy-on-write as the rest (a stand-in made in BASE/bin stays the run's own): it may be a mount
    $mt->('-t', 'overlay', '-o', "lowerdir=$BASE,upperdir=$c/bu,workdir=$c/bw", 'overlay', "$c/r$BASE");   # (isolated.sh), which the overlay of / leaves out
    $mt->('--bind', $W, "$c/r$W"); $mt->('--bind', $R, "$c/r$R");   # the run's directory and its record: the real ones
    chroot("$c/r") or die "chroot: $!\n"; chdir '/' or die }
  elsif ($CURSETUP && grep m{^/}, keys %{$CURSETUP->{files} // {}}) { die "a setup with absolute names needs -env cowroot\n" }
  my $empty = sub { make_path($_[0]); sys_mount('none', $_[0], 'tmpfs', 0, "mode=$_[1]") };   # make_path: /var/tmp under private's /var
  if ($ENV_ON{private}) { for (qw(/home /root /mnt /media /srv /var)) { $empty->($_, '0755') if -d $_ } }
  else { for (['/home', '0755'], ['/root', '0700']) { $empty->(@$_) if -d $_->[0] } }   # X86: what is the machine's own, hidden in every run;
  $empty->('/tmp', '1777') if -d '/tmp' && !$ENV_ON{tmp};                                # (tmp, below, makes its own /tmp)
  if ($ENV_ON{dev}) {
    my $keep = "$BASE/devkeep$$"; make_path($keep); $mt->('--rbind', '/dev', $keep);
    $empty->('/dev', '0755');
    for my $n (qw(null zero full tty random urandom ptmx)) { open my $t, '>', "/dev/$n" or die; close $t; $mt->('--bind', "$keep/$n", "/dev/$n") }
    for my $d (qw(pts shm)) { make_path("/dev/$d") } chmod 01777, '/dev/shm'; $mt->('--rbind', "$keep/pts", '/dev/pts');
    symlink '/proc/self/fd', '/dev/fd'; symlink "/proc/self/fd/$_->[1]", "/dev/$_->[0]" for [stdin => 0], [stdout => 1], [stderr => 2];
    $mt->('--make-rprivate', $keep); system('umount', '-l', $keep); rmdir $keep }
  if ($ENV_ON{tmp}) { $empty->($_, '1777') for qw(/tmp /var/tmp /dev/shm) }
  if ($ENV_ON{random}) { $mt->('--bind', $RANDOM, $_) for qw(/dev/urandom /dev/random) }
  if ($ENV_ON{noproc}) { $empty->('/proc', '0555') }
  if ($ENV_ON{cowroot}) {   # last: a setup's absolute names, in the new root and its fresh /tmp
    for my $f (sort grep m{^/}, keys %{$CURSETUP ? $CURSETUP->{files} // {} : {}}) {   # -setup: its absolute names
      my ($what, $text, $mode) = @{$CURSETUP->{files}{$f}}; remove_tree($f) if -e $f || -l $f; next if $what eq 'absent';
      my ($d) = $f =~ m{^(.*)/}; make_path($d) if length $d;
      if ($what eq 'dir') { make_path($f) } else { open my $o, '>', $f or die "$f: $!\n"; print $o $text; close $o }
      my (undef, undef, $uid, $gid) = getpwnam $u; chown $uid, $gid, $f; chmod $mode, $f if defined $mode } }
  if ($ENV_ON{pidns}) {   # last: a PID namespace; this process waits for its first process and ends as it ended
    syscall(272, 0x20000000) == 0 or die "unshare(CLONE_NEWPID): $!\n";   # CLONE_NEWPID: the next child is its process 1
    my $p = fork // die "fork: $!\n";
    if ($p) { waitpid $p, 0; my $st = $?; require POSIX;
      if (open my $f, '<', "$R/p/pid1-status") { $st = 0 + (<$f> // 0); close $f; unlink "$R/p/pid1-status" }   # the shell's, from process 1
      if (my $sig = $st & 127) { $SIG{$_} = 'DEFAULT' for keys %SIG; kill $sig, $$; sleep 1 } POSIX::_exit($st >> 8) }
    $mt->('-t', 'proc', 'proc', '/proc');   # its own /proc
    # process 1 (post-0.11, -after): the run goes on in its child; this one reaps every process of the namespace (orphans
    # come to it), and when the run's own process has ended, waits up to $AFTER seconds for the rest, then kills them
    my $c = fork // die "fork: $!\n"; return unless $c;
    require POSIX; require Time::HiRes; my ($cst, $end) = (0, undef);
    while (1) { my $w = waitpid(-1, defined $end ? POSIX::WNOHANG() : 0);
      if ($w == $c) { $cst = $?; $end = Time::HiRes::time() + $AFTER; next }
      last if $w < 0;   # no process left
      next if $w > 0;
      if (Time::HiRes::time() >= $end) { kill 'KILL', -1; open my $k, ">", "$R/p/killed"; close $k; $end = 9e99 }
      else { Time::HiRes::sleep(0.05) } }
    open my $f, '>', "$R/p/pid1-status" or POSIX::_exit(126); print $f $cst; close $f; POSIX::_exit(0) } }

# X79: the run's logs.  Each name is a FIFO in the record directory that the run's user may write to (mode 0622, root's:
# no reading, and in a directory of root's no removing or renaming); this process of root's copies what arrives into
# p/NAME, where the run cannot go.  Opened for reading and writing, so that a writer's open never waits and no end of
# file comes while writers come and go.  A line of up to 4,096 bytes (PIPE_BUF) arrives whole, as one write did in the
# file the log was before; a longer one may mix with another writer's.  Past 1 MiB a log is read on and dropped (4,000
# characters of it are kept in the record, $LIMIT), so that no writer ever waits for room.  It ends when the worker
# closes its end of the pipe, after the run's last process is killed: what the FIFOs still hold is taken first.
sub collector {
  my ($R, @names) = @_; my (%in, %o, %got);
  for my $n (@names) { POSIX::mkfifo("$R/$n", 0622) or die "mkfifo $R/$n: $!\n"; chmod 0622, "$R/$n" or die "chmod $R/$n: $!\n";   # (chmod: whatever the umask)
    sysopen $in{$n}, "$R/$n", POSIX::O_RDWR() | POSIX::O_NONBLOCK() or die "$R/$n: $!\n" }
  pipe my $cr, my $cw or die "pipe: $!\n";
  my $pid = fork // die "fork: $!\n";
  if ($pid) { close $cr; close $_ for values %in; return ($pid, $cw) }
  close $cw; $SIG{$_} = 'DEFAULT' for qw(ALRM PIPE);
  for my $n (@names) { open $o{$n}, '>:raw', "$R/p/$n" or POSIX::_exit(3); $got{$n} = 0 }
  my $take = sub { for my $n (@names) { while (sysread $in{$n}, my $b, 65536) {
      if ($got{$n} < 1 << 20) { defined syswrite $o{$n}, $b or POSIX::_exit(4) } $got{$n} += length $b } } };
  my $rin = ''; vec($rin, fileno $_, 1) = 1 for $cr, values %in;
  while (1) { my $n = select(my $r = $rin, undef, undef, undef); next if $n < 0;
    $take->(); last if vec($r, fileno $cr, 1) }
  $take->(); close $_ or POSIX::_exit(5) for values %o; POSIX::_exit(0) }

sub slurp { my $f = shift; open my $i, '<:raw', $f or return ''; local $/; my $t = <$i> // ''; length $t > $LIMIT ? substr($t, 0, $LIMIT) . "\n[...cut]" : $t }
# A shell's message line (post-0.11): a line starting with dash's, bash's or our prefix, whichever shell wrote it (the
# same pattern for all three, so equal texts stay equal).  large-subset-matchreport.pl drops such lines from standard
# output and compares files by files_nomsg: messages count nowhere, wherever a redirection sends them.
sub Digest_sha_nomsg { require Digest::SHA; open my $i, '<:raw', shift or return '?'; local $/; my $t = <$i> // '';
  $t =~ s/^(?:(?:\S*\/)?dash: \d+: |(?:\S*\/)?bash: (?:line \d+: )?|sh: ).*(?:\n|\z)//mg; Digest::SHA::sha256_hex($t) }
sub Digest_sha { require Digest::SHA; my $d = Digest::SHA->new(256); open my $i, '<:raw', shift or return '?'; $d->addfile($i); $d->hexdigest }
