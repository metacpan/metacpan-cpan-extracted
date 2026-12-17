package Math::RiceMath::Cgt::Error;

use strict;
use warnings;

use overload
    q{""}    => \&to_string,
    q{bool}  => sub { return 1 },
    fallback => 1;

our $VERSION = 'v0.1.2';

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

sub throw {
    my ( $class, %arg ) = @_;
    die $class->new(%arg);    ## no critic (ErrorHandling::RequireCarping) -- Preserve the typed exception object.
}

sub kind      { my ($self) = @_; return $self->{kind} }
sub message   { my ($self) = @_; return $self->{message} }
sub to_string { my ($self) = @_; return $self->{message} }

package Math::RiceMath::Cgt::Error::InvalidInput;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep both variants in the authorized error module.

use strict;
use warnings;

use parent -norequire, 'Math::RiceMath::Cgt::Error';

sub new {
    my ( $class, %arg )    = @_;
    my ( $name,  $reason ) = @arg{qw(name reason)};
    return bless {
        kind    => 'InvalidInput',
        name    => $name,
        reason  => $reason,
        message => "invalid input $name: $reason",
    }, $class;
}

sub name   { my ($self) = @_; return $self->{name} }
sub reason { my ($self) = @_; return $self->{reason} }

package Math::RiceMath::Cgt::Error::NoValue;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep both variants in the authorized error module.

use strict;
use warnings;

use parent -norequire, 'Math::RiceMath::Cgt::Error';

sub new {
    my ( $class, %arg ) = @_;
    return bless {
        kind    => 'NoValue',
        reason  => $arg{reason},
        message => "no value: $arg{reason}",
    }, $class;
}

sub reason { my ($self) = @_; return $self->{reason} }

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Error - Error classes of the Cgt functions

=head1 SYNOPSIS

    Math::RiceMath::Cgt::Error::InvalidInput->throw(
        name => 'exp', reason => 'too large' );

=head1 DESCRIPTION

The base class has one subclass for each variant of the Rust C<Error>:
C<InvalidInput> (fields C<name> and C<reason>) and C<NoValue> (field
C<reason>). An object stringifies to the Rust C<Display> text, for example
C<invalid input exp: too large> or C<no value: reason>.

=head1 METHODS

=head2 throw

Class method. Builds the error and dies with it.

=head2 kind

The variant name.

=head2 message

The C<Display> text.

=head2 to_string

Same as C<message>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
