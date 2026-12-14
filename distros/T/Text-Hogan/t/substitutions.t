#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use Test::Warnings;

use Text::Hogan::Compiler;

my $compiler = Text::Hogan::Compiler->new;

my %partials = (
    layout => '<h1>{{$title}}Default title{{/title}}</h1>{{$body}}Default body{{/body}}',
    p      => 'P[{{$x}}def{{/x}}]',
);

my @cases = (
    [ 'Hello {{$name}}World{{/name}}!',                         'Hello World!',                       'block renders its default content' ],
    [ 'a{{$x}}X{{/x}}b{{$y}}Y{{/y}}c',                          'aXbYc',                              'text between and after blocks is kept' ],
    [ '{{$x}}x is {{v}}{{/x}}',                                 'x is 42',                            'variable inside a block' ],
    [ '{{<layout}}{{/layout}}',                                 '<h1>Default title</h1>Default body', 'parent defaults' ],
    [ '{{<layout}}{{$title}}Mine{{/title}}{{/layout}}',         '<h1>Mine</h1>Default body',          'override one block' ],
    [ 'pre {{$x}}top{{/x}} {{<p}}{{$x}}over{{/x}}{{/p}} post', 'pre top P[over] post',               'top-level block and override in one template' ],
);

for my $case (@cases) {
    my ($text, $expected, $name) = @$case;
    is $compiler->compile($text)->render({ v => 42 }, \%partials), $expected, $name;
}

my $code = $compiler->compile('a{{$x}}X{{/x}}b', { as_string => 1 });
my $template = eval $code;
is ref($template), 'HASH', 'as_string output compiles'
    or diag($@);

done_testing;
