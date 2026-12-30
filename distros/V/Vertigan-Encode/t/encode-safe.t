#!/usr/bin/perl
# safe and erase: every handler and preset
use strict;
use warnings;
use Test::More;
use Vertigan::Encode qw(safe erase);

my $dirty = "a\x{202e}b\x07\tc\x{9b}31m\x{200b}\r\n\x{e9}\x{263a}";
is_deeply([ safe('log', "a\nb\x{e9}\x{263a}~"), safe('log', undef), safe('log', 'x' x 40), safe('log', 'x' x 41) ],
          [ 'a?b??~', 'undef', 'x' x 40, 'x' x 40 . '...' ], 'log: printable ASCII, cut at 40');
is(safe('html', q{<a href="x">'`&{}}), '&lt;a href=&quot;x&quot;&gt;&#39;&#96;&amp;{}', 'html');
is_deeply([ safe('sql', "O'Brien''s"), safe('sql', undef) ], [ "O''Brien''''s", undef ], 'sql');
is_deeply([ map { eval { safe('sql', "a$_"); 'lived' } } "\0", '\\' ], [], '  ...refuses a NUL and a backslash');
is_deeply([ safe('controls', $dirty), safe('controls', undef) ], [ "ab\tc31m\r\n\x{e9}\x{263a}", '' ], 'controls');
is_deeply([ safe('nonword', "a-b_c\x{e9}1;"), safe('nonword', undef) ], [ 'ab_c1', '' ], 'nonword');
is_deeply([ safe('SQL', "'"), safe('sql', "a'", "'b") ], [ "''", "a''''b" ], 'names are in any case, and arguments are joined');
is_deeply([ map { eval { safe($_, 'x'); $_ } } qw(html scripts squeeze htmlcomments dirdots) ], [ 'html' ], 'most presets of erase are not handlers');

# shell: one argument, whatever it holds
is_deeply([ map { safe('shell', $_) } 'my file', q{it's}, '', undef, '$(id) `id` \\ "', "a\nb", '-rf' ],
          [ q{'my file'}, q{'it'\''s'}, q{''}, q{''}, q{'$(id) `id` \\ "'}, "'a\nb'", q{'-rf'} ], 'shell: quoted');
ok(!eval { safe('shell', "a\0b"); 1 }, '  ...refuses a NUL');
SKIP: {
	skip 'needs a POSIX shell', 1 if ($^O =~ /^(?:MSWin32|VMS|os2|dos|NetWare|riscos|symbian)$/);
	my @args = ('my file', q{it's 'x'}, '', '$(echo no) `echo no` $HOME', 'a;b|c&d>e<f*?[a]~#!', '"q" \\ \\\\');
	local $ENV{PATH} = "/bin:/usr/bin" if (${^TAINT});
	my $sh   = 'for a in ' . join(' ', map { safe('shell', $_) } @args) . '; do printf "<%s>" "$a"; done';
	is(scalar(`$sh`), join('', map { "<$_>" } @args), '  ...and a shell gives back what went in');
}

# erase
is(erase('html', "<p class=\"x\">Hi <b\n>you</b></p> 1 < 2"), 'Hi you 1 < 2', 'erase html');
is(erase('scripts', 'a<script>x</script>b<STYLE t="1">y</style>c<script>z'), 'abc<script>z', 'erase scripts');
is(erase('scripts', '<style><script></style>1</script>2<script>3</script>4'), '1</script>24', '  ...one inside another');
is(erase('htmlcomments', "a<!-- x\n-->b<!--y-->c<!--"), 'abc<!--', 'erase htmlcomments');
is(erase('squeeze', "  a \n\t b  "), 'a b', 'erase squeeze');
is_deeply([ erase('controls', $dirty), erase('controls', "\xc3\xa9\xc2\x9b31m\x1b") ], [ safe('controls', $dirty), "\xc3\xa9" . '31m' ], 'erase controls, in text and in UTF-8 bytes');
is(erase('nonword', "a-\x{e9}b"), 'ab', 'erase nonword');
is_deeply([ map { erase('dirdots', $_) } '../../etc/passwd', 'a/../b', '..\\x', 'a/..', 'file..txt', '....//x', '/../a' ],
          [ 'etc/passwd', 'a/b', 'x', 'a/', 'file..txt', '....//x', '/a' ], 'erase dirdots');
is_deeply([ erase('\d+', 'a1b22'), erase(qr/B/i, 'abc'), erase(quotemeta('.'), 'a.b'), erase('HTML', '<b>HTML') ], [ 'ab', 'ac', 'ab', '<b>' ], 'erase a pattern');
is(erase('html', undef), '', 'undef is an empty string');
done_testing;
