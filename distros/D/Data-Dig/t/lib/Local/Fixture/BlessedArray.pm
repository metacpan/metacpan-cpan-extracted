package Local::Fixture::BlessedArray;

# A class whose objects are blessed array references, with a method per
# element read

use strict;
use warnings;

sub new {
    my ( $class, @elements ) = @_;

    my $new_blessed_array = bless [@elements], $class;

    return $new_blessed_array;
}

sub first_element {
    my ($self) = @_;

    return $self->[0];
}

sub second_element {
    my ($self) = @_;

    return $self->[1];
}

1;
