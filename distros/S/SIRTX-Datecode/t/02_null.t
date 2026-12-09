#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 1 + 2*10;

use_ok('SIRTX::Datecode');

foreach my $dc (
    SIRTX::Datecode->null,
    SIRTX::Datecode->new(from => 'null'),
) {
    isa_ok($dc, 'SIRTX::Datecode');
    ok($dc->is_null);
    ok($dc->eq(undef), 'equal (eq()) undef');
    is($dc->cmp(undef), 0, 'equal (cmp()) undef');
    ok($dc->eq('null'), 'equal (eq()) "null"');
    is($dc->cmp('null'), 0, 'equal (cmp()) "null"');
    ok($dc->eq($dc), 'equal (eq()) itself');
    is($dc->cmp($dc), 0, 'equal (cmp()) itself');
    is($dc->datecode, 0, 'datecode is zero');
    is($dc->precision, 'null', 'precision is null');
}

exit 0;
