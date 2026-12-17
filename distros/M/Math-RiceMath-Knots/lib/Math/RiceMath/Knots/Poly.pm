package Math::RiceMath::Knots::Poly;

use strict;
use warnings;
use Math::BigInt;
use Math::RiceMath::Knots::Error;

our $VERSION = 'v0.1.2';
my $NO      = 'Math::RiceMath::Knots::Error::NoValue';
my $INVALID = 'Math::RiceMath::Knots::Error::InvalidInput';
my %LIMIT   = map { $_ => Math::BigInt->new(2)->bpow( $_ - 1 ) } ( 64, 128 );

sub checked {
    my ( $n, $bits ) = @_;
    $bits //= 64;
    if ( $n < -$LIMIT{$bits} || $n >= $LIMIT{$bits} ) {
        $NO->throw('integer overflow');
    }
    return $n->bstr;
}

sub add {
    my ( $a, $b, $bits ) = @_;
    return checked( Math::BigInt->new($a)->badd($b), $bits );
}

sub mul {
    my ( $a, $b, $bits ) = @_;
    return checked( Math::BigInt->new($a)->bmul($b), $bits );
}

## no critic (Modules::ProhibitMultiplePackages) -- both Rust polynomial types share one module
package Math::RiceMath::Knots::Poly::LaurentPoly;

sub zero { my ($class) = @_; return bless { low => 0, len => 0, coeffs => [] }, $class }

sub new {
    my ( $class, $low, $coefficients ) = @_;
    return $class->zero if !defined $low;
    return $class->from_coefficients( $low, $coefficients );
}
sub one { my ($class) = @_; return $class->monomial( 1, 0 ) }

sub monomial {
    my ( $class, $coefficient, $exponent ) = @_;
    return $class->_build( $exponent, [$coefficient] );
}

sub from_coefficients {
    my ( $class, $low, $coefficients ) = @_;
    my $p = eval { $class->_build( $low, $coefficients ) };
    return $p if $p;
    return $INVALID->throw( 'coefficients', 'too many terms or an exponent above i32' );
}

sub _build {
    my ( $class, $low, $raw ) = @_;
    my @c = map { Math::RiceMath::Knots::Poly::checked( Math::BigInt->new($_) ) } @{$raw};
    while ( @c && $c[0] == 0 ) { shift @c; $low++ }
    pop @c while @c && $c[-1] == 0;
    return $class->zero if !@c;
    if ( @c > 128 || $low < -2147483648 || $low + @c - 1 > 2147483647 ) {
        $NO->throw('the polynomial has more terms than LAURENT_TERMS');
    }
    return bless { low => $low, len => scalar @c, coeffs => \@c }, $class;
}
sub is_zero       { my ($s) = @_; return $s->{len} == 0 }
sub low_exponent  { my ($s) = @_; return $s->{len} ? $s->{low}                 : undef }
sub high_exponent { my ($s) = @_; return $s->{len} ? $s->{low} + $s->{len} - 1 : undef }
sub coefficients  { my ($s) = @_; return [ @{ $s->{coeffs} } ] }

sub coefficient {
    my ( $s, $exponent ) = @_;
    my $i = $exponent - $s->{low};
    return $i >= 0 && $i < $s->{len} ? $s->{coeffs}[$i] : 0;
}
sub checked_add { my ( $s, $other ) = @_; return $s->_combine( $other,  1 ) }
sub checked_sub { my ( $s, $other ) = @_; return $s->_combine( $other, -1 ) }

