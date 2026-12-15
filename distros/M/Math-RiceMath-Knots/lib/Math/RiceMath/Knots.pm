package Math::RiceMath::Knots;

use strict;
use warnings;

use Exporter 'import';

use Math::RiceMath::Knots::Error;
use Math::RiceMath::Knots::Braid;
use Math::RiceMath::Knots::Pd;
use Math::RiceMath::Knots::Poly;
use Math::RiceMath::Knots::Alexander;
use Math::RiceMath::Knots::Braids;
use Math::RiceMath::Knots::Colorings;

use Math::RiceMath::Knots::Dehornoy;
use Math::RiceMath::Knots::Diagram;
use Math::RiceMath::Knots::Bracket;
use Math::RiceMath::Knots::Homfly;
use Math::RiceMath::Knots::Moves;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(BraidWord PdCode Roles LaurentPoly Poly2
    homfly_polynomial braid_index_lower_bound mirror seifert_circle_count is_alternating kink_count remove_kinks
    alexander_polynomial conway_polynomial knot_determinant arf_invariant
    braid_closure exponent_sum
    fox_coloring_count is_tricolorable fox_coloring_count_mod is_fox_colorable
    handle_reduce is_trivial_braid braids_equal sigma_compare burau_matrix
    component_count writhe linking_number
    kauffman_bracket jones_polynomial all_a_state_circles all_b_state_circles is_plus_adequate is_minus_adequate);

sub fox_coloring_count {
    my @args = @_;
    return Math::RiceMath::Knots::Colorings::fox_coloring_count(@args);
}

sub is_tricolorable {
    my @args = @_;
    return Math::RiceMath::Knots::Colorings::is_tricolorable(@args);
}

sub fox_coloring_count_mod {
    my @args = @_;
    return Math::RiceMath::Knots::Colorings::fox_coloring_count_mod(@args);
}

sub is_fox_colorable {
    my @args = @_;
    return Math::RiceMath::Knots::Colorings::is_fox_colorable(@args);
}

sub alexander_polynomial {
    my @args = @_;
    return Math::RiceMath::Knots::Alexander::alexander_polynomial(@args);
}

sub conway_polynomial {
    my @args = @_;
    return Math::RiceMath::Knots::Alexander::conway_polynomial(@args);
}

sub knot_determinant {
    my @args = @_;
    return Math::RiceMath::Knots::Alexander::knot_determinant(@args);
}
sub arf_invariant { my @args = @_; return Math::RiceMath::Knots::Alexander::arf_invariant(@args) }
sub braid_closure { my @args = @_; return Math::RiceMath::Knots::Braids::braid_closure(@args) }
sub exponent_sum  { my @args = @_; return Math::RiceMath::Knots::Braids::exponent_sum(@args) }

use subs
    qw(handle_reduce is_trivial_braid braids_equal sigma_compare burau_matrix component_count writhe linking_number kauffman_bracket jones_polynomial all_a_state_circles all_b_state_circles is_plus_adequate is_minus_adequate);
*handle_reduce       = \&Math::RiceMath::Knots::Dehornoy::handle_reduce;
*is_trivial_braid    = \&Math::RiceMath::Knots::Dehornoy::is_trivial_braid;
*braids_equal        = \&Math::RiceMath::Knots::Dehornoy::braids_equal;
*sigma_compare       = \&Math::RiceMath::Knots::Dehornoy::sigma_compare;
*burau_matrix        = \&Math::RiceMath::Knots::Dehornoy::burau_matrix;
*component_count     = \&Math::RiceMath::Knots::Diagram::component_count;
*writhe              = \&Math::RiceMath::Knots::Diagram::writhe;
*linking_number      = \&Math::RiceMath::Knots::Diagram::linking_number;
*kauffman_bracket    = \&Math::RiceMath::Knots::Bracket::kauffman_bracket;
*jones_polynomial    = \&Math::RiceMath::Knots::Bracket::jones_polynomial;
*all_a_state_circles = \&Math::RiceMath::Knots::Bracket::all_a_state_circles;
*all_b_state_circles = \&Math::RiceMath::Knots::Bracket::all_b_state_circles;
*is_plus_adequate    = \&Math::RiceMath::Knots::Bracket::is_plus_adequate;
*is_minus_adequate   = \&Math::RiceMath::Knots::Bracket::is_minus_adequate;

