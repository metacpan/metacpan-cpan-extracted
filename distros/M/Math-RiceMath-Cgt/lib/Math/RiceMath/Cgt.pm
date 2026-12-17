package Math::RiceMath::Cgt;

use strict;
use warnings;

use Exporter qw(import);

use Math::RiceMath::Cgt::Error;
use Math::RiceMath::Cgt::Dyadic;
use Math::RiceMath::Cgt::Hackenbush qw(blue_red_string_value green_tree_value green_graph_value);

use Math::RiceMath::Cgt::Nim      qw(nim_product nim_square nim_power nim_inverse);
use Math::RiceMath::Cgt::Nimfield qw(
    nim_sqrt nim_trace nim_order nim_discrete_log nim_is_primitive
    nim_product_128 nim_square_128 nim_power_128 nim_inverse_128
);
use Math::RiceMath::Cgt::Nimpos qw(
    nim_winning_move misere_nim_is_p_position moore_nim_is_p_position
    staircase_nim_winning_move lasker_nim_grundy lasker_nim_is_p_position
);
use Math::RiceMath::Cgt::Octal       qw(octal_grundy octal_period hex_grundy);
use Math::RiceMath::Cgt::Subtraction qw(subtraction_grundy subtraction_period);
use Math::RiceMath::Cgt::Surreal     qw(
    birthday simplest_between sign_expansion from_sign_expansion canonical_options
);
use Math::RiceMath::Cgt::Thermograph qw(thermograph_of_number thermograph);
use Math::RiceMath::Cgt::Wythoff     qw(wythoff_pair is_wythoff_p_position wythoff_winning_move);

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(
    Math::RiceMath::Cgt::Error
    Math::RiceMath::Cgt::Dyadic
    blue_red_string_value green_tree_value green_graph_value
    nim_product nim_square nim_power nim_inverse
    nim_sqrt nim_trace nim_order nim_discrete_log nim_is_primitive
    nim_product_128 nim_square_128 nim_power_128 nim_inverse_128
    nim_winning_move misere_nim_is_p_position moore_nim_is_p_position
    staircase_nim_winning_move lasker_nim_grundy lasker_nim_is_p_position
    octal_grundy octal_period hex_grundy
    subtraction_grundy subtraction_period
    birthday simplest_between sign_expansion from_sign_expansion canonical_options
    thermograph_of_number thermograph
    wythoff_pair is_wythoff_p_position wythoff_winning_move
);

1;

__END__

=head1 NAME

Math::RiceMath::Cgt - Exact answers for two-player games with no luck, in pure Perl

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;

    use Math::RiceMath::Cgt qw(nim_product nim_winning_move wythoff_pair);

    print 'nim_product(3, 7) = ', nim_product( 3, 7 ), "\n";
    my $move = nim_winning_move( [ 3, 4, 5 ] );
    print "nim_winning_move([3, 4, 5]) = [@{$move}]\n";
    my @pair = wythoff_pair(2);
    print "wythoff_pair(2) = (@pair)\n";

This program prints:

    nim_product(3, 7) = 14
    nim_winning_move([3, 4, 5]) = [0 1]
    wythoff_pair(2) = (3 5)

=head1 DESCRIPTION

This library gives exact answers for two-player games with no luck. In these
games, two players take turns, and the player who cannot move loses. The
library tells you who wins, which move to play, and what value a position has.
It never rounds a result. When the library cannot give an exact answer, it
throws an error and does not guess.

The library covers nimber arithmetic, nim and its variants, subtraction games,
octal and hexadecimal games, surreal numbers, Hackenbush, Wythoff's game and
thermographs.

The library is pure Perl. It needs no compiler, no C library and no XS. It
needs Perl 5.20 or later. It has no runtime dependency outside the Perl core.

=head1 INSTALLATION

Install the release from CPAN:

    cpanm Math::RiceMath::Cgt

The library needs Perl 5.20 or later. You can also build it from a checkout
of the repository:

    perl Makefile.PL
    make
    make test

=head1 EXPORTS

This module exports nothing by default. Each function is exported on request
and is listed in C<@EXPORT_OK>. Import the functions that you need:

    use Math::RiceMath::Cgt qw(nim_product wythoff_pair);

The list C<@EXPORT_OK> also holds the package names
C<Math::RiceMath::Cgt::Error> and C<Math::RiceMath::Cgt::Dyadic>. These are
not functions. Each function is also in its own module, for example
L<Math::RiceMath::Cgt::Nim>.

=head1 FUNCTIONS

