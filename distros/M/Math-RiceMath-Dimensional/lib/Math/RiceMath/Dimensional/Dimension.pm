package Math::RiceMath::Dimensional::Dimension;

use 5.020;
use strict;
use warnings;
use utf8;
use Math::RiceMath::Dimensional::Error;

our $VERSION = 'v0.1.1';

sub BASE_COUNT() { return 7 }
sub BASE_SYMBOLS { return qw(M L T I Θ N J) }
sub I32_MIN      { return -2_147_483_648 }
sub I32_MAX      { return 2_147_483_647 }

my %NAMED;
my $NAMED_TEXT = <<'END';
DIMENSIONLESS 0 0 0 0 0 0 0; MASS 1 0 0 0 0 0 0; LENGTH 0 1 0 0 0 0 0; TIME 0 0 1 0 0 0 0;
CURRENT 0 0 0 1 0 0 0; TEMPERATURE 0 0 0 0 1 0 0; AMOUNT 0 0 0 0 0 1 0;
LUMINOUS_INTENSITY 0 0 0 0 0 0 1; AREA 0 2 0 0 0 0 0; VOLUME 0 3 0 0 0 0 0;
FREQUENCY 0 0 -1 0 0 0 0; SPEED 0 1 -1 0 0 0 0; ACCELERATION 0 1 -2 0 0 0 0;
FORCE 1 1 -2 0 0 0 0; PRESSURE 1 -1 -2 0 0 0 0; ENERGY 1 2 -2 0 0 0 0; POWER 1 2 -3 0 0 0 0;
DENSITY 1 -3 0 0 0 0 0; DYNAMIC_VISCOSITY 1 -1 -1 0 0 0 0; DIFFUSIVITY 0 2 -1 0 0 0 0;
SURFACE_TENSION 1 0 -2 0 0 0 0; SPECIFIC_HEAT 0 2 -2 0 -1 0 0;
THERMAL_CONDUCTIVITY 1 1 -3 0 -1 0 0; HEAT_TRANSFER_COEFFICIENT 1 0 -3 0 -1 0 0;
EXPANSION_COEFFICIENT 0 0 0 0 -1 0 0
END

for my $entry ( split /;/x, $NAMED_TEXT ) {
    my ( $n, @e ) = split ' ', $entry;
    $NAMED{$n} = \@e;
}

sub new {
    my ( $class, @exponents ) = @_;
    return bless { exponents => [ @exponents[ 0 .. BASE_COUNT - 1 ] ] }, $class;
}

sub named {
    my ( $class, $name ) = @_;
    return $class->new( @{ $NAMED{$name} } );
}

sub names { my @names = sort keys %NAMED; return @names }

sub is_dimensionless {
    my ($self) = @_;
    return !grep { $_ != 0 } @{ $self->{exponents} };
}

sub _zip_with {
    my ( $self, $other, $op ) = @_;
    my @out;
    for my $at ( 0 .. BASE_COUNT - 1 ) {
        my $v = $op->( $self->{exponents}[$at], $other->{exponents}[$at] );
        if ( $v < I32_MIN || $v > I32_MAX ) {
            Math::RiceMath::Dimensional::Error::NoValue->throw(
                reason => 'an exact result does not fit in its integer type' );
        }
        push @out, $v;
    }
    return ref($self)->new(@out);
}

sub product {
    my ( $s, $o ) = @_;
    return $s->_zip_with( $o, sub { $_[0] + $_[1] } );
}

sub quotient {
    my ( $s, $o ) = @_;
    return $s->_zip_with( $o, sub { $_[0] - $_[1] } );
}

sub power {
    my ( $s, $k ) = @_;
    return $s->_zip_with( $s, sub { $_[0] * $k } );
}
sub equals { my ( $s, $o ) = @_; return "@{ $s->{exponents} }" eq "@{ $o->{exponents} }" }

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Dimension - Seven 32-bit exponents; C<NoValue> on overflow

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Dimension; my $d = Math::RiceMath::Dimensional::Dimension->named('LENGTH');

=head1 DESCRIPTION

Store seven integer base powers in M, L, T, I, temperature, amount and luminous intensity order. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Dimension> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
