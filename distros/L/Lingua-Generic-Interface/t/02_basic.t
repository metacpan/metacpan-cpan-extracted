#!/usr/bin/perl -w

use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 22;

use_ok('Lingua::Generic::Interface');

my $word = Lingua::Generic::Interface->new_word(de => 'Haus');
my $v;

isa_ok($word, 'Lingua::Generic::Interface::Word');
is($word->as_string, 'Haus', 'as_string');
is($word->displayname, 'Haus', 'displayname');
ok($word->eq($word), 'equals (eq()) itself');
is($word->cmp($word), 0, 'equals (cmp()) itself');
$v = $word->natural_language;
isa_ok($v, 'Data::Identifier');
is($v->uuid, '6895ad9b-2ba6-5933-8455-968aa781a88b', 'natural_language uuid match');

my $fragment = Lingua::Generic::Interface->new_fragment(undef, [$word]);
isa_ok($fragment, 'Lingua::Generic::Interface::Fragment');
$v = $fragment->natural_language;
isa_ok($v, 'Data::Identifier');
is($v->uuid, '6895ad9b-2ba6-5933-8455-968aa781a88b', 'natural_language uuid match');
is(($fragment->words)[0], $word, 'Word match');

my $modifier = Lingua::Generic::Interface->new_modifier(de => '-en');
isa_ok($modifier, 'Lingua::Generic::Interface::Modifier');
is($modifier->displayname, '-en', 'displayname');
$v = $fragment->natural_language;
isa_ok($v, 'Data::Identifier');
is($v->uuid, '6895ad9b-2ba6-5933-8455-968aa781a88b', 'natural_language uuid match');

# special cases:
$word = Lingua::Generic::Interface->new_word(tok => 'pona');
isa_ok($word, 'Lingua::Generic::Interface::Word');
$v = $word->natural_language;
isa_ok($v, 'Data::Identifier');
is($v->uuid, 'f21986c8-baa1-5b7e-b357-2a76285c4778', 'natural_language uuid match');

$word = Lingua::Generic::Interface->new_word(Data::Identifier->new(uuid => '1d668738-8aef-4cb4-a4ed-9368e872a93f') => 'baba');
isa_ok($word, 'Lingua::Generic::Interface::Word');
$v = $word->natural_language;
isa_ok($v, 'Data::Identifier');
is($v->uuid, '1d668738-8aef-4cb4-a4ed-9368e872a93f', 'natural_language uuid match');

exit 0;
