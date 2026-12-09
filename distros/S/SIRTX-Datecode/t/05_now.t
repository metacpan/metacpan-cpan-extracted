#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 1 + 2*8 + 2;

use_ok('SIRTX::Datecode');

foreach my $dc (
    SIRTX::Datecode->now,
    SIRTX::Datecode->new(from => 'now'),
) {
    isa_ok($dc, 'SIRTX::Datecode');
    ok(!$dc->is_null);
    ok($dc->is_utc);
    ok(!$dc->eq(undef), 'equal (eq()) undef');
    ok($dc->eq($dc), 'equal (eq()) itself');
    is($dc->cmp($dc), 0, 'equal (cmp()) itself');
    ok($dc->datecode > 38727, 'datecode is > 38727'); # 2026-12-01Z
    ok(defined($dc->iso8601), 'now has a ISO-8601 date');
}

SKIP: {
    require Time::HiRes;
    my $clock = eval {Time::HiRes::CLOCK_REALTIME()} // eval {Time::HiRes::CLOCK_REALTIME_COARSE()} // eval {Time::HiRes::CLOCK_REALTIME_FAST()} // eval {Time::HiRes::CLOCK_REALTIME_PRECISE()};
    skip 'No clock available', 2 unless defined $clock;
    my $dc = SIRTX::Datecode->now($clock);
    isa_ok($dc, 'SIRTX::Datecode');
    ok($dc->is_utc, 'is_utc');
}

exit 0;
