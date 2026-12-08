#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 5;

use_ok('Data::Identifier');

my $identifier = Data::Identifier->new(sid => 1);

isa_ok($identifier, 'Data::Identifier');
is($identifier->icontext(default => undef), undef, 'icontext is undef');
is($identifier->displaycolour(default => undef), undef, 'displaycolour is undef');
is($identifier->description(default => undef), undef, 'description is undef');

exit 0;
