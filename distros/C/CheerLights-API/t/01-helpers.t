use strict;
use warnings;
use Test::More;

use CheerLights::API qw(color_name_to_hex hex_to_rgb is_valid_color);

my %hex = (
    red     => '#FF0000',
    blue    => '#0000FF',
    cyan    => '#00FFFF',
    white   => '#FFFFFF',
    oldlace => '#FDF5E6',
    purple  => '#800080',
    magenta => '#FF00FF',
    yellow  => '#FFFF00',
    orange  => '#FFA500',
    pink    => '#FFC0CB',
);
for my $name (sort keys %hex) {
    is(color_name_to_hex($name), $hex{$name}, "$name is $hex{$name}");
    is(color_name_to_hex(uc $name), $hex{$name}, "\U$name\E is $hex{$name} too");
    ok(is_valid_color($name), "$name is a CheerLights color");
}
ok(defined color_name_to_hex('green'), 'green has a hex code');
ok(is_valid_color('green'), 'green is a CheerLights color');

is(color_name_to_hex('chartreuse'), undef, 'a color outside the palette has no hex code');
ok(!is_valid_color('chartreuse'), 'and is not a CheerLights color');

is_deeply([hex_to_rgb('#FFA500')], [255, 165, 0], 'hex to RGB');
is_deeply([hex_to_rgb('800080')], [128, 0, 128], 'hex to RGB without the #');

done_testing;
