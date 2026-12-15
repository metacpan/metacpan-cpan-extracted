package Math::RiceMath::Dimensional::Error;

use 5.020;
use strict;
use warnings;
use overload q{""} => sub { my ($self) = @_; return $self->{message} }, fallback => 1;

our $VERSION = 'v0.1.1';

sub new {
    my ( $class, %field ) = @_;
    return bless {%field}, $class;
}

sub throw {
    my ( $class, %field ) = @_;
    die $class->new(%field);    ## no critic (ErrorHandling::RequireCarping) -- Throw the typed error object intact.
}

sub kind    { my ($self) = @_; return $self->{kind} }
sub message { my ($self) = @_; return $self->{message} }
sub name    { my ($self) = @_; return $self->{name} }
sub reason  { my ($self) = @_; return $self->{reason} }

package Math::RiceMath::Dimensional::Error::InvalidInput;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the variants in the named error module.

use parent -norequire, 'Math::RiceMath::Dimensional::Error';

sub new {
    my ( $class, %f ) = @_;
    return $class->SUPER::new(
        %f,
        kind    => 'InvalidInput',
        message => "invalid input $f{name}: $f{reason}"
    );
}

package Math::RiceMath::Dimensional::Error::NoValue;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the variants in the named error module.

use parent -norequire, 'Math::RiceMath::Dimensional::Error';

sub new {
    my ( $class, %f ) = @_;
    return $class->SUPER::new( %f, kind => 'NoValue', message => "no value: $f{reason}" );
}

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Error - Typed errors (C<InvalidInput>, C<NoValue>) with the Rust C<Display> text

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Error; my $error = Math::RiceMath::Dimensional::Error::InvalidInput->new( name => 'mu', reason => 'must be finite and greater than 0'); print $error->message;

=head1 DESCRIPTION

Catch typed errors. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Error> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
