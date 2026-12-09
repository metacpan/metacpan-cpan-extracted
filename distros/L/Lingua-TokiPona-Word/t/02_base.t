#!/usr/bin/perl -w

use strict;
use warnings;
use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 27;

use_ok('Lingua::TokiPona::Word');
use_ok('Data::Identifier::Interface::Subobjects');

my $word = Lingua::TokiPona::Word->new(string => 'pona');
my $v;

isa_ok($word, 'Lingua::TokiPona::Word');
isa_ok($word, 'Lingua::Generic::Interface::Word');
is($word->as_string, 'pona', 'as_string');
is($word->displayname, 'pona', 'displayname');
is($word->ucsur, 0xF1954, 'ucsur');
isa_ok($word->ucsur(as => 'Data::Identifier'), 'Data::Identifier', 'ucsur(as => Data::Identifier)');
is($word->register, $word, 'register');
is($word->stem, $word, 'stem');

is($word->ise, '1dcb021f-88a4-5c91-abe7-40379feb3312', 'ise');
is($word->as('Lingua::TokiPona::Word'), $word, 'as(Lingua::TokiPona::Word) is itself');

$v = $word->as('Data::Identifier');
isa_ok($v, 'Data::Identifier');
is($v->uuid, '1dcb021f-88a4-5c91-abe7-40379feb3312', 'as(Data::Identifier) uuid');

$v = $word->as('Data::Identifier', so => Data::Identifier::Interface::Subobjects->so_new);
isa_ok($v, 'Data::Identifier');
is($v->uuid, '1dcb021f-88a4-5c91-abe7-40379feb3312', 'as(Data::Identifier, so => ...) uuid');

$v = $word->has_type;
isa_ok($v, 'Data::Identifier');
is($v->uuid, 'baf7bee1-0889-4a84-afc2-4904857d0571', 'has_type uuid');

$v = $word->natural_language;
isa_ok($v, 'Data::Identifier');
is($v->uuid, 'f21986c8-baa1-5b7e-b357-2a76285c4778', 'natural_language uuid');

{
    my @concepts = $word->concepts;
    is(scalar(@concepts), 0, 'concepts');
}

$v = Lingua::TokiPona::Word->new(from => 'pona');
isa_ok($word, 'Lingua::TokiPona::Word');
ok($v->eq($word), 'eq($word)');

$v = Lingua::TokiPona::Word->new(from => $word);
isa_ok($word, 'Lingua::TokiPona::Word');
ok($v->eq($word), 'eq($word)');

$v = Lingua::TokiPona::Word->new(from => Data::Identifier->new(uuid => '1dcb021f-88a4-5c91-abe7-40379feb3312'));
isa_ok($word, 'Lingua::TokiPona::Word');
ok($v->eq($word), 'eq($word)');

exit 0;
