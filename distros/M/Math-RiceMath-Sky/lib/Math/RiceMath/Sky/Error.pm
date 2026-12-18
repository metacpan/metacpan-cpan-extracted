package Math::RiceMath::Sky::Error;

use strict;
use warnings;

use overload '""' => 'message', fallback => 1;

our $VERSION = 'v0.1.2';

my @KIND_NAMES = qw(ok invalid_input no_value no_convergence null_pointer panic unknown_error);
my @FIELDS     = qw(status kind kind_name field reason position
    expected found index expected_value found_value);

sub new {
    my ( $class, %args ) = @_;
    return bless {%args}, $class;
}

sub throw {
    my ( $class, %args ) = @_;
    die $class->new(%args);    ## no critic (ErrorHandling::RequireCarping) -- throw structured exception
}

for my $name (@FIELDS) {
    my $code = sub { return $_[0]{$name} };
    no strict 'refs';          ## no critic (TestingAndDebugging::ProhibitNoStrict) -- accessors
    *{$name} = $code;
}

sub message {
    my ($self) = @_;
    my $text = $self->{kind_name} // 'error';
    $text .= ": $self->{field}"   if defined $self->{field}  && length $self->{field};
    $text .= " ($self->{reason})" if defined $self->{reason} && length $self->{reason};
    return $text;
}

sub kind_name_of {
    my ( $class, $kind ) = @_;
    return $KIND_NAMES[$kind] // 'unknown';
}

for my $suffix (
    qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError LibraryNotFound))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- subclass inheritance
    @{ __PACKAGE__ . "::${suffix}::ISA" } = (__PACKAGE__);
}

1;

__END__

=head1 NAME

Math::RiceMath::Sky::Error - exception classes of Math::RiceMath::Sky

=head1 DESCRIPTION

A failed call throws an object of a subclass of this class. The subclass is
C<InvalidInput>, C<NoValue>, C<NoConvergence>, C<NullPointer>, C<Panic> or
C<UnknownError> (one per C error kind), or C<LibraryNotFound>. The object
stringifies to its message.

=head1 METHODS

=head2 throw

Class method: C<< Class->throw(%fields) >> dies with a new object.

=head2 status

The C status code.

=head2 kind

The C kind: the status without its position part.

=head2 kind_name

The kind as text, for example C<invalid_input>.

=head2 field

The name of the input in the core.

=head2 reason

The explanation.

=head2 position

The zero-based C argument position, or undef.

=head2 expected

The expected integer, or undef when its presence bit is not set.

=head2 found

The found integer, or undef when its presence bit is not set.

=head2 index

The index, or undef when its presence bit is not set.

=head2 expected_value

The expected floating-point value, or undef when its presence bit is not set.

=head2 found_value

The found floating-point value, or undef when its presence bit is not set.

=head2 message

The text that the object gives as a string.

=head2 kind_name_of

Class method: the name of a kind number.

=cut
