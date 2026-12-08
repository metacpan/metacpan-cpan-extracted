# POSIX.1-2024 first (D7) in the regular built-ins of Proc::ShellSpawn::Builtins: the departures marked in its POSIX
# annotations, fixed, each with its tests here; a test names its item (1 to 7) and quotes the POSIX text it follows (XCU:
# Shell and Utilities; XBD: Base Definitions).  Each string runs through t/try.pl from a file (TRY_FILE), as t/programs.t
# does, and stdout, stderr and the status are compared.  Forms the parser refuses ("--" after unalias, hash, type, jobs,
# ulimit) also run as a tree: the string parsed, then each placeholder word (DDASH, %424242, -SHSHSH) made "--", so that
# the executor's handling is tested whatever the parser accepts.  Programs (sleep, the fixtures' scripts): not on Windows.
use strict; use warnings;
use Test::More; use File::Temp 'tempdir'; use Cwd 'abs_path';
my $WIN = $^O eq 'MSWin32';
my $top = abs_path('.'); my $try = "$top/t/try.pl";
use lib map abs_path('.') . "/$_", 'lib', 'blib/arch'; use Proc::Spawner ();
my $dir = tempdir(CLEANUP => 1); chdir $dir or die "$dir: $!";

# Fixtures: bin/ with programs prog_x, fc, history, each printing its name (item 7: what a PATH search would find).
mkdir "$dir/bin" or die;
for (qw(prog_x fc history)) {
  my $f = "$dir/bin/$_"; open my $h, '>', $f or die "$f: $!"; print $h "#!/bin/sh\necho \"program $_ \$*\"\n"; close $h;
  chmod 0755, $f }

