# D7 (POSIX.1-2024 first): the departures from POSIX found in Proc::ShellSpawn::Large (the executor of the large subset)
# and fixed there, each against the text of POSIX.1-2024 (XCU: Shell and Utilities; XBD: Base Definitions).  Each snippet
# goes to t/try.pl in a file (TRY_FILE), as t/programs.t does; the output (stdout and stderr together) and the status are
# compared.  Forms the parser refuses in the text reach the executor only through expansions ($x), as here.
use strict; use warnings;
use Test::More; use File::Temp 'tempdir'; use Cwd qw(abs_path getcwd); use Config; use Time::HiRes 'time';
my $try = abs_path('t/try.pl'); my $WIN = $^O eq 'MSWin32';
my %SIGNUM; @SIGNUM{split ' ', $Config{sig_name}} = split ' ', $Config{sig_num};
my $dir = tempdir(CLEANUP => 1); chdir $dir or die "$dir: $!"; $ENV{PWD} = getcwd();
my $A4 = 'Proc::ShellSubset::Large: ';   # the start of the message of a form outside the subset (A4, status 248)
my $KILL = !$WIN && (grep -x, '/bin/kill') ? '/bin/kill' : undef;   # a real signal: the program kill

sub put_file { my ($f, $t) = @_; open my $h, '>:raw', $f or die "$f: $!"; print $h $t; close $h }
sub run_sh {   # TEXT, [$0]: the output and the status of t/try.pl running TEXT in $dir (a death by a signal: 128 + N)
  my ($s, @arg) = @_; put_file("$dir/cmd", $s);
  local $ENV{TRY_FILE} = "$dir/cmd"; my $out = `"$^X" "$try" @arg 2>&1`;
  ($out, $? & 127 ? 128 + ($? & 127) : $? >> 8) }
sub check {   # ITEM AND POSIX'S WORDS, TEXT, OUTPUT, STATUS, [$0]
  my ($what, $s, $out, $st, @arg) = @_; my ($o, $t) = run_sh($s, @arg);
  is "$o|$t", "$out|$st", "$what: " . ($s =~ s/\n/|/gr) }

# 1. XCU 2.15 return: "The return utility shall cause the shell to stop executing the current function or dot script."
#    (before: return in a '.' file ended the whole shell, or the function the '.' ran in)
{ put_file('s1', "echo in; return 3; echo no\n"); put_file('s1b', "false; return\n");
  put_file('s1c', "for j in 1 2; do echo j=\$j; return 3; done; echo no\n");
  my $w = 'item 1, XCU 2.15 return "stop executing the current function or dot script"';
  check($w, '. ./s1; echo after $?', "in\nafter 3\n", 0);
  check($w, 'f(){ . ./s1; echo f-on $?; return 5; }; f; echo after $?', "in\nf-on 3\nafter 5\n", 0);
  check($w, 'for i in 1 2; do . ./s1c; echo i=$i $?; done', "j=1\ni=1 3\nj=1\ni=2 3\n", 0);
  check($w, '. ./s1b; echo after $?', "after 1\n", 0);
  # a return out of eval text left the shell "in eval text", so that a later return outside a function ended the shell
  # silently instead of being returnout's error (X48)
  check("$w (eval text inside a function)", 'f(){ eval "return 3"; }; f; echo $?; return 5; echo no',
        "3\nsh: return: can only `return' from a function or sourced script\n", 2) }

# 2. XCU 2.15 return, EXIT STATUS: "if the return command would cause the end of execution of a trap action, the value for
#    the special parameter '?' that is considered "current" shall be the value it had immediately preceding the trap action."
#    XCU 2.12: the trap of a signal received during a foreground command runs "after the foreground command has completed"
#    (kill ... $$ included: $? is kill's 0 in the action)
{ my $w = 'item 2, XCU 2.15 return: "the value it had immediately preceding the trap action"';
  check($w, 'f(){ trap "false; return" USR1; kill -USR1 $$; }; f; echo f=$?', "f=0\n", 0);
  check("$w; XCU 2.12 after the foreground command", 'f(){ trap "echo in \$?; return" USR1; false; kill -USR1 $$; }; f; echo f=$?',
        "in 0\nf=0\n", 0);
  check("$w (a return that ends a function the action calls: its own \$?)",
        'g(){ false; return; }; f(){ trap "g; echo g=\$?" USR1; kill -USR1 $$; }; f', "g=1\n", 0);
  SKIP: { skip 'no program kill to send a real signal', 1 unless $KILL;
    check($w, qq{f(){ trap "false; return" USR1; $KILL -USR1 \$\$; }; f; echo f=\$?}, "f=0\n", 0) } }