Nimbers and game values have no unit. Heap sizes count tokens. Indexes start
at 0. A "heaps" argument is an array reference of unsigned 64-bit integers. A
function with an C<$out> argument writes into that array reference. Each
function that can fail throws an error object. See L</ERRORS>.

=head2 nim_product

Multiplies two nimbers by the nimber rules.

    my $p = nim_product( $a, $b );

Inputs: C<$a> and C<$b> are integers from 0 to 2**64 - 1. Result: an integer.
Errors: none.

    print nim_product( 3, 7 ), "\n";    # 14

=head2 nim_square

Gives the nim product of a nimber with itself.

    my $s = nim_square($a);

Inputs: C<$a> is an integer from 0 to 2**64 - 1. Result: an integer. Errors:
none.

=head2 nim_power

Multiplies a nimber by itself C<$e> times under the nimber rules.

    my $p = nim_power( $a, $e );

Inputs: C<$a> and C<$e> are integers from 0 to 2**64 - 1. Result: an integer.
Errors: none.

=head2 nim_inverse

Finds the nimber that gives 1 when you multiply it with C<$a>.

    my $x = nim_inverse($a);

Inputs: C<$a> is an integer from 1 to 2**64 - 1. Result: an integer. Errors:
C<InvalidInput> for C<a> when C<$a> is 0.

    my $ok = eval { nim_inverse(0); 1 };

=head2 nim_sqrt

Finds the square root of a nimber. Every nimber has exactly one square root.

    my $r = nim_sqrt($a);

Inputs: C<$a> is an integer from 0 to 2**64 - 1. Result: an integer. Errors:
none.

=head2 nim_trace

Reduces a nimber to a single bit, 0 or 1.

    my $t = nim_trace($a);

Inputs: C<$a> is an integer from 0 to 2**64 - 1. Result: the integer 0 or 1.
Errors: none.

=head2 nim_order

Tells you how many times you must multiply a nimber by itself to get 1.

    my $n = nim_order($a);

Inputs: C<$a> is an integer from 1 to 2**64 - 1. Result: an integer, the
smallest exponent above 0 that gives 1. Errors: C<InvalidInput> for C<a> when
C<$a> is 0.

=head2 nim_discrete_log

Finds the exponent that turns one nimber into another.

    my $e = nim_discrete_log( $base, $a );

Inputs: C<$base> and C<$a> are integers from 1 to 2**64 - 1. Result: an
integer, the smallest exponent C<$e> of 0 or more with C<$base> to the power
C<$e> equal to C<$a>. Errors: C<InvalidInput> when C<$base> or C<$a> is 0.
C<NoValue> when C<$a> is not a power of C<$base>.

=head2 nim_is_primitive

Tells you if the powers of a nimber make all other non-zero nimbers.

    my $yes = nim_is_primitive($a);

Inputs: C<$a> is an integer from 0 to 2**64 - 1. Result: 1 for true, 0 for
false. The number 0 gives 0. Errors: none.

=head2 nim_product_128

Multiplies two large nimbers by the nimber rules.

    my $p = nim_product_128( $a, $b );

Inputs: C<$a> and C<$b> are an integer, a decimal string or a
C<Math::BigInt> from 0 to 2**128 - 1. Result: a C<Math::BigInt>. Errors: none.

=head2 nim_square_128

Gives the nim square of a large nimber.

    my $s = nim_square_128($a);

Inputs: C<$a> is an integer, a decimal string or a C<Math::BigInt> from 0 to
2**128 - 1. Result: a C<Math::BigInt>. Errors: none.

=head2 nim_power_128

Raises a large nimber to a power.

    my $p = nim_power_128( $a, $e );

Inputs: C<$a> and C<$e> are an integer, a decimal string or a C<Math::BigInt>
from 0 to 2**128 - 1. Result: a C<Math::BigInt>. Errors: none.

=head2 nim_inverse_128

Finds the inverse of a large nimber.

    my $x = nim_inverse_128($a);

Inputs: C<$a> is an integer, a decimal string or a C<Math::BigInt> from 1 to
2**128 - 1. Result: a C<Math::BigInt>. Errors: C<InvalidInput> for C<a> when
C<$a> is 0.

=head2 nim_winning_move

Tells you which heap to reduce, and to what size, so that you win at nim.

    my $move = nim_winning_move( [ 3, 4, 5 ] );

