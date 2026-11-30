use strict;
use warnings;
use utf8;
use open ':std', ':encoding(UTF-8)';

use Test::More;

use Text::MediaWiki::Parser qw(parse);

is(parse("'''Foo'''")->strip_code, 'Foo', 'bold is stripped');
is(parse("''Foo''")->strip_code, 'Foo', 'italics are stripped');
is(parse('{{a}}')->strip_code, '', 'templates are removed');
is(parse('{{a|b}}')->strip_code, '', 'templates with parameters are removed');
is(parse('[[A|b]]')->strip_code, 'b', 'wikilinks keep their text');
is(parse('[[A]]')->strip_code, 'A', 'wikilinks without text keep the title');
is(parse('[http://example.com t]')->strip_code, 't', 'bracketed links keep the title');
is(parse('http://example.com')->strip_code, 'http://example.com', 'bare links are kept');
is(parse('&Sigma;')->strip_code, "\x{3A3}", 'entities are normalised');
is(parse('&Sigma;')->strip_code(normalize => 0), '&Sigma;', 'normalisation can be disabled');
is(parse('== h ==')->strip_code, ' h ', 'headings keep their title');
is(parse('<!-- x -->y')->strip_code, 'y', 'comments are removed');
is(parse('<ref>x</ref>')->strip_code, 'x', 'tags keep their contents');
is(parse('<math>x</math>y')->strip_code, 'y', 'invisible tags are removed');
is(parse("a\n\n\n\nb")->strip_code, "a\n\nb", 'runs of newlines collapse');

my @templates = parse('{{a|b=c}}{{d}}')->filter_templates;
is(scalar @templates, 2, 'filter_templates finds every template');
is($templates[0]->name->to_str, 'a', 'template name is navigable');

my $params = $templates[0]->params;
is(scalar @$params, 1, 'template parameters are collected');
is($params->[0]->value->to_str, 'c', 'parameter value is navigable');
is($params->[0]->name->to_str, 'b', 'parameter name is navigable');

my @nested = parse('{{a|{{b}}}}')->filter_templates;
is(scalar @nested, 2, 'nested templates are found recursively');
is($nested[1]->name->to_str, 'b', 'inner template comes second');

my @tags = parse('<b>x</b>')->filter_tags;
is_deeply(
    [ map { $_->to_str } @tags ],
    ['<b>x</b>'],
    'filter_tags finds HTML tags'
);

done_testing();
