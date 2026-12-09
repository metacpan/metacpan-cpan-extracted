#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 27;

use_ok('DateTime');
use_ok('SIRTX::Datecode');
use_ok('Data::Identifier::Interface::Subobjects');

my $dc = SIRTX::Datecode->new(iso8601 => '2000Z');
isa_ok($dc, 'SIRTX::Datecode');
is($dc->year, 2000, 'year');
is($dc->month(default => 99), 99, 'month');
is($dc->day(default => 99), 99, 'day');

my $so = Data::Identifier::Interface::Subobjects->so_new;
isa_ok($so, 'Data::Identifier::Interface::Subobjects');
my $di = $dc->as('Data::Identifier', so => $so);
isa_ok($di, 'Data::Identifier');
is($di->uuid, 'c3ff1e70-1cc1-53cc-878d-2fff5770ee0c', 'di uuid match');
is($dc->ise, 'c3ff1e70-1cc1-53cc-878d-2fff5770ee0c', 'dc ise match');

my $dt = DateTime->new(
    year => 2026,
    month => 12,
    day => 1,
);

$dc = SIRTX::Datecode->new(from => $dt);
isa_ok($dc, 'SIRTX::Datecode');
is($dc->year, 2026, 'year');
is($dc->month, 12, 'month');
is($dc->day, 1, 'day');

$dc = SIRTX::Datecode->new(epoch => 3723, epoch_32ksec => 0);
isa_ok($dc, 'SIRTX::Datecode');
is($dc->year, 1970, 'year');
is($dc->month, 1, 'month');
ok($dc->iso8601 =~ /^1970-01/, 'match iso8601');
ok($dc->time =~ /^01:02:03/, 'match time');

$dc = SIRTX::Datecode->new(datecode => 0xFFFF+1);
isa_ok($dc, 'SIRTX::Datecode');
is($dc->datecode, 0xFFFF+1, 'datecode');
my $v = eval {$dc->assert_16bit};
ok(!defined($v) && $@ =~ /range/i, 'assert_16bit outside range');

package SIRTX::Datecode::_TEST_PROVIDER {
    sub new { bless [] }
    sub epoch { 1796083200 }
}

my $source = SIRTX::Datecode::_TEST_PROVIDER->new;

$dc = SIRTX::Datecode->new(from => $source);
isa_ok($dc, 'SIRTX::Datecode');
is($dc->year, 2026, 'year');
is($dc->month, 12, 'month');
is($dc->day, 1, 'day');

exit 0;
