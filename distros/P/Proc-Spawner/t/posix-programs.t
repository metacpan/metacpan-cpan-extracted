# Proc::ShellSpawn::Programs where POSIX.1-2024 specifies what coreutils 9.4 (whose programs these follow, ruling
# R-program) does otherwise: decision D7, POSIX first.  Each test names its item (1 to 10, as found on 2026-12-01) and
# quotes the XCU page it follows.  Direct calls of the functions, and strings run by t/try.pl from a file (TRY_FILE, as
# t/programs.t), so that it runs on Windows too.  t/programs.t keeps the coreutils comparison (its %D7 lists the runs
# that now expect POSIX's result).
use strict; use warnings;
use Test::More; use File::Temp 'tempdir'; use Cwd 'abs_path'; use POSIX ();
use lib 'lib'; use Proc::ShellSpawn::Programs;
my $try = abs_path('t/try.pl'); my $WIN = $^O eq 'MSWin32';
my $top = tempdir(CLEANUP => 1); my $n = 0;
sub P { my $f = Proc::ShellSpawn::Programs->can(shift); my @r = $f->(@_); [@r[0 .. 2]] }   # (STDOUT, STDERR, STATUS)
sub sh {   # a string run by the shell layer in a fresh directory: (its stdout and stderr together, the exit status)
  my ($s, $setup) = @_; my $d = "$top/d" . ++$n; mkdir $d or die "$d: $!"; $setup->($d) if $setup;
  my $f = "$top/cmd$n"; open my $h, '>:raw', $f or die "$f: $!"; print $h $s; close $h;
  require Cwd; my $here = Cwd::getcwd(); chdir $d or die "$d: $!";
  local $ENV{TRY_FILE} = $f; my $out = `"$^X" "$try" 2>&1`; my $st = $? >> 8; chdir $here or die "$here: $!"; ($out, $st) }
my %C = (LC_ALL => 'C'); my %U = (LC_ALL => 'C.UTF-8');

# 1. XCU echo, OPTIONS: "Implementations shall not support any options." (coreutils: --help, --version print a text)
is_deeply P('echo', ['echo', '--help'], {}), ["--help\n", '', 0], 'item 1: echo --help is an operand (XCU echo: "shall not support any options")';
is_deeply P('echo', ['echo', '--version'], {}), ["--version\n", '', 0], 'item 1: echo --version is an operand (XCU echo)';
is_deeply P('echo', ['echo', '--help'], { POSIXLY_CORRECT => 1 }), ["--help\n", '', 0], 'item 1: echo --help with POSIXLY_CORRECT (XCU echo)';
is_deeply [sh('echo --help; echo --version x; (exec echo --version)')], ["--help\n--version x\n--version\n", 0],
  'item 1: the shell layer: echo --help, --version, also by exec, are operands (XCU echo)';

