use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_MIDI);

my @cases = (
    [['C',  -1],                '0 2 4 5 7 9 11'],
    [['C',  4],                 '60 62 64 65 67 69 71'],
    [['Bb', 4, 'dorian'],       '70 72 73 75 77 79 80'],
    [['Ab', 5, 'locrian', 1],   '90 88 86 85 83 81 80'],
    [['C',  4, 'mm', 1],        '70 68 67 65 63 62 60'],
    [['Fx', 4],                 '67 69 71 72 74 76 78'],
    [['Dbb', 4],                '60 62 64 65 67 69 71'],
);

plan tests => scalar(@cases) + 2;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    my $label = join ',', @$args;
    is(join(' ', get_scale_MIDI(@$args)), $expected, $label);
}

is_deeply([get_scale_MIDI('F##', 4)], [get_scale_MIDI('G', 4)],  'F## matches G');
is_deeply([get_scale_MIDI('Dbb', 4)], [get_scale_MIDI('C', 4)],  'Dbb matches C');