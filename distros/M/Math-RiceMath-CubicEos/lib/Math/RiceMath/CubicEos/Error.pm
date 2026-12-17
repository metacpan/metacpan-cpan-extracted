package Math::RiceMath::CubicEos::Error;

use strict;
use warnings;
use Carp qw( croak );

our $VERSION = 'v0.1.2';

use overload
    q{""}    => \&message,
    q{bool}  => sub { return 1 },
    fallback => 1;

my @FIELDS = qw(
    status kind kind_name field reason position set
    expected found index expected_value found_value
);
my @KIND_CLASS = qw(
    InvalidInput NoValue NoConvergence NullPointer Panic UnknownError
);

for my $name (@FIELDS) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- one list makes the accessors
    *{$name} = sub { my ($self) = @_; return $self->{$name} };
}

sub new {
    my ( $class, %args ) = @_;
    return bless {%args}, $class;
}

sub throw {
    my ( $class, %args ) = @_;
    return croak $class->new(%args);
}

sub class_for_kind {
    my ( $class, $kind ) = @_;
    my $suffix = $KIND_CLASS[ ( $kind // 0 ) - 1 ] // 'UnknownError';
    return "Math::RiceMath::CubicEos::Error::$suffix";
}

sub message {
    my ($self) = @_;
    my $text = $self->{kind_name} // ref $self;
    $text .= ": $self->{reason}"       if defined $self->{reason} && length $self->{reason};
    $text .= " (field $self->{field})" if defined $self->{field}  && length $self->{field};
    return $text;
}

## no critic (Modules::ProhibitMultiplePackages) -- one small class per C kind
package Math::RiceMath::CubicEos::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

package Math::RiceMath::CubicEos::Error::NoValue;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

package Math::RiceMath::CubicEos::Error::NoConvergence;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

package Math::RiceMath::CubicEos::Error::NullPointer;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

package Math::RiceMath::CubicEos::Error::Panic;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

package Math::RiceMath::CubicEos::Error::UnknownError;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

package Math::RiceMath::CubicEos::Error::LibraryNotFound;
use parent -norequire, 'Math::RiceMath::CubicEos::Error';

1;

__END__

=head1 NAME

Math::RiceMath::CubicEos::Error - Exceptions of Math::RiceMath::CubicEos

=head1 DESCRIPTION

Each non-zero code of the C library is thrown as an object of one subclass:
C<InvalidInput>, C<NoValue>, C<NoConvergence>, C<NullPointer>, C<Panic> or
C<UnknownError>. C<LibraryNotFound> is thrown when the C library is missing.
The object stringifies to its message.

=head1 METHODS

C<status> is the C code, C<kind> its kind, C<kind_name> the name of the kind,
C<field> the core name, C<reason> the text and C<position> the zero-based
position of the C argument (undef for a code with a kind alone). C<set> is the
mask of the number fields C<expected>, C<found>, C<index>, C<expected_value>
and C<found_value>; a field that the mask does not mark is undef.

=cut
