#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use XS::Logger;

my @bad = (
    [ { color => 'yes' },     qr{^invalid color option value} ],
    [ { level => 'high' },    qr{^invalid log level} ],
    [ { quiet => 'no' },      qr{^invalid quiet value} ],
    [ { path  => [] },        qr{^invalid logfile path: must be a string} ],
    [ { path  => 'x' x 300 }, qr{^file path too long} ],
);

foreach my $case (@bad) {
    my ( $opts, $expect ) = @$case;
    ok !eval { XS::Logger->new($opts); 1 }, 'invalid option croaks';
    like $@, $expect, 'with the option error';
}

sub rss_kb {
    my $out = `ps -o rss= -p $$ 2>/dev/null`;
    return unless defined $out;
    my ($rss) = $out =~ /([0-9]+)/;
    return $rss;
}

SKIP: {
    skip 'AddressSanitizer keeps freed memory in quarantine', 1 if $ENV{ASAN_OPTIONS};
    my $before = rss_kb() or skip 'ps -o rss unavailable', 1;
    eval { XS::Logger->new( { quiet => 1, path => 'x' x 300 } ) } for 1 .. 200_000;
    my $grown = rss_kb() - $before;
    # a leaked struct per call would be ~50 MB over 200_000 calls
    cmp_ok $grown, '<', 20_000, "a croaking new() frees what it allocated (rss grew ${grown} KB)";
}

done_testing;
