use Test::More tests => 13;
use re::engine::PCRE2;

"a" =~ /b/ ? fail "invalid match" : pass "didn't match on invalid match";
"a" =~ /a/ ? pass "valid match"   : fail "didn't match on valid match";

# GH #41, later matches of //g start at the right offset
is(join(',', '123-45-6789 123-45-6789' =~ /\d{3}/g), '123,678,123,678',
   '//g in list context');
{
    my $s = 'a1b2c3';
    my @got;
    while ($s =~ /([a-z])\d/g) {
        push @got, "$1:$-[0]:" . pos($s);
    }
    is("@got", 'a:0:2 b:2:4 c:4:6', '//g in scalar context');
}
is(join(',', 'xaxbxc' =~ /(?<=x)[a-c]/g), 'a,b,c', '//g with a lookbehind');
is(join(',', 'aaa' =~ /^a/g), 'a', '//g with an anchor');
{
    (my $s = 'foo bar baz') =~ s/\bba/BA/g;
    is($s, 'foo BAr BAz', 's///g');
}

# An empty match is not found again at the same place
{
    my @m = 'abc' =~ /x*/g;
    is(scalar(@m), 4, 'empty matches of //g in list context');

    my @pos;
    my $s = 'abc';
    while ($s =~ /x*/g) {
        push @pos, pos($s);
        last if @pos > 10;
    }
    is("@pos", '0 1 2 3', 'empty matches of //g in scalar context');

    ($s = 'abc') =~ s/x*/-/g;
    is($s, '-a-b-c-', 's///g with empty matches');
    is(join('|', 'aab' =~ /a*/g), 'aa||', 'empty and other matches');
    is(join('|', 'ab' =~ /|[ab]/g), '|a||b|', 'longer match after an empty one');
    use utf8;
    is(join('|', "\x{100}\x{101}" =~ /ł*/g), '||', 'empty matches in UTF-8');
}
