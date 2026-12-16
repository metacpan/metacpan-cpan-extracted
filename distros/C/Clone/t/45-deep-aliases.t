#!/usr/bin/perl

use strict;
use warnings;
use Test::More;
use Clone qw(clone);
use Scalar::Util qw(weaken);

# One SV held in several slots, or in a slot that a reference points to,
# stays one SV in the clone, past MAX_DEPTH as below it.  Past the limit
# it used to be copied once per slot, so a long aliased string cost one
# full copy per slot.

# MAX_DEPTH is 2000 on Windows/Cygwin and 4000 elsewhere; each array level
# costs 2 rdepth.  $boundary puts the innermost list on the last recursive
# frame (its elements are the first SVs past the limit); $deep goes
# through the iterative work queue.
my $half     = ($^O eq 'MSWin32' || $^O eq 'cygwin') ? 1000 : 2000;
my $boundary = $half - 1;
my $deep     = $half + 10;

# \@_ holds the arguments themselves, not copies of them.
sub aliased { return \@_ }

sub clone_inner {
    my ($inner, $levels) = @_;
    $inner = [$inner] for 1 .. $levels;
    my $copy = clone($inner);
    $copy = $copy->[0] for 1 .. $levels;
    return $copy;
}

for my $levels (10, $boundary, $deep) {
    my $at = "$levels levels";

    {
        my $text = 'text';
        my $copy = clone_inner(aliased($text, $text, \$text), $levels);

        is(\$copy->[0], \$copy->[1], "$at: aliased scalar stays one scalar");
        is($copy->[2], \$copy->[0],  "$at: reference to it follows the slot");
        isnt(\$copy->[0], \$text,    "$at: not shared with the source");
        $copy->[0] = 'changed';
        is($copy->[1], 'changed',    "$at: write through one alias is seen by the other");
        is($text, 'text',            "$at: source is left alone");
    }

    {
        my $text = 'text';
        my $copy = clone_inner(aliased(\$text, $text), $levels);
        is($copy->[0], \$copy->[1], "$at: reference cloned before its target slot");
    }

    {
        my %hash = (value => 'text');
        $hash{ref} = \$hash{value};
        my $copy = clone_inner(\%hash, $levels);
        is($copy->{ref}, \$copy->{value}, "$at: reference to a sibling hash value");
    }

    {
        my @list = ('text');
        $list[1] = \$list[0];
        weaken($list[1]);
        my $copy = clone_inner(\@list, $levels);
        is($copy->[1], \$copy->[0], "$at: weak reference to a sibling slot survives");
    }

    {
        my $list = ['item'];
        my $copy = clone_inner(aliased($list, $list, \$list), $levels);
        is(\$copy->[0], \$copy->[1], "$at: aliased array reference stays one reference");
        is($copy->[2], \$copy->[0],  "$at: reference to it follows the slot");
        isnt($copy->[0], $list,      "$at: the array is not the source's");
    }

    # 200 slots of one 100 KB string: one copy in the clone, not 200.
    {
        my $text = 'x' x 100_000;
        my $copy = clone_inner(aliased(($text) x 200), $levels);
        my %addr = map { \$copy->[$_] => 1 } 0 .. $#$copy;
        is(scalar keys %addr, 1, "$at: 200 aliased slots hold one copy");
    }
}

done_testing;
