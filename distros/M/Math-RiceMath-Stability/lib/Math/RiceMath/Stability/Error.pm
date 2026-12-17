package Math::RiceMath::Stability::Error;
use 5.020;
use strict;
use warnings;
use Symbol qw(qualify_to_ref);
use Carp   qw(croak);
use overload q{""} => 'message', fallback => 1;

sub throw { my ( $class, $fields ) = @_; croak bless $fields, $class; }

sub message {
    my ($self) = @_;
    return $self->{message} // join q{: },
        grep { defined && length } @{$self}{qw(kind_name field reason)};
}
for my $field (
    qw(status kind kind_name field reason position expected found index
    expected_value found_value)
    )
{
    *{ qualify_to_ref( $field, __PACKAGE__ ) } = sub { return $_[0]->{$field}; };
}

for my $name (
    qw(InvalidInput NotFinite NotConverged NullPointer Panic UnknownError LibraryNotFound))
{
    *{ qualify_to_ref( __PACKAGE__ . "::${name}::ISA" ) } = [__PACKAGE__];
}
1;
__END__
=head1 NAME

Math::RiceMath::Stability::Error - Typed C library exceptions

=head1 DESCRIPTION

Exceptions stringify to their message. Accessors expose status, kind, kind_name,
field, reason and zero-based position (undef without an argument). Numeric
expected, found, index, expected_value and found_value are undef unless marked
by the C detail set mask. C kinds have InvalidInput, NotFinite, NotConverged,
NullPointer, Panic and UnknownError subclasses. LibraryNotFound identifies a
missing shared library. C<throw> throws an instance from a hash reference.

=cut
