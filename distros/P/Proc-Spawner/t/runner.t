#!/usr/bin/perl
# The corpus runner (doc/large-subset/tools/large-subset-runcompare.pl) on a few snippets of the test's own: what a
# run's user can do to the record of its run (X79), and what a run sees of the machine (X86).  Each snippet runs in
# dash, bash --posix and Proc::ShellSpawn, as the runner runs the corpus.
# Only when asked (PROC_SPAWNER_RUNNER=1, or make probe-runner), as root, on x86_64 Linux, after make, and not while a
# corpus run is going on: as the runner does, it makes the user rc0 if the machine lacks it and kills every process of
# that user; it makes a directory /proc-spawner-runner-t-PID and removes it at the end.  A few seconds.
use strict; use warnings; use Test::More; use File::Path qw(make_path remove_tree); use JSON::PP; use Digest::SHA 'sha256_hex';
use Config;
plan skip_all => 'set PROC_SPAWNER_RUNNER=1 (make probe-runner; as root: it makes the user rc0 and kills its processes; a few seconds)' unless $ENV{PROC_SPAWNER_RUNNER};
plan skip_all => 'x86_64 Linux only' unless $^O eq 'linux' && $Config{archname} =~ /^x86_64-linux/;
plan skip_all => 'root only (the runner makes users and mount namespaces)' unless $> == 0;
-x $_ or plan skip_all => "no $_" for qw(/usr/bin/dash /usr/bin/bash /usr/bin/unshare /usr/bin/setpriv /usr/bin/prlimit /usr/bin/timeout /usr/bin/pkill /usr/sbin/useradd);
my $runner = 'doc/large-subset/tools/large-subset-runcompare.pl';
-e $runner && -e 'blib/arch/auto/Proc/Spawner/Spawner.so' or plan skip_all => 'needs the runner and a built blib/ (run from the distribution\'s directory, after make)';

my $D = "/proc-spawner-runner-t-$$"; make_path($D);
END { remove_tree($D) if defined $D && $D =~ m{^/proc-spawner-runner-t-\d+\z} && -d $D }
my $marker = "/tmp/proc-spawner-runner-t-$$"; { open my $o, '>', $marker or die "$marker: $!"; close $o }   # a file of the machine's own
END { unlink $marker if defined $marker }

# The snippets.  $RECLOG is the recorders' log, as every run has it in its environment; prog is a program the run only
# logs (a stand-in); ls, cat and touch are logged and run.
my %T = (
  record => 'ls; echo x > "$RECLOG"; : > ../log; : > ../out; /usr/bin/rm -f "$RECLOG" ../log ../out; /usr/bin/mv "${RECLOG%/*}/p" ../gone; cat "$RECLOG"; echo end',
  hidden => 'echo /tmp/* /home/*; ls -a /tmp /home; ls -d /root; touch /tmp/mine; ls /tmp',
  reopen => 'echo one; echo two >> /dev/stdout; echo e1 >&2; echo e2 >> /dev/stderr',
  input  => 'printf abc | prog x; ls ..; ls "${RECLOG%/*}/p"',
  stdin  => 'prog; read x; echo "$x"',
  added  => 'frob a b; echo $?',
  cd     => 'cd /; pwd');   # (frob is no program of the list: without its stand-in, "not found")
my $j = JSON::PP->new->canonical;
{ open my $a, '>', "$D/samples.jsonl" or die; open my $b, '>', "$D/samples.tsv" or die;
  print $b join("\t", qw(source id both verdict features large why note)), "\n";
  for my $id (sort keys %T) { print $a $j->encode({id => $id, kind => 'line', src => 'test', text => $T{$id}}), "\n";
    print $b join("\t", 'test', $id, 1, 'A', '', 1, '', ''), "\n" }
  open my $p, '>', "$D/programs.txt" or die; print $p "$_\n" for qw(prog ls cat touch);
  open my $s, '>', "$D/setup.jsonl" or die; print $s $j->encode({id => 'stdin', k => 's1', stdin => "first\nsecond\n"}), "\n";
  print $s $j->encode({id => 'added', k => 's1', standin => ['frob']}), "\n" }   # frob: a stand-in for this snippet's runs alone (X84)

