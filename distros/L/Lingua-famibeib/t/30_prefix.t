#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 9;

use_ok('Lingua::famibeib::Prefix');

my $prefix = Lingua::famibeib::Prefix->new(string => 'ba');
# Lingua::famibeib::Modifier
isa_ok($prefix, 'Lingua::famibeib::Prefix');
is($prefix->as_string, 'ba', 'as_string');

ok($prefix->eq($prefix),     'Prefix equals (eq()) itself');
is($prefix->cmp($prefix), 0, 'Prefix equals (cmp()) itself');

# Data::Identifier::Interface::Simple
is($prefix->displayname, 'ba', 'displayname');
is($prefix->ise, 'd833ba0f-1713-57c2-8c26-18fccffb4054', 'ise');
my $di = $prefix->as('Data::Identifier');
isa_ok($di, 'Data::Identifier');
ok($di->eq('d833ba0f-1713-57c2-8c26-18fccffb4054'), 'correct Data::Identifier');


exit 0;
