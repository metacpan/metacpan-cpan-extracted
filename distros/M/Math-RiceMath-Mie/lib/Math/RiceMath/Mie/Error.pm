package Math::RiceMath::Mie::Error;

use strict;
use warnings;
use overload '""' => \&message, 'bool' => sub {1}, fallback => 1;

our $VERSION = 'v0.1.2';

my @FIELDS = qw(status kind kind_name field reason position
    expected found index expected_value found_value);
my @KINDS = (
    undef,                  [qw(InvalidInput invalid_input)],
    [qw(NoValue no_value)], [qw(NullPointer null_pointer)],
    [qw(Panic panic)],      [qw(UnknownError unknown_error)],
);
my @MARKS = ( expected => 1, found => 2, index => 4, expected_value => 8, found_value => 16 );

for my $name (@FIELDS) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table-driven symbols.
    *{$name} = sub { return $_[0]{$name} };
}

for my $class ( ( map { $_->[0] } @KINDS[ 1 .. $#KINDS ] ), 'LibraryNotFound' ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table-driven symbols.
    @{ __PACKAGE__ . "::${class}::ISA" } = (__PACKAGE__);
}

sub new {
    my ( $class, %args ) = @_;
    return bless {%args}, $class;
}

sub throw {
    my ( $class, @args ) = @_;
    die $class->new(@args);    ## no critic (ErrorHandling::RequireCarping) -- Preserve the typed exception object.
}

sub throw_status {
    my ( $class, $status, $detail ) = @_;
    my $kind = $status & 255;
    $kind = 5 if $kind < 1 || $kind > 5;
    my %args = (
        status    => $status,
        kind      => $kind,
        kind_name => $KINDS[$kind][1],
        field     => $detail->{field},
        reason    => $detail->{reason},
        position  => ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,
    );
    for ( my $i = 0; $i < @MARKS; $i += 2 ) {
        $args{ $MARKS[$i] } = $detail->{ $MARKS[$i] } if $detail->{set} & $MARKS[ $i + 1 ];
    }
    my $subclass = __PACKAGE__ . '::' . $KINDS[$kind][0];
    return $subclass->throw(%args);
}

sub message {
    my ($self) = @_;
    return join ': ', grep { defined && length } @{$self}{qw(kind_name field reason)};
}

1;

__END__

=head1 NAME

Math::RiceMath::Mie::Error - error classes of Math::RiceMath::Mie

=head1 SYNOPSIS

    use Math::RiceMath::Mie qw(terms);
    my $n = eval { terms(0) };
    if ( my $e = $@ ) {
        print $e->kind_name, ' ', $e->field, ' ', $e->reason, "\n";
    }

=head1 DESCRIPTION

A non-zero code of the C library is thrown as an object of the class of its
kind. The object stringifies to the message.

=head1 CLASSES

=over 4

=item Math::RiceMath::Mie::Error

The base class of all classes below.

=item Math::RiceMath::Mie::Error::InvalidInput

C kind 1: an input is invalid.

=item Math::RiceMath::Mie::Error::NoValue

C kind 2: the inputs are valid but there is no finite result.

=item Math::RiceMath::Mie::Error::NullPointer

C kind 3: a pointer argument is null.

=item Math::RiceMath::Mie::Error::Panic

C kind 4: the core function panicked.

=item Math::RiceMath::Mie::Error::UnknownError

C kind 5: an error that this version does not know.

=item Math::RiceMath::Mie::Error::LibraryNotFound

The native library cannot be found. This also occurs when C<RICEMATH_MIE_LIB>
names a missing file. See L<Math::RiceMath::Mie/INSTALLATION>.

=back

=head1 METHODS

=over 4

=item status, kind, kind_name, field, reason, position

The code, its kind, the kind name, the argument name, the reason text and the
0-based argument position (undef when the code has none).

=item expected, found, index, expected_value, found_value

The number fields that the C detail marks in C<set>; undef when not marked.

=item throw

Class method: die with a new object made from key and value pairs.

=item throw_status

Class method: die with the class of the kind of a code and a detail hash.

=item message

The text that the object gives as a string.

=back

=cut
