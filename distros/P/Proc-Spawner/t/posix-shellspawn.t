# Proc::ShellSpawn where POSIX.1-2024 specifies what dash, bash --posix or an older ruling did otherwise (D7: POSIX first).
# Each string goes to t/try.pl in a file (TRY_FILE), as in t/programs.t, and runs in a fresh directory of its own; its
# output (stdout and stderr) and status are compared.  Each test names its item and the POSIX section.
use strict; use warnings;
use Test::More; use File::Temp 'tempdir'; use Cwd qw(abs_path getcwd);
my $try = abs_path('t/try.pl'); my $top = getcwd(); my $WIN = $^O eq 'MSWin32';
my $dir = tempdir(CLEANUP => 1); my $n = 0;
sub fresh { my $d = "$dir/" . ++$n; mkdir $d or die "$d: $!"; $d }
sub run_sh {   # TEXT in the directory D (a fresh one if not given), %ENV with ENV's changes: "OUTPUT|STATUS"
  my ($s, %o) = @_; my $d = $o{dir} // fresh(); my $f = "$dir/cmd$n"; open my $h, '>:raw', $f or die "$f: $!"; print $h $s; close $h;
  local %ENV = %ENV; $ENV{$_} = $o{env}{$_} for keys %{$o{env} // {}};
  local $ENV{TRY_FILE} = $f; chdir $d or die "$d: $!";
  my $got = `"$^X" "$try" 2>&1`; my $st = $? >> 8; chdir $top or die; "$got|$st" }
sub is_sh { my ($s, $want, $name, %o) = @_; is run_sh($s, %o), $want, "$name: " . ($s =~ s/\n/|/gr) }
sub touch { my $f = shift; open my $h, '>', $f or die "$f: $!"; print $h @_; close $h }

# K1: cd (logically) through dot-dot: the component before it must be a directory
{ my $d = fresh(); mkdir "$d/d"; touch("$d/f");
  is_sh('cd nosuch/..; echo "st=$?"', "sh: cd: can't cd to nosuch/..\nst=2\n|0", 'K1 (XCU cd 8.b.i)', dir => $d);
  is_sh('cd f/..; echo "st=$?"', "sh: cd: can't cd to f/..\nst=2\n|0", 'K1 (XCU cd 8.b.i)', dir => $d);
  is_sh('cd d/../d/./ && echo "${PWD##*/}"', "d\n|0", 'K1 (XCU cd 8.b.i, 8.a)', dir => $d) }

# K2, item 9: a file on PATH that is not executable, or a directory, is not found (127), also by exec
SKIP: { skip 'no execute bit on Windows', 2 if $WIN;
  my $d = fresh(); mkdir "$d/d"; touch("$d/d/prog", "echo hi\n"); chmod 0644, "$d/d/prog";
  is_sh('PATH=$PWD/d:$PATH; prog; echo "st=$?"; (exec prog); echo "st=$?"',
        "sh: prog: Permission denied\nst=127\nsh: exec: prog: Permission denied\nst=127\n|0", 'K2 (XCU 2.9.1.4 1.e.ii; 2.9.1.6 1.b; XBD 8.3 PATH)', dir => $d);
  $d = fresh(); mkdir "$d/d"; mkdir "$d/d/prog";
  is_sh('PATH=$PWD/d:$PATH; prog; echo "st=$?"; (exec prog); echo "st=$?"',
        "sh: prog: Permission denied\nst=127\nsh: exec: prog: Permission denied\nst=127\n|0", 'item 9 (XCU 2.9.1.6 1.b; XBD 8.3 PATH)', dir => $d) }

# item 1: the words first, then the redirections, then the settings; with a special builtin or no command name the
# settings may come before the redirections (kept so); with no command name the settings are made in the shell
is_sh('x=$(echo a >&2) true $(echo b >&2) >$(echo c >&2)/dev/null', "b\nc\na\n|0", 'item 1 (XCU 2.9.1.1 steps 2, 3, 4)');
is_sh('f() { :; }; x=$(echo a >&2) f $(echo b >&2) >$(echo c >&2)/dev/null', "b\nc\na\n|0", 'item 1 (XCU 2.9.1.1), a function');
is_sh('x=$(echo a >&2) : $(echo b >&2) >$(echo c >&2)/dev/null', "b\na\nc\n|0", 'item 1 (XCU 2.9.1.1: 3 and 4 may be reversed), a special builtin');
is_sh('x=$(echo a >&2)$(echo A) $(echo b >&2) >$(echo c >&2)/dev/null; echo "x=$x"', "b\na\nc\nx=A\n|0", 'item 1 (XCU 2.9.1.1, 2.9.1.2), no command name');
is_sh('e=; x=1 $e; echo "x=$x $?"; y=1 $(exit 3); echo "y=$y $?"', "x=1 0\ny=1 3\n|0", 'item 1 (XCU 2.9.1.2, 2.9.1.3), no command name');

# item 2: a setting of a readonly variable before any command is a variable assignment error: the shell exits
is_sh('readonly r=1; r=2 true; echo no', "sh: r: is read only\n|2", 'item 2 (XCU 2.9.1.2; 2.8.1)');
is_sh('readonly r=1; (r=2 true; echo no); echo "st=$?"', "sh: r: is read only\nst=2\n|0", 'item 2 (XCU 2.9.1.2; 2.8.1), in a subshell');
is_sh('readonly r=1; r=2 true 2>/dev/null; echo no', "|2", 'item 2 (XCU 2.9.1.2; 2.8.1), the message through the redirections');
is_sh('readonly r=1; e=; r=2 $e; echo no', "sh: r: is read only\n|2", 'item 2 (XCU 2.9.1.2; 2.8.1), no command name');

# item 3: set -e does not apply to a compound command (not a subshell) whose status came from a failure while -e was ignored
for (['{ false && true; }; echo x1', "x1\n|0"], ['if true; then false && true; fi; echo x2', "x2\n|0"],
     ['for i in 1; do false && true; done; echo x3', "x3\n|0"], ['case a in a) false && true;; esac; echo x4', "x4\n|0"],
     ['i=0; while [ $i -lt 1 ]; do i=1; false && true; done; echo x5', "x5\n|0"], ['{ ! true; }; echo x6', "x6\n|0"],
     ['{ { false || ! true; }; }; echo x7', "x7\n|0"], ['(false && true); echo no', "|1"], ['f() { false && true; }; f; echo no', "|1"],
     ['{ false && true; false; }; echo no', "|1"], ['true | { false && true; }; echo no', "|1"],
     ['false && true; { :; } >nosuchdir/x; echo no', "sh: cannot create nosuchdir/x: Directory nonexistent\n|2"]) {
  is_sh("set -e; $_->[0]", $_->[1], 'item 3 (XCU set -e)') }

# item 4: set -u: $! with no background job, a name in $(( )) (not one only assigned, nor one in a side not taken)
is_sh('set -u; echo "[$!]"; echo no', "sh: !: parameter not set\n|2", 'item 4 (XCU set -u; 2.5.2 !)');
is_sh('set -u; echo $((x + 1)); echo no', "sh: x: parameter not set\n|2", 'item 4 (XCU set -u; 2.6.4)');
is_sh('set -u; echo $(($x + 1)); echo no', "sh: x: parameter not set\n|2", 'item 4 (XCU set -u; 2.6.4), $x (the command no longer runs)');
is_sh('set -u; echo $((x += 1)); echo no', "sh: x: parameter not set\n|2", 'item 4 (XCU set -u; 2.6.4), x op=');
is_sh('set -u; echo $((1 || x)) $((0 ? x : 2)) $((x = 3)) $x', "1 2 3 3\n|0", 'item 4 (XCU set -u; 2.6.4), not read');

# item 5: a variable whose value is a constant (hexadecimal, octal) has that value in $(( )), as $(($x))
is_sh('x=0x10; y=010; z=-0x1f; w=" +011 "; echo $((x)) $(($x)) $((y)) $(($y)) $((z)) $(($z)) $((w)) $((x *= 2)) $x',
      "16 16 8 8 -31 -31 9 32 32\n|0", 'item 5 (XCU 2.6.4)');
is_sh('x=09; echo $((x)); echo no', qq{sh: arithmetic expression: x: not a number: "x"\n|2}, 'item 5 (XCU 2.6.4: not recognized)');
is_sh('x=08; echo $(($x + 1)); echo no', qq{sh: arithmetic expression: syntax error: "\$x + 1"\n|2}, 'item 5 (XCU 2.6.4: 08 is no constant)');

# X101: $(( ))'s bitwise operators ~ & | ^ act on the integers, also those of decimal constants and of variables (they took
# their text as strings: $((12 & 10)) gave 10, $((~5)) a byte) [XCU 2.6.4: C's operators on signed long]
is_sh('x=12; echo $((12 & 10)) $((12 | 3)) $((12 ^ 10)) $((~5)) $((x & 10)) $((-(~5))) $((x ^= 5)) $x $((x |= 0x10)) $((~0))',
      "8 15 6 -6 8 6 9 9 25 -1\n|0", 'X101 (XCU 2.6.4), as dash and bash');

# item 6: an expansion error in a here-document ends the shell, as any expansion error (X50 before: the redirection failed)
is_sh("set -u; read v <<E\n\$x\nE\necho no", "sh: x: parameter not set\n|2", 'item 6 (XCU 2.8.1; set -u)');
is_sh("(read v <<E\n\${x:?boom}\nE\necho no); echo \"st=\$?\"", "sh: x: boom\nst=2\n|0", 'item 6 (XCU 2.8.1; 2.6.2 ?), in a subshell');
is_sh("read v 2>/dev/null <<E\n\$((1/0))\nE\necho no", "|2", 'item 6 (XCU 2.8.1; 2.6.4), the message through the redirections before');

# item 7: "$@" with no parameters gives one empty field when a part of the word outside its double-quotes is a quoted null
is_sh(q{set -- "$@"''; echo $#; set --; set -- "$@"""; echo $#; set --; set -- "$x""$@"; echo $#; set --; set -- "$@"; echo $#; set -- "$@""$@"; echo $#},
      "1\n1\n1\n0\n0\n|0", 'item 7 (XCU 2.5.2 @)');
is_sh(q{for i in "$@"''; do echo "[$i]"; done; set -- $x"$@"; echo $#}, "[]\n0\n|0", 'item 7 (XCU 2.5.2 @: an unquoted empty part is no quoted null)');
is_sh(q{set -- ''"$@"; echo $#}, "1\n|0", 'item 7 (XCU 2.5.2 @), a quoted null before (the parser keeps it apart since D7)');

# item 10, item 11: cd with an empty operand fails; cd -e (from an expansion: the literal form is outside the subset)
is_sh('cd ""; echo "st=$?"; x=; cd "$x"; echo "st=$?"', "sh: cd: null directory\nst=1\nsh: cd: null directory\nst=1\n|0", 'item 10 (XCU cd OPERANDS)');
{ my $d = fresh(); mkdir "$d/d";
  is_sh('x="-P -e"; cd $x d; echo "st=$? ${PWD##*/}"; x=-eL; cd $x ..; x=-Le; cd $x d; echo "st=$? ${PWD##*/}"', "st=0 d\nst=0 d\n|0", 'item 11 (XCU cd OPTIONS; XBD 12.2)', dir => $d);
  is_sh('x=-ex; cd $x d; echo "st=$?"', "sh: cd: Illegal option -x\nst=2\n|0", 'item 11 (XCU cd OPTIONS)', dir => $d) }

# item 12: cd with OLDPWD or PWD readonly fails as a regular builtin: a message, status 2 (as dash), the shell goes on
{ my $d = fresh(); mkdir "$d/d"; touch("$d/d/inside");
  is_sh('readonly OLDPWD; cd d; echo "st=$?"; test -f inside || echo stayed', "sh: cd: OLDPWD: is read only\nst=2\nstayed\n|0", 'item 12 (XBD 8.1; XCU 2.15)', dir => $d);
  is_sh('readonly PWD; cd d; echo "st=$?"; test -f inside && echo moved; case $PWD in */d) echo changed;; *) echo kept;; esac',
        "sh: cd: PWD: is read only\nst=2\nmoved\nkept\n|0", 'item 12 (XBD 8.1; XCU 2.15)', dir => $d);
  is_sh('readonly PWD; (cd d; echo "in=$?"); echo "st=$?"', "sh: cd: PWD: is read only\nin=2\nst=0\n|0", 'item 12 (XBD 8.1; XCU 2.15), in a subshell', dir => $d) }

# item 13: read's -- and -d DELIM (from expansions: the parser takes -r and -p only); a readonly name: the ones before it set
is_sh('x=--; echo "a b" | { read $x v w; echo "st=$? [$v] [$w]"; }', "st=0 [a] [b]\n|0", 'item 13 (XCU read OPTIONS; XBD 12.2 G10)');
is_sh('x="-d :"; printf "a b:c" | { read $x v w; echo "st=$? [$v] [$w]"; }', "st=0 [a] [b]\n|0", 'item 13 (XCU read -d)');
is_sh(q{x=-rd:; printf 'a\\\\b:c' | { read $x v; echo "st=$? [$v]"; }}, "st=0 [a\\b]\n|0", 'item 13 (XCU read -d; XBD 12.2 G5)');
is_sh(q{x="-d :"; printf 'a\\\\:b\\\\\nc:d' | { read $x v; echo "st=$? [$v]"; }}, "st=0 [a:bc]\n|0", 'item 13 (XCU read -d: a backslash before DELIM, newline)');
is_sh(q{x="-d :"; printf 'a b\nc:d' | { read $x v w; echo "st=$? [$v] [$w]"; }}, "st=0 [a] [b\nc]\n|0", 'item 13 (XCU read -d: a newline is an IFS blank)');
is_sh(q{x=-d; y=; printf 'a b\0c' | { read $x "$y" v; echo "st=$? [$v]"; }}, "st=0 [a b]\n|0", 'item 13 (XCU read -d: the null string is NUL)');
is_sh(q{x="-d ab"; read $x v </dev/null; echo no}, "Proc::ShellSubset::Large: 'read -d' with a delimiter of more than one byte is not supported\n|248",
      'item 13 (XCU read -d: unspecified: A4)');
is_sh('readonly w; echo "a b c" | { read u w v; echo "st=$? [$u] [$v]"; }', "sh: read: w: is read only\nst=2 [a] []\n|0", 'item 13 (XCU read: names before the error set)');

# item 14: exit with no operand ending a trap action: $? from before the action (not in a subshell of it)
is_sh('trap "false; exit" EXIT; true', "|0", 'item 14 (XCU exit)');
is_sh(q{trap 'false; (exit); echo "sub=$?"; exit' EXIT; (exit 5)}, "sub=1\n|5", 'item 14 (XCU exit: a subshell ends no trap action)');
is_sh(q{f() { false; exit; }; trap f EXIT; (exit 4)}, "|4", 'item 14 (XCU exit: in a function the action calls)');

# item 15: PWD from the environment only if absolute, the current directory, and without . or .. components
{ my $d = fresh(); my $phys = do { chdir $d or die; my $p = getcwd(); chdir $top or die; $p };
  is run_sh('echo "$PWD"', dir => $d, env => { PWD => "$d/." }), "$phys\n|0", 'item 15 (XCU 2.5.3 PWD): a . component';
  is run_sh('echo "$PWD"', dir => $d, env => { PWD => "$d/../$n" }), "$phys\n|0", 'item 15 (XCU 2.5.3 PWD): a .. component';
  is run_sh('echo "$PWD"', dir => $d, env => { PWD => $d }), "$d\n|0", 'item 15 (XCU 2.5.3 PWD): taken' }

# item 17: set -C: the existence check and the creation are one step (O_EXCL): a dangling symbolic link is not followed
{ my $d = fresh();
  is_sh('set -C; echo a > f; echo b > f; echo "st=$?"; echo c >| f; read v < f; echo "$v"; echo d > /dev/null; echo "st=$?"',
        "sh: cannot create f: File exists\nst=2\nc\nst=0\n|0", 'item 17 (XCU 2.7.2; set -C)', dir => $d);
  SKIP: { skip 'no symbolic links here', 1 unless eval { symlink 'target', "$d/l" };
    is_sh('set -C; echo a > l; echo "st=$?"; test -e target || echo no-target', "sh: cannot create l: File exists\nst=2\nno-target\n|0",
          'item 17 (XCU 2.7.2: atomic, as O_CREAT|O_EXCL)', dir => $d) } }

# item 18: sh as Perl (SH1): a command_file not found is 127; the options of set, also with +, and -o, +o
{ my %e = (env => { PROC_SHELLSPAWN_SH => 'perl' });
  like run_sh('sh nosuch; echo "st=$?"', %e), qr/\Ash: 0: cannot open nosuch: [^\n]*\nst=127\n\|0\z/, 'item 18 (XCU sh EXIT STATUS 127)';
  is_sh(q{sh +e -c 'echo "hi $#"' n a b; sh -o errexit -c 'false; echo no'; echo "st=$?"; sh -e +o errexit -c 'false; echo yes'},
        "hi 2\nst=1\nyes\n|0", 'item 18 (XCU sh OPTIONS; set)', %e);
  is_sh(q{sh -o nounset -c 'echo $u'; echo "st=$?"; sh -C +C -c 'echo a > f; echo b > f; read v < f; echo "$v"'}, "sh: u: parameter not set\nst=2\nb\n|0",
        'item 18 (XCU sh OPTIONS; set -u, -C)', %e);
  is_sh(q{sh -x -c 'echo hi'; echo "st=$?"; sh +o xtrace -c 'echo hi'; echo "st=$?"},
        "Proc::ShellSubset::Large: 'sh -x' is not supported\nst=248\nProc::ShellSubset::Large: 'sh +o xtrace' is not supported\nst=248\n|0",
        'item 18 (XCU sh OPTIONS: what the subset lacks: A4)', %e);
  is_sh(q{sh -o bogus -c 'echo hi'; echo "st=$?"}, "sh: Illegal option -o bogus\nst=2\n|0", 'item 18 (XCU sh OPTIONS: an unknown name)', %e) }

# H: the remembered paths of commands (hash) are cleared when PATH changes: assigned (even to its value), unset
SKIP: { skip 'no ls on PATH', 4 unless grep -x "$_/ls", split /:/, $ENV{PATH} // '';
  is_sh('hash ls; PATH=/nonexistent; hash; echo "[end]"', "[end]\n|0", 'H (XCU hash; 2.9.1.4 1.e.i)');
  is_sh('hash ls; PATH=$PATH; hash; echo "[end]"', "[end]\n|0", 'H (XCU hash; 2.9.1.4 1.e.i: an assignment)');
  is_sh('hash ls; unset PATH; hash; echo "[end]"', "[end]\n|0", 'H (XCU hash: unset)');
  is_sh('hash ls; p=$(hash); (unset PATH; hash; echo "[in]"); [ "$(hash)" = "$p" ] && echo kept', "[in]\nkept\n|0", 'H (XCU hash: a subshell its own)') }

# item 19: exit, break and continue run by command: their errors do not end the shell (XCU 2.8.1, note 1: "If it is executed via
# the command utility, the shell shall not exit"); run directly, they still do (the table: "Special built-in utility error")
is_sh('c=exit; command $c x; echo "after $?"', "sh: exit: Illegal number: x\nafter 2\n|0", 'item 19 (XCU 2.8.1 note 1), exit');
is_sh('c=break; for i in 1 2; do command $c 0; echo "in $i $?"; done; echo after', "sh: break: Illegal number: 0\nin 1 2\nsh: break: Illegal number: 0\nin 2 2\nafter\n|0",
      'item 19 (XCU 2.8.1 note 1), break');
is_sh('c=continue; for i in 1; do command $c x; echo "in $?"; done; echo after', "sh: continue: Illegal number: x\nin 2\nafter\n|0",
      'item 19 (XCU 2.8.1 note 1), continue');
is_sh('c=exit; command $c 3; echo no', "|3", 'item 19 (XCU 2.8.1 note 1: no error, exit runs)');
is_sh('c=break; for i in 1 2; do echo "i$i"; command $c; done; echo "after $?"', "i1\nafter 0\n|0", 'item 19 (XCU 2.8.1 note 1: no error, break runs)');
is_sh('c=exit; $c x; echo no', "sh: exit: Illegal number: x\n|2", 'item 19 (XCU 2.8.1: run directly, the shell exits), exit');
is_sh('c=break; for i in 1; do $c 0; echo no; done; echo no', "sh: break: Illegal number: 0\n|2", 'item 19 (XCU 2.8.1: run directly, the shell exits), break');

# item 20: characters, not bytes, where the shell's LC_CTYPE (LC_ALL, else LC_CTYPE, else LANG, as its variables have them
# now) names UTF-8: ${#x} (XCU 2.6.2 "the length in characters"), the patterns of case and of ${x#p} and its like (XCU 2.14.1
# "?: A <question-mark> is a pattern that shall match any character"; a bracket expression: one character) and pathname
# expansion (XCU 2.14.3); a byte outside any UTF-8 sequence is a character of its own.  The matches come in the order of
# LC_COLLATE (XCU 2.14.3 "sorted according to the collating sequence in effect in the current locale").  What bash --posix
# 5.2 did in C.utf8 and en_US.UTF-8 on 2026-12-04 (dash 0.5.12 counts bytes in every locale; dash 0.5.13.6 counts characters).  The locale is known by its name,
# so C.UTF-8 need not be installed for these; the order needs a locale that is.
{ my %u = (env => { LC_ALL => 'C.UTF-8' }); my $w = 'item 20 (XCU 2.6.2; 2.14.1; 2.14.3)';
  my ($e, $ya, $ni, $hon, $go) = ("\xc3\xa9", "\xd1\x8f", "\xe6\x97\xa5", "\xe6\x9c\xac", "\xe8\xaa\x9e");   # é я 日 本 語
  is_sh("x=h${e}llo; echo \${#x}", "5\n|0", "$w, the length", %u);
  is_sh("x=$ni$hon$go; echo \${#x} \${x#?} \${x%?} \${x##*$hon} \${x%%$hon*}", "3 $hon$go $ni$hon $go $ni\n|0", "$w, the length and the trimming", %u);
  is_sh("x=a${e}b; echo \${x#a?} \${x%?b} \${x#*$e} \${x%$e*}; y=$e$e; echo \${y#[$e]} \${y%%[$e]*}X", "b a b a\n$e X\n|0", "$w, the trimming", %u);
  is_sh(q{x=$(printf 'a\377b'); echo ${#x}; y=$(printf '\303'); echo ${#y}; case $y in ?) echo one;; *) echo other;; esac}, "3\n1\none\n|0",
        "$w, a byte of no character is one character", %u);
  is_sh("case $e in ?) echo one;; ??) echo two;; esac; case $e in [[:alpha:]]) echo alpha;; *) echo not;; esac", "one\nalpha\n|0", "$w, case: ? and a class", %u);
  is_sh("case $e in [\xc3\xa0-\xc3\xbc]) echo range;; *) echo no;; esac; case $e in [!a]) echo neg;; *) echo no;; esac; case $e$e in [$e]?) echo set;; *) echo no;; esac",
        "range\nneg\nset\n|0", "$w, case: bracket expressions", %u);
  is_sh("x=h${e}llo; echo \${#x}; LC_ALL=C; echo \${#x}; case $e in ?) echo one;; ??) echo two;; esac", "5\n6\ntwo\n|0", "$w, LC_ALL=C in the script: bytes again", %u);
  is_sh("x=h${e}llo; echo \${#x}; LC_CTYPE=C.UTF-8; echo \${#x}; LC_ALL=C; echo \${#x}; LC_ALL=; LANG=xx_XX.utf8 LC_CTYPE=; echo \${#x}", "6\n5\n6\n5\n|0",
        "$w, LC_ALL, then LC_CTYPE, then LANG (an empty value: not set)", env => { LC_ALL => '', LC_CTYPE => '', LANG => 'C' });
  # IFS: each of its characters is a delimiter (XCU 2.6.5 "each character in the IFS"), "$*" joins with the first one (XCU
  # 2.5.2 "the first character of the IFS variable"), read splits as field splitting does (XCU read).  As bash, but for a
  # blank next to such a delimiter and a backslash before it in read's input, where bash 5.2.21 takes the character apart
  # (X111); there the same as with a delimiter of one byte
  is_sh("IFS=$e; x=a${e}b$e${e}c; set -- \$x; echo \"\$#|\$1|\$2|\$3|\$4\"; IFS=:$e; y=a:b${e}c\xc3\xa8d; echo \$y", "4|a|b||c\na b c\xc3\xa8d\n|0", "$w, field splitting at an IFS character of two bytes", %u);
  is_sh("IFS='$e '; x='a $e b  c $e'; set -- \$x; echo \"\$#|\$1|\$2|\$3\"", "3|a|b|c\n|0", "$w, field splitting: IFS blanks around such a character belong to the delimiter", %u);
  is_sh("set -- a b c; IFS=$e:; echo \"\$*\"; x=\"\$*\"; echo \${#x}", "a${e}b${e}c\n5\n|0", "$w, \"\$*\" joined by the first character of IFS", %u);
  is_sh("x=a${e}b${e}c; IFS=$e; set -- \$x; echo \$#; LC_ALL=C; set -- \$x; echo \$#", "3\n5\n|0", "$w, field splitting in the C locale: each byte of IFS", %u);
  is_sh("printf 'x${e}y${e}z\\n' | { IFS=$e read a b; echo \"\$a|\$b\"; }; printf 'x${e}y$e\\n' | { IFS=$e read a b; echo \"\$a|\$b\"; }; printf 'x $e y\\n' | { IFS='$e ' read -r a b c; echo \"\$a|\$b|\$c\"; }",
        "x|y${e}z\nx|y\nx|y|\n|0", "$w, read: IFS", %u);
  is_sh("printf 'x\\\\${e}y${e}z\\n' | { IFS=$e read a b; echo \"\$a|\$b\"; }", "x${e}y|z\n|0", "$w, read: a backslash protects the whole character", %u);
  SKIP: { skip 'file names of other bytes: not on Windows', 6 if $WIN;
    my $d = fresh(); touch("$d/$_") for 'a', 'ab', 'zz', $ya, "${ya}a", $ni; mkdir "$d/d1"; touch("$d/d1/$ya"); touch("$d/d1/yy");
    is_sh('echo ?; echo ??; echo ?a', "a $ya $ni\nab d1 zz ${ya}a\n${ya}a\n|0", "$w, pathname expansion: ?", %u, dir => $d);
    is_sh("echo [$ya]*; echo [!a-z]*; echo [[:alpha:]]a", "$ya ${ya}a\n$ya ${ya}a $ni\n${ya}a\n|0", "$w, pathname expansion: bracket expressions", %u, dir => $d);
    is_sh('echo d?/?; echo ./?; echo */[!y]*', "d1/$ya\n./a ./$ya ./$ni\nd1/$ya\n|0", "$w, pathname expansion: in a directory", %u, dir => $d);
    is_sh("echo \\$ya?; echo '?'; echo no?${ya}[a]; set -f; echo ?", "${ya}a\n?\nno?${ya}[a]\n?\n|0", "$w, pathname expansion: quoted, no match, set -f", %u, dir => $d);
    is_sh('echo ?; echo ??', "a\nab d1 zz $ya\n|0", "$w, pathname expansion in the C locale: bytes", env => { LC_ALL => 'C' }, dir => $d);
    SKIP: {   # a locale whose order is not the bytes' (a before B), as t/posix-large.t finds one (LOCPATH is heeded)
      require POSIX; my $old = POSIX::setlocale(POSIX::LC_COLLATE());
      my ($loc) = grep { defined POSIX::setlocale(POSIX::LC_COLLATE(), $_) && POSIX::strcoll('a', 'B') < 0 }
        qw(en_US.UTF-8 en_US.utf8 de_DE.UTF-8 de_DE.utf8 fr_FR.UTF-8 en_GB.UTF-8);
      POSIX::setlocale(POSIX::LC_COLLATE(), $old) if defined $old;
      skip 'no locale here collates a before B', 1 unless $loc;
      my $c = fresh(); touch("$c/$_") for qw(a B c Z);
      is_sh("echo *; LC_COLLATE=C; echo *; LC_COLLATE=$loc; echo *; LC_ALL=C; echo *; LC_ALL=nosuch_locale; echo *", "a B c Z\nB Z a c\na B c Z\nB Z a c\nB Z a c\n|0",
            "$w, the order of the matches: LC_COLLATE's (a locale not installed: bytes)", env => { LC_ALL => '', LC_COLLATE => $loc, LANG => 'C' }, dir => $c) } } }

done_testing;
