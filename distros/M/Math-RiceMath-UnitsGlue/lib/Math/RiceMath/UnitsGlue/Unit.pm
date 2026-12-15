package Math::RiceMath::UnitsGlue::Unit;

use strict;
use warnings;
use Math::BigFloat;
use Math::RiceMath::UnitsGlue::Error;
use Math::RiceMath::UnitsGlue::Dimension;
use Math::RiceMath::UnitsGlue::Rational;

my $DIM = 'Math::RiceMath::UnitsGlue::Dimension';
my $RAT = 'Math::RiceMath::UnitsGlue::Rational';
my $ERR = 'Math::RiceMath::UnitsGlue::Error';

sub MAX_UNIT_PI  { return 4; }
sub MAX_PI_POWER { return 8; }

my $PI = '3.14159265358979323846264338327950288419716939937510';

# Smallest normal values of f64 and f32.
my %MIN_POSITIVE = ( f64 => 2**-1022, f32 => 2**-126 );

sub _no_value {
    my ($reason) = @_;
    return "${ERR}::NoValue"->new( reason => $reason )->throw;
}

sub _not_finite_value {
    return _no_value('the result is not a finite normal value of the type');
}

# pi**k rounded to nearest in the type; undef outside -8..8.
sub pi_power {
    my ( $k, $type ) = @_;
    return if abs($k) > MAX_PI_POWER();
    my $p = Math::BigFloat->new($PI)->bpow( $k, 60 );
    my $v = 0 + $p->bstr;
    return $type eq 'f32' ? unpack( 'f', pack( 'f', $v ) ) : $v;
}

sub _to_float {
    my ( $r, $type ) = @_;
    return $type eq 'f32' ? $r->to_f32 : $r->to_f64;
}

sub _finite_normal {
    my ( $y, $type ) = @_;
    return abs($y) < 9**9**9 && abs($y) >= $MIN_POSITIVE{$type};
}

# r * pi**pi in the type for |pi| <= 8; NoValue when a step is not finite normal.
sub scaled_value {
    my ( $r, $pi, $type ) = @_;
    my $x = _to_float( $r, $type );
    _not_finite_value() if !defined $x;
    return $x           if $pi == 0;
    _not_finite_value() if abs($pi) > MAX_PI_POWER();
    my $y = $x * pi_power( $pi, $type );
    $y = unpack( 'f', pack( 'f', $y ) ) if $type eq 'f32';
    _not_finite_value() if !_finite_normal( $y, $type );
    return $y;
}

sub factor_value {
    my ( $r, $pi, $type ) = @_;
    _no_value('the power of pi of the unit is larger than 4') if abs($pi) > MAX_UNIT_PI();
    return scaled_value( $r, $pi, $type );
}

sub from_parts {    ## no critic (Subroutines::ProhibitManyArgs) -- The signature is the Rust Unit::from_parts, five fields.
    my ( $class, $dimension, $factor, $pi, $offset, $value ) = @_;
    return bless {
        dimension => $dimension,
        factor    => $factor,
        pi        => $pi,
        offset    => $offset,
        value     => $value,
        },
        $class;
}

sub ONE {
    my ($class) = @_;
    return $class->from_parts( $DIM->DIMENSIONLESS, $RAT->ONE, 0, $RAT->ZERO, 1.0 );
}

sub new {
    my ( $class, $dimension, $factor, $pi ) = @_;
    if ( !$factor->is_positive ) {
        "${ERR}::InvalidInput"->new( name => 'factor', reason => 'must be greater than 0' )->throw;
    }
    my $value = factor_value( $factor, $pi, 'f64' );
    return $class->from_parts( $dimension, $factor, $pi, $RAT->ZERO, $value );
}

sub dimension { my ($self) = @_; return $self->{dimension}; }
sub factor    { my ($self) = @_; return $self->{factor}; }
sub pi        { my ($self) = @_; return $self->{pi}; }
sub offset    { my ($self) = @_; return $self->{offset}; }
sub value     { my ($self) = @_; return $self->{value}; }
sub is_affine { my ($self) = @_; return !$self->{offset}->is_zero; }

package Math::RiceMath::UnitsGlue::Conversion;    ## no critic (Modules::ProhibitMultiplePackages) -- Classes of one Rust module share the authorized file.

use strict;
use warnings;

sub new {
    my ( $class, $ratio, $pi, $zero ) = @_;
    return bless { ratio => $ratio, pi => $pi, zero => $zero }, $class;
}
sub ratio { my ($self) = @_; return $self->{ratio}; }
sub pi    { my ($self) = @_; return $self->{pi}; }
sub zero  { my ($self) = @_; return $self->{zero}; }

1;

__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Unit - exact unit with a factor, a power of pi and an offset

=head1 SYNOPSIS

    my $u = Math::RiceMath::UnitsGlue::Unit->new( $dimension, $rational, 0 );
    my $f = $u->value;

=head1 DESCRIPTION

A port of the Rust C<Unit> and C<Conversion>. A value v in a unit is
C<(v + offset) * factor * pi**pi> in the coherent SI unit of its dimension.
C<new(dimension, factor, pi)> makes a linear unit: it throws C<InvalidInput>
(C<factor>) when the factor is not greater than 0 and C<NoValue> when
C<|pi| E<gt> 4>, or when the factor is not a finite normal C<f64>.
C<ONE> is the pure number 1. C<from_parts(dimension, factor, pi, offset,
value)> builds a table unit. Accessors: C<dimension>, C<factor>, C<pi>,
C<offset>, C<value> and C<is_affine>.

C<factor_value(r, pi, type)> and C<scaled_value(r, pi, type)> are functions
(type C<f64> or C<f32>): C<r> rounded to nearest times C<pi**pi> rounded to
nearest, rounded again. C<pi_power(k, type)> gives C<pi**k> for C<k> in
-8 to 8, else undef. C<MAX_UNIT_PI> is 4 and C<MAX_PI_POWER> is 8.

The class C<Math::RiceMath::UnitsGlue::Conversion> has C<new(ratio, pi,
zero)> and the accessors C<ratio>, C<pi> and C<zero>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
