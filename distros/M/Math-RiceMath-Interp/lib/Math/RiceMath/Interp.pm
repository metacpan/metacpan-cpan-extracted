package Math::RiceMath::Interp;
use strict;
use warnings;
use Exporter 'import';
use Math::RiceMath::Interp::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @table = map { [ $_->[0], "rm_interp_$_->[0]", join q{ }, @{$_}[ 1 .. $#{$_} ] ] }
    map { [ split /:/msx, $_ ] }
    qw(check_grid:name:x:min_points check_values:name:v:len find_interval:x:t
    akima_slopes:x:y:d makima_slopes:x:y:d pchip_slopes:x:y:d
    periodic_spline_slopes:x:y:work:d cubic_spline_slopes:x:y:end:work:d
    bilinear:x:y:z:p:extrapolate bicubic_slopes:x:y:z:work:slopes
    bicubic:x:y:z:slopes:p:extrapolate);

for my $row (@table) {
    for my $single ( 0, 1 ) {
        my $name = $row->[0] . ( $single ? '_f32' : q{} );
        push @EXPORT_OK, $name;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed public function table.
        *{$name} = sub { return Math::RiceMath::Interp::FFI::invoke( $row, $single, @_ ) };
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Interp - Interpolation slopes and surface values from tabulated data

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Interp qw(pchip_slopes bilinear);

    my @x = ( 0, 1, 2, 3 );
    my @y = ( 1, 3, 5, 7 );
    my @d = (0) x 4;
    pchip_slopes( \@x, \@y, \@d );
    print 'slopes: ', join( q{ }, @d ), "\n";
    my $surface = bilinear( [ 0, 1 ], [ 0, 1 ], [ 0, 1, 1, 2 ], [ 0.5, 0.5 ], 0 );
    printf "value %.4f dx %.4f dy %.4f\n", @{$surface}{qw(value dx dy)};

=head1 DESCRIPTION

Computes PCHIP, Akima, modified Akima and cubic spline slopes in one dimension.
Computes bilinear and bicubic surface values and first derivatives in two dimensions.

The module calls the verified Rust core through the C shared library C<ricemath-interp-capi>
with L<FFI::Platypus>. See L</INSTALLATION> for prebuilt libraries and C<RICEMATH_INTERP_LIB>.

=head1 INSTALLATION

Use Perl 5.20 or later and L<FFI::Platypus> 2.00 or later. Install the prebuilt
C<ricemath-interp-capi> shared library from
L<https://github.com/ricemath/ricemath-interp/releases>. Put it in a system library directory.
Or set C<RICEMATH_INTERP_LIB> to its full path. Then install the Perl module:

    cpanm Math::RiceMath::Interp

=head1 EXPORTS

Nothing is exported by default. Select names from C<@EXPORT_OK>:

    use Math::RiceMath::Interp qw(check_grid pchip_slopes);

All functions below are in C<@EXPORT_OK>. Unsuffixed names compute in double precision. Names
with C<_f32> compute in single precision.

=head1 FUNCTIONS

Arrays are array references. Allocate output and temporary work arrays before the call.
Checks and slope functions return C<undef>. Indices start at zero. Import example names.
Precision variants reuse their double-precision example setup.

All 1-D slope functions use C<n> knots in C<$x>, finite and strictly increasing.
At least two knots are required, except where stated. C<$y> has C<n> finite values.
C<$d> has exactly C<n> entries and receives one slope per knot.
Errors: C<TooFewPoints>, C<NotIncreasing>, C<NotFinite>, C<LengthMismatch>, C<OutOfRange>.

Surface functions require at least two finite, strictly increasing knots on each axis.
C<nx> and C<ny> are the axis lengths. C<$z> has C<nx*ny> finite values in row order.
Entry C<i*ny+j> is at C<(x[i], y[j])>. The same five errors above apply.
For evaluation, C<$p> is two finite numbers: x, then y.
C<$extrapolate> is 0 to reject outside points, or 1 to extend the end piece.
Returns a hash reference of numbers: C<value>, C<dx>, C<dy> (value and first derivatives).

Use consistent units. Finite excludes NaN and infinity. Error names use the prefix
C<Math::RiceMath::Interp::Error::>. Every function can throw C<LibraryNotFound>. See L</ERRORS>.

=head2 check_grid

C<check_grid($name, $x, $min_points)> validates knots in array reference C<$x>.
C<$name> labels errors. C<$min_points> is a nonnegative whole count passed as C<size_t>.
Checks count, finiteness, then strict increase. Returns C<undef>; changes no input.
Errors: C<TooFewPoints>, C<NotIncreasing>, C<NotFinite>, C<LengthMismatch>.

    check_grid( 'x', [ 0, 1, 2, 3 ], 2 );

=head2 check_grid_f32

Same contract as L</check_grid>, with inputs and calculations in single precision.

    check_grid_f32( 'x', [ 0, 1, 2, 3 ], 2 );

=head2 check_values

C<check_values($name, $v, $len)> checks the array reference C<$v>.
C<$name> labels errors. C<$len> is the required nonnegative whole length.
Checks length, then finiteness. Returns C<undef>; changes no input.
Errors: C<LengthMismatch>, C<NotFinite>.

    check_values( 'y', [ 0, 1, 4, 9 ], 4 );

=head2 check_values_f32

Same contract as L</check_values>, with inputs and calculations in single precision.

    check_values_f32( 'y', [ 0, 1, 4, 9 ], 4 );

=head2 find_interval

C<find_interval($x, $t)> returns an integer piece index for knots C<$x> and point C<$t>.
Supply a valid grid and finite point; the core does not validate them here.
An interior knot selects the piece on its right. Outside points select an end piece.
Fewer than two knots give zero. C<LengthMismatch> is thrown for a non-array C<$x>.
There are no core calculation errors.

    my $i = find_interval( [ 0, 1, 2, 3 ], 1.5 );

=head2 find_interval_f32

Same contract as L</find_interval>, with inputs and calculations in single precision.

    my $i = find_interval_f32( [ 0, 1, 2, 3 ], 1.5 );

=head2 pchip_slopes

C<pchip_slopes($x, $y, $d)>: Makes slopes that preserve monotone data without overshoot. Uses
the 1-D slope inputs, output and errors above.

    my @d = (0) x 4;
    pchip_slopes( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ], \@d );

=head2 pchip_slopes_f32

Same contract as L</pchip_slopes>, with inputs and calculations in single precision.

    pchip_slopes_f32( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ], \@d );

=head2 akima_slopes

C<akima_slopes($x, $y, $d)>: Makes slopes from local changes in the data with the Akima weights.
Uses the 1-D slope inputs, output and errors above.

    my @d = (0) x 4;
    akima_slopes( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ], \@d );

=head2 akima_slopes_f32

Same contract as L</akima_slopes>, with inputs and calculations in single precision.

    akima_slopes_f32( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ], \@d );

=head2 makima_slopes

C<makima_slopes($x, $y, $d)>: Makes slopes with modified Akima weights to reduce overshoot on
flat parts. Uses the 1-D slope inputs, output and errors above.

    my @d = (0) x 4;
    makima_slopes( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ], \@d );

