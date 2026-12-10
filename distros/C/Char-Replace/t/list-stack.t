#!/usr/bin/perl -w

# Tests that the list functions keep their results when the map runs Perl code
# (coderef callbacks, tied elements) that uses or grows the Perl stack.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

use Char::Replace;

{
    note "replace_list: callback results are not clobbered";
    my $map = [];
    $map->[ ord '<' ] = sub { '[' . $_[0] . ']' };
    my @r = Char::Replace::replace_list( [ map { "<$_" } 1 .. 6 ], $map );
    is \@r, [ map { "[<]$_" } 1 .. 6 ], "every element keeps its own result";
}

{
    note "replace_list: callback that grows the stack (child process)";
    my ( $status, $out ) = run_child(<<'CODE');
use Char::Replace;
sub big { return (1) x 50000 }
my $map = []; $map->[ord '<'] = sub { my @x = big(); scalar(@x) ? 'L' : '' };
my @r = Char::Replace::replace_list([ map { "<$_" } 1..50 ], $map);
print scalar(@r), " $r[0] $r[49]\n";
CODE
    is $status, 0, "child exits cleanly";
    is $out, "50 L1 L50\n", "results intact after the stack is reallocated";
}

{
    note "replace_list: callback drops the last reference to the input array";
    my %h = ( list => [ "a1", "a2", "a3" ] );
    my $map = [];
    $map->[ ord 'a' ] = sub { delete $h{list}; 'A' };
    my @r = Char::Replace::replace_list( $h{list}, $map );
    is \@r, [ "A1", "A2", "A3" ], "input array kept alive for the whole call";
}

{
    note "trim_list / replace_inplace_list: tied elements run FETCH";
    package TiedStr;
    sub TIESCALAR { my ( $c, $v ) = @_; bless \$v, $c }
    sub FETCH     { my @x = ( 1 .. 1000 ); ${ $_[0] } }
    sub STORE     { ${ $_[0] } = $_[1] }
    package main;

    my @in = ( "  x  ", "  y  ", "  z  " );
    tie $in[$_], 'TiedStr', $in[$_] for 0 .. $#in;
    my @r = Char::Replace::trim_list( \@in );
    is \@r, [ "x", "y", "z" ], "trim_list results intact";

    my @s = ( "aa", "ba", "cc" );
    tie $s[$_], 'TiedStr', $s[$_] for 0 .. $#s;
    my $map = [];
    $map->[ ord 'a' ] = 'A';
    my @counts = Char::Replace::replace_inplace_list( \@s, $map );
    is \@counts, [ 2, 1, 0 ], "replace_inplace_list counts intact";
}

done_testing;
