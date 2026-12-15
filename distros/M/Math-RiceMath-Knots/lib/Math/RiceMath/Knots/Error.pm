package Math::RiceMath::Knots::Error;

use strict;
use warnings;

use Carp qw(croak);
use overload
    q{""}    => \&stringify,
    fallback => 1;

our $VERSION = 'v0.1.1';

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

sub throw {
    my ( $class, %arg ) = @_;
    Carp::croak $class->new(%arg);
}

sub kind    { my ($s) = @_; return $s->{kind} }
sub message { my ($s) = @_; return $s->{message} }
sub name    { my ($s) = @_; return $s->{name} }
sub reason  { my ($s) = @_; return $s->{reason} }

sub stringify { my ($s) = @_; return $s->{message} }

## no critic (Modules::ProhibitMultiplePackages) -- one subclass per Rust Error variant
package Math::RiceMath::Knots::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::Knots::Error';

sub throw {
    my ( $class, $name, $reason ) = @_;
    Carp::croak $class->new(
        kind    => 'InvalidInput',
        name    => $name,
        reason  => $reason,
        message => "invalid input $name: $reason",
    );
}

package Math::RiceMath::Knots::Error::NoValue;
use parent -norequire, 'Math::RiceMath::Knots::Error';

sub throw {
    my ( $class, $reason ) = @_;
    Carp::croak $class->new( kind => 'NoValue', reason => $reason, message => "no value: $reason" );
}

1;

__END__

=head1 NAME

Math::RiceMath::Knots::Error - error classes of the knots port

=head1 SYNOPSIS

    use Math::RiceMath::Knots::Error;
    Math::RiceMath::Knots::Error::InvalidInput->throw( 'pd', 'reason' );

=head1 DESCRIPTION

C<InvalidInput> has the fields C<name> and C<reason>; C<NoValue> has C<reason>.
Both stringify like the Rust C<Display> of the C<Error> type.

=head1 METHODS

=head2 new

Makes an error object from the fields.

=head2 throw

Dies with a new error object.

=head2 kind

The variant name.

=head2 message

The text of the error.

=head2 name

The argument name of an C<InvalidInput> error.

=head2 reason

What is wrong.

=head2 stringify

The text of the error.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