# 3. ❰BUG❱ ours: a trap action run for a real signal that did 'return' inside a function stopped the run ("Proc::Spawner:
#    nothing left to wait for", status 11): XCU 2.15 return ends the trap action and the function; XCU 2.12: the action runs
#    after the foreground command.  Also: a trap set inside a loop lost its handler when the loop's context was freed.
SKIP: { skip 'no program kill to send a real signal', 4 unless $KILL;
  my $w = 'item 3, XCU 2.15 return in a trap action after a real signal (XCU 2.12)';
  check($w, qq{f(){ trap "echo T; return 4" USR1; $KILL -USR1 \$\$; echo no; }; f; echo f=\$?; echo end}, "T\nf=4\nend\n", 0);
  check($w, qq{f(){ for i in 1 2 3; do trap "echo T\\\$i; return 7" USR1; [ \$i = 2 ] && $KILL -USR1 \$\$; echo i=\$i; done; }; f; echo f=\$?},
        "i=1\nT2\nf=7\n", 0);
  check("$w, in a dot script", qq{f(){ . ./s3; echo f-on \$?; }; f; echo after \$?}, "T\nf-on 6\nafter 0\n", 0)
    if do { put_file('s3', qq{trap "echo T; return 6" USR1; $KILL -USR1 \$\$; echo no\n}); 1 };
  check('item 3: XCU 2.15 trap "Traps shall remain in place ... until explicitly changed" (one set in a loop)',
        qq{for i in 1; do trap "echo T" USR1; done; $KILL -USR1 \$\$; echo after}, "T\nafter\n", 0) }

# 4. XCU 2.15 set: the options of POSIX the subset does not have (-h -m -n -v -x; -o monitor, noexec, pipefail, verbose,
#    xtrace), from expansions: outside the subset (A4), as the parser has them in the text; before: "Illegal option", 2
{ my $w = 'item 4, XCU 2.15 set "Implementations shall support the options in the following list"';
  check($w, 'x=-x; set $x; echo no', "${A4}'set -x' is not supported\n", 248);
  check($w, 'x=+v; set $x; echo no', "${A4}'set +v' is not supported\n", 248);
  check($w, 'x="-o pipefail"; set $x; echo no', "${A4}'set -o pipefail' is not supported\n", 248);
  check($w, 'x="+o xtrace"; set $x; echo no', "${A4}'set +o xtrace' is not supported\n", 248);
  check($w, 'x=-ex; set $x; echo no', "${A4}'set -x' is not supported\n", 248);
  check("$w (not POSIX's: an error, XCU 2.8.1)", 'x=-q; set $x; echo no', "sh: set: Illegal option -q\n", 2);
  check("$w (supported ones still work)", 'x=-eu; set $x; echo "st=$?"; echo $u', "st=0\nsh: u: parameter not set\n", 2) }

# 5. XCU 2.15 set: "If no options or arguments are specified, set shall write the names and values of all shell variables":
#    a listing, outside the subset (A4), as the parser has 'set' alone; before: nothing
check('item 5, XCU 2.15 set: no arguments "shall write the names and values of all shell variables"',
      'x=; set $x; echo no', "${A4}'set' without arguments (it lists) is not supported\n", 248);

