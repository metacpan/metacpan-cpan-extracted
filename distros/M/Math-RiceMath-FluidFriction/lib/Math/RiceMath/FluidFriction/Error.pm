package Math::RiceMath::FluidFriction::Error;

use strict;
use warnings;

use Carp qw(croak);

use overload
    q{""}    => \&message,
    fallback => 1;

our $VERSION = 'v0.1.2';

my @FIELDS = qw(status kind kind_name field reason position);

for my $name (@FIELDS) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- accessors are made in a loop
    no strict 'refs';
    *{$name} = sub { return $_[0]->{$name} };
}

# One subclass per C kind name, and one for a missing library.
my %SUBCLASS = (
    invalid_input  => 'InvalidInput',
    no_value       => 'NoValue',
    null_pointer   => 'NullPointer',
    panic          => 'Panic',
    unknown_error  => 'UnknownError',
    unknown_method => 'UnknownMethod',
);

for my $suffix ( values %SUBCLASS, 'LibraryNotFound' ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- classes are made in a loop
    no strict 'refs';
    @{ __PACKAGE__ . "::${suffix}::ISA" } = (__PACKAGE__);
}

sub new {
    my ( $class, %args ) = @_;
    return bless {%args}, $class;
}

sub throw {
    my ( $class, %args ) = @_;
    croak $class->new(%args);
}

sub class_for {
    my ( $class, $kind_name ) = @_;
    my $suffix = $SUBCLASS{ $kind_name // q{} };
    return defined $suffix ? "${class}::${suffix}" : $class;
}

sub message {
    my ($self) = @_;
    my $text = $self->{reason} // $self->{kind_name} // 'error';
    if ( defined $self->{position} && $self->{position} >= 0 ) {
        $text .= " at input $self->{position}";
    }
    if ( defined $self->{status} ) {
        $text .= " (status $self->{status})";
    }
    return $text;
}

1;

__END__

=head1 NAME

Math::RiceMath::FluidFriction::Error - error classes of the fluid friction functions

=head1 DESCRIPTION

A non-zero status of the C library is thrown as an object of one subclass per
kind: C<InvalidInput>, C<NoValue>, C<NullPointer>, C<Panic>, C<UnknownError>
and C<UnknownMethod>. C<LibraryNotFound> is thrown when the C library is
missing. The object stringifies to its message.

=head1 METHODS

The accessors are C<status> (the code of the C library), C<kind> (its low
byte), C<kind_name> (such as C<invalid_input>), C<field>, C<reason> and
C<position> (the zero-based position of the invalid input). An absent value
is undef. C<throw> is a class method that throws a new object with the given
fields. C<message> gives the text of the string form.

=cut
