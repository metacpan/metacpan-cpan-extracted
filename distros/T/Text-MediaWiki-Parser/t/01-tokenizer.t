use strict;
use warnings;
use utf8;

use Test::More;

use Text::MediaWiki::Parser::Tokenizer;

my $types = sub {
    my ($text) = @_;
    my $tokens = Text::MediaWiki::Parser::Tokenizer->new->tokenize($text);
    return join ' ', map { $_->[0] } @$tokens;
};

is($types->('abc'), 'Text', 'plain text');
is($types->('{{a}}'), 'TemplateOpen Text TemplateClose', 'template');
is(
    $types->('{{a|b}}'),
    'TemplateOpen Text TemplateParamSeparator Text TemplateClose',
    'template with one parameter'
);
is(
    $types->('{{a|b=c}}'),
    'TemplateOpen Text TemplateParamSeparator Text TemplateParamEquals Text TemplateClose',
    'named parameter'
);
is($types->('{{{a}}}'), 'ArgumentOpen Text ArgumentClose', 'argument');
is(
    $types->('[[A|B]]'),
    'WikilinkOpen Text WikilinkSeparator Text WikilinkClose',
    'wikilink'
);
is(
    $types->('[http://example.com T]'),
    'ExternalLinkOpen Text ExternalLinkSeparator Text ExternalLinkClose',
    'bracketed external link'
);
is(
    $types->('http://example.com'),
    'ExternalLinkOpen Text ExternalLinkClose',
    'free external link'
);
is($types->('&nbsp;'), 'HTMLEntityStart Text HTMLEntityEnd', 'named entity');
is(
    $types->('&#160;'),
    'HTMLEntityStart HTMLEntityNumeric Text HTMLEntityEnd',
    'decimal entity'
);
is(
    $types->('&#xA0;'),
    'HTMLEntityStart HTMLEntityNumeric HTMLEntityHex Text HTMLEntityEnd',
    'hexadecimal entity'
);
is($types->('== A =='), 'HeadingStart Text HeadingEnd', 'heading');
is($types->('<!-- x -->'), 'CommentStart Text CommentEnd', 'comment');
is(
    $types->('<ref>x</ref>'),
    'TagOpenOpen Text TagCloseOpen Text TagOpenClose Text TagCloseClose',
    'tag with contents'
);
is(
    $types->('<nowiki>{{a}}</nowiki>'),
    'TagOpenOpen Text TagCloseOpen Text TagOpenClose Text TagCloseClose',
    'parser-blacklisted tag keeps its body as text'
);
is($types->('<br>'), 'TagOpenOpen Text TagCloseSelfclose', 'implicitly closed tag');
is($types->('<br/>'), 'TagOpenOpen Text TagCloseSelfclose', 'explicitly closed tag');

my $quote = sub {
    my ($text) = @_;
    my $tokens = Text::MediaWiki::Parser::Tokenizer->new->tokenize($text);
    return join ' ', map { $_->[0] } @$tokens;
};
is(
    $quote->("''x''"),
    'TagOpenOpen Text TagCloseOpen Text TagOpenClose Text TagCloseClose',
    'italics become a wiki-markup tag'
);

# A failed route must be remembered: this template cannot be parsed because
# the italic run crosses its closing braces, so the template falls back to
# text and only the italics are recognised (as in the original).
my $crossed = Text::MediaWiki::Parser::Tokenizer->new->tokenize("{{A|x=''}}\n''z''");
is($crossed->[0][0], 'Text', 'crossed markup makes the template fall back to text');

my $plain = Text::MediaWiki::Parser::Tokenizer->new->tokenize("{{A|x=''}}");
is($plain->[0][0], 'TemplateOpen', 'the same template parses when not crossed');

my $error = eval {
    Text::MediaWiki::Parser::Tokenizer->new->tokenize("\x{0}");
    1;
};
ok($error, 'NUL character does not throw');

done_testing();