# 6. XCU 2.15 trap: "If the -p option is not specified and the first operand is an unsigned decimal integer, the shell shall
#    treat all operands as conditions, and shall reset each condition to the default value"; "If an invalid signal name or
#    number is specified, the trap utility shall write a warning message to standard error", with "a non-zero exit status";
#    "The trap special built-in shall conform to XBD 12.2" (Guideline 10: '--'); no operands: a listing (A4)
{ my $w = 'item 6, XCU 2.15 trap';
  check("$w: an unsigned decimal integer first: all operands are conditions, reset", 'trap "echo E" EXIT; x=0; trap $x $y; echo st=$?', "st=0\n", 0);
  check("$w: an unsigned decimal integer first: all operands are conditions, reset", 'trap "echo E" EXIT; x=1; trap $x EXIT; echo st=$?', "st=0\n", 0);
  check("$w: XBD 12.2 Guideline 10 '--'", 'trap "echo E" EXIT; x="-- -"; trap $x EXIT; echo st=$?', "st=0\n", 0);
  check("$w: XBD 12.2 Guideline 10 '--'", 'trap "echo E" EXIT; x=--; y="echo T"; trap $x "$y" USR1; kill -USR1 $$; echo after',
        "T\nafter\nE\n", 0);
  check("$w: an invalid name: a warning, non-zero status, no error", 'x=BOGUS; trap "echo t" USR1 $x; echo st=$?; kill -USR1 $$; echo after',
        "sh: trap: BOGUS: bad trap\nst=1\nt\nafter\n", 0);
  check("$w: an invalid number: a warning, non-zero status", 'x=999; trap "echo t" $x; echo st=$?', "sh: trap: 999: bad trap\nst=1\n", 0);
  check("$w: an invalid name (SIG prefix: as dash)", 'x=SIGUSR1; trap "echo t" $x; echo st=$?', "sh: trap: SIGUSR1: bad trap\nst=1\n", 0);
  check("$w: no operands: the list (A4)", 'x=; trap $x $x; echo no', "${A4}'trap' without operands (it lists) is not supported\n", 248);
  check("$w: -p (A4)", 'x=-p; trap $x $y; echo no', "${A4}'trap -p' is not supported\n", 248);
  check("$w: another option: an error (XCU 2.8.1)", 'x=-x; y=echo; trap $x $y INT; echo no', "sh: trap: Illegal option -x\n", 2) }

# 7. XCU wait: "If one or more pid operands are specified that represent known process IDs, the wait utility shall wait until
#    all of them have terminated"; "Once a process ID ... has been successfully waited for, it shall be removed from the list
#    of process IDs that are known" (then: "as if they were known process IDs that exited with exit status 127"); XCU 2.12:
#    "the reception of a signal for which a trap has been set shall cause the wait utility to return immediately with an exit
#    status >128, immediately after which the trap associated with that signal shall be taken"
SKIP: { skip 'background jobs with sleep and signals: not on Windows', 6 if $WIN;
  my $w = 'item 7, XCU wait';
  check("$w: all operands, the last one's status", '(sleep 0.3; exit 3) & a=$!; (sleep 0; exit 5) & b=$!; wait $a $b; echo st=$?; wait $a; echo st=$?',
        "st=5\nst=127\n", 0);
  check("$w: all operands, the last one's status", '(sleep 0.3; exit 3) & a=$!; (sleep 0; exit 5) & b=$!; wait $b $a; echo st=$?', "st=3\n", 0);
  check("$w: removed once waited for", '(sleep 0; exit 3) & a=$!; wait $a; echo st=$?; wait $a; echo st=$?', "st=3\nst=127\n", 0);
  check("$w: removed once waited for (no operands)", '(sleep 0; exit 3) & a=$!; wait; echo st=$?; wait $a; echo st=$?', "st=0\nst=127\n", 0);
  my $t0 = time;
  check("$w; XCU 2.12 a trapped signal: wait returns at once, >128, then the trap",
        'trap "echo T" USR1; sleep 3 & p=$!; (sleep 0.3; kill -USR1 $$) & wait $p; echo st=$?; kill $p', "T\nst=" . (128 + $SIGNUM{USR1}) . "\n", 0);
  ok time - $t0 < 2.5, "$w; XCU 2.12: wait returned before the job ended" }

