package Math::RiceMath::Conv::Error;

use 5.020;
use strict;
use warnings;
use Symbol qw(qualify_to_ref);
use overload q{""} => \&message, fallback => 1;

our $VERSION = 'v0.1.2';
my @KINDS = qw(ok invalid_input no_value null_pointer panic unknown_error);
my @CLASS = ( undef, qw(InvalidInput NoValue NullPointer Panic UnknownError) );
my @FIELDS
    = qw(status kind kind_name field reason position expected found index expected_value found_value);
for my $name (@FIELDS) {
    *{ qualify_to_ref( $name, __PACKAGE__ ) } = sub { $_[0]{$name} };
}
for my $sub ( grep {defined} @CLASS, 'LibraryNotFound' ) {
    *{ qualify_to_ref( __PACKAGE__ . "::${sub}::ISA", __PACKAGE__ ) } = [__PACKAGE__];
}

sub throw {
    my ( $class, %arg ) = @_;
    my $kind = $arg{kind};
    $class .= "::$CLASS[$kind]" if $class eq __PACKAGE__ && defined $kind && $CLASS[$kind];
    $arg{kind_name} //= $KINDS[$kind] // 'unknown_error' if defined $kind;
    ## no critic (ErrorHandling::RequireCarping) -- Preserve the exception object for callers.
    die bless {%arg}, $class;
}

sub message {
    my ($self) = @_;
    return $self->{message} if defined $self->{message};
    my $text = join ': ', grep { defined && length } $self->{kind_name} // 'error',
        $self->{field}, $self->{reason};
    return "$text (status " . ( $self->{status} // 0 ) . ')';
}

1;

__END__

=head1 NAME

Math::RiceMath::Conv::Error - Exception classes of Math::RiceMath::Conv

=head1 DESCRIPTION

One subclass per C error kind (C<InvalidInput>, C<NoValue>, C<NullPointer>,
C<Panic>, C<UnknownError>) and C<LibraryNotFound>. An object stringifies to its
message; number fields the C detail does not set are undef.

=head1 METHODS

C<throw(%fields)>, C<message>, and accessors C<status>, C<kind>, C<kind_name>,
C<field>, C<reason>, C<position>, C<expected>, C<found>, C<index>,
C<expected_value>, C<found_value>.

=cut
