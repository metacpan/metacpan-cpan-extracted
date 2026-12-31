use strict;
use warnings;
use Test::More tests => 45;
use re::engine::PCRE2;

# GH #30: strict => 1, no fallback to the core engine
{
    use re::engine::PCRE2 strict => 1;
    ok(!eval q{ my $q = qr/a(?{ 1 })/; 1 }, 'strict: a code block dies');
    like($@, qr/^re::engine::PCRE2 strict: /, 'with the reason');
    ok(eval q{ "a" =~ /^a$/ }, 'strict: supported patterns work');
    {
        use re::engine::PCRE2 -parenslimit => 2;
        ok(!eval q{ my $q = qr/(((a)))/; 1 }, 'strict: a PCRE2 compile error dies');
        like($@, qr/PCRE2 compilation failed/, 'with the PCRE2 error');
    }
    SKIP: {
        skip '/l needs 5.14', 2 if $] < 5.014;
        no warnings;
        ok(!eval q{ my $q = qr/a/l; 1 }, 'strict: /l dies');
        like($@, qr{strict: /l in}, '/l reason');
    }
    no re::engine::PCRE2;
    use re::engine::PCRE2;
    ok(eval q{ my $q = qr/a(?{ 1 })/; 1 }, 'no re::engine::PCRE2 deletes the options');
}
ok(eval q{ my $q = qr/a(?{ 1 })/; 1 }, 'not strict outside of the scope');

# GH #5: jit => 0 and dfa => 1
SKIP: {
    skip 'no JIT', 2 unless re::engine::PCRE2::JIT();
    ok(qr/abc/->jitsize > 0, 'JIT by default');
    use re::engine::PCRE2 jit => 0;
    my $q = qr/abc/;
    is($q->jitsize, 0, 'jit => 0');
}
{
    use re::engine::PCRE2 jit => 0;
    ok("xabc" =~ /a(b)c/ && $1 eq 'b', 'jit => 0 matches');
}
{
    use re::engine::PCRE2 dfa => 1;
    ok("abcd" =~ /a\w*?/, 'dfa match');
    is($&, 'abcd', 'dfa: the longest match');
    ok("abcd" =~ /(b)/ && !defined $1, 'dfa: no captures');
    is(join(',', "ab-abc" =~ /a\w*?/g), 'ab,abc', 'dfa //g');
    ok("aab" =~ /(a)\1b/ && $1 eq 'a', 'dfa: back references are backtracked');
    ok("xyz" !~ /a\w/, 'dfa: no match');
}
is(do { "abcd" =~ /a\w*?/; $& }, 'a', 'no dfa outside of the scope');

# GH #6: compile and match contexts
{
    use re::engine::PCRE2 matchlimit => 1;
    my $q = qr/^(a+)+$/;
    is($q->matchlimit, 1, 'matchlimit option');
    ok(!eval { ("a" x 30) =~ $q; 1 }, 'matchlimit exceeded');
    like($@, qr/PCRE2 match error: match limit exceeded/, 'match limit error');
    my $p = 'b';
    is(qr/$p/->matchlimit, 1, 'matchlimit of a runtime pattern');
}
{
    my $q = qr/^(a+)+$/;
    is($q->matchlimit, undef, 'no matchlimit by default');
    ok((("a" x 30) =~ $q), 'match without the limit');
    is($q->matchlimit(1), 1, 'matchlimit setter');
    ok(!eval { ("a" x 30) =~ $q; 1 }, 'matchlimit set exceeded');
    is(qr/(*LIMIT_MATCH=5)a/->matchlimit, 5, 'matchlimit of the pattern');
}
{
    use re::engine::PCRE2 depthlimit => 1000;
    is(qr/a/->depthlimit, 1000, 'depthlimit option');
    is(qr/a/->recursionlimit, 1000, 'recursionlimit');
}
{
    use re::engine::PCRE2 recursionlimit => 999;
    is(qr/a/->depthlimit, 999, 'recursionlimit option');
}
SKIP: {
    skip 'heaplimit needs 10.30', 1 unless defined re::engine::PCRE2::config('HEAPLIMIT');
    # compiled at run time, it dies before 10.30
    is(eval q{ use re::engine::PCRE2 heaplimit => 1000; qr/a/->heaplimit }, 1000,
       'heaplimit option');
}
{
    use re::engine::PCRE2 offsetlimit => 2;
    ok("xxa" =~ /a/, 'match within offsetlimit');
    ok("xxxa" !~ /a/, 'no match beyond offsetlimit');
    my $q = qr/a/;
    is($q->offsetlimit, 2, 'offsetlimit');
    $q->offsetlimit(3);
    ok("xxxa" =~ $q, 'offsetlimit setter');
}
ok(!eval { qr/a/->offsetlimit(3); 1 }, 'offsetlimit needs the option');
{
    use re::engine::PCRE2 newline => 1; # CR
    ok("a\rb" =~ /a$/m, 'newline CR');
}
ok("a\rb" !~ /a$/m, 'newline LF by default');
{
    use re::engine::PCRE2 bsr => 2; # CR, LF or CRLF
    ok("\x{2028}" !~ /\R/, 'bsr ANYCRLF');
}
ok("\x{2028}" =~ /\R/, 'bsr UNICODE by default');
{
    use re::engine::PCRE2 max_pattern_length => 3, strict => 1;
    ok(!eval q{ my $q = qr/abcdef/; 1 }, 'max_pattern_length');
}

ok(!eval q{ use re::engine::PCRE2 foo => 1; 1 }, 'unknown option');
like($@, qr/^Unknown option foo of re::engine::PCRE2/, 'unknown option error');
ok(!eval q{ use re::engine::PCRE2 'strict'; 1 }, 'option without value');
