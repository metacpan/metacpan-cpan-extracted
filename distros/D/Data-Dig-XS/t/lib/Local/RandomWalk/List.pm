package Local::RandomWalk::List;

# An object that is a blessed array, for random walks

use strict;
use warnings;

sub new {
    my ( $class, @values ) = @_;

    return bless [@values], $class;
}

sub first {
    my ($self) = @_;

    return $self->[0];
}

sub itself {
    my ($self) = @_;

    return $self;
}

1;
