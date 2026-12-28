package Local::TiedUndef;

# A tied scalar that is always undef

use strict;
use warnings;

sub TIESCALAR {
    my ($class) = @_;

    return bless [], $class;
}

sub FETCH {
    my $value;

    return $value;
}

1;
