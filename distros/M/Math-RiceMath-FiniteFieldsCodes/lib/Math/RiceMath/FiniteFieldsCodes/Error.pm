package Math::RiceMath::FiniteFieldsCodes::Error;

use strict;
use warnings;
use Carp qw(croak);

our $VERSION = 'v0.1.1';

use overload
    q{""}    => sub { my ($self) = @_; return $self->message },
    q{bool}  => sub {1},
    fallback => 1;

sub new {
    my ( $class, %arg ) = @_;
    my $self = { kind => $class->_kind, %arg };
    return bless $self, $class;
}

sub throw {
    my ( $class, %arg ) = @_;
    return croak( $class->new(%arg) );
}

sub kind { my ($self) = @_; return $self->{kind} }

sub _kind {
    my ($class) = @_;
    my ($kind)  = $class =~ m{ ([^:]+) \z }xms;
    return $kind;
}

sub message { return 'error' }

## no critic (Modules::ProhibitMultiplePackages) -- one class per Rust Error variant, kept in one file
package Math::RiceMath::FiniteFieldsCodes::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::FiniteFieldsCodes::Error';
sub name    { my ($self) = @_; return $self->{name} }
sub reason  { my ($self) = @_; return $self->{reason} }
sub message { my ($self) = @_; return "invalid input $self->{name}: $self->{reason}" }

package Math::RiceMath::FiniteFieldsCodes::Error::BufferTooSmall;
use parent -norequire, 'Math::RiceMath::FiniteFieldsCodes::Error';
sub name   { my ($self) = @_; return $self->{name} }
sub needed { my ($self) = @_; return $self->{needed} }

sub message {
    my ($self) = @_;
    return "output $self->{name} is too short: $self->{needed} entries needed";
}

package Math::RiceMath::FiniteFieldsCodes::Error::NoInverse;
use parent -norequire, 'Math::RiceMath::FiniteFieldsCodes::Error';
sub message { return 'no inverse' }

package Math::RiceMath::FiniteFieldsCodes::Error::NoValue;
use parent -norequire, 'Math::RiceMath::FiniteFieldsCodes::Error';
sub reason  { my ($self) = @_; return $self->{reason} }
sub message { my ($self) = @_; return "no value: $self->{reason}" }

package Math::RiceMath::FiniteFieldsCodes::Error::Overflow;
use parent -norequire, 'Math::RiceMath::FiniteFieldsCodes::Error';
sub reason  { my ($self) = @_; return $self->{reason} }
sub message { my ($self) = @_; return "overflow: $self->{reason}" }

package Math::RiceMath::FiniteFieldsCodes::Error::DecodingFailure;
use parent -norequire, 'Math::RiceMath::FiniteFieldsCodes::Error';
sub message { return 'no codeword within the correction radius' }

1;

__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Error - Error classes of the port

=head1 SYNOPSIS

    use Math::RiceMath::FiniteFieldsCodes::Error;
    Math::RiceMath::FiniteFieldsCodes::Error::InvalidInput->throw(
        name => 'p', reason => 'must be a prime' );

=head1 DESCRIPTION

The base class has one subclass for each variant of the Rust C<Error>:
C<InvalidInput>, C<BufferTooSmall>, C<NoInverse>, C<NoValue>, C<Overflow>
and C<DecodingFailure>. An object stringifies to the text of the Rust
C<Display>.

=head1 METHODS

C<new> builds an object from named fields, C<throw> builds it and dies with it,
C<kind> gives the variant name and C<message> the text. C<name>, C<reason> and
C<needed> read the field of the same name.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