use subs
    qw(homfly_polynomial braid_index_lower_bound mirror seifert_circle_count is_alternating kink_count remove_kinks);
*homfly_polynomial       = \&Math::RiceMath::Knots::Homfly::homfly_polynomial;
*braid_index_lower_bound = \&Math::RiceMath::Knots::Homfly::braid_index_lower_bound;
*mirror                  = \&Math::RiceMath::Knots::Moves::mirror;
*seifert_circle_count    = \&Math::RiceMath::Knots::Moves::seifert_circle_count;
*is_alternating          = \&Math::RiceMath::Knots::Moves::is_alternating;
*kink_count              = \&Math::RiceMath::Knots::Moves::kink_count;
*remove_kinks            = \&Math::RiceMath::Knots::Moves::remove_kinks;

sub BraidWord   { return 'Math::RiceMath::Knots::Braid' }
sub PdCode      { return 'Math::RiceMath::Knots::Pd::PdCode' }
sub Roles       { return 'Math::RiceMath::Knots::Pd::Roles' }
sub LaurentPoly { return 'Math::RiceMath::Knots::Poly::LaurentPoly' }
sub Poly2       { return 'Math::RiceMath::Knots::Poly::Poly2' }

1;

__END__

=head1 NAME

Math::RiceMath::Knots - exact knot and link invariants and braid operations

=head1 VERSION

Version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Knots qw(BraidWord braid_closure knot_determinant);

    my $b = BraidWord->new( 2, [ 1, 1, 1 ] );
    my $pd = braid_closure($b);
    print 'crossings: ', $pd->crossing_count, "\n";
    print 'determinant: ', knot_determinant($pd), "\n";

=head1 DESCRIPTION

This library calculates exact invariants of knots and links from diagrams. It also compares braids, calculates polynomials and Fox colourings, and edits crossings. It is pure Perl with no non-core runtime dependencies. No compiler or shared library is needed. No knot table data is included.

=head1 INSTALLATION

Use Perl 5.20 or later. Install with C<cpanm Math::RiceMath::Knots>.

=head1 EXPORTS

Nothing is exported by default. All names in L</FUNCTIONS> are in C<@EXPORT_OK>. The five capitalized functions return constructor class names and take no arguments. Select exports with C<use Math::RiceMath::Knots qw(PdCode writhe);>.

=head1 FUNCTIONS

Arguments are positional. A diagram argument is a checked C<PdCode> object. A braid argument is a checked C<BraidWord> object. A raw array is a constructor argument only. Component and crossing indices start at 0. Edge labels start at 1. All values have no physical unit. Treat object data as read-only. Examples use C<$b> and C<$pd> from L</SYNOPSIS>. Import each function used.

=head2 BraidWord

C<BraidWord()> returns C<Math::RiceMath::Knots::Braid> without errors. C<new(strands, letters)> requires 2 to 16 strands and at most 64 letters, with C<1 E<lt>= abs(letter) E<lt> strands>. Empty words are valid. Invalid construction throws C<InvalidInput:strands> or C<InvalidInput:letters>. Methods: L<Math::RiceMath::Knots::Braid>. Example: C<my $b = BraidWord-E<gt>new(2, [1, 1, 1]);>.

=head2 PdCode

C<PdCode()> returns C<Math::RiceMath::Knots::Pd::PdCode> without errors. C<new(crossings)> checks at most 64 four-label array references. Labels from 1 to twice the crossing count must each occur twice and define a planar, oriented diagram. Crossings list edges counterclockwise from the incoming under edge. Invalid construction throws C<InvalidInput:crossings>. C<from_oriented> checks Roles objects and throws C<InvalidInput:roles>. Methods: L<Math::RiceMath::Knots::Pd>. Example: C<my $pd = PdCode-E<gt>unknot;>. This is one crossing-free loop. Other crossing-free components cannot be encoded.

=head2 Roles

