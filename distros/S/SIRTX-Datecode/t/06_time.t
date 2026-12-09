#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 1 + 1*4;

use_ok('SIRTX::Datecode');

foreach my $vector (
    [iso8601 => '2026-12-01Z',          epoch_32ksec => 0],
    #[iso8601 => '2026-12-01T00:00:00Z', epoch_32ksec => 0],
    #[iso8601 => '2026-12-01T00:00:00Z'],
) {
    my $dc = SIRTX::Datecode->new(@{$vector});
    isa_ok($dc, 'SIRTX::Datecode');
    ok(defined($dc->iso8601), 'Vector has ISO-8601 date');
    ok(defined($dc->time), 'Vector has time');
    ok($dc->time =~ /^[0-9]{2}:[0-9]{2}:[0-9]{2}/, 'time has good format');
}

exit 0;
