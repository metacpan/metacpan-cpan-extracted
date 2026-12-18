use strict;
use warnings;
use utf8;
use Test::More;

BEGIN {
    for (grep /^ANSICOLOR|^(COLORTERM|NO_COLOR|TAC_COLOR_PACKAGE)$/, keys %ENV) {
        delete $ENV{$_};
    }
}

use Term::ANSIColor::Concise qw(ansi_color_24);
use Term::ANSIColor::Concise::Color;

my $C = 'Term::ANSIColor::Concise::Color';

my $c = $C->rgb(255, 127, 80);
is ref $c, $C, 'rgb makes Color';
isa_ok $c, 'Term::ANSIColor::Concise::ColorObject';
is ref $c->luminance(30), $C, 'luminance(Y) keeps Color';
is ref $c->greyscale, $C, 'greyscale keeps Color';
my @g = $c->greyscale->rgb;
ok $g[0] == $g[1] && $g[1] == $g[2], 'greyscale is gray';
is ref $C->hsl(16, 100, 66), $C, 'hsl makes Color';

like ansi_color_24('<Coral>+G', 'x'), qr/\e\[38;2;(\d+);\1;\1m/, '+G works';

# The implementation is selected when Color is loaded, so these run in
# a perl of their own.  Double quotes and q() work on Windows too.
sub run_with {
    my($package, $code) = @_;
    local $ENV{TAC_COLOR_PACKAGE} = $package;
    `$^X -Ilib -MTerm::ANSIColor::Concise=ansi_color_24 -e "$code" 2>&1`;
}

is run_with(Colouring => q{print ref(Term::ANSIColor::Concise::Color->rgb(1,2,3)), q( ), ansi_color_24(q(<Coral>=y50), q(x)) =~ /38;2;/ ? q(ok) : q(ng)}),
    "$C ok", 'TAC_COLOR_PACKAGE=Colouring';

like run_with(Color => q{print q(loaded)}),
    qr/TAC_COLOR_PACKAGE=Color.*Colouring/, 'TAC_COLOR_PACKAGE=Color tells the new name';

done_testing;