Inputs: C<$heaps> is an array reference of heap sizes from 0 to 2**64 - 1, of
any length. Result: an array reference C<[ index, new size ]>, or the empty
list in a losing position. Errors: none. For C<[3, 4, 5]> the move is C<[0, 1]>.

=head2 misere_nim_is_p_position

Tells you if the player to move loses at nim when the last token loses.

    my $lost = misere_nim_is_p_position($heaps);

Inputs: C<$heaps> is an array reference of heap sizes from 0 to 2**64 - 1.
Result: 1 when the player to move loses, 0 if not. An empty list gives 0.
Errors: none.

=head2 moore_nim_is_p_position

Tells you if the player to move loses at Moore's nim. A move can take tokens
from up to C<$k> heaps at once.

    my $lost = moore_nim_is_p_position( $heaps, $k );

Inputs: C<$heaps> is an array reference of heap sizes from 0 to 2**64 - 1.
C<$k> is an integer from 1 to 2**32 - 1. Result: 1 when the player to move
loses, 0 if not. An empty list gives 1. Errors: C<InvalidInput> for C<k> when
C<$k> is 0.

=head2 staircase_nim_winning_move

Tells you which move wins at staircase nim. Coins sit on steps, and a move
takes coins from a step to the step below.

    my $move = staircase_nim_winning_move($coins);

Inputs: C<$coins> is an array reference of counts from 0 to 2**64 - 1. Entry
C<i> is on step C<i + 1>. Result: an array reference C<[ step, coins moved ]>,
or the empty list in a losing position. Errors: none.

=head2 lasker_nim_grundy

Gives the Grundy value of one heap in Lasker's nim. A move takes tokens from a
heap or splits a heap in two.

    my $g = lasker_nim_grundy($n);

Inputs: C<$n> is an integer from 0 to 2**64 - 1. Result: an integer. Errors:
none.

=head2 lasker_nim_is_p_position

Tells you if the player to move loses at Lasker's nim.

    my $lost = lasker_nim_is_p_position($heaps);

Inputs: C<$heaps> is an array reference of heap sizes from 0 to 2**64 - 1.
Result: 1 when the player to move loses, 0 if not. An empty list gives 1.
Errors: none.

=head2 subtraction_grundy

Gives the Grundy value of each heap size in a game where a move removes a
number of tokens from a fixed list.

    my @grundy = (0) x 8;
    subtraction_grundy( [ 1, 3, 4 ], \@grundy );

Inputs: C<$set> is an array reference that is not empty and strictly rising,
with each number from 1 to 64. C<$out> is the array reference to fill. Entry
C<n> gets the value for a heap of C<n> tokens. Result: 1. The array C<$out> is
filled. Errors: C<InvalidInput> for C<set> when the set is empty, not in strict
order, has a repeat, or has a number outside 1 to 64. C<NoValue> when a value
does not fit.

=head2 subtraction_period

Tells you when the Grundy values of a subtraction game start to repeat, and
how long the repeating part is.

    my $r = subtraction_period( [ 1, 3, 4 ] );

Inputs: C<$set> as for L</subtraction_grundy>. Result: an array reference
C<[ preperiod, period ]>. Errors: C<InvalidInput> for C<set> when the set is
not valid. C<NoValue> when the search takes more than 2**24 steps.

=head2 octal_grundy

Gives the Grundy value of each heap size in an octal game.

    my @out;
    octal_grundy( '0.77', \@out );

Inputs: C<$code> is a string. It is C<0.> then 1 to 32 digits from 0 to 7. The
last digit is not 0. C<$out> is the array reference to fill. Result: the array
C<$out> is filled. Errors: C<InvalidInput> for C<code> when the code is not
valid. C<NoValue> when a value reaches 8192.

=head2 octal_period

Fills in the Grundy values and tells you when they start to repeat, if the
list is long enough to prove it.

    my $r = octal_period( $code, $out );

Inputs: as for L</octal_grundy>. A longer C<$out> gives more proof. Result: an
array reference C<[ preperiod, period ]>, or the empty list when the list is
too short to prove a repeat. The empty list does not prove that no repeat
exists. Errors: C<InvalidInput> for C<code>. C<NoValue> when a value reaches
8192.

=head2 hex_grundy

Gives the Grundy value of each heap size in a hexadecimal game. These games
also allow a heap to split in three.

    my @out;
    hex_grundy( '4.7', \@out );

Inputs: C<$code> is a string that starts with C<d0.>. Here C<d0> is one of
C<0>, C<4>, C<8> or C<c>. Then 1 to 32 lowercase hexadecimal digits follow.
The last digit is not 0, except a single C<0> when C<d0> is not C<0>. C<$out>
is the array reference to fill. Result: the array C<$out> is filled. Errors:
C<InvalidInput> for C<code>. C<NoValue> when a value reaches 8192.

