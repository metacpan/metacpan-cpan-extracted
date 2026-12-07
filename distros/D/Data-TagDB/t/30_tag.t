#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 17;

use_ok('Data::TagDB::Migration');

{
    # Test without extra include
    my $db = Data::TagDB::Migration->create_memory_database(include => 'Data::TagDB::WellKnown');
    my $tag;

    isa_ok($db, 'Data::TagDB');

    $tag = $db->tag_by_hint('uuid');
    isa_ok($tag, 'Data::TagDB::Tag');
    is($tag->uuid, '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');
    is($tag->ise,  '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct ISE');
    is($tag->uri,  'urn:uuid:8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct URI');
    is($tag->oid,  '2.25.185931400843933321174392841337080429617', 'Got correct OID');
    is($tag->sid,  2, 'Got correct SID');

    is($tag->displayname, 'uuid', 'Get correct displayname');
    is($tag->displaycolour(default => undef), undef, 'Get correct displaycolour');
    is($tag->icontext(default => undef), undef, 'Get correct icontext');
    is($tag->description(default => undef), undef, 'Get correct description');

    ok(!$tag->has_role(any => $tag), 'Does not have itself as a role (any, scalar)');
    ok(!$tag->has_role(all => $tag), 'Does not have itself as a role (all, scalar)');
    ok(!$tag->has_role(any => [$tag]), 'Does not have itself as a role (any, list)');
    ok(!$tag->has_role(all => [$tag]), 'Does not have itself as a role (all, list)');

    $db->disconnect;
    pass('Still alive');
}

exit 0;