C<Roles()> returns C<Math::RiceMath::Knots::Pd::Roles> without errors. C<new> takes named edge labels C<under_in>, C<under_out>, C<over_in>, C<over_out> and a truth value C<positive>. It does not throw. C<PdCode-E<gt>from_oriented> checks agreement and throws C<InvalidInput:roles> for invalid roles. Methods: L<Math::RiceMath::Knots::Pd>. Example: C<my $r = Roles-E<gt>new(under_in =E<gt> 1, under_out =E<gt> 2, over_in =E<gt> 2, over_out =E<gt> 1, positive =E<gt> 1);>.

=head2 LaurentPoly

C<LaurentPoly()> returns C<Math::RiceMath::Knots::Poly::LaurentPoly> without errors. C<new(low, coefficients)> trims end zeros from an array reference. At most 128 signed 64-bit coefficients fit. Powers are signed 32-bit integers. A range or size failure throws C<InvalidInput:coefficients>. Checked arithmetic throws C<NoValue> on overflow. Negative powers in C<evaluate(t)> require 1 or -1, else C<InvalidInput:t>. Methods: L<Math::RiceMath::Knots::Poly>. Example: C<my $p = LaurentPoly-E<gt>new(-1, [1, -1, 1]);>.

=head2 Poly2

C<Poly2()> returns C<Math::RiceMath::Knots::Poly::Poly2> without errors. C<new> takes no arguments and returns zero without errors. C<add_term(coefficient, v_exp, z_exp)> changes the object. Coefficients are signed 64-bit integers. Powers of v are -32 to 31. Powers of z are -12 to 19. A nonzero term outside these windows or a coefficient overflow throws C<NoValue>. Methods: L<Math::RiceMath::Knots::Poly>. Example: C<my $p = Poly2-E<gt>new; $p-E<gt>add_term(2, 3, -1);>.

=head2 component_count

C<component_count($pd)>. Diagram: 0 to 64 crossings. Returns: Integer. Count of loops. The empty diagram gives 1. Errors: None for checked inputs. Example: C<print component_count($pd);>.

=head2 writhe

C<writhe($pd)>. Diagram: 0 to 64 crossings. Returns: Integer. Sum of the crossing signs. It can be negative. Errors: None for checked inputs. Example: C<print writhe($pd);>.

=head2 linking_number

C<linking_number($pd, $i, $j)>. Diagram: 0 to 64 crossings. C<i>: integer; 0 to loop count minus 1. C<j>: integer; 0 to loop count minus 1; not equal to C<i>. Returns: Integer. Half the sum of the signs of the crossings between loop C<i> and loop C<j>. Errors: C<InvalidInput>: C<i> is not below the loop count (error name C<i>), or C<j> is not below the loop count or equals C<i> (error name C<j>). Example: C<print linking_number(braid_closure(BraidWord-E<gt>new(2, [1, 1])), 0, 1);>.

=head2 seifert_circle_count

Counts circles after oriented smoothing. C<seifert_circle_count($pd)>. Diagram: 0 to 64 crossings. Returns: Integer. Count of circles. The empty diagram gives 1. Errors: None for checked inputs. Example: C<print seifert_circle_count($pd);>.

=head2 braid_closure

C<braid_closure($b)>. Braid: 2 to 16 strands, 0 to 64 letters. Returns: PdCode object. The checked diagram of the closure. Errors: C<InvalidInput>: A strand takes part in no letter (error name C<b>). An empty word has this fault. Example: C<my $closed = braid_closure($b);>.

=head2 exponent_sum

C<exponent_sum($b)>. Braid: 2 to 16 strands, 0 to 64 letters. Returns: Integer. Positive letters minus negative letters. From -64 to 64. Errors: None for checked inputs. Example: C<print exponent_sum($b);>.

=head2 handle_reduce

C<handle_reduce($b)>. Braid: 2 to 16 strands, 0 to 64 letters. Returns: BraidWord object. A new word for the same braid, with the same strand count. It has at most 64 letters. Errors: C<NoValue>: The work needs more than 4096 letters, or the result has more than 64 letters. Example: C<my $r = handle_reduce($b);>.

=head2 is_trivial_braid

