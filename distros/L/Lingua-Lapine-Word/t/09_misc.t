#!/usr/bin/perl -w

use strict;
use warnings;
use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 14;

use_ok('Lingua::Lapine::Word');
use_ok('Data::Identifier');

my $word = Lingua::Lapine::Word->new(string => 'Frith');
isa_ok($word, 'Lingua::Lapine::Word');
isa_ok($word, 'Lingua::Generic::Interface::Word');
is($word->as_string, 'Frith', 'as_string');
is($word->displayname, 'Frith', 'displayname');
is($word->stem, $word, 'stem of Frith');

my $natural_language = $word->natural_language;
isa_ok($natural_language, 'Data::Identifier');
is($natural_language->uuid, '8ca63437-1b1e-4a85-8512-02ba5c15a412', 'correct natural language');

{
    my $x = Lingua::Lapine::Word->new(from => $word);
    is($x, $word, 'new(from) returns itself');
}

# Normalisation:
$word = Lingua::Lapine::Word->new(string => 'inle');
isa_ok($word, 'Lingua::Lapine::Word');
is($word->as_string, "Inl\N{LATIN SMALL LETTER E WITH ACUTE}", 'as_string');

# Data::Identifier::Interface::Known
ok(scalar(Lingua::Lapine::Word->known('word')) > 1, 'known(word)');
ok(scalar(Lingua::Lapine::Word->known(':all')) > 1, 'known(:all)');

exit 0;
