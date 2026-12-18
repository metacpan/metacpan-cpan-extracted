package Math::RiceMath::Teos10::Error;

use 5.020;
use strict;
use warnings;
use Carp qw(croak);

use overload
    q{""}    => sub { $_[0]->message },
    fallback => 1;

our $VERSION = 'v0.1.2';

my @FIELDS = qw(status kind kind_name field reason position
    set expected found index expected_value found_value);

for my $name (@FIELDS) {
    my $accessor = sub { return $_[0]{$name} };
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- install accessors by name
    *{ __PACKAGE__ . "::$name" } = $accessor;
}

# One subclass per C kind, and the library lookup error.
for my $class (
    qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError LibraryNotFound))
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- install classes by name
    @{ __PACKAGE__ . "::${class}::ISA" } = (__PACKAGE__);
}

sub new {
    my ( $class, %args ) = @_;
    return bless {%args}, $class;
}

sub throw {
    my ( $class, %args ) = @_;
    croak( $class->new(%args) );
}

sub message {
    my ($self) = @_;
    my $name   = $self->{kind_name} // 'error';
    my $where  = length( $self->{field} // q{} ) ? " (field $self->{field})" : q{};
    return "$name$where: " . ( $self->{reason} // q{} );
}

1;

__END__

=head1 NAME

Math::RiceMath::Teos10::Error - exception classes of Math::RiceMath::Teos10

=head1 DESCRIPTION

Every non-zero C status is thrown as an object of a subclass of this class:
C<InvalidInput>, C<NoValue>, C<NoConvergence>, C<NullPointer>, C<Panic>,
C<UnknownError> and C<LibraryNotFound>. The object stringifies to its message.

=head1 METHODS

C<throw> builds an object from named arguments and dies with it; C<message> is its text.
C<status> is the full C code, C<kind> its low byte, C<kind_name> the name, C<field> the
core field name or an empty string, C<reason> the text, and C<position> the zero-based
argument position or -1. C<set> is the bit set of the valid number fields C<expected> (1),
C<found> (2), C<index> (4), C<expected_value> (8) and C<found_value> (16).

=head1 LICENSE

MIT OR Apache-2.0 (c) Kevin J. Rice.

=cut