C<is_trivial_braid($b)>. Braid: 2 to 16 strands, 0 to 64 letters. Returns: Boolean. True when the braid is the identity. Errors: C<NoValue>: The work needs more than 4096 letters. Example: C<print is_trivial_braid($b) ? "yes" : "no";>.

=head2 braids_equal

C<braids_equal($a, $b)>. Inputs: C<a>: BraidWord object; 2 to 16 strands, 0 to 64 letters. C<b>: BraidWord object; same strand count as C<a>. Returns: Boolean. True when both words give the same braid. Errors: C<InvalidInput>: The words have different strand counts (error name C<b>). C<NoValue>: The work needs more than 4096 letters. Example: C<print braids_equal($b, $b-E<gt>inverse) ? "yes" : "no";>.

=head2 sigma_compare

C<sigma_compare($a, $b)>. Inputs: C<a>: BraidWord object; 2 to 16 strands, 0 to 64 letters. C<b>: BraidWord object; same strand count as C<a>. Returns: Integer. -1 when C<a> is smaller, 0 when equal, 1 when C<a> is greater. Errors: C<InvalidInput>: The words have different strand counts (error name C<b>). C<NoValue>: The work needs more than 4096 letters. Example: C<print sigma_compare($b, $b-E<gt>inverse);>.

=head2 burau_matrix

C<burau_matrix($b, \@out)>. Braid: 2 to 16 strands, 0 to 64 letters. C<out>: array reference; at least strands times strands entries. Returns: Integer. The count of entries written (strands times strands). The table goes in C<out>, row by row. Extra entries of C<out> stay as they were. Errors: C<InvalidInput>: C<out> is too short (error name C<out>). C<NoValue>: A coefficient or a polynomial is too large for its type. Example: C<my @out = (undef) x 4; my $n = burau_matrix($b, \@out);>.

=head2 alexander_polynomial

C<alexander_polynomial($pd)>. Diagram: a knot (one loop), 0 to 20 crossings. Returns: LaurentPoly object in C<t>. Symmetric. The value at C<t = 1> is 1. The unknot gives 1. Errors: C<InvalidInput>: The diagram is a link, or it has more than 20 crossings (error name C<pd>). C<NoValue>: A number is too large for its type, or the result cannot be put in normal form. Example: C<my $p = alexander_polynomial($pd);>.

=head2 conway_polynomial

C<conway_polynomial($pd)>. Diagram: a knot (one loop), 0 to 20 crossings. Returns: LaurentPoly object in C<z>. The unknot gives 1. Errors: C<InvalidInput>: The diagram is a link, or it has more than 20 crossings (error name C<pd>). C<NoValue>: A number is too large for its type, or the result has too many terms. Example: C<my $p = conway_polynomial($pd);>.

=head2 knot_determinant

C<knot_determinant($pd)>. Diagram: a knot (one loop), 0 to 20 crossings. Returns: String of decimal digits. A whole number, at least 1. The unknot gives 1. Do not convert it to a float. Errors: C<InvalidInput>: The diagram is a link, or it has more than 20 crossings (error name C<pd>). C<NoValue>: The number is too large for its type. Example: C<print knot_determinant($pd);>.

=head2 arf_invariant

Gives the Arf invariant of a knot. C<arf_invariant($pd)>. Diagram: a knot (one loop), 0 to 20 crossings. Returns: Integer. 0 or 1. Errors: C<InvalidInput>: The diagram is a link, or it has more than 20 crossings (error name C<pd>). C<NoValue>: A number is too large for its type. Example: C<print arf_invariant($pd);>.

=head2 kauffman_bracket

C<kauffman_bracket($pd)>. Diagram: 0 to 24 crossings; a link is allowed. Returns: LaurentPoly object in C<A>. The unknot gives 1. Errors: C<InvalidInput>: The diagram has more than 24 crossings (error name C<pd>). C<NoValue>: A number is too large, or the result has too many terms. Example: C<my $p = kauffman_bracket($pd);>.

=head2 jones_polynomial

