#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 16;

use_ok('Data::TagDB::Migration');

{
    # Test without extra include
    my $db = Data::TagDB::Migration->create_memory_database(include => 'Data::TagDB::WellKnown');
    my $factory = $db->factory;
    my $tag;

    isa_ok($db, 'Data::TagDB');
    isa_ok($factory, 'Data::TagDB::Factory');

    $tag = $factory->create_wikidata('Q146');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid}, '84775b18-1659-5e7e-bd2b-4b743459ba1a', 'Got correct UUID: wikidata_identifier Q146');

    $tag = $factory->create_integer(5);
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid}, 'f8e4e75b-2a00-572d-ad5d-763b1e0f4447', 'Got correct UUID: create_integer 5');

    $tag = $factory->create_character(0x0020);
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid}, 'b2d736a2-b08e-5c40-b7c9-3323fe96f512', 'Got correct UUID: create_character 0x0020');

    $tag = $factory->create_colour('#c0c0c0');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid}, '4bafd4e8-ab67-5422-8b32-b77e7ffdd1fa', 'Got correct UUID: create_colour #c0c0c0');

    $tag = $factory->create_date('1926-04-21Z');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid}, '2982882b-25c8-5e6c-b490-0561c6961136', 'Got correct UUID: create_date 1926-04-21Z');

    $tag = $factory->create_language('de');
    isa_ok($tag, 'Data::TagDB::Tag');
    is(eval {$tag->uuid}, '6895ad9b-2ba6-5933-8455-968aa781a88b', 'Got correct UUID: create_language de');

    $db->disconnect;
    pass('Still alive');
}

exit 0;