# 8. XCU umask: "The string is treated in the same way as the mode operand described in the EXTENDED DESCRIPTION section for
#    chmod"; "If a mask operand is specified, there shall be no output written to standard output"; "The umask utility shall
#    conform to XBD 12.2"; ">0 An error occurred" (dash's messages and status 2; the mask unchanged)
{ my $w = 'item 8, XCU umask';
  check("$w: an invalid octal mask: >0, unchanged", 'umask 022; x=999; umask $x; echo st=$?; umask', "sh: umask: Illegal number: 999\nst=2\n0022\n", 0);
  check("$w: an invalid symbolic mode: >0, unchanged", 'umask 022; x=u+q; umask $x; echo st=$?; umask', "sh: umask: Illegal mode: u+q\nst=2\n0022\n", 0);
  check("$w: an invalid symbolic mode: >0, unchanged", 'umask 022; x=,u+w; umask $x; echo st=$?; umask', "sh: umask: Illegal mode: ,u+w\nst=2\n0022\n", 0);
  check("$w: chmod's permcopy", 'umask 022; x=g=u; umask $x; umask', "0002\n", 0);
  check("$w: chmod's permcopy", 'umask 027; x=go+u; umask $x; umask', "0000\n", 0);
  check("$w: chmod's actionlist", 'umask 022; x=u+r-w; umask $x; umask', "0222\n", 0);
  check("$w: EXAMPLES umask a=rx,ug+w; umask g-w", 'x=a=rx,ug+w; umask $x; umask; umask -S; x=g-w; umask $x; umask', "0002\nu=rwx,g=rwx,o=rx\n0022\n", 0);
  check("$w: EXAMPLES umask -- -w (XBD 12.2 Guideline 10)", 'umask 022; x="-- -w"; umask $x; umask', "0222\n", 0);
  check("$w: -S with a mask: no output", 'umask 022; x="-S 077"; umask $x; echo st=$?; umask', "st=0\n0077\n", 0);
  check("$w: another option: >0", 'umask 022; x=-x; umask $x; echo st=$?; umask', "sh: umask: Illegal option -x\nst=2\n0022\n", 0) }

# 9. XCU command -v: "Executable utilities, regular built-in utilities, command_names including a <slash> character, and any
#    implementation-provided functions that are found using the PATH variable ..., shall be written as absolute pathnames";
#    "shell reserved words shall be written as just their names"; "An alias shall be written as a command line that represents
#    its alias definition"; "Otherwise, no output shall be written and the exit status shall reflect that the name was not found"
{ put_file('prog', "#!/bin/sh\necho hi\n"); chmod 0755, 'prog'; mkdir 'bin'; put_file('bin/p2', "#!/bin/sh\n"); chmod 0755, 'bin/p2';
  my $w = 'item 9, XCU command -v';
  check("$w: reserved words: their names", 'x=if; command -v $x; command -v while', "if\nwhile\n", 0);
  check("$w: an alias: its definition", qq{alias ll="ls -l"\nalias q="echo 'a b'"\ncommand -v ll; command -v q},
        "alias ll='ls -l'\nalias q='echo '\"'\"'a b'\"'\"\n", 0);
  check("$w: intrinsic (XCU 1.7), special built-ins, functions: names", 'f(){ :; }; for n in f kill cd umask getopts shift; do command -v $n; done',
        "f\nkill\ncd\numask\ngetopts\nshift\n", 0);
  check("$w: a name with a slash not found: no output, >0", 'command -v ./nonexist; echo st=$?', "st=127\n", 0);
  SKIP: { skip 'no execute bit on Windows', 4 if $WIN;
    check("$w: a name with a slash: absolute", 'p=$(command -v ./prog); [ "$p" = "$PWD/prog" ] && echo abs', "abs\n", 0);
    check("$w: a name with a slash: absolute", 'p=$(command -v bin/p2); [ "$p" = "$PWD/bin/p2" ] && echo abs', "abs\n", 0);
    check("$w: found by a relative PATH entry: absolute", 'PATH=bin:$PATH; p=$(command -v p2); [ "$p" = "$PWD/bin/p2" ] && echo abs', "abs\n", 0);
    check("$w: found by an empty PATH entry (XBD 8.3: the current directory): absolute",
          'PATH=:$PATH; p=$(command -v prog); [ "$p" = "$PWD/prog" ] && echo abs', "abs\n", 0) }
  check("$w: a utility run here without a file on PATH (IP1): its name", 'PATH=/nonexistent; command -v echo', "echo\n", 0) }

