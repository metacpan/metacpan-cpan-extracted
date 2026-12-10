#!/usr/bin/perl -w

# Tests that every function taking a map refuses a tied map array: its
# FETCHSIZE and the array's own storage disagree.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

use Char::Replace;

{
    package TiedMap;
    require Tie::Array;
    our @ISA = ('Tie::StdArray');
}

my $err = qr/^Char::Replace: tied map is not supported/;

{
    tie my @map, 'TiedMap';
    @map = map { "x" } 0 .. 255;
    my $s = "abc";
    like dies { Char::Replace::replace( "abc", \@map ) },                 $err, "replace";
    like dies { Char::Replace::replace_inplace( $s, \@map ) },            $err, "replace_inplace";
    like dies { Char::Replace::replace_list( ["abc"], \@map ) },          $err, "replace_list";
    like dies { Char::Replace::replace_inplace_list( [$s], \@map ) },     $err, "replace_inplace_list";
    like dies { Char::Replace::compile_map( \@map ) },                    $err, "compile_map";
    is $s, "abc", "input left unchanged";
}

{
    note "FETCHSIZE larger than the real storage (child process)";
    my ( $status, $out ) = run_child(<<'CODE');
package TA; require Tie::Array; our @ISA = ('Tie::StdArray'); sub FETCHSIZE { 256 }
package main;
use Char::Replace;
my @map = ("p", "q", "r");
tie @map, 'TA';
print eval { Char::Replace::replace("abc", \@map); 1 } ? "no error\n" : $@;
CODE
    is $status, 0, "child exits cleanly";
    like $out, $err, "croaks before reading the map";
}

done_testing;
