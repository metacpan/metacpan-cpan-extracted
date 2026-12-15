package Math::RiceMath::Gum::Error;

use strict;
use warnings;
use Carp qw(croak);

our $VERSION = 'v0.1.1';

use overload
    q{""}    => sub { $_[0]->message },
    fallback => 1;

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

sub throw {
    my ( $class, %arg ) = @_;
    Carp::croak $class->new(%arg);
}

sub kind    { my ($self) = @_; return $self->{kind} }
sub message { my ($self) = @_; return $self->{message} }

package Math::RiceMath::Gum::Error::InvalidInput;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust Error variant in one module
use parent -norequire, 'Math::RiceMath::Gum::Error';

sub throw {
    my ( $class, $name, $reason ) = @_;
    Carp::croak $class->new(
        kind    => 'InvalidInput',
        name    => $name,
        reason  => $reason,
        message => "invalid input $name: $reason",
    );
}

sub name   { my ($self) = @_; return $self->{name} }
sub reason { my ($self) = @_; return $self->{reason} }

package Math::RiceMath::Gum::Error::NoValue;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust Error variant in one module
use parent -norequire, 'Math::RiceMath::Gum::Error';

sub throw {
    my ( $class, $reason ) = @_;
    Carp::croak $class->new( kind => 'NoValue', reason => $reason, message => "no value: $reason" );
}

sub reason { my ($self) = @_; return $self->{reason} }

package Math::RiceMath::Gum::Error::NoConvergence;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust Error variant in one module
use parent -norequire, 'Math::RiceMath::Gum::Error';

sub throw {
    my ( $class, $reason ) = @_;
    Carp::croak $class->new(
        kind    => 'NoConvergence',
        reason  => $reason,
        message => "no convergence: $reason",
    );
}

sub reason { my ($self) = @_; return $self->{reason} }

1;

__END__

=head1 NAME

Math::RiceMath::Gum::Error - the error classes of the functions

=head1 SYNOPSIS

    use Math::RiceMath::Gum::Error;
    eval { Math::RiceMath::Gum::Error::NoValue->throw('why') };
    print "$@";    # no value: why

=head1 DESCRIPTION

One class per variant of the Rust C<Error>: C<InvalidInput> (fields C<name>
and C<reason>), C<NoValue> and C<NoConvergence> (field C<reason>). Each is a
subclass of C<Math::RiceMath::Gum::Error>. An object stringifies to the text
of the Rust C<Display>.

=head1 METHODS

=head2 throw

Dies with a new object of the class.

=head2 kind

The variant name.

=head2 message

The text of the error.

=head2 name

The argument name (C<InvalidInput> only).

=head2 reason

What is wrong.

=cut