# 10. XCU 2.8.1, note 1: "The shell shall exit only if the special built-in utility is executed directly. If it is executed
#     via the command utility, the shell shall not exit."
{ my $w = 'item 10, XCU 2.8.1 note 1 "If it is executed via the command utility, the shell shall not exit"';
  check($w, 'c=shift; command $c 5; echo after $?', "sh: shift: can't shift that many\nafter 2\n", 0);
  check($w, 'c=set; command $c -q; echo after $?', "sh: set: Illegal option -q\nafter 2\n", 0);
  check($w, 'readonly r=1; c=unset; command $c r; echo after $?', "sh: unset: r: is read only\nafter 2\n", 0);
  check($w, 'c=.; command $c ./nope; echo after $?', "sh: .: cannot open ./nope: No such file\nafter 2\n", 0);
  check($w, 'c=return; command $c x; echo after $?', "sh: return: Illegal number: x\nafter 2\n", 0);
  check("item 10, XCU 2.8.1: executed directly, the shell exits", 'shift 5; echo no', "sh: shift: can't shift that many\n", 2) }

# 11. XCU getopts: "An error in setting any of these variables (such as if name has previously been marked readonly) shall be
#     considered an error of getopts processing, and shall result in a return value greater than one."
{ my $w = 'item 11, XCU getopts "An error in setting any of these variables ... a return value greater than one"';
  check($w, 'readonly r; v=r; getopts ab $v -a; echo "st=$? r=$r"', "sh: getopts: r: is read only\nst=2 r=\n", 0);
  check($w, 'v=1x; getopts ab $v -a; echo "st=$?"', "sh: getopts: 1x: bad variable name\nst=2\n", 0);
  check($w, 'readonly OPTIND; getopts ab o -a; echo "st=$? o=$o"', "sh: getopts: OPTIND: is read only\nst=2 o=\n", 0);
  check($w, 'readonly OPTARG; getopts a: o -a x; echo "st=$? o=$o"', "sh: getopts: OPTARG: is read only\nst=2 o=\n", 0) }

# 12. XCU getopts, STDERR: "The invoking program name shall be the value of the shell special parameter 0"
{ my $w = 'item 12, XCU getopts STDERR "the value of the shell special parameter 0"';
  my $s = 'getopts ab o -x; echo "st=$? o=$o"; OPTIND=1; getopts a: o -a; echo "st=$? o=$o"';
  check($w, $s, "myname: Illegal option -x\nst=0 o=?\nmyname: No arg for -a option\nst=0 o=?\n", 0, 'myname');
  check("$w (none given: sh)", $s, "sh: Illegal option -x\nst=0 o=?\nsh: No arg for -a option\nst=0 o=?\n", 0) }

# 13. XCU 2.15 unset: "The unset special built-in shall support XBD 12.2 Utility Syntax Guidelines" (Guideline 10: '--';
#     Guideline 5: grouped options; -f with -v: the last counts, as dash)
{ my $w = 'item 13, XCU 2.15 unset (XBD 12.2)';
  check("$w: '--'", 'a=1; x="-- a"; unset $x; echo "st=$? a=${a-unset}"', "st=0 a=unset\n", 0);
  check("$w: '--'", 'v=1; x="-v -- v"; unset $x; echo "st=$? v=${v-unset}"', "st=0 v=unset\n", 0);
  check("$w: -fv", 'f(){ echo F; }; v=1; x=-fv; unset $x f v; echo "st=$? v=${v-unset}"; f', "st=0 v=unset\nF\n", 0);
  check("$w: -vf", 'f(){ echo F; }; x=-vf; unset $x f; echo "st=$?"; f; echo "f=$?"', "st=0\nsh: f: not found\nf=127\n", 0);
  check("$w: another option: an error (XCU 2.8.1)", 'x=-x; unset $x v; echo no', "sh: unset: Illegal option -x\n", 2) }

# 14. XCU 2.15 dot: "The dot special built-in shall support XBD 12.2 Utility Syntax Guidelines, except for Guidelines 1 and 2"
{ put_file('s14', "echo in-s\n"); my $w = 'item 14, XCU 2.15 dot (XBD 12.2)';
  check("$w: Guideline 10 '--'", 'x="-- ./s14"; . $x; echo after $?', "in-s\nafter 0\n", 0);
  check("$w: another option: an error (XCU 2.8.1)", 'x="-x ./s14"; . $x; echo no', "sh: .: Illegal option -x\n", 2) }

