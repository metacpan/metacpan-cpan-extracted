package Local::Fixture::OwnDig;

# A Local::Fixture::Record with a dig method of its own, which has nothing to
# do with Data::Dig. Handing a walk over to it would return its string

use strict;
use warnings;

use base qw(Local::Fixture::Record);    # parent is not core in Perl 5.8

sub dig {
    return q{the object's own dig};
}

1;