=head2 birthday

Tells you on which day a surreal number is made. A small number is made early.

    my $days = birthday($x);

Inputs: C<$x> is a L<Math::RiceMath::Cgt::Dyadic> object C<m / 2**k>. Here
C<m> is a 64-bit signed integer and C<k> is 0 to 62. Result: an integer. Zero
has birthday 0. Errors: none.

    my $x = Math::RiceMath::Cgt::Dyadic->new( 3, 2 );
    print birthday($x), "\n";    # 3

=head2 simplest_between

Finds the simplest surreal number between two bounds.

    my $x = simplest_between( $lo, $hi );

Inputs: C<$lo> and C<$hi> are Dyadic objects, or C<undef> for no bound. When
both exist, C<$lo> is below C<$hi>. Result: a Dyadic object, the number with
the smallest birthday strictly between the bounds. With no bounds the result is
0. Errors: C<InvalidInput> for C<hi> when C<$lo> is not below C<$hi>.
C<NoValue> when the answer does not fit a dyadic rational.

=head2 sign_expansion

Writes a surreal number as a path of up and down steps from 0.

    my $n = sign_expansion( $x, $out );

Inputs: C<$x> is a Dyadic object. C<$out> is an array reference with at least
C<birthday($x)> places. Result: an integer, the count of signs written. The
signs are +1 or -1. Errors: C<InvalidInput> for C<out> when C<$out> is too
short. Nothing is written then.

=head2 from_sign_expansion

Turns a path of up and down steps back into a surreal number.

    my $x = from_sign_expansion( [ 1, 1, -1 ] );

Inputs: C<$signs> is an array reference of +1 and -1, of any length. An empty
list means 0. Result: a Dyadic object. Errors: C<InvalidInput> for C<signs>
when an entry is not +1 or -1. C<NoValue> when the result does not fit a
dyadic rational.

=head2 canonical_options

Gives the left and right options that build a surreal number in its simplest
form.

    my ( $left, $right ) = canonical_options($x);

Inputs: C<$x> is a Dyadic object. Result: a list C<( $left, $right )>. Each
side is a Dyadic object or C<undef>. Zero has no options. A whole number has
only the option toward zero. Errors: none.

=head2 blue_red_string_value

Gives the value of a stalk of blue and red edges. Blue edges help the left
player. Red edges help the right player.

    my $x = blue_red_string_value( [ 1, 0 ] );

Inputs: C<$blue> is an array reference of booleans from the ground up. True is
blue and false is red. It can be empty. Result: a Dyadic object. An empty list
gives 0. Errors: C<NoValue> when the value does not fit a dyadic rational.

=head2 green_tree_value

Gives the nimber of a green tree.

    my $v = green_tree_value( [ 0, 0, 1 ] );

Inputs: C<$parent> is an array reference with one entry for each edge. Vertex
0 is the ground. Entry C<i - 1> is the parent of vertex C<i>. Each parent is
below its vertex. There are at most 256 edges. Result: an integer. An empty
list gives 0. Errors: C<InvalidInput> for C<parent> when a parent is not below
its vertex or there are more than 256 edges. C<NoValue> when a value does not
fit.

=head2 green_graph_value

Gives the nimber of a green drawing that may have loops and cycles.

    my $v = green_graph_value( [ [ 0, 1 ], [ 1, 2 ], [ 2, 0 ] ] );

Inputs: C<$edges> is an array reference of pairs of vertex labels from 0 to
256. Label 0 is the ground. There are at most 256 edges. Result: an integer.
An empty list gives 0. Errors: C<InvalidInput> for C<edges> when there are more
than 256 edges or a label is above 256. C<NoValue> on overflow.

=head2 wythoff_pair

Gives the C<$k>-th losing position of Wythoff's game.

    my ( $a, $b ) = wythoff_pair($k);

Inputs: C<$k> is an integer from 0 to 2**64 - 1. Result: a list of two heap
sizes, the smaller first. The index 0 gives (0, 0). Errors: C<NoValue> when
the larger heap does not fit in 64 bits.

    my @pair = wythoff_pair(2);    # (3, 5)

=head2 is_wythoff_p_position

Tells you if the player to move loses at Wythoff's game.

    my $lost = is_wythoff_p_position( $a, $b );