my $tree = "$dir/tree.pl";   # TRY_FILE parsed, placeholders made "--", run as a tree; TRY_INTERACTIVE: the option interactive
{ open my $h, '>', $tree or die "$tree: $!"; print $h <<'EOF'; close $h }
use strict; use warnings; use Proc::ShellSpawn; use Proc::ShellSubset::Large;
my %o = $ENV{TRY_INTERACTIVE} ? (interactive => $ENV{TRY_INTERACTIVE}) : ();
my $parse = sub { Proc::ShellSubset::Large::parse($_[0], %Proc::ShellSpawn::PARSE, %o, @_[1 .. $#_]) };
my $s = do { open my $f, '<', $ENV{TRY_FILE} or die "TRY_FILE: $!"; binmode $f; local $/; <$f> };
my $t = $parse->($s); ref $t eq 'ARRAY' or print(STDERR "outside the subset: $t->{error} at $t->{pos}\n"), exit 255;
my %dd = map +($_ => 1), qw(DDASH %424242 -SHSHSH);
sub dd { my $x = shift; if (ref $x eq 'ARRAY') { for (@$x) { ref $_ ? dd($_) : defined $_ && $dd{$_} && ($_ = '--') } }
         elsif (ref $x eq 'HASH') { dd($_) for values %$x } }
dd($t);
my ($st) = Proc::ShellSpawn::run($t, parser => $parse, %o); exit $st;
EOF

sub sh_run {   # [STDOUT, STDERR, STATUS] of TEXT: through t/try.pl; tree => 1 or interactive => MODE: through the tree runner
  my ($text, %o) = @_; my $f = "$dir/cmd"; my $err = "$dir/err";
  { open my $h, '>', $f or die "$f: $!"; binmode $h; print $h $text; close $h }
  local $ENV{TRY_FILE} = $f; local $ENV{TRY_INTERACTIVE} = $o{interactive} // '';
  my $out = $o{tree} || $o{interactive} ? `"$^X" -I"$top/lib" -I"$top/blib/arch" "$tree" 2>"$err"` : `"$^X" "$try" 2>"$err"`;
  my $st = $? >> 8; open my $e, '<', $err or die "$err: $!"; my $t = do { local $/; <$e> } // ''; close $e;
  [$out, $t, $st] }
sub jl { my ($h, $state) = @_; sprintf "%s%-*s\n", $h, 33 - length $h, $state }   # a line of jobs, as dash pads it (B3)

# ------------------------------------------------------------------ item 1: "--"
# XCU 1.4 Utility Description Defaults, OPTIONS: "Standard utilities that do not accept options, but that do accept
# operands, shall recognize "--" as a first argument to be discarded."  alias: OPTIONS None.
for ([q{alias -- a=b; alias a; echo "st=$?"}, "a='b'\nst=0\n", ''],
     [q{alias a=b; alias --; echo "st=$?"}, "a='b'\nst=0\n", ''],                # nothing after it: the listing
     [q{alias a=b; alias -- a; echo "st=$?"}, "a='b'\nst=0\n", ''],
     ["alias -- ll='echo L'\nll x", "L x\n", ''],                                  # in force on the lines after it
     [q{alias -- --; echo "st=$?"}, "st=1\n", "alias: -- not found\n"],          # only the first one is discarded
     [q{x=--; alias $x a=b; alias $x a; echo "st=$?"}, "a='b'\nst=0\n", '']) {   # also from an expansion
  my ($s, $out, $err) = @$_;
  is_deeply sh_run($s), [$out, $err, 0],
    "item 1, XCU 1.4 (\"--\" as a first argument to be discarded), alias: " . ($s =~ s/\n/|/gr) }

# The utilities with options: XBD 12.2 Utility Syntax Guidelines, Guideline 10: "The first -- argument that is not an
# option-argument should be accepted as a delimiter indicating the end of options."  (unalias, hash, jobs: "shall conform to
# XBD 12.2"; ulimit too, with exceptions not about "--"); type: OPTIONS None (XCU 1.4, as above).  The parser refuses these
# forms: through try.pl either refused (outside the subset, 255) or as here; as a tree, always as here.
{ my @t = (
    [q{alias a=b c=d; unalias DDASH a; alias; echo "st=$?"}, "c='d'\nst=0\n", '', 'unalias -- NAME'],
    [q{alias a=b; unalias DDASH; alias; echo "st=$?"}, "a='b'\nst=0\n", '', 'unalias -- (no operand: as dash, A5)'],
    [q{hash DDASH nosuch_x; echo "st=$?"}, "st=1\n", "sh: hash: nosuch_x: not found\n", 'hash -- NAME'],
    [q{type DDASH alias; echo "st=$?"}, "alias is a shell builtin\nst=0\n", '', 'type -- NAME'],
    [q{jobs %424242; echo "st=$?"}, "st=0\n", '', 'jobs --']);
  push @t, [q{hash DDASH prog_x; hash DDASH}, "$dir/bin/prog_x\n", '', 'hash -- NAME; hash -- (the listing)'],
           [q{(exit 3) & sleep 0.3; jobs %424242 %1; echo "st=$?"}, jl('[1] + ', 'Done(3)') . "st=0\n", '', 'jobs -- %1']
    unless $WIN;
  local $ENV{PATH} = "$dir/bin:$ENV{PATH}" unless $WIN;
  for (@t) { my ($s, $out, $err, $what) = @$_;
    is_deeply sh_run($s, tree => 1), [$out, $err, 0], "item 1, XBD 12.2 Guideline 10 / XCU 1.4, as a tree: $what";
    (my $p = $s) =~ s/DDASH|%424242/--/g; my $r = sh_run($p);
    if ($r->[2] == 255 && $r->[1] =~ /^outside the subset: /) { pass "item 1, through the parser: refused: $p" }
    else { is_deeply $r, [$out, $err, 0], "item 1, through the parser: $p" } } }

# ------------------------------------------------------------------ item 2: type's message on stderr
# XCU 1.4 Utility Description Defaults, STDERR: "A diagnostic message shall be written to standard error whenever an error
# condition occurs."  A name not found is an error for type (XCU type, EXIT STATUS: ">0 An error occurred."; 127: A5, as dash).
is_deeply sh_run(q{type nosuch_x; echo "st=$?"}), ["st=127\n", "sh: nosuch_x: not found\n", 0],
  'item 2, XCU 1.4 (a diagnostic message to standard error): type NAME not found: the message on stderr, status 127';
is_deeply sh_run(q{type ./nosuch_x; echo "st=$?"}), ["st=127\n", "sh: ./nosuch_x: not found\n", 0],
  'item 2, XCU 1.4: type PATHNAME not found: the message on stderr';
is_deeply sh_run(q{type alias nosuch_x times 2>&1; echo "st=$?"}),
  ["alias is a shell builtin\nsh: nosuch_x: not found\ntimes is a special shell builtin\nst=127\n", '', 0],
  'item 2, XCU 1.4: the message between the other lines, in the operands\' order';

# ------------------------------------------------------------------ item 3: type and B2's names
# XCU type, DESCRIPTION: "The type utility shall indicate how each argument would be interpreted if used as a command name."
# history, fc, bind, help, compopt, logout run as built-ins that do nothing (B2; XCU 2.9.1.4 1.b: unspecified), so type says so.
{ my @b2 = qw(history fc bind help compopt logout);
  is_deeply sh_run(qq{type @b2; echo "st=\$?"; history; echo "st=\$?"}),
    [join('', map "$_ is a shell builtin\n", @b2) . "st=0\nst=0\n", '', 0],
    'item 3, XCU type (how each argument would be interpreted if used as a command name): B2\'s names are built-ins';
  is_deeply sh_run(q{history() { echo F; }; history; type history}), ["F\nhistory is a shell function\n", '', 0],
    'item 3, XCU type: a function of that name runs first, and type says so';
  SKIP: { skip 'the fixtures are shell scripts', 1 if $WIN;
    local $ENV{PATH} = "$dir/bin";   # interactive => 'dash' (dash has none of them): a program by that name, as before
    is_deeply sh_run(q{type history help; echo "st=$?"; history x}, interactive => 'dash'),
      ["history is $dir/bin/history\nst=127\nprogram history x\n", "sh: help: not found\n", 0],
      'item 3, XCU type: with interactive => \'dash\', a program of that name, as it runs' } }

# ------------------------------------------------------------------ item 4: jobs that ended
# XCU jobs, OPTIONS: "By default, the jobs utility shall display the status of all background jobs, both running and
# suspended, and all jobs whose status has changed and have not been reported by the shell."  STDOUT, <state>: "Done" (exit
# status zero), "Done(code)".  DESCRIPTION: "When jobs reports the termination status of a job, the shell shall remove the job
# from the background jobs list and the associated process ID from the list of those "known in the current shell execution
# environment"" (XCU wait: an unknown process ID: "as if they were known process IDs that exited with exit status 127").
# STDOUT: "If the job was terminated by a signal, the format of <state> is unspecified, but it shall be visibly distinct
# from all of the other <state> formats shown here and shall indicate the name or description of the signal causing the
# termination": strsignal's text, as dash and bash give it.
SKIP: { skip 'sleep is a program', 11 if $WIN;
  my ($term, $kill) = map +(Proc::Spawner::__strsignal($_))[0], 15, 9;
  for ([q{true & sleep 0.3; jobs; echo "st=$?"; jobs; echo "st=$?"}, jl('[1] + ', 'Done') . "st=0\nst=0\n", '', 'Done, once'],
       [q{(exit 3) & sleep 0.3; jobs; jobs}, jl('[1] + ', 'Done(3)'), '', 'Done(3), once'],
       [q{sleep 30 & kill $!; sleep 0.3; jobs; echo "st=$?"; jobs}, jl('[1] + ', $term) . "st=0\n", '', 'ended by SIGTERM: the signal described, once'],
       [q{sleep 30 & kill -9 $!; sleep 0.3; jobs}, jl('[1] + ', $kill), '', 'ended by SIGKILL: the signal described'],
       [q{sh -c 'exit 143' & sleep 0.3; jobs}, jl('[1] + ', 'Done(143)'), '', 'an exit status of 128 + a signal number is still Done(code)'],
       [q{sleep 0 & sleep 0.5; jobs; wait $!; echo "st=$?"}, jl('[1] + ', 'Done') . "st=127\n", '',
        'reported: its process ID no longer known to wait (127)'],
       [q{sleep 1 & true & sleep 1 & sleep 0.3; jobs; echo ==; jobs; echo ==; sleep 1 & jobs},
        jl('[1]   ', 'Running') . jl('[2] - ', 'Done') . jl('[3] + ', 'Running') . "==\n"
        . jl('[1] - ', 'Running') . jl('[3] + ', 'Running') . "==\n"
        . jl('[1]   ', 'Running') . jl('[3] - ', 'Running') . jl('[2] + ', 'Running'), '',
        'the others keep their numbers; a new job gets the lowest one free (A5: dash\'s slots)'],
       [q{false & sleep 0.3; jobs %1 %1; echo "st=$?"}, jl('[1] + ', 'Done(1)') . "st=2\n", "sh: jobs: No such job: %1\n",
        'an operand: reported once, then no such job'],
       [q{sleep 0 & sleep 0.5; [ "$(jobs -p)" = "$!" ] && echo same; jobs}, "same\n" . jl('[1] + ', 'Done'), '',
        '-p: the process ID, no status reported: the job stays (as dash)'],
       [q{true & sleep 0.3; jobs | cat; jobs}, jl('[1] + ', 'Done') x 2, '',
        'reported in a pipeline element (rule E, as bash): the shell\'s own list keeps it'],
       [q{true & sleep 0.3; jobs; true & sleep 0.3; jobs}, jl('[1] + ', 'Done') x 2, '',
        'the number of a reported job is free again']) {
    my ($s, $out, $err, $what) = @$_;
    is_deeply sh_run($s), [$out, $err, 0], "item 4, XCU jobs (jobs whose status has changed and have not been reported): $what" } }

# ------------------------------------------------------------------ item 5: bg, fg and "--"
# XCU bg, fg: OPTIONS None, so XCU 1.4 (item 1): "--" as a first argument to be discarded.  XCU bg: "If job control is
# disabled, the bg utility shall exit with an error and no job shall be placed in the background." (fg: likewise; status 2: B3)
for my $u (qw(bg fg)) {
  is_deeply sh_run(qq{$u --; echo "st=\$?"}), ["st=2\n", "sh: $u: No current job\n", 0], "item 5, XCU 1.4: '$u --' as '$u' alone";
  is_deeply sh_run(qq{$u -- %1; echo "st=\$?"}), ["st=2\n", "sh: $u: job %1 not created under job control\n", 0],
    "item 5, XCU 1.4: '$u -- %1' as '$u %1'" }

# ------------------------------------------------------------------ item 6: ulimit -H and -S both
# XCU ulimit, SYNOPSIS "ulimit [-H|-S] ..." and RATIONALE: "the SYNOPSIS lists the options as mutually exclusive": both given,
# the result is unspecified, so A5 decides: as dash, the last one counts.  A resource whose soft and hard limits differ, if any.
SKIP: { my %res = defined &Proc::Spawner::__rlimits ? Proc::Spawner::__rlimits() : ();
  skip 'no getrlimit here', 3 unless %res;
  my %ul = (s => ['STACK', 1024], n => ['NOFILE', 1], c => ['CORE', 512], d => ['DATA', 1024], f => ['FSIZE', 512],
            v => ['AS', 1024], t => ['CPU', 1]);   # (as Proc::ShellSpawn::Builtins's %UL)
  my $v = sub { my ($l, $h) = @_; my ($n, $div) = @{$ul{$l}};
    my $x = (Proc::Spawner::__getrlimit($res{$n}))[$h]; $x eq 'unlimited' ? $x : int($x / $div) };
  my ($l) = grep { defined $res{$ul{$_}[0]} && $v->($_, 0) ne $v->($_, 1) } qw(s n c d f v t);
  diag 'no resource with soft and hard limits that differ: item 6 cannot tell -H from -S here' unless $l; $l //= 's';
  my ($soft, $hard) = map $v->($l, $_), 0, 1;
  is_deeply sh_run("ulimit -H -S -$l; ulimit -S -H -$l; ulimit -HS -$l; ulimit -SH -$l; ulimit -$l -H -S; ulimit -H$l -S"),
    [join('', map "$_\n", $soft, $hard, $soft, $hard, $soft, $soft), '', 0],
    "item 6, XCU ulimit ([-H|-S] mutually exclusive: A5, as dash): the last counts (-$l)";
  # item 1 for ulimit (XBD 12.2 Guideline 10): "--" ends the options, as a tree (the parser refuses it)
  is_deeply sh_run("ulimit -$l -SHSHSH; ulimit -H -$l -SHSHSH", tree => 1), ["$soft\n$hard\n", '', 0],
    "item 1, XBD 12.2 Guideline 10, as a tree: ulimit -$l --";
  is_deeply sh_run('ulimit -SHSHSH; ulimit', tree => 1), [sh_run('ulimit')->[0] x 2, '', 0],
    'item 1, XBD 12.2 Guideline 10, as a tree: ulimit -- (-f)' }

# ------------------------------------------------------------------ item 7: fc with interactive => 'dash'
# XCU 1.7 Intrinsic Utilities: "intrinsic utilities are not subject to a PATH search during command search and execution"; fc
# is one of them.  With interactive => 'dash' (dash has no fc) a program fc on PATH is not run: not found, 127, as type says.
SKIP: { skip 'the fixtures are shell scripts', 3 if $WIN;
  local $ENV{PATH} = "$dir/bin:$ENV{PATH}";
  is_deeply sh_run(q{fc -l; echo "st=$?"; type fc; echo "st=$?"}, interactive => 'dash'),
    ["st=127\nst=127\n", "sh: fc: not found\n" x 2, 0],
    'item 7, XCU 1.7 (intrinsic: not subject to a PATH search): interactive => \'dash\': the program fc is not run';
  is_deeply sh_run(q{fc -l; echo "st=$?"; type fc}, interactive => 'nop'), ["st=0\nfc is a shell builtin\n", '', 0],
    'item 7, XCU 1.7: interactive => \'nop\' (the default): fc does nothing (B2)';
  is_deeply sh_run(q{history; echo "st=$?"}, interactive => 'dash'), ["program history \nst=0\n", '', 0],
    'item 7: history is no intrinsic utility (XCU 2.9.1.4 1.b: unspecified): with \'dash\' still the program, as dash' }

# ------------------------------------------------------------------ item 8: hash and built-ins
# XCU hash, DESCRIPTION: "Utilities provided as built-ins to the shell and functions shall not be reported by hash."  Built-ins
# here: what type calls one (B2's names too, unless interactive => 'dash'); none is looked up in PATH or remembered, and the
# listing leaves out one that ran as a program (pwd and test outside %INPROC) and was remembered then.
SKIP: { skip 'the fixtures are shell scripts', 4 if $WIN;
  local $ENV{PATH} = "$dir/bin:$ENV{PATH}";
  is_deeply sh_run(q{f() { :; }; hash history fc cd echo f prog_x; echo "st=$?"; hash}), ["st=0\n$dir/bin/prog_x\n", '', 0],
    'item 8, XCU hash ("built-ins ... and functions shall not be reported"): B2\'s names, cd, echo, a function: not recorded';
  is_deeply sh_run(q{hash DDASH history; hash DDASH}, tree => 1), ['', '', 0], 'item 8, XCU hash: as a tree, after "--"';
  is_deeply sh_run(q{hash history fc; echo "st=$?"; hash}, interactive => 'dash'),
    ["st=1\n$dir/bin/history\n", "sh: hash: fc: not found\n", 0],
    'item 8, XCU hash: interactive => \'dash\': history a program (recorded), fc intrinsic (XCU 1.7: no PATH search)';
  local $ENV{PROC_SHELLSPAWN_INPROC} = 'none';
  is_deeply sh_run(q{pwd >/dev/null; [ a = a ]; test a = a; prog_x >/dev/null; hash}), ["$dir/bin/prog_x\n", '', 0],
    'item 8, XCU hash: pwd, [ and test run as programs (PROC_SHELLSPAWN_INPROC=none): built-ins all the same, not reported' }

chdir $top; done_testing;
