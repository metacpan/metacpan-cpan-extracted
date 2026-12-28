package Local::RandomWalk::TiedScalar;

# A tied scalar that holds any value, for random walks. Tie::StdScalar tests its
# first value for truth, which an object can refuse

use strict;
use warnings;

sub TIESCALAR {
    my ( $class, $value ) = @_;

    return bless { value => $value }, $class;
}

sub FETCH {
    my ($self) = @_;

    return $self->{value};
}

sub STORE {
    my ( $self, $value ) = @_;

    $self->{value} = $value;

    return;
}

1;
