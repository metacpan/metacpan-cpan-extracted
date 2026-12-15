package Math::RiceMath::UnitsGlue::Dimension;

use strict;
use warnings;
use Math::RiceMath::UnitsGlue::Error;

sub BASE_COUNT { return 7; }
sub BASE_UNITS { return [qw(kg m s A K mol cd)]; }

sub new {
    my ( $class, @exponents ) = @_;
    @exponents = (0) x 7 if !@exponents;
    return bless { exponents => \@exponents }, $class;
}
sub DIMENSIONLESS      { return shift->new( 0,  0,  0, 0, 0, 0, 0 ); }
sub MASS               { return shift->new( 1,  0,  0, 0, 0, 0, 0 ); }
sub LENGTH             { return shift->new( 0,  1,  0, 0, 0, 0, 0 ); }
sub TIME               { return shift->new( 0,  0,  1, 0, 0, 0, 0 ); }
sub CURRENT            { return shift->new( 0,  0,  0, 1, 0, 0, 0 ); }
sub TEMPERATURE        { return shift->new( 0,  0,  0, 0, 1, 0, 0 ); }
sub AMOUNT             { return shift->new( 0,  0,  0, 0, 0, 1, 0 ); }
sub LUMINOUS_INTENSITY { return shift->new( 0,  0,  0, 0, 0, 0, 1 ); }
sub AREA               { return shift->new( 0,  2,  0, 0, 0, 0, 0 ); }
sub VOLUME             { return shift->new( 0,  3,  0, 0, 0, 0, 0 ); }
sub SPEED              { return shift->new( 0,  1, -1, 0, 0, 0, 0 ); }
sub FORCE              { return shift->new( 1,  1, -2, 0, 0, 0, 0 ); }
sub PRESSURE           { return shift->new( 1, -1, -2, 0, 0, 0, 0 ); }
sub ENERGY             { return shift->new( 1,  2, -2, 0, 0, 0, 0 ); }
sub POWER              { return shift->new( 1,  2, -3, 0, 0, 0, 0 ); }

sub is_dimensionless {
    my ($self) = @_;
    return !grep { $_ != 0 } @{ $self->{exponents} };
}

sub _checked {
    my ($value) = @_;
    if ( $value < -2147483648 || $value > 2147483647 ) {
        Math::RiceMath::UnitsGlue::Error::NoValue->new(
            reason => 'an exact result does not fit in its integer type' )->throw;
    }
    return $value;
}

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::UnitsGlue::Error::InvalidInput->new( name => $name, reason => $reason )
        ->throw;
}

sub mul {
    my ( $self, $other ) = @_;
    return
        ref($self)
        ->new( map { _checked( $self->{exponents}[$_] + $other->{exponents}[$_] ) } 0 .. 6 );
}

sub div {
    my ( $self, $other ) = @_;
    return
        ref($self)
        ->new( map { _checked( $self->{exponents}[$_] - $other->{exponents}[$_] ) } 0 .. 6 );
}
sub powi { my ( $self, $p ) = @_; return $self->pow_ratio( $p, 1 ); }

sub pow_ratio {
    my ( $self, $p, $q ) = @_;
    use integer;
    _invalid( 'q', 'must not be 0' ) if $q == 0;
    my @result;
    for my $x ( @{ $self->{exponents} } ) {
        my $e = _checked( $x * $p );
        _checked( -$e )                                                    if $q == -1;
        _invalid( 'self', 'the power is not integral for this dimension' ) if $e % $q != 0;
        push @result, _checked( $e / $q );
    }
    return ref($self)->new(@result);
}

1;
__END__
=head1 NAME

Math::RiceMath::UnitsGlue::Dimension - checked SI dimension exponents

=head1 SYNOPSIS

    my $area = Math::RiceMath::UnitsGlue::Dimension->LENGTH->powi(2);

=head1 DESCRIPTION

C<new(m,l,t,i,theta,n,j)> stores C<exponents> in kg, m, s, A, K, mol, cd order.
No arguments gives DIMENSIONLESS. Named constructors match the Rust constants:
MASS, LENGTH, TIME, CURRENT, TEMPERATURE, AMOUNT, LUMINOUS_INTENSITY, AREA,
VOLUME, SPEED, FORCE, PRESSURE, ENERGY and POWER. Each returns a fresh object.
C<is_dimensionless> tests for zero exponents. C<mul(other)>, C<div(other)>,
C<powi(p)> and C<pow_ratio(p,q)> return new dimensions. Intermediate results
must fit i32; a rational power must be integral and q must not be zero.
Failures throw the Rust-compatible InvalidInput or NoValue error object.
C<BASE_COUNT> gives seven; C<BASE_UNITS> returns a fresh array of SI symbols.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
