#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 23;

use_ok('Data::TagDB::Migration');
use_ok('Data::TagDB::Iterator');

my $db = Data::TagDB::Migration->create_memory_database;

{
    my $iter = Data::TagDB::Iterator->from_array([1, 2, 3], db => $db);
    isa_ok($iter, 'Data::TagDB::Iterator');

    is($iter->next, 1, 'Get first');
    is($iter->next, 2, 'Get second');
    is($iter->next, 3, 'Get third');
    $iter->none;
    $iter->finish;
    pass('Still alive');
}

{
    my $iter = Data::TagDB::Iterator->from_array([1, 2, 3], db => $db);
    isa_ok($iter, 'Data::TagDB::Iterator');

    is($iter->one, 1, 'Get first');
    pass('Still alive');
}

{
    my $iter = Data::TagDB::Iterator->from_array([1, 2, 3], db => $db);
    isa_ok($iter, 'Data::TagDB::Iterator');

    is(scalar($iter->collect), 3, 'collect all');
    $iter->finish;
    pass('Still alive');
}

{
    my $iter = Data::TagDB::Iterator->from_array([1, 2, 3], db => $db);
    my $sum = 0;
    isa_ok($iter, 'Data::TagDB::Iterator');

    $iter->foreach(sub { $sum += $_[0] });
    is($sum, 6, 'foreach worked');
    pass('Still alive');
}

{
    my $iter = Data::TagDB::Iterator->from_array([1, 2, 3], db => $db);
    isa_ok($iter, 'Data::TagDB::Iterator');

    $iter = $iter->map(sub { $_[0] + 1 });
    isa_ok($iter, 'Data::TagDB::Iterator');

    is($iter->next, 2, 'Get first');
    is($iter->next, 3, 'Get second');
    is($iter->next, 4, 'Get third');
    $iter->none;
    $iter->finish;
    pass('Still alive');
}

$db->disconnect;
pass('Still alive');

exit 0;
