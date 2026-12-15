package Math::RiceMath::FiniteFieldsCodes::Types;

use strict;
use warnings;

our $VERSION = 'v0.1.1';

sub MAX_DEGREE { return 64 }
sub MAX_LEN    { return MAX_DEGREE() + 1 }

package Math::RiceMath::FiniteFieldsCodes::Factor;    ## no critic (Modules::ProhibitMultiplePackages) -- small value classes share this file by design

sub new {
    my ( $class, %arg ) = @_;
    my $self = {
        multiplicity => 0,
        len          => 0,
        coeffs       => [ (0) x Math::RiceMath::FiniteFieldsCodes::Types::MAX_LEN() ],
        %arg,
    };
    return bless $self, $class;
}

sub multiplicity {
    my ($self) = @_;
    return $self->{multiplicity};
}

sub len {
    my ($self) = @_;
    return $self->{len};
}

sub coeffs {
    my ($self) = @_;
    return $self->{coeffs};
}

sub poly {
    my ($self) = @_;
    my $len = $self->{len};
    return [] if $len > Math::RiceMath::FiniteFieldsCodes::Types::MAX_LEN();
    return [ @{ $self->{coeffs} }[ 0 .. $len - 1 ] ];
}

package Math::RiceMath::FiniteFieldsCodes::BinaryDecoded;    ## no critic (Modules::ProhibitMultiplePackages) -- small value classes share this file by design

sub new {
    my ( $class, %arg ) = @_;
    my $self = { codeword => 0, message => 0, errors => 0, %arg };
    return bless $self, $class;
}

sub codeword {
    my ($self) = @_;
    return $self->{codeword};
}

sub message {
    my ($self) = @_;
    return $self->{message};
}

sub errors {
    my ($self) = @_;
    return $self->{errors};
}

1;

__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Types - Shared result types

=head1 SYNOPSIS

    use Math::RiceMath::FiniteFieldsCodes::Types;
    my $f = Math::RiceMath::FiniteFieldsCodes::Factor->new( len => 2, coeffs => [ 1, 1 ] );

=head1 DESCRIPTION

Hash-based classes C<Factor> (C<multiplicity>, C<len>, C<coeffs>) and
C<BinaryDecoded> (C<codeword>, C<message>, C<errors>), with the field names of
the Rust types. The constants C<MAX_DEGREE> (64) and C<MAX_LEN> (65) are
defined here.

=head1 METHODS

C<new> builds an object from named fields (unnamed fields are zero); each
field has a reader of the same name. C<poly> gives the first C<len>
coefficients as an array ref, empty when C<len> is above C<MAX_LEN>.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
