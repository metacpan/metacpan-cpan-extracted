#!/usr/bin/perl
# large-subset-threeway.pl (post4-0.04, 2026-11-05): for the commands the subset runs as programs in place of the
# shells' builtins (echo, printf, test, [, kill, pwd), the answers of all three: dash's builtin, bash's builtin
# (--posix) and the program alone, for every argument list that the corpus samples really give them.
#
# Usage (as root, with no network):
#   unshare -n perl large-subset-runcompare.pl -q samples.jsonl samples.tsv QDIR     # ShellSpawn only, these programs logged
#   unshare -n perl large-subset-threeway.pl [-l LIST.tsv] [-db DB.jsonl] QDIR...
# Several QDIRs (post-0.11): logging runs of several environments (large-subset-environment.md, section 11); a sample
# counts once for each distinct call, however many of the runs make it.  The calls are those ShellSpawn ran as programs
# (kill: in rec through the recorder; since D7, X104, from the builtins log of Proc::ShellSpawn::Large::b_kill, kill_program
# below) and, since 0.10 (IP1), inside Perl (echo, printf, test, [, pwd: logged as builtin calls of the handler
# Proc::ShellSpawn::inproc).  -shellspawn DIR (post-0.11; -ours before post-0.13): a fourth answer, ShellSpawn alone (DIR holds blib/ and t/try.pl, as
# large-subset-runcompare.pl's BASE/dist: it is copied, world-readable), the call's words single-quoted.
# Calls made by another program (xargs printf ..., env echo ...) are left out: there every shell runs the program.
# Each distinct call (name and arguments, as logged) is run three ways, as the user rc9, in an empty directory (its
# output where rc9 cannot remove it, and /home, /root and /tmp empty: X79, X86, below),
# stdin /dev/null, 5 seconds at most: dash -c '"$@"' sh NAME ARGS..., the same with bash --posix, and the program
# itself (argv[0] = NAME).  Compared: status, standard output; and the messages, with the shells' prefix ("sh: 1: ",
# "sh: line 1: ") and the program's path taken off.  -db keeps every call with its three answers (the "database");
# -l lists the calls where the three do not agree.  The table counts calls and corpus samples (a sample may make
# several calls).
use strict; use warnings; use JSON::PP; use File::Path qw(make_path remove_tree); use Getopt::Long;
sub ss { my $s = shift; $s->{shellspawn} //= delete $s->{ours} if ref $s eq 'HASH' && exists $s->{ours}; $s }   # records made before post-0.13's rename: ShellSpawn's result under the key ours
sub records {   # (post-0.11) a log's records: one per line, but an argument or a variable may hold a newline; a record
  my ($t, $start) = @_; my @r;   # starts as $start says, a line that does not continues the record before it
  for (split /\n/, $t // '') { if (/$start/ || !@r) { push @r, $_ } else { $r[-1] .= "\n$_" } } @r }
use Config; my (%SIGNUM, %SIGNAME);   # as Proc::Spawner's tables, which b_kill uses (0: EXIT, as there)
@SIGNUM{split ' ', $Config{sig_name}} = split ' ', $Config{sig_num}; @SIGNAME{split ' ', $Config{sig_num}} = split ' ', $Config{sig_name}; $SIGNAME{0} = 'EXIT';
sub kill_program {   # X104 (post-0.14): does ShellSpawn's b_kill (Proc/ShellSpawn/Large.pm) hand this kill to the program?  Since D7
  # the program is looked up in command -p's PATH, not through the runner's recorder on PATH, so rec no longer shows it;
  # the builtins log has every kill.  b_kill answers itself a signal with no process ID (K0), and a signal that exists sent
  # to process IDs among which is $$; the log lacks $$, so such IDs count as the shell's own where the text has $$ (on the
  # runs of 2026-12-01, logged both ways, this gives exactly the 65 calls of rec).  Same in large-subset-matchreport.pl
  my ($text, $l) = @_; my (undef, @a) = split /\037/, $l, -1; my ($s, @ids) = ('TERM', @a);
  if (@ids && $ids[0] eq '-s') { shift @ids; $s = shift @ids }
  elsif (@ids && $ids[0] =~ /^-([0-9A-Za-z]+)\z/ && $ids[0] !~ /^-l/) { $s = $1; shift @ids }
  shift @ids if @ids && $ids[0] eq '--';
  return 0 if !@ids && "@a" ne '-s';
  if (defined $s) { $s = $SIGNAME{$s} // $s if $s =~ /^[0-9]+\z/; $s =~ s/^SIG// }
  !(defined $s && ($s eq 'EXIT' || $SIGNUM{$s}) && !grep(!/^-?[0-9]+\z/, @ids) && ($text // '') =~ /\$\$/) }
my ($LIST, $DB, $SSDIR, $SAVE, @LOAD, $ORDER, @REUSE); GetOptions('l=s' => \$LIST, 'db=s' => \$DB, 'shellspawn|ours=s' => \$SSDIR,
  'save=s' => \$SAVE, 'load=s' => \@LOAD, 'order=s' => \$ORDER, 'reuse=s' => \@REUSE) && (@ARGV >= 1 || @LOAD)
  or die "usage: $0 [-l LIST.tsv] [-db DB.jsonl] [-shellspawn DIST] [-order samples.jsonl] [-save FILE] [-reuse DB.jsonl ...] QDIR... | -load FILE ...\n";
# (post-0.14) -order samples.jsonl: a call's examples (at most 3) are the first in the order of samples.jsonl, not of reading.
# -save FILE: the calls of these QDIRs (how many samples make each, its examples, the calls other programs make), for -load.
# -load FILE (repeatable): those of several parts of the corpus (doc/large-subset/tools/parts), added up, in place of
# reading QDIRs.  -reuse DB (repeatable): a call whose answers a database of an earlier run holds (-db) is not run again.
$> == 0 or die "run as root\n";
my %TOOL = map +($_ => 1), qw(echo printf test [ kill pwd);
my %PROG = (map(+($_ => "/usr/bin/$_"), keys %TOOL));

my (%calls, %samples, %byprog, %seen);   # "NAME\037ARG..." => number of samples; and the samples of each
for my $f (map glob("$_/run-*.jsonl"), @ARGV) { open my $in, '<', $f or die;
  while (<$in>) { my $s = eval { ss(decode_json($_)) } or next;
    for my $l (records($s->{shellspawn}{rec}, qr/^[^\035\037]*\035/)) {
      my $who = $l =~ s/^([^\035\037]*)\035// ? $1 : 'perl';   # the caller: perl (our shell) or a program (xargs, env, ...)
      my ($n) = split /[\036\037]/, $l; next unless defined $n && $TOOL{$n};   # (\036: a stand-in's input, IN1)
      if ($who !~ /^perl/) { $byprog{$who}++; next }               # a program calls it so in every shell: no builtin involved
      next if $seen{$s->{id}}{$l}++;                               # a sample counts once per call, over all QDIRs
      $calls{$l}++; push @{$samples{$l}}, $s->{id} if $ORDER || @{$samples{$l} // []} < 3 }
    for my $b (records($s->{shellspawn}{builtins}, qr/^[^\035\036\037]*\035/)) {   # inside Perl (IP1): HANDLER \035 ENV \035 ARGV joined by \037; a record starts with any handler's name (2026-11-13: not only Proc::ShellSpawn::WORD, which glued the next Large::b_... or "not found" record to an inproc call)
      my ($h, undef, $l) = split /\035/, $b, 3; next unless defined $l;
      next unless $h eq 'Proc::ShellSpawn::inproc' || $h eq 'Proc::ShellSpawn::Large::b_kill' && kill_program($s->{text}, $l);   # X104
      my ($n) = split /\037/, $l; next unless defined $n && $TOOL{$n};
      next if $seen{$s->{id}}{$l}++;
      $calls{$l}++; push @{$samples{$l}}, $s->{id} if $ORDER || @{$samples{$l} // []} < 3 } } }
for my $f (@LOAD) { open my $in, '<', $f or die "-load $f: $!\n"; local $/; my $r = JSON::PP->new->utf8->decode(<$in>);   # added up
  $calls{$_} += $r->{calls}{$_} for keys %{$r->{calls}}; push @{$samples{$_}}, @{$r->{samples}{$_}} for keys %{$r->{samples}};
  $byprog{$_} += $r->{byprog}{$_} for keys %{$r->{byprog}} }
if ($ORDER) { my %o; open my $in, '<', $ORDER or die "-order $ORDER: $!\n"; my $i = 0;
  while (<$in>) { my ($id) = /^\{"id":"([^"\\]*)"/; $id //= decode_json($_)->{id}; $o{$id} = $i++ }
  for my $l (keys %samples) { my @s = sort { ($o{$a} // 1e9) <=> ($o{$b} // 1e9) } @{$samples{$l}}; $samples{$l} = [@s[0 .. ($#s < 2 ? $#s : 2)]] } }
if ($SAVE) { open my $o, '>', $SAVE or die "-save $SAVE: $!\n";
  print $o JSON::PP->new->utf8->canonical->encode({ calls => \%calls, samples => \%samples, byprog => \%byprog }), "\n"; close $o }
my %REUSE;   # -reuse: call => its answers in an earlier run's database
for my $f (@REUSE) { open my $in, '<', $f or die "-reuse $f: $!\n"; while (<$in>) { my $r = ss(decode_json($_)); $REUSE{join "\037", @{$r->{call}}} = $r } }
print STDERR scalar(keys %calls), " distinct calls by our shell; left out, made by other programs: ", join(', ', map "$_ $byprog{$_}", sort keys %byprog) || 'none', "\n";

my $u = 'rc9'; my $W = '/var/tmp/runcompare/three'; my $R = "$W.rec";   # a user of its own: it may run beside large-subset-runcompare.pl
system("id $u >/dev/null 2>&1 || useradd -M -s /usr/sbin/nologin -d /nonexistent $u") == 0 or die "useradd $u\n";
# X79, X86 (post-0.14), as large-subset-runcompare.pl does for every run: the run's standard output and errors are files
# of rc9's in a directory only root enters ($R: rc9 writes them, and may open them again through /dev/stdout, but
# cannot name, remove or replace them); and the run has a mount namespace of its own in which /home, /root and /tmp
# are empty, so that no call sees, or leaves, the machine's own files there.  x86_64 Linux: the numbers of the system
# calls unshare and mount.
sub hide {
  syscall(272, 0x00020000) == 0 or die "unshare(CLONE_NEWNS): $!\n";
  my $m = sub { my ($dir, $type, $flags, $data) = @_; my $src = 'none';
    syscall(165, $src, $dir, defined $type ? $type : 0, $flags + 0, defined $data ? $data : 0) == 0 or die "mount on $dir: $!\n" };
  $m->('/', undef, 0x4000 | 0x40000);   # MS_REC | MS_PRIVATE: mount --make-rprivate /
  for (['/home', 'mode=0755'], ['/root', 'mode=0700'], ['/tmp', 'mode=1777']) { $m->($_->[0], 'tmpfs', 0, $_->[1]) if -d $_->[0] } }
{ require Config; $Config::Config{archname} =~ /^x86_64-linux/ or die "x86_64 Linux only: the numbers of the system calls unshare and mount\n";
  my $p = fork // die; if (!$p) { hide(); require POSIX; POSIX::_exit(0) } waitpid $p, 0; $? == 0 or die "a mount namespace with /home, /root and /tmp empty cannot be made here\n" }
my ($UID, $GID) = (getpwnam $u)[2, 3]; defined $UID or die "no user $u\n";
sub outfiles { remove_tree($R); make_path($R); chmod 0700, $R;
  for my $p (qw(out err)) { open my $o, '>', "$R/$p" or die "$R/$p: $!\n"; close $o; chown $UID, $GID, "$R/$p" or die "chown $R/$p: $!\n"; chmod 0600, "$R/$p" } }
sub slot {   # one of CORPUS_SLOTS CPU slots (default: the processors), shared with the corpus runners of the machine (large-subset-
  # runcompare.pl, its head): a flock'ed file in /run/lock/corpus-slots, freed when its handle goes
  require Fcntl; my $d = '/run/lock/corpus-slots'; mkdir $d, 0755 unless -d $d;
  our $NSLOT //= $ENV{CORPUS_SLOTS} || ((`nproc 2> /dev/null` // '') =~ /(\d+)/ ? $1 : 4);
  for my $i (0 .. $NSLOT - 1) { open my $f, '>', "$d/$i" or die "$d/$i: $!\n"; return $f if flock $f, Fcntl::LOCK_EX() | Fcntl::LOCK_NB() }
  open my $f, '>', "$d/0" or die "$d: $!\n"; flock $f, Fcntl::LOCK_EX() or die "flock: $!\n"; $f }
sub run1 { my @cmd = @_;
  my $slot = slot();   # a CPU slot for the call's run (post-0.14: several may run at once)
  system('pkill', '-9', '-u', $u); remove_tree($W); make_path("$W/run"); system('chown', '-R', "$u:$u", $W); outfiles();
  my $pid = fork // die;
  unless ($pid) { hide(); chdir "$W/run"; %ENV = (PATH => '/usr/bin:/bin', LANG => 'C', LC_ALL => 'C', HOME => "$W/run");
    open STDIN, '<', '/dev/null'; open STDOUT, '>', "$R/out"; open STDERR, '>', "$R/err";
    exec '/usr/bin/setpriv', "--reuid=$u", "--regid=$u", '--clear-groups', '--inh-caps=-all', '--', '/usr/bin/timeout', '-k', '1', '5', @cmd; exit 127 }
  waitpid $pid, 0; my $st = $? >> 8; system('pkill', '-9', '-u', $u);
  my %r = (status => $st); for my $p (qw(out err)) { open my $i, '<:raw', "$R/$p"; local $/; $r{$p} = <$i> // '' }
  \%r }
my $OD = "$W-dist";   # -shellspawn: a world-readable copy of the distribution (blib, t/try.pl)
if ($SSDIR) { remove_tree($OD); make_path("$OD/t"); system('cp', '-a', "$SSDIR/blib", "$OD/") == 0 && system('cp', "$SSDIR/t/try.pl", "$OD/t/") == 0
    or die "-shellspawn $SSDIR: cannot copy blib/ and t/try.pl\n"; system('chmod', '-R', 'a+rX', $OD) }
sub sq { my $x = shift; $x =~ s/'/'\\''/g; "'$x'" }
sub norm { my ($e, $n) = @_; $e =~ s/^sh: (?:line \d+: |\d+: )?//mg; $e =~ s/^\S*\/\Q$n\E: /$n: /mg; $e }

my (%cls, %tool, @list, %ocl, @olist); my $j = JSON::PP->new->utf8->canonical; my $db;
open $db, '>', $DB or die "$DB: $!" if $DB;
for my $l (sort keys %calls) {
  my ($n, @a) = split /\037/, $l, -1; my ($d, $b, $p, $o);
  if (my $r = $REUSE{$l} and !$SSDIR || $REUSE{$l}{shellspawn}) { ($d, $b, $p, $o) = map { $_ && {%$_} } @$r{qw(dash bash program shellspawn)}; $o = undef unless $SSDIR }   # (-reuse: as stored, err already normalized)
  else {
  $d = run1('/usr/bin/dash', '-c', '"$@"', 'sh', $n, @a);
  $b = run1('/usr/bin/bash', '--posix', '-c', '"$@"', 'sh', $n, @a);
  $p = run1('/usr/bin/perl', '-e', 'exec { $ARGV[0] } @ARGV[1 .. $#ARGV] or exit 127', $PROG{$n}, $n, @a);   # argv[0] = NAME
  $o = $SSDIR && run1('/usr/bin/perl', "-I$OD/blib/lib", "-I$OD/blib/arch", "$OD/t/try.pl", join ' ', map sq($_), $n, @a);
  $_->{err} = norm($_->{err}, $n) for grep $_, $d, $b, $p, $o }
  my $eq = sub { my ($x, $y) = @_; $x->{status} eq $y->{status} && $x->{out} eq $y->{out} };
  my ($db_, $dp, $bp) = ($eq->($d, $b), $eq->($d, $p), $eq->($b, $p));
  my $c = $db_ && $dp ? (($d->{err} eq $b->{err} && $d->{err} eq $p->{err}) ? 'same' : 'messages only')
        : $db_ ? 'dash=bash, program differs' : $dp ? 'dash=program, bash differs' : $bp ? 'bash=program, dash differs' : 'all three differ';
  $cls{$c}{calls}++; $cls{$c}{samples} += $calls{$l}; $tool{$n}{$c} += $calls{$l};
  if ($o) { my $op = $eq->($o, $p) ? 'ShellSpawn=program' : 'ShellSpawn differs from the program'; $ocl{$op}{calls}++; $ocl{$op}{samples} += $calls{$l};
    push @olist, join "\t", $calls{$l}, join(' ', $n, @a) =~ s/\n/\\n/gr, "$o->{status} $o->{out}" =~ s/\n/\\n/gr, "$p->{status} $p->{out}" =~ s/\n/\\n/gr if $op ne 'ShellSpawn=program' }
  print $db $j->encode({ call => [$n, @a], samples => $calls{$l}, examples => $samples{$l}, class => $c, dash => $d, bash => $b, program => $p, $o ? (shellspawn => $o) : () }), "\n" if $db;
  if ($c ne 'same') { my $f = sub { my $r = shift; (my $o = "$r->{status} $r->{out}|$r->{err}") =~ s/\n/\\n/g; substr($o, 0, 70) };
    push @list, join "\t", $c, $calls{$l}, join(' ', map { (my $x = $_) =~ s/\n/\\n/g; length $x > 30 ? substr($x, 0, 30) . '...' : $x } $n, @a),
      $f->($d), $f->($b), $f->($p), join(',', @{$samples{$l}}) } }
my @C = ('same', 'messages only', 'dash=bash, program differs', 'dash=program, bash differs', 'bash=program, dash differs', 'all three differ');
printf "%-28s %7s %8s\n", 'class', 'calls', 'samples'; printf "%-28s %7d %8d\n", $_, $cls{$_}{calls} // 0, $cls{$_}{samples} // 0 for @C;
print "\nsamples, by tool:\n"; printf "%-7s %s\n", '', join ' ', map sprintf('%10.10s', $_), @C;
for my $t (sort keys %tool) { printf "%-7s %s\n", $t, join ' ', map sprintf('%10d', $tool{$t}{$_} // 0), @C }
if ($LIST) { open my $o, '>', $LIST or die; print $o "class\tsamples\tcall\tdash\tbash\tprogram\texamples\n", map "$_\n", sort @list }
if ($SSDIR) { print "\nShellSpawn alone against the program (status and output):\n", map(sprintf("%-30s %7d calls %8d samples\n", $_, $ocl{$_}{calls}, $ocl{$_}{samples}), sort keys %ocl),
    @olist ? ("\nwhere ShellSpawn differs (samples, call, ShellSpawn, program):\n", map "  $_\n", @olist) : () }