sub _combine {
    my ( $s, $other, $sign ) = @_;
    return ref($s)->_build( $s->{low}, $s->{coeffs} ) if $other->is_zero;
    return $other->checked_scale($sign)               if $s->is_zero;
    my $low = $s->{low} < $other->{low} ? $s->{low} : $other->{low};
    my @out;
    for my $pair ( [ $s, 1 ], [ $other, $sign ] ) {
        my ( $p, $factor ) = @{$pair};
        for my $i ( 0 .. $p->{len} - 1 ) {
            my $at = $p->{low} - $low + $i;
            $NO->throw('the polynomial has more terms than LAURENT_TERMS') if $at >= 256;
            $out[$at] = Math::RiceMath::Knots::Poly::add( $out[$at] // 0,
                Math::RiceMath::Knots::Poly::mul( $p->{coeffs}[$i], $factor ) );
        }
    }
    return ref($s)->_build( $low, [ map { $_ // 0 } @out ] );
}

sub checked_scale {
    my ( $s, $c ) = @_;
    return
        ref($s)
        ->_build( $s->{low},
        [ map { Math::RiceMath::Knots::Poly::mul( $_, $c ) } @{ $s->{coeffs} } ] );
}

sub checked_mul {
    my ( $s, $other ) = @_;
    return ref($s)->zero if $s->is_zero || $other->is_zero;
    my @out = (0) x ( $s->{len} + $other->{len} - 1 );
    for my $i ( 0 .. $s->{len} - 1 ) {
        for my $j ( 0 .. $other->{len} - 1 ) {
            my $term = Math::RiceMath::Knots::Poly::mul( $s->{coeffs}[$i], $other->{coeffs}[$j] );
            $out[ $i + $j ] = Math::RiceMath::Knots::Poly::add( $out[ $i + $j ], $term );
        }
    }
    return ref($s)->_build( $s->{low} + $other->{low}, \@out );
}

sub shifted {
    my ( $s, $k ) = @_;
    return ref($s)->_build( $s->{low} + $k, $s->{coeffs} );
}

sub evaluate {
    my ( $s, $t ) = @_;
    return 0 if $s->is_zero;
    $INVALID->throw( 't', 'a negative exponent needs t = 1 or t = -1' )
        if $s->{low} < 0 && $t != 1 && $t != -1;
    my $acc = 0;
    for my $c ( reverse @{ $s->{coeffs} } ) {
        $acc = Math::RiceMath::Knots::Poly::add( Math::RiceMath::Knots::Poly::mul( $acc, $t, 128 ),
            $c, 128 );
    }
    my $factor = 1;
    if    ( $t == 1 || $t == -1 )       { $factor = $s->{low} % 2 ? $t : 1 }
    elsif ( $t == 0 && $s->{low} != 0 ) { $factor = 0 }
    else {
        for ( 1 .. abs $s->{low} ) {
            $factor = Math::RiceMath::Knots::Poly::mul( $factor, $t, 128 );
        }
    }
    return Math::RiceMath::Knots::Poly::mul( $acc, $factor, 128 );
}

package Math::RiceMath::Knots::Poly::Poly2;

sub new { my ($class) = @_; return $class->zero }

sub zero {
    my ($class) = @_;
    return bless { coeffs => [ map { [ (0) x 32 ] } 1 .. 64 ] }, $class;
}

sub one {
    my ($class) = @_;
    my $p = $class->zero;
    $p->add_term( 1, 0, 0 );
    return $p;
}

sub _inside {
    my ( $v, $z ) = @_;
    return $v >= -32 && $v <= 31 && $z >= -12 && $z <= 19;
}

sub add_term {
    my ( $s, $coefficient, $v_exp, $z_exp ) = @_;
    return                                                   if $coefficient == 0;
    $NO->throw('an exponent is outside the window of Poly2') if !_inside( $v_exp, $z_exp );
    my $row = $s->{coeffs}[ $v_exp + 32 ];
    $row->[ $z_exp + 12 ] = Math::RiceMath::Knots::Poly::add( $row->[ $z_exp + 12 ], $coefficient );
    return;
}

sub coefficient {
    my ( $s, $v_exp, $z_exp ) = @_;
    return _inside( $v_exp, $z_exp ) ? $s->{coeffs}[ $v_exp + 32 ][ $z_exp + 12 ] : 0;
}

sub checked_add {
    my ( $s, $other ) = @_;
    my $p = ref($s)->zero;
    for my $i ( 0 .. 63 ) {
        for my $j ( 0 .. 31 ) {
            $p->{coeffs}[$i][$j] = Math::RiceMath::Knots::Poly::add( $s->{coeffs}[$i][$j],
                $other->{coeffs}[$i][$j] );
        }
    }
    return $p;
}
sub is_zero { my ($s) = @_; return !defined $s->v_range }
sub v_range { my ($s) = @_; return $s->_range(1) }
sub z_range { my ($s) = @_; return $s->_range(0) }

sub _range {
    my ( $s, $v_axis ) = @_;
    my ( $low, $high );
    for my $i ( 0 .. 63 ) {
        for my $j ( 0 .. 31 ) {
            next if $s->{coeffs}[$i][$j] == 0;
            my $e = $v_axis ? $i - 32 : $j - 12;
            $low  = $e if !defined $low  || $e < $low;
            $high = $e if !defined $high || $e > $high;
        }
    }
    return defined $low ? [ $low, $high ] : undef;
}

1;
__END__

=head1 NAME

Math::RiceMath::Knots::Poly - exact LaurentPoly and Poly2 value types

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(LaurentPoly Poly2);
    my $p = LaurentPoly->new( -1, [ 1, -1, 1 ] );
    my $q = Poly2->new;
    $q->add_term( 2, 3, -1 );

=head1 DESCRIPTION

C<LaurentPoly> stores C<low>, C<len> and C<coeffs>. C<new> takes the lowest
exponent and an array reference, as does C<from_coefficients>. Both trim zeros.
C<Poly2> stores C<coeffs> as 64 rows of 32 coefficients. Its C<new> is zero.
Coefficients are exact signed 64-bit integers; evaluation uses signed 128-bit
arithmetic. Overflow throws C<Math::RiceMath::Knots::Error::NoValue>.

=head1 METHODS

Both types provide C<zero>, C<one>, C<is_zero>, C<coefficient> and C<checked_add>.
LaurentPoly also provides C<monomial(coefficient, exponent)>,
C<from_coefficients(low, coefficients)>, C<low_exponent>, C<high_exponent>,
C<coefficients>, C<checked_sub(other)>, C<checked_mul(other)>, C<checked_scale(c)>,
C<shifted(k)> and C<evaluate(t)>. Coefficients are returned as an array reference.
Zero has undefined exponent bounds. Construction rejects a trimmed span above
128, exponents outside signed 32-bit range, or coefficients outside signed
64-bit range with C<InvalidInput:coefficients>. C<monomial> rejects an out-of-range
coefficient with C<NoValue>.
Evaluation at negative powers requires C<t> equal to 1 or -1, otherwise it
throws C<InvalidInput:t>. Arithmetic returns a new polynomial.

Poly2 provides C<add_term(coefficient, v_exp, z_exp)>, which mutates its receiver,
and C<v_range> and C<z_range>, which return two-element array references or undef.
Its windows are -32 through 31 for v and -12 through 19 for z. Nonzero terms
outside those windows throw C<NoValue>; missing coefficients read as zero.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
