use v5.24;
use warnings;
use utf8;
use open IO => ':utf8', ':std';

use Test::More;
use App::ansised::ERE qw(ere_pattern ere_replacement);

my $e    = "e\x{301}";
my $ga   = "か\x{3099}";
my $cell = join '', map { "\x{10EEEE}\x{305}" . chr } 0x305, 0x30d, 0x30e, 0x310;

sub t {
    my($in, $pat, $expect) = @_;
    my($re) = ere_pattern($pat);
    is $in =~ s/$re/x/gr, $expect, "pattern: $pat";
}

t "$e$ga",      '.',            'xx';
t $cell,        '^.{3}',        'x' . substr($cell, 9);
t "e$e",        'e',            "x$e";
t $e,           $e,             'x';
t "e$e",        '[e]',          "x$e";
t "e$e",        '[^e]',         'ex';
t "$e $ga",     '[^ ]',         'x x';
t "caf$e!",     '[[:alpha:]]+', 'x!';
t "$ga",        '[ぁ-ん]',      'x';
t "$e-",        '\w',           'x-';
t 'a]b-c^',     '[]^-]',        'axbxcx';
t 'a\b',        '[\]',          'axb';
t 'foo bar',    '\<.',          'xoo xar';
t 'aab b',      '^a*?',         'xb b';
t 'aab b',      'a++',          'xb b';
t 'aab b',      '^a{,2}',       'xb b';
t 'abab0',      '(ab)\10',      'x';
t 'a$x@y#z',    '\$x@y#',       'axz';
t 'a.b',        '\.',           'axb';
t 'cat dog',    '(cat|dog)',    'x x';

is +(ere_pattern('((a)|b)'))[1], 2, 'group count';

# a character never matches multiple characters by case folding
for my $pat ('ß', '[ß]') {
    my($re) = ere_pattern($pat);
    ok "ss" !~ /(?i)$re/, "case folding: $pat does not match ss";
    ok "\x{1E9E}" =~ /(?i)$re/, "case folding: $pat matches capital sharp s";
}

for my $bad ('(?:a)', '*a', '^*', 'a{', 'a{2,1}', '(a', 'a)', '[a', '[[:foo:]]',
	     '[z-a]', '(a)\2', '\d', 'a\\', '', '(a\1)', '((a)\1)') {
    ok !eval { ere_pattern($bad); 1 }, "error: $bad";
    like $@, qr/\A[^\n]+\n\z/, "message: $bad";
}

sub r {
    my($in, $pat, $repl, $expect) = @_;
    my($re, $n) = ere_pattern($pat);
    my $src = ere_replacement($repl, $n);
    my $code = eval "sub { $src }" or die $@;
    is $in =~ s/$re/$code->()/er, $expect, "replacement: $repl";
}

r q(ab),  q((a)(b)),  q(\2\1),          q(ba);
r q(b),   q(b),       q([&\&]),         q([b&]);
r q(a),   q(a),       q(user@host$1),   q(user@host$1);
r q(a),   q((a)),     q(\10),           q(a0);
r q(b),   q((a)|b),   q(<\1>),          q(<>);
r q(foo), q(.+),      q(\u&-\U&\E-&),   q(Foo-FOO-foo);
r q(a),   q(a),       q(x\ty\\\\"),     qq(x\ty\\");
r q(a),   q(a),       "\0日本",          "\0日本";
r q(abc), q(b),       q([\0]),          q(a[b]c);

ok !eval { ere_replacement(q(\2), 1); 1 }, q(invalid reference);
ok !eval { ere_replacement(q(\q), 0); 1 }, q(unknown escape);

done_testing;