=head2 makima_slopes_f32

Same contract as L</makima_slopes>, with inputs and calculations in single precision.

    makima_slopes_f32( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ], \@d );

=head2 cubic_spline_slopes

C<cubic_spline_slopes($x, $y, $end, $work, $d)>: Makes slopes for a cubic spline with a selected
rule at each end. Uses the 1-D slope contract above. C<$work> is an array reference with at
least C<n> entries. C<$end> is a hash reference with C<kind>, C<left> and C<right>. Kind 0 means
not-a-knot. Kind 1 means natural (zero second derivatives). Kind 2 uses the supplied left and
right first derivatives. Kind 3 uses the supplied left and right second derivatives. For kinds 2
and 3, both end values must be finite. Not-a-knot uses a line for two knots and a parabola for
three knots. Extra errors: C<BufferTooShort>, C<InvalidInput>.

    my @d = (0) x 4;
    my @work = (0) x 4;
    cubic_spline_slopes( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ],
        { kind => 1, left => 0, right => 0 }, \@work, \@d );

=head2 cubic_spline_slopes_f32

Same contract as L</cubic_spline_slopes>, with inputs and calculations in single precision.

    cubic_spline_slopes_f32( [ 0, 1, 2, 3 ], [ 0, 1, 4, 9 ],
        { kind => 1, left => 0, right => 0 }, \@work, \@d );

=head2 periodic_spline_slopes

C<periodic_spline_slopes($x, $y, $work, $d)>: Makes slopes for data that repeat and join
smoothly at the ends. Uses the 1-D slope contract, with at least three knots. The first and last
C<$y> values must be exactly equal. C<$work> has at least C<2*n> entries. The period is the last
knot minus the first. Periodic end conditions do not make evaluation points wrap. Extra errors:
C<BufferTooShort>, C<InvalidInput>.

    my @d = (0) x 4;
    my @work = (0) x 8;
    periodic_spline_slopes( [ 0, 1, 2, 3 ], [ 0, 1, 0, 0 ], \@work, \@d );

=head2 periodic_spline_slopes_f32

Same contract as L</periodic_spline_slopes>, with inputs and calculations in single precision.

    periodic_spline_slopes_f32( [ 0, 1, 2, 3 ], [ 0, 1, 0, 0 ], \@work, \@d );

=head2 bilinear

C<bilinear($x, $y, $z, $p, $extrapolate)>: Finds a surface value and its slopes with bilinear
interpolation. Uses the surface inputs and result above. Extra errors: C<OutsideGrid>,
C<InvalidInput>.

    my $v = bilinear( [ 0, 1 ], [ 0, 1 ], [ 0, 1, 1, 2 ], [ 0.5, 0.5 ], 0 );

=head2 bilinear_f32

Same contract as L</bilinear>, with inputs and calculations in single precision.

    my $v = bilinear_f32( [ 0, 1 ], [ 0, 1 ], [ 0, 1, 1, 2 ], [ 0.5, 0.5 ], 0 );

=head2 bicubic_slopes

