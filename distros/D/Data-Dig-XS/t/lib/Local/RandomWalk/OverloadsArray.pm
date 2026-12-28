package Local::RandomWalk::OverloadsArray;

# An object that isn't an array, but can be used as one, for random walks

use strict;
use warnings;

use overload
    '@{}'    => sub { my ($self) = @_; return $self->{values} },
    fallback => 1;

sub new {
    my ( $class, @values ) = @_;

    return bless { values => [@values] }, $class;
}

sub itself {
    my ($self) = @_;

    return $self;
}

1;