C<jones_polynomial($pd)>. Diagram: 0 to 24 crossings; a link is allowed. Returns: LaurentPoly object in C<s>, where C<s> squared is C<t>. For a knot all powers are even. Errors: C<InvalidInput>: The diagram has more than 24 crossings (error name C<pd>). C<NoValue>: A number is too large, or the result has too many terms. Example: C<my $p = jones_polynomial($pd);>.

=head2 homfly_polynomial

C<homfly_polynomial($pd)>. Diagram: 0 to 20 crossings; a link is allowed. Returns: Poly2 object in C<v> and C<z>. The powers of C<v> run from -32 to 31, and the powers of C<z> from -12 to 19. Errors: C<InvalidInput>: The diagram has more than 20 crossings (error name C<pd>). C<NoValue>: A coefficient is too large, or a power is outside the range. Example: C<my $p = homfly_polynomial($pd);>.

=head2 braid_index_lower_bound

C<braid_index_lower_bound($pd)>. Diagram: 0 to 20 crossings; a link is allowed. Returns: Integer. A whole number, at least 1. The unknot gives 1. Errors: C<InvalidInput>: The diagram has more than 20 crossings (error name C<pd>). C<NoValue>: The HOMFLY-PT polynomial does not fit its type, or it has no C<v> range. Example: C<print braid_index_lower_bound($pd);>.

=head2 is_alternating

Tests whether each loop alternates over and under passes. C<is_alternating($pd)>. Diagram: 0 to 64 crossings. Returns: Boolean. The empty diagram gives true. Errors: None for checked inputs. Example: C<print is_alternating($pd);>.

=head2 kink_count

Counts small twists in the diagram. C<kink_count($pd)>. Diagram: 0 to 64 crossings. Returns: Integer. Count of kinks. Errors: None for checked inputs. Example: C<print kink_count($pd);>.

=head2 remove_kinks

Removes all small twists from the diagram. C<my ($new, $extra) = remove_kinks($pd)>. Diagram: 0 to 64 crossings. Returns: A list of two values: a PdCode object (the diagram without kinks) and an integer (the count of extra crossing-free circles that the removal leaves out of the diagram). Call it in list context. Errors: C<InvalidInput>: A smoothing in the work does not give a valid diagram. Example: C<my ($out, $extra) = remove_kinks($pd);>.

=head2 mirror

Switches every crossing to give the mirror image. C<mirror($pd)>. Diagram: 0 to 64 crossings. Returns: PdCode object. A new diagram with each crossing changed. The labels stay. Errors: None for checked inputs. Example: C<my $m = mirror($pd);>.

=head2 is_plus_adequate

Tests whether each crossing joins distinct circles in the all-A smoothing. C<is_plus_adequate($pd)>. Diagram: 0 to 64 crossings. Returns: Boolean. Errors: None for checked inputs. Example: C<print is_plus_adequate($pd);>.

=head2 is_minus_adequate

Tests whether each crossing joins distinct circles in the all-B smoothing. C<is_minus_adequate($pd)>. Diagram: 0 to 64 crossings. Returns: Boolean. Errors: None for checked inputs. Example: C<print is_minus_adequate($pd);>.

=head2 all_a_state_circles

Counts circles after all-A smoothing. C<all_a_state_circles($pd)>. Diagram: 0 to 64 crossings. Returns: Integer. Count of circles. The empty diagram gives 1. Errors: None for checked inputs. Example: C<print all_a_state_circles($pd);>.

=head2 all_b_state_circles

Counts circles after all-B smoothing. C<all_b_state_circles($pd)>. Diagram: 0 to 64 crossings. Returns: Integer. Count of circles. The empty diagram gives 1. Errors: None for checked inputs. Example: C<print all_b_state_circles($pd);>.

=head2 fox_coloring_count

C<fox_coloring_count($pd, $p)>. Diagram: 0 to 64 crossings. C<p>: integer; a prime from 2 to 65535. Returns: Integer, or a Math::BigInt object above 2^31. The count of colourings, with the one-colour ones. The unknot gives C<p>. Errors: C<InvalidInput>: C<p> is not a prime below 65536 (error name C<p>). C<NoValue>: The count does not fit 128 bits. Example: C<print fox_coloring_count($pd, 3);>.

=head2 fox_coloring_count_mod

