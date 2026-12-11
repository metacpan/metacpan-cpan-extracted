#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 4 + 6*3 + 2 + 7 + 5 + 7 + 5;

use_ok('Math::BigInt');
use_ok('Data::Identifier');
use_ok('Data::Identifier::Cloudlet');
use_ok('Data::Identifier::Interface::Subobjects');

my $cl;

$cl = Data::Identifier::Cloudlet->new(root => Data::Identifier->new(sid => 1));
isa_ok($cl, 'Data::Identifier::Cloudlet');
is(scalar($cl->roots), 1, 'Number of root tags');
is(scalar($cl->entries), 1, 'Number of entry tags');

$cl = Data::Identifier::Cloudlet->new(root => Math::BigInt->bone);
isa_ok($cl, 'Data::Identifier::Cloudlet');
is(scalar($cl->roots), 1, 'Number of root tags');
is(scalar($cl->entries), 1, 'Number of entry tags');

$cl = Data::Identifier::Cloudlet->new(root => Data::Identifier->new(sid => 1), so => Data::Identifier::Interface::Subobjects->so_new);
isa_ok($cl, 'Data::Identifier::Cloudlet');
is(scalar($cl->roots), 1, 'Number of root tags');
is(scalar($cl->entries), 1, 'Number of entry tags');

$cl = Data::Identifier::Cloudlet->new(root => Data::Identifier->new(sid => 1), entry => Data::Identifier->new(sid => 2));
isa_ok($cl, 'Data::Identifier::Cloudlet');
is(scalar($cl->roots), 1, 'Number of root tags');
is(scalar($cl->entries), 2, 'Number of entry tags');

$cl = Data::Identifier::Cloudlet->new(root => Data::Identifier->new(sid => 1), entry => Data::Identifier->new(sid => 1));
isa_ok($cl, 'Data::Identifier::Cloudlet');
is(scalar($cl->roots), 1, 'Number of root tags');
is(scalar($cl->entries), 1, 'Number of entry tags');

$cl = Data::Identifier::Cloudlet->new(root => [Data::Identifier->new(sid => 1), Data::Identifier->new(sid => 2)]);
isa_ok($cl, 'Data::Identifier::Cloudlet');
is(scalar($cl->roots), 2, 'Number of root tags');
is(scalar($cl->entries), 2, 'Number of entry tags');

is(scalar(grep {$_->isa('Data::Identifier')} $cl->roots(as => 'Data::Identifier')), 2, 'Number of root tags as Data::Identifier');
is(scalar(grep {$_->isa('Data::Identifier')} $cl->entries(as => 'Data::Identifier')), 2, 'Number of entry tags as Data::Identifier');

$cl = Data::Identifier::Cloudlet->new(root => Data::Identifier->new(sid => 1), entry => Data::Identifier->new(sid => 2));
isa_ok($cl, 'Data::Identifier::Cloudlet');
ok( $cl->is_root( Data::Identifier->new(sid => 1)), 'Is root positive');
ok(!$cl->is_root( Data::Identifier->new(sid => 2)), 'Is root negative');
ok(!$cl->is_root( Data::Identifier->new(sid => 3)), 'Is root negative');
ok( $cl->is_entry(Data::Identifier->new(sid => 1)), 'Is is entry positive');
ok( $cl->is_entry(Data::Identifier->new(sid => 2)), 'Is is entry positive');
ok(!$cl->is_entry(Data::Identifier->new(sid => 3)), 'Is is entry negative');

$cl = Data::Identifier::Cloudlet->new(root => []);
isa_ok($cl, 'Data::Identifier::Cloudlet');
ok(!$cl->is_root( Data::Identifier->new(sid => 1)), 'Is root negative');
ok(!$cl->is_entry(Data::Identifier->new(sid => 1)), 'Is is entry negative');
$cl->add_entry(Data::Identifier->new(sid => 1));
ok(!$cl->is_root( Data::Identifier->new(sid => 1)), 'Is root negative');
ok( $cl->is_entry(Data::Identifier->new(sid => 1)), 'Is is entry positive');

{
    my $x;

    $x = $cl->as('Data::Identifier::Cloudlet');
    isa_ok($x, 'Data::Identifier::Cloudlet');
    $x = $cl->as('raw', rawtype => 'Data::Identifier::Cloudlet');
    isa_ok($x, 'Data::Identifier::Cloudlet');
    $x = Data::Identifier::Cloudlet->new(from => $cl);
    isa_ok($x, 'Data::Identifier::Cloudlet');

    $x = eval { $cl->as('Bad::Package') };
    ok(!defined($x) && !!$@, 'as(Bad::Package) dies');

    $x = eval { Data::Identifier::Cloudlet->new(from => $cl, roots => []) };
    ok(!defined($x) && !!$@, 'new(from, roots) dies');

    $x = eval { Data::Identifier::Cloudlet->new(from => $cl, entries => []) };
    ok(!defined($x) && !!$@, 'new(from, entries) dies');

    $x = eval { Data::Identifier::Cloudlet->new(from => $cl, roots => [], entries => []) };
    ok(!defined($x) && !!$@, 'new(from, roots, entries) dies');
}

{
    my $list = [Data::Identifier->new(sid => 1)];
    $cl = Data::Identifier::Cloudlet::as($list, 'Data::Identifier::Cloudlet');
    isa_ok($cl, 'Data::Identifier::Cloudlet');
    ok( $cl->is_root( Data::Identifier->new(sid => 1)), 'Is root positive');
    ok(!$cl->is_root( Data::Identifier->new(sid => 2)), 'Is root negative');
    ok( $cl->is_entry(Data::Identifier->new(sid => 1)), 'Is is entry positive');
    ok(!$cl->is_entry(Data::Identifier->new(sid => 2)), 'Is is entry negative');
}

exit 0;