# 15. XCU 2.8.1, note 4: "An unrecoverable read error while reading from the file operand of the dot special built-in shall be
#     treated as a special built-in utility error" (a directory); the table: "Special built-in utility error: shall exit"
SKIP: { skip 'a directory cannot be opened as a file on Windows', 2 if $WIN; mkdir 'd15';
  my $w = 'item 15, XCU 2.8.1 note 4 "an unrecoverable read error ... of the dot special built-in"';
  check($w, '. ./d15; echo no', "sh: .: cannot read ./d15: Is a directory\n", 2);
  check("$w, via command (note 1)", 'c=.; command $c ./d15; echo after $?', "sh: .: cannot read ./d15: Is a directory\nafter 2\n", 0) }

# 16. XCU 1.7: "intrinsic utilities are not subject to a PATH search during command search and execution" (kill)
SKIP: { skip 'the program kill and sleep: not on Windows', 1 if $WIN;
  check('item 16, XCU 1.7 kill "not subject to a PATH search"', 'sleep 5 & p=$!; PATH=/nonexistent; kill $p; echo st=$?; wait $p; echo w=$?',
        "st=0\nw=" . (128 + $SIGNUM{TERM}) . "\n", 0) }

# 17. XCU test, OPERANDS: "s1 < s2 True if s1 collates before s2 in the current locale"; "s1 > s2 True if s1 collates after s2
#     in the current locale"; ENVIRONMENT VARIABLES: "LC_COLLATE Determine the locale for the behavior of the > and < string
#     comparison operators".  The shell's own [ and test (rule F: the 3-argument forms) compare as the in-process test of
#     Proc::ShellSpawn::Programs does (its 5-argument forms, here with -a), with the command's environment
{ my $w = 'item 17, XCU test "s1 collates before s2 in the current locale"';
  check("$w: the C locale, bytes", 'export LC_ALL=C; [ a "<" B ]; echo $?; [ B "<" a ]; echo $?; test a ">" B; echo $?; [ ! a "<" B ]; echo $?',
        "1\n0\n0\n0\n", 0);
  check("$w: the C locale, the same as the 5-argument forms", 'o="<"; export LC_ALL=C; [ a "$o" B -a x ]; echo $?; [ B "$o" a -a x ]; echo $?',
        "1\n0\n", 0);
  check("$w: C.UTF-8 (code points)", qq{LC_ALL=C.UTF-8 [ "\xc3\xa9" ">" z ]; echo \$?; LC_ALL=C.UTF-8 [ "\xc3\xa9" "<" "\xe2\x82\xac" ]; echo \$?},
        "0\n0\n", 0);
  SKIP: {   # a locale whose order is not the bytes' (a before B), as t/posix-programs.t finds one (LOCPATH is heeded)
    require POSIX; my $old = POSIX::setlocale(POSIX::LC_COLLATE());
    my ($loc) = grep { defined POSIX::setlocale(POSIX::LC_COLLATE(), $_) && POSIX::strcoll('a', 'B') < 0 }
      qw(en_US.UTF-8 en_US.utf8 de_DE.UTF-8 de_DE.utf8 fr_FR.UTF-8 en_GB.UTF-8);
    POSIX::setlocale(POSIX::LC_COLLATE(), $old) if defined $old;
    skip 'no locale here collates a before B', 4 unless $loc;
    check("$w: LC_ALL=$loc on the command", "LC_ALL=$loc [ a '<' B ]; echo \$?; LC_ALL=$loc test B '>' a; echo \$?", "0\n0\n", 0);
    check("$w: LC_COLLATE=$loc exported, the same as the 5-argument forms",
          "o='<'; unset LC_ALL; LC_COLLATE=$loc; export LC_COLLATE; [ a \"\$o\" B ]; echo \$?; [ a \"\$o\" B -a x ]; echo \$?", "0\n0\n", 0);
    check("$w: LC_ALL over LC_COLLATE", "export LC_COLLATE=$loc LC_ALL=C; [ a '<' B ]; echo \$?", "1\n", 0);
    check("$w: a variable not exported does not count (the command's environment, as Programs' test sees it)", "unset LC_ALL LC_COLLATE LANG; LC_ALL=$loc; [ a '<' B ]; echo \$?", "1\n", 0) } }

