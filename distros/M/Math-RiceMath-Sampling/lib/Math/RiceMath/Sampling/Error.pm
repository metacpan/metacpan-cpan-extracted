package Math::RiceMath::Sampling::Error;

use 5.020;
use strict;
use warnings;
use Carp qw(croak);

use overload
    q{""}    => \&message,
    fallback => 1;

our $VERSION = 'v0.1.2';

my @KIND_CLASS = ( undef, qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError) );
for my $suffix ( @KIND_CLASS[ 1 .. $#KIND_CLASS ], 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- builds the class tree from one list
    @{ __PACKAGE__ . "::${suffix}::ISA" } = (__PACKAGE__);
}

sub class_for_kind {
    my ( $class, $kind ) = @_;
    return __PACKAGE__ . q{::} . ( $KIND_CLASS[ $kind // 0 ] // 'UnknownError' );
}

sub throw {
    my ( $class, %fields ) = @_;
    croak bless {%fields}, $class;
}

sub message {
    my ($self) = @_;
    my @parts  = grep { defined && length } $self->kind_name, $self->field, $self->reason;
    return join( ': ', @parts ) || ref $self;
}

for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- builds the accessors from one list
    *{ __PACKAGE__ . "::$name" } = sub { return $_[0]{$name} };
}

1;

__END__

=head1 NAME

Math::RiceMath::Sampling::Error - Errors of the RiceMath sampling binding

=head1 DESCRIPTION

A function of the binding throws an object of a subclass of this class when the C
library returns a non-zero code. The object stringifies to its message. Subclasses:
C<InvalidInput>, C<NoValue>, C<NoConvergence>, C<NullPointer>, C<Panic>,
C<UnknownError> and C<LibraryNotFound>, in the namespace of this class.

C<< Class->throw(%fields) >> dies with a new object. Accessors: C<status>, C<kind>,
C<kind_name>, C<field>, C<reason>, C<position> (zero-based or undef), and the number
fields C<expected>, C<found>, C<index>, C<expected_value>, C<found_value> that the C
detail marks in its C<set> bits (others are undef).

=cut
