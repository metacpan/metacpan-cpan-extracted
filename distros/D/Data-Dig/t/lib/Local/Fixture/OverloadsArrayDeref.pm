package Local::Fixture::OverloadsArrayDeref;

# A hash-based class that overloads array dereference, @{}, so it can be
# indexed like an array

use strict;
use warnings;

use Carp qw(confess);
use overload
    q{@{}}   => 'array_ref',
    fallback => 1;

sub new {
    my ( $class, %fields ) = @_;

    if ( my @unknown_fields = grep { $_ ne 'array_ref' } sort keys %fields ) {
        confess "Unknown fields: @unknown_fields";
    }

    my $new_overloading_object = bless {%fields}, $class;

    return $new_overloading_object;
}

sub array_ref {
    my ($self) = @_;

    return $self->{array_ref};
}

1;
