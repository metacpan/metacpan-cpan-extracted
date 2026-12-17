package Math::RiceMath::PhysStats::Error;
use 5.020;
use strict;
use warnings;

use overload
    q{""}    => sub { return $_[0]->message },
    fallback => 1;

our $VERSION = 'v0.1.2';

my @FIELDS = qw(status kind kind_name field reason position expected found index
    expected_value found_value);
my @KINDS = qw(InvalidInput NoValue NullPointer Panic UnknownError LibraryNotFound);

## no critic (TestingAndDebugging::ProhibitNoStrict) -- accessors and subclasses come from tables
{
    no strict 'refs';
    for my $name (@FIELDS) {
        *{ __PACKAGE__ . "::$name" } = sub { return $_[0]{$name} };
    }
    for my $kind (@KINDS) {
        @{ __PACKAGE__ . "::${kind}::ISA" } = (__PACKAGE__);
    }
}
## use critic

sub new {
    my ( $class, %args ) = @_;
    return bless {%args}, $class;
}

sub throw {
    my ( $class, %args ) = @_;
    die $class->new(%args);    ## no critic (ErrorHandling::RequireCarping) -- throws an object
}

sub message {
    my ($self) = @_;
    my @parts = grep { defined $_ && length $_ } @{$self}{qw(kind_name field reason)};
    return join ': ', @parts;
}

1;

__END__

=head1 NAME

Math::RiceMath::PhysStats::Error - Exceptions of Math::RiceMath::PhysStats

=head1 DESCRIPTION

A call of the C library that returns a non-zero status throws an object of this
class or of a subclass: C<InvalidInput>, C<NoValue>, C<NullPointer>, C<Panic>,
C<UnknownError> and C<LibraryNotFound>. The object stringifies to its message.

=head1 METHODS

C<new>, C<throw> (named fields), C<message>, and accessors C<status>, C<kind>, C<kind_name>,
C<field>, C<reason>, C<position>, C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>.
Number fields are undef when the C detail did not set them.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
