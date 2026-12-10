#!/usr/bin/perl -w

# Tests tied (get-magic) map entries: replace() reads them once through a
# plain copy, replace_inplace() and compile_map() refuse them.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

use Char::Replace;

{
    package TiedEntry;
    sub TIESCALAR { my ( $c, $v ) = @_; bless { v => $v, n => 0 }, $c }
    sub FETCH     { my $s = shift; $s->{n}++; $s->{v} }
    sub STORE     { $_[0]{v} = $_[1] }
}

{
    note "replace: a tied entry is read through FETCH";
    my @map;
    my $obj = tie $map[ ord 'a' ], 'TiedEntry', 'AA';
    is Char::Replace::replace( "abca", \@map ), "AAbcAA", "tied PV entry expands";
    is $obj->{n}, 2, "FETCH called once per matching byte";

    my @iv;
    tie $iv[ ord 'a' ], 'TiedEntry', ord 'Z';
    is Char::Replace::replace( "abc", \@iv ), "Zbc", "tied IV entry";

    my @cb;
    tie $cb[ ord 'a' ], 'TiedEntry', sub { uc $_[0] };
    is Char::Replace::replace( "abc", \@cb ), "Abc", "tied entry holding a coderef";
}

{
    note "replace_inplace / compile_map refuse a tied entry";
    my @map;
    $map[ ord 'b' ] = 'B';
    tie $map[ ord 'a' ], 'TiedEntry', 'A';
    my $s = "abc";
    like dies { Char::Replace::replace_inplace( $s, \@map ) },
        qr/^replace_inplace: map entry for byte 97 is tied or magical/, "replace_inplace croaks";
    like dies { Char::Replace::compile_map( \@map ) },
        qr/^compile_map: map contains entries not eligible for compilation .*tied entries/, "compile_map croaks, naming tied entries";
    my $t = "bcd";
    is Char::Replace::replace_inplace( $t, \@map ), 1, "a tied entry no byte hits is left alone";
    is $t, "Bcd", "other entries applied";
}

my @cases = (
    [ 'replace: FETCH empties the map', <<'CODE', "Zbc\n" ],
package TS; sub TIESCALAR { bless {}, shift } sub FETCH { undef @$main::map; "Z" } sub STORE {}
package main;
use Char::Replace;
our $map = [ map { "x" } 0..255 ];
tie $map->[97], 'TS'; $map->[97] = "y";
print Char::Replace::replace("abc", $map), "\n";
CODE
    [ 'replace: FETCH grows the input', <<'CODE', "32 ZZZZ\n" ],
package TS; sub TIESCALAR { bless {}, shift } sub FETCH { $main::s .= "q" x 100000; "Z" }
package main;
use Char::Replace;
our $s = "a" x 32;
my @map; $map[98] = "BB"; tie $map[97], 'TS';
my $r = Char::Replace::replace($s, \@map);
print length($r), " ", substr($r, 0, 4), "\n";
CODE
    [ 'replace_inplace: FETCH would grow the input', <<'CODE', "died b\n" ],
package TS; sub TIESCALAR { bless {}, shift } sub FETCH { $main::s .= "q" x 100000; "Z" }
package main;
use Char::Replace;
our $s = "b" x 32;
my @map; $map[97] = "A"; $map[98] = "x";
tie $map[98], 'TS';
print eval { Char::Replace::replace_inplace($s, \@map); 1 } ? "ok" : "died", " ", substr($s, 0, 1), "\n";
CODE
);

for my $case (@cases) {
    my ( $label, $code, $expect ) = @$case;
    my ( $status, $out ) = run_child($code);
    is $status, 0,       "$label: child exits cleanly";
    is $out,    $expect, "$label: output";
}

done_testing;
