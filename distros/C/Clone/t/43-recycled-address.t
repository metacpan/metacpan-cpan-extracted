#!/usr/bin/perl

# clone() finds an SV it has already cloned by its address.  A tied FETCH
# that frees records clone() has registered, then builds new ones, must not
# hand the new records the clones of the dead ones that had their address.

use strict;
use warnings;
use Test::More tests => 32;
use B ();
use Scalar::Util qw(weaken);
use Clone qw(clone);

package Reload;
sub TIESCALAR {
    my ($class, $list, $index, $names, $die) = @_;
    return bless [ $list, $index, $names, $die ], $class;
}
sub FETCH {
    my ($list, $index, $names, $die) = @{ $_[0] };
    @$list  = ();    # frees records clone() has registered ...
    %$index = ();
    foreach my $name (@$names) {
        my $record = +{ name => $name };    # ... and reuses their addresses
        push @$list, $record;
        $index->{$name} = $record;
    }
    die "FETCH died mid-clone\n" if $die;
    return 'loaded';
}
sub STORE { }

package ReloadAsText;
sub TIESCALAR { my ($class, @lists) = @_; return bless [@lists], $class }
sub FETCH {
    my ($list, $texts) = @{ $_[0] };
    @$list  = ();
    @$texts = ();
    foreach my $n (1 .. 3) {
        push @$texts, "text $n";
        push @$list, \$texts->[-1];
    }
    return 'loaded';
}
sub STORE { }

package main;

# Returns the names whose record in the clone is not their own.  $nest
# wraps the list in that many arrays, so past MAX_DEPTH the records are
# registered by the iterative cloner.
sub wrong_records {
    my ($count, $nest) = @_;
    my @old   = map { +{ name => "old $_" } } 1 .. $count;
    my $list  = [@old];
    my $index = +{ map { ($_->{name} => $_) } @old };
    @old = ();

    my $outer = $list;
    $outer = [$outer] for 1 .. $nest;
    my $table = [ $outer, undef, $index ];
    tie $table->[1], 'Reload', $list, $index, [ map { "new $_" } 1 .. $count ];

    my $copy = clone($table)->[2];
    return join ',', grep { $copy->{$_}{name} ne $_ } sort keys %$copy;
}

for my $count (1 .. 20) {
    is(wrong_records($count, 0), '',
       "$count records reloaded mid-clone: each clone has its own data");
}

{
    local $Clone::WARN = 0;
    for my $count (3, 12) {
        is(wrong_records($count, 5000), '',
           "$count records reloaded mid-clone, registered past MAX_DEPTH");
    }
}

# Strings replace the registered hashes: the clone must not put a bare HV
# in a scalar slot.
{
    my ($list, $texts) = ([], []);
    foreach my $n (1 .. 3) {
        my $record = +{ n => $n };
        push @$list,  $record;
        push @$texts, $record;
    }
    my $table = [ $list, undef, $texts ];
    tie $table->[1], 'ReloadAsText', $list, $texts;

    my $copy = clone($table)->[2];
    is(join(',', map { ref \$_ } @$copy), 'SCALAR,SCALAR,SCALAR',
       'strings that replaced hashes mid-clone are cloned as strings');
}

# The references clone() holds on its sources end with the call, whether it
# returns or dies.
foreach my $die (0, 1) {
    my @old   = map { +{ name => "old $_" } } 1 .. 5;
    my @weak  = @old;
    my $list  = [@old];
    my $index = +{ map { ($_->{name} => $_) } @old };
    weaken($_) for @weak;
    @old = ();

    my $table = [ $list, undef, $index ];
    tie $table->[1], 'Reload', $list, $index, [], $die;

    my $copy = eval { clone($table) };
    is(scalar(grep { defined } @weak), 0,
       'records freed mid-clone are released '
       . ($die ? 'when clone() dies' : 'when clone() returns'));
}

{
    my $shared = { a => 1 };
    my $s      = "text";
    my $data   = [ $shared, $shared, \$s, \$s ];
    my @before = map { B::svref_2object($_)->REFCNT } $shared, \$s;
    my $copy   = clone($data);
    my @after  = map { B::svref_2object($_)->REFCNT } $shared, \$s;
    is("@after", "@before", 'source refcounts are unchanged after clone()');
}

# A container with a single reference is not registered, yet clone() keeps
# walking it after a tied FETCH drops that reference.
{
    package ClearList;
    sub TIESCALAR { bless [ $_[1] ], $_[0] }
    sub FETCH { @{ $_[0][0] } = (); 1 }
    sub STORE { }

    package main;

    my $t = [ { map { ("k$_" => [ 1 .. 3 ]) } 1 .. 50 } ];
    tie $t->[0]{k25}, 'ClearList', $t;
    my $copy = clone($t);
    is(scalar(keys %{ $copy->[0] }), 50,
       'a hash freed by a FETCH among its values is cloned whole');

    my $l = [ [ map { [$_] } 1 .. 50 ] ];
    tie $l->[0][25][0], 'ClearList', $l;
    $copy = clone($l);
    is(scalar(@{ $copy->[0] }), 50,
       'an array freed by a FETCH among its elements is cloned whole');

    my $r = [ \[ 1, undef, 3 ] ];
    tie ${ $r->[0] }->[1], 'ClearList', $r;
    $copy = clone($r);
    is(join(",", map { ${ $copy->[0] }->[$_] } 0, 2), "1,3",
       'the referent of a reference freed by a FETCH is cloned whole');
}

# A reference whose referent is being cloned is deleted or overwritten by a
# FETCH below it, on the recursive path and in a scalar-ref chain past
# MAX_DEPTH.
{
    our ($h, $slot);

    package DropRef;
    sub TIESCALAR { bless {}, shift }
    sub FETCH { delete $main::h->{a}; my @junk = map { [$_] } 1 .. 200; 'v' }
    sub STORE { }

    package OverwriteRef;
    sub TIESCALAR { bless {}, shift }
    sub FETCH { $main::h->{a} = 5; my @junk = map { [$_] } 1 .. 200; 'v' }
    sub STORE { }

    package OverwriteSlot;
    sub TIESCALAR { bless {}, shift }
    sub FETCH { $main::slot->[0] = 5; my @junk = map { [$_] } 1 .. 200; 'v' }
    sub STORE { }

    package main;

    $h = { a => { t => undef, u => [1] }, b => 1 };
    tie $h->{a}{t}, 'DropRef';
    my $copy = clone($h);
    is(join(',', sort keys %{ $copy->{a} }), 't,u',
       'a reference deleted while its referent is cloned');

    $h = { a => bless({ t => undef, u => [1] }, 'Obj'), b => 1 };
    tie $h->{a}{t}, 'OverwriteRef';
    $copy = clone($h);
    is(ref($copy->{a}), 'Obj', 'a reference overwritten while its referent is cloned');

    local $Clone::WARN = 0;
    tie my $leaf, 'OverwriteSlot';
    my $mid = \$leaf;
    $slot = [ \ bless(\$mid, 'Obj') ];
    my $outer = $slot;
    $outer = [$outer] for 1 .. 5000;
    $copy = clone($outer);
    $copy = $copy->[0] for 1 .. 5000;
    is(ref(${ $copy->[0] }), 'Obj', 'a reference chain overwritten past MAX_DEPTH');
}