Inputs: C<$a> and C<$b> are heap sizes from 0 to 2**64 - 1. Result: 1 when the
player to move loses, 0 if not. The position (0, 0) gives 1. Errors: none.

=head2 wythoff_winning_move

Tells you what heap sizes to leave so that you win at Wythoff's game. A move
takes tokens from one heap, or the same number from both.

    my ( $x, $y ) = wythoff_winning_move( $a, $b );

Inputs: C<$a> and C<$b> are heap sizes from 0 to 2**64 - 1. Result: a list of
the new heap sizes in the order of the input, or the empty list when the
position is already losing. Errors: none.

=head2 thermograph_of_number

Builds the thermograph of a surreal number.

    my $g = thermograph_of_number($x);

Inputs: C<$x> is a Dyadic object. Result: a
L<Math::RiceMath::Cgt::Thermograph> object. Its methods are C<mast>,
C<temperature>, C<left_wall> and C<right_wall>. Errors: C<NoValue> when a
coordinate does not fit a dyadic rational or a wall needs more than 32 points.

=head2 thermograph

Builds the thermograph of a game from the thermographs of its left and right
options.

    my $g = thermograph( $left, $right );

Inputs: C<$left> and C<$right> are not empty array references of thermograph
objects. Result: a thermograph object. Errors: C<InvalidInput> for C<left>,
then C<right>, when a list is empty. C<NoValue> when the game hides a number,
for example C<{-5 | 5}>, or a wall needs more than 32 points.

=head1 ERRORS

A function throws an object, not a string. The classes are in
L<Math::RiceMath::Cgt::Error>.

=over 4

=item C<Math::RiceMath::Cgt::Error::InvalidInput>

An input is wrong. The methods are C<name> (the input) and C<reason>. The
functions check the inputs in the order of the arguments. The first wrong input
gives the error.

=item C<Math::RiceMath::Cgt::Error::NoValue>

The input is valid, but the exact result does not exist or does not fit. The
method is C<reason>.

=back

Both classes inherit from C<Math::RiceMath::Cgt::Error>. It has the methods
C<kind> (the class name, for example C<InvalidInput>) and C<message>. The
object turns into its message when you use it as a string. Catch the error
with C<eval> and test the class with C<isa>:

    my $ok = eval { nim_inverse(0); 1 };
    if ( !$ok ) {
        my $error = $@;
        if ( ref $error && $error->isa('Math::RiceMath::Cgt::Error::InvalidInput') ) {
            print 'caught: ', $error->name, ' - ', $error->reason, "\n";
        }
    }

=head1 NUMBER TYPES AND ACCURACY

A value below 2**64 is a plain Perl integer. A larger value is a
C<Math::BigInt>. The 128-bit functions take a number, a decimal string or a
C<Math::BigInt>, and give a C<Math::BigInt>.

A fraction C<m / 2**k> is a L<Math::RiceMath::Cgt::Dyadic> object, always in
lowest terms. The object turns into text such as C<3/4> in a string. A
thermograph is a L<Math::RiceMath::Cgt::Thermograph> object. A boolean result
is 1 or 0.

No function uses floating point numbers. Every result is an exact whole
number, a yes or no answer or an exact fraction C<m / 2**k>. No rounding and
no tolerance is involved. A result that does not fit its type gives an error.
It never gives a wrong number.

=head1 SEE ALSO

L<Math::RiceMath::Cgt::Error>, L<Math::RiceMath::Cgt::Dyadic>,
L<Math::RiceMath::Cgt::Nim>, L<Math::RiceMath::Cgt::Nimfield>,
L<Math::RiceMath::Cgt::Nimpos>, L<Math::RiceMath::Cgt::Octal>,
L<Math::RiceMath::Cgt::Subtraction>, L<Math::RiceMath::Cgt::Surreal>,
L<Math::RiceMath::Cgt::Hackenbush>, L<Math::RiceMath::Cgt::Wythoff>,
L<Math::RiceMath::Cgt::Thermograph>, L<Math::RiceMath>.

The full guide: L<https://github.com/ricemath/ricemath-cgt/blob/HEAD/docs/perl.md>.
The home page: L<https://ricemath.com/>.

=head1 SUPPORT

Ask a question or report a fault on the issues page:
L<https://github.com/ricemath/ricemath-cgt/issues>.

You can read this documentation on MetaCPAN:
L<https://metacpan.org/pod/Math::RiceMath::Cgt>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. L<https://justanyone.com>

Licensed under MIT OR Apache-2.0, at your option.

=cut
