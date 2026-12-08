# Proc::ShellSpawn::Programs (echo, printf, test, [ inside the Perl process) against what GNU coreutils 9.4 did with the same
# words, in the C and the C.UTF-8 locale: t/programs.txt, recorded by 'perl t/programs.t --record' where coreutils 9.4 is
# installed (Ubuntu 24.04).  The cases: written by hand, and generated with a fixed seed (a third of those checked when the
# module was written: 12266 runs, differing only where X21 says).  File tests use fixtures in a temporary directory.
use strict; use warnings; no warnings "qw";   # (printf formats with # in qw lists)
use Test::More; use File::Temp 'tempdir'; use Cwd 'abs_path';
use lib 'lib'; use Proc::ShellSpawn::Programs;
my $record = @ARGV && $ARGV[0] eq '--record';
my $record_sh = @ARGV && $ARGV[0] eq '--record-shells';
my $data = abs_path('t') . '/programs.txt'; my $data_sh = abs_path('t') . '/echo-shells.txt'; my $try = abs_path('t/try.pl');
my $WIN = $^O eq 'MSWin32';

my @c = (
 [qw(echo)], [qw(echo a b)], [qw(echo -n a)], [qw(echo -e a\tb)], ['echo', '-e', 'a\x41\0101\101\cZ'], [qw(echo -- -n)], [qw(echo -neE a\tb)],
 [qw(echo -n -e -x q\tr)], [qw(echo -)], [qw(echo -nn x)], [qw(echo -enx y)], ['echo', '-e', 'x\\'], ['echo', '-e', '\x'], ['echo', '-e', '\xg1'],
 ['echo', '-e', '\e\f\v\q'], ['echo', 'a\tb'], [qw(echo --help x)],
 [['echo', '-n', 'x\ty'], { POSIXLY_CORRECT => 1 }], [['echo', '-e', 'x\ty'], { POSIXLY_CORRECT => 1 }], [['echo', 'a\cb', 'c'], { POSIXLY_CORRECT => 1 }],
 [qw(printf %s\n a b c)], ['printf', '%d %i\n', "'A", '0x1F'], [qw(printf %u\n -1)], ['printf', 'x\101\x42é\n'], [qw(printf %s-%s\n 1 2 3)],
 [qw(printf %5.2f|%-6d|%x|%o|%e|%g|%c\n 3.14159 42 255 8 12345.678 0.0001 hello)], [qw(printf %d\n abc)], [qw(printf %d\n 3x)],
 [qw(printf %d\n 99999999999999999999)], [qw(printf %d\n -99999999999999999999)], [qw(printf %z)], [qw(printf ab%z)], [qw(printf %)], [qw(printf)],
 [qw(printf %d\n)], [qw(printf %s|%c|%b|\n)], ['printf', '%b|', 'a\0101b', 'x\cy', 'z'], ['printf', '%b\n', '\101'], [qw(printf %q\n a)], ['printf', '%q %q %q\n', 'a b', "it's", ''],
 [qw(printf hello x y)], [qw(printf %%\n)], [qw(printf -- %s\n x)], ['printf', '%05d|%-5d|%+d|% d\n', 42, 42, 42, 42], [qw(printf %.3s|%10.3s|\n abcdef abcdef)],
 [qw(printf %*d|%-*d|%.*f\n 5 42 5 42 2 3.14159)], [qw(printf %#x|%#o|%#X\n 255 8 255)], [qw(printf %x\n 18446744073709551615)], [qw(printf %ld\n 5)],
 ['printf', 'a\cb'], ['printf', '\0101\n'], ['printf', '\x'], ['printf', '\q\n'], [qw(printf %c\n 65)], ['printf', '%d\n', "'ab"], ['printf', '%d\n', ' 12'],
 ['printf', '%d\n', '12 '], ['printf', '%d\n', ''], [qw(printf %f\n abc)], [qw(printf %f\n 1.5x)], [qw(printf %.0f\n 2.5)], [qw(printf %e\n inf)], [qw(printf %d\n 010)],
 [qw(printf %#o|%#.3o|%#5o\n 0 8 8)], [qw(printf %+f|%f\n 18446744073709551615 9223372036854775808)], [qw(printf %0s|%-0c|% 0G\n x y nan)],
 [qw(test)], [qw(test x)], [qw(test), ''], [qw(test ! x)], [qw(test -n x)], [qw(test -z x)], [qw(test 1 -eq 1)], [qw(test 1 -eq x)], [qw(test a = a)], [qw(test a != a)],
 [qw(test foo bar)], [qw(test foo bar baz)], [qw(test ! a = b)], ['test', '(', 'a', ')'], [qw(test a -a b)], ['test', 'a', '-o', ''], ['test', qw[( a = a ) -a ( b = c )]],
 [qw(test -f file)], [qw(test -d dir)], [qw(test -e nonexistent)], [qw(test -x exe)], [qw(test -x file)], [qw(test 01 -eq 1)], [qw(test 99999999999999999999 -gt 1)],
 [qw(test -1 -lt 0)], ['test', ' 5 ', '-eq', '5'], [qw(test 1 -eq)], [qw(test -f)], ['test', '(', 'a'], [qw(test a b c d e)], [qw(test ! ! x)], [qw(test -t 99)],
 [qw(test file -nt dir)], [qw(test dir -ot file)], [qw(test dir -ef dir/.)], [qw(test file -ef dir)], ['test', 'a', '<', 'b'], [qw(test -s file)], [qw(test -s empty)],
 [qw(test -h link)], [qw(test -L file)], [qw(test -d link)],
 [qw([ 1 = 1 ])], [qw([ 1 = 1)], [qw([ ])], [qw([ x ])], ['[', '-z', '', ']'],
 (map [split / /], 'test -l abc -eq 3', 'test -l abc = 3', 'test 3 -eq -l abc', 'test -l ab -lt -l abc', 'test x -a -l ab -eq 2',
   'test 3 = -l abc', 'test -l abc -eq -l', 'test -l', 'test -l -l -eq 2', 'test ! -l abc -eq 3', 'test ( -l abc -eq 3 )',
   '[ ( a ]', '[ ( a b ]', '[ a -a ]', '[ ! ]', '[ -f ]', '[ ( x -o ]', 'test ( x -o', '[ x -eq ]',
   '[ ( ( ( x ) ) ]', '[ a b ]', '[ ( ( = x ]', '[ ( ( ( ( ( x ]', 'test ( ( ( ( ( x'), ['[', '(', '(', '=', '', ']'], ['[', '(', '', ']'],
 ['printf', '%q\n', "a'b\n"], ['printf', '%q\n', "\x1b'\f"], ['printf', '%q|%q|%q\n', "\xc3\xa9", "\xff", '{a,b}'],
 # X37: \u and \U as coreutils (the escape where the locale cannot encode the character; a surrogate is an error)
 ['printf', '\u20AC|\U0001F600|\u00e9|\u0041|\u0024|\U0010FFFF|\U00110000\n'], ['printf', 'a\ud800b'], ['printf', 'a\U0000DFFFb'],
 ['printf', '%b|', 'x\u20ACy', '\u007F\u00A0'], ['printf', '%b|', 'a\uDFFFb', 'z'], ['printf', '%b|', 'a\u20A'], ['printf', '\u20A'],
);
# Where we differ from coreutils 9.4 on purpose (X21): its %q of a word with a ' and a character it escapes keeps a stale
# state of gnulib's quotearg when it starts over (fixed in gnulib since): an extra '' at the start, or, when the word
# starts with an escaped character, no $' before it, so the shell reads it back wrong (❰BUG❱).  ShellSpawn's printf: gnulib's fixed rule.
my %KNOWN = map { my ($w, $q) = @$_; map +(key(['printf', '%q\n', $w], { LC_ALL => $_ }) => [0, "$q\n", '']), 'C', 'C.UTF-8' }
  ["a'b\n", q{'a'\''b'$'\n'}], ["\x1b'\f", q{''$'\033'\'''$'\f'}];
# D7: POSIX over coreutils (the author's decision D7: POSIX.1-2024 first where it specifies; t/posix-programs.t tests
# each): these runs expect the results below, not coreutils' in t/programs.txt: printf %d "'ab" an error (XCU printf: an
# operand not "completely converted"; coreutils: a warning, status 0); test a '<' b true (XCU test: "s1 < s2"; coreutils:
# an error); %b with flags, a width, a precision (XCU printf %b, as %s; coreutils refuses them): 24 of the generated formats
my %D7 = do { my @l = split /\n/, <<'D7'; map +($l[2 * $_] => [map unesc($_), split /\t/, $l[2 * $_ + 1], -1]), 0 .. $#l / 2 };
LC_ALL=C	--	printf	%d\\n	'ab
1	97\x0a	printf: '\\'ab': value not completely converted\x0a
LC_ALL=C.UTF-8	--	printf	%d\\n	'ab
1	97\x0a	printf: \xe2\x80\x98'ab\xe2\x80\x99: value not completely converted\x0a
LC_ALL=C	--	test	a	<	b
0		
LC_ALL=C.UTF-8	--	test	a	<	b
0		
LC_ALL=C	--	printf	% b\\n	x
0	x\x0a	
LC_ALL=C.UTF-8	--	printf	% b\\n	x
0	x\x0a	
LC_ALL=C	--	printf	x% ux%+7b|\\n		 7
0	x0x      7|\x0a	
LC_ALL=C.UTF-8	--	printf	x% ux%+7b|\\n		 7
0	x0x      7|\x0a	
LC_ALL=C	--	printf	%-b|%6g%-0g\\n	hello world	\\x41\\x4	hello world	0x10
1	hello world|     00\x0a0x10|     00\x0a	printf: '\\\\x41\\\\x4': expected a numeric value\x0aprintf: 'hello world': expected a numeric value\x0a
LC_ALL=C.UTF-8	--	printf	%-b|%6g%-0g\\n	hello world	\\x41\\x4	hello world	0x10
1	hello world|     00\x0a0x10|     00\x0a	printf: \xe2\x80\x98\\\\x41\\\\x4\xe2\x80\x99: expected a numeric value\x0aprintf: \xe2\x80\x98hello world\xe2\x80\x99: expected a numeric value\x0a
LC_ALL=C	--	printf	x%+ 7bx%00.5e	%
0	x      %x0.00000e+00	
LC_ALL=C.UTF-8	--	printf	x%+ 7bx%00.5e	%
0	x      %x0.00000e+00	
LC_ALL=C	--	printf	%+ 2b
0	  	
LC_ALL=C.UTF-8	--	printf	%+ 2b
0	  	
LC_ALL=C	--	printf	x% b%+7.6e%+ .4G|\\n	%
0	x%+0.000000e+00+0|\x0a	
LC_ALL=C.UTF-8	--	printf	x% b%+7.6e%+ .4G|\\n	%
0	x%+0.000000e+00+0|\x0a	
LC_ALL=C	--	printf	%+bx%-01.5q	12abc	255	x	18446744073709551615
1	12abcx	printf: %-01.5q: invalid conversion specification\x0a
LC_ALL=C.UTF-8	--	printf	%+bx%-01.5q	12abc	255	x	18446744073709551615
1	12abcx	printf: %-01.5q: invalid conversion specification\x0a
LC_ALL=C	--	printf	% 10.7b%-04E%+ 9.3x	it's	\\x41\\x4	a
1	      it's0.000000E+00      000	printf: '\\\\x41\\\\x4': expected a numeric value\x0aprintf: 'a': expected a numeric value\x0a
LC_ALL=C.UTF-8	--	printf	% 10.7b%-04E%+ 9.3x	it's	\\x41\\x4	a
1	      it's0.000000E+00      000	printf: \xe2\x80\x98\\\\x41\\\\x4\xe2\x80\x99: expected a numeric value\x0aprintf: \xe2\x80\x98a\xe2\x80\x99: expected a numeric value\x0a
LC_ALL=C	--	printf	%+ 8b\\n	9223372036854775808	tab\x09here	x\\101y
0	9223372036854775808\x0atab\x09here\x0a     xAy\x0a	
LC_ALL=C.UTF-8	--	printf	%+ 8b\\n	9223372036854775808	tab\x09here	x\\101y
0	9223372036854775808\x0atab\x09here\x0a     xAy\x0a	
LC_ALL=C	--	printf	% .6bx%-.6dx%#d|\\n	\\0101	a\\tb	-inf	back\\slash
1	Ax000000x	printf: 'a\\\\tb': expected a numeric value\x0aprintf: %#d: invalid conversion specification\x0a
LC_ALL=C.UTF-8	--	printf	% .6bx%-.6dx%#d|\\n	\\0101	a\\tb	-inf	back\\slash
1	Ax000000x	printf: \xe2\x80\x98a\\\\tb\xe2\x80\x99: expected a numeric value\x0aprintf: %#d: invalid conversion specification\x0a
LC_ALL=C	--	printf	x%4.2b% sx%-011X|	a\\tb	it's	%
1	x  a\x09it'sx0          |	printf: '%': expected a numeric value\x0a
LC_ALL=C.UTF-8	--	printf	x%4.2b% sx%-011X|	a\\tb	it's	%
1	x  a\x09it'sx0          |	printf: \xe2\x80\x98%\xe2\x80\x99: expected a numeric value\x0a
LC_ALL=C	--	printf	%-bx% G	q\\cz
0	q	
LC_ALL=C.UTF-8	--	printf	%-bx% G	q\\cz
0	q	
LC_ALL=C	--	printf	%-i|% b|%+ x\\n	it's	a\\tb	1
1	0|a\x09b|1\x0a	printf: 'it\\'s': expected a numeric value\x0a
LC_ALL=C.UTF-8	--	printf	%-i|% b|%+ x\\n	it's	a\\tb	1
1	0|a\x09b|1\x0a	printf: \xe2\x80\x98it's\xe2\x80\x99: expected a numeric value\x0a
LC_ALL=C	--	printf	x%+b%0gx%#4c\\n	0.000001	inf
1	x0.000001infx	printf: %#4c: invalid conversion specification\x0a
LC_ALL=C.UTF-8	--	printf	x%+b%0gx%#4c\\n	0.000001	inf
1	x0.000001infx	printf: %#4c: invalid conversion specification\x0a
LC_ALL=C	--	printf	x%+5b\\n	\\0101	a"b	-9223372036854775809
0	x    A\x0ax  a"b\x0ax-9223372036854775809\x0a	
LC_ALL=C.UTF-8	--	printf	x%+5b\\n	\\0101	a"b	-9223372036854775809
0	x    A\x0ax  a"b\x0ax-9223372036854775809\x0a	
LC_ALL=C	--	printf	x%-.5b|\\n	inf
0	xinf|\x0a	
LC_ALL=C.UTF-8	--	printf	x%-.5b|\\n	inf
0	xinf|\x0a	
LC_ALL=C	--	printf	%+ .0b|\\n
0	|\x0a	
LC_ALL=C.UTF-8	--	printf	%+ .0b|\\n
0	|\x0a	
LC_ALL=C	--	printf	%10.4b|%+ 5i\\n
0	          |   +0\x0a	
LC_ALL=C.UTF-8	--	printf	%10.4b|%+ 5i\\n
0	          |   +0\x0a	
LC_ALL=C	--	printf	%-010gx%0d|%-7b|	18446744073709551615	9223372036854775808	it's
1	1.84467e+19x9223372036854775807|it's   |	printf: '9223372036854775808': Numerical result out of range\x0a
LC_ALL=C.UTF-8	--	printf	%-010gx%0d|%-7b|	18446744073709551615	9223372036854775808	it's
1	1.84467e+19x9223372036854775807|it's   |	printf: \xe2\x80\x989223372036854775808\xe2\x80\x99: Numerical result out of range\x0a
LC_ALL=C	--	printf	x%-.7s%+.4b%-011.2E|	back\\slash
0	xback\\sl0.00E+00   |	
LC_ALL=C.UTF-8	--	printf	x%-.7s%+.4b%-011.2E|	back\\slash
0	xback\\sl0.00E+00   |	
LC_ALL=C	--	printf	x%gx%+.0d%.1b|	-9223372036854775809	a"b
1	x-9.22337e+18x+|	printf: 'a"b': expected a numeric value\x0a
LC_ALL=C.UTF-8	--	printf	x%gx%+.0d%.1b|	-9223372036854775809	a"b
1	x-9.22337e+18x+|	printf: \xe2\x80\x98a"b\xe2\x80\x99: expected a numeric value\x0a
LC_ALL=C	--	printf	%-8b|x%-0.2f|x%-0s\\n	0.000001		hello world	-2.25
1	0.000001|x0.00|x	printf: %-0s: invalid conversion specification\x0a
LC_ALL=C.UTF-8	--	printf	%-8b|x%-0.2f|x%-0s\\n	0.000001		hello world	-2.25
1	0.000001|x0.00|x	printf: %-0s: invalid conversion specification\x0a
LC_ALL=C	--	printf	%0g% 2.1b
0	0  	
LC_ALL=C.UTF-8	--	printf	%0g% 2.1b
0	0  	
LC_ALL=C	--	printf	%+ .5b|%09d%-0s\\n	a
1	a|000000000	printf: %-0s: invalid conversion specification\x0a
LC_ALL=C.UTF-8	--	printf	%+ .5b|%09d%-0s\\n	a
1	a|000000000	printf: %-0s: invalid conversion specification\x0a
D7
{ # generated (the same generator as when the module was written, with fewer cases)
  srand 42;
  my @flags = ('', '-', '0', '+', ' ', '#', '-0', '+ ');
  my @conv = qw(d i o u x X f e g E G c s b q);
  my @nums = ('0', '1', '-1', '42', '255', '3.5', '-2.25', '1e3', '0x10', '010', "'a", 'x', '12abc', '', ' 7', '18446744073709551615', '9223372036854775808', '-9223372036854775809', 'inf', '-inf', 'nan', '1.5e3', '0.000001');
  my @strs = ('', 'a', 'hello world', 'a\tb', 'x\101y', 'q\cz', '\0101', '\x41\x4', "it's", 'a"b', '-n', '%', '%%', 'é', "tab\there", 'back\\slash');
  for (1 .. 500) {
    my $nspec = 1 + int rand 3; my ($fmt, @args) = ('');
    for (1 .. $nspec) { my $cv = $conv[rand @conv]; my $w = rand() < 0.5 ? '' : int rand 12; my $p = rand() < 0.6 ? '' : '.' . int rand 8;
      $fmt .= (rand() < 0.3 ? 'x' : '') . '%' . $flags[rand @flags] . $w . $p . $cv . (rand() < 0.3 ? '|' : '') }
    $fmt .= '\n' if rand() < 0.7;
    my $na = int rand 5; push @args, (rand() < 0.5 ? $nums[rand @nums] : $strs[rand @strs]) for 1 .. $na;
    push @c, ['printf', $fmt, @args] }
  for (1 .. 150) { my @a = map { $strs[rand @strs] } 1 .. int rand 4; unshift @a, (qw(-n -e -E -ne -en -nE -x --))[rand 8] while rand() < 0.4;
    push @c, rand() < 0.2 ? [['echo', @a], { POSIXLY_CORRECT => 1 }] : ['echo', @a] }
  my @t = ('!', '(', ')', '-a', '-o', '-n', '-z', '-f', '-d', '=', '!=', '-eq', '-lt', '-gt', 'a', '', '1', '2', '-1', 'x', 'dir', 'file', '-q', ' 3 ');
  for (1 .. 350) { my @a = map { $t[rand @t] } 1 .. int rand 7; push @c, rand() < 0.3 ? ['[', @a, ']'] : ['test', @a] }
}

# Fixtures: dir (a directory, older than file), file (non-empty), empty, exe (executable), link (a symbolic link to dir).
my $dir = tempdir(CLEANUP => 1); chdir $dir or die "$dir: $!";
mkdir 'dir' or die; for (['file', "x\n"], ['empty', ''], ['exe', "#!/bin/sh\n"]) { open my $f, '>', $_->[0] or die; print $f $_->[1]; close $f }
chmod 0755, 'exe'; chmod 0644, 'file'; my $links = eval { symlink 'dir', 'link' } && -l 'link' && -d 'link';   # (Wine: made, but no link to a directory)
utime time - 1000, time - 1000, 'dir';
my %skip = (link => !$links, exe => $WIN, file => 0);   # (Windows: no execute bit; -x is the extension's)

sub esc { my $s = shift; $s =~ s/([\\\t\n]|[^\x20-\x7e])/$1 eq "\\" ? '\\\\' : sprintf '\\x%02x', ord $1/ge; $s }
sub unesc { my $s = shift; $s =~ s/\\(\\|x([0-9a-f]{2}))/defined $2 ? chr hex $2 : '\\'/ge; $s }
sub key { my ($argv, $env) = @_; join "\t", map esc($_), (map "$_=$env->{$_}", sort keys %$env), '--', @$argv }
my @runs = map { my ($argv, $env) = ref $_->[0] ? @$_ : ($_, {}); my $c = $_;
  map +[$argv, { %$env, LC_ALL => $_ }], 'C', 'C.UTF-8' } @c;

# EC1 (the user, 2026-11-09): echo as dash's and bash's builtins (PROC_SHELLSPAWN_ECHO=dash, bash; OPT's echo), against
# what dash 0.5.12 and bash 5.2.21 (bash --posix) did with the same words: t/echo-shells.txt, recorded by
# 'perl t/programs.t --record-shells' where those are installed (Ubuntu 24.04).  The echo cases above (some with
# POSIXLY_CORRECT, which changes neither builtin), and these for the escapes where the two differ; each in both locales.
my @runs_sh = do {
  my @e = ((grep { (ref $_->[0] ? $_->[0][0] : $_->[0]) eq 'echo' } @c),
    ['echo', '-e', '\1|\101|\0101|\01011|\08|\E|\x41|\x|\xg'], ['echo', '\1|\101|\0101|\E|\e|\x41'],
    ['echo', '-e', '€|\u41|\u|\uG|ሴ5|\U1F600|\Ud800|\uDFFF|\u80|￿|\U10FFFF|\U110000|\U7FFFFFFF|\U80000000|\U123456789|\u0x'],
    [qw(echo -e -n -E a\tb)], [qw(echo -n -e a\tb)], [qw(echo -n -n a)], [qw(echo -- a)], [qw(echo -e -x a\tb)], ['echo', '-e', 'a\cb', 'c'], ['echo', 'a\cb', 'c'],
    [['echo', '-e', 'a\tb'], { POSIXLY_CORRECT => 1 }], [['echo', 'a\tb'], { POSIXLY_CORRECT => 1 }], [['echo', '-n', 'a\tb'], { POSIXLY_CORRECT => 1 }]);
  map { my ($argv, $env) = ref $_->[0] ? @$_ : ($_, {});
        map { my $st = $_; map +[$argv, { %$env, PROC_SHELLSPAWN_ECHO => $st, LC_ALL => $_ }], 'C', 'C.UTF-8' } 'dash', 'bash' } @e };

if ($record) {   # the real programs, with the same argv[0]
  require IPC::Open3; require Symbol;
  my %PROG = map +($_ => "/usr/bin/$_"), qw(echo printf test [);
  `$PROG{printf} --version` =~ /GNU coreutils\) 9\.4\b/ or die "not GNU coreutils 9.4: $PROG{printf}\n";
  open my $o, '>', $data or die "$data: $!";
  print $o "# t/programs.txt: GNU coreutils 9.4's results, written by perl t/programs.t --record; one per line: ENV... -- ARGV... TAB\n",
           "# then the results STATUS, STDOUT, STDERR on the next line; escaped: \\\\ and \\xHH\n";
  for (@runs) {
    my ($argv, $env) = @$_; local %ENV = (PATH => '/usr/bin:/bin', %$env);
    my $err = Symbol::gensym(); my $pid = IPC::Open3::open3(my $in, my $out, $err, $^X, '-e', q{exec {shift} @ARGV; die "exec: $!"}, $PROG{$argv->[0]}, @$argv);
    close $in; my $so = do { local $/; <$out> } // ''; my $se = do { local $/; <$err> } // ''; waitpid $pid, 0;
    print $o key($argv, $env), "\n", join("\t", $? >> 8, esc($so), esc($se)), "\n" }
  close $o; print "recorded ", scalar @runs, " runs in $data\n"; exit }

if ($record_sh) {   # the shells' builtins: dash -c 'echo "$@"', bash --posix -c 'echo "$@"'
  require IPC::Open3; require Symbol;
  `bash --version` =~ /version 5\.2\.21\b/ or die "not bash 5.2.21\n";
  open my $o, '>', $data_sh or die "$data_sh: $!";
  print $o "# t/echo-shells.txt: the echo builtins of dash 0.5.12 and bash 5.2.21 (bash --posix), written by perl t/programs.t\n",
           "# --record-shells; as t/programs.txt (PROC_SHELLSPAWN_ECHO in the key says whose)\n";
  for (@runs_sh) {
    my ($argv, $env) = @$_; my %e = %$env; my $st = delete $e{PROC_SHELLSPAWN_ECHO}; local %ENV = (PATH => '/usr/bin:/bin', %e);
    my @sh = $st eq 'dash' ? ('dash', '-c', 'echo "$@"', 'sh') : ('bash', '--posix', '-c', 'echo "$@"', 'bash');
    my $err = Symbol::gensym(); my $pid = IPC::Open3::open3(my $in, my $out, $err, @sh, @$argv[1 .. $#$argv]);
    close $in; my $so = do { local $/; <$out> } // ''; my $se = do { local $/; <$err> } // ''; waitpid $pid, 0;
    print $o key($argv, $env), "\n", join("\t", $? >> 8, esc($so), esc($se)), "\n" }
  close $o; print "recorded ", scalar @runs_sh, " runs in $data_sh\n"; exit }

open my $in, '<', $data or die "$data: $!";
my %want; while (my $k = <$in>) { next if $k =~ /^#/; chomp $k; chomp(my $r = <$in>); $want{$k} = [map unesc($_), split /\t/, $r, -1] }
my (@bad, $n);
for (@runs) {
  my ($argv, $env) = @$_;
  next if grep defined $skip{$_} && $skip{$_}, @$argv;
  my $w = $KNOWN{key($argv, $env)} // $D7{key($argv, $env)} // $want{key($argv, $env)} or do { push @bad, "not recorded: " . key($argv, $env); next };
  my ($so, $se, $st) = Proc::ShellSpawn::Programs->can($argv->[0] eq '[' ? 'test' : $argv->[0])->($argv, $env);
  $n++;
  push @bad, key($argv, $env) . "\n  want: " . esc(join '|', @$w) . "\n  got:  " . esc(join '|', $st, $so, $se)
    unless $st == $w->[0] && $so eq $w->[1] && $se eq $w->[2] }
ok !@bad, "$n runs as GNU coreutils 9.4 (" . keys(%KNOWN) . " as its fixed %q, " . keys(%D7) . " as POSIX: D7)" or diag join "\n", @bad[0 .. ($#bad < 30 ? $#bad : 29)];

{ open my $in, '<', $data_sh or die "$data_sh: $!";
  my %w; while (my $k = <$in>) { next if $k =~ /^#/; chomp $k; chomp(my $r = <$in>); $w{$k} = [map unesc($_), split /\t/, $r, -1] }
  my (@bad, $n);
  for (@runs_sh) {
    my ($argv, $env) = @$_;
    my $w = $w{key($argv, $env)} or do { push @bad, "not recorded: " . key($argv, $env); next };
    my ($so, $se, $st) = Proc::ShellSpawn::Programs::echo($argv, $env, { echo => $env->{PROC_SHELLSPAWN_ECHO} }); $n++;
    push @bad, key($argv, $env) . "\n  want: " . esc(join '|', @$w) . "\n  got:  " . esc(join '|', $st, $so, $se)
      unless $st == $w->[0] && $so eq $w->[1] && $se eq $w->[2] }
  ok !@bad, "$n runs of echo as dash's and bash's builtins (EC1)" or diag join "\n", @bad[0 .. ($#bad < 30 ? $#bad : 29)] }

# The order of output and messages (glibc's error() flushes stdout first), as the shell layer writes them
my @o = Proc::ShellSpawn::Programs::printf(['printf', 'a%db%dc', 1, 'x', 2, 'y'], { LC_ALL => 'C' });
is_deeply [grep length $_->[1], @{$o[3]}], [[1, 'a1b'], [2, "printf: 'x': expected a numeric value\n"], [1, '0ca2b'],
  [2, "printf: 'y': expected a numeric value\n"], [1, '0c']], 'printf: output and messages in order';

# test's file names are relative to OPT's cwd, not Perl's
chdir 'dir' or die;
is((Proc::ShellSpawn::Programs::test(['test', '-f', 'file'], {}, { cwd => $dir }))[2], 0, 'test -f: relative to cwd');
chdir $dir;

# pwd (post-0.10, in-process by IP1): as coreutils 9.4 (checked against it on 352 runs: PWD valid, invalid, unset;
# options, operands, POSIXLY_CORRECT); here the main cases, in the fixtures' directory
{ my $P = \&Proc::ShellSpawn::Programs::pwd; require Cwd; my $phys = Cwd::abs_path($dir);
  is_deeply [$P->(['pwd', '-x'], {})], ['', "pwd: invalid option -- 'x'\nTry 'pwd --help' for more information.\n", 1], 'pwd -x';
  is_deeply [$P->(['pwd', '--log=x'], {})], ['', "pwd: option '--logical' doesn't allow an argument\nTry 'pwd --help' for more information.\n", 1], 'pwd --log=x';
  is_deeply [$P->(['pwd', '-L'], { PWD => "$dir/dir/.." }, { cwd => $dir })], ["$phys\n", '', 0], 'pwd -L: a PWD with .. is not used';
  is_deeply [$P->(['pwd', '-L', 'x'], { PWD => $dir }, { cwd => $dir })], ["$dir\n", "pwd: ignoring non-option arguments\n", 0], 'pwd -L: PWD, and the operand ignored';
  SKIP: { skip 'no symbolic links here', 2 unless $links;
    is_deeply [$P->(['pwd', '-L'], { PWD => "$dir/link" }, { cwd => "$dir/link" })], ["$dir/link\n", '', 0], 'pwd -L through a link';
    is_deeply [$P->(['pwd', '-LP'], { PWD => "$dir/link" }, { cwd => "$dir/link" })], [Cwd::abs_path("$dir/dir") . "\n", '', 0], 'pwd -LP: the last counts' } }

# PROC_SHELLSPAWN_ECHO reaches the shell layer's in-process echo; POSIXLY_CORRECT changes only coreutils' (EC1).  The
# string goes to t/try.pl in a file (TRY_FILE), as t/portable.t does, so that this runs on Windows too.
{ my $try_sh = sub { my $f = "$dir/try-cmd"; open my $h, '>', $f or die "$f: $!"; binmode $h; print $h shift; close $h;
                     local $ENV{TRY_FILE} = $f; scalar `"$^X" "$try" 2>&1` };
  my %want = (coreutils => ["a\tb c\td\n", "-e a\tb c\td\n"], dash => ["-e a\tb c\td\n", "-e a\tb c\td\n"], bash => ["a\tb c\td\n", "a\tb c\td\n"]);
  for my $v (sort keys %want) { for my $p (0, 1) {   # (the subset refuses POSIXLY_CORRECT=1 as an assignment: the environment's)
    local $ENV{PROC_SHELLSPAWN_ECHO} = $v; local $ENV{POSIXLY_CORRECT} = 1 if $p; delete local $ENV{POSIXLY_CORRECT} unless $p;
    is $try_sh->('echo -e "a\tb" "c\td"'), $want{$v}[$p], "PROC_SHELLSPAWN_ECHO=$v" . ($p ? ', POSIXLY_CORRECT=1' : '') . ": the shell layer's echo" } }
  local $ENV{PROC_SHELLSPAWN_ECHO} = 'zsh';
  like $try_sh->('echo x'), qr/^PROC_SHELLSPAWN_ECHO: 'zsh' is none of coreutils, dash, bash$/m, 'PROC_SHELLSPAWN_ECHO: an unknown value dies' }

# X44: cd into a directory without search permission fails, as both shells (root may enter any; Windows: no such bit)
SKIP: { skip 'root may enter any directory, Windows has no search bit', 1 if $> == 0 || $WIN;
  mkdir "$dir/x44" or die; chmod 0, "$dir/x44";
  my $f = "$dir/x44-cmd"; open my $h, '>', $f or die; print $h 'cd x44; echo "st=$?"'; close $h;
  local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), "sh: cd: can't cd to x44\nst=2\n", 'cd into a directory not searchable (X44)';
  chmod 0755, "$dir/x44" }

# X48: return outside a function is an error, as bash --posix (rule E): where its status is tested (&&, ||, !, if, while)
# status 2 and the shell goes on; elsewhere the shell ends, status 2 (found by large-subset-difffuzz.pl)
{ my $m = "sh: return: can only `return' from a function or sourced script\n";
  for (['return || echo o; echo n', "${m}o\nn\n", 0], ['if return; then :; fi; echo n', "${m}n\n", 0],
       ['return 3 && echo a; echo "n $?"', "${m}n 2\n", 0], ['! return; echo "n $?"', "${m}n 0\n", 0],
       ['return; echo n', $m, 2], ['echo a && return; echo n', "a\n$m", 2]) {
    my ($s, $out, $st) = @$_; my $f = "$dir/x48-cmd"; open my $h, '>:raw', $f or die; print $h $s; close $h;
    local $ENV{TRY_FILE} = $f; my $got = `"$^X" "$try" 2>&1`;
    is "$got|" . ($? >> 8), "$out|$st", "return outside a function, as bash (X48): $s" } }

# X49: a signal ignored on entry cannot be trapped or reset, and kill ... $$ with it does nothing (POSIX; both shells)
SKIP: { skip 'no SIGINT to ignore on Windows', 2 if $WIN;
  for (['trap "echo int" INT; kill -INT $$; echo after', "after\n"], ['kill -INT $$; echo after', "after\n"]) {
    my ($s, $out) = @$_; my $f = "$dir/x49-cmd"; open my $h, '>:raw', $f or die; print $h $s; close $h;
    local $ENV{TRY_FILE} = $f; open my $p, '-|', $^X, '-e', '$SIG{INT} = "IGNORE"; exec $^X, @ARGV', $try or die;
    my $got = do { local $/; <$p> } // ''; close $p;
    is $got, $out, "SIGINT ignored on entry (X49): $s" } }

# X50: an expansion error inside a here-document (set -u, ${x:?}, arithmetic): the command does not run, and the message
# and a $( ) in it go through the redirections so far (found by large-subset-difffuzz.pl).  Since D7 (POSIX first) the
# shell exits, status 2, as for an expansion error anywhere else (XCU 2.8.1: "Expansion error ... shall exit"; XCU 2.6.2
# ${x:?}: "the shell exits with a non-zero exit status"); dash fails that redirection alone and goes on (bash too, for a
# program), as this test had it before
{ my $m = "sh: x: parameter not set\n";
  for (["set -u; cat <<E\n\$x\nE\necho after:\$?", $m, 2], ["set -u; f() { echo ran; }; f <<E\n\$x\nE\necho after:\$?", $m, 2],
       ["set -u; cat 2>/dev/null <<E\n\$x\nE\necho after:\$?", "", 2], ["cat 2>/dev/null <<E\n\$((1/0))\nE\necho after:\$?", "", 2],
       ["cat <<E 2>/dev/null\n\${x:?boom}\nE\necho after:\$?", "sh: x: boom\n", 2], ["set -u; : <<E\n\$x\nE\necho after", $m, 2],
       ["x=1; cat <<E\na \$x\nE\necho after:\$?", "a 1\nafter:0\n", 0]) {
    my ($s, $out, $st) = @$_; my $f = "$dir/x50-cmd"; open my $h, '>:raw', $f or die; print $h $s; close $h;
    SKIP: { skip 'the program cat runs (none on Windows)', 1 if $WIN && $s =~ /^x=1; cat/;
    local $ENV{TRY_FILE} = $f; my $got = `"$^X" "$try" 2>&1`;
    is "$got|" . ($? >> 8), "$out|$st", "expansion error in a here-document: the shell exits (X50; D7, XCU 2.8.1): " . ($s =~ s/\n/|/gr) } } }

# X51: a trapped signal's action runs after the foreground command, also when the command runs in this process (a
# pipeline of builtins); a trap set in a subshell does not replace the main shell's (both shells: another process)
for (['trap "echo int" INT; kill -INT $$ | while getopts ab: o -a -b v; do echo $o; done', "a\nb\nint\n"],
     ['trap "echo int" INT; kill -INT $$ | trap "echo int" INT; kill -INT $$ | true; echo end', "int\nint\nend\n"],
     ['trap "echo main" INT; (trap "echo sub" INT; kill -INT $$; echo in-sub); echo after', "in-sub\nmain\nafter\n"],
     ['trap "echo int" INT; x=$(kill -INT $$); echo after', "int\nafter\n"], ['trap "echo int" INT; { kill -INT $$; echo grp; }', "int\ngrp\n"]) {
  my ($s, $out) = @$_; my $f = "$dir/x51-cmd"; open my $h, '>:raw', $f or die; print $h $s; close $h;
  local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "a trap after the foreground command (X51): $s" }

# X110: also inside an and-or list: the action runs when the pipeline that was running has ended, before the list's next
# pipeline (it ran after the whole list); $? is as that pipeline left it; set -e and return count in the action as elsewhere
for (['trap "echo int" INT; kill -INT $$ | false || echo d', "int\nd\n"],
     ['trap "echo int" INT; kill -INT $$ | true && echo d | echo "$(echo f)"; echo e', "int\nf\ne\n"],
     ['trap "echo int; false" INT; kill -INT $$ && echo "d $?"; kill -INT $$ | false || echo "d $?"', "int\nd 0\nint\nd 1\n"],
     ['trap "echo int" INT; ! kill -INT $$ || echo "d $?"; if kill -INT $$ && true; then echo e; fi', "int\nd 1\nint\ne\n"],
     ['trap "echo int; kill -USR1 $$" INT; trap "echo usr" USR1; kill -INT $$ && echo d && echo e', "int\nusr\nd\ne\n"],
     ['set -e; trap "echo int; false" INT; kill -INT $$ | true && echo d; echo e', "int\n"],
     ['trap "echo int; return 5" INT; f() { kill -INT $$ && echo no; echo no2; }; f; echo "f=$?"', "int\nf=5\n"]) {
  my ($s, $out) = @$_; my $f = "$dir/x110-cmd"; open my $h, '>:raw', $f or die; print $h $s; close $h;
  SKIP: { skip 'no USR1 on Windows', 1 if $^O eq 'MSWin32' && $s =~ /USR1/;
    local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "a trap inside an and-or list (X110): $s" } }

# X52: a word from an unquoted expansion whose only pattern characters are escaped by a backslash is not matched
# against files (x\* stays x\*, as both shells), with a file x* there (found by the split-and-glob probe, X27)
SKIP: { skip 'no * in a file name on Windows', 4 if $WIN;
  mkdir "$dir/x52"; open my $t, '>', "$dir/x52/x*" or die; close $t;
  for (['x="x\\*"; echo $x', "x\\*\n"], ['x="[x]\\*"; echo $x', "x*\n"], ['x="\\?"; echo $x', "\\?\n"], ['echo x\\*', "x*\n"]) {
    my ($s, $out) = @$_; my $f = "$dir/x52-cmd"; open my $h, '>:raw', $f or die; print $h "cd x52; $s"; close $h;
    local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "an escaped pattern character from an expansion (X52): $s" } }

# X53: a form of command the parser refuses, made only by expansions at run time: outside the subset (A4), status 248
{ my $m = 'Proc::ShellSubset::Large: ';
  for (['x=-n; command $x; echo no', "${m}'command -n' is not supported\n", 248], ['x="-v ls cat"; command $x', "${m}'command -v' with 2 names is not supported\n", 248],
       ['x="-p -x"; command $x', "${m}'command -p -x' is not supported\n", 248], ['x="-p true"; command $x; echo "st=$?"', "st=0\n", 0]) {
    my ($s, $out, $st) = @$_; my $f = "$dir/x53-cmd"; open my $h, '>:raw', $f or die; print $h $s; close $h;
    local $ENV{TRY_FILE} = $f; my $got = `"$^X" "$try" 2>&1`;
    is "$got|" . ($? >> 8), "$out|$st", "command's form from expansions (X53): $s" } }

# X54: cd with more operands from an expansion at run time: "too many arguments", status 1, as with them in the text (as
# bash, rule E); dash takes the first
{ mkdir "$dir/x54"; mkdir "$dir/x54/d";
  for (['x="d e"; cd $x; echo "st=$?"', "sh: cd: too many arguments\nst=1\n"], ['cd d e; echo "st=$?"', "sh: cd: too many arguments\nst=1\n"],
       ['cd $(echo d e) && pwd', "sh: cd: too many arguments\n"], ['x=d; cd $x && echo in', "in\n"], ['x=-n; cd $x; echo "st=$?"', "sh: cd: Illegal option -n\nst=2\n"]) {
    my ($s, $out) = @$_; my $f = "$dir/x54-cmd"; open my $h, '>', $f or die; print $h "cd x54; $s"; close $h;
    local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "cd with more operands from an expansion (X54): $s" } }

# X80: cd's operands taken apart only after every word is expanded: options from an expansion read as both shells read them
# (an unknown one refused as dash does; -e accepted since D7, POSIX first: XCU cd, OPTIONS, "-e  If the -P option is in
# effect, ..."; dash refuses it), a word expanding to nothing not counted, the words after the first expanded with their
# effects, then more than one operand an error (as bash, X54)
{ mkdir "$dir/x80"; mkdir "$dir/x80/d";
  for (['x="-n d"; cd $x; echo "st=$?"', "sh: cd: Illegal option -n\nst=2\n"],
       ['x="-P d"; cd $x; echo "st=$? ${PWD##*/}"', "st=0 d\n"], ['x=-P; HOME=$PWD/d; cd $x; echo "st=$? ${PWD##*/}"', "st=0 d\n"],
       ['x="-- d"; cd $x; echo "st=$? ${PWD##*/}"', "st=0 d\n"], ['x="-e d"; cd $x; echo "st=$? ${PWD##*/}"', "st=0 d\n"],
       ['x="-Pe d"; cd $x; echo "st=$? ${PWD##*/}"', "st=0 d\n"], ['x="-eq d"; cd $x; echo "st=$?"', "sh: cd: Illegal option -q\nst=2\n"],
       ['cd $x d; echo "st=$? ${PWD##*/}"', "st=0 d\n"], ['set --; cd d "$@"; echo "st=$? ${PWD##*/}"', "st=0 d\n"],
       ['cd d $(echo SUBST >&2); echo "st=$?"', "SUBST\nst=0\n"], ['cd d ${u?unset-err}; echo after', "sh: u: unset-err\n"],
       ['cd d; x="-P -"; cd $x >/dev/null; echo "st=$? ${PWD##*/}"', "st=0 x80\n"], ['x="-- -x"; cd $x; echo "st=$?"', "sh: cd: can't cd to -x\nst=2\n"],
       ['x=d; cd $x -n; echo "st=$?"', "sh: cd: too many arguments\nst=1\n"]) {
    my ($s, $out) = @$_; my $f = "$dir/x80-cmd"; open my $h, '>', $f or die; print $h "cd x80; $s"; close $h;
    local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "cd's operands after the expansion (X80): $s" } }

# R3 (2026-12-03; rule E's cdargs): cd with more than one operand, written in the text or made by an expansion.
# PROC_SHELLSPAWN_CD_EXTRA_OPERANDS: error (the default: "too many arguments", status 1, as bash) or ignore (the first
# operand, as dash, and the rest as with that one alone: cd - e is cd -, cd '' e an error by D7; compared with dash where it
# is installed and dash is the target);
# $Proc::ShellSpawn::CD_EXTRA_OPERANDS at run time; a bad value dies, when the module loads and at run time
{ mkdir "$dir/r3"; mkdir "$dir/r3/$_" for qw(d e);
  my $many = "sh: cd: too many arguments\n";
  my @s = (   # [the string, its output with error (the default), with ignore, 'D7' where dash is not the target]
    ['cd d e; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 d\n"],
    ['x="d e"; cd $x; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 d\n"],
    ['cd $(echo d e); echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 d\n"],
    ['cd `echo e; echo d`; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 e\n"],
    ['cd -P d e; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 d\n"],
    ['x="-P -- d e"; cd $x; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 d\n"],
    ['cd d -x; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "st=0 d\n"],
    ['x=-x; cd $x d; echo "st=$? ${PWD##*/}"', "sh: cd: Illegal option -x\nst=2 r3\n", "sh: cd: Illegal option -x\nst=2 r3\n"],
    ['cd nosuch d; echo "st=$? ${PWD##*/}"', "${many}st=1 r3\n", "sh: cd: can't cd to nosuch\nst=2 r3\n"],
    ['cd d; p=$(cd - e); echo "st=$? ${p##*/} ${PWD##*/}"', "${many}st=1  d\n", "st=0 r3 d\n"],
    ['cd d; OLDPWD=; p=$(cd - e); echo "st=$? ${p##*/}"', "${many}st=1 \n", "st=0 d\n"],
    ["cd '' d; echo \"st=\$? \${PWD##*/}\"", "${many}st=1 r3\n", "sh: cd: null directory\nst=1 r3\n", 'D7']);   # (dash: stays, 0)
  my $run = sub { my ($s, $v) = @_; my $f = "$dir/r3-cmd"; open my $h, '>', $f or die; print $h "cd r3; $s"; close $h;
    local $ENV{PROC_SHELLSPAWN_CD_EXTRA_OPERANDS} = $v; delete local $ENV{PROC_SHELLSPAWN_CD_EXTRA_OPERANDS} unless defined $v;
    local $ENV{TRY_FILE} = $f; scalar `"$^X" "$try" 2>&1` };
  for (@s) { my ($s, $err, $ign) = @$_;
    is $run->($s, undef), $err, "cd with more operands, by default (R3): $s";
    is $run->($s, 'error'), $err, "cd with more operands, error (R3): $s";
    is $run->($s, 'ignore'), $ign, "cd with more operands, ignore (R3): $s" }
  SKIP: { skip 'no dash in PATH', 1 unless grep -x "$_/dash", split /:/, $ENV{PATH} // '';
    my @bad; for (grep !$_->[3], @s) { my ($s, undef, $ign) = @$_; local $ENV{CMD} = "cd r3; $s";
      my $d = `dash -c "\$CMD" 2>&1`; $d =~ s/^dash: \d+: /sh: /mg; push @bad, "$s\n  dash: $d  ShellSpawn: $ign" if $d ne $ign }
    ok !@bad, scalar(grep !$_->[3], @s) . ' strings: PROC_SHELLSPAWN_CD_EXTRA_OPERANDS=ignore as dash' or diag join "\n", @bad }
  like $run->('cd d e', 'bogus'), qr/^PROC_SHELLSPAWN_CD_EXTRA_OPERANDS: 'bogus' is neither error nor ignore$/m,
    'PROC_SHELLSPAWN_CD_EXTRA_OPERANDS: an unknown value dies when the module loads';
  (my $top = $try) =~ s{[/\\]t[/\\]try\.pl\z}{};   # at run time: the Perl variable, read by each cd
  my $f = "$dir/r3-run.pl"; open my $h, '>', $f or die; print $h <<'PL'; close $h;
use strict; use warnings; use lib map "$ARGV[0]/$_", 'lib', 'blib/arch'; use Proc::ShellSubset::Large; use Proc::ShellSpawn; $| = 1;
for my $v (qw(ignore error bogus)) { $Proc::ShellSpawn::CD_EXTRA_OPERANDS = $v; print "$v: ";
  eval { Proc::ShellSpawn::run('(cd r3 && cd d e && echo "${PWD##*/}")'); 1 } or print "died: $@" }
PL
  delete local $ENV{PROC_SHELLSPAWN_CD_EXTRA_OPERANDS};
  like scalar(`"$^X" "$f" "$top" 2>&1`), qr/^ignore: d\nerror: sh: cd: too many arguments\nbogus: died: Proc::ShellSpawn: \$CD_EXTRA_OPERANDS 'bogus' is neither error nor ignore\n\z/,
    '$Proc::ShellSpawn::CD_EXTRA_OPERANDS at run time: ignore, error, a bad value dies' }

# X88: a pattern never matches . or .. (rule E, dotstar, as bash) in any component of a path, not only in the last one;
# a component written . or .. stays (dash matches . and .. with .* and .? wherever they stand)
{ mkdir "$dir/x88"; mkdir "$dir/x88/s"; mkdir "$dir/x88/s/.m"; { open my $h, '>', "$dir/x88/f" or die }
  for (['echo s/.*/', "s/.m/\n"], ['echo s/.*/f', "s/.*/f\n"], ['echo */.*/f', "*/.*/f\n"], ['echo s/.*', "s/.m\n"],
       ['echo s/.?/', "s/.m/\n"], ['echo s/"."*/', "s/.m/\n"], ['echo s/../*', "s/../f s/../s\n"], ['echo ./*', "./f ./s\n"],
       ['cd s; echo ../*', "../f ../s\n"]) {
    my ($s, $out) = @$_; my $f = "$dir/x88-cmd"; open my $h, '>', $f or die; print $h "cd x88; $s"; close $h;
    local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "no . or .. from a pattern, in any component (X88): $s" } }

# D3 (TODO A17): a command run inside Perl that dash and bash run as a builtin (echo, printf) and that writes into a pipe whose
# reader has gone ends the shell running it, as SIGPIPE ends it in the shells: the pipeline element (nothing more of it
# runs, no EXIT trap), or the main shell; with SIGPIPE ignored the write fails alone and the element goes on
SKIP: { skip 'no SIGPIPE on Windows', 5 if $WIN;
  for (['(echo a; sleep 0.3; echo b; echo after >&2) | true; echo "st=$?"', "st=0\n"],
       ['{ printf "a\\n"; sleep 0.3; printf "b\\n"; echo after >&2; } | true; echo "st=$?"', "st=0\n"],
       ['f() { echo a; sleep 0.3; echo b; echo after >&2; }; f | true; echo "st=$?"', "st=0\n"],
       ["trap '' PIPE; (echo a 2>/dev/null; sleep 0.3; echo b 2>/dev/null; echo after >&2) | true", "after\n"]) {
    my ($s, $out) = @$_; my $f = "$dir/d3-cmd"; open my $h, '>', $f or die; print $h $s; close $h;
    local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "SIGPIPE ends the element (D3): $s" }
  my $f = "$dir/d3-main"; open my $h, '>', $f or die; print $h 'echo a; sleep 0.3; echo b; echo after >&2'; close $h;
  local $ENV{TRY_FILE} = $f; my $err = "$dir/d3-err"; system qq{"$^X" "$try" 2>"$err" | true};
  is do { open my $e, '<', $err or die; local $/; <$e> }, '', 'SIGPIPE ends the main shell (D3)' }

# X89 (post-0.14): the shortcuts of loops of builtins give what the general way gives, at their edges: words expanded at
# once (an unquoted value with a blank, a pattern character, empty, other IFS; an unquoted $(( )) when IFS has a digit or
# '-'; set -u), $(( )) of NAME op NAME at once, printf's common case by one sprintf (and %b, \c, a format reused, invalid
# and large numbers the general way), output written at once in the order of the commands, also with a program between
# (into the terminal's stand-in, a pipe, a file), break and continue out of nested loops.  Checked against dash 0.5.12 and
# bash 5.2.21 (where they agree; the messages are ours), in the fixtures' directory (empty and exe match e*); in the C
# locale, as the expected texts are (printf's messages quote by LC_MESSAGES, e* sorts by LC_COLLATE; both locales: the
# cases this file runs against coreutils' results recorded in t/programs.txt)
{ mkdir "$dir/x89" or die "$dir/x89: $!"; local $ENV{LC_ALL} = 'C';
  for (['x=\'a b\'; printf \'[%s]\' $x "$x" a$x "a$x" ${x}; echo', "[a][b][a b][aa][b][aa b][a][b]\n"],
       ['x=\'e*\'; printf \'[%s]\' $x "$x" ${x}; echo', "[empty][exe][e*][empty][exe]\n"],
       ['x=; printf \'[%s]\' $x "$x" a$x $x$x; echo; unset x; printf \'[%s]\' $x "$x"; echo', "[][a]\n[]\n"],
       ['IFS=:; x=\'a:b c\'; printf \'[%s]\' $x "$x"; echo; IFS=; printf \'[%s]\' $x; echo', "[a][b c][a:b c]\n[a:b c]\n"],
       ['IFS=1; printf \'[%s]\' $((10+1)) "$((10+1))"; IFS=-; printf \'[%s]\' $((0-5)) $((2*3)); echo', "[][][11][][5][6]\n"],
       ['set -u; x=1; printf \'[%s]\' $x; printf \'%s\' $nosuch; echo after', "[1]sh: nosuch: parameter not set\n"],
       ['set -u; y=$((x+1)); echo after', "sh: x: parameter not set\n"],
       ['x=abc; echo $((x+1)); echo after', "sh: arithmetic expression: x: not a number: \"x+1\"\n"],
       ['x=010; y=-5; echo $((x+1)) $((y*2)) $((x+y)) $((999999999999999999*10))', "9 -10 3 -8446744073709551626\n"],
       ['printf \'%b|\' \'a\tb\' \'c\cd\' e; echo; printf \'%s-%s\n\' 1 2 3', "a\tb|c\n1-2\n3-\n"],
       ['printf \'%d\n\' 3x; echo "st=$?"; printf \'%d|%i\n\' 010 0x1f', "printf: '3x': value not completely converted\n3\nst=1\n8|31\n"],
       ['printf \'%5s|%-3d|%+d|%.2s|%%\n\' a 7 -2 xyz; printf \'%d\n\' 99999999999999999999; echo "st=$?"',
        "    a|7  |-2|xy|%\nprintf: '99999999999999999999': Numerical result out of range\n9223372036854775807\nst=1\n"],
       ['echo a; /bin/echo b; echo c; { echo d; /bin/echo e; echo f; } | cat', "a\nb\nc\nd\ne\nf\n"],
       ['cd x89; echo a > o; /bin/echo b >> o; echo c >> o; cat o', "a\nb\nc\n"],
       ['for i in 1 2 3; do for j in a b c; do [ $j = b ] && continue 2; [ $i = 3 ] && break 2; echo $i$j; done; done; echo end',
        "1a\n2a\nend\n"],
       ['i=0; while :; do i=$((i+1)); for j in x y; do [ $i = 2 ] && continue 2; [ $i = 4 ] && break 2; echo $i$j; done; done; echo "end $i"',
        "1x\n1y\n3x\n3y\nend 4\n"]) {
    my ($s, $out) = @$_;
    SKIP: { skip 'no /bin/echo', 1 if $s =~ m{/bin/echo} && ($WIN || !-x '/bin/echo');
      my $f = "$dir/x89-cmd"; open my $h, '>', $f or die; print $h $s; close $h;
      local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "X89: $s" } } }

# X89 (post-0.14): read takes a block at a time from a regular file and puts the file's position back to just after the
# line, so that whoever reads the file next (another read, in a function or after a loop's round; a program) gets the
# rest: lines continued by a backslash, a last line without a newline, lines longer than a block, a line of 3,000
# continuations.  Checked against dash 0.5.12 and bash 5.2.21 (alike).  Where there is no such reading (Windows) the
# same holds a byte at a time.
{ for (['r', "a b\\\nc d\nsecond line\nthird\\x\nlast-no-newline"],
       ['big', 'x' x 5000 . "\n" . 'y' x 4095 . "\n" . "z\\\n" x 3000 . "end\ntail\n"]) {
    open my $h, '>', "$dir/x89/$_->[0]" or die; binmode $h; print $h $_->[1]; close $h }
  for (['while read a; do echo "$a"; read b; echo "+$b"; done < x89/r', "a bc d\n+second line\nthirdx\n+last-no-newline\n"],
       ['while read -r a b; do echo "[$a|$b]"; done < x89/r; echo "$? [$a|$b]"',
        "[a|b\\]\n[c|d]\n[second|line]\n[third\\x|]\n0 [last-no-newline|]\n"],
       ['while read a; do echo "${#a}"; done < x89/big', "5000\n4095\n3003\n4\n"],
       ['f() { read q; echo "f:$q"; }; while read a; do echo "$a"; f; done < x89/r',
        "a bc d\nf:second line\nthirdx\nf:last-no-newline\n"],
       ['exec 3< x89/r; read a <&3; read b <&3; echo "$a|$b"; read c <&3; echo "$c"', "a bc d|second line\nthirdx\n"],
       ['{ read x; read y; echo "$x/$y"; cat; } < x89/r', "a bc d/second line\nthird\\x\nlast-no-newline"],
       ['while read a; do echo "$a"; head -n 1; done < x89/r', "a bc d\nsecond line\nthirdx\nlast-no-newline"]) {
    my ($s, $out) = @$_;
    SKIP: { skip 'cat and head are programs', 1 if $s =~ /\b(?:cat|head)\b/ && ($WIN || grep !-x "/usr/bin/$_", 'cat', 'head');
      my $f = "$dir/x89-cmd"; open my $h, '>', $f or die; print $h $s; close $h;
      local $ENV{TRY_FILE} = $f; is scalar(`"$^X" "$try" 2>&1`), $out, "X89, read: $s" } } }

# The shell layer: the same strings with the programs (PROC_SHELLSPAWN_INPROC=none) and with these (all, the default), where
# the programs exist
SKIP: {
  skip 'no coreutils programs to compare with', 1 if $WIN or !-x '/usr/bin/printf' or !-x '/usr/bin/test';
  my @s = ('echo a b; printf "%s|%d\n" x 3z; test -d dir && echo dir; [ 1 -lt 2 ]; echo $?',
           'cd dir; [ -d ../dir ] && echo rel-ok; test -f file; echo $?', 'printf "%s\n" 1 2 3 | head -1', 'echo x >&-; echo $?',
           'printf "a%db%dc" 1 x 2 y 2>&1 | od -c', '(printf "%01000000d" 0; echo " st $?" > st) | head -c 3; cat st',
           'echo x | (read y; [ "$y" = x ] && echo same)', 'true; echo $?; false; echo $?; test; echo $?', 'command -v printf >/dev/null; echo $?');
  my @bad;
  for my $s (@s) {
    local $ENV{CMD} = $s; my %r;
    for my $v ('none', 'all') {
      local $ENV{PROC_SHELLSPAWN_INPROC} = $v;
      $r{$v} = `$^X $try "\$CMD" 2>&1; echo "<\$?>"` }
    push @bad, "$s\n  programs:   $r{none}\n  in-process: $r{all}" if $r{none} ne $r{all} }
  ok !@bad, scalar(@s) . ' shell strings: the same with the programs and in-process' or diag join "\n", @bad }

# sh as Perl with Proc::ShellSpawn (SH1, post-0.10): the same strings with the program sh (PROC_SHELLSPAWN_SH=program)
# and as Perl (perl); dash's line number in its messages ("NAME: 1: ...") left out, as the shell layer has none (P2)
SKIP: {
  skip 'no /bin/sh to compare with (Windows: t/portable.t)', 2 if $WIN or !-x '/bin/sh';
  my @s = (q{sh -c 'echo "$0|$1|$#"; exit 3' nm a b; echo st=$?}, q{echo 'echo from-stdin $1' | sh -s x},
           q{sh -ec 'false; echo not-here'; echo st=$?}, q{sh -c 'nosuch-cmd-x' myname; echo st=$?},
           q{printf 'echo file $1\n' > f.sh; sh f.sh z; rm f.sh}, q{sh -c "sh -c 'echo nested'"},
           q{sh -c 'kill -TERM $$'; echo st=$?}, q{sh -c 'echo $((1+2)) "$@"' x y z},
           q{sh -u -c 'echo $nosuchvar; echo after'; echo st=$?}, q{sh -c 'cd dir && pwd' | sed 's,.*/,,'; pwd | sed 's,.*/,,'});
  my @bad;
  for my $s (@s) {
    local $ENV{CMD} = $s; my %r;
    for my $v ('program', 'perl') {
      local $ENV{PROC_SHELLSPAWN_SH} = $v;
      ($r{$v} = `$^X $try "\$CMD" 2>&1; echo "<\$?>"`) =~ s/^(\S+: )[0-9]+: /$1/mg }
    push @bad, "$s\n  program: $r{program}\n  perl:    $r{perl}" if $r{program} ne $r{perl} }
  ok !@bad, scalar(@s) . ' strings with sh: the same with the program and as Perl (SH1)' or diag join "\n", @bad;
  local $ENV{PROC_SHELLSPAWN_SH} = 'zsh'; local $ENV{CMD} = 'true';
  like scalar(`$^X $try "\$CMD" 2>&1`), qr/^PROC_SHELLSPAWN_SH: 'zsh' is none of auto, perl, program$/m, 'PROC_SHELLSPAWN_SH: an unknown value dies' }
{ # files_eq (JH3, part c): the one test for "the same file", and paths_eq, its fallback where stat's numbers are of no use
  require File::Temp; my $d = File::Temp::tempdir(CLEANUP => 1);
  is((Proc::ShellSpawn::Programs::test(['test', "$d", '-ef', "$d/."], {}))[2], 0, 'test -ef through Programs (files_eq is Proc::ShellSpawn\'s)');
  SKIP: { skip 'checked on POSIX only (a list for a pipe)', 1 if $^O eq 'MSWin32';
    my $code = 'print $INC{"Proc/ShellSpawn.pm"} ? "loaded" : "not"; (Proc::ShellSpawn::Programs::test(["test", ".", "-ef", "."], {}))[2] == 0 or die;'
             . ' print $INC{"Proc/ShellSpawn.pm"} ? " loaded" : " not"';
    open my $h, '-|', $^X, (map "-I$_", grep !ref, @INC), '-MProc::ShellSpawn::Programs', '-e', $code or die "perl: $!";
    is join('', <$h>), 'not loaded', 'Programs loads Proc::ShellSpawn only when test -ef (or pwd -L) asks' }
  my $eq = \&Proc::ShellSpawn::files_eq; my $peq = \&Proc::ShellSpawn::paths_eq;
  for my $f ('a', 'b') { open my $h, '>', "$d/$f" or die "$d/$f: $!"; print $h $f; close $h }
  mkdir "$d/sub" or die "$d/sub: $!";
  ok $eq->("$d/a", "$d/a") && $eq->("$d/a", "$d/sub/../a"), 'files_eq: one file under two names';
  ok !$eq->("$d/a", "$d/b") && !$eq->("$d/a", "$d/nosuch") && !$eq->("$d/nosuch", "$d/nosuch"), 'files_eq: two files; a missing one';
  ok $peq->("$d/a", "$d/sub/../a") && !$peq->("$d/a", "$d/b"), 'paths_eq, the fallback: by resolved paths';
  SKIP: { skip 'no symbolic links here', 1 unless eval { symlink "$d/a", "$d/l" } && -l "$d/l" && -e "$d/l";   # (Wine: symlink
    # returns true, but no link is there)
    ok $eq->("$d/a", "$d/l") && $peq->("$d/a", "$d/l"), 'files_eq and paths_eq: through a symbolic link' }
  SKIP: { skip 'no hard links here', 1 unless eval { link "$d/a", "$d/h" } and ((stat "$d/a")[1] or $^O eq 'MSWin32');
    ok $eq->("$d/a", "$d/h"), 'files_eq: two hard links to one file (by the numbers; on Windows by the file IDs)' }
  SKIP: { skip 'Windows only: the volume and file IDs (post-0.12)', 2 unless $^O eq 'MSWin32';
    my $s = \&Proc::Spawner::__win_same_file;
    ok $s->("$d/a", "$d/a") && !$s->("$d/a", "$d/b") && !defined $s->("$d/a", "$d/nosuch"), '__win_same_file: one file, two files, a missing one';
    ok $eq->("$d/a", uc "$d/A") && $eq->("$d/sub", "$d/sub/."), 'files_eq on Windows: a name in other case; a directory' } }
SKIP: { # JH4, part c (way A, provisionally; X63): kill's options are read once; the shell takes a signal itself only for $$
  # and a signal that exists; every other form goes to the program kill, and the shell goes on
  skip 'no program kill here', 2 if $^O eq 'MSWin32' or !grep -x "$_/kill", split /:/, $ENV{PATH} // '';
  my @bad;
  for my $f ('kill -; echo after:$?', 'kill - TERM; echo after:$?', 'sleep 5 & kill - TERM $!; echo after:$?; kill $!', 'kill - TERM $$; echo after:$?',
             'kill -l >/dev/null; echo after:$?', 'kill -l 15 >/dev/null; echo after:$?', 'kill -l $$; echo after:$?', 'kill -A_B; echo after:$?',
             'sleep 5 & kill -A_B $!; echo after:$?; kill $!', 'kill -A_B $$; echo after:$?', 'kill -s A_B $$; echo after:$?',
             'kill -FOO $$; echo after:$?', 'kill -99 $$; echo after:$?', 'kill -0 $$; echo after:$?') {
    local $ENV{CMD} = $f; my $r = `$^X $try "\$CMD" 2>&1`;
    push @bad, "$f\n  $r" unless $r =~ /^after:[0-9]+$/m and $r !~ /No such signal|Unrecognized signal/ }
  ok !@bad, 'kill: 14 forms that are no signal for the shell itself leave it running (X63)' or diag join "\n", @bad;
  local $ENV{CMD} = 'kill -TERM $$; echo after'; my $r = `$^X $try "\$CMD" 2>&1`;
  ok $r !~ /after/ && (($? >> 8) == 143 || ($? & 127) == 15), 'kill -TERM $$: the shell dies by the signal' or diag "$r ($?)" }
{ # X103: read with the default parser (Proc::ShellSubset; ::Large not loaded, so no Proc::ShellSubset::settable) died
  # in the check of its names; t/try.pl with PARSER=base loads only Proc::ShellSubset.  The string goes in a file
  # (TRY_FILE), so that this runs on Windows too (X109: as an argument "$CMD", which only a POSIX shell expands, it failed there)
  my $f = "$dir/x103-cmd"; open my $h, '>', $f or die "$f: $!"; binmode $h;
  print $h 'echo a b | { read x y; echo "got $x/$y $?"; }; read -r z </dev/null; echo "end $?"'; close $h;
  local $ENV{PARSER} = 'base'; local $ENV{TRY_FILE} = $f;
  is scalar(`"$^X" "$try" 2>&1`), "got a/b 0\nend 1\n", 'read with the default parser, ::Large not loaded (X103)' }
done_testing;
