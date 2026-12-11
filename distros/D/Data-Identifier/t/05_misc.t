#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 6 + 5*4;

use_ok('Data::Identifier');
use_ok('URI');

my $identifier = Data::Identifier->new(sid => 1);

isa_ok($identifier, 'Data::Identifier');
is($identifier->icontext(default => undef), undef, 'icontext is undef');
is($identifier->displaycolour(default => undef), undef, 'displaycolour is undef');
is($identifier->description(default => undef), undef, 'description is undef');

foreach my $vector (
    ['urn:uuid:bd27669b-201e-51ed-9eb8-774ba7fef7ad'        => 'bd27669b-201e-51ed-9eb8-774ba7fef7ad'],
    ['urn:oid:2.25.251428671876916895421559754774160537517' => 'bd27669b-201e-51ed-9eb8-774ba7fef7ad'],
    ['http://www.wikidata.org/entity/Q1'                    => '8a46cc5e-5c8f-5ec3-b73f-37d3748e7a55'],
    ['https://www.wikidata.org/entity/Q1'                   => '8a46cc5e-5c8f-5ec3-b73f-37d3748e7a55'],
    ['urn:isbn:0451450523'                                  => '912de0d3-1d1d-5c0b-82fe-f3634536716f'],
) {
    $identifier = Data::Identifier->new(from => $vector->[0]);
    isa_ok($identifier, 'Data::Identifier');
    is($identifier->uuid, $vector->[1], 'UUID match');

    $identifier = Data::Identifier->new(from => URI->new($vector->[0]));
    isa_ok($identifier, 'Data::Identifier');
    is($identifier->uuid, $vector->[1], 'UUID match');
}

exit 0;
