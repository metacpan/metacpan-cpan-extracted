#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 13;

use_ok('Data::Identifier');

{
    my $identifier = Data::Identifier->new(wd => 'Q1');
    my $check = Data::Identifier->new(uuid => '8a46cc5e-5c8f-5ec3-b73f-37d3748e7a55');

    isa_ok($identifier, 'Data::Identifier');
    isa_ok($check, 'Data::Identifier');
    ok($identifier != $check, 'Non idenical');

    # identifier first:
    ok($identifier->eq($identifier), 'identifier equal to itself');
    ok($identifier->eq($check), 'identifier equal to check');
    is($identifier->cmp($identifier), 0, 'identifier compares as zero to itself');
    is($identifier->cmp($check), 0, 'identifier compares as zero to check');

    # check first:
    ok($check->eq($identifier), 'check equal to identifier');
    ok($check->eq($check), 'check equal to itself');
    is($check->cmp($identifier), 0, 'check compares as zero to identifier');
    is($check->cmp($check), 0, 'check compares as zero to itself');
}

{
    my @identifiers = map {Data::Identifier->new(wd => $_)} qw(Q1 Q2 Q11 Q22 Q500 Q300 Q200 Q100);
    my @sorted = sort {$a->cmp($b)} @identifiers;
    my $ordered = join(' ', map {$_->id} @sorted);

    is($ordered, 'Q1 Q2 Q11 Q22 Q100 Q200 Q300 Q500', 'ordered correctly');
}

exit 0;
