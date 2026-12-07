#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 3+4+5+4;

use_ok('Data::TagDB::Migration');
use_ok('Data::Identifier::Wellknown');
use_ok('Data::URIID');

{
    # Test without extra include
    my $db = Data::TagDB::Migration->create_memory_database;
    isa_ok($db, 'Data::TagDB');

    my $tag = $db->tag_by_id(uuid => '8be115d2-dc2f-4a98-91e1-a6e3075cbc31');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');

    $db->disconnect;
    pass('Still alive');
}

{
    # Test with extra include
    my $db = Data::TagDB::Migration->create_memory_database(include => 'Data::TagDB::WellKnown');
    isa_ok($db, 'Data::TagDB');

    my $tag = $db->tag_by_id(uuid => '8be115d2-dc2f-4a98-91e1-a6e3075cbc31');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');
    is(eval {$tag->displayname}, 'uuid',                                 'Got correct displayname');

    $db->disconnect;
    pass('Still alive');
}

{
    # Test with external extra includes
    my $db = Data::TagDB::Migration->create_memory_database(include => ['Data::Identifier', 'Data::Identifier::Wellknown', 'Data::URIID']);
    isa_ok($db, 'Data::TagDB');

    my $tag = $db->tag_by_id(uuid => '8be115d2-dc2f-4a98-91e1-a6e3075cbc31');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');

    $db->disconnect;
    pass('Still alive');
}

exit 0;
