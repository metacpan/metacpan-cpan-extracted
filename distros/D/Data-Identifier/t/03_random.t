#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 1 + 4*9 + 4;

use_ok('Data::Identifier');

foreach my $type (undef, 'uuid', 'ise', Data::Identifier->new(sid => 2)) {
    my $identifier = Data::Identifier->random(sources => ['_null'], type => $type);

    isa_ok($identifier, 'Data::Identifier');
    is($identifier->type->uuid, '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'type uuid');
    is($identifier->type->sid, 2, 'type sid');
    is($identifier->type->displayname, 'uuid', 'type name');
    is($identifier->uuid, '00000000-0000-0000-0000-000000000000', 'uuid');
    is($identifier->uri,  'urn:uuid:00000000-0000-0000-0000-000000000000', 'uri');
    is($identifier->uri(style => 'uriid'),  'https://uriid.org/uuid/00000000-0000-0000-0000-000000000000', 'uri style uriid');
    is($identifier->ise,  '00000000-0000-0000-0000-000000000000', 'ise');
    is($identifier->sid,  0, 'sid');
}

foreach my $sources (
    [],
    ['Data::Identifier::_INVALID'],
    [undef],
    ['Data::Identifier'], # real module but unsupported source
) {
    my $identifier = eval {Data::Identifier->random(sources => $sources)};
    ok(!defined($identifier) && !!$@, 'Generation with invalid source failed');
}

exit 0;
