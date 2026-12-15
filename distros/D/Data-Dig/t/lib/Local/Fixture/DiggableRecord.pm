package Local::Fixture::DiggableRecord;

# A Local::Fixture::Record that imports dig and dig_m, to call them as methods

use strict;
use warnings;

use base qw(Local::Fixture::Record);    # parent is not core in Perl 5.8

use Data::Dig qw(dig dig_m);

1;
