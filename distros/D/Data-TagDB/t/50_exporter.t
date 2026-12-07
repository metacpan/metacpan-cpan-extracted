#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 7;

use_ok('Data::TagDB::Migration');

my $data = '';
open(my $fh, '>', \$data);
my $db = Data::TagDB::Migration->create_memory_database(include => 'Data::TagDB::WellKnown');
my $exporter = $db->exporter($fh);
my $tag = $db->tag_by_hint('uuid');

isa_ok($db, 'Data::TagDB');
isa_ok($exporter, 'Data::TagDB::Exporter');
isa_ok($tag, 'Data::TagDB::Tag');

$exporter->tag($tag);
$exporter = undef;
$fh->close;

ok($data =~ /^!!ValueFile 54bf8af4-b1d7-44da-af48-5278d11e8f32 e5da6a39-46d5-48a9-b174-5c26008e208e/, 'Correct magic');
ok($data =~ /\s8be115d2-dc2f-4a98-91e1-a6e3075cbc31\s/, 'tag included somehow');

$db->disconnect;
pass('Still alive');

exit 0;
