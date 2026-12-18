use strict;
use warnings;
use Test::More;

# Perl 5.38 drops "state $x = ..." given as an argument, when the sub
# is first called in void context.  These have to be the first calls
# in this process.

use Term::ANSIColor::Concise qw(ansi_color ansi_color_24);

ok eval { ansi_color('R', 'x'); 1 }, 'ansi_color in void context'
    or diag $@;
ok eval { ansi_color_24('R', 'x'); 1 }, 'ansi_color_24 in void context'
    or diag $@;

done_testing;
