use strict;
use warnings;
use Test::More;

use Date::DayOfWeek::Birthday;
use Date::DayOfWeek::Nails;
use Date::DayOfWeek::Sneeze;

# birthday(), nails() and sneeze() croak at the line of the caller, as
# dayofweek() does, and not at a line inside this distribution.

my %code = (
    birthday => \&birthday,
    nails    => \&nails,
    sneeze   => \&sneeze,
);

for my $name ( sort keys %code ) {
    my $sub = $code{$name};
    eval { $sub->( 30, 2, 2001 ) };
    like( $@, qr/ at \S*13rhyme-errors\.t line \d+/, "$name: an invalid date croaks at the caller" );
    eval { $sub->( 1, 1 ) };
    like( $@, qr/ at \S*13rhyme-errors\.t line \d+/, "$name: the wrong argument count croaks at the caller" );
    eval { $sub->( {} ) };
    like( $@, qr/ at \S*13rhyme-errors\.t line \d+/, "$name: a plain reference croaks at the caller" );
    unlike( $@, qr/DayOfWeek[\/\\]/, "$name: the message does not point into the module" );
}

done_testing();
