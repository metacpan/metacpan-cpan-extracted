#!/usr/bin/perl -w

# Tests that replace() follows the map array when a callback empties,
# frees or reallocates it while the call is running.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

my @cases = (
    [ 'callback undefs the map', <<'CODE', "Zb" . ( "ab" x 49 ) . "\n" ],
use Char::Replace;
my $map = [ map { "x" } 0..255 ]; $map->[97] = sub { undef @$map; "Z" };
print Char::Replace::replace("ab" x 50, $map), "\n";
CODE
    [ 'callback drops the last reference to the map', <<'CODE', ( "ZB" x 50 ) . "\n" ],
use Char::Replace;
my %h; $h{m} = [ (undef) x 97, sub { delete $h{m}; "Z" }, "B" ];
print Char::Replace::replace("ab" x 50, $h{m}), "\n";
CODE
    [ 'callback reassigns a larger map', <<'CODE', "100 ZBZB\n" ],
use Char::Replace;
my $map; $map = [ (undef) x 97, sub { @$map = ((undef) x 97, @$map[97,98], (1) x 100000); "Z" }, "B" ];
my $r = Char::Replace::replace("ab" x 50, $map);
print length($r), " ", substr($r, 0, 4), "\n";
CODE
    [ 'callback empties the map mid-scan', <<'CODE', "X<<" . ( "a" x 50 ) . "\n" ],
use Char::Replace;
my $map = []; $map->[ord 'a'] = 'AA';
$map->[ord '<'] = sub { @$map = (); undef @$map; 'X' };
print Char::Replace::replace(('<' x 3) . ('a' x 50), $map), "\n";
CODE
);

for my $case (@cases) {
    my ( $label, $code, $expect ) = @$case;
    my ( $status, $out ) = run_child($code);
    is $status, 0,       "$label: child exits cleanly";
    is $out,    $expect, "$label: output follows the current map";
}

done_testing;
