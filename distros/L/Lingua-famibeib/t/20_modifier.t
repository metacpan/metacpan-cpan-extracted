#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 9;

use_ok('Lingua::famibeib::Modifier');

my $modifier = Lingua::famibeib::Modifier->new(string => 'ib');
# Lingua::famibeib::Modifier
isa_ok($modifier, 'Lingua::famibeib::Modifier');
is($modifier->as_string, 'ib', 'as_string');

ok($modifier->eq($modifier),     'Word equals (eq()) itself');
is($modifier->cmp($modifier), 0, 'Word equals (cmp()) itself');

# Data::Identifier::Interface::Simple
is($modifier->displayname, 'ib', 'displayname');
is($modifier->ise, 'f02a0013-bc7b-5a52-86c4-a124a9d44c9d', 'ise');
my $di = $modifier->as('Data::Identifier');
isa_ok($di, 'Data::Identifier');
ok($di->eq('f02a0013-bc7b-5a52-86c4-a124a9d44c9d'), 'correct Data::Identifier');


exit 0;