# 18. The parser's pass against POSIX.1-2024 (D7): forms it now accepts, run here.
{ my $w = 'item 18, XCU break, continue "If n is greater than the number of enclosing loops, the outermost enclosing loop shall be exited"';
  check($w, 'for i in 1 2; do for j in a b; do echo $i$j; break 5; done; done; echo st=$?', "1a\nst=0\n", 0);
  check($w, 'for i in 1 2; do echo $i; continue 7; echo no; done; echo end', "1\n2\nend\n", 0);
  check($w, 'b="break 9"; for i in 1 2; do $b; echo no; done; echo end', "end\n", 0);   # X99: it ended the shell
  check("$w (a subshell: its own loops; dash: the subshell ends)", 'for i in 1; do (for j in 2; do break 2; done; echo x); echo y; done', "x\ny\n", 0);
  $w = 'item 18, XCU 2.9.4.3 ";&": "the compound-list (if any) of each subsequent clause shall be executed"';
  check($w, 'case a in a) echo 1;& b) echo 2;; c) echo 3;; esac; echo st=$?', "1\n2\nst=0\n", 0);
  check($w, 'case a in a) echo 1;& b) echo 2;& c) echo 3; esac', "1\n2\n3\n", 0);
  check($w, 'case x in a) echo 1;& x) echo 2;& c) ;; d) echo 4;; esac; echo st=$?', "2\nst=0\n", 0);
  check("$w (the status: the last clause run)", 'case a in a) false;& esac; echo st=$?; case a in a) true;& b) false;; esac; echo st=$?', "st=1\nst=1\n", 0);
  $w = 'item 18, XCU 2.2.4 dollar-single-quotes';
  check($w, q{printf '%s|' $'a\tb' $'\x41\101' $'it\'s' "$'x'" x$'\\\\'y; echo},"a\tb|AA|it's|\$'x'|x\\y|\n", 0);
  check("$w, a setting, a case pattern, a redirection target", q{v=$'a\nb'; echo "$v"; case "$v" in $'a\nb') echo m;; esac; echo z >$'f\x31'; cat f1},
        "a\nb\nm\nz\n", 0);
  $w = 'item 18, XCU 2.5.2 @: "these null string(s) shall still produce an empty field"';
  check($w, q{set -- ''"$@"; echo $#; set --; set -- """$@"; echo $#; set --; set -- a; set -- ''"$@"; echo $# "[$1]"}, "1\n1\n1 [a]\n", 0);
  $w = 'item 18, the literal forms (before: from expansions only)';
  check("$w: XCU read -d", q{printf 'a:b' | { read -d : v; echo "[$v] $?"; read -r -d '' w; echo "[$w] $?"; }}, "[a] 0\n[b] 1\n", 0);
  check("$w: read -rpX, -p's argument in the same word as -r (XBD 12.1 2.a, 12.2 G5; -p: not POSIX, as both); no prompt, as stdin is no terminal",
        q{printf 'a\\\\b\n' | { read -rpX v; printf '[%s] %s\n' "$v" "$?"; }}, "[a\\b] 0\n", 0);
  check("$w: XCU cd -P -e; XBD 12.2 G10", 'mkdir -p d; cd -P -e d && cd -L -e -- .. && echo ok', "ok\n", 0);
  put_file('f18', "echo dot \$#\n");
  check("$w: XCU 2.15 dot, umask, unalias, hash, type, jobs, ulimit with '--'",
        q{. -- ./f18; umask -- 022; umask; umask -S --; alias a=b; unalias -- a; alias a; hash -- ; type -- true; jobs --; ulimit -- >/dev/null; echo st=$?},
        "dot 0\n0022\nu=rwx,g=rx,o=rx\nalias: a not found\ntrue is a shell builtin\nst=0\n", 0);
  check("$w: XCU umask -S MASK, chmod's symbolic mode", 'umask -S 077; umask; umask g=u,o-x; umask', "0077\n0007\n", 0);
  check("$w: XCU 2.15 trap: a number first, one operand", q{trap 'echo t' EXIT; trap 0; trap INT; trap -- '' INT; echo end}, "end\n", 0);
  check("$w: XCU command with a special builtin", q{set a b; command shift; echo $#; command . ./f18; command eval 'echo ev'; command exit 4}, "1\ndot 1\nev\n", 4) }

done_testing;
