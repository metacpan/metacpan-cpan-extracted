#!/usr/bin/perl -w

use strict;
use warnings;
use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 7;

use_ok('Lingua::TokiPona::Word');

isa_ok('Lingua::TokiPona::Word', 'Data::Identifier::Interface::Known');

ok(scalar(Lingua::TokiPona::Word->known(':all')) > 1, 'known(:all)');
ok(scalar(Lingua::TokiPona::Word->known('word')) > 1, 'known(word)');
ok(scalar(Lingua::TokiPona::Word->known('words')) > 1, 'known(words) (deprecated)');
ok(scalar(Lingua::TokiPona::Word->known('stopword')) > 1, 'known(stopword)');
my @v = eval {Lingua::TokiPona::Word->known('bad-class')};
ok(scalar(@v) == 0 && !!$@, 'bad-class dies');

exit 0;
