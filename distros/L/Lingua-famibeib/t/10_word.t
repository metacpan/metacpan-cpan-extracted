#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 16;

use_ok('Lingua::famibeib::Word');

my $word = Lingua::famibeib::Word->new(string => 'baba');
# Lingua::famibeib::Word
isa_ok($word, 'Lingua::famibeib::Word');
is($word->as_string, 'baba', 'as_string');
is($word->stem, $word, 'stem');
ok(!$word->is_verb, 'not verb');
ok(!$word->is_application, 'not application');
ok(!$word->is_negative, 'not negative');
isa_ok($word->prefix, 'Lingua::famibeib::Prefix');

ok($word->eq($word),     'Word equals (eq()) itself');
is($word->cmp($word), 0, 'Word equals (cmp()) itself');

my $natural_language = $word->natural_language;
isa_ok($natural_language, 'Data::Identifier');
ok($natural_language->eq('1d668738-8aef-4cb4-a4ed-9368e872a93f'), 'Correct language');

# Data::Identifier::Interface::Simple
is($word->displayname, 'baba', 'displayname');
is($word->ise, '9d2bd9af-3752-5be7-936a-50d985ee2d14', 'ise');
my $di = $word->as('Data::Identifier');
isa_ok($di, 'Data::Identifier');
ok($di->eq('9d2bd9af-3752-5be7-936a-50d985ee2d14'), 'correct Data::Identifier');


exit 0;
