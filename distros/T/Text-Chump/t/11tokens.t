use strict;
use warnings;
use Test::More;
use Text::Chump;

# How text is split into plain text and markup, including odd cases:
# nested brackets, unbalanced ones and runs of type markers.
my @cases = (
    [ "a [b] c",      "a ", "[b]", " c" ],
    [ "[a [b] c]",    "", "[a [b] c]", "" ],
    [ "[a",           "[a" ],
    [ "a]",           "a]" ],
    [ "]a[b]",        "]a", "[b]", "" ],
    [ "x+[a]",        "x", "+[a]", "" ],
    [ "++[a]",        "+", "+[a]", "" ],
    [ "[[a]]",        "", "[[a]]", "" ],
    [ "[a]]",         "", "[a]", "]" ],
    [ "[[a]",         "[[a]" ],
    [ "[[a] [b]",     "[[a] [b]" ],
    [ "+ [a]",        "+ ", "[a]", "" ],
    [ "[]",           "", "[]", "" ],
    [ "+[]",          "", "+[]", "" ],
    [ "a[b]c[d]e",    "a", "[b]", "c", "[d]", "e" ],
    [ "[a|b] [c",     "", "[a|b]", " [c" ],
    [ "+[a [b|c] d]", "", "+[a [b|c] d]", "" ],
    [ "[a\nb]",       "", "[a\nb]", "" ],
    [ "",             "" ],
    [ "0",            "0" ],
);

my $tc = Text::Chump->new;
for my $case (@cases) {
    my ( $text, @want ) = @$case;
    ( my $name = $text ) =~ s/\n/\\n/g;
    is_deeply( [ $tc->_get_tokens($text) ], \@want, "tokens of '$name'" );
}

# A type added with new_type is a marker too, metacharacters included.
$tc->new_type( 'star', '*', sub { 'STAR' } );
is_deeply( [ $tc->_get_tokens("a *[b] c") ], [ "a ", "*[b]", " c" ], 'a new type marks markup' );

done_testing;
