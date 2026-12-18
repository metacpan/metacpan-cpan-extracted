use strict;
use warnings;
use utf8;
use Test::More;

BEGIN {
    for (grep /^ANSICOLOR|^(COLORTERM|NO_COLOR|TAC_COLOR_PACKAGE)$/, keys %ENV) {
        delete $ENV{$_};
    }
}

use Term::ANSIColor::Concise qw(color_object ansi_color_24);

my $C = 'Term::ANSIColor::Concise::Color';

is ref color_object('#FF7F50'), $C, 'class';

for my $spec ('#FF7F50', 'ff7f50', '(255,127,80)', 'rgb(255,127,80)', '<Coral>', '<coral>') {
    is_deeply [ color_object($spec)->rgb ], [255, 127, 80], $spec;
}
is_deeply [ color_object('#FFF')->rgb ], [255, 255, 255], '#RGB';

ok color_object('#000000')->luminance < 50, 'black is dark';
ok color_object('#FFFFFF')->luminance >= 50, 'white is light';

for my $spec ('<Coral>=y30', '<RoyalBlue>*s50=l93',
              'hsl(240,100,50)', 'lch(50,60,120)', 'lab(50,20,-30)') {
    my($r, $g, $b) = ansi_color_24($spec, 'x') =~ /38;2;(\d+);(\d+);(\d+)/;
    is_deeply [ color_object($spec)->rgb ], [ $r, $g, $b ],
        "same as ansi_color_24: $spec";
}

for my $spec (undef, '', 'R', '505', 'L00', '#12345', '<NoSuchColor>',
              '#000000/#FFFFFF', 'D') {
    ok !eval { color_object($spec); 1 }, 'croaks: ' . ($spec // 'undef');
}

done_testing;
