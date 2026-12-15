package Math::RiceMath::GraphInvariants::Error;

## no critic (Modules::ProhibitMultiplePackages) -- one subclass per Rust variant, one file

use strict;
use warnings;

use Carp qw(croak);
use overload '""' => \&to_string, fallback => 1;

our $VERSION = 'v0.1.1';

sub new {
    my ( $class, %field ) = @_;
    return bless {%field}, $class;
}

sub throw {
    my ( $class, %field ) = @_;
    croak $class->new(%field);
}

sub kind {
    my ($self) = @_;
    return $self->{kind};
}

sub message {
    my ($self) = @_;
    return $self->{message};
}

sub to_string {
    my ($self) = @_;
    return $self->{message};
}

package Math::RiceMath::GraphInvariants::Error::InvalidInput;

use parent -norequire, 'Math::RiceMath::GraphInvariants::Error';

sub new {
    my ( $class, %field ) = @_;
    my $text = "invalid input $field{name}: $field{reason}";
    return bless { %field, kind => 'InvalidInput', message => $text }, $class;
}

sub name {
    my ($self) = @_;
    return $self->{name};
}

sub reason {
    my ($self) = @_;
    return $self->{reason};
}

package Math::RiceMath::GraphInvariants::Error::NoValue;

use parent -norequire, 'Math::RiceMath::GraphInvariants::Error';

sub new {
    my ( $class, %field ) = @_;
    return bless { %field, kind => 'NoValue', message => "no value: $field{reason}" }, $class;
}

sub reason {
    my ($self) = @_;
    return $self->{reason};
}

# An integer result that does not fit its type.
sub overflow {
    my ($class) = @_;
    return $class->throw(
        reason => 'the result or an intermediate value does not fit the integer type' );
}

1;

__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Error - Error classes of the graph invariants

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Error ();

    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name => 'n', reason => 'must be at most MAX_VERTICES' );

=head1 DESCRIPTION

The base class has the methods C<kind>, C<message> and C<throw>, and it
stringifies to C<message>. The text equals the C<Display> text of the Rust
C<Error>: C<invalid input NAME: REASON> and C<no value: REASON>.

=head2 Math::RiceMath::GraphInvariants::Error::InvalidInput

The fields C<name> and C<reason>.

=head2 Math::RiceMath::GraphInvariants::Error::NoValue

The field C<reason>. The class method C<overflow> throws the error for an
integer result that does not fit its type.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
