package Math::RiceMath::UnitsGlue::Convert;

use strict;
use warnings;
use Math::RiceMath::UnitsGlue::Error;
use Math::RiceMath::UnitsGlue::Rational;
use Math::RiceMath::UnitsGlue::Unit;
use Math::RiceMath::UnitsGlue::Algebra;

my $ERR  = 'Math::RiceMath::UnitsGlue::Error';
my $UNIT = 'Math::RiceMath::UnitsGlue::Unit';
my $ALG  = 'Math::RiceMath::UnitsGlue::Algebra';
my $INF  = 9**9**9;

sub _no_value {
    my ($reason) = @_;
    return "${ERR}::NoValue"->new( reason => $reason )->throw;
}

# One IEEE operation result in the type: f32 rounds to single precision.
sub _round {
    my ( $x, $type ) = @_;
    return $type eq 'f32' ? unpack( 'f', pack( 'f', $x ) ) : $x;
}

sub _finite { my ($x) = @_; return $x == $x && abs($x) < $INF; }

sub convert {
    my ( $value, $from, $to, $type ) = @_;
    $type //= 'f64';
    $value = _round( $value, $type );
    if ( !_finite($value) ) {
        "${ERR}::InvalidInput"->new( name => 'value', reason => 'must be finite' )->throw;
    }
    my $c = $ALG->can('conversion')->( $from, $to );
    my $r = $UNIT->can('scaled_value')->( $c->ratio, $c->pi, $type );
    my $x = $type eq 'f32' ? $c->zero->to_f32 : $c->zero->to_f64;
    _no_value('the zero point is not a finite value of the type') if !defined $x;
    my $y = _round( _round( $value - $x, $type ) * $r, $type );
    _no_value('the result is not a finite value of the type') if !_finite($y);
    return $y;
}

sub convert_exact {
    my ( $value, $from, $to ) = @_;
    my $c = $ALG->can('conversion')->( $from, $to );
    _no_value('the conversion contains a nonzero power of pi') if $c->pi != 0;
    return $value->checked_sub( $c->zero )->checked_mul( $c->ratio );
}

1;

__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Convert - convert a value between units of one dimension

=head1 SYNOPSIS

    my $c = Math::RiceMath::UnitsGlue::Convert::convert( 32, $degF, $degC );

=head1 DESCRIPTION

A port of the Rust module C<convert>, in the same operation order.
C<convert(value, from, to, type)> computes C<(value - zero) * ratio> in the
type (C<f64>, the default, or C<f32>). It throws C<InvalidInput> (C<value>)
for NaN or infinity, then C<DimensionMismatch> or C<NoValue>.
C<convert_exact(value, from, to)> takes and returns a C<Rational> and throws
C<NoValue> for a nonzero power of pi or an integer overflow.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
