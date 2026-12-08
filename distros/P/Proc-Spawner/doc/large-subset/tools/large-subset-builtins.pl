#!/usr/bin/perl
# large-subset-builtins.pl (post4-0.04, 2026-11-05): the atomic calls without coreutils where no program runs.  Every
# such command that Proc::ShellSpawn runs in the corpus samples, with its words as expanded there, run alone in dash,
# bash --posix and ShellSpawn: the builtins (cd, read, set, export, readonly, local, shift, trap, unset, umask, jobs, wait,
# eval, ., exit, return, getopts, command, type, ...), also inside function bodies; settings alone (x=1); and a
# command that is not found (or not allowed to run).  (The calls to external programs need no such run: large-subset-runcompare.pl's logs already
# compare them, call by call; the calls to echo, printf, test, [, kill, pwd: large-subset-threeway.pl.)
# A call not found in the run runs here with PATH a directory of links to the programs of the run's list, those installed
# (post-0.12, A23; the list named in QDIR/programs.txt): the run offers only the programs of large-subset-runcompare.pl's
# list, so the name may well be installed here (wine, shellcheck, ...), while what bash's time runs must still be found.
#
# Usage (as root, with no network):
#   unshare -n perl large-subset-runcompare.pl -q samples.jsonl samples.tsv QDIR     # ShellSpawn only; builtins logged
#   unshare -n perl large-subset-builtins.pl [-l LIST.tsv] [-db DB.jsonl] QDIR
# Each distinct call (NAME=VALUE settings before it, the name, the arguments) becomes a text: the settings and
# arguments single-quoted (a plain name stays bare).  It runs as the user rc9, in a fresh copy of large-subset-runcompare.pl's directory, stdin
# /dev/null, 5 seconds at most: dash -c TEXT, bash --posix -c TEXT, perl t/try.pl TEXT (ShellSpawn from a copy of blib/
# and t/try.pl that every user can read, since post-0.14; the run's output where rc9 cannot remove it, and /home,
# /root and /tmp empty: X79, X86, below).  Compared: status, standard
# output, the files left; and the messages, as in large-subset-runreport.pl (the shells' prefixes taken off,
# compared as a multiset of characters).  Calls of functions are counted, not run (the commands of their bodies are
# taken one by one); a name a function may have (b_late) is taken where it runs: as the builtin, or as the function.
# A side effect inside an expansion (: $((z=3))) is not in the expanded words, so it is lost when the call runs alone.
use strict; use warnings; use JSON::PP; use File::Path qw(make_path remove_tree); use Cwd 'abs_path'; use Getopt::Long;
sub ss { my $s = shift; $s->{shellspawn} //= delete $s->{ours} if ref $s eq 'HASH' && exists $s->{ours}; $s }   # records made before post-0.13's rename: ShellSpawn's result under the key ours
my ($LIST, $DB, $REUSE, $SAVE, @LOAD, $ORDER); GetOptions('l=s' => \$LIST, 'db=s' => \$DB, 'reuse=s' => \$REUSE,
  'save=s' => \$SAVE, 'load=s' => \@LOAD, 'order=s' => \$ORDER) && @ARGV == 1
  or die "usage: $0 [-l LIST.tsv] [-db DB.jsonl] [-reuse OLD-DB.jsonl] [-order samples.jsonl] [-save FILE] [-load FILE ...] QDIR\n";
# (post-0.14) -order samples.jsonl: a call's examples (at most 3) are the first in the order of samples.jsonl, not of reading.
# -save FILE: the calls of QDIR (how many samples make each, its examples, kind, what was left out), for -load.  -load FILE
# (repeatable): those of several parts of the corpus (doc/large-subset/tools/parts), added up, in place of reading QDIR's
# runs (QDIR still names the list of programs, programs.txt, for a call that must be run).   # -reuse: the answers of calls an earlier run has
$> == 0 or die "run as root\n";
my $DIST = abs_path('.'); -e "$DIST/blib/arch/auto/Proc/Spawner/Spawner.so" or die "run make first, in the distribution's directory\n";
my %SKIP = map +($_ => 1), qw(Proc::ShellSpawn::Large::call Proc::ShellSpawn::Large::b_late);
my %TOOL = map +($_ => 1), qw(echo printf test [ kill pwd true false);   # coreutils: large-subset-threeway.pl

my (%calls, %samples, %skipped, %kind);   # TEXT => number of samples; examples
sub q1 { my $s = shift; $s =~ s/'/'\\''/g; "'$s'" }
for my $f (@LOAD ? () : glob "$ARGV[0]/run-*.jsonl") { open my $in, '<', $f or die;
  while (<$in>) { my $s = eval { ss(decode_json($_)) } or next; my %seen;
    for my $l (split /\n/, $s->{shellspawn}{builtins} // '') {
      my ($h, $env, $argv) = split /\035/, $l, -1; next unless defined $argv;
      if ($SKIP{$h}) { $skipped{$h eq 'Proc::ShellSpawn::Large::call' ? 'function calls' : $h}++; next }
      my @a = split /\037/, $argv, -1; my @e = grep length, split /\036/, $env;
      if (@a && $TOOL{$a[0]}) { $skipped{"coreutils $a[0]"}++; next }
      my $t = join ' ', (map { my ($n, $v) = split /=/, $_, 2; "$n=" . q1($v) } @e), !@a ? () :
        ($a[0] =~ /^[A-Za-z0-9_.:][A-Za-z0-9_.:-]*\z/ ? $a[0] : q1($a[0])),   # a name starting with - or +: quoted, or sh -c reads an option
        !@a ? () : map { $a[0] =~ /^(?:export|readonly|local|unset)\z/ && /^([A-Za-z_]\w*)(?:=(.*))?\z/s
                         ? defined $2 ? "$1=" . q1($2) : $1 : q1($_) } @a[1 .. $#a];   # NAME='value', or NAME bare: the parser takes a quoted one for no name   # the name bare: the parser takes a quoted export for no declaration
      next if $seen{$t}++; $calls{$t}++; $kind{$t} = $h; push @{$samples{$t}}, $s->{id} if $ORDER || @{$samples{$t} // []} < 3 } } }
for my $f (@LOAD) { open my $in, '<', $f or die "-load $f: $!\n"; local $/; my $r = JSON::PP->new->utf8->decode(<$in>);   # added up
  $calls{$_} += $r->{calls}{$_} for keys %{$r->{calls}}; push @{$samples{$_}}, @{$r->{samples}{$_}} for keys %{$r->{samples}};
  $skipped{$_} += $r->{skipped}{$_} for keys %{$r->{skipped}}; $kind{$_} = $r->{kind}{$_} for keys %{$r->{kind}} }
if ($ORDER) { my %o; open my $in, '<', $ORDER or die "-order $ORDER: $!\n"; my $i = 0;
  while (<$in>) { my ($id) = /^\{"id":"([^"\\]*)"/; $id //= decode_json($_)->{id}; $o{$id} = $i++ }
  for my $t (keys %samples) { my @s = sort { ($o{$a} // 1e9) <=> ($o{$b} // 1e9) } @{$samples{$t}}; $samples{$t} = [@s[0 .. ($#s < 2 ? $#s : 2)]] } }
if ($SAVE) { open my $o, '>', $SAVE or die "-save $SAVE: $!\n";
  print $o JSON::PP->new->utf8->canonical->encode({ calls => \%calls, samples => \%samples, skipped => \%skipped, kind => \%kind }), "\n"; close $o }
print STDERR scalar(keys %calls), " distinct calls; left out: ", join(', ', map "$_ $skipped{$_}", sort keys %skipped) || 'none', "\n";

my %FIXTURE = ('a.txt' => "alpha\nbeta\n", 'b.txt' => "one two\n", 'file.txt' => "hello world\n", 'c.log' => "x\n",
  '.hidden' => "h\n", 'dir/x.txt' => "in dir\n", 'dir/sub/y.sh' => "echo y\n", 'home/.profile' => '', 'empty' => '');
my $u = 'rc9'; my $W = '/var/tmp/runcompare/builtins'; my $R = "$W.rec";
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
my $COPY = "$W.dist";   # ShellSpawn runs from this copy: the distribution's own directory may lie under what the runs do not see
remove_tree($COPY); make_path("$COPY/t"); system('cp', '-a', "$DIST/blib", "$COPY/") == 0 && system('cp', "$DIST/t/try.pl", "$COPY/t/") == 0
  or die "cannot copy blib/ and t/try.pl to $COPY\n"; system('chmod', '-R', 'a+rX', $COPY) == 0 or die;
sub slot {   # one of CORPUS_SLOTS CPU slots (default: the processors), shared with the corpus runners of the machine (large-subset-
  # runcompare.pl, its head): a flock'ed file in /run/lock/corpus-slots, freed when its handle goes
  require Fcntl; my $d = '/run/lock/corpus-slots'; mkdir $d, 0755 unless -d $d;
  our $NSLOT //= $ENV{CORPUS_SLOTS} || ((`nproc 2> /dev/null` // '') =~ /(\d+)/ ? $1 : 4);
  for my $i (0 .. $NSLOT - 1) { open my $f, '>', "$d/$i" or die "$d/$i: $!\n"; return $f if flock $f, Fcntl::LOCK_EX() | Fcntl::LOCK_NB() }
  open my $f, '>', "$d/0" or die "$d: $!\n"; flock $f, Fcntl::LOCK_EX() or die "flock: $!\n"; $f }
sub run1 { my ($path, @cmd) = @_;   # $path: the run's PATH (the run's list of programs for a call not found in the run, A23)
  my $slot = slot();   # a CPU slot for the call's run (post-0.14: several may run at once)
  system('pkill', '-9', '-u', $u); remove_tree($W); make_path("$W/run");
  for my $f (sort keys %FIXTURE) { my ($d) = $f =~ m{^(.*)/}; make_path("$W/run/$d") if $d;
    open my $o, '>', "$W/run/$f" or die; print $o $FIXTURE{$f}; close $o }
  system('chown', '-R', "$u:$u", $W); chmod 0755, $W; outfiles();
  my $pid = fork // die;
  unless ($pid) { hide(); chdir "$W/run"; %ENV = (PATH => $path, LANG => 'C', LC_ALL => 'C', HOME => "$W/run/home", USER => $u);
    open STDIN, '<', '/dev/null'; open STDOUT, '>', "$R/out"; open STDERR, '>', "$R/err";
    exec '/usr/bin/setpriv', "--reuid=$u", "--regid=$u", '--clear-groups', '--inh-caps=-all', '--', '/usr/bin/timeout', '-k', '1', '5', @cmd; exit 127 }
  waitpid $pid, 0; my $st = $? >> 8; $st = 'signal ' . ($? & 127) if $? & 127; system('pkill', '-9', '-u', $u);
  my %r = (status => $st); for my $p (qw(out err)) { open my $i, '<:raw', "$R/$p"; local $/; $r{$p} = <$i> // '' }
  my @files; my $walk; $walk = sub { my ($d, $p) = @_; opendir my $dh, $d or return;
    for my $n (sort grep !/^\.\.?\z/, readdir $dh) { my $f = "$d/$n"; push @files, -d $f ? "$p$n/" : "$p$n " . (-s $f // '?');
      $walk->($f, "$p$n/") if -d $f && !-l $f } };
  $walk->("$W/run", ''); $r{files} = join "\n", @files; \%r }
my %PFX = (dash => qr/(?:\/\S*\/)?dash: \d+: /, bash => qr/(?:\/\S*\/)?bash: (?:line \d+: )?/, shellspawn => qr/(?:^|(?<=\n))sh: /);
sub msgs { my ($e, $sh) = @_; $e =~ s/$PFX{$sh}//g; join '', sort split //, $e =~ s/\n//gr }

my (%cls, %name, @list); my $j = JSON::PP->new->utf8->canonical; my $db;
open $db, '>', $DB or die "$DB: $!" if $DB;
my %old; if ($REUSE) { open my $in, '<', $REUSE or die "$REUSE: $!\n"; my (%last, @rest);   # a call's last line wins, as
  while (<$in>) { if (/"text":("(?:[^"\\]|\\.)*")/) { $last{$1} = $_ } else { push @rest, $_ } }  # ever; decoded once (a database
  for (@rest, values %last) { my $x = ss(decode_json($_)); $old{$x->{text}} = { map +($_ => $x->{$_}), qw(dash bash shellspawn) } } }   # joined from parts holds a call once per part)
my $NOPATH = '/usr/bin:/bin';   # the run's programs: as before A23, or the installed ones of its list
if (open my $pf, '<', "$ARGV[0]/programs.txt") { my $l = <$pf> // ''; if ($l =~ /^programs: (\S+), SHA-256/) { my $list = $1;
  $NOPATH = "$W.listpath"; remove_tree($NOPATH); make_path($NOPATH); chmod 0755, $NOPATH;
  open my $in, '<', $list or die "$list (from $ARGV[0]/programs.txt): $!\n"; my $n = 0;
  while (<$in>) { chomp; next if /^#/ || !length || -e "$NOPATH/$_";
    for my $d (qw(/usr/bin /bin)) { if (-f "$d/$_" && -x _) { symlink "$d/$_", "$NOPATH/$_" or die "$NOPATH/$_: $!"; $n++; last } } }
  print STDERR "not-found calls: PATH $NOPATH, $n programs of $list\n" } }
for my $t (sort keys %calls) {
  my $path = $kind{$t} eq 'not found' ? $NOPATH : '/usr/bin:/bin';
  my %r = %{ $old{$t} // { dash => run1($path, '/usr/bin/dash', '-c', $t), bash => run1($path, '/usr/bin/bash', '--posix', '-c', $t),
           shellspawn => run1($path, $^X, "-I$COPY/blib/lib", "-I$COPY/blib/arch", "$COPY/t/try.pl", $t) } };
  my ($d, $b, $o) = @r{qw(dash bash shellspawn)};
  my $eq = sub { my ($x, $y) = @_; $x->{status} eq $y->{status} && $x->{out} eq $y->{out} && $x->{files} eq $y->{files} };
  my ($db_, $do, $bo) = ($eq->($d, $b), $eq->($d, $o), $eq->($b, $o));
  my ($md, $mb, $mo) = (msgs($d->{err}, 'dash'), msgs($b->{err}, 'bash'), msgs($o->{err}, 'shellspawn'));
  my $c = $o->{status} eq '255' && $o->{err} =~ /^outside the subset/ ? 'ShellSpawn rejects it alone'
        : $db_ && $do ? ($md eq $mb && $md eq $mo ? 'same' : $mo eq $md ? 'messages: as dash' : $mo eq $mb ? 'messages: as bash' : 'messages: neither')
        : $db_ ? 'dash=bash, ShellSpawn differs' : $do ? 'dash=ShellSpawn, bash differs' : $bo ? 'bash=ShellSpawn, dash differs' : 'all three differ';
  my $n = $kind{$t} eq 'x_set' ? '(settings)' : $kind{$t} =~ /^(?:not found|denied)\z/ ? "($kind{$t})"
        : $t =~ s/^(?:\w+='(?:[^']|'\\'')*' ?)*'?([^' ]*).*/$1/sr;
  $cls{$c}{calls}++; $cls{$c}{samples} += $calls{$t}; $name{$n}{$c} += $calls{$t};
  print $db $j->encode({ text => $t, samples => $calls{$t}, examples => $samples{$t}, class => $c, %r }), "\n" if $db;
  if ($c ne 'same') { my $f = sub { my $r = shift; (my $x = "$r->{status} $r->{out}|$r->{err}") =~ s/\n/\\n/g; substr($x, 0, 70) };
    push @list, join "\t", $c, $calls{$t}, length $t > 70 ? substr($t, 0, 70) . '...' : $t, $f->($d), $f->($b), $f->($o), join(',', @{$samples{$t}}) } }
my @C = ('same', 'messages: as dash', 'messages: as bash', 'messages: neither', 'dash=bash, ShellSpawn differs', 'dash=ShellSpawn, bash differs', 'bash=ShellSpawn, dash differs', 'all three differ', 'ShellSpawn rejects it alone');
printf "%-28s %7s %8s\n", 'class', 'calls', 'samples'; printf "%-28s %7d %8d\n", $_, $cls{$_}{calls} // 0, $cls{$_}{samples} // 0 for @C;
print "\nsamples, by builtin:\n"; printf "%-9s %s\n", '', join ' ', map sprintf('%10.10s', $_), @C;
for my $t (sort { my ($x, $y) = map { my $h = $name{$_}; my $s = 0; $s += $_ for values %$h; $s } $a, $b; $y <=> $x || $a cmp $b } keys %name) {
  printf "%-9s %s\n", $t, join ' ', map sprintf('%10d', $name{$t}{$_} // 0), @C }
if ($LIST) {   # (post-0.14) the calls that differ in the messages only are counted in the header, not listed
  open my $o, '>', $LIST or die; my @m = grep /^messages: /, @C;
  print $o "# large-subset-builtins-differences.tsv (large-subset-builtins.pl -l): every builtin call whose result differs beyond\n",
    "# the messages between dash, bash --posix and ShellSpawn, or that ShellSpawn alone rejects.  The calls that differ in the\n",
    "# messages only are counted here, not listed (each with its answers: -db's database, kept with the stored runs):\n",
    (map sprintf("#   %-18s %6d calls in %6d samples\n", "$_:", $cls{$_}{calls} // 0, $cls{$_}{samples} // 0), @m),
    "class\tsamples\tcall\tdash\tbash\tShellSpawn\texamples\n", map "$_\n", sort grep !/^messages: /, @list }