# 2. XCU printf, EXTENDED DESCRIPTION: "If the leading character is a single-quote or double-quote, the value shall be the
# numeric value in the underlying codeset of the character following the single-quote or double-quote"; EXAMPLES: "in a
# locale with multi-byte characters, the value of a character is intended to be the value of the equivalent of the wchar_t
# representation of the character" (coreutils 9.4 and dash: the first byte)
is_deeply P('printf', ['printf', '%d %d %x %d\n', "'\xc3\xa9", "'\xe2\x82\xac", "'\xf0\x9f\x98\x80", qq{"\xc3\xa9}], {%U}),
  ["233 8364 1f600 233\n", '', 0], 'item 2: printf \'c in a UTF-8 locale: the code point (XCU printf: "the numeric value ... of the character")';
is_deeply P('printf', ['printf', '%d\n', "'\xc3\xa9"], { LC_CTYPE => 'C.UTF-8' }), ["233\n", '', 0], 'item 2: printf \'c: LC_CTYPE decides (XCU printf, ENVIRONMENT VARIABLES)';
is_deeply P('printf', ['printf', '%d\n', "'\xc3\xa9"], { LANG => 'C.UTF-8', LC_ALL => 'C' }), ["195\n", "printf: '\\'\\303\\251': value not completely converted\n", 1],
  'item 2: printf \'c in the C locale: a byte is a character, so the second one is left over (XCU printf)';
is_deeply P('printf', ['printf', '%d|%d\n', "'\xff", "'\xc3"], {%U}), ["255|195\n", '', 0], 'item 2: printf \'c, no valid character in UTF-8: the byte (XCU printf)';
is_deeply [sh(qq{LC_ALL=C.UTF-8 printf "%d\\n" "'\xc3\xa9"})], ["233\n", 0], 'item 2: the shell layer: LC_ALL=C.UTF-8 printf "%d\n" "\'é" (XCU printf)';

# 3. XCU printf, EXTENDED DESCRIPTION: "If an argument operand cannot be completely converted into an internal value ...,
# a diagnostic message shall be written to standard error and the utility shall not exit with a zero exit status";
# EXAMPLES (for \"+3 and "'-3"): "Since the last two arguments contain more characters than used for the conversion, a
# diagnostic message is generated and the exit status is non-zero."  XCU 1.4 STDERR: diagnostics "only when the exit status
# indicates that an error occurred".  (coreutils: a warning with status 0; dash, bash: neither)
is_deeply P('printf', ['printf', '%d\n', "'ab"], {%C}), ["97\n", "printf: '\\'ab': value not completely converted\n", 1],
  'item 3: printf "\'ab": a diagnostic and status 1, not a warning with status 0 (XCU printf; XCU 1.4 STDERR)';
is_deeply P('printf', ['printf', '%d %d %d\n', '\'3', '"+3', "'-3"], {%C}),
  ["51 43 45\n", qq{printf: '"+3': value not completely converted\nprintf: '\\'-3': value not completely converted\n}, 1],
  'item 3: printf "%d\n" \\\'3 \\"+3 "\'-3", XCU printf\'s EXAMPLES: 51 43 45, two diagnostics, status non-zero';
is_deeply P('printf', ['printf', '%d\n', "'a"], {%C}), ["97\n", '', 0], 'item 3: printf "\'a": no diagnostic, status 0 (XCU 1.4 STDERR)';
is_deeply [sh(q{printf "%d\n" "'ab" 2>/dev/null; echo "st=$?"})], ["97\nst=1\n", 0], 'item 3: the shell layer: printf "%d\n" "\'ab" fails (XCU printf)';

# 4. XCU printf, EXTENDED DESCRIPTION: "the conversion specifier character '%' is replaced by the sequence "%n$", where n is
# a decimal integer in the range [1,{NL_ARGMAX}], giving the argument operand number"; "on format reuse the value of n
# shall refer to the nth argument operand following the highest numbered argument operand consumed by the previous use of
# the format operand"; mixing numbered and unnumbered: unspecified (refused here, as before: R-program); a numbered
# operand missing: "printf should write a diagnostic message to standard error and exit with non-zero status"
is_deeply P('printf', ['printf', '%2$s %1$s\n', 'a', 'b'], {%C}), ["b a\n", '', 0], 'item 4: printf %2$s %1$s (XCU printf: "%n$")';
is_deeply P('printf', ['printf', '%3$s %1$d\n', 1, 2, 'c'], {%C}), ["c 1\n", '', 0], 'item 4: printf "%3$s %1$d\n", XCU printf\'s APPLICATION USAGE: a gap is acceptable';
is_deeply P('printf', ['printf', '%2$s %1$s|', qw(a b c d)], {%C}), ["b a|d c|", '', 0], 'item 4: the format reused: n counts after the highest consumed (XCU printf)';
is_deeply P('printf', ['printf', '%3$s %1$s|', qw(a b c d e f)], {%C}), ["c a|f d|", '', 0], 'item 4: reused with a gap: operands 3, 1, then 6, 4 (XCU printf)';
is_deeply P('printf', ['printf', '%1$s-%1$s|', qw(a b)], {%C}), ["a-a|b-b|", '', 0], 'item 4: one operand twice, then the next (XCU printf)';
is_deeply P('printf', ['printf', '%1$s%%%1$s\n', 'x'], {%C}), ["x%x\n", '', 0], 'item 4: "%%" mixed with "%n$" (XCU printf: "The only exception")';
is_deeply P('printf', ['printf', '[%2$-3s|%1$05d|%3$b]\n', 7, 'x', 'a\tb'], {%C}), ["[x  |00007|a\tb]\n", '', 0], 'item 4: flags, width with %n$; %n$b (XCU printf)';
is_deeply P('printf', ['printf', '%2$s|%1$s\n', 'a'], {%C}), ["|a\n", "printf: %2\$s: missing operand 2\n", 1],
  'item 4: a numbered operand missing: a diagnostic, status non-zero, then as an empty one (XCU printf: "should")';
is_deeply P('printf', ['printf', '%2$s %1$s|', qw(a b c)], {%C}), ["b a| c|", "printf: %2\$s: missing operand 4\n", 1],
  'item 4: reused, operand 4 missing (XCU printf)';
is_deeply P('printf', ['printf', '%1$s %s\n', 'a', 'b'], {%C}), ["a ", "printf: %s: invalid conversion specification\n", 1], 'item 4: numbered then unnumbered: refused (XCU printf: unspecified)';
is_deeply P('printf', ['printf', '%s %1$s\n', 'a', 'b'], {%C}), ["a ", "printf: %1\$s: invalid conversion specification\n", 1], 'item 4: unnumbered then numbered: refused (XCU printf: unspecified)';
is_deeply P('printf', ['printf', '%1$*d\n', 5, 3], {%C}), ['', "printf: %1\$*d: invalid conversion specification\n", 1], 'item 4: %n$ with *: refused (unspecified)';
is_deeply P('printf', ['printf', '%0$s\n', 'a'], {%C}), ['', "printf: %0\$s: invalid conversion specification\n", 1], 'item 4: %0$s: refused (XCU printf: n in [1,{NL_ARGMAX}])';
is_deeply [sh(q{printf '%2$s %1$s\n' a b c d; echo "st=$?"})], ["b a\nd c\nst=0\n", 0], 'item 4: the shell layer: printf \'%2$s %1$s\n\' a b c d (XCU printf)';

# 5. XCU printf, %b: "Bytes from the converted string shall be written until the end of the string or the number of bytes
# indicated by the precision specification is reached. If the precision is omitted, it shall be taken to be infinite";
# XBD 5's flags and field width apply as to s (coreutils 9.4 refuses %5b, %.2b; dash and bash take them)
is_deeply P('printf', ['printf', '[%5b][%.2b]\n', 'x', 'xyz'], {%C}), ["[    x][xy]\n", '', 0], 'item 5: printf "[%5b][%.2b]\n" x xyz (XCU printf %b: "the number of bytes indicated by the precision")';
is_deeply P('printf', ['printf', '[%-4b][%3.1b][%.3b]\n', 'a', '\tq', '\0101BCD'], {%C}), ["[a   ][  \t][ABC]\n", '', 0],
  'item 5: %-4b; the precision counts the converted string\'s bytes (XCU printf %b)';
is_deeply P('printf', ['printf', '[%4b]', 'a\cb', 'z'], {%C}), ["[   a", '', 0], 'item 5: %4b with \c: padded, then nothing more (XCU printf %b: \c)';
is_deeply P('printf', ['printf', '%lb\n', 'x'], {%C}), ['', "printf: %lb: invalid conversion specification\n", 1], 'item 5: %lb still refused (no length in XCU printf)';
is_deeply [sh(q{printf "[%5b][%.2b]\n" x xyz; echo "st=$?"})], ["[    x][xy]\nst=0\n", 0], 'item 5: the shell layer: printf "[%5b][%.2b]\n" x xyz (XCU printf %b)';

# 6. XCU test, OPERANDS: "s1 > s2 True if s1 collates after s2 in the current locale"; "s1 < s2 True if s1 collates before s2
# in the current locale"; ENVIRONMENT VARIABLES: "LC_COLLATE Determine the locale for the behavior of the > and < string
# comparison operators."  (coreutils 9.4: "binary operator expected")
for (['a', '<', 'b', 0], ['b', '<', 'a', 1], ['b', '>', 'a', 0], ['a', '>', 'b', 1], ['a', '<', 'a', 1], ['a', '>', 'a', 1], ['B', '<', 'a', 0]) {
  my ($x, $op, $y, $st) = @$_;
  is_deeply P('test', ['test', $x, $op, $y], {%C}), ['', '', $st], "item 6: test $x '$op' $y in the C locale: $st (XCU test: \"collates before/after\")" }
is_deeply P('test', ['[', 'b', '>', 'a', ']'], {%C}), ['', '', 0], "item 6: [ b '>' a ] (XCU test)";
is_deeply P('test', ['test', '!', 'a', '<', 'b'], {%C}), ['', '', 1], "item 6: test ! a '<' b: 4 arguments (XCU test)";
is_deeply P('test', ['test', "\xc3\xa9", '>', 'z'], {%U}), ['', '', 0], "item 6: test é '>' z in C.UTF-8: by code point (XCU test)";
is_deeply [sh(q{(exec test a "<" b); echo "st=$?"; (exec [ a ">" b ]); echo "st=$?"})], ["st=0\nst=1\n", 0], "item 6: the shell layer: exec test a '<' b, exec [ a '>' b ] (XCU test)";
SKIP: {   # a locale whose order is not the bytes' (a before B): the order is LC_COLLATE's, LC_ALL over it, it over LANG
  my $old = POSIX::setlocale(POSIX::LC_COLLATE());
  my ($loc) = grep { defined POSIX::setlocale(POSIX::LC_COLLATE(), $_) && POSIX::strcoll('a', 'B') < 0 }
    qw(en_US.UTF-8 en_US.utf8 de_DE.UTF-8 de_DE.utf8 fr_FR.UTF-8 en_GB.UTF-8);
  POSIX::setlocale(POSIX::LC_COLLATE(), $old) if defined $old;
  skip 'no locale here collates a before B', 4 unless $loc;
  is_deeply P('test', ['test', 'a', '<', 'B'], { LC_ALL => $loc }), ['', '', 0], "item 6: test a '<' B with LC_ALL=$loc (XCU test: \"in the current locale\")";
  is_deeply P('test', ['test', 'a', '<', 'B'], { LANG => $loc }), ['', '', 0], "item 6: test a '<' B with LANG=$loc (XCU test: LANG, the default)";
  is_deeply P('test', ['test', 'a', '<', 'B'], { LANG => $loc, LC_COLLATE => 'C' }), ['', '', 1], "item 6: LC_COLLATE=C over LANG=$loc (XCU test: LC_COLLATE)";
  is POSIX::setlocale(POSIX::LC_COLLATE()), $old, 'item 6: the process\'s LC_COLLATE as it was' }

# 7. XCU test, -t: "False if file_descriptor is not a valid file descriptor number, or if file descriptor number
# file_descriptor is not open" (coreutils 9.4, dash: "invalid integer", status 2; bash: false)
for my $fd ('abc', '-1', '99999999999999999999', '', '1x') {
  is_deeply P('test', ['test', '-t', $fd], {%C}), ['', '', 1], "item 7: test -t '$fd': false, no error (XCU test -t: \"not a valid file descriptor number\")" }
is_deeply P('test', ['test', '-t', '5'], {%C}, { isatty => sub { $_[0] eq '5' } }), ['', '', 0], 'item 7: test -t 5 on a terminal: true (XCU test -t)';
is_deeply [sh(q{test -t abc; echo "st=$?"; [ -t abc ]; echo "st=$?"})], ["st=1\nst=1\n", 0], 'item 7: the shell layer: test -t abc, [ -t abc ]: status 1 (XCU test -t)';

# 8. XCU pwd, OPTIONS: "If neither -L nor -P is specified, the pwd utility shall behave as if -L had been specified."
# (coreutils 9.4: -P, unless POSIXLY_CORRECT)
SKIP: {
  my $d = tempdir(DIR => $top); mkdir "$d/real" or die;
  skip 'no symbolic links here', 4 unless eval { symlink "$d/real", "$d/link" } && -l "$d/link" && -d "$d/link";
  my $phys = abs_path("$d/real");
  is_deeply P('pwd', ['pwd'], { PWD => "$d/link" }, { cwd => "$d/link" }), ["$d/link\n", '', 0], 'item 8: pwd without options: as -L, PWD (XCU pwd: "as if -L had been specified")';
  is_deeply P('pwd', ['pwd', '-P'], { PWD => "$d/link" }, { cwd => "$d/link" }), ["$phys\n", '', 0], 'item 8: pwd -P: the links resolved (XCU pwd -P)';
  is_deeply P('pwd', ['pwd'], { PWD => "$d/link/../link" }, { cwd => "$d/link" }), ["$phys\n", '', 0], 'item 8: pwd, PWD with ..: as -P (XCU pwd -L: "Otherwise, the -L option shall behave as the -P option")';
  my $k = $n + 1;   # (the directory sh makes next)
  my ($out, $st) = sh(q{cd link && (exec pwd) && pwd -P}, sub { symlink "$d/real", "$_[0]/link" or die "symlink: $!" });
  is "$out|$st", abs_path("$top/d$k") . "/link\n$phys\n|0", 'item 8: the shell layer: exec pwd prints the directory as reached (as -L), pwd -P the links resolved (XCU pwd)' }

# 9. XCU pwd, CONSEQUENCES OF ERRORS: "If an error is detected other than a write error when writing to standard output, no
# output shall be written to standard output, a diagnostic message shall be written to standard error, and the exit status
# shall be non-zero." (here: an empty line, or a stale path, and a Perl warning, status 0)
{ my $d = tempdir(DIR => $top); mkdir "$d/gone" or die; my $g = "$d/gone"; rmdir $g or die "$g: $!";
  my $m = "pwd: couldn't find directory entry in '..' with matching i-node\n";
  my @w; local $SIG{__WARN__} = sub { push @w, @_ };
  is_deeply P('pwd', ['pwd', '-P'], { PWD => $g }, { cwd => $g }), ['', $m, 1], 'item 9: pwd -P, the directory gone: no output, a diagnostic, status 1 (XCU pwd, CONSEQUENCES OF ERRORS)';
  is_deeply P('pwd', ['pwd'], { PWD => $g }, { cwd => $g }), ['', $m, 1], 'item 9: pwd (-L), the directory gone: PWD is no pathname of it, so as -P (XCU pwd)';
  is_deeply P('pwd', ['pwd', 'x'], {}, { cwd => $g }), ['', "pwd: ignoring non-option arguments\n$m", 1], 'item 9: pwd with an operand, the directory gone (XCU pwd)';
  is "@w", '', 'item 9: no Perl warning' }
SKIP: { skip 'mkdir and rmdir are programs (none on Windows)', 1 if $WIN;
  is_deeply [sh(q{mkdir -p a/b; cd a/b; rmdir ../b ../../a; pwd -P; echo "st=$?"; pwd; echo "st=$?"; (exec pwd); echo "st=$?"})],
    ["pwd: couldn't find directory entry in '..' with matching i-node\nst=1\n" x 3, 0], 'item 9: the shell layer: pwd -P, pwd, exec pwd in a removed directory (XCU pwd)' }

# 10. XCU printf, ENVIRONMENT VARIABLES: "LC_NUMERIC Determine the locale for numeric formatting. It shall affect the format of
# numbers written using the e, E, f, g, and G conversion specifier characters"; the operands "evaluated as if by the
# strtod() function" (whose radix character is LC_NUMERIC's)
{ my $old = POSIX::setlocale(POSIX::LC_NUMERIC());
  is_deeply P('printf', ['printf', '%.2f|%e|%g\n', '1.5', '2.25', '3.5'], {%C}), ["1.50|2.250000e+00|3.5\n", '', 0], 'item 10: the C locale: the radix "." (XCU printf: LC_NUMERIC)';
  is_deeply P('printf', ['printf', '%.1f\n', '1,5'], {%C}), ["1.0\n", "printf: '1,5': value not completely converted\n", 1], 'item 10: the C locale: "," is no radix (XCU printf: strtod())';
  is POSIX::setlocale(POSIX::LC_NUMERIC()), $old, 'item 10: the process\'s LC_NUMERIC as it was';
  SKIP: {   # a locale with a radix other than '.'
    my ($loc) = grep { defined POSIX::setlocale(POSIX::LC_NUMERIC(), $_) && POSIX::localeconv()->{decimal_point} eq ',' }
      qw(de_DE.UTF-8 de_DE.utf8 fr_FR.UTF-8 fr_FR.utf8 de_DE nl_NL.UTF-8 ru_RU.UTF-8);
    POSIX::setlocale(POSIX::LC_NUMERIC(), $old) if defined $old;
    skip 'no locale here with the radix ","', 4 unless $loc;
    is_deeply P('printf', ['printf', '%.2f|%e|%g|%E|%G\n', '1,5', '2,25', '3,5', '1', '0,5'], { LC_ALL => $loc }),
      ["1,50|2,250000e+00|3,5|1,000000E+00|0,5\n", '', 0], "item 10: LC_ALL=$loc: its radix, read and written (XCU printf: LC_NUMERIC)";
    is_deeply P('printf', ['printf', '%.2f|%d\n', '1,5', 3], { LANG => $loc, LC_NUMERIC => 'C', LC_MESSAGES => 'C' }), ["1.00|3\n", "printf: '1,5': value not completely converted\n", 1],
      "item 10: LC_NUMERIC=C over LANG=$loc (XCU printf: LC_NUMERIC)";
    is P('printf', ['printf', '%.1f\n', '1.5'], { LC_NUMERIC => $loc })->[2], 1, "item 10: LC_NUMERIC=$loc: '1.5' not completely converted (XCU printf: strtod())";
    is POSIX::setlocale(POSIX::LC_NUMERIC()), $old, 'item 10: the process\'s LC_NUMERIC as it was, after a locale with ","' } }
done_testing;