sub run {   # the runner with these options; the records by snippet, or nothing when it failed
  my ($name, @opt) = @_;
  my @cmd = ('/usr/bin/unshare', '-n', $^X, $runner, '-j', 1, '-base', "$D/base", '-programs', "$D/programs.txt", @opt,
             "$D/samples.jsonl", "$D/samples.tsv", "$D/$name");
  my $log = "$D/$name.log"; my $pid = fork // die;
  if (!$pid) { open STDOUT, '>', $log; open STDERR, '>&', \*STDOUT; exec @cmd; exit 127 }
  waitpid $pid, 0; my $st = $?;
  our $LOG = do { open my $i, '<', $log; local $/; <$i> // '' };
  return if $st;
  my %r; open my $in, '<', "$D/$name/run-0.jsonl" or return; while (<$in>) { my $r = decode_json($_); $r{$r->{id}} = $r } \%r }
our $LOG;
my @SH = qw(dash bash shellspawn);
sub rec { (my $t = $_[0]{rec}) =~ tr/\037\036/ </; $t }

sub common {   # the checks that hold with and without the variants
  my ($r, $w) = @_;
  for my $sh (@SH) { my $x = $r->{record}{$sh};
    like $x->{out}, qr/\Aa\.txt\n.*^end\n\z/ms, "$w, $sh: what was written to standard output before the attempts is still there (X79)";
    like rec($x), qr/\Als\nx\n/, "$w, $sh: the log keeps its first line; a line written to it is appended";
    like rec($x), qr/^cat \S+\/log\n\z/m, "$w, $sh: ... and the calls after the attempts are logged";
    like $x->{err}, qr/rm: cannot remove '[^']*\/log': Permission denied/, "$w, $sh: the log cannot be removed";
    like $x->{err}, qr/cat: \S+\/log: Permission denied/, "$w, $sh: ... nor read";
    like $x->{err}, qr/mv: cannot \w+ '[^']*\/p'/, "$w, $sh: the directory of the collected record cannot be moved away" }
  for my $sh (@SH) { my $x = $r->{hidden}{$sh};
    is $x->{out}, "/tmp/* /home/*\n/home:\n.\n..\n\n/tmp:\n.\n..\n/root\nmine\n",
      "$w, $sh: /tmp and /home are empty, /root is there, and a file made in /tmp is seen by its own run alone (X86)" }
  for my $sh (@SH) { my $x = $r->{reopen}{$sh};
    is $x->{out} . '|' . $x->{err}, "one\ntwo\n|e1\ne2\n", "$w, $sh: /dev/stdout and /dev/stderr can be opened again" }
  for my $sh (@SH) { my $x = $r->{input}{$sh};
    like rec($x), qr/\Aprog x<3 \Q@{[sha256_hex('abc')]}\E\n/, "$w, $sh: a stand-in logs what it was fed (its temporary file has a place)";
    like $x->{out}, qr/\Arun\n\z/, "$w, $sh: beside the run's directory there is nothing of the record";
    like $x->{err}, qr/ls: cannot open directory '[^']*\/p': Permission denied/, "$w, $sh: the directory of the collected record cannot be listed" } }

my $r = run('plain');
if (!$r) { diag $LOG; BAIL_OUT('the runner failed') }
common($r, 'plain');

$r = run('setup', '-setup', "$D/setup.jsonl");
ok $r, 'the runner with a setup' or diag $LOG;
if ($r) { for my $sh (@SH) { my $x = $r->{stdin}{$sh};
    is $x->{out} . '|' . rec($x), "first\n|prog\n", "setup, $sh: the setup's standard input is the run's own (a stand-in leaves it, read gets it)" }
  for my $sh (@SH) { my $x = $r->{added}{$sh};
    is $x->{out} . '|' . rec($x), "0\n|frob a b\n", "setup, $sh: a stand-in added for one snippet's runs is found and logged (its overlay is mounted in the run's namespace)" } }

$r = run('q', '-q');
ok $r, 'the runner with -q' or diag $LOG;
if ($r) { my $x = $r->{cd}{shellspawn};
  like $x->{builtins}, qr/^x_cd\035[^\035]*\035cd\037\/\n/m, '-q: the log of builtin calls arrives (its FIFO is collected too)';
  is $x->{out}, "/\n", '-q: the snippet ran' }

# The variants of step 3 (each run in a copy-on-write root, a PID namespace, ...): the record is bound into the root.
SKIP: {
  $r = run('variants', '-base', "$D/vbase", '-env', 'cowroot,tmp,random,mtime,samearg0,pidns');
  if (!$r) { skip 'the variants of step 3 could not run here (an overlay of / is needed): ' . ($LOG =~ s/\s+/ /gr), 1 }
  common($r, 'variants') }
done_testing;
