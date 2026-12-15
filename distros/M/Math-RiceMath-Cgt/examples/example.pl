#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use Math::RiceMath::Cgt::Dyadic;
use Math::RiceMath::Cgt qw(
    nim_product nim_inverse nim_winning_move wythoff_pair subtraction_grundy birthday
);

# Nimber product.
print 'nim_product(3, 7) = ', nim_product( 3, 7 ), "\n";

# Winning move in nim: [heap index, new heap size].
my $move = nim_winning_move( [ 3, 4, 5 ] );
print "nim_winning_move([3, 4, 5]) = [@{$move}]\n";

# The second P-position of Wythoff's game.
my @pair = wythoff_pair(2);
print "wythoff_pair(2) = (@pair)\n";

# Grundy values of the subtraction game with moves 1, 3 and 4.
my @grundy = (0) x 8;
subtraction_grundy( [ 1, 3, 4 ], \@grundy );
print "subtraction_grundy([1, 3, 4]) = @grundy\n";

# Birthday of the dyadic number 3/4.
my $x = Math::RiceMath::Cgt::Dyadic->new( 3, 2 );
print 'birthday(3/4) = ', birthday($x), "\n";

# An error is an object: test it with isa.
my $ok = eval { nim_inverse(0); 1 };
if ( !$ok ) {
    my $error = $EVAL_ERROR;
    if ( ref $error && $error->isa('Math::RiceMath::Cgt::Error::InvalidInput') ) {
        print 'caught: ', $error->name, ' - ', $error->reason, "\n";
    }
}
