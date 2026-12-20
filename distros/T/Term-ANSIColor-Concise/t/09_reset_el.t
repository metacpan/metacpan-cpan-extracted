use strict;
use warnings;
use utf8;
use Test::More;

BEGIN {
    for (grep /^ANSICOLOR|^(COLORTERM|NO_COLOR|TAC_COLOR_PACKAGE)$/, keys %ENV) {
	delete $ENV{$_};
    }
}

use Term::ANSIColor::Concise qw(ansi_pair);

# The Erase Line after the reset is for the background which the
# terminal leaves on the new line when it scrolls in the middle of
# colored text: it is put only when the color has a background, as it
# takes away the character in the last column of the screen.

sub ansi_end { (ansi_pair(shift))[1] }

for my $spec (
    'R',                 # 31
    'DR',                # 1;31
    'U',                 # 4
    '<red>',             # 38;5;196: the numbers of a color are not effects
    'ABCDEF',            # 38;5;153
    'V:5:224',           # 38:5:224
    'U_R',               # 4;58:5:1: the color of the underline
    '/T',                # 49: the default background
    'R/T',               # 31;49
    '{SGR38;2;255;0;0}', # 0 in a color of 24 bits
    '{SGR1;30}',
    ) {
    is(ansi_end($spec), "\e[m", "no background: $spec");
}

for my $spec (
    '/R',                # 41
    'R/W',               # 31;47
    '/BR',               # 101 (bright)
    'DK/544',            # 1;30;48;5;224
    '/V:5:224',          # 48:5:224
    'FFFFFF/000000',     # 38;5;231;48;5;16: 16 is not an effect
    '{SGR48;5;1}',
    '{SGR38;2;0;0;0;48;2;0;0;51}',
    '{SGR(41)}R',        # 41 in an SGR of its own
    ) {
    is(ansi_end($spec), "\e[m\e[K", "background: $spec");
}

{
    local $Term::ANSIColor::Concise::NO_RESET_EL = 1;
    is(ansi_end('/R'), "\e[m", "NO_RESET_EL with a background");
}

done_testing;