C<fox_coloring_count_mod($pd, $n)>. Diagram: 0 to 64 crossings. C<n>: integer; 2 to 65535; not only a prime. Returns: Integer, or a Math::BigInt object above 2^31. The count of colourings, with the one-colour ones. The unknot gives C<n>. Errors: C<InvalidInput>: C<n> is outside 2 to 65535 (error name C<n>). C<NoValue>: The count does not fit 128 bits. Example: C<print fox_coloring_count_mod($pd, 3);>.

=head2 is_fox_colorable

Tests whether a colouring modulo C<n> uses at least two colours. C<is_fox_colorable($pd, $n)>. Diagram: 0 to 64 crossings. C<n>: integer; 2 to 65535. Returns: Boolean. True when a colouring with two or more colours exists. Errors: C<InvalidInput>: C<n> is outside 2 to 65535 (error name C<n>). Example: C<print is_fox_colorable($pd, 3);>.

=head2 is_tricolorable

Tests whether a Fox 3-colouring uses at least two colours. C<is_tricolorable($pd)>. Diagram: 0 to 64 crossings. Returns: Boolean. Errors: None for checked inputs. Example: C<print is_tricolorable($pd);>.

=head1 ERRORS

A failed call throws an object derived from C<Math::RiceMath::Knots::Error>. Capture C<$@> at once after C<eval>. Check C<ref> and C<isa> before reading methods. C<Math::RiceMath::Knots::Error::InvalidInput> means that an argument breaks a rule. Examples include invalid constructors, component indices, moduli, strand counts, and crossing limits. Methods C<kind>, C<name>, C<reason> and C<message> read fields with those names. C<kind> is C<InvalidInput>. C<name> identifies the argument. Correct the argument. C<Math::RiceMath::Knots::Error::NoValue> means that arithmetic, polynomial size, or braid work exceeds a limit. C<kind> is C<NoValue>. Methods C<reason> and C<message> explain the failure. C<name> is undefined. Use a smaller input. An intermediate overflow can fail even when the final value would fit. Both classes inherit C<new> to build an object from named fields. C<InvalidInput-E<gt>throw(name, reason)> and C<NoValue-E<gt>throw(reason)> throw an object. C<stringify> and string conversion return C<message>. A wrong Perl argument type can cause a Perl fault instead of one of these objects.

=head1 NUMBER TYPES AND ACCURACY

Every result is exact. The largest numerical error is 0. There are no floating-point calculations. Do not convert exact results to floating-point numbers. Counts, writhe, linking number and exponent sum are Perl integers. A knot determinant is a string of decimal digits. Fox counts above 2^31 are L<Math::BigInt> objects; smaller counts are integers. Boolean results are Perl truth values. Test them for truth. C<LaurentPoly> holds at most 128 signed 64-bit coefficients, with signed 32-bit powers. C<Poly2> uses signed 64-bit coefficients. Its v powers are -32 to 31. Its z powers are -12 to 19. Overflow fails instead of rounding or wrapping. The tests compare exact results and errors with independently generated references. The Kauffman bracket and HOMFLY-PT costs grow fast with the crossing count. Crossing limits do not bound run time. Handle reduction is not a canonical normal form.

=head1 SEE ALSO

L<Math::RiceMath>, L<Math::RiceMath::Knots::Braid>, L<Math::RiceMath::Knots::Pd>, L<Math::RiceMath::Knots::Poly>, L<Math::RiceMath::Knots::Diagram>, L<Math::RiceMath::Knots::Braids>, L<Math::RiceMath::Knots::Bracket>, L<Math::RiceMath::Knots::Alexander>, L<Math::RiceMath::Knots::Homfly>, L<Math::RiceMath::Knots::Colorings>, L<Math::RiceMath::Knots::Dehornoy>, L<Math::RiceMath::Knots::Moves>, L<Math::RiceMath::Knots::Error>. L<Perl guide|https://github.com/ricemath/ricemath-knots/blob/HEAD/docs/perl.md>, L<RiceMath|https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-knots/issues>. Read the module page at L<https://metacpan.org/pod/Math::RiceMath::Knots>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the distribution LICENSE file. L<https://justanyone.com> is the author's home page.

=cut
