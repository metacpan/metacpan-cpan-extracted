#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 24;

use_ok('Data::TagDB::Migration');
use_ok('Data::Identifier');

{
    # Test without extra include
    my $db = Data::TagDB::Migration->create_memory_database(include => 'Data::TagDB::WellKnown');
    my $tag;

    isa_ok($db, 'Data::TagDB');

    $tag = $db->tag_by_id(uuid => '8be115d2-dc2f-4a98-91e1-a6e3075cbc31');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');

    $tag = $db->tag_by_id(Data::Identifier->new(uuid => '8be115d2-dc2f-4a98-91e1-a6e3075cbc31'));
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');

    $tag = $db->tag_by_hint('uuid');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');

    foreach my $spec (
        ['8be115d2-dc2f-4a98-91e1-a6e3075cbc31', style => 'ise'],
        ['8be115d2-dc2f-4a98-91e1-a6e3075cbc31', style => 'tagpool'],
        ['uuid', style => 'tagpool'],
        ['uuid', style => 'sirtx'],
        ['uuid:8be115d2-dc2f-4a98-91e1-a6e3075cbc31', style => 'sirtx'],
        ['[uuid:8be115d2-dc2f-4a98-91e1-a6e3075cbc31]', style => 'sirtx'],
        ['sid:2', style => 'sirtx'],
        #['sni:119', style => 'sirtx'],
    ) {
        $tag = $db->tag_by_specification(@{$spec});
        isa_ok($tag, 'Data::TagDB::Tag');
        is(eval {$tag->uuid},        '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'Got correct UUID');
    }

    $db->disconnect;
    pass('Still alive');
}

exit 0;
