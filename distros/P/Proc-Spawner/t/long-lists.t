# X60 (ours; fixed post-0.12 by JH1, the user, 2026-11-15): a loop of the shell layer whose steps finish at once ran
# each next step from inside the one before, so 100 items or more made Perl warn "Deep recursion" (and memory grew with
# the items).  Now one helper, loop_async, runs such steps in a plain loop.  Each string here has 300 items, run in this
# process; any warning fails the test.  No program runs: the same on every platform.
use strict; use warnings;
use Test::More; use File::Spec;
use Proc::ShellSubset::Large; use Proc::ShellSpawn;
my @warn; local $SIG{__WARN__} = sub { push @warn, @_ };
my $n = 300; my @i = 1 .. $n;
my %case = (
  'export, many names'                   => 'export ' . join(' ', map "a$_", @i),
  'settings before a command'            => join(' ', map "x$_=$_", @i) . ' true',
  'settings alone'                       => join(' ', map "y$_=$_", @i),
  'a double-quoted word, many expansions' => 'z=1; v="' . ('$z' x $n) . '"',
  'a here-document, many expansions'     => "z=1; : <<E\n" . ('$z ' x $n) . "\nE",
  'case, many patterns not matching'     => 'case zz in ' . join('|', map "a$_", @i) . ') false;; esac',
  'redirections, many'                   => ': ' . join(' ', map '2>&1', @i),
  'pattern parts, many'                  => 'case ' . ('a' x $n) . ' in ' . join('', map '"a"', @i) . ') : ;; *) false;; esac',
);
# X89 (post-0.14): a step that ends at once now calls its continuation at once, and the lists, and-or lists and case
# items go on in a plain loop; a loop's next round still comes from the event loop.  So these grow neither the stack nor
# the memory: lists of thousands of builtins, a long fall-through case, and (below) a loop of 100,000 rounds (Linux: the
# resident size after it at most 1 MB above that after 10,000 rounds; about 5 seconds)
$case{'X89: a list of 5000 builtins'} = join '; ', map "y=$_; :", 1 .. 5000;
$case{'X89: an and-or list of 2000'} = join ' && ', (':') x 2000;
$case{'X89: case, 1000 items falling through'} = 'case a in a) : ;& ' . join(' ', map "b$_) : ;&", 1 .. 1000) . ' z) : ;; esac';
for my $name (sort keys %case) {
  @warn = ();
  my $st = Proc::ShellSpawn::run($case{$name});
  is $st, 0, "$name: status 0";
  is "@warn", '', "$name: no warning";
}
sub rss { open my $s, '<', '/proc/self/status' or return; (map /^VmRSS:\s+(\d+)/, <$s>)[0] }
sub grows {   # NAME, the text of a loop of N rounds (a code ref): status 0, no warning, and (Linux) a resident size after N
  my ($name, $text, $n, $warm) = @_;   # rounds at most 1 MB above that after $warm rounds
  open my $keep, '>&', \*STDOUT or die; open STDOUT, '>', File::Spec->devnull or die;   # (output: not for TAP)
  @warn = (); my $st0 = Proc::ShellSpawn::run($text->($warm)); my $r0 = rss();
  my $st1 = Proc::ShellSpawn::run($text->($n)); my $r1 = rss();
  open STDOUT, '>&', $keep or die;
  is "$st0 $st1 @warn", '0 0 ', "$name: status 0, no warning (no deep recursion)";
  SKIP: { skip 'needs /proc/self/status (Linux)', 1 unless defined $r1;
    cmp_ok $r1 - $r0, '<=', 1024, "$name: resident size $r0 -> $r1 kB after $n rounds (at most 1 MB more than after $warm)" } }
grows('X89: a loop of 100,000 rounds', sub { "i=0; while [ \$i -lt $_[0] ]; do i=\$((i+1)); done" }, 100000, 10000);
# X102 (ours; fixed post-0.14): a loop left without its end (continue 2 or break 2 from an inner loop, return from a loop
# in a function, exit from a loop in a subshell) stayed in memory, held by a cycle through its break and continue: 10 to
# 70 kB a round of these loops
grows('X102: continue 2 from an inner loop', sub { "i=0; while [ \$i -lt $_[0] ]; do i=\$((i+1)); for j in a b; do continue 2; done; done" }, 3000, 300);
grows('X102: return from a loop in a function', sub { "f() { for j in a; do return 3; done; }; i=0; while [ \$i -lt $_[0] ]; do i=\$((i+1)); f || :; done" }, 3000, 300);
grows('X102: exit from a loop in a subshell', sub { "i=0; while [ \$i -lt $_[0] ]; do i=\$((i+1)); (for j in a; do exit 3; done) || :; done" }, 3000, 300);
done_testing;
