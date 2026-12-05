use strict;
use warnings;
use Test::More;
use App::PPerlbrew::ReleaseJSON ();

my $decode = \&App::PPerlbrew::ReleaseJSON::decode;
my $release = '{"hits":[{"name":"caf' . "\xc3\xa9" . '\uD83D\uDE80","flags":[true,false,null]}],"score":-1.25e2}';
is_deeply($decode->($release), {
    hits => [{ name => "caf\x{e9}\x{1f680}", flags => [1, 0, undef] }],
    score => -125,
}, 'decodes nested release records and UTF-8');
is($decode->('"a\n\t\/b"'), "a\n\t/b", 'decodes JSON escapes');
is($decode->('"' . ('x' x 70000) . '"'), 'x' x 70000, 'reads long release notes');
for my $invalid ('', '[1,]', '{"a":1,}', '[01]', 'null false', '"\uD800"',
                 '"\uDC00"', '"\q"', qq{"\n"}, qq{"\xff"}, '[' x 65 . ']' x 65) {
    eval { $decode->($invalid) };
    like($@, qr/release metadata/, 'rejects malformed or excessively nested input');
}
done_testing;
