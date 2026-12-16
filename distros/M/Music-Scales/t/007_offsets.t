use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_offsets);

my @cases = (
    [['C'],             { A => 0,  B => 0,  C => 0,  D => 0,  E => 0,  F => 0,  G => 0 }],
    [['Eb'],            { A => -1, B => -1, C => 0,  D => 0,  E => -1, F => 0,  G => 0 }],
    [['G', 'mm', 1],    { A => 0,  B => -1, C => 0,  D => 0,  E => -1, F => 0,  G => 0 }],
    [['G', 'hm'],       { A => 0,  B => -1, C => 0,  D => 0,  E => -1, F => 1,  G => 0 }],
    [['F#'],            { A => 1,  B => 0,  C => 1,  D => 1,  E => 1,  F => 1,  G => 1 }],
    [['F##'],           { A => 2,  B => 1,  C => 2,  D => 2,  E => 2,  F => 2,  G => 2 }],
    [['Fx'],            { A => 2,  B => 1,  C => 2,  D => 2,  E => 2,  F => 2,  G => 2 }],
    [['Dbb'],           { A => -2, B => -2, C => -1, D => -2, E => -2, F => -1, G => -2 }],
);

plan tests => 2 * @cases;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    my $label = join ',', @$args;
    my %got = get_scale_offsets(@$args);
    is_deeply([sort keys %got], [qw(A B C D E F G)], "$label: keys");
    is_deeply(\%got, $expected, "$label: offsets");
}