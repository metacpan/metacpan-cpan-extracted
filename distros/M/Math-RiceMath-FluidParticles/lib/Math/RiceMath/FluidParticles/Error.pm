package Math::RiceMath::FluidParticles::Error;

use strict;
use warnings;

use Carp qw(croak);
use overload '""' => 'message', fallback => 1;

our $VERSION = 'v0.1.2';

my @KIND_NAMES
    = qw(ok invalid_input out_of_range no_value no_convergence null_pointer panic unknown_error);
my @CLASSES = qw(UnknownError InvalidInput OutOfRange NoValue NoConvergence NullPointer Panic
    UnknownError LibraryNotFound);
my @NUMBER_FIELDS = qw(expected found index expected_value found_value);

for my $name (
    qw(status kind kind_name field reason position expected found index expected_value found_value))
{
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the accessors are made from one list
    no strict 'refs';
    *{$name} = sub { return $_[0]{$name} };
}

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

sub throw {
    my ( $class, @arg ) = @_;
    croak $class->new(@arg);
}

sub message {
    my ($self) = @_;
    my $field = defined $self->{field} && length $self->{field} ? " $self->{field}:" : q{};
    return sprintf '%s:%s %s', $self->{kind_name} // 'error', $field, $self->{reason} // q{};
}

# Throws the class of the kind of a non-zero C status, with the fields of the C detail record.
sub throw_status {
    my ( $class, $status, $detail ) = @_;
    my $kind = $status & 255;
    $kind = 7 if $kind > 7 || $kind == 0;
    my %arg = (
        status    => $status,
        kind      => $kind,
        kind_name => $KIND_NAMES[$kind],
        position  => ( $status >> 8 ) - 1,
        field     => _text( $detail->field ),
        reason    => _text( $detail->reason ),
    );
    my $mask = $detail->set;
    for my $index ( 0 .. $#NUMBER_FIELDS ) {
        my $name = $NUMBER_FIELDS[$index];
        $arg{$name} = $detail->$name if $mask & ( 1 << $index );
    }
    my $target = __PACKAGE__ . q{::} . $CLASSES[$kind];
    return $target->throw(%arg);
}

sub _text {
    my ($text) = @_;
    $text //= q{};
    $text =~ s/\0.*//sxm;
    return $text;
}

for my $class (@CLASSES) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the classes are made from one list
    no strict 'refs';
    @{ __PACKAGE__ . "::${class}::ISA" } = (__PACKAGE__);
}

1;

__END__

=head1 NAME

Math::RiceMath::FluidParticles::Error - error classes of Math::RiceMath::FluidParticles

=head1 METHODS

=head2 status, kind, kind_name, field, reason, position

The status of the C call, its kind (1 to 7), the name of the kind, the name of the input,
the text of the reason and the zero-based C argument position (-1 if none).

=head2 expected, found, index, expected_value, found_value

The number fields that the C detail marks in its set mask; the other fields are undef.

=head2 throw, message

C<throw> dies with a new object; C<message> is the string form. The subclasses (below
C<Math::RiceMath::FluidParticles::Error::>) are C<InvalidInput>, C<OutOfRange>, C<NoValue>,
C<NoConvergence>, C<NullPointer>, C<Panic>, C<UnknownError> and C<LibraryNotFound>.

=cut
