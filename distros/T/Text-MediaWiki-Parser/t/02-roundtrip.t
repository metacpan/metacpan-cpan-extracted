use strict;
use warnings;
use utf8;
use open ':std', ':encoding(UTF-8)';

use Test::More;

use Text::MediaWiki::Parser qw(parse);

my @cases = (
    '',
    'abc',
    "'''Foo''' is a [[bar]] with {{a|template}}.",
    '{{foo|bar|baz=qux}}',
    '{{{arg|def}}}',
    '[[A|b]]',
    '[http://example.com Title]',
    'http://example.com/ free',
    '&nbsp;&#160;&#xA0;',
    '== Heading ==',
    '<!-- comment -->',
    '<ref name="x">body</ref>',
    '<nowiki>{{a}}</nowiki>',
    "<gallery>\nFile:a.png\n</gallery>",
    "<gallery attr=\"1\">\nFile:a.png\n</gallery>",
    "{| class=\"wikitable\"\n|-\n! h\n|-\n| c\n|}",
    "* item\n* item2",
    '----',
    ';term:def',
    "{{A|x=''}}\n''z''",
    '[[File:x.png|thumb|caption]]',
    "''''quoted''''",
    '{{!}}',
    'a || b',
    '&#x1F600; and &#999999999;',
    '<br>',
    '<br/>',
    '</br>',
    '{{a|{{b|c}}}}',
    '[[https://x/y|t]]',
    "{{A\n|b=c\n}}",
    '<br \>',
    '<gallery widths=250px heights=200px>\nFile:a.png|cap\n</gallery>',
    "<div class=\"a\" id='b' hidden>text</div>",
    'text with \\ backslash and "quotes"',
);

for my $case (@cases) {
    my $back = parse($case)->to_str;
    is($back, $case, 'round-trip: ' . ($case eq '' ? '(empty)' : $case))
        or diag("got: $back");
}

# Mixed, non-ASCII content must survive byte for byte.
my $unicode = "== Überschrift ==\n* naïve — “quoted” {{Vorlage|ä=ö}}\n";
is(parse($unicode)->to_str, $unicode, 'round-trip of non-ASCII text');

done_testing();
