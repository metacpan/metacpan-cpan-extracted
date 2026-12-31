use strict;

use Test::More tests => 5;

use re::engine::PCRE2;

# Captures are kept when the string is modified or freed
{
    my $s = "abcabc";
    $s =~ /(b)(c)/;
    $s =~ tr/a-c/A-C/;
    is("$1$2", 'bc', 'captures after tr');
    is($&, 'bc', '$& after tr');
    undef $s;
    is("$1$2", 'bc', 'captures after undef');

    $s = "abcabc";
    $s =~ /(b)/;
    substr($s, 0, 3, "xyz");
    is($1, 'b', 'capture after substr');
    "xyz" =~ /(y)/;
    is($1, 'y', 'capture of the next match');
}