C<bicubic_slopes($x, $y, $z, $work, $slopes)>: Makes the node slopes needed for a smooth bicubic
surface. Uses the surface grid contract above. C<$work> has at least C<3*max(nx,ny)> entries.
C<$slopes> has exactly C<3*nx*ny> entries. It receives three blocks: C<zx>, C<zy>, C<zxy>. Each
block has C<nx*ny> entries in row order: x, y and mixed derivatives. Returns C<undef>. Fits
not-a-knot splines along each row and column. Extra error: C<BufferTooShort>.

    my @work = (0) x 9;
    my @slopes = (0) x 27;
    bicubic_slopes( [ 0, 1, 2 ], [ 0, 1, 2 ],
        [ 0, 0, 0, 0, 1, 2, 0, 2, 4 ], \@work, \@slopes );

=head2 bicubic_slopes_f32

Same contract as L</bicubic_slopes>, with inputs and calculations in single precision.

    bicubic_slopes_f32( [ 0, 1, 2 ], [ 0, 1, 2 ],
        [ 0, 0, 0, 0, 1, 2, 0, 2, 4 ], \@work, \@slopes );

=head2 bicubic

C<bicubic($x, $y, $z, $slopes, $p, $extrapolate)>: Finds a smooth surface value and its slopes
with a cubic patch. Uses the surface inputs and result above. C<$slopes> has C<3*nx*ny> finite
entries. Use L</bicubic_slopes> output for the same grid and values. The blocks are C<zx>,
C<zy>, C<zxy>, in that order. Extra errors: C<OutsideGrid>, C<InvalidInput>.

    # Use the grid and slopes from the bicubic_slopes example.
    my $v = bicubic( [ 0, 1, 2 ], [ 0, 1, 2 ],
        [ 0, 0, 0, 0, 1, 2, 0, 2, 4 ], \@slopes, [ 0.5, 1.5 ], 0 );

=head2 bicubic_f32

Same contract as L</bicubic>, with inputs and calculations in single precision.

    my $v = bicubic_f32( [ 0, 1, 2 ], [ 0, 1, 2 ],
        [ 0, 0, 0, 0, 1, 2, 0, 2, 4 ], \@slopes, [ 0.5, 1.5 ], 0 );

=head1 ERRORS

A nonzero C status throws a subclass of L<Math::RiceMath::Interp::Error>.
Array lengths are checked before C. Classes use C<Math::RiceMath::Interp::Error::>.

    TooFewPoints     Grid has fewer knots than required.
    NotIncreasing    Knot is not greater than its predecessor.
    NotFinite        Array entry is NaN or infinite.
    LengthMismatch   Wrong array length, or argument is not an array reference.
    BufferTooShort   Work array is shorter than required.
    InvalidInput     Invalid end/extrapolation code, nonfinite end/query, or unequal periodic ends.
    OutsideGrid      Point is outside and extrapolation is 0.
    OutOfRange       Computed slope or result is not finite in the selected type.
    NullPointer      C received a required null pointer.
    Panic            C boundary caught a Rust panic.
    UnknownError     C returned an unknown error kind.
    LibraryNotFound  Native library was not found; message explains how to set its path.
    Ok               Exists in the hierarchy; success never throws it.

Each field has a method of the same name. C<status> is the complete C status. C<kind> and
C<kind_name> are its numeric kind and text name. C<field> is the input or result name. C<reason>
is the reason text. C<position> is the zero-based C argument position, or -1 when absent.
C<$name> replaces C<field> for C<check_grid> and C<check_values>. C<expected> and C<found> are
lengths. C<index> is the invalid entry index. C<expected_value> and C<found_value> give numeric
details. Unset details are C<undef>. C<message> gives the exception text, as does string
conversion. C<LibraryNotFound> sets only C<message>.

=head1 NUMBER TYPES AND ACCURACY

Results are Perl numbers. Unsuffixed functions compute in double precision (about 16 digits).
C<_f32> functions round inputs and compute in single precision (about 7 digits).
Counts and indices are whole numbers. Use nonnegative counts.
C<min_points> crosses C as C<size_t>. C<len> checks the length in Perl.
End-condition and extrapolation codes are integers.
Coordinates and values convert to the selected C floating type, including Perl integers.
That conversion need not be exact. There is no arbitrary-precision or exact-rational API.
Numeric strings use Perl and FFI conversion. There is no separate parser or precision guarantee.
Supply numeric values.

Rust tests compare 5,872 rows with exact fractions and a second calculation at 60 digits.
About 940 rows must give errors. The largest allowed-error fractions are 0.1254 (double)
and 0.1215 (single). At most 1 passes. Tolerances are per row, not a bound for all inputs.

=head1 SEE ALSO

L<Math::RiceMath::Interp::Error>, L<Math::RiceMath::Interp::FFI>, L<Math::RiceMath>,
L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-interp/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>.

=head1 SUPPORT

Report a fault or ask a question at L<https://github.com/ricemath/ricemath-interp/issues>. The
CPAN documentation is at L<https://metacpan.org/pod/Math::RiceMath::Interp>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under C<MIT OR Apache-2.0>, at your option.
See LICENSE for both texts. Author's home page: L<https://justanyone.com>.

=cut
